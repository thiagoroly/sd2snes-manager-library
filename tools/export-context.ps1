<#
Gera um unico ZIP com o snapshot Git, o contexto Jira e um manifesto comum.
#>

[CmdletBinding()]
param(
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [string]$OutputDir,
    [int]$MaxIssues = 0,
    [string]$Timestamp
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

$workingDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ("srde-context-export-" + [guid]::NewGuid().ToString("N"))
$gitArtifactsDirectory = Join-Path $workingDirectory "_git-artifacts"
$gitSnapshotDirectory = Join-Path $workingDirectory "git\snapshot"
$jiraDirectory = Join-Path $workingDirectory "jira"
$zipPath = Join-Path $resolvedOutputDir "$projectName-context-$Timestamp.zip"
$partialZipPath = "$zipPath.partial-$([guid]::NewGuid().ToString('N')).zip"

function Invoke-GitText {
    param([string[]]$Arguments)
    try {
        $result = & git -C $projectRoot @Arguments 2>$null
        if ($LASTEXITCODE -eq 0) { return (($result | Out-String).Trim()) }
    }
    catch { }
    return ""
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
    New-Item -ItemType Directory -Path $gitArtifactsDirectory -Force | Out-Null
    New-Item -ItemType Directory -Path $gitSnapshotDirectory -Force | Out-Null
    New-Item -ItemType Directory -Path $jiraDirectory -Force | Out-Null

    Write-Host "[ETAPA 1/2] Exportando snapshot Git..."
    $gitExport = & (Join-Path $scriptDir "export-git.ps1") `
        -OutputDir $gitArtifactsDirectory `
        -Timestamp $Timestamp `
        -PassThru `
        -Verbose:($VerbosePreference -eq "Continue")

    if (-not (Test-Path -LiteralPath $gitExport.ZipPath -PathType Leaf)) {
        throw "Snapshot Git esperado nao foi gerado: $($gitExport.ZipPath)"
    }
    Expand-Archive -LiteralPath $gitExport.ZipPath -DestinationPath $gitSnapshotDirectory -Force

    Write-Host "[ETAPA 2/2] Exportando contexto Jira..."
    $jiraExport = & (Join-Path $scriptDir "export-jira.ps1") `
        -ConfigFile $ConfigFile `
        -OutputDir $jiraDirectory `
        -MaxIssues $MaxIssues `
        -Timestamp $Timestamp `
        -NoArchive `
        -PassThru `
        -Verbose:($VerbosePreference -eq "Continue")

    $gitFiles = @(Get-ChildItem -LiteralPath (Join-Path $workingDirectory "git") -File -Recurse)
    $jiraFiles = @(Get-ChildItem -LiteralPath $jiraDirectory -File -Recurse)
    if ($gitFiles.Count -eq 0 -or $jiraFiles.Count -eq 0) {
        throw "O pacote nao pode ser concluido sem artefatos Git e Jira."
    }

    $branch = Invoke-GitText -Arguments @("branch", "--show-current")
    $commit = Invoke-GitText -Arguments @("rev-parse", "HEAD")
    $manifestPath = Join-Path $workingDirectory "manifest.json"
    $manifest = [ordered]@{
        schemaVersion = 1
        kind = "agent-work-context"
        generatedAt = (Get-Date).ToString("o")
        timestamp = $Timestamp
        project = [ordered]@{
            name = $projectName
            branch = $branch
            commit = $commit
            jiraProjectKey = $jiraExport.ProjectKey
        }
        layout = [ordered]@{
            git = "git/snapshot"
            jira = "jira"
        }
        artifacts = @(
            @($gitFiles + $jiraFiles) | ForEach-Object { Get-ArtifactSummary -Path $_.FullName -Root $workingDirectory }
        )
    }
    [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))

    if (-not (Test-Path -LiteralPath $resolvedOutputDir)) {
        New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }
    Compress-Archive -Path @(
        (Join-Path $workingDirectory "git"),
        (Join-Path $workingDirectory "jira"),
        $manifestPath
    ) -DestinationPath $partialZipPath -CompressionLevel Optimal
    Move-Item -LiteralPath $partialZipPath -Destination $zipPath -Force

    Write-Host "[OK] Pacote completo de contexto gerado."
    Write-Host "ZIP: $zipPath"
    Write-Host "Envie somente este arquivo ao agente."
}
catch {
    Write-Error "Falha ao exportar o contexto completo: $($_.Exception.Message)"
    exit 1
}
finally {
    if (Test-Path -LiteralPath $partialZipPath) {
        Remove-Item -LiteralPath $partialZipPath -Force
    }
    if (Test-Path -LiteralPath $workingDirectory) {
        $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
        $candidate = [System.IO.Path]::GetFullPath($workingDirectory)
        if ($candidate.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path -Leaf $candidate).StartsWith("srde-context-export-")) {
            Remove-Item -LiteralPath $candidate -Recurse -Force
        }
    }
}

exit 0
