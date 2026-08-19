# Funcoes compartilhadas pelos scripts de integracao com Jira.
# Compativel com Windows PowerShell 5.1 e PowerShell 7+.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-JiraInfo {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-JiraOk {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Write-JiraWarn {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[AVISO] $Message" -ForegroundColor Yellow
}

function Write-JiraFail {
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Host "[ERRO] $Message" -ForegroundColor Red
}

function Get-ProjectRoot {
    param([Parameter(Mandatory = $true)][string]$ScriptPath)

    $scriptDir = Split-Path -Parent $ScriptPath
    return (Resolve-Path (Join-Path $scriptDir "..")).Path
}

function Get-ObjectProperty {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        [AllowNull()]$DefaultValue = $null
    )

    if ($null -eq $Object) {
        return $DefaultValue
    }

    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) {
            return $Object[$Name]
        }
        return $DefaultValue
    }

    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $DefaultValue
    }

    return $property.Value
}

function Get-DynamicProperty {
    param(
        [AllowNull()]$Object,
        [AllowNull()][string]$PropertyName
    )

    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($PropertyName)) {
        return $null
    }

    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($PropertyName)) {
            return $Object[$PropertyName]
        }
        return $null
    }

    $property = $Object.PSObject.Properties[$PropertyName]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}

function ConvertTo-Array {
    param([AllowNull()]$Value)

    if ($null -eq $Value) {
        return @()
    }

    if ($Value -is [System.Array]) {
        return @($Value)
    }

    if ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [string]) -and -not ($Value -is [System.Collections.IDictionary])) {
        return @($Value)
    }

    return @($Value)
}

function ConvertTo-HashtableDeep {
    param([AllowNull()]$InputObject)

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        $result = @{}
        foreach ($key in $InputObject.Keys) {
            $result[[string]$key] = ConvertTo-HashtableDeep -InputObject $InputObject[$key]
        }
        return $result
    }

    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $result = @{}
        foreach ($property in $InputObject.PSObject.Properties) {
            $result[$property.Name] = ConvertTo-HashtableDeep -InputObject $property.Value
        }
        return $result
    }

    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $items = @()
        foreach ($item in $InputObject) {
            $items += ,(ConvertTo-HashtableDeep -InputObject $item)
        }
        return $items
    }

    return $InputObject
}


function Merge-HashtableDeep {
    param(
        [AllowNull()][hashtable]$Base,
        [AllowNull()][hashtable]$Override
    )

    $result = @{}
    if ($null -ne $Base) {
        foreach ($key in $Base.Keys) {
            $result[[string]$key] = ConvertTo-HashtableDeep -InputObject $Base[$key]
        }
    }

    if ($null -eq $Override) {
        return $result
    }

    foreach ($key in $Override.Keys) {
        $normalizedKey = [string]$key
        $overrideValue = $Override[$key]
        if ($result.ContainsKey($normalizedKey) -and $result[$normalizedKey] -is [System.Collections.IDictionary] -and $overrideValue -is [System.Collections.IDictionary]) {
            $result[$normalizedKey] = Merge-HashtableDeep `
                -Base (ConvertTo-HashtableDeep -InputObject $result[$normalizedKey]) `
                -Override (ConvertTo-HashtableDeep -InputObject $overrideValue)
        }
        else {
            $result[$normalizedKey] = ConvertTo-HashtableDeep -InputObject $overrideValue
        }
    }

    return $result
}

