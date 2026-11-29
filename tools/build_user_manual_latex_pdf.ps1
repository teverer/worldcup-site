param(
    [string]$XeLaTeX = 'xelatex',
    [string]$OutputName = 'user-manual.pdf'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$sourceDir = Join-Path $repoRoot 'docs\delivery'
$buildDir = Join-Path $sourceDir 'build-user-manual'

$sources = @(
    Get-ChildItem -LiteralPath $sourceDir -Filter '*.tex' -File |
        Where-Object {
            $content = Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8
            $content.Contains('\newcommand{\manualimage}')
        }
)
if ($sources.Count -ne 1) {
    throw "Expected one user-manual LaTeX source in $sourceDir, found $($sources.Count)."
}

$sourcePath = $sources[0].FullName
$sourceName = $sources[0].Name
$engine = Get-Command $XeLaTeX -ErrorAction SilentlyContinue
if ($null -eq $engine) {
    throw 'XeLaTeX was not found. Install a Chinese-capable TeX distribution and ensure xelatex is on PATH.'
}

New-Item -ItemType Directory -Path $buildDir -Force | Out-Null

Push-Location $sourceDir
try {
    foreach ($pass in 1..2) {
        & $engine.Source `
            -interaction=nonstopmode `
            -halt-on-error `
            -file-line-error `
            -output-directory=$buildDir `
            $sourceName
        if ($LASTEXITCODE -ne 0) {
            throw "XeLaTeX pass $pass failed with exit code $LASTEXITCODE."
        }
    }
}
finally {
    Pop-Location
}

$builtPdfName = [System.IO.Path]::GetFileNameWithoutExtension($sourceName) + '.pdf'
$builtPdf = Join-Path $buildDir $builtPdfName
if (-not (Test-Path -LiteralPath $builtPdf)) {
    throw "Expected PDF was not generated: $builtPdf"
}

$targetPdf = Join-Path $sourceDir $OutputName
Copy-Item -LiteralPath $builtPdf -Destination $targetPdf -Force
Write-Host "PDF generated: $targetPdf"
