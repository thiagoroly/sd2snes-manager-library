<#
Aplica um patch localizado na pasta "patch" da raiz do projeto.

Aceita:
  - arquivo .patch direto
  - arquivo .zip contendo um .patch

Uso básico:
  .\tools\apply-patch.ps1

Uso indicando um arquivo específico:
  .\tools\apply-patch.ps1 -FileName cancelamento-processamento-incremental.patch
  .\tools\apply-patch.ps1 -FileName srde-identidade-comunicacao-patch.zip

Uso legado, ainda aceito:
  .\tools\apply-patch.ps1 -PatchName cancelamento-processamento-incremental.patch
  .\tools\apply-patch.ps1 -ZipName srde-identidade-comunicacao-patch.zip

Uso sem confirmação mesmo com arquivos modificados:
  .\tools\apply-patch.ps1 -Force

Manter pasta extraída quando o arquivo for .zip:
  .\tools\apply-patch.ps1 -KeepExtracted
#>

[CmdletBinding()]
param(
    [string]$FileName,
    [string]$PatchName,
    [string]$ZipName,
    [switch]$Force,
    [switch]$KeepExtracted
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Write-Warn {
    param([string]$Message)
    Write-Host "[AVISO] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "[ERRO] $Message" -ForegroundColor Red
}

function Invoke-External {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Command,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    & $Command @Arguments

    if ($LASTEXITCODE -ne 0) {
        throw "Comando falhou com código $LASTEXITCODE`: $Command $($Arguments -join ' ')"
    }
}

function Test-GitApply {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PatchPath,

        [Parameter(Mandatory = $true)]
        [int]$StripCount
    )

    & git apply --check "-p$StripCount" --whitespace=nowarn $PatchPath 2>$null
    return ($LASTEXITCODE -eq 0)
}

function Find-GitApplyStripCount {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PatchPath
    )

    foreach ($stripCount in 0..5) {
        Write-Info "Testando patch com -p$stripCount..."

        if (Test-GitApply -PatchPath $PatchPath -StripCount $stripCount) {
            return $stripCount
        }
    }

    throw "Não foi possível aplicar o patch com -p0 até -p5. A base do projeto pode estar diferente da base usada para gerar o patch."
}

function Resolve-RequestedFileName {
    param(
        [string]$FileName,
        [string]$PatchName,
        [string]$ZipName
    )

    $provided = @()

    if (-not [string]::IsNullOrWhiteSpace($FileName)) {
        $provided += "FileName"
    }

    if (-not [string]::IsNullOrWhiteSpace($PatchName)) {
        $provided += "PatchName"
    }

    if (-not [string]::IsNullOrWhiteSpace($ZipName)) {
        $provided += "ZipName"
    }

    if ($provided.Count -gt 1) {
        throw "Informe apenas um destes parâmetros: -FileName, -PatchName ou -ZipName."
    }

    if (-not [string]::IsNullOrWhiteSpace($FileName)) {
        return $FileName
    }

    if (-not [string]::IsNullOrWhiteSpace($PatchName)) {
        return $PatchName
    }

    if (-not [string]::IsNullOrWhiteSpace($ZipName)) {
        return $ZipName
    }

    return $null
}

function Select-PatchInsideZip {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExtractDir
    )

    $patchFiles = @(Get-ChildItem -Path $ExtractDir -Filter "*.patch" -File -Recurse)

    if ($patchFiles.Count -eq 0) {
        throw "Nenhum arquivo .patch encontrado dentro do ZIP."
    }

    if ($patchFiles.Count -eq 1) {
        return $patchFiles[0]
    }

    $preferredPatch = @(
        $patchFiles | Where-Object {
            $_.Name -match "incremental|patch|diff"
        } | Sort-Object LastWriteTime -Descending
    ) | Select-Object -First 1

    if ($null -ne $preferredPatch) {
        Write-Warn "Mais de um .patch encontrado dentro do ZIP. Usando: $($preferredPatch.Name)"
        return $preferredPatch
    }

    Write-Warn "Mais de um .patch encontrado dentro do ZIP:"
    $patchFiles | ForEach-Object { Write-Host " - $($_.FullName)" }

    throw "Não foi possível escolher automaticamente qual .patch aplicar."
}

$extractDir = $null