function Read-EffectiveJiraConfig {
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$ConfigFile
    )

    $localConfigPath = Resolve-RepositoryPath -ProjectRoot $ProjectRoot -Path $ConfigFile -MustExist
    $localConfig = ConvertTo-HashtableDeep -InputObject (Read-JsonFile -Path $localConfigPath)

    $projectProfilePathValue = [string](Get-ObjectProperty -Object $localConfig -Name "projectProfilePath" -DefaultValue "tools/jira/project-profile.json")
    $projectProfile = @{}
    if (-not [string]::IsNullOrWhiteSpace($projectProfilePathValue)) {
        $projectProfilePath = Resolve-RepositoryPath -ProjectRoot $ProjectRoot -Path $projectProfilePathValue
        if (Test-Path -LiteralPath $projectProfilePath) {
            $projectProfile = ConvertTo-HashtableDeep -InputObject (Read-JsonFile -Path $projectProfilePath)
        }
        elseif ($localConfig.ContainsKey("projectProfilePath")) {
            throw "Perfil Jira do projeto nao encontrado: $projectProfilePath"
        }
    }

    $workflowProfile = @{}
    $workflowProfilePathValue = [string](Get-ObjectProperty -Object $projectProfile -Name "workflowProfilePath" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($workflowProfilePathValue)) {
        $workflowProfilePath = Resolve-RepositoryPath -ProjectRoot $ProjectRoot -Path $workflowProfilePathValue -MustExist
        $workflowProfile = ConvertTo-HashtableDeep -InputObject (Read-JsonFile -Path $workflowProfilePath)
    }

    $merged = Merge-HashtableDeep -Base $workflowProfile -Override $projectProfile

    if ($projectProfile.Count -gt 0) {
        $localOverrides = @{}
        foreach ($key in @(
            "schemaVersion",
            "projectProfilePath",
            "baseUrl",
            "restApiPath",
            "restApiV3Path",
            "agileApiPath",
            "searchPath",
            "enhancedSearchPath",
            "searchMode",
            "assigneeIdentifier",
            "authentication",
            "ignoredUsers"
        )) {
            if ($localConfig.ContainsKey($key)) {
                $localOverrides[$key] = $localConfig[$key]
            }
        }
        $merged = Merge-HashtableDeep -Base $merged -Override $localOverrides
    }
    else {
        # Compatibilidade com projetos antigos que ainda concentram tudo no arquivo local.
        $merged = Merge-HashtableDeep -Base $merged -Override $localConfig
    }

    return [pscustomobject]$merged
}

function Get-NormalizedJiraTextKey {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $normalized = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $builder = New-Object System.Text.StringBuilder
    foreach ($character in $normalized.ToCharArray()) {
        $category = [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($character)
        if ($category -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$builder.Append($character)
        }
    }

    return (($builder.ToString().Normalize([System.Text.NormalizationForm]::FormC)).Trim().ToLowerInvariant() -replace '\s+', ' ')
}

function Resolve-RepositoryPath {
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$MustExist
    )

    $resolvedCandidate = $Path
    if (-not [System.IO.Path]::IsPathRooted($resolvedCandidate)) {
        $resolvedCandidate = Join-Path $ProjectRoot $resolvedCandidate
    }

    if ($MustExist) {
        return (Resolve-Path -LiteralPath $resolvedCandidate).Path
    }

    return [System.IO.Path]::GetFullPath($resolvedCandidate)
}

function Read-JsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Arquivo JSON nao encontrado: $Path"
    }

    $content = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "Arquivo JSON vazio: $Path"
    }

    try {
        return ($content | ConvertFrom-Json)
    }
    catch {
        throw "JSON invalido em '$Path': $($_.Exception.Message)"
    }
}

function Write-Utf8File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )

    $directory = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8WithoutBom)
}

