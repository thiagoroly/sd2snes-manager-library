. (Join-Path $PSScriptRoot "common-e2e.ps1")
Assert-Node22
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"
$reportIndex = Join-Path $e2e "playwright-report\index.html"

if (-not (Test-Path (Join-Path $e2e "node_modules"))) {
    throw "Dependências ausentes. Execute .\tools\e2e\install-e2e.ps1 primeiro."
}
if (-not (Test-Path $reportIndex)) {
    throw "Relatório HTML não encontrado em $reportIndex. Execute .\tools\e2e\run-e2e.ps1 primeiro."
}

Push-Location $e2e
try {
    Invoke-NpmCommand -Arguments @("run", "report")
} finally {
    Pop-Location
}