try {
    Write-Info "Localizando raiz do repositório Git..."

    $gitRoot = (& git rev-parse --show-toplevel 2>$null)

    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($gitRoot)) {
        throw "Não foi possível localizar a raiz do repositório Git. Execute o script dentro do projeto."
    }

    $gitRoot = $gitRoot.Trim()
    $patchDir = Join-Path $gitRoot "patch"

    Write-Ok "Raiz do projeto: $gitRoot"

    if (-not (Test-Path $patchDir)) {
        throw "A pasta de patches não existe: $patchDir"
    }

    $requestedFileName = Resolve-RequestedFileName -FileName $FileName -PatchName $PatchName -ZipName $ZipName

    Write-Info "Procurando arquivo .patch ou .zip em: $patchDir"

    if ([string]::IsNullOrWhiteSpace($requestedFileName)) {
        $candidateFiles = @(
            Get-ChildItem -Path $patchDir -File |
                Where-Object {
                    $_.Extension -in @(".patch", ".zip")
                } |
                Sort-Object LastWriteTime -Descending
        )

        if ($candidateFiles.Count -eq 0) {
            throw "Nenhum arquivo .patch ou .zip encontrado em: $patchDir"
        }

        $selectedFile = $candidateFiles[0]

        if ($candidateFiles.Count -gt 1) {
            Write-Warn "Mais de um arquivo .patch/.zip encontrado. Usando o mais recente: $($selectedFile.Name)"
        }
    }
    else {
        $requestedPath = Join-Path $patchDir $requestedFileName

        if (-not (Test-Path $requestedPath)) {
            throw "Arquivo informado não encontrado: $requestedPath"
        }

        $selectedFile = Get-Item $requestedPath

        if ($selectedFile.Extension -notin @(".patch", ".zip")) {
            throw "Arquivo informado precisa ser .patch ou .zip: $($selectedFile.FullName)"
        }
    }

    Write-Ok "Arquivo selecionado: $($selectedFile.FullName)"

    Push-Location $gitRoot

    try {
        $statusLines = @(git status --short)

        if ($statusLines.Count -gt 0) {
            Write-Warn "Existem alterações locais no repositório:"
            $statusLines | ForEach-Object { Write-Host $_ }

            if (-not $Force) {
                $answer = Read-Host "Continuar mesmo assim? Digite S para continuar"

                if ($answer -notin @("S", "s", "SIM", "sim", "Y", "y", "YES", "yes")) {
                    throw "Operação cancelada pelo usuário."
                }
            }
        }

        if ($selectedFile.Extension -eq ".zip") {
            $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
            $safeBaseName = [System.IO.Path]::GetFileNameWithoutExtension($selectedFile.Name)
            $extractDir = Join-Path $patchDir "_extracted-$safeBaseName-$timestamp"

            Write-Info "Extraindo ZIP para: $extractDir"

            New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
            Expand-Archive -Path $selectedFile.FullName -DestinationPath $extractDir -Force

            $patchFile = Select-PatchInsideZip -ExtractDir $extractDir
        }
        else {
            $patchFile = $selectedFile
        }

        Write-Ok "Patch selecionado: $($patchFile.FullName)"

        Write-Info "Testando aplicação do patch..."

        $stripCount = Find-GitApplyStripCount -PatchPath $patchFile.FullName

        Write-Ok "Patch validado com -p$stripCount."

        Write-Info "Aplicando patch com -p$stripCount..."

        Invoke-External -Command "git" -Arguments @(
            "apply",
            "-p$stripCount",
            "--whitespace=nowarn",
            $patchFile.FullName
        )

        Write-Ok "Patch aplicado com sucesso."

        Write-Info "Resumo das alterações:"
        git status --short

        Write-Info "Estatística do diff:"
        git --no-pager diff --stat
    }
    finally {
        Pop-Location
    }

    if (-not $KeepExtracted -and $null -ne $extractDir -and (Test-Path $extractDir)) {
        Write-Info "Removendo pasta temporária extraída..."
        Remove-Item -Path $extractDir -Recurse -Force
        Write-Ok "Pasta temporária removida."
    }
    elseif ($KeepExtracted -and $null -ne $extractDir) {
        Write-Warn "Pasta extraída mantida em: $extractDir"
    }
}
catch {
    Write-Fail $_.Exception.Message

    if (-not $KeepExtracted -and $null -ne $extractDir -and (Test-Path $extractDir)) {
        Write-Warn "Removendo pasta temporária criada antes do erro..."
        Remove-Item -Path $extractDir -Recurse -Force
    }

    exit 1
}