function Get-JiraSettings {
    param([Parameter(Mandatory = $true)]$Config)

    $baseUrl = [string](Get-ObjectProperty -Object $Config -Name "baseUrl" -DefaultValue "")
    $projectKey = [string](Get-ObjectProperty -Object $Config -Name "projectKey" -DefaultValue "")

    if ([string]::IsNullOrWhiteSpace($baseUrl)) {
        throw "A configuracao precisa informar 'baseUrl'."
    }

    if ([string]::IsNullOrWhiteSpace($projectKey)) {
        throw "A configuracao precisa informar 'projectKey'."
    }

    $restApiPath = [string](Get-ObjectProperty -Object $Config -Name "restApiPath" -DefaultValue "/rest/api/2")
    $restApiV3Path = [string](Get-ObjectProperty -Object $Config -Name "restApiV3Path" -DefaultValue "/rest/api/3")
    $agileApiPath = [string](Get-ObjectProperty -Object $Config -Name "agileApiPath" -DefaultValue "/rest/agile/1.0")
    $contentFormat = [string](Get-ObjectProperty -Object $Config -Name "contentFormat" -DefaultValue "plain")
    $searchPath = [string](Get-ObjectProperty -Object $Config -Name "searchPath" -DefaultValue "$restApiPath/search")
    $enhancedSearchPath = [string](Get-ObjectProperty -Object $Config -Name "enhancedSearchPath" -DefaultValue "$restApiPath/search/jql")
    $searchMode = [string](Get-ObjectProperty -Object $Config -Name "searchMode" -DefaultValue "auto")
    $authentication = Get-ObjectProperty -Object $Config -Name "authentication"
    $export = Get-ObjectProperty -Object $Config -Name "export"
    $fieldMappings = Get-ObjectProperty -Object $Config -Name "fieldMappings"
    $additionalFields = ConvertTo-Array (Get-ObjectProperty -Object $Config -Name "additionalFields")
    $ignoredUsers = ConvertTo-Array (Get-ObjectProperty -Object $Config -Name "ignoredUsers")
    $writeProtection = Get-ObjectProperty -Object $Config -Name "writeProtection"
    $workflowPolicy = Get-ObjectProperty -Object $Config -Name "workflowPolicy"
    $deliveryTargetPolicy = Get-ObjectProperty -Object $Config -Name "deliveryTargetPolicy"
    $stageEvidencePolicy = Get-ObjectProperty -Object $Config -Name "stageEvidencePolicy"
    $assignmentPolicy = Get-ObjectProperty -Object $Config -Name "assignmentPolicy"
    $gitIntegration = Get-ObjectProperty -Object $Config -Name "gitIntegration"
    $issueEnrichment = Get-ObjectProperty -Object $Config -Name "issueEnrichment"
    $discovery = Get-ObjectProperty -Object $Config -Name "discovery"
    $boardValue = Get-ObjectProperty -Object $Config -Name "boardId"
    $mainEpic = [string](Get-ObjectProperty -Object $Config -Name "mainEpic" -DefaultValue "")

    if ($contentFormat -notin @("plain", "adf")) {
        throw "O campo 'contentFormat' deve ser 'plain' ou 'adf'."
    }

    $normalizedSearchMode = $searchMode.Trim().ToLowerInvariant()
    if ($normalizedSearchMode -notin @("auto", "legacy", "enhanced")) {
        throw "O campo 'searchMode' deve ser 'auto', 'legacy' ou 'enhanced'."
    }

    return [pscustomobject]@{
        BaseUrl = $baseUrl.TrimEnd('/')
        ProjectKey = $projectKey.Trim()
        BoardId = $boardValue
        RestApiPath = "/" + $restApiPath.Trim('/')
        RestApiV3Path = "/" + $restApiV3Path.Trim('/')
        AgileApiPath = "/" + $agileApiPath.Trim('/')
        SearchPath = "/" + $searchPath.Trim('/')
        EnhancedSearchPath = "/" + $enhancedSearchPath.Trim('/')
        SearchMode = $normalizedSearchMode
        ContentFormat = $contentFormat
        Authentication = $authentication
        Export = $export
        FieldMappings = $fieldMappings
        AdditionalFields = $additionalFields
        IgnoredUsers = $ignoredUsers
        WriteProtection = $writeProtection
        WorkflowPolicy = $workflowPolicy
        DeliveryTargetPolicy = $deliveryTargetPolicy
        StageEvidencePolicy = $stageEvidencePolicy
        AssignmentPolicy = $assignmentPolicy
        GitIntegration = $gitIntegration
        IssueEnrichment = $issueEnrichment
        Discovery = $discovery
        MainEpic = $mainEpic
    }
}

function Get-JiraOperationTargetIdentity {
    param([Parameter(Mandatory = $true)]$Operation)

    $issueKey = [string](Get-ObjectProperty -Object $Operation -Name "issueKey" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($issueKey)) {
        return "key:" + $issueKey.Trim().ToLowerInvariant()
    }

    $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($issueRef)) {
        return "ref:" + $issueRef.Trim().ToLowerInvariant()
    }

    return ""
}

function Test-JiraOperationHasMergeRequestEvidence {
    param([Parameter(Mandatory = $true)]$Operation)

    $notApplicableReason = [string](Get-ObjectProperty -Object $Operation -Name "notApplicableReason" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($notApplicableReason)) {
        return $false
    }

    foreach ($mergeRequest in (ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "mergeRequests"))) {
        $reference = [string](Get-ObjectProperty -Object $mergeRequest -Name "reference" -DefaultValue "")
        if (-not [string]::IsNullOrWhiteSpace($reference)) {
            return $true
        }
    }

    return $false
}

