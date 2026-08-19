# export-git.ps1
# Gera um snapshot limpo do repositorio para uso com agentes de IA.
# Compatível com Windows PowerShell 5.1 e PowerShell 7+.
# Mensagens sem acentos para evitar mojibake em consoles com encoding legado.

[CmdletBinding()]
param(
    [string]$OutputDir,
    [string]$Timestamp,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# Raiz do projeto: assume que este script esta em ./tools/export-git.ps1
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = (Resolve-Path (Join-Path $ScriptDir "..")).Path

$ProjectName = Split-Path -Leaf $ProjectRoot
if ([string]::IsNullOrWhiteSpace($Timestamp)) {
    $Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $ProjectRoot "_context_export"
}
elseif (-not [System.IO.Path]::IsPathRooted($OutputDir)) {
    $OutputDir = Join-Path $ProjectRoot $OutputDir
}

$ZipPath = Join-Path $OutputDir ("$ProjectName-snapshot-$Timestamp.zip")
$TemporaryZipPath = Join-Path ([System.IO.Path]::GetTempPath()) ("srde-git-export-" + [guid]::NewGuid().ToString("N") + ".zip")

# Diretorios que nunca devem entrar no snapshot
$ExcludeDirNames = @(
    ".git",
    ".idea",
    ".vscode",
    "target",
    "node_modules",
    "dist",
    "build",
    "coverage",
    "logs",
    "log",
    "tmp",
    "temp",
    "_context_export",
    "_jira_export",
    "_jira_updates_applied",
    "_jira_state",
    "jira-update",
    ".tools",
    "playwright-report",
    "test-results",
    "blob-report",
    ".generated",
    ".auth"
)

# Extensoes textuais/codigo que fazem sentido para analise por agente
$AllowedExtensions = @(
    ".java",
    ".xml",
    ".yml",
    ".yaml",
    ".properties",
    ".html",
    ".css",
    ".js",
    ".ts",
    ".vue",
    ".json",
    ".md",
    ".txt",
    ".sql",
    ".sh",
    ".ps1",
    ".cmd",
    ".bat",
    ".dockerignore",
    ".gitignore",
    ".editorconfig"
)

# Arquivos importantes sem extensao ou com nome especial
$AllowedExactNames = @(
    "dockerfile",
    "jenkinsfile",
    "mvnw",
    "mvnw.cmd",
    "readme",
    "license",
    "notice"
)

# Arquivos que nao devem ser exportados mesmo se forem textuais
$ExcludedExactNames = @(
    ".env",
    ".env.local",
    ".env.development",
    ".env.production",
    "application-local.yml",
    "application-local.yaml",
    "application-secret.yml",
    "application-secret.yaml",
    "application-secrets.yml",
    "application-secrets.yaml",
    "agent-jira.local.json"
)

# Extensoes que devem ser sempre ignoradas
$ExcludedExtensions = @(
    ".class",
    ".jar",
    ".war",
    ".ear",
    ".zip",
    ".7z",
    ".rar",
    ".gz",
    ".tar",
    ".log",
    ".tmp",
    ".bak",
    ".doc",
    ".docx",
    ".pdf",
    ".xls",
    ".xlsx",
    ".ppt",
    ".pptx",
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".bmp",
    ".webp",
    ".ico",
    ".svg",
    ".pem",
    ".key",
    ".p12",
    ".pfx",
    ".jks",
    ".crt",
    ".cer"
)

function Get-RelativePathSafe {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [Parameter(Mandatory=$true)][string]$FullName
    )

    # Evita TrimEnd/TrimStart com problemas de overload em Windows PowerShell.
    $relative = $FullName.Substring($Root.Length)
    $relative = $relative -replace '^[\\/]+', ''
    return $relative
}

function Test-IsExcludedDirectory {
    param([Parameter(Mandatory=$true)]$DirectoryInfo)

    foreach ($dirName in $ExcludeDirNames) {
        if ($DirectoryInfo.Name -ieq $dirName) {
            return $true
        }
    }

    return $false
}

