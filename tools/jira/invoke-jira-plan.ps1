<#
Executa o plano Jira em um unico comando: DryRun online, confirmacao e Apply.
O aplicador e chamado em processos separados para que seus codigos de saida nao
encerrem esta sessao interativa.

Uso:
  .\tools\jira\invoke-jira-plan.ps1 -InputFile .\jira-update\fase.json
  .\tools\jira\invoke-jira-plan.ps1 -InputFile .\jira-update\fase.json -DryRun
  .\tools\jira\invoke-jira-plan.ps1 -InputFile .\jira-update\fase.json -Apply -NonInteractive
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$InputFile,
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [switch]$DryRun,
    [switch]$Apply,
    [switch]$NonInteractive,
    [switch]$AllowReplay
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Invoke-ChildPowerShell {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $hostExecutable = (Get-Process -Id $PID).Path
    if ([string]::IsNullOrWhiteSpace($hostExecutable)) {
        throw "Nao foi possivel localizar o executavel do PowerShell atual."
    }

    & $hostExecutable -NoProfile -ExecutionPolicy Bypass @Arguments 2>&1 | Out-Host
    $childExitCode = $LASTEXITCODE
    return [int]$childExitCode
}

if ($DryRun -and $Apply) {
    throw "Use apenas um modo: -DryRun ou -Apply."
}
if ($NonInteractive -and -not $Apply) {
    throw "-NonInteractive exige -Apply para evitar escrita implicita."
}

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
$applyScript = Join-Path $projectRoot "tools/apply-jira-update.ps1"
$resolvedInput = $InputFile
if (-not [System.IO.Path]::IsPathRooted($resolvedInput)) {
    $resolvedInput = Join-Path $projectRoot $resolvedInput
}
$resolvedConfig = $ConfigFile
if (-not [System.IO.Path]::IsPathRooted($resolvedConfig)) {
    $resolvedConfig = Join-Path $projectRoot $resolvedConfig
}

$common = @(
    "-File", $applyScript,
    "-InputFile", $resolvedInput,
    "-ConfigFile", $resolvedConfig
)
if ($AllowReplay) {
    $common += "-AllowReplay"
}

if ($Apply -and $NonInteractive) {
    $exitCode = Invoke-ChildPowerShell -Arguments ($common + "-Apply")
    exit $exitCode
}

$dryRunExitCode = Invoke-ChildPowerShell -Arguments ($common + @("-DryRun", "-OnlinePreflight"))
if ($dryRunExitCode -ne 0) {
    Write-Host "[ERRO] O plano nao passou no DryRun online. Nada foi aplicado." -ForegroundColor Red
    exit $dryRunExitCode
}

if ($DryRun) {
    exit 0
}

Write-Host ""
Write-Host "O plano foi validado sem escrita." -ForegroundColor Green
$answer = Read-Host "Deseja aplicar todas as operacoes acima? [s/N]"
if ($answer -notmatch '^(s|sim|y|yes)$') {
    Write-Host "[INFO] Aplicacao cancelada. Nenhuma alteracao foi enviada ao Jira." -ForegroundColor Cyan
    exit 0
}

Write-Host "[INFO] Revalidando cada operacao durante a aplicacao..." -ForegroundColor Cyan
$applyExitCode = Invoke-ChildPowerShell -Arguments ($common + "-Apply")
exit $applyExitCode