function Test-JiraOperationHasTestEvidence {
    param([Parameter(Mandatory = $true)]$Operation)

    $tests = @(ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "tests"))
    if ($tests.Count -eq 0) {
        return $false
    }

    foreach ($test in $tests) {
        $description = [string](Get-ObjectProperty -Object $test -Name "description" -DefaultValue "")
        $result = [string](Get-ObjectProperty -Object $test -Name "result" -DefaultValue "")
        if ([string]::IsNullOrWhiteSpace($description) -or [string]::IsNullOrWhiteSpace($result)) {
            return $false
        }
    }

    return $true
}

function Assert-JiraWorkflowTargetPolicy {
    param(
        [Parameter(Mandatory = $true)]$Contract,
        [Parameter(Mandatory = $true)]$Settings
    )

    $transitionOperations = @()
    foreach ($operation in (ConvertTo-Array (Get-ObjectProperty -Object $Contract -Name "operations"))) {
        $operationType = [string](Get-ObjectProperty -Object $operation -Name "operation" -DefaultValue (Get-ObjectProperty -Object $operation -Name "action" -DefaultValue ""))
        if ($operationType -ieq "transitionIssue") {
            $transitionOperations += ,$operation
        }
    }

    if ($transitionOperations.Count -eq 0) {
        return
    }

    $workflowPolicy = $Settings.WorkflowPolicy
    $requireMetadata = [bool](Get-ObjectProperty -Object $workflowPolicy -Name "requireFinalTargetMetadataForTransitions" -DefaultValue $false)
    if (-not $requireMetadata) {
        return
    }

    $deliveryAudience = [string](Get-ObjectProperty -Object $Contract -Name "deliveryAudience" -DefaultValue "")
    $finalTargetStatus = [string](Get-ObjectProperty -Object $Contract -Name "finalTargetStatus" -DefaultValue "")
    $executionTargetStatus = [string](Get-ObjectProperty -Object $Contract -Name "executionTargetStatus" -DefaultValue $finalTargetStatus)
    if ([string]::IsNullOrWhiteSpace($deliveryAudience)) {
        throw "Contratos com transicoes devem declarar 'deliveryAudience' como 'user-facing' ou 'internal-technical'."
    }
    if ([string]::IsNullOrWhiteSpace($finalTargetStatus)) {
        throw "Contratos com transicoes devem declarar 'finalTargetStatus' antes da autoria das operacoes."
    }
    if ([string]::IsNullOrWhiteSpace($executionTargetStatus)) {
        throw "Contratos com transicoes devem declarar um 'executionTargetStatus' valido ou omiti-lo para usar o alvo final."
    }

    $policyProperty = switch ($deliveryAudience.Trim().ToLowerInvariant()) {
        "user-facing" { "userFacing"; break }
        "internal-technical" { "internalTechnical"; break }
        default { throw "deliveryAudience invalido: '$deliveryAudience'. Use 'user-facing' ou 'internal-technical'." }
    }

    $configuredTarget = [string](Get-ObjectProperty -Object $Settings.DeliveryTargetPolicy -Name $policyProperty -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($configuredTarget)) {
        throw "O perfil do projeto nao define deliveryTargetPolicy.$policyProperty."
    }
    if ($finalTargetStatus -ine $configuredTarget) {
        throw "Estado-alvo incompativel com a politica: audience='$deliveryAudience' exige '$configuredTarget', mas o contrato declarou '$finalTargetStatus'."
    }

    foreach ($transitionOperation in $transitionOperations) {
        $expectedStatus = [string](Get-ObjectProperty -Object $transitionOperation -Name "expectedStatus" -DefaultValue "")
        $targetStatus = [string](Get-ObjectProperty -Object $transitionOperation -Name "targetStatus" -DefaultValue "")
        if ([string]::IsNullOrWhiteSpace($expectedStatus)) {
            throw "Toda transicao encadeada deve declarar 'expectedStatus' para validar a ordem e os gates de evidencia."
        }
        if ([string]::IsNullOrWhiteSpace($targetStatus)) {
            throw "Toda transicao encadeada deve declarar 'targetStatus'; transitionId isolado impede validar o caminho ate o estado final."
        }
    }

    if ($executionTargetStatus -ine $finalTargetStatus) {
        $developmentStatus = [string](Get-ObjectProperty -Object $Settings.StageEvidencePolicy -Name "developmentStatus" -DefaultValue "")
        $mergeRequestEvidenceKey = [string](Get-ObjectProperty -Object $Settings.StageEvidencePolicy -Name "mergeRequestEvidenceKey" -DefaultValue "merge-request")
        if ([string]::IsNullOrWhiteSpace($developmentStatus) -or $executionTargetStatus -ine $developmentStatus) {
            throw "executionTargetStatus somente pode divergir do alvo final para parar no gate de desenvolvimento configurado."
        }

        $pendingEvidence = @(ConvertTo-Array (Get-ObjectProperty -Object $Contract -Name "pendingEvidence"))
        $hasMergeRequestPending = $false
        foreach ($pendingItem in $pendingEvidence) {
            if ([string]$pendingItem -ieq $mergeRequestEvidenceKey) {
                $hasMergeRequestPending = $true
                break
            }
        }
        if (-not $hasMergeRequestPending) {
            throw "Contrato interrompido em '$developmentStatus' deve declarar pendingEvidence: ['$mergeRequestEvidenceKey']."
        }
    }

    $lastTransition = $transitionOperations[$transitionOperations.Count - 1]
    $lastTargetStatus = [string](Get-ObjectProperty -Object $lastTransition -Name "targetStatus" -DefaultValue "")
    if ($lastTargetStatus -ine $executionTargetStatus) {
        throw "A ultima transicao do contrato termina em '$lastTargetStatus', mas executionTargetStatus exige '$executionTargetStatus'."
    }
}

