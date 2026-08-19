param(
    [switch]$Headed,
    [switch]$Ui,
    [string]$BaseUrl
)

. (Join-Path $PSScriptRoot "common-e2e.ps1")
Assert-Node22
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"
$hadPreviousBaseUrl = Test-Path Env:PW_BASE_URL
$previousBaseUrl = $env:PW_BASE_URL

if ($BaseUrl) {
    $env:PW_BASE_URL = $BaseUrl.TrimEnd('/')
}

Push-Location $e2e
try {
    if (-not (Test-Path (Join-Path $e2e "node_modules"))) {
        throw "Dependências ausentes. Execute .\tools\e2e\install-e2e.ps1 primeiro."
    }

    if ($Ui) {
        Invoke-NpmCommand -Arguments @("run", "test:ui")
    } elseif ($Headed) {
        Invoke-NpmCommand -Arguments @("run", "test:headed")
    } else {
        Invoke-NpmCommand -Arguments @("test")
    }
} finally {
    Pop-Location
    if ($BaseUrl) {
        if ($hadPreviousBaseUrl) {
            $env:PW_BASE_URL = $previousBaseUrl
        } else {
            Remove-Item Env:PW_BASE_URL -ErrorAction SilentlyContinue
        }
    }
}