function Test-ShouldIncludeFile {
    param(
        [Parameter(Mandatory=$true)]$FileInfo,
        [Parameter(Mandatory=$true)][string]$RelativePath
    )

    $nameLower = $FileInfo.Name.ToLowerInvariant()
    $extensionLower = $FileInfo.Extension.ToLowerInvariant()
    $relativeLower = $RelativePath.ToLowerInvariant()

    foreach ($name in $ExcludedExactNames) {
        if ($nameLower -eq $name.ToLowerInvariant()) {
            return $false
        }
    }

    foreach ($ext in $ExcludedExtensions) {
        if ($extensionLower -eq $ext.ToLowerInvariant()) {
            return $false
        }
    }

    # Defesa extra para nomes suspeitos. Ajuste se a equipe realmente quiser incluir algum destes.
    if ($nameLower -match '(^|[._-])(secret|secrets|credential|credentials|token|tokens|password|passwd|senha|senhas|private)([._-]|$)') {
        return $false
    }

    if ($relativeLower -match '(^|[\\/])(secret|secrets|credentials|private)([\\/]|$)') {
        return $false
    }

    foreach ($ext in $AllowedExtensions) {
        if ($extensionLower -eq $ext.ToLowerInvariant()) {
            return $true
        }
    }

    foreach ($allowedName in $AllowedExactNames) {
        if ($nameLower -eq $allowedName.ToLowerInvariant()) {
            return $true
        }
    }

    # Arquivos dotfile permitidos por nome/extensao
    if ($nameLower -eq ".gitlab-ci.yml" -or $nameLower -eq ".gitlab-ci.yaml") {
        return $true
    }

    return $false
}

function Get-SnapshotFiles {
    param([Parameter(Mandatory=$true)][string]$Path)

    $items = Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop

    foreach ($item in $items) {
        if ($item.PSIsContainer) {
            if (-not (Test-IsExcludedDirectory -DirectoryInfo $item)) {
                Get-SnapshotFiles -Path $item.FullName
            }
        }
        else {
            $item
        }
    }
}