function Assert-JiraStageEvidencePolicy {
    param(
        [Parameter(Mandatory = $true)]$Contract,
        [Parameter(Mandatory = $true)]$Settings
    )

    $operations = @(ConvertTo-Array (Get-ObjectProperty -Object $Contract -Name "operations"))
    if ($operations.Count -eq 0) {
        return
    }

    $workflowPolicy = $Settings.WorkflowPolicy
    $requireMergeRequest = [bool](Get-ObjectProperty -Object $workflowPolicy -Name "requireMergeRequestToExitDevelopment" -DefaultValue $false)
    $requireTestEvidence = [bool](Get-ObjectProperty -Object $workflowPolicy -Name "requireTestEvidenceToExitTest" -DefaultValue $false)
    $developmentStatus = [string](Get-ObjectProperty -Object $Settings.StageEvidencePolicy -Name "developmentStatus" -DefaultValue "")
    $testStatus = [string](Get-ObjectProperty -Object $Settings.StageEvidencePolicy -Name "testStatus" -DefaultValue "")

    for ($index = 0; $index -lt $operations.Count; $index++) {
        $operation = $operations[$index]
        $operationType = [string](Get-ObjectProperty -Object $operation -Name "operation" -DefaultValue (Get-ObjectProperty -Object $operation -Name "action" -DefaultValue ""))
        if ($operationType -ine "transitionIssue") {
            continue
        }

        $expectedStatus = [string](Get-ObjectProperty -Object $operation -Name "expectedStatus" -DefaultValue "")
        $targetStatus = [string](Get-ObjectProperty -Object $operation -Name "targetStatus" -DefaultValue "")
        $targetIdentity = Get-JiraOperationTargetIdentity -Operation $operation
        if ([string]::IsNullOrWhiteSpace($targetIdentity)) {
            continue
        }

        $priorEvidence = @()
        for ($priorIndex = 0; $priorIndex -lt $index; $priorIndex++) {
            $candidate = $operations[$priorIndex]
            $candidateType = [string](Get-ObjectProperty -Object $candidate -Name "operation" -DefaultValue (Get-ObjectProperty -Object $candidate -Name "action" -DefaultValue ""))
            if ($candidateType -ieq "recordDevelopmentEvidence" -and (Get-JiraOperationTargetIdentity -Operation $candidate) -eq $targetIdentity) {
                $priorEvidence += ,$candidate
            }
        }

        if ($requireMergeRequest -and -not [string]::IsNullOrWhiteSpace($developmentStatus) -and $expectedStatus -ieq $developmentStatus -and $targetStatus -ine $developmentStatus) {
            $hasMergeRequest = $false
            foreach ($evidence in $priorEvidence) {
                if (Test-JiraOperationHasMergeRequestEvidence -Operation $evidence) {
                    $hasMergeRequest = $true
                    break
                }
            }
            if (-not $hasMergeRequest) {
                throw "Nao e permitido sair de '$developmentStatus' sem evidencia de Merge Request. Solicite ao desenvolvedor a criacao do MR para a branch de destino e a referencia !IID; sem ela, o contrato deve parar em '$developmentStatus'."
            }
        }

        if ($requireTestEvidence -and -not [string]::IsNullOrWhiteSpace($testStatus) -and $expectedStatus -ieq $testStatus -and $targetStatus -ine $testStatus) {
            $hasTests = $false
            foreach ($evidence in $priorEvidence) {
                if (Test-JiraOperationHasTestEvidence -Operation $evidence) {
                    $hasTests = $true
                    break
                }
            }
            if (-not $hasTests) {
                throw "Nao e permitido sair de '$testStatus' sem descrever os testes realmente executados e seus resultados em recordDevelopmentEvidence.tests."
            }
        }
    }
}

