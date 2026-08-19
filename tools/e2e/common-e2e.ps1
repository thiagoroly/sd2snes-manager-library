Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:E2eNodeRuntime = $null

function Get-SrdeRepositoryRoot {
    return (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
}

function Resolve-E2eNodeRuntime {
    if ($script:E2eNodeRuntime) {
        return $script:E2eNodeRuntime
    }

    $runningOnWindows = $env:OS -eq "Windows_NT"
    $root = Get-SrdeRepositoryRoot
    $candidateHomes = @()

    if ($env:SRDE_E2E_NODE_HOME) {
        $candidateHomes += $env:SRDE_E2E_NODE_HOME
    }
    $candidateHomes += (Join-Path $root ".tools\node-v22")

    foreach ($candidateHome in $candidateHomes) {
        if (-not $candidateHome) {
            continue
        }

        $nodePath = if ($runningOnWindows) { Join-Path $candidateHome "node.exe" } else { Join-Path $candidateHome "bin/node" }
        $npmPath = if ($runningOnWindows) { Join-Path $candidateHome "npm.cmd" } else { Join-Path $candidateHome "bin/npm" }
        if ((Test-Path $nodePath) -and (Test-Path $npmPath)) {
            $script:E2eNodeRuntime = [pscustomobject]@{
                Node = (Resolve-Path $nodePath).Path
                Npm = (Resolve-Path $npmPath).Path
                Home = (Resolve-Path $candidateHome).Path
                Source = "portable"
            }
            break
        }
    }

    if (-not $script:E2eNodeRuntime) {
        $nodeCommand = Get-Command node -ErrorAction SilentlyContinue
        $npmName = if ($runningOnWindows) { "npm.cmd" } else { "npm" }
        $npmCommand = Get-Command $npmName -ErrorAction SilentlyContinue
        if ($nodeCommand -and $npmCommand) {
            $script:E2eNodeRuntime = [pscustomobject]@{
                Node = $nodeCommand.Source
                Npm = $npmCommand.Source
                Home = Split-Path $nodeCommand.Source -Parent
                Source = "PATH"
            }
        }
    }

    if (-not $script:E2eNodeRuntime) {
        throw "Node.js não encontrado. Execute .\tools\e2e\install-node22-portable.ps1 ou configure SRDE_E2E_NODE_HOME."
    }

    $raw = (& $script:E2eNodeRuntime.Node --version)
    if ($LASTEXITCODE -ne 0) {
        throw "Falha ao consultar a versão do Node.js em $($script:E2eNodeRuntime.Node)."
    }

    $major = [int](($raw.TrimStart('v') -split '\.' )[0])
    if ($major -ne 22) {
        throw "Node.js 22.x é obrigatório para a suíte E2E. Versão detectada: $raw. Execute .\tools\e2e\install-node22-portable.ps1 para usar uma versão isolada sem substituir o Node global."
    }

    return $script:E2eNodeRuntime
}

function Assert-Node22 {
    [void](Resolve-E2eNodeRuntime)
}

function Get-E2eNodeCommand {
    return (Resolve-E2eNodeRuntime).Node
}

function Get-E2eNpmCommand {
    return (Resolve-E2eNodeRuntime).Npm
}

function Invoke-NodeCommand {
    param([Parameter(Mandatory=$true)][string[]]$Arguments)

    $node = Get-E2eNodeCommand
    & $node @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Node.js falhou com código ${LASTEXITCODE}: $($Arguments -join ' ')"
    }
}

function Invoke-NpmCommand {
    param([Parameter(Mandatory=$true)][string[]]$Arguments)

    $npm = Get-E2eNpmCommand
    & $npm @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "npm falhou com código ${LASTEXITCODE}: $($Arguments -join ' ')"
    }
}
