param(
    [string]$Version = "22.23.1",
    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($env:OS -ne "Windows_NT") {
    throw "O instalador portátil atual é destinado ao Windows. Em outros sistemas, configure SRDE_E2E_NODE_HOME para uma instalação Node.js 22.x."
}

$architecture = switch ($env:PROCESSOR_ARCHITECTURE) {
    "AMD64" { "x64" }
    "ARM64" { "arm64" }
    default { throw "Arquitetura Windows não suportada pelo instalador portátil: $env:PROCESSOR_ARCHITECTURE" }
}

$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$toolsRoot = Join-Path $root ".tools"
$destination = Join-Path $toolsRoot "node-v22"
$downloadRoot = Join-Path ([System.IO.Path]::GetTempPath()) "srde-node-v22-$Version-$architecture"
$archiveName = "node-v$Version-win-$architecture.zip"
$archivePath = Join-Path $downloadRoot $archiveName
$checksumsPath = Join-Path $downloadRoot "SHASUMS256.txt"
$extractRoot = Join-Path $downloadRoot "extract"
$baseUrl = "https://nodejs.org/dist/v$Version"

if ((Test-Path (Join-Path $destination "node.exe")) -and -not $Force) {
    $installedVersion = (& (Join-Path $destination "node.exe") --version)
    if ($installedVersion -like "v22.*") {
        Write-Host "[OK] Node.js portátil já disponível em $destination ($installedVersion)." -ForegroundColor Green
        exit 0
    }
    throw "Já existe uma instalação incompatível em $destination. Use -Force para substituí-la."
}

Remove-Item $downloadRoot -Recurse -Force -ErrorAction SilentlyContinue
New-Item $downloadRoot -ItemType Directory -Force | Out-Null
New-Item $toolsRoot -ItemType Directory -Force | Out-Null

try {
    Write-Host "Baixando Node.js v$Version para Windows $architecture..."
    Invoke-WebRequest -Uri "$baseUrl/$archiveName" -OutFile $archivePath
    Invoke-WebRequest -Uri "$baseUrl/SHASUMS256.txt" -OutFile $checksumsPath

    $checksumLine = Get-Content $checksumsPath | Where-Object { $_ -match "\s+$([regex]::Escape($archiveName))$" } | Select-Object -First 1
    if (-not $checksumLine) {
        throw "Checksum oficial não encontrado para $archiveName."
    }

    $expectedHash = ($checksumLine -split '\s+')[0].ToLowerInvariant()
    $actualHash = (Get-FileHash $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw "Checksum inválido para $archiveName. Esperado: $expectedHash. Obtido: $actualHash."
    }

    Remove-Item $extractRoot -Recurse -Force -ErrorAction SilentlyContinue
    Expand-Archive -Path $archivePath -DestinationPath $extractRoot -Force
    $extractedDirectory = Join-Path $extractRoot "node-v$Version-win-$architecture"
    if (-not (Test-Path (Join-Path $extractedDirectory "node.exe"))) {
        throw "Conteúdo inesperado no arquivo $archiveName."
    }

    Remove-Item $destination -Recurse -Force -ErrorAction SilentlyContinue
    Move-Item $extractedDirectory $destination

    $installedVersion = (& (Join-Path $destination "node.exe") --version)
    if ($installedVersion -notlike "v22.*") {
        throw "A instalação portátil terminou com versão inesperada: $installedVersion"
    }

    Write-Host "[OK] Node.js $installedVersion instalado de forma isolada em $destination." -ForegroundColor Green
    Write-Host "Os scripts E2E detectarão essa instalação automaticamente; o Node global não foi alterado."
} finally {
    Remove-Item $downloadRoot -Recurse -Force -ErrorAction SilentlyContinue
}
