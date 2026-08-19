param(
    [switch]$SkipBrowser
)

. (Join-Path $PSScriptRoot "common-e2e.ps1")
Assert-Node22
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"

Push-Location $e2e
try {
    Invoke-NpmCommand -Arguments @("ci", "--no-audit", "--no-fund")
    if (-not $SkipBrowser) {
        Invoke-NpmCommand -Arguments @("exec", "--", "playwright", "install", "chromium")
    }
    Write-Host "[OK] Dependências E2E instaladas em $e2e" -ForegroundColor Green
} finally {
    Pop-Location
}