function Get-JiraIgnoredUserIdentifiers {
    param([Parameter(Mandatory = $true)]$Settings)

    $result = @()
    foreach ($ignoredUser in (ConvertTo-Array $Settings.IgnoredUsers)) {
        if ($ignoredUser -is [string]) {
            if (-not [string]::IsNullOrWhiteSpace([string]$ignoredUser)) {
                $result += [string]$ignoredUser
            }
            continue
        }

        foreach ($propertyName in @("displayName", "emailAddress", "accountId", "name")) {
            $value = [string](Get-ObjectProperty -Object $ignoredUser -Name $propertyName -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $result += $value
            }
        }
    }

    return @($result | Select-Object -Unique)
}

function Test-JiraUserIgnored {
    param(
        [AllowNull()]$User,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ($null -eq $User) {
        return $false
    }

    $candidateValues = @()
    if ($User -is [string]) {
        $candidateValues += [string]$User
    }
    else {
        foreach ($propertyName in @("displayName", "emailAddress", "accountId", "name")) {
            $value = [string](Get-ObjectProperty -Object $User -Name $propertyName -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $candidateValues += $value
            }
        }
    }

    foreach ($candidate in $candidateValues) {
        foreach ($ignoredIdentifier in (Get-JiraIgnoredUserIdentifiers -Settings $Settings)) {
            if ($candidate -ieq $ignoredIdentifier) {
                return $true
            }
        }
    }

    return $false
}

function Test-JiraTextContainsIgnoredUser {
    param(
        [AllowNull()][string]$Text,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $false
    }

    foreach ($ignoredIdentifier in (Get-JiraIgnoredUserIdentifiers -Settings $Settings)) {
        if ($Text.IndexOf($ignoredIdentifier, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $true
        }
    }

    return $false
}

function Remove-JiraIgnoredUserReferences {
    param(
        [AllowNull()][string]$Text,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }

    $result = $Text
    foreach ($ignoredIdentifier in (Get-JiraIgnoredUserIdentifiers -Settings $Settings)) {
        $result = [System.Text.RegularExpressions.Regex]::Replace(
            $result,
            [System.Text.RegularExpressions.Regex]::Escape($ignoredIdentifier),
            "",
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
    }

    return $result
}

function Get-JiraFieldMapping {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$LogicalName
    )

    return [string](Get-ObjectProperty -Object $Settings.FieldMappings -Name $LogicalName -DefaultValue "")
}

function Get-JiraHeaders {
    param([Parameter(Mandatory = $true)]$Settings)

    $headers = @{
        "Accept" = "application/json"
        "X-Atlassian-Token" = "no-check"
    }

    $authentication = $Settings.Authentication
    $authType = [string](Get-ObjectProperty -Object $authentication -Name "type" -DefaultValue "basic")

    switch ($authType.ToLowerInvariant()) {
        "none" {
            return $headers
        }
        "basic" {
            $username = [string](Get-ObjectProperty -Object $authentication -Name "username" -DefaultValue "")
            $tokenEnvVar = [string](Get-ObjectProperty -Object $authentication -Name "tokenEnvVar" -DefaultValue "JIRA_API_TOKEN")
            $token = [Environment]::GetEnvironmentVariable($tokenEnvVar)

            if ([string]::IsNullOrWhiteSpace($username)) {
                throw "Autenticacao basic requer 'authentication.username'."
            }
            if ([string]::IsNullOrWhiteSpace($token)) {
                throw "A variavel de ambiente '$tokenEnvVar' nao esta definida."
            }

            $bytes = [System.Text.Encoding]::UTF8.GetBytes("$username`:$token")
            $headers["Authorization"] = "Basic " + [Convert]::ToBase64String($bytes)
            return $headers
        }
        "bearer" {
            $tokenEnvVar = [string](Get-ObjectProperty -Object $authentication -Name "tokenEnvVar" -DefaultValue "JIRA_API_TOKEN")
            $token = [Environment]::GetEnvironmentVariable($tokenEnvVar)

            if ([string]::IsNullOrWhiteSpace($token)) {
                throw "A variavel de ambiente '$tokenEnvVar' nao esta definida."
            }

            $headers["Authorization"] = "Bearer $token"
            return $headers
        }
        default {
            throw "Tipo de autenticacao Jira nao suportado: '$authType'. Use basic, bearer ou none."
        }
    }
}

function ConvertTo-QueryString {
    param([AllowNull()][hashtable]$Query)

    if ($null -eq $Query -or $Query.Count -eq 0) {
        return ""
    }

    $pairs = @()
    foreach ($key in ($Query.Keys | Sort-Object)) {
        $value = $Query[$key]
        if ($null -eq $value) {
            continue
        }

        $encodedKey = [System.Uri]::EscapeDataString([string]$key)
        $encodedValue = [System.Uri]::EscapeDataString([string]$value)
        $pairs += "$encodedKey=$encodedValue"
    }

    if ($pairs.Count -eq 0) {
        return ""
    }

    return "?" + ($pairs -join "&")
}

function Get-JiraErrorBody {
    param([Parameter(Mandatory = $true)]$ErrorRecord)

    $errorDetails = [string](Get-ObjectProperty -Object $ErrorRecord.ErrorDetails -Name "Message" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($errorDetails)) {
        return $errorDetails
    }

    try {
        $response = $ErrorRecord.Exception.Response
        if ($null -eq $response) {
            return ""
        }

        $content = [string](Get-ObjectProperty -Object $response -Name "Content" -DefaultValue "")
        if (-not [string]::IsNullOrWhiteSpace($content)) {
            return $content
        }

        $getResponseStream = $response.PSObject.Methods["GetResponseStream"]
        if ($null -eq $getResponseStream) {
            return ""
        }

        $stream = $response.GetResponseStream()
        if ($null -eq $stream) {
            return ""
        }

        $reader = New-Object System.IO.StreamReader($stream)
        try {
            return $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
            $stream.Dispose()
        }
    }
    catch {
        return ""
    }
}

function Get-JiraWriteApiPath {
    param([Parameter(Mandatory = $true)]$Settings)

    if ($Settings.ContentFormat -eq "adf") {
        return $Settings.RestApiV3Path
    }

    return $Settings.RestApiPath
}

function Invoke-JiraRequest {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][ValidateSet("GET", "POST", "PUT", "DELETE")][string]$Method,
        [Parameter(Mandatory = $true)][string]$Path,
        [AllowNull()][hashtable]$Query,
        [AllowNull()]$Body
    )

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    $normalizedPath = "/" + $Path.Trim('/')
    $uri = $Settings.BaseUrl + $normalizedPath + (ConvertTo-QueryString -Query $Query)
    $headers = Get-JiraHeaders -Settings $Settings

    $parameters = @{
        Uri = $uri
        Method = $Method
        Headers = $headers
        ErrorAction = "Stop"
    }

    if ($null -ne $Body) {
        $parameters["ContentType"] = "application/json; charset=utf-8"
        $parameters["Body"] = ($Body | ConvertTo-Json -Depth 100 -Compress)
    }

    try {
        return Invoke-RestMethod @parameters
    }
    catch {
        $details = Get-JiraErrorBody -ErrorRecord $_
        if ([string]::IsNullOrWhiteSpace($details)) {
            throw "Falha na API Jira ($Method $normalizedPath): $($_.Exception.Message)"
        }

        throw "Falha na API Jira ($Method $normalizedPath): $($_.Exception.Message). Resposta: $details"
    }
}

