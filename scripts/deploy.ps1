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

function Assert-PhpEnvironment([string]$Php) {
    $versionText = ((& $Php -r 'echo PHP_VERSION;' 2>$null) | ForEach-Object { [string]$_ }) -join ''
    $versionIdRaw = ((& $Php -r 'echo PHP_VERSION_ID;' 2>$null) | ForEach-Object { [string]$_ }) -join ''
    if ($versionText -match '(?i)(alpha|beta|rc|dev|snapshot)') {
        throw "A stable PHP release is required. Found pre-release version: $versionText"
    }
    if (-not ($versionIdRaw -match '^\d+$') -or [int]$versionIdRaw -lt 80200) {
        throw "PHP 8.2 or newer is required. Found: $versionText"
    }

    $extensions = Get-PhpExtensionStatus $Php
    $missing = @()
    foreach ($name in @('pdo_mysql', 'intl', 'mbstring', 'openssl', 'fileinfo')) {
        if (-not [bool]$extensions.$name) {
            $missing += $name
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

    Write-Ok "PHP $versionText; upload_max_filesize=$($limitParts[0]); post_max_size=$($limitParts[1])"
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
    Push-Location $ProjectRoot
    try {
        & $Php init --env=Development --overwrite=n
        if ($LASTEXITCODE -ne 0) {
            throw 'Yii initialization failed.'
        }
    } finally {
        Pop-Location
    }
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

function Read-DatabasePassword {
    if ($DbPasswordWasProvided) {
        return $DbPassword
    }
    if ($null -ne $env:WC_DB_PASSWORD) {
        return [string]$env:WC_DB_PASSWORD
    }
    if ($NonInteractive) {
        throw 'Database password is required. Set WC_DB_PASSWORD or pass -DbPassword.'
    }

    $secure = Read-Host 'MySQL password' -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
}

function Read-ValueOrDefault([string]$Label, [string]$Current, [string]$DefaultValue) {
    if (-not [string]::IsNullOrWhiteSpace($Current)) {
        return $Current
    }
    $entered = Read-Host "$Label [$DefaultValue]"
    if ([string]::IsNullOrWhiteSpace($entered)) {
        return $DefaultValue
    }
    return $entered.Trim()
}

function Read-DatabaseSettings {
    if ($NonInteractive) {
        $hostValue = if ([string]::IsNullOrWhiteSpace($DbHost)) { 'localhost' } else { $DbHost }
        $nameValue = if ([string]::IsNullOrWhiteSpace($DbName)) { 'worldcup' } else { $DbName }
        $userValue = if ([string]::IsNullOrWhiteSpace($DbUser)) { 'root' } else { $DbUser }
    } else {
        $hostValue = Read-ValueOrDefault 'MySQL host' $DbHost 'localhost'
        $portDefault = [string]$DbPort
        $portEntered = Read-ValueOrDefault 'MySQL port' '' $portDefault
        $DbPort = [int]$portEntered
        $nameValue = Read-ValueOrDefault 'Database name' $DbName 'worldcup'
        $userValue = Read-ValueOrDefault 'MySQL user' $DbUser 'root'
    }

    return @{
        host = $hostValue
        port = [int]$DbPort
        database = $nameValue
        username = $userValue
        password = Read-DatabasePassword
    }
}

function Show-MysqlServices {
    $services = @(Get-Service -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match 'mysql|maria' -or $_.DisplayName -match 'mysql|maria' })
    if ($services.Count -gt 0) {
        foreach ($service in $services) {
            Write-Host ("  Service: {0} [{1}]" -f $service.Name, $service.Status)
        }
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

function Prepare-Database([string]$Php, [string]$Operation) {
    $configPath = Join-Path $ProjectRoot 'common\config\main-local.php'
    $hasConfig = Test-Path -LiteralPath $configPath -PathType Leaf
    $explicitSettings = $DbHostWasProvided -or $DbPasswordWasProvided `
        -or $null -ne $env:WC_DB_HOST -or $null -ne $env:WC_DB_USER

    $usingEnvironment = $false
    $status = $null

    if ($explicitSettings -or -not $hasConfig) {
        $settings = Read-DatabaseSettings
        $status = Test-DatabaseSettings $Php $settings
        $usingEnvironment = $true
    } else {
        try {
            $status = Invoke-DatabaseHelper $Php 'status'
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
            $status = Test-DatabaseSettings $Php $settings
            $usingEnvironment = $true
        }
    }

    if ([string]$status.username -eq 'root') {
        Write-Warn 'Using MySQL root for a local course demo. Use a restricted database account for shared environments.'
    }

    if ($Operation -eq 'doctor') {
        return $status
    }

    if ($Operation -eq 'reset') {
        Write-Warn ("Reset target: {0}@{1}:{2}/{3}" -f `
            $status.username, $status.host, $status.port, $status.database)
        Write-Warn 'No automatic SQL backup is created. Back up important data before continuing.'
        $backupHint = Join-Path $StateDirectory ('before-reset-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.sql')
        Write-Host "Suggested backup file if you use mysqldump: $backupHint"
        if (-not $ConfirmReset) {
            if ($NonInteractive) {
                throw 'Reset requires -ConfirmReset in non-interactive mode.'
            }
            $confirmation = Read-Host 'This will drop and recreate project tables. Type RESET to continue'
            if ($confirmation -cne 'RESET') {
                throw 'Reset cancelled.'
            }
        }
        $installStatus = Invoke-DatabaseHelper $Php 'install' -Reset
    } else {
        $installStatus = Invoke-DatabaseHelper $Php 'install'
    }

    if ($usingEnvironment) {
        Apply-DatabaseConfiguration $Php
    }

    Write-Ok ("Database ready: {0} tables, {1} work record(s), {2} work seed file(s)" -f `
        $installStatus.tableCount, $installStatus.workRecords, $installStatus.workSeedFiles)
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
    try {
        $frontend = Start-Process -FilePath $Php `
            -ArgumentList @(
                '-d', 'upload_max_filesize=20M',
                '-d', 'post_max_size=24M',
                '-S', "localhost:$actualFrontendPort",
                '-t', 'frontend/web'
            ) `
            -WorkingDirectory $ProjectRoot -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $frontOutput -RedirectStandardError $frontError
        $backend = Start-Process -FilePath $Php `
            -ArgumentList @(
                '-d', 'upload_max_filesize=20M',
                '-d', 'post_max_size=24M',
                '-S', "localhost:$actualBackendPort",
                '-t', 'backend/web'
            ) `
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
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $status = Invoke-DatabaseHelper $Php 'status'
            Write-Ok ("Database {0}; database {1}; {2} tables" -f `
                $status.serverVersion, $status.database, $status.tableCount)
            if ([string]$status.username -eq 'root') {
                Write-Warn 'Database uses root; this is acceptable only for local coursework.'
            }
            Check-WorkFiles $Php
        } catch {
            Show-MysqlServices
            throw "Database check failed: $($_.Exception.Message)"
        }
    } else {
        Write-Warn 'Database is not configured yet; deploy.bat auto will prompt for connection details.'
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

    Assert-PhpEnvironment $PhpPath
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
