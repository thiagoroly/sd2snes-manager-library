<#
Exporta contexto e capacidades Jira em uma unica execucao coerente.
Por padrao, produz somente um ZIP. Use -NoArchive apenas para composicao por export-context.ps1.
#>

[CmdletBinding()]
param(
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [string]$OutputDir,
    [int]$MaxIssues = 0,
    [string]$Timestamp,
    [switch]$NoArchive,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectRoot = (Resolve-Path (Join-Path $scriptDir "..")).Path
$projectName = Split-Path -Leaf $projectRoot

if ([string]::IsNullOrWhiteSpace($Timestamp)) {
    $Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
}

$resolvedOutputDir = if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    Join-Path $projectRoot "_context_export"
}
elseif ([System.IO.Path]::IsPathRooted($OutputDir)) {
    $OutputDir
}
else {
    Join-Path $projectRoot $OutputDir
}

$ownsWorkingDirectory = -not $NoArchive
$workingDirectory = if ($ownsWorkingDirectory) {
    Join-Path ([System.IO.Path]::GetTempPath()) ("srde-jira-export-" + [guid]::NewGuid().ToString("N"))
}
else {
    $resolvedOutputDir
}
$zipPath = if ($NoArchive) { $null } else { Join-Path $resolvedOutputDir "$projectName-jira-$Timestamp.zip" }
$partialZipPath = if ($NoArchive) { $null } else { "$zipPath.partial-$([guid]::NewGuid().ToString('N')).zip" }

function Write-JsonUtf8 {
    param([string]$Path, $Value)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
}

function Get-ArtifactSummary {
    param([string]$Path, [string]$Root)
    return [ordered]@{
        path = ($Path.Substring($Root.Length) -replace '^[\\/]+', '' -replace '\\', '/')
        sizeBytes = (Get-Item -LiteralPath $Path).Length
        sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
}

try {
    if (-not (Test-Path -LiteralPath $workingDirectory)) {
        New-Item -ItemType Directory -Path $workingDirectory -Force | Out-Null
    }

    Write-Host "[ETAPA 1/2] Exportando contexto Jira..."
    $context = & (Join-Path $scriptDir "export-jira-context.ps1") `
        -ConfigFile $ConfigFile `
        -OutputDir $workingDirectory `
        -MaxIssues $MaxIssues `
        -Timestamp $Timestamp `
        -PassThru `
        -Verbose:($VerbosePreference -eq "Continue")

    Write-Host "[ETAPA 2/2] Descobrindo capacidades Jira..."
    $capabilities = & (Join-Path $scriptDir "discover-jira-capabilities.ps1") `
        -ConfigFile $ConfigFile `
        -OutputDir $workingDirectory `
        -Timestamp $Timestamp `
        -PassThru `
        -Verbose:($VerbosePreference -eq "Continue")

    $artifactPaths = @(
        $context.JsonPath,
        $context.MarkdownPath,
        $context.ReportPath,
        $capabilities.JsonPath,
        $capabilities.MarkdownPath,
        $capabilities.ReportPath
    )
    foreach ($artifactPath in $artifactPaths) {
        if (-not (Test-Path -LiteralPath $artifactPath -PathType Leaf)) {
            throw "Artefato Jira esperado nao foi gerado: $artifactPath"
        }
    }

    $manifestPath = Join-Path $workingDirectory "manifest.json"
    $manifest = [ordered]@{
        schemaVersion = 1
        kind = "jira-agent-context"
        generatedAt = (Get-Date).ToString("o")
        timestamp = $Timestamp
        projectKey = $context.ProjectKey
        mainEpic = if ($capabilities.PSObject.Properties["MainEpic"]) { $capabilities.MainEpic } else { $null }
        issueCount = $context.IssueCount
        epicChildCount = $capabilities.EpicChildCount
        transitionScopeCount = $capabilities.TransitionScopeCount
        editMetadataScopeCount = $capabilities.EditMetadataScopeCount
        artifacts = @($artifactPaths | ForEach-Object { Get-ArtifactSummary -Path $_ -Root $workingDirectory })
    }
    Write-JsonUtf8 -Path $manifestPath -Value $manifest

    if (-not $NoArchive) {
        if (-not (Test-Path -LiteralPath $resolvedOutputDir)) {
            New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null
        }
        if (Test-Path -LiteralPath $zipPath) {
            Remove-Item -LiteralPath $zipPath -Force
        }
        Compress-Archive -Path (Join-Path $workingDirectory "*") -DestinationPath $partialZipPath -CompressionLevel Optimal
        Move-Item -LiteralPath $partialZipPath -Destination $zipPath -Force
    }

    Write-Host "[OK] Contexto e capacidades Jira exportados com sucesso."
    if ($NoArchive) {
        Write-Host "Diretorio: $workingDirectory"
    }
    else {
        Write-Host "ZIP: $zipPath"
    }

    if ($PassThru) {
        return [pscustomobject]@{
            Kind = "jira"
            ProjectKey = $context.ProjectKey
            Timestamp = $Timestamp
            ZipPath = $zipPath
            ContentDirectory = $workingDirectory
            ManifestPath = $manifestPath
            Artifacts = @($artifactPaths)
        }
    }
}
catch {
    Write-Error "Falha ao exportar contexto Jira: $($_.Exception.Message)"
    if ($PassThru) {
        throw
    }
    exit 1
}
finally {
    if (-not [string]::IsNullOrWhiteSpace($partialZipPath) -and (Test-Path -LiteralPath $partialZipPath)) {
        Remove-Item -LiteralPath $partialZipPath -Force
    }
    if ($ownsWorkingDirectory -and (Test-Path -LiteralPath $workingDirectory)) {
        $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
        $candidate = [System.IO.Path]::GetFullPath($workingDirectory)
        if ($candidate.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path -Leaf $candidate).StartsWith("srde-jira-export-")) {
            Remove-Item -LiteralPath $candidate -Recurse -Force
        }
    }
}

if (-not $PassThru) {
    exit 0
}