function Get-AdfTextFragments {
    param([AllowNull()]$Node)

    if ($null -eq $Node) {
        return @()
    }

    if ($Node -is [string]) {
        return @($Node)
    }

    if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [string]) -and -not ($Node -is [System.Collections.IDictionary]) -and -not ($Node -is [System.Management.Automation.PSCustomObject])) {
        $arrayFragments = @()
        foreach ($item in $Node) {
            $arrayFragments += Get-AdfTextFragments -Node $item
        }
        return $arrayFragments
    }

    $type = [string](Get-ObjectProperty -Object $Node -Name "type" -DefaultValue "")
    $text = Get-ObjectProperty -Object $Node -Name "text"
    if ($null -ne $text) {
        return @([string]$text)
    }

    $fragments = @()
    $content = ConvertTo-Array (Get-ObjectProperty -Object $Node -Name "content")
    foreach ($child in $content) {
        $fragments += Get-AdfTextFragments -Node $child
    }

    if ($type -in @("paragraph", "heading", "listItem", "blockquote", "codeBlock")) {
        $fragments += "`n"
    }

    return $fragments
}

function ConvertFrom-JiraText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) {
        return ""
    }

    if ($Value -is [string]) {
        return $Value
    }

    $fragments = Get-AdfTextFragments -Node $Value
    $text = ($fragments -join "")
    $text = $text -replace "`r", ""
    $text = $text -replace "`n{3,}", "`n`n"
    return $text.Trim()
}

