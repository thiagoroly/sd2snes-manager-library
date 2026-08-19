<# Executa validacoes locais e sem rede da configuracao reutilizavel do Jira. #>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
. (Join-Path $projectRoot "tools/jira-common.ps1")

function Assert-Equal {
    param(
        [Parameter(Mandatory = $true)]$Expected,
        [Parameter(Mandatory = $true)]$Actual,
        [Parameter(Mandatory = $true)][string]$Message
    )

    if ($Expected -ne $Actual) {
        throw "$Message Esperado='$Expected'; atual='$Actual'."
    }
}

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("jira-tooling-test-" + [guid]::NewGuid().ToString("N"))
try {
    New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
    $localConfigPath = Join-Path $tempDir "agent-jira.local.json"
    $localConfig = [ordered]@{
        schemaVersion = 1
        projectProfilePath = "tools/jira/project-profile.json"
        baseUrl = "https://jira.invalid"
        authentication = @{ type = "none" }
        ignoredUsers = @()
    }
    Write-Utf8File -Path $localConfigPath -Content ($localConfig | ConvertTo-Json -Depth 20)

    $effective = Read-EffectiveJiraConfig -ProjectRoot $projectRoot -ConfigFile $localConfigPath
    $settings = Get-JiraSettings -Config $effective

    Assert-Equal -Expected "PTI2310" -Actual $settings.ProjectKey -Message "O perfil do projeto nao foi carregado."
    Assert-Equal -Expected "adf" -Actual $settings.ContentFormat -Message "O perfil organizacional nao foi carregado."
    Assert-Equal -Expected "PTI2310-44" -Actual $settings.MainEpic -Message "O Epic principal nao foi propagado."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "determineFinalTargetBeforeAuthoring" -DefaultValue $false)) -Message "A definicao antecipada do estado final nao esta ativa."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "minimizeContractsToFinalTarget" -DefaultValue $false)) -Message "A consolidacao de contratos ate o alvo final nao esta ativa."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "requireFinalTargetMetadataForTransitions" -DefaultValue $false)) -Message "A validacao formal do estado final nao esta ativa."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "avoidIntermediateCapabilityExports" -DefaultValue $false)) -Message "A politica voltou a exigir exports intermediarios."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "requireMergeRequestToExitDevelopment" -DefaultValue $false)) -Message "O gate de Merge Request para sair do desenvolvimento nao esta ativo."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.WorkflowPolicy -Name "requireTestEvidenceToExitTest" -DefaultValue $false)) -Message "O gate de descricao dos testes nao esta ativo."
    Assert-Equal -Expected "Pronto para homologação" -Actual ([string](Get-ObjectProperty -Object $settings.DeliveryTargetPolicy -Name "userFacing" -DefaultValue "")) -Message "O alvo seguro para entrega ao usuario mudou."
    Assert-Equal -Expected "Pronto para produção" -Actual ([string](Get-ObjectProperty -Object $settings.DeliveryTargetPolicy -Name "internalTechnical" -DefaultValue "")) -Message "O alvo para melhoria tecnica interna mudou."
    Assert-Equal -Expected "Em desenvolvimento" -Actual ([string](Get-ObjectProperty -Object $settings.StageEvidencePolicy -Name "developmentStatus" -DefaultValue "")) -Message "O gate de desenvolvimento mudou."
    Assert-Equal -Expected "Em teste" -Actual ([string](Get-ObjectProperty -Object $settings.StageEvidencePolicy -Name "testStatus" -DefaultValue "")) -Message "O gate de testes mudou."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.Discovery -Name "autoDiscoverEpicChildren" -DefaultValue $false)) -Message "A descoberta automatica dos filhos do Epic nao esta ativa."
    Assert-Equal -Expected $true -Actual ([bool](Get-ObjectProperty -Object $settings.Discovery -Name "includeMainEpic" -DefaultValue $false)) -Message "O Epic principal deixou de fazer parte do discovery."
    Assert-Equal -Expected 0 -Actual (@(ConvertTo-Array (Get-ObjectProperty -Object $settings.Discovery -Name "transitionIssueKeys")).Count) -Message "O perfil voltou a depender de chaves manuais para descobrir transicoes."
    Assert-Equal -Expected 0 -Actual (@(ConvertTo-Array (Get-ObjectProperty -Object $settings.Discovery -Name "editMetadataIssueKeys")).Count) -Message "O perfil voltou a depender de chaves manuais para descobrir metadados de edicao."

    $validTargetContract = [pscustomobject]@{
        deliveryAudience = "internal-technical"
        finalTargetStatus = "Pronto para produção"
        operations = @(
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em homologação"
                targetStatus = "Pronto para produção"
            }
        )
    }
    Assert-JiraWorkflowTargetPolicy -Contract $validTargetContract -Settings $settings

    $invalidTargetContract = [pscustomobject]@{
        deliveryAudience = "user-facing"
        finalTargetStatus = "Pronto para produção"
        operations = @(
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em homologação"
                targetStatus = "Pronto para produção"
            }
        )
    }
    $invalidTargetRejected = $false
    try {
        Assert-JiraWorkflowTargetPolicy -Contract $invalidTargetContract -Settings $settings
    }
    catch {
        $invalidTargetRejected = $true
    }
    Assert-Equal -Expected $true -Actual $invalidTargetRejected -Message "A politica aceitou levar uma entrega voltada ao usuario alem de Pronto para homologacao."

    $intermediateOnlyContract = [pscustomobject]@{
        deliveryAudience = "internal-technical"
        finalTargetStatus = "Pronto para produção"
        operations = @(
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em desenvolvimento"
                targetStatus = "Pronto para teste"
            }
        )
    }
    $intermediateOnlyRejected = $false
    try {
        Assert-JiraWorkflowTargetPolicy -Contract $intermediateOnlyContract -Settings $settings
    }
    catch {
        $intermediateOnlyRejected = $true
    }
    Assert-Equal -Expected $true -Actual $intermediateOnlyRejected -Message "A politica aceitou um contrato encerrado em estado intermediario."


    $developmentGateContract = [pscustomobject]@{
        deliveryAudience = "internal-technical"
        finalTargetStatus = "Pronto para produção"
        executionTargetStatus = "Em desenvolvimento"
        pendingEvidence = @("merge-request")
        operations = @(
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Pronto para desenvolvimento"
                targetStatus = "Em desenvolvimento"
            }
        )
    }
    Assert-JiraWorkflowTargetPolicy -Contract $developmentGateContract -Settings $settings
    Assert-JiraStageEvidencePolicy -Contract $developmentGateContract -Settings $settings

    $completeEvidenceContract = [pscustomobject]@{
        deliveryAudience = "internal-technical"
        finalTargetStatus = "Pronto para produção"
        operations = @(
            [pscustomobject]@{
                operation = "recordDevelopmentEvidence"
                issueKey = "PTI2310-149"
                repository = "grupo/srde"
                branch = "feature/PTI2310-149-e2e"
                targetBranch = "desenvolvimento"
                mergeRequests = @([pscustomobject]@{ reference = "!149" })
                tests = @(
                    [pscustomobject]@{ description = "Build completo"; result = "Concluido com sucesso" },
                    [pscustomobject]@{ description = "Suite Playwright"; result = "5 aprovados e 1 ignorado" }
                )
            },
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em desenvolvimento"
                targetStatus = "Pronto para teste"
            },
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Pronto para teste"
                targetStatus = "Em teste"
            },
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em teste"
                targetStatus = "Pronto para homologação"
            },
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Pronto para homologação"
                targetStatus = "Em homologação"
            },
            [pscustomobject]@{
                operation = "transitionIssue"
                issueKey = "PTI2310-149"
                expectedStatus = "Em homologação"
                targetStatus = "Pronto para produção"
            }
        )
    }
    Assert-JiraWorkflowTargetPolicy -Contract $completeEvidenceContract -Settings $settings
    Assert-JiraStageEvidencePolicy -Contract $completeEvidenceContract -Settings $settings

    $missingMergeRequestContract = $completeEvidenceContract | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $missingMergeRequestContract.operations[0].mergeRequests = @()
    $missingMergeRequestRejected = $false
    try {
        Assert-JiraStageEvidencePolicy -Contract $missingMergeRequestContract -Settings $settings
    }
    catch {
        $missingMergeRequestRejected = $true
    }
    Assert-Equal -Expected $true -Actual $missingMergeRequestRejected -Message "A politica permitiu sair de Em desenvolvimento sem Merge Request."

    $missingTestsContract = $completeEvidenceContract | ConvertTo-Json -Depth 20 | ConvertFrom-Json
    $missingTestsContract.operations[0].tests = @()
    $missingTestsRejected = $false
    try {
        Assert-JiraStageEvidencePolicy -Contract $missingTestsContract -Settings $settings
    }
    catch {
        $missingTestsRejected = $true
    }
    Assert-Equal -Expected $true -Actual $missingTestsRejected -Message "A politica permitiu sair de Em teste sem descrever os testes realizados."

    $protectedSummaries = @(ConvertTo-Array (Get-ObjectProperty -Object $settings.WriteProtection -Name "protectedIssueSummaries"))
    Assert-Equal -Expected 4 -Actual $protectedSummaries.Count -Message "Os quatro itens institucionais nao estao protegidos."

    Assert-Equal -Expected "arquitetura, middleware e si" -Actual (Get-NormalizedJiraTextKey -Text "  Arquitetura, Middleware e SI  ") -Message "A normalizacao de titulo protegido falhou."

    foreach ($jsonPath in @(
        "tools/jira/project-profile.json",
        "tools/jira/profiles/senac-jira.profile.json",
        "tools/jira/jira-update.example.json",
        "tools/jira/schemas/jira-update.schema.json",
        "tools/jira/schemas/project-profile.schema.json"
    )) {
        Read-JsonFile -Path (Join-Path $projectRoot $jsonPath) | Out-Null
    }

    $powerShellParseErrors = @()
    foreach ($scriptFile in @(Get-ChildItem -LiteralPath (Join-Path $projectRoot "tools") -Filter "*.ps1" -File -Recurse)) {
        $tokens = $null
        $parseErrors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $scriptFile.FullName,
            [ref]$tokens,
            [ref]$parseErrors
        ) | Out-Null

        foreach ($parseError in @($parseErrors)) {
            $powerShellParseErrors += ("{0}:{1}:{2}: {3}" -f $scriptFile.FullName, $parseError.Extent.StartLineNumber, $parseError.Extent.StartColumnNumber, $parseError.Message)
        }
    }

    if ($powerShellParseErrors.Count -gt 0) {
        throw "Falha de sintaxe nos scripts PowerShell:`n$($powerShellParseErrors -join "`n")"
    }

    $legacyExportPath = Join-Path $projectRoot "tools/export-chatgpt.ps1"
    Assert-Equal -Expected $false -Actual (Test-Path -LiteralPath $legacyExportPath) -Message "O nome legado export-chatgpt.ps1 ainda existe."

    $exportScripts = [ordered]@{
        "tools/export-git.ps1" = @(
            '"_context_export"',
            '"agent-jira.local.json"',
            '"_jira_updates_applied"',
            '[switch]$PassThru',
            '[string]$Timestamp'
        )
        "tools/export-jira.ps1" = @(
            'export-jira-context.ps1',
            'discover-jira-capabilities.ps1',
            'manifest.json',
            'Compress-Archive',
            '[switch]$NoArchive'
        )
        "tools/export-context.ps1" = @(
            'export-git.ps1',
            'export-jira.ps1',
            'git\snapshot',
            'jiraProjectKey',
            'manifest.json',
            'Compress-Archive'
        )
    }
    foreach ($relativeScriptPath in $exportScripts.Keys) {
        $absoluteScriptPath = Join-Path $projectRoot $relativeScriptPath
        if (-not (Test-Path -LiteralPath $absoluteScriptPath -PathType Leaf)) {
            throw "Script de exportacao ausente: $relativeScriptPath"
        }
        $scriptContent = Get-Content -LiteralPath $absoluteScriptPath -Raw
        foreach ($requiredMarker in $exportScripts[$relativeScriptPath]) {
            if (-not $scriptContent.Contains($requiredMarker)) {
                throw "$relativeScriptPath perdeu o marcador obrigatorio: $requiredMarker"
            }
        }
    }

    $contextExportContent = Get-Content -LiteralPath (Join-Path $projectRoot "tools/export-context.ps1") -Raw
    $gitCallIndex = $contextExportContent.IndexOf('"export-git.ps1"')
    $jiraCallIndex = $contextExportContent.IndexOf('"export-jira.ps1"')
    $archiveIndex = $contextExportContent.LastIndexOf("Compress-Archive")
    if ($gitCallIndex -lt 0 -or $jiraCallIndex -le $gitCallIndex -or $archiveIndex -le $jiraCallIndex) {
        throw "export-context.ps1 nao preserva a ordem Git -> Jira -> ZIP final."
    }

    $gitExportTestDir = Join-Path $tempDir "git-export"
    $gitExportResult = & (Join-Path $projectRoot "tools/export-git.ps1") `
        -OutputDir $gitExportTestDir `
        -Timestamp "20000101-000000" `
        -PassThru
    $generatedGitFiles = @(Get-ChildItem -LiteralPath $gitExportTestDir -File)
    Assert-Equal -Expected 1 -Actual $generatedGitFiles.Count -Message "export-git.ps1 deve produzir somente um ZIP."
    Assert-Equal -Expected ".zip" -Actual $generatedGitFiles[0].Extension.ToLowerInvariant() -Message "A saida unica de export-git.ps1 nao e ZIP."
    Assert-Equal -Expected $gitExportResult.ZipPath -Actual $generatedGitFiles[0].FullName -Message "O resultado retornado por export-git.ps1 nao corresponde ao ZIP gerado."

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $snapshotArchive = [System.IO.Compression.ZipFile]::OpenRead($gitExportResult.ZipPath)
    try {
        $snapshotEntries = @($snapshotArchive.Entries | ForEach-Object { $_.FullName })
        foreach ($requiredEntry in @("_SNAPSHOT_MANIFEST.txt", "_SNAPSHOT_REPORT.txt", "AGENTS.md")) {
            if ($snapshotEntries -notcontains $requiredEntry) {
                throw "Snapshot Git sem entrada obrigatoria: $requiredEntry"
            }
        }
        foreach ($forbiddenEntryPattern in @(
            '(^|/)agent-jira\.local\.json$',
            '(^|/)_jira_updates_applied/',
            '(^|/)_jira_state/',
            '(^|/)_context_export/',
            '(^|/)jira-update/'
        )) {
            if (@($snapshotEntries | Where-Object { $_ -match $forbiddenEntryPattern }).Count -gt 0) {
                throw "Snapshot Git incluiu caminho protegido pelo padrao: $forbiddenEntryPattern"
            }
        }
    }
    finally {
        $snapshotArchive.Dispose()
    }

    foreach ($specializedScriptPath in @(
        "tools/export-jira-context.ps1",
        "tools/discover-jira-capabilities.ps1"
    )) {
        $specializedContent = Get-Content -LiteralPath (Join-Path $projectRoot $specializedScriptPath) -Raw
        foreach ($requiredMarker in @('[switch]$PassThru', '[string]$Timestamp')) {
            if (-not $specializedContent.Contains($requiredMarker)) {
                throw "$specializedScriptPath nao oferece composicao segura: $requiredMarker"
            }
        }
    }

    $publicDocumentation = @(
        "README.md",
        "docs",
        "tools/agent-playbook/docs",
        "tools/jira/docs"
    )
    $legacyReferences = @()
    foreach ($documentationPath in $publicDocumentation) {
        $resolvedDocumentationPath = Join-Path $projectRoot $documentationPath
        $documentationFiles = if ((Get-Item -LiteralPath $resolvedDocumentationPath).PSIsContainer) {
            @(Get-ChildItem -LiteralPath $resolvedDocumentationPath -File -Recurse -Include *.md,*.txt)
        }
        else {
            @(Get-Item -LiteralPath $resolvedDocumentationPath)
        }
        foreach ($documentationFile in $documentationFiles) {
            if (Select-String -LiteralPath $documentationFile.FullName -Pattern "export-chatgpt|CONTEXTO_CHATGPT" -Quiet) {
                $legacyReferences += $documentationFile.FullName
            }
        }
    }
    Assert-Equal -Expected 0 -Actual $legacyReferences.Count -Message "A documentacao publica ainda depende de nomes legados: $($legacyReferences -join ', ')."

    $discoveryScript = Get-Content -LiteralPath (Join-Path $projectRoot "tools/discover-jira-capabilities.ps1") -Raw
    foreach ($requiredMarker in @(
        "function Get-EpicChildIssueKeys",
        'parent = `"$escapedEpicKey`" ORDER BY created ASC',
        "autoDiscoverEpicChildren",
        "resolvedTransitionIssueKeys",
        "resolvedEditMetadataIssueKeys"
    )) {
        if (-not $discoveryScript.Contains($requiredMarker)) {
            throw "A descoberta automatica de capacidades perdeu o marcador obrigatorio: $requiredMarker"
        }
    }

    $invokeScript = Get-Content -LiteralPath (Join-Path $projectRoot "tools/jira/invoke-jira-plan.ps1") -Raw
    foreach ($requiredMarker in @(
        "2>&1 | Out-Host",
        '$childExitCode = $LASTEXITCODE',
        "return [int]`$childExitCode"
    )) {
        if (-not $invokeScript.Contains($requiredMarker)) {
            throw "O orquestrador voltou a capturar a saida do processo filho como codigo de saida: $requiredMarker"
        }
    }

    $applyScript = Get-Content -LiteralPath (Join-Path $projectRoot "tools/apply-jira-update.ps1") -Raw
    foreach ($requiredMarker in @(
        "function Assert-PlannedIssueStatus",
        "Assert-JiraWorkflowTargetPolicy -Contract `$contract -Settings `$settings",
        "Assert-JiraStageEvidencePolicy -Contract `$contract -Settings `$settings",
        "Preflight online adiado",
        "revalidada(s) sequencialmente durante o Apply"
    )) {
        if (-not $applyScript.Contains($requiredMarker)) {
            throw "O suporte a DryRun encadeado perdeu o marcador obrigatorio: $requiredMarker"
        }
    }

    Write-JiraOk "Configuracao em camadas, protecoes, exports unificados, JSONs, scripts PowerShell e DryRun encadeado validados sem acesso a rede."
}
finally {
    if (Test-Path -LiteralPath $tempDir) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force
    }
}