if (-not (Test-Path -LiteralPath $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}

if (Test-Path -LiteralPath $ZipPath) {
    Remove-Item -LiteralPath $ZipPath -Force
}

Write-Host "Projeto: $ProjectRoot"
Write-Host "Saida:   $ZipPath"
Write-Host ""

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$included = New-Object System.Collections.Generic.List[string]
$ignored = New-Object System.Collections.Generic.List[string]
$errors = New-Object System.Collections.Generic.List[string]

$zipFileStream = $null
$zipArchive = $null

try {
    $zipFileStream = [System.IO.File]::Open($TemporaryZipPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $zipArchive = New-Object System.IO.Compression.ZipArchive($zipFileStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)

    $files = @(Get-SnapshotFiles -Path $ProjectRoot | Sort-Object FullName)

    foreach ($file in $files) {
        $relativePath = Get-RelativePathSafe -Root $ProjectRoot -FullName $file.FullName
        $entryName = $relativePath -replace '\\', '/'

        if (-not (Test-ShouldIncludeFile -FileInfo $file -RelativePath $relativePath)) {
            $ignored.Add($relativePath) | Out-Null
            continue
        }

        $sourceStream = $null
        $entryStream = $null

        try {
            # FileShare.ReadWrite reduz falhas quando IDE/indexador/antivirus mantem handle de leitura/escrita.
            $sourceStream = [System.IO.File]::Open($file.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $entry = $zipArchive.CreateEntry($entryName, [System.IO.Compression.CompressionLevel]::Optimal)
            $entryStream = $entry.Open()
            $sourceStream.CopyTo($entryStream)
            $included.Add($relativePath) | Out-Null
        }
        catch {
            $errors.Add(("{0} :: {1}" -f $relativePath, $_.Exception.Message)) | Out-Null
        }
        finally {
            if ($entryStream -ne $null) { $entryStream.Dispose() }
            if ($sourceStream -ne $null) { $sourceStream.Dispose() }
        }
    }

    # Manifesto dentro do ZIP para ajudar agentes e revisao humana.
    $manifest = @()
    $manifest += "Snapshot gerado em: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    $manifest += "Projeto: $ProjectName"
    $manifest += "Raiz: $ProjectRoot"
    $manifest += "Arquivos adicionados: $($included.Count)"
    $manifest += "Arquivos ignorados: $($ignored.Count)"
    $manifest += "Arquivos com erro: $($errors.Count)"
    $manifest += ""
    $manifest += "Recomendacao para agentes: ler primeiro docs/CONTEXTO_AGENTE.md, docs/ESTADO_ATUAL.md e docs/ARQUIVOS_CHAVE.md, se existirem."

    $manifestEntry = $zipArchive.CreateEntry("_SNAPSHOT_MANIFEST.txt", [System.IO.Compression.CompressionLevel]::Optimal)
    $manifestStream = $manifestEntry.Open()
    $writer = New-Object System.IO.StreamWriter($manifestStream, [System.Text.Encoding]::UTF8)
    $writer.Write(($manifest -join [Environment]::NewLine))
    $writer.Dispose()
    $manifestStream.Dispose()

    $report = @()
    $report += "Projeto: $ProjectRoot"
    $report += "ZIP: $ZipPath"
    $report += "Gerado em: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    $report += ""
    $report += "Resumo"
    $report += "- Arquivos adicionados: $($included.Count)"
    $report += "- Arquivos ignorados:   $($ignored.Count)"
    $report += "- Arquivos com erro:    $($errors.Count)"
    $report += ""
    $report += "Arquivos adicionados"
    $report += $included
    $report += ""
    $report += "Arquivos ignorados"
    $report += $ignored
    $report += ""
    $report += "Arquivos com erro"
    if ($errors.Count -gt 0) {
        $report += $errors
    }
    else {
        $report += "Nenhum."
    }

    $reportEntry = $zipArchive.CreateEntry("_SNAPSHOT_REPORT.txt", [System.IO.Compression.CompressionLevel]::Optimal)
    $reportStream = $reportEntry.Open()
    $reportWriter = New-Object System.IO.StreamWriter($reportStream, [System.Text.Encoding]::UTF8)
    $reportWriter.Write(($report -join [Environment]::NewLine))
    $reportWriter.Dispose()
    $reportStream.Dispose()
}
finally {
    if ($zipArchive -ne $null) { $zipArchive.Dispose() }
    if ($zipFileStream -ne $null) { $zipFileStream.Dispose() }
}

Write-Host "Snapshot finalizado."
Write-Host "Arquivos adicionados: $($included.Count)"
Write-Host "Arquivos ignorados:   $($ignored.Count)"
Write-Host "Arquivos com erro:    $($errors.Count)"
Write-Host "ZIP: $ZipPath"
Write-Host ""

if ($errors.Count -gt 0) {
    if (Test-Path -LiteralPath $TemporaryZipPath) {
        Remove-Item -LiteralPath $TemporaryZipPath -Force
    }
    Write-Warning "Snapshot gerado com avisos. Alguns arquivos não foram adicionados. Veja o relatório."
    if ($PassThru) {
        throw "Snapshot Git gerado com $($errors.Count) erro(s). Consulte _SNAPSHOT_REPORT.txt dentro de $ZipPath."
    }
    exit 2
}

Move-Item -LiteralPath $TemporaryZipPath -Destination $ZipPath -Force

Write-Host "Antes de enviar para um agente, revise se não há secrets ou documentos confidenciais."

if ($PassThru) {
    return [pscustomobject]@{
        Kind = "git"
        ProjectName = $ProjectName
        Timestamp = $Timestamp
        ZipPath = $ZipPath
        ReportEntry = "_SNAPSHOT_REPORT.txt"
        IncludedCount = $included.Count
        IgnoredCount = $ignored.Count
        ErrorCount = $errors.Count
    }
}

exit 0
