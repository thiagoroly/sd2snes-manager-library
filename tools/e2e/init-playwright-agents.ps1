param(
    [ValidateSet("codex", "vscode", "claude", "opencode")]
    [string]$Loop = "codex"
)

. (Join-Path $PSScriptRoot "common-e2e.ps1")
Assert-Node22
$root = Get-SrdeRepositoryRoot
$e2e = Join-Path $root "e2e"
$cli = Join-Path $e2e "node_modules\@playwright\test\cli.js"

if (-not (Test-Path $cli)) {
    throw "Dependências ausentes. Execute install-e2e.ps1 primeiro."
}

Push-Location $root
try {
    Invoke-NodeCommand -Arguments @($cli, "init-agents", "--loop=$Loop", "--config=e2e/playwright.config.ts", "--project=chromium")
    Write-Host "Revise todo arquivo gerado antes de versionar. Regere após atualizar o Playwright." -ForegroundColor Yellow
} finally {
    Pop-Location
}
