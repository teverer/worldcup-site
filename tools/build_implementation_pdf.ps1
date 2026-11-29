param(
    [string]$XeLaTeX = 'xelatex',
    [string]$OutputName = 'implementation-document.pdf'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$sourceDir = Join-Path $repoRoot 'docs\delivery'
$buildDir = Join-Path $sourceDir 'build'

$sources = @(Get-ChildItem -LiteralPath $sourceDir -Filter '*.tex' -File)
if ($sources.Count -ne 1) {
    throw "Expected exactly one .tex source in $sourceDir, found $($sources.Count)."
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
    & $engine.Source `
        -interaction=nonstopmode `
        -halt-on-error `
        -file-line-error `
        -output-directory=$buildDir `
        $sourceName
    if ($LASTEXITCODE -ne 0) {
        throw "First XeLaTeX pass failed with exit code $LASTEXITCODE."
    }

    & $engine.Source `
        -interaction=nonstopmode `
        -halt-on-error `
        -file-line-error `
        -output-directory=$buildDir `
        $sourceName
    if ($LASTEXITCODE -ne 0) {
        throw "Second XeLaTeX pass failed with exit code $LASTEXITCODE."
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

$submissionPdf = Join-Path $sourceDir $OutputName
Copy-Item -LiteralPath $builtPdf -Destination $submissionPdf -Force

Write-Host "PDF generated: $submissionPdf"
