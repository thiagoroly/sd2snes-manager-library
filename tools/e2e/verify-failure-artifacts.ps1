. (Join-Path $PSScriptRoot "common-e2e.ps1")
Assert-Node22
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"
$testResults = Join-Path $e2e "test-results"
$htmlReport = Join-Path $e2e "playwright-report\index.html"

if (-not (Test-Path (Join-Path $e2e "node_modules"))) {
    throw "Dependências ausentes. Execute .\tools\e2e\install-e2e.ps1 primeiro."
}

Remove-Item $testResults -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $e2e "playwright-report") -Recurse -Force -ErrorAction SilentlyContinue

$hadPreviousDiagnosticFlag = Test-Path Env:PW_E2E_DIAGNOSTIC_FAILURE
$previousDiagnosticFlag = $env:PW_E2E_DIAGNOSTIC_FAILURE
$env:PW_E2E_DIAGNOSTIC_FAILURE = "1"

$npmCommand = Get-E2eNpmCommand

Push-Location $e2e
try {
    & $npmCommand run test:diagnostics
    $diagnosticExitCode = $LASTEXITCODE
} finally {
    Pop-Location
    if ($hadPreviousDiagnosticFlag) {
        $env:PW_E2E_DIAGNOSTIC_FAILURE = $previousDiagnosticFlag
    } else {
        Remove-Item Env:PW_E2E_DIAGNOSTIC_FAILURE -ErrorAction SilentlyContinue
    }
}

if ($diagnosticExitCode -eq 0) {
    throw "A falha controlada terminou com sucesso inesperado; as evidências não foram realmente exercitadas."
}

$trace = Get-ChildItem $testResults -Recurse -File -Filter "trace.zip" -ErrorAction SilentlyContinue |
    Select-Object -First 1
$screenshot = Get-ChildItem $testResults -Recurse -File -Filter "*.png" -ErrorAction SilentlyContinue |
    Select-Object -First 1
$video = Get-ChildItem $testResults -Recurse -File -Filter "*.webm" -ErrorAction SilentlyContinue |
    Select-Object -First 1

$missing = @()
if (-not (Test-Path $htmlReport)) { $missing += "relatório HTML" }
if (-not $trace) { $missing += "trace.zip" }
if (-not $screenshot) { $missing += "screenshot PNG" }
if (-not $video) { $missing += "vídeo WebM" }
if ($missing.Count -gt 0) {
    throw "Falha controlada executada, mas faltam evidências: $($missing -join ', ')."
}

Write-Host "[OK] Falha controlada gerou relatório HTML, screenshot, vídeo e trace." -ForegroundColor Green
Write-Host "Relatório: $htmlReport"
Write-Host "Trace: $($trace.FullName)"
