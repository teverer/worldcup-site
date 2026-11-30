[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = 'auto',
    [string]$PhpPath,
    [string]$DbHost,
    [int]$DbPort = 3306,
    [string]$DbName = 'worldcup',
    [string]$DbUser = 'root',
    [string]$DbPassword,
    [int]$FrontendPort = 8080,
    [int]$BackendPort = 8081,
    [switch]$NonInteractive,
    [switch]$ConfirmReset,
    [switch]$check,
    [switch]$stop,
    [switch]$status
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$StateDirectory = Join-Path $ProjectRoot 'runtime\deploy'
$StatePath = Join-Path $StateDirectory 'servers.json'
$DatabaseHelper = Join-Path $ProjectRoot 'tools\deploy-database.php'
$DbPasswordWasProvided = $PSBoundParameters.ContainsKey('DbPassword')
$DbHostWasProvided = $PSBoundParameters.ContainsKey('DbHost')
$DbPortWasProvided = $PSBoundParameters.ContainsKey('DbPort')
$DbNameWasProvided = $PSBoundParameters.ContainsKey('DbName')
$DbUserWasProvided = $PSBoundParameters.ContainsKey('DbUser')
$script:LoadIntl = $false

function Write-Step([string]$Message) {
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Write-Ok([string]$Message) {
    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Write-Warn([string]$Message) {
    Write-Host "[WARN] $Message" -ForegroundColor Yellow
}

function Write-Fail([string]$Message) {
    Write-Host "[ERROR] $Message" -ForegroundColor Red
}

function Test-CommandExists([string]$Name) {
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Add-PathCandidate($List, [string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return
    }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $resolved = (Resolve-Path -LiteralPath $Path).Path
        if (-not $List.Contains($resolved)) {
            $List.Add($resolved)
        }
    }
}

function Add-DiscoveredPhpCandidates($List) {
    $patterns = New-Object 'System.Collections.Generic.List[string]'

    foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        $root = $drive.Root
        $patterns.Add((Join-Path $root 'xampp\php\php.exe'))
        $patterns.Add((Join-Path $root 'phpstudy_pro\Extensions\php\php*\php.exe'))
        $patterns.Add((Join-Path $root 'wamp64\bin\php\php*\php.exe'))
        $patterns.Add((Join-Path $root 'laragon\bin\php\php*\php.exe'))
    }

    if (-not [string]::IsNullOrWhiteSpace($env:ProgramFiles)) {
        $patterns.Add((Join-Path $env:ProgramFiles 'xampp\php\php.exe'))
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $patterns.Add((Join-Path ${env:ProgramFiles(x86)} 'xampp\php\php.exe'))
    }

    foreach ($pattern in $patterns) {
        Get-Item -Path $pattern -ErrorAction SilentlyContinue |
            ForEach-Object { Add-PathCandidate $List $_.FullName }
    }
}

function Get-PhpVersion([string]$Php) {
    $raw = (& $Php -r 'echo PHP_VERSION;' 2>$null)
    if ($LASTEXITCODE -ne 0) {
        return $null
    }
    $text = (($raw | ForEach-Object { [string]$_ }) -join '').Trim()
    if ($text -match '(?i)(alpha|beta|rc|dev|snapshot)') {
        return $null
    }
    try {
        return [version]($text -replace '-.*$', '')
    } catch {
        return $null
    }
}

function Convert-IniSizeToBytes([string]$Value) {
    $text = $Value.Trim()
    if ($text -match '^(\d+)\s*([KMG]?)$') {
        $number = [double]$matches[1]
        switch ($matches[2].ToUpperInvariant()) {
            'K' { return $number * 1KB }
            'M' { return $number * 1MB }
            'G' { return $number * 1GB }
            default { return $number }
        }
    }
    return 0
}

function Find-PhpExecutable {
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    Add-PathCandidate $candidates $PhpPath
    Add-PathCandidate $candidates $env:WC_PHP_EXE
    Add-PathCandidate $candidates $env:PHP_EXE

    Get-Command php.exe -All -ErrorAction SilentlyContinue | ForEach-Object {
        Add-PathCandidate $candidates $_.Source
    }
    Get-Command php -All -ErrorAction SilentlyContinue | ForEach-Object {
        Add-PathCandidate $candidates $_.Source
    }

    Add-DiscoveredPhpCandidates $candidates

    $compatible = foreach ($candidate in $candidates) {
        $version = Get-PhpVersion $candidate
        if ($null -ne $version -and $version -ge [version]'8.2.0') {
            [pscustomobject]@{
                Path = $candidate
                Version = $version
            }
        }
    }

    $best = $compatible | Sort-Object Version -Descending | Select-Object -First 1
    if ($null -ne $best) {
        return $best.Path
    }

    if ($NonInteractive) {
        throw 'PHP 8.2 or newer was not found. Set WC_PHP_EXE or pass -PhpPath.'
    }

    Write-Warn 'PHP 8.2 or newer was not found automatically.'
    while ($true) {
        $entered = Read-Host 'Enter the full path to php.exe (or press Enter to quit)'
        if ([string]::IsNullOrWhiteSpace($entered)) {
            throw 'PHP 8.2 or newer is required.'
        }
        if (Test-Path -LiteralPath $entered -PathType Leaf) {
            $version = Get-PhpVersion $entered
            if ($null -ne $version -and $version -ge [version]'8.2.0') {
                return (Resolve-Path -LiteralPath $entered).Path
            }
        }
        Write-Warn 'That file is not a compatible PHP 8.2+ executable.'
    }
}

function Get-PhpExtensionStatus([string]$Php) {
    $list = 'pdo_mysql,intl,mbstring,openssl,fileinfo'
    $code = "echo json_encode(array_combine(explode(',', '$list'), array_map('extension_loaded', explode(',', '$list'))));"
    $json = (& $Php -r $code)
    if ($LASTEXITCODE -ne 0) {
        throw 'Unable to inspect PHP extensions.'
    }
    return (($json | ForEach-Object { [string]$_ }) -join '') | ConvertFrom-Json
}

function Test-IntlLoadable([string]$Php) {
    try {
        $result = ((& $Php -d extension=intl -r "echo extension_loaded('intl') ? '1' : '0';" 2>$null) |
            ForEach-Object { [string]$_ }) -join ''
        return ($result.Trim() -eq '1')
    } catch {
        return $false
    }
}

function Show-IntlRemediation([string]$Php) {
    $ini = ((& $Php -r "echo php_ini_loaded_file();" 2>$null) | ForEach-Object { [string]$_ }) -join ''
    $ini = $ini.Trim()
    if ($ini -ne '' -and (Test-Path -LiteralPath $ini -PathType Leaf)) {
        $match = Select-String -Path $ini -Pattern '^\s*;?\s*extension\s*=\s*.*intl' -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($null -ne $match) {
            Write-Host ("  File: {0}" -f $ini)
            Write-Host ("  Line {0}: {1}" -f $match.LineNumber, $match.Line.Trim())
            Write-Host '  Change it to "extension=intl" (remove the leading semicolon), save, and reopen the terminal.'
        } else {
            Write-Host ("  Add 'extension=intl' to {0}." -f $ini)
        }
    } else {
        Write-Host '  php.ini was not found. Add "extension=intl" (or "extension=php_intl.dll") to your PHP configuration.'
    }

    $extDir = ((& $Php -r "echo ini_get('extension_dir');" 2>$null) | ForEach-Object { [string]$_ }) -join ''
    $extDir = $extDir.Trim()
    if ($extDir -ne '' -and (Test-Path -LiteralPath (Join-Path $extDir 'php_intl.dll') -PathType Leaf)) {
        Write-Host ("  php_intl.dll is present in {0}; the extension only needs to be enabled." -f $extDir)
    }
}

function Assert-PhpEnvironment([string]$Php, [switch]$PromptForIntl) {
    $versionText = ((& $Php -r 'echo PHP_VERSION;' 2>$null) | ForEach-Object { [string]$_ }) -join ''
    $versionIdRaw = ((& $Php -r 'echo PHP_VERSION_ID;' 2>$null) | ForEach-Object { [string]$_ }) -join ''
    if ($versionText -match '(?i)(alpha|beta|rc|dev|snapshot)') {
        throw "A stable PHP release is required. Found pre-release version: $versionText"
    }
    if (-not ($versionIdRaw -match '^\d+$') -or [int]$versionIdRaw -lt 80200) {
        throw "PHP 8.2 or newer is required. Found: $versionText"
    }
    if ([int]$versionIdRaw -ge 80400) {
        Write-Warn ("PHP {0} is newer than the tested PHP 8.2. Yii 2.0.32 may emit deprecation warnings; PHP 8.2 is recommended." -f $versionText)
    }

    $extensions = Get-PhpExtensionStatus $Php
    $missing = @()
    foreach ($name in @('pdo_mysql', 'intl', 'mbstring', 'openssl', 'fileinfo')) {
        if (-not [bool]$extensions.$name) {
            $missing += $name
        }
    }

    if ($missing -contains 'intl') {
        if (Test-IntlLoadable $Php) {
            if ($PromptForIntl) {
                if ($NonInteractive) {
                    $script:LoadIntl = $true
                    Write-Warn 'PHP intl is not enabled in php.ini; it will be loaded with -d extension=intl for the built-in servers.'
                } else {
                    Write-Warn 'PHP intl is not enabled in php.ini.'
                    Write-Host '  The deployment launcher can load it for this session only; it does not modify php.ini.'
                    $answer = Read-Host 'Load intl temporarily and continue? [Y/n]'
                    if ($answer -match '^[Nn]') {
                        Show-IntlRemediation $Php
                        throw 'intl was not enabled; deployment stopped.'
                    }
                    $script:LoadIntl = $true
                }
            } else {
                Write-Warn 'PHP intl is not enabled in php.ini, but it can be loaded temporarily during deploy.bat auto/start.'
            }
            $missing = @($missing | Where-Object { $_ -ne 'intl' })
        } else {
            Show-IntlRemediation $Php
        }
    }

    if ($missing.Count -gt 0) {
        throw ('Missing PHP extension(s): ' + ($missing -join ', '))
    }

    $limitCode = "echo ini_get('upload_max_filesize'), '|', ini_get('post_max_size');"
    $limits = ((& $Php -r $limitCode) | ForEach-Object { [string]$_ }) -join ''
    $limitParts = $limits.Split('|')
    if ($limitParts.Count -ne 2) {
        throw 'Unable to inspect PHP upload limits.'
    }
    $minimumBytes = 20MB
    $uploadBytes = Convert-IniSizeToBytes $limitParts[0]
    $postBytes = Convert-IniSizeToBytes $limitParts[1]
    if ($uploadBytes -lt $minimumBytes -or $postBytes -lt $minimumBytes) {
        Write-Warn ("Global PHP upload limits are low: upload_max_filesize={0}, post_max_size={1}. The deployment launcher will override them for its built-in servers." -f `
            $limitParts[0], $limitParts[1])
    }

    Write-Ok "PHP $versionText ($Php); upload_max_filesize=$($limitParts[0]); post_max_size=$($limitParts[1])"
}

function Ensure-Vendor {
    if (Test-Path -LiteralPath (Join-Path $ProjectRoot 'vendor\autoload.php') -PathType Leaf) {
        Write-Ok 'Composer vendor directory is present'
        return
    }

    if (Test-CommandExists composer) {
        Write-Step 'Installing Composer dependencies'
        Push-Location $ProjectRoot
        try {
            & composer install --no-interaction
            if ($LASTEXITCODE -ne 0) {
                throw 'Composer install failed.'
            }
        } finally {
            Pop-Location
        }
        return
    }

    throw 'vendor/autoload.php is missing and Composer is not available.'
}

function Assert-DeploymentFiles {
    $required = @(
        'tools\deploy-database.php',
        'tools\apply-db-config.php',
        'tools\apply-runtime-config.php',
        'tools\check-work-files.php'
    )
    foreach ($relativePath in $required) {
        $path = Join-Path $ProjectRoot $relativePath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Missing required deployment file: $relativePath"
        }
    }
    Write-Ok 'Required deployment tools are present'
}

function Test-DirectoryWritable([string]$Directory) {
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
        New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    }
    $probe = Join-Path $Directory ('.deploy-write-test-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probe, 'test')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        if (Test-Path -LiteralPath $probe) {
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        }
        return $false
    }
}

function Ensure-WritableDirectories {
    $directories = @(
        'runtime',
        'frontend\runtime',
        'backend\runtime',
        'frontend\web\assets',
        'frontend\web\uploads\team',
        'frontend\web\uploads\news',
        'frontend\web\uploads\avatar',
        'data\team',
        'data\personal',
        'data\work_seeds',
        'common\config'
    )

    $failed = @()
    foreach ($relative in $directories) {
        $full = Join-Path $ProjectRoot $relative
        if (-not (Test-DirectoryWritable $full)) {
            $failed += $relative
        }
    }
    if ($failed.Count -gt 0) {
        throw ('Project directory is not writable: ' + ($failed -join ', '))
    }
    Write-Ok 'Runtime, upload and configuration directories are writable'
}

function Ensure-YiiInitialized([string]$Php) {
    $required = @(
        'yii',
        'frontend\web\index.php',
        'backend\web\index.php',
        'frontend\config\main-local.php',
        'backend\config\main-local.php',
        'common\config\main-local.php',
        'frontend\config\params-local.php',
        'backend\config\params-local.php',
        'common\config\params-local.php'
    )
    $missing = @($required | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $ProjectRoot $_))
    })
    if ($missing.Count -eq 0) {
        Write-Ok 'Yii local files are initialized'
        return
    }

    Write-Step 'Generating missing Yii local files without overwriting existing ones'
    $initOutput = $null
    Push-Location $ProjectRoot
    try {
        $initOutput = & $Php init --env=Development --overwrite=n 2>&1
        if ($LASTEXITCODE -ne 0) {
            foreach ($line in $initOutput) {
                Write-Host ([string]$line)
            }
            throw 'Yii initialization failed.'
        }
    } finally {
        Pop-Location
    }
    Write-Ok 'Yii local files are initialized'
}

function Set-DatabaseEnvironment([hashtable]$Settings) {
    $env:WC_DB_USE_ENV = '1'
    $env:WC_DB_HOST = $Settings.host
    $env:WC_DB_PORT = [string]$Settings.port
    $env:WC_DB_NAME = $Settings.database
    $env:WC_DB_USER = $Settings.username
    $env:WC_DB_PASSWORD = $Settings.password
}

function Invoke-DatabaseHelper([string]$Php, [string]$Action, [switch]$Reset) {
    $toolArgs = @($DatabaseHelper, $Action)
    if ($Reset) {
        $toolArgs += '--reset'
    }
    $output = & $Php @toolArgs 2>&1
    $exitCode = $LASTEXITCODE
    $jsonLine = $output |
        ForEach-Object { [string]$_ } |
        Where-Object { $_.TrimStart().StartsWith('{') } |
        Select-Object -Last 1
    if ([string]::IsNullOrWhiteSpace($jsonLine)) {
        throw ("Database helper did not return JSON. Output: " + (($output | ForEach-Object { [string]$_ }) -join ' '))
    }

    try {
        $data = $jsonLine | ConvertFrom-Json
    } catch {
        throw "Unable to parse database helper output: $jsonLine"
    }
    if ($exitCode -ne 0 -or -not [bool]$data.ok) {
        throw [string]$data.error
    }
    if ($null -ne $data.warnings) {
        foreach ($warning in @($data.warnings)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$warning)) {
                Write-Warn ([string]$warning)
            }
        }
    }
    return $data
}

function Read-DatabasePassword([string]$Prompt = 'MySQL password') {
    if ($DbPasswordWasProvided) {
        return $DbPassword
    }
    if ($null -ne $env:WC_DB_PASSWORD) {
        return [string]$env:WC_DB_PASSWORD
    }
    if ($NonInteractive) {
        throw 'Database password is required. Set WC_DB_PASSWORD or pass -DbPassword.'
    }

    $secure = Read-Host $Prompt -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
}

function Read-DatabaseTextField([string]$Label, [string]$DefaultValue, [string]$Pattern, [string]$InvalidMessage) {
    while ($true) {
        $entered = Read-Host "$Label [$DefaultValue]"
        if ([string]::IsNullOrWhiteSpace($entered)) {
            $entered = $DefaultValue
        }
        $entered = $entered.Trim()
        if ($entered -match $Pattern) {
            return $entered
        }
        Write-Warn $InvalidMessage
    }
}

function Read-DatabasePort([int]$DefaultPort) {
    while ($true) {
        $entered = Read-Host "MySQL port [$DefaultPort]"
        if ([string]::IsNullOrWhiteSpace($entered)) {
            return $DefaultPort
        }
        $entered = $entered.Trim()
        if ($entered -match '^\d{1,5}$') {
            $port = [int]$entered
            if ($port -ge 1 -and $port -le 65535) {
                return $port
            }
        }
        Write-Warn 'Port must be a number between 1 and 65535.'
    }
}

function Read-DatabaseSettings([hashtable]$Defaults = $null) {
    $defaultHost = if ($DbHostWasProvided -and -not [string]::IsNullOrWhiteSpace($DbHost)) { $DbHost } else { 'localhost' }
    $defaultPort = if ($DbPortWasProvided) { [int]$DbPort } else { 3306 }
    $defaultName = if ($DbNameWasProvided -and -not [string]::IsNullOrWhiteSpace($DbName)) { $DbName } else { 'worldcup' }
    $defaultUser = if ($DbUserWasProvided -and -not [string]::IsNullOrWhiteSpace($DbUser)) { $DbUser } else { 'root' }
    $defaultPassword = ''
    $detected = $false

    if ($null -ne $Defaults) {
        if (-not $DbHostWasProvided -and -not [string]::IsNullOrWhiteSpace([string]$Defaults.host)) { $defaultHost = [string]$Defaults.host }
        if (-not $DbPortWasProvided -and $null -ne $Defaults.port -and [int]$Defaults.port -gt 0) { $defaultPort = [int]$Defaults.port }
        if (-not $DbNameWasProvided -and -not [string]::IsNullOrWhiteSpace([string]$Defaults.database)) { $defaultName = [string]$Defaults.database }
        if (-not $DbUserWasProvided -and -not [string]::IsNullOrWhiteSpace([string]$Defaults.username)) { $defaultUser = [string]$Defaults.username }
        if ($null -ne $Defaults.password) { $defaultPassword = [string]$Defaults.password }
        $detected = [bool]$Defaults.detected
    }

    if ($NonInteractive) {
        $hostValue = $defaultHost
        $portValue = [int]$defaultPort
        $nameValue = $defaultName
        $userValue = $defaultUser
        if ($DbPasswordWasProvided) {
            $passwordValue = $DbPassword
        } elseif ($null -ne $env:WC_DB_PASSWORD) {
            $passwordValue = [string]$env:WC_DB_PASSWORD
        } elseif ($detected) {
            $passwordValue = $defaultPassword
        } else {
            throw 'Database password is required. Set WC_DB_PASSWORD or pass -DbPassword.'
        }
    } else {
        $hostValue = if ($DbHostWasProvided -and -not [string]::IsNullOrWhiteSpace($DbHost)) { $DbHost } else {
            Read-DatabaseTextField 'MySQL host' $defaultHost '^[A-Za-z0-9_.:-]+$' 'Host may only contain letters, numbers, dots, underscores, colons and dashes.'
        }
        $portValue = if ($DbPortWasProvided) { [int]$DbPort } else { Read-DatabasePort $defaultPort }
        $nameValue = if ($DbNameWasProvided -and -not [string]::IsNullOrWhiteSpace($DbName)) { $DbName } else {
            Read-DatabaseTextField 'Database name' $defaultName '^[A-Za-z0-9_]+$' 'Database name may only contain letters, numbers and underscores.'
        }
        $userValue = if ($DbUserWasProvided -and -not [string]::IsNullOrWhiteSpace($DbUser)) { $DbUser } else {
            Read-DatabaseTextField 'MySQL user' $defaultUser '^[^\r\n]+$' 'User name cannot be empty or contain line breaks.'
        }
        $passwordPrompt = if ($detected -and $defaultPassword -eq '') { 'MySQL password (detected empty; press Enter)' } else { 'MySQL password' }
        $passwordValue = Read-DatabasePassword $passwordPrompt
    }

    return @{
        host = $hostValue
        port = [int]$portValue
        database = $nameValue
        username = $userValue
        password = $passwordValue
        detected = $detected
    }
}

function Show-MysqlServices {
    $services = @(Get-Service -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'mysql|maria' -or $_.DisplayName -match 'mysql|maria' })
    if ($services.Count -gt 0) {
        foreach ($service in $services) {
            Write-Host ("  Service: {0} [{1}]" -f $service.Name, $service.Status)
        }
        Write-Host '  Start the service (or the XAMPP MySQL/MariaDB module) and try again.'
    } else {
        Write-Host '  No MySQL/MariaDB Windows service was found.'
        Write-Host '  If you use XAMPP, start MySQL/MariaDB from the XAMPP Control Panel and try again.'
    }
}

function Test-DatabaseSettings([string]$Php, [hashtable]$Settings) {
    try {
        Set-DatabaseEnvironment $Settings
        return Invoke-DatabaseHelper $Php 'status'
    } catch {
        if ($Settings.host -eq 'localhost') {
            $Settings.host = '127.0.0.1'
            try {
                Set-DatabaseEnvironment $Settings
                $status = Invoke-DatabaseHelper $Php 'status'
                Write-Warn 'Connected through 127.0.0.1 instead of localhost.'
                return $status
            } catch {
                # Report the original connection failure below.
            }
        }
        Show-MysqlServices
        throw
    }
}

function Apply-DatabaseConfiguration([string]$Php) {
    Push-Location $ProjectRoot
    try {
        & $Php (Join-Path $ProjectRoot 'tools\apply-db-config.php')
        if ($LASTEXITCODE -ne 0) {
            throw 'Unable to write common/config/main-local.php.'
        }
    } finally {
        Pop-Location
    }
}

function Apply-RuntimeConfiguration([string]$Php, [int]$Port) {
    $env:WC_FRONTEND_PORT = [string]$Port
    Push-Location $ProjectRoot
    try {
        & $Php (Join-Path $ProjectRoot 'tools\apply-runtime-config.php')
        if ($LASTEXITCODE -ne 0) {
            throw 'Unable to write common/config/params-local.php.'
        }
    } finally {
        Pop-Location
    }
}

function Check-WorkFiles([string]$Php) {
    Push-Location $ProjectRoot
    try {
        & $Php (Join-Path $ProjectRoot 'tools\check-work-files.php')
        if ($LASTEXITCODE -ne 0) {
            throw 'Work record/file consistency check failed.'
        }
    } finally {
        Pop-Location
    }
}

function Test-DefaultDatabaseConfig([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }
    try {
        $text = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    } catch {
        return $false
    }
    return ($text -match 'dbname=yii2advanced')
}

function Find-DetectedDatabase([string]$Php) {
    $ports = @($DbPort, 3306) | Select-Object -Unique
    foreach ($port in $ports) {
        foreach ($hostName in @('localhost', '127.0.0.1')) {
            $candidate = @{
                host = $hostName
                port = [int]$port
                database = $DbName
                username = 'root'
                password = ''
                detected = $true
            }
            try {
                Set-DatabaseEnvironment $candidate
                $status = Invoke-DatabaseHelper $Php 'status'
                return [pscustomobject]@{
                    Settings = $candidate
                    Status = $status
                }
            } catch {
                # Try the next candidate.
            }
        }
    }
    return $null
}

function Connect-WithRetry([string]$Php, [hashtable]$Settings) {
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            $status = Test-DatabaseSettings $Php $Settings
            return [pscustomobject]@{
                Settings = $Settings
                Status = $status
            }
        } catch {
            Write-Fail $_.Exception.Message
            if ($NonInteractive) {
                throw
            }
            if ($attempt -ge 5) {
                throw 'Database connection failed after 5 attempts.'
            }
            $answer = Read-Host 'Re-enter database settings? [Y/n]'
            if ($answer -match '^[Nn]') {
                throw
            }
            $Settings = Read-DatabaseSettings $Settings
        }
    }
}

function Show-InstallSummary([hashtable]$Settings, $Status, [string]$Action) {
    Write-Step 'Installation summary'
    Write-Host ("  Database : {0}@{1}:{2}/{3}" -f $Settings.username, $Settings.host, $Settings.port, $Settings.database)
    if ($null -ne $Status -and -not [string]::IsNullOrWhiteSpace([string]$Status.serverVersion)) {
        Write-Host ("  Server   : {0}" -f $Status.serverVersion)
    }
    Write-Host ("  Action   : {0}" -f $Action)
    Write-Host ("  Frontend : http://localhost:{0}/ (auto-shift if busy)" -f $FrontendPort)
    Write-Host ("  Backend  : http://localhost:{0}/site/login (auto-shift if busy)" -f $BackendPort)
    Write-Host '  Accounts : admin / admin123, demo / admin123 (course demo only)'
    Write-Host '  Data     : 1986-2026 World Cup data, 2026 squads, Chinese player names, demo news/comments, work seeds'
    Write-Host ("  Logs     : {0}" -f $StateDirectory)
}

function Resolve-IncompleteDatabase([string]$Php, [hashtable]$Settings, $Status) {
    $missing = @($Status.missingTables) -join ', '
    Write-Warn ("Database '{0}' already has {1} table(s), but it is not this project's schema. Missing: {2}" -f `
        $Settings.database, $Status.tableCount, $missing)
    Write-Host '  Enter a different database name. Host, port and user stay unchanged.'

    $password = if ($null -ne $Settings.password) { [string]$Settings.password } else { $null }
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        $entered = Read-Host 'New database name (or press Enter to quit)'
        if ([string]::IsNullOrWhiteSpace($entered)) {
            throw 'Installation cancelled.'
        }
        $entered = $entered.Trim()
        if ($entered -notmatch '^[A-Za-z0-9_]+$') {
            Write-Warn 'Database name may only contain letters, numbers and underscores.'
            continue
        }
        if ($entered -eq [string]$Settings.database) {
            Write-Warn 'Please choose a database name different from the current one.'
            continue
        }
        if ($null -eq $password) {
            $password = Read-DatabasePassword
        }
        $newSettings = @{
            host = [string]$Settings.host
            port = [int]$Settings.port
            database = $entered
            username = [string]$Settings.username
            password = $password
            detected = $false
        }
        try {
            $newStatus = Test-DatabaseSettings $Php $newSettings
        } catch {
            Write-Fail $_.Exception.Message
            $password = $null
            continue
        }
        if ([int]$newStatus.tableCount -gt 0 -and -not [bool]$newStatus.schemaReady) {
            Write-Warn ("Database '{0}' also has {1} table(s) but is not this project's schema." -f `
                $entered, $newStatus.tableCount)
            continue
        }
        return [pscustomobject]@{
            Settings = $newSettings
            Status = $newStatus
        }
    }
    throw 'No usable database name was entered.'
}

function Prepare-Database([string]$Php, [string]$Operation) {
    $configPath = Join-Path $ProjectRoot 'common\config\main-local.php'
    $hasConfig = Test-Path -LiteralPath $configPath -PathType Leaf
    $isTemplateConfig = $hasConfig -and (Test-DefaultDatabaseConfig $configPath)
    $explicitSettings = $DbHostWasProvided -or $DbPasswordWasProvided -or $DbPortWasProvided `
        -or $DbNameWasProvided -or $DbUserWasProvided `
        -or $null -ne $env:WC_DB_HOST -or $null -ne $env:WC_DB_USER

    $usingEnvironment = $false
    $status = $null
    $settings = $null

    if ($explicitSettings) {
        $settings = Read-DatabaseSettings
        $result = Connect-WithRetry $Php $settings
        $settings = $result.Settings
        $status = $result.Status
        $usingEnvironment = $true
    } elseif ($hasConfig -and -not $isTemplateConfig) {
        try {
            $status = Invoke-DatabaseHelper $Php 'status'
            $settings = @{
                host = [string]$status.host
                port = [int]$status.port
                database = [string]$status.database
                username = [string]$status.username
                password = $null
                detected = $false
            }
        } catch {
            if ($NonInteractive) {
                Show-MysqlServices
                throw
            }
            Write-Warn "Existing database configuration failed: $($_.Exception.Message)"
            $answer = Read-Host 'Enter new database settings now? [Y/n]'
            if ($answer -match '^[Nn]') {
                throw
            }
            $settings = Read-DatabaseSettings
            $result = Connect-WithRetry $Php $settings
            $settings = $result.Settings
            $status = $result.Status
            $usingEnvironment = $true
        }
    } else {
        if ($isTemplateConfig) {
            Write-Warn 'Ignoring the Yii template database configuration (yii2advanced); it is not a configured project database.'
        }
        $detected = Find-DetectedDatabase $Php
        $detectedSettings = if ($null -ne $detected) { $detected.Settings } else { $null }
        if ($null -ne $detected) {
            Write-Ok ("Detected local MySQL/MariaDB at {0}:{1} (user root, empty password)." -f `
                $detected.Settings.host, $detected.Settings.port)
            if (-not $NonInteractive) {
                Write-Host '  Press Enter to accept the detected defaults, or type your own values. The database name can be changed.'
            }
        } elseif (-not $NonInteractive) {
            Write-Warn 'No local MySQL/MariaDB with root and an empty password was detected. Please enter the connection settings.'
        }
        $settings = Read-DatabaseSettings $detectedSettings
        $result = Connect-WithRetry $Php $settings
        $settings = $result.Settings
        $status = $result.Status
        $usingEnvironment = $true
    }

    if ([string]$status.username -eq 'root') {
        Write-Warn 'Using MySQL root for a local course demo. Use a restricted database account for shared environments.'
    }

    if ($Operation -eq 'doctor') {
        return $status
    }

    if ($Operation -ne 'reset' -and [bool]$status.databaseExists -and [int]$status.tableCount -gt 0 -and -not [bool]$status.schemaReady) {
        if ($NonInteractive) {
            throw ("Database '{0}' already has {1} table(s) but is not this project's schema. Choose another database name or run deploy.bat reset." -f `
                $settings.database, $status.tableCount)
        }
        $result = Resolve-IncompleteDatabase $Php $settings $status
        $settings = $result.Settings
        $status = $result.Status
        $usingEnvironment = $true
    }

    $isReset = $Operation -eq 'reset'
    if ($isReset) {
        Write-Warn ("Reset target: {0}@{1}:{2}/{3}" -f `
            $status.username, $status.host, $status.port, $status.database)
        Write-Warn 'No automatic SQL backup is created. Back up important data before continuing.'
        $backupHint = Join-Path $StateDirectory ('before-reset-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.sql')
        Write-Host "Suggested backup file if you use mysqldump: $backupHint"
        Show-InstallSummary $settings $status 'Drop and recreate project tables, then import all data'
        if (-not $ConfirmReset) {
            if ($NonInteractive) {
                throw 'Reset requires -ConfirmReset in non-interactive mode.'
            }
            $confirmation = Read-Host 'This will drop and recreate project tables. Type RESET to continue'
            if ($confirmation -cne 'RESET') {
                throw 'Reset cancelled.'
            }
        }
        Write-Step 'Resetting database and importing data (this may take 10-30 seconds)'
        $installStatus = Invoke-DatabaseHelper $Php 'install' -Reset
    } elseif ([bool]$status.schemaReady -and [int]$status.tableCount -gt 0) {
        Write-Ok ("Database '{0}' already contains this project's schema ({1} tables). Existing data will be kept." -f `
            $settings.database, $status.tableCount)
        Show-InstallSummary $settings $status 'Keep existing data and synchronize work seeds'
        Write-Step 'Synchronizing work seeds'
        $installStatus = Invoke-DatabaseHelper $Php 'install'
    } else {
        Show-InstallSummary $settings $status 'Create database and import all data'
        if (-not $NonInteractive) {
            $answer = Read-Host 'Continue? [Y/n]'
            if ($answer -match '^[Nn]') {
                Write-Host 'Installation cancelled.'
                exit 0
            }
        }
        Write-Step 'Creating database and importing data (this may take 10-30 seconds)'
        $installStatus = Invoke-DatabaseHelper $Php 'install'
    }

    if ($usingEnvironment) {
        Apply-DatabaseConfiguration $Php
    }

    Write-Ok ("Database ready: {0} tables, {1} work record(s), {2} work seed file(s) at {3}@{4}:{5}/{6}" -f `
        $installStatus.tableCount, $installStatus.workRecords, $installStatus.workSeedFiles, `
        $settings.username, $settings.host, $settings.port, $settings.database)
    Check-WorkFiles $Php
    return $installStatus
}

function Test-PortAvailable([int]$Port) {
    $listener = $null
    try {
        $listener = New-Object System.Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
        $listener.Start()
        return $true
    } catch {
        return $false
    } finally {
        if ($null -ne $listener) {
            try { $listener.Stop() } catch { }
        }
    }
}

function Find-AvailablePort([int]$PreferredPort) {
    for ($port = $PreferredPort; $port -lt ($PreferredPort + 20) -and $port -le 65535; $port++) {
        if (Test-PortAvailable $port) {
            return $port
        }
    }
    throw "No free port found near $PreferredPort."
}

function Test-HttpEndpoint([string]$Url) {
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 4 -MaximumRedirection 5
        return ($response.StatusCode -ge 200 -and $response.StatusCode -lt 400)
    } catch {
        return $false
    }
}

function Test-HttpContent([string]$Url, [string[]]$ExpectedText) {
    try {
        $response = Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 6 -MaximumRedirection 5
        if ($response.StatusCode -lt 200 -or $response.StatusCode -ge 400) {
            return $false
        }
        foreach ($text in $ExpectedText) {
            if (-not $response.Content.Contains($text)) {
                return $false
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Test-ServerLogsForFatalError {
    foreach ($log in @('frontend.err.log', 'backend.err.log')) {
        $path = Join-Path $StateDirectory $log
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $content = Get-Content -LiteralPath $path -Raw -ErrorAction SilentlyContinue
            if ($content -match '(?i)Fatal error|Uncaught|PHP Parse error') {
                return $false
            }
        }
    }
    return $true
}

function Wait-HttpEndpoint([string]$Url, [int]$TimeoutSeconds = 30) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-HttpEndpoint $Url) {
            return $true
        }
        Start-Sleep -Milliseconds 700
    }
    return $false
}

function Get-State {
    if (-not (Test-Path -LiteralPath $StatePath -PathType Leaf)) {
        return $null
    }
    try {
        return Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        return $null
    }
}

function Stop-ProcessTree([int]$ProcessId) {
    if ($ProcessId -le 0) {
        return
    }
    $children = Get-CimInstance Win32_Process -Filter "ParentProcessId = $ProcessId" -ErrorAction SilentlyContinue
    foreach ($child in $children) {
        Stop-ProcessTree ([int]$child.ProcessId)
    }
    Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
}

function Test-ManagedProcess($State, [string]$Kind) {
    $processId = [int]$State."${Kind}Pid"
    $port = [int]$State."${Kind}Port"
    $docroot = if ($Kind -eq 'frontend') { 'frontend/web' } else { 'backend/web' }
    $process = Get-CimInstance Win32_Process -Filter "ProcessId = $processId" -ErrorAction SilentlyContinue
    if ($null -eq $process -or $process.Name -ne 'php.exe') {
        return $false
    }
    $command = [string]$process.CommandLine
    return $command.Contains('-S') `
        -and $command.Contains("localhost:$port") `
        -and $command.Contains($docroot) `
        -and $command.Contains([string]$State.phpPath)
}

function Stop-App {
    $state = Get-State
    if ($null -eq $state) {
        Write-Warn 'No managed local servers are recorded.'
        return
    }

    if (Test-ManagedProcess $state 'frontend') {
        Stop-ProcessTree ([int]$state.frontendPid)
    } else {
        Write-Warn 'Frontend PID does not match the recorded project command; it was not stopped.'
    }
    if (Test-ManagedProcess $state 'backend') {
        Stop-ProcessTree ([int]$state.backendPid)
    } else {
        Write-Warn 'Backend PID does not match the recorded project command; it was not stopped.'
    }
    Remove-Item -LiteralPath $StatePath -Force -ErrorAction SilentlyContinue
    Write-Ok 'Frontend and backend servers stopped'
}

function Show-AppStatus {
    $state = Get-State
    if ($null -eq $state) {
        Write-Host 'Managed servers: not running'
        return $false
    }

    $frontOk = Test-HttpEndpoint ([string]$state.frontendUrl)
    $backOk = Test-HttpEndpoint ([string]$state.backendUrl)
    $frontText = if ($frontOk) { 'OK' } else { 'DOWN' }
    $backText = if ($backOk) { 'OK' } else { 'DOWN' }
    Write-Host ("Frontend: {0} [{1}] pid={2}" -f $state.frontendUrl, $frontText, $state.frontendPid)
    Write-Host ("Backend:  {0} [{1}] pid={2}" -f $state.backendUrl, $backText, $state.backendPid)
    return ($frontOk -and $backOk)
}

function Show-LogTail {
    foreach ($log in @('frontend.err.log', 'backend.err.log', 'frontend.out.log', 'backend.out.log')) {
        $path = Join-Path $StateDirectory $log
        if ((Test-Path -LiteralPath $path -PathType Leaf) -and (Get-Item -LiteralPath $path).Length -gt 0) {
            Write-Host "`n--- $log ---" -ForegroundColor DarkYellow
            Get-Content -LiteralPath $path -Tail 20
        }
    }
}

function Start-App([string]$Php) {
    $existing = Get-State
    if ($null -ne $existing -and (Show-AppStatus)) {
        Write-Ok 'Servers are already running'
        return
    }
    if ($null -ne $existing) {
        Stop-App
    }
    if (-not (Test-Path -LiteralPath (Join-Path $ProjectRoot 'common\config\main-local.php') -PathType Leaf)) {
        throw 'Database configuration is missing. Run deploy.bat auto first.'
    }

    New-Item -ItemType Directory -Path $StateDirectory -Force | Out-Null
    $actualFrontendPort = Find-AvailablePort $FrontendPort
    $actualBackendPort = Find-AvailablePort $BackendPort
    if ($actualFrontendPort -ne $FrontendPort) {
        Write-Warn "Port $FrontendPort is busy; frontend will use $actualFrontendPort."
    }
    if ($actualBackendPort -ne $BackendPort) {
        Write-Warn "Port $BackendPort is busy; backend will use $actualBackendPort."
    }
    if ($actualFrontendPort -eq $actualBackendPort) {
        $actualBackendPort = Find-AvailablePort ($actualBackendPort + 1)
    }

    Apply-RuntimeConfiguration $Php $actualFrontendPort
    $frontendUrl = "http://localhost:$actualFrontendPort"
    $backendUrl = "http://localhost:$actualBackendPort/site/login"

    $frontOutput = Join-Path $StateDirectory 'frontend.out.log'
    $frontError = Join-Path $StateDirectory 'frontend.err.log'
    $backOutput = Join-Path $StateDirectory 'backend.out.log'
    $backError = Join-Path $StateDirectory 'backend.err.log'
    foreach ($log in @($frontOutput, $frontError, $backOutput, $backError)) {
        Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
    }

    Write-Step 'Starting frontend and backend'
    $frontend = $null
    $backend = $null
    $serverArgs = @('-d', 'upload_max_filesize=20M', '-d', 'post_max_size=24M')
    if ($script:LoadIntl) {
        $serverArgs += @('-d', 'extension=intl')
        Write-Warn 'intl is enabled only for these built-in servers. Enable ext/intl in php.ini for Apache or manual PHP usage.'
    }
    try {
        $frontend = Start-Process -FilePath $Php `
            -ArgumentList ($serverArgs + @(
                '-S', "localhost:$actualFrontendPort",
                '-t', 'frontend/web'
            )) `
            -WorkingDirectory $ProjectRoot -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $frontOutput -RedirectStandardError $frontError
        $backend = Start-Process -FilePath $Php `
            -ArgumentList ($serverArgs + @(
                '-S', "localhost:$actualBackendPort",
                '-t', 'backend/web'
            )) `
            -WorkingDirectory $ProjectRoot -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $backOutput -RedirectStandardError $backError
    } catch {
        if ($null -ne $frontend) { Stop-ProcessTree ([int]$frontend.Id) }
        if ($null -ne $backend) { Stop-ProcessTree ([int]$backend.Id) }
        throw 'Unable to start PHP servers.'
    }

    $state = [ordered]@{
        frontendPid = $frontend.Id
        backendPid = $backend.Id
        frontendPort = $actualFrontendPort
        backendPort = $actualBackendPort
        frontendUrl = "$frontendUrl/"
        backendUrl = $backendUrl
        startedAt = (Get-Date).ToString('o')
        phpPath = $Php
        projectRoot = $ProjectRoot
    }
    $state | ConvertTo-Json | Set-Content -LiteralPath $StatePath -Encoding UTF8

    if (-not (Wait-HttpEndpoint "$frontendUrl/") -or -not (Wait-HttpEndpoint $backendUrl)) {
        Stop-App
        Show-LogTail
        throw 'Servers started but the pages did not become healthy.'
    }
    if (-not (Test-HttpContent "$frontendUrl/" @('site-brand-name'))) {
        Stop-App
        Show-LogTail
        throw 'Frontend returned a response but did not contain the expected site title.'
    }
    if (-not (Test-HttpContent $backendUrl @('backend-login', 'login-form'))) {
        Stop-App
        Show-LogTail
        throw 'Backend route /site/login did not return the expected login form.'
    }
    if (-not (Test-ServerLogsForFatalError)) {
        Stop-App
        Show-LogTail
        throw 'A fatal PHP error was written to the server error log.'
    }

    Write-Ok 'Deployment completed and both pages returned HTTP success'
    Write-Host "Frontend: $frontendUrl/"
    Write-Host "Backend:  $backendUrl"
    Write-Host 'Demo admin: admin / admin123 (course demo only)'
    Write-Host "Logs:     $StateDirectory"
}

function Invoke-Doctor([string]$Php) {
    Assert-PhpEnvironment $Php
    Ensure-Vendor
    Assert-DeploymentFiles
    Ensure-WritableDirectories

    $configPath = Join-Path $ProjectRoot 'common\config\main-local.php'
    $hasConfig = Test-Path -LiteralPath $configPath -PathType Leaf
    $isTemplateConfig = $hasConfig -and (Test-DefaultDatabaseConfig $configPath)

    if ($hasConfig -and -not $isTemplateConfig) {
        try {
            $status = Invoke-DatabaseHelper $Php 'status'
            Write-Ok ("Database {0}; database {1}; {2} tables" -f `
                $status.serverVersion, $status.database, $status.tableCount)
            if ([string]$status.username -eq 'root') {
                Write-Warn 'Database uses root; this is acceptable only for local coursework.'
            }
            if (-not [bool]$status.schemaReady) {
                Write-Warn 'Database schema is incomplete; deploy.bat auto will ask for another database name or use reset.'
            }
            Check-WorkFiles $Php
        } catch {
            Show-MysqlServices
            throw "Database check failed: $($_.Exception.Message)"
        }
    } else {
        if ($isTemplateConfig) {
            Write-Warn 'Yii template database configuration found (yii2advanced); deploy.bat auto will ignore it and ask for real settings.'
        }
        Write-Warn 'Database is not configured yet; deploy.bat auto will ask for connection details.'
        $detected = Find-DetectedDatabase $Php
        if ($null -ne $detected) {
            Write-Ok ("Detected local MySQL/MariaDB at {0}:{1} (user root, empty password)" -f `
                $detected.Settings.host, $detected.Settings.port)
        } else {
            Write-Warn 'No local MySQL/MariaDB with root and an empty password was detected.'
            Write-Host '  If you use XAMPP, start MySQL/MariaDB from the XAMPP Control Panel first.'
        }
    }

    foreach ($port in @($FrontendPort, $BackendPort)) {
        if (Test-PortAvailable $port) {
            Write-Ok "Port $port is available"
        } else {
            Write-Warn "Port $port is busy; automatic deployment will choose another port"
        }
    }
}

if ($env:OS -ne 'Windows_NT') {
    Write-Fail 'This deployment program supports Windows only.'
    exit 1
}

$normalized = $Command.ToLowerInvariant()
if ($check -or $normalized -in @('--check', '-check', 'check')) { $normalized = 'doctor' }
if ($stop -or $normalized -in @('--stop', '-stop')) { $normalized = 'stop' }
if ($status -or $normalized -in @('--status', '-status')) { $normalized = 'status' }
if ($normalized -notin @('auto', 'install', 'start', 'stop', 'status', 'doctor', 'reset')) {
    Write-Fail "Unknown command: $Command"
    Write-Host 'Use: auto | install | start | stop | status | doctor | reset'
    exit 2
}

try {
    if ($normalized -eq 'stop') {
        Stop-App
        exit 0
    }
    if ($normalized -eq 'status') {
        $healthy = Show-AppStatus
        if ($healthy) { exit 0 }
        exit 1
    }

    $PhpPath = Find-PhpExecutable
    if ($normalized -eq 'doctor') {
        Invoke-Doctor $PhpPath
        exit 0
    }

    $promptForIntl = $normalized -in @('auto', 'start', 'reset')
    Assert-PhpEnvironment $PhpPath -PromptForIntl:$promptForIntl
    Ensure-Vendor
    Assert-DeploymentFiles
    Ensure-WritableDirectories

    Ensure-YiiInitialized $PhpPath

    if ($normalized -eq 'start') {
        Start-App $PhpPath
        exit 0
    }

    $null = Prepare-Database $PhpPath $normalized
    if ($normalized -eq 'install') {
        Write-Ok 'Installation completed; servers were not started.'
        exit 0
    }
    Start-App $PhpPath
    exit 0
} catch {
    Write-Fail $_.Exception.Message
    exit 1
}