function ConvertTo-AdfDocument {
    param([AllowNull()][string]$Text)

    $paragraphs = @()
    $normalized = if ($null -eq $Text) { "" } else { $Text -replace "`r", "" }

    foreach ($line in ($normalized -split "`n")) {
        $content = @()
        if (-not [string]::IsNullOrEmpty($line)) {
            $content += [ordered]@{
                type = "text"
                text = $line
            }
        }

        $paragraphs += ,([ordered]@{
            type = "paragraph"
            content = $content
        })
    }

    return [ordered]@{
        type = "doc"
        version = 1
        content = $paragraphs
    }
}

function ConvertTo-JiraText {
    param(
        [AllowNull()][string]$Text,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ($Settings.ContentFormat -eq "adf") {
        return ConvertTo-AdfDocument -Text $Text
    }

    return $Text
}

function ConvertTo-CompactText {
    param([AllowNull()]$Value)

    if ($null -eq $Value) {
        return ""
    }

    if ($Value -is [string]) {
        return $Value
    }

    if ($Value -is [ValueType]) {
        return [string]$Value
    }

    $displayName = Get-ObjectProperty -Object $Value -Name "displayName"
    if ($null -ne $displayName) {
        return [string]$displayName
    }

    $name = Get-ObjectProperty -Object $Value -Name "name"
    if ($null -ne $name) {
        return [string]$name
    }

    $valueProperty = Get-ObjectProperty -Object $Value -Name "value"
    if ($null -ne $valueProperty) {
        return [string]$valueProperty
    }

    return ($Value | ConvertTo-Json -Depth 20 -Compress)
}

function Escape-MarkdownCell {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "-"
    }

    $value = $Text -replace "\|", "\\|"
    $value = $value -replace "`r?`n", "<br>"
    return $value.Trim()
}

function Get-IssueKeyFromOperation {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs,
        [switch]$AllowPlaceholder
    )

    $issueKey = [string](Get-ObjectProperty -Object $Operation -Name "issueKey" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($issueKey)) {
        return $issueKey
    }

    $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($issueRef)) {
        throw "A operacao precisa informar 'issueKey' ou 'issueRef'."
    }

    if ($CreatedIssueRefs.ContainsKey($issueRef)) {
        return [string]$CreatedIssueRefs[$issueRef]
    }

    if ($AllowPlaceholder) {
        return "<$issueRef>"
    }

    throw "A referencia '$issueRef' ainda nao foi resolvida. Crie a issue antes de usa-la."
}
