<#
Aplica um contrato declarativo de atualizacao no Jira.
Por seguranca, o modo padrao e DryRun. Use -OnlinePreflight para validar o estado
real do workflow antes da confirmacao e -Apply apenas para escrita explicita.

Uso:
  .\tools\apply-jira-update.ps1 -InputFile .\jira-update\srde-fase-01.json
  .\tools\apply-jira-update.ps1 -InputFile .\jira-update\srde-fase-01.json -DryRun -OnlinePreflight
  .\tools\apply-jira-update.ps1 -InputFile .\jira-update\srde-fase-01.json -Apply
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$InputFile,
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [switch]$DryRun,
    [switch]$OnlinePreflight,
    [switch]$Apply,
    [switch]$AllowReplay
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "jira-common.ps1")

$script:JiraCurrentUser = $null
$script:JiraAssigneeIdentifier = "accountId"

function Get-OperationType {
    param([Parameter(Mandatory = $true)]$Operation)

    $value = [string](Get-ObjectProperty -Object $Operation -Name "operation" -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($value)) {
        $value = [string](Get-ObjectProperty -Object $Operation -Name "action" -DefaultValue "")
    }

    if ([string]::IsNullOrWhiteSpace($value)) {
        throw "Operacao sem campo 'operation'."
    }

    return $value
}

function Require-TextProperty {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Context
    )

    $value = [string](Get-ObjectProperty -Object $Object -Name $Name -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($value)) {
        throw "$Context requer o campo '$Name'."
    }
    return $value
}

function Validate-IssueTarget {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][string]$Context
    )

    $issueKey = [string](Get-ObjectProperty -Object $Operation -Name "issueKey" -DefaultValue "")
    $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($issueKey) -and [string]::IsNullOrWhiteSpace($issueRef)) {
        throw "$Context requer 'issueKey' ou 'issueRef'."
    }
}


function Test-KeyInList {
    param(
        [AllowNull()][string]$IssueKey,
        [AllowNull()]$Keys
    )

    if ([string]::IsNullOrWhiteSpace($IssueKey)) {
        return $false
    }

    foreach ($configuredKey in (ConvertTo-Array $Keys)) {
        if ($IssueKey -ieq [string]$configuredKey) {
            return $true
        }
    }

    return $false
}

function Test-OperationHasAssigneeChange {
    param([Parameter(Mandatory = $true)]$Operation)

    if ($null -ne $Operation.PSObject.Properties["assignee"]) {
        return $true
    }

    $rawFields = Get-ObjectProperty -Object $Operation -Name "fields"
    return $null -ne $rawFields -and $null -ne $rawFields.PSObject.Properties["assignee"]
}

function Get-OperationAssigneeCandidate {
    param([Parameter(Mandatory = $true)]$Operation)

    $directProperty = $Operation.PSObject.Properties["assignee"]
    if ($null -ne $directProperty) {
        return $directProperty.Value
    }

    $rawFields = Get-ObjectProperty -Object $Operation -Name "fields"
    if ($null -ne $rawFields) {
        $rawProperty = $rawFields.PSObject.Properties["assignee"]
        if ($null -ne $rawProperty) {
            return $rawProperty.Value
        }
    }

    return $null
}

function Assert-TargetAssigneeAllowed {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$AssigneeIdentifier
    )

    $candidate = Get-OperationAssigneeCandidate -Operation $Operation
    if ($null -eq $candidate) {
        return
    }
    $candidate = Resolve-JiraContractValue -Value $candidate

    if (Test-JiraUserIgnored -User $candidate -Settings $Settings) {
        throw "Politica de escrita bloqueou atribuicao para usuario configurado como ignorado."
    }

    $accountId = ""
    if ($candidate -is [string] -and $AssigneeIdentifier -ieq "accountId") {
        $accountId = [string]$candidate
    }
    elseif (-not ($candidate -is [string])) {
        $accountId = [string](Get-ObjectProperty -Object $candidate -Name "accountId" -DefaultValue "")
    }

    if ([string]::IsNullOrWhiteSpace($accountId)) {
        return
    }

    $resolvedUser = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/user" -Query @{ accountId = $accountId } -Body $null
    if (Test-JiraUserIgnored -User $resolvedUser -Settings $Settings) {
        throw "Politica de escrita bloqueou atribuicao para usuario configurado como ignorado."
    }
}

function Get-OperationIssueKeysForPolicy {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    $keys = @()
    switch ($Type) {
        "createIssue" {
            $parentKey = [string](Get-ObjectProperty -Object $Operation -Name "parentKey" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($parentKey)) {
                $keys += $parentKey
            }
        }
        "linkIssues" {
            foreach ($propertyName in @("inwardIssueKey", "outwardIssueKey")) {
                $key = [string](Get-ObjectProperty -Object $Operation -Name $propertyName -DefaultValue "")
                if (-not [string]::IsNullOrWhiteSpace($key)) {
                    $keys += $key
                }
            }
        }
        default {
            $issueKey = [string](Get-ObjectProperty -Object $Operation -Name "issueKey" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($issueKey)) {
                $keys += $issueKey
            }

            $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($issueRef) -and $CreatedIssueRefs.ContainsKey($issueRef)) {
                $keys += [string]$CreatedIssueRefs[$issueRef]
            }
        }
    }

    return $keys
}

function Assert-StaticWritePolicy {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    $operationJson = $Operation | ConvertTo-Json -Depth 100 -Compress
    if (Test-JiraTextContainsIgnoredUser -Text $operationJson -Settings $Settings) {
        throw "Politica de escrita bloqueou referencia a usuario configurado como ignorado."
    }

    $policy = $Settings.WriteProtection
    $protectedIssueKeys = Get-ObjectProperty -Object $policy -Name "protectedIssueKeys"
    foreach ($key in (Get-OperationIssueKeysForPolicy -Type $Type -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs)) {
        if (Test-KeyInList -IssueKey $key -Keys $protectedIssueKeys) {
            throw "Politica de escrita bloqueou alteracao automatica da issue protegida '$key'."
        }
    }
}


function Get-ExistingOperationIssueKeys {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    $keys = @()
    switch ($Type) {
        "createIssue" {
            $parentKey = [string](Get-ObjectProperty -Object $Operation -Name "parentKey" -DefaultValue "")
            $parentRef = [string](Get-ObjectProperty -Object $Operation -Name "parentRef" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($parentKey)) {
                $keys += $parentKey
            }
            elseif (-not [string]::IsNullOrWhiteSpace($parentRef) -and $CreatedIssueRefs.ContainsKey($parentRef)) {
                $keys += [string]$CreatedIssueRefs[$parentRef]
            }
        }
        "linkIssues" {
            foreach ($pair in @(
                @("inwardIssueKey", "inwardIssueRef"),
                @("outwardIssueKey", "outwardIssueRef")
            )) {
                $key = [string](Get-ObjectProperty -Object $Operation -Name $pair[0] -DefaultValue "")
                $reference = [string](Get-ObjectProperty -Object $Operation -Name $pair[1] -DefaultValue "")
                if (-not [string]::IsNullOrWhiteSpace($key)) {
                    $keys += $key
                }
                elseif (-not [string]::IsNullOrWhiteSpace($reference) -and $CreatedIssueRefs.ContainsKey($reference)) {
                    $keys += [string]$CreatedIssueRefs[$reference]
                }
            }
        }
        default {
            $issueKey = [string](Get-ObjectProperty -Object $Operation -Name "issueKey" -DefaultValue "")
            $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($issueKey)) {
                $keys += $issueKey
            }
            elseif (-not [string]::IsNullOrWhiteSpace($issueRef) -and $CreatedIssueRefs.ContainsKey($issueRef)) {
                $keys += [string]$CreatedIssueRefs[$issueRef]
            }
        }
    }

    return @($keys | Where-Object { -not ([string]$_).StartsWith("<") } | Select-Object -Unique)
}

function Assert-DynamicWritePolicy {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    $policy = $Settings.WriteProtection
    $protectedSummaries = @(ConvertTo-Array (Get-ObjectProperty -Object $policy -Name "protectedIssueSummaries"))
    if ($protectedSummaries.Count -eq 0) {
        return
    }

    $normalizedProtected = @{}
    foreach ($summary in $protectedSummaries) {
        $normalized = Get-NormalizedJiraTextKey -Text ([string]$summary)
        if (-not [string]::IsNullOrWhiteSpace($normalized)) {
            $normalizedProtected[$normalized] = $true
        }
    }

    foreach ($issueKey in (Get-ExistingOperationIssueKeys -Type $Type -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs)) {
        $issue = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/issue/$issueKey" -Query @{ fields = "summary" } -Body $null
        $fields = Get-ObjectProperty -Object $issue -Name "fields"
        $summary = [string](Get-ObjectProperty -Object $fields -Name "summary" -DefaultValue "")
        if ($normalizedProtected.ContainsKey((Get-NormalizedJiraTextKey -Text $summary))) {
            throw "Politica de escrita bloqueou a issue institucional somente leitura '$issueKey'."
        }
    }
}

function Get-CurrentIssueSnapshot {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$IssueKey
    )

    return Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/issue/$IssueKey" -Query @{ fields = "summary,status,assignee,parent" } -Body $null
}

function Assert-ExpectedIssueStatus {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Issue,
        [Parameter(Mandatory = $true)][string]$IssueKey
    )

    $expected = @()
    $single = [string](Get-ObjectProperty -Object $Operation -Name "expectedStatus" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($single)) {
        $expected += $single
    }
    $expected += @(ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "expectedStatuses"))
    if ($expected.Count -eq 0) {
        return
    }

    $fields = Get-ObjectProperty -Object $Issue -Name "fields"
    $status = Get-ObjectProperty -Object $fields -Name "status"
    $currentStatus = [string](Get-ObjectProperty -Object $status -Name "name" -DefaultValue "")
    foreach ($allowed in $expected) {
        if ($currentStatus -ieq [string]$allowed) {
            return
        }
    }

    throw "Preflight bloqueou ${IssueKey}: status atual '$currentStatus'; esperado: $($expected -join ', ')."
}

function Get-OperationExpectedStatuses {
    param([Parameter(Mandatory = $true)]$Operation)

    $expected = @()
    $single = [string](Get-ObjectProperty -Object $Operation -Name "expectedStatus" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($single)) {
        $expected += $single
    }
    $expected += @(ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "expectedStatuses"))
    return @($expected | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
}

function Assert-PlannedIssueStatus {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][string]$IssueKey,
        [Parameter(Mandatory = $true)][string]$PlannedStatus
    )

    $expected = @(Get-OperationExpectedStatuses -Operation $Operation)
    if ($expected.Count -eq 0) {
        return
    }

    foreach ($allowed in $expected) {
        if ($PlannedStatus -ieq [string]$allowed) {
            return
        }
    }

    throw "DryRun bloqueou ${IssueKey}: estado planejado '$PlannedStatus'; esperado pela operacao: $($expected -join ', ')."
}

function Get-MatchingTransition {
    param(
        [Parameter(Mandatory = $true)]$TransitionResponse,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][string]$IssueKey
    )

    $transitions = @(ConvertTo-Array (Get-ObjectProperty -Object $TransitionResponse -Name "transitions"))
    $transitionId = [string](Get-ObjectProperty -Object $Operation -Name "transitionId" -DefaultValue "")
    $targetStatus = [string](Get-ObjectProperty -Object $Operation -Name "targetStatus" -DefaultValue "")
    $matches = @()

    foreach ($transition in $transitions) {
        $candidateId = [string](Get-ObjectProperty -Object $transition -Name "id" -DefaultValue "")
        $candidateName = [string](Get-ObjectProperty -Object $transition -Name "name" -DefaultValue "")
        $destination = Get-ObjectProperty -Object $transition -Name "to"
        $destinationName = [string](Get-ObjectProperty -Object $destination -Name "name" -DefaultValue "")

        if (-not [string]::IsNullOrWhiteSpace($transitionId)) {
            if ($candidateId -eq $transitionId) { $matches += $transition }
        }
        elseif ($candidateName -ieq $targetStatus -or $destinationName -ieq $targetStatus) {
            $matches += $transition
        }
    }

    if ($matches.Count -eq 0) {
        $available = @($transitions | ForEach-Object {
            $name = [string](Get-ObjectProperty -Object $_ -Name "name" -DefaultValue "")
            $id = [string](Get-ObjectProperty -Object $_ -Name "id" -DefaultValue "")
            $destination = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $_ -Name "to") -Name "name" -DefaultValue "")
            "$name (id=$id, destino=$destination)"
        })
        $requested = $targetStatus
        if (-not [string]::IsNullOrWhiteSpace($transitionId)) { $requested = "id=$transitionId" }
        throw "Preflight: transicao '$requested' indisponivel em $IssueKey. Disponiveis: $($available -join '; ')"
    }

    if ($matches.Count -gt 1) {
        throw "Preflight: mais de uma transicao corresponde ao destino solicitado em $IssueKey; informe transitionId."
    }

    return $matches[0]
}

function Invoke-OperationPreflight {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    if ($Type -in @("createIssue", "linkIssues")) {
        return
    }

    $issueRef = [string](Get-ObjectProperty -Object $Operation -Name "issueRef" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($issueRef)) {
        if (-not $CreatedIssueRefs.ContainsKey($issueRef) -or ([string]$CreatedIssueRefs[$issueRef]).StartsWith("<")) {
            Write-JiraWarn "Preflight online adiado para a referencia ainda nao criada '<$issueRef>'."
            return
        }
    }

    $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
    $issue = Get-CurrentIssueSnapshot -Settings $Settings -IssueKey $issueKey
    Assert-ExpectedIssueStatus -Operation $Operation -Issue $issue -IssueKey $issueKey

    if ($Type -eq "transitionIssue") {
        $fields = Get-ObjectProperty -Object $issue -Name "fields"
        $currentStatusObject = Get-ObjectProperty -Object $fields -Name "status"
        $currentStatus = [string](Get-ObjectProperty -Object $currentStatusObject -Name "name" -DefaultValue "")
        $targetStatus = [string](Get-ObjectProperty -Object $Operation -Name "targetStatus" -DefaultValue "")
        if (-not [string]::IsNullOrWhiteSpace($targetStatus) -and $currentStatus -ieq $targetStatus) {
            throw "Preflight bloqueou reexecucao: $issueKey ja esta em '$targetStatus'."
        }

        $transitions = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/issue/$issueKey/transitions" -Query @{ expand = "transitions.fields" } -Body $null
        $matched = Get-MatchingTransition -TransitionResponse $transitions -Operation $Operation -IssueKey $issueKey
        $destination = Get-ObjectProperty -Object $matched -Name "to"
        Write-JiraInfo "Preflight workflow: $issueKey '$currentStatus' -> '$([string](Get-ObjectProperty -Object $destination -Name 'name' -DefaultValue ''))'."
    }
}

function Get-JiraReplayLedgerPath {
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)
    return Join-Path $ProjectRoot "_jira_state/applied-contracts.json"
}

function Read-JiraReplayLedger {
    param([Parameter(Mandatory = $true)][string]$ProjectRoot)

    $path = Get-JiraReplayLedgerPath -ProjectRoot $ProjectRoot
    if (-not (Test-Path -LiteralPath $path)) {
        return [ordered]@{ schemaVersion = 1; appliedContracts = @() }
    }
    return Read-JsonFile -Path $path
}

function Assert-ContractReplayAllowed {
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$ContractHash,
        [switch]$AllowReplay
    )

    if ($AllowReplay) { return }
    $ledger = Read-JiraReplayLedger -ProjectRoot $ProjectRoot
    foreach ($entry in (ConvertTo-Array (Get-ObjectProperty -Object $ledger -Name "appliedContracts"))) {
        $knownHash = [string](Get-ObjectProperty -Object $entry -Name "sha256" -DefaultValue "")
        if ($knownHash -ieq $ContractHash) {
            throw "Contrato ja aplicado anteriormente. Use -AllowReplay somente apos revisar a auditoria e a idempotencia de todas as operacoes."
        }
    }
}

function Add-ContractToReplayLedger {
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$ContractHash,
        [Parameter(Mandatory = $true)][string]$ContractName,
        [Parameter(Mandatory = $true)][string]$ProjectKey
    )

    $ledger = Read-JiraReplayLedger -ProjectRoot $ProjectRoot
    $entries = @(ConvertTo-Array (Get-ObjectProperty -Object $ledger -Name "appliedContracts"))
    $entries += ,([ordered]@{
        sha256 = $ContractHash
        contractName = $ContractName
        projectKey = $ProjectKey
        appliedAt = (Get-Date).ToString("o")
    })
    $updated = [ordered]@{ schemaVersion = 1; appliedContracts = $entries }
    Write-Utf8File -Path (Get-JiraReplayLedgerPath -ProjectRoot $ProjectRoot) -Content ($updated | ConvertTo-Json -Depth 20)
}

function Assert-CurrentAssigneeCanChange {
    param(
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    if ($Type -ne "assignIssue" -and -not (Test-OperationHasAssigneeChange -Operation $Operation)) {
        return
    }

    if ($Type -eq "createIssue") {
        return
    }

    $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
    $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/issue/$issueKey" -Query @{ fields = "assignee" } -Body $null
    $fields = Get-ObjectProperty -Object $response -Name "fields"
    $currentAssignee = Get-ObjectProperty -Object $fields -Name "assignee"
    if (Test-JiraUserIgnored -User $currentAssignee -Settings $Settings) {
        throw "Politica de escrita preservou o responsavel atual porque ele esta configurado como usuario ignorado."
    }
}

function Validate-Contract {
    param([Parameter(Mandatory = $true)]$Contract)

    $schemaVersion = [int](Get-ObjectProperty -Object $Contract -Name "schemaVersion" -DefaultValue 0)
    if ($schemaVersion -ne 1) {
        throw "schemaVersion nao suportada: $schemaVersion. Esperado: 1."
    }

    $operations = @(ConvertTo-Array (Get-ObjectProperty -Object $Contract -Name "operations"))
    if ($operations.Count -eq 0) {
        throw "O contrato nao possui operacoes."
    }

    $operationIds = @{}
    for ($index = 0; $index -lt $operations.Count; $index++) {
        $operation = $operations[$index]
        $type = Get-OperationType -Operation $operation
        $context = "Operacao $($index + 1) ($type)"
        $operationId = [string](Get-ObjectProperty -Object $operation -Name "operationId" -DefaultValue "")

        if (-not [string]::IsNullOrWhiteSpace($operationId)) {
            if ($operationIds.ContainsKey($operationId)) {
                throw "$context usa operationId duplicado: '$operationId'."
            }
            $operationIds[$operationId] = $true
        }

        switch ($type) {
            "createIssue" {
                Require-TextProperty -Object $operation -Name "summary" -Context $context | Out-Null
                $issueType = [string](Get-ObjectProperty -Object $operation -Name "issueType" -DefaultValue "")
                $issueTypeId = [string](Get-ObjectProperty -Object $operation -Name "issueTypeId" -DefaultValue "")
                if ([string]::IsNullOrWhiteSpace($issueType) -and [string]::IsNullOrWhiteSpace($issueTypeId)) {
                    throw "$context requer 'issueType' ou 'issueTypeId'."
                }
            }
            "updateIssue" { Validate-IssueTarget -Operation $operation -Context $context }
            "addComment" {
                Validate-IssueTarget -Operation $operation -Context $context
                Require-TextProperty -Object $operation -Name "body" -Context $context | Out-Null
            }
            "transitionIssue" {
                Validate-IssueTarget -Operation $operation -Context $context
                $transitionId = [string](Get-ObjectProperty -Object $operation -Name "transitionId" -DefaultValue "")
                $targetStatus = [string](Get-ObjectProperty -Object $operation -Name "targetStatus" -DefaultValue "")
                if ([string]::IsNullOrWhiteSpace($transitionId) -and [string]::IsNullOrWhiteSpace($targetStatus)) {
                    throw "$context requer 'transitionId' ou 'targetStatus'."
                }
                if ($null -ne $operation.PSObject.Properties["fields"] -and $null -ne $operation.PSObject.Properties["transitionFields"]) {
                    throw "$context deve usar apenas 'fields' ou 'transitionFields'."
                }
            }
            "recordDevelopmentEvidence" {
                Validate-IssueTarget -Operation $operation -Context $context
                $notApplicableReason = [string](Get-ObjectProperty -Object $operation -Name "notApplicableReason" -DefaultValue "")
                if ([string]::IsNullOrWhiteSpace($notApplicableReason)) {
                    Require-TextProperty -Object $operation -Name "repository" -Context $context | Out-Null
                    Require-TextProperty -Object $operation -Name "branch" -Context $context | Out-Null
                    Require-TextProperty -Object $operation -Name "targetBranch" -Context $context | Out-Null
                    $mergeRequests = @(ConvertTo-Array (Get-ObjectProperty -Object $operation -Name "mergeRequests"))
                    if ($mergeRequests.Count -eq 0) {
                        throw "$context requer ao menos um item em 'mergeRequests' ou 'notApplicableReason'."
                    }
                    foreach ($mergeRequest in $mergeRequests) {
                        Require-TextProperty -Object $mergeRequest -Name "reference" -Context "$context mergeRequest" | Out-Null
                    }
                }

                foreach ($testEvidence in (ConvertTo-Array (Get-ObjectProperty -Object $operation -Name "tests"))) {
                    Require-TextProperty -Object $testEvidence -Name "description" -Context "$context teste" | Out-Null
                    Require-TextProperty -Object $testEvidence -Name "result" -Context "$context teste" | Out-Null
                }
            }
            "assignIssue" {
                Validate-IssueTarget -Operation $operation -Context $context
                if ($null -eq (Get-ObjectProperty -Object $operation -Name "assignee")) {
                    throw "$context requer 'assignee'."
                }
            }
            "modifyLabels" { Validate-IssueTarget -Operation $operation -Context $context }
            "linkIssues" {
                Require-TextProperty -Object $operation -Name "linkType" -Context $context | Out-Null
                $inwardKey = [string](Get-ObjectProperty -Object $operation -Name "inwardIssueKey" -DefaultValue "")
                $inwardRef = [string](Get-ObjectProperty -Object $operation -Name "inwardIssueRef" -DefaultValue "")
                $outwardKey = [string](Get-ObjectProperty -Object $operation -Name "outwardIssueKey" -DefaultValue "")
                $outwardRef = [string](Get-ObjectProperty -Object $operation -Name "outwardIssueRef" -DefaultValue "")
                if ([string]::IsNullOrWhiteSpace($inwardKey) -and [string]::IsNullOrWhiteSpace($inwardRef)) {
                    throw "$context requer 'inwardIssueKey' ou 'inwardIssueRef'."
                }
                if ([string]::IsNullOrWhiteSpace($outwardKey) -and [string]::IsNullOrWhiteSpace($outwardRef)) {
                    throw "$context requer 'outwardIssueKey' ou 'outwardIssueRef'."
                }
            }
            "logWork" {
                Validate-IssueTarget -Operation $operation -Context $context
                $timeSpent = [string](Get-ObjectProperty -Object $operation -Name "timeSpent" -DefaultValue "")
                $timeSpentSeconds = Get-ObjectProperty -Object $operation -Name "timeSpentSeconds"
                if ([string]::IsNullOrWhiteSpace($timeSpent) -and $null -eq $timeSpentSeconds) {
                    throw "$context requer 'timeSpent' ou 'timeSpentSeconds'."
                }
            }
            default {
                throw "$context possui tipo nao suportado. Tipos validos: createIssue, updateIssue, addComment, recordDevelopmentEvidence, transitionIssue, assignIssue, modifyLabels, linkIssues, logWork."
            }
        }
    }
}


function Get-CurrentJiraUserReference {
    if ($null -eq $script:JiraCurrentUser) {
        throw "A referencia @currentUser requer preflight online ou modo Apply."
    }

    $identifierField = $script:JiraAssigneeIdentifier
    $identifierValue = [string](Get-ObjectProperty -Object $script:JiraCurrentUser -Name $identifierField -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($identifierValue) -and $identifierField -ine "accountId") {
        $identifierField = "accountId"
        $identifierValue = [string](Get-ObjectProperty -Object $script:JiraCurrentUser -Name $identifierField -DefaultValue "")
    }
    if ([string]::IsNullOrWhiteSpace($identifierValue)) {
        throw "O Jira nao retornou o identificador necessario para @currentUser."
    }

    return @{ $identifierField = $identifierValue }
}

function Resolve-JiraContractValue {
    param([AllowNull()]$Value)

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [string]) {
        if ([string]$Value -ieq "@currentUser") {
            return Get-CurrentJiraUserReference
        }
        return $Value
    }

    if ($Value -is [System.Collections.IDictionary] -or $Value -is [System.Management.Automation.PSCustomObject]) {
        $alias = [string](Get-ObjectProperty -Object $Value -Name "alias" -DefaultValue "")
        if ($alias -ieq "currentUser") {
            return Get-CurrentJiraUserReference
        }

        $result = @{}
        $source = ConvertTo-HashtableDeep -InputObject $Value
        foreach ($key in $source.Keys) {
            $result[[string]$key] = Resolve-JiraContractValue -Value $source[$key]
        }
        return $result
    }

    if ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [string])) {
        $items = @()
        foreach ($item in $Value) {
            $items += ,(Resolve-JiraContractValue -Value $item)
        }
        return $items
    }

    return $Value
}

function ConvertTo-AssigneeObject {
    param(
        [AllowNull()]$Assignee,
        [Parameter(Mandatory = $true)][string]$IdentifierField
    )

    if ($null -eq $Assignee) {
        return $null
    }

    $resolved = Resolve-JiraContractValue -Value $Assignee
    if ($resolved -is [string]) {
        return @{ $IdentifierField = [string]$resolved }
    }

    return ConvertTo-HashtableDeep -InputObject $resolved
}

function ConvertTo-ComponentObjects {
    param([AllowNull()]$Components)

    $result = @()
    foreach ($component in (ConvertTo-Array $Components)) {
        if ($component -is [string]) {
            $result += ,@{ name = [string]$component }
        }
        else {
            $result += ,(ConvertTo-HashtableDeep -InputObject $component)
        }
    }
    return $result
}

function Set-LogicalMappedField {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Fields,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$LogicalName,
        [switch]$TextValue,
        [switch]$UserValue
    )

    $property = $Operation.PSObject.Properties[$LogicalName]
    if ($null -eq $property) {
        return
    }

    $fieldId = Get-JiraFieldMapping -Settings $Settings -LogicalName $LogicalName
    if ([string]::IsNullOrWhiteSpace($fieldId)) {
        throw "A operacao usa '$LogicalName', mas 'fieldMappings.$LogicalName' nao esta configurado."
    }

    $value = $property.Value
    if ($TextValue) {
        $value = ConvertTo-JiraText -Text ([string]$value) -Settings $Settings
    }
    elseif ($UserValue) {
        $value = ConvertTo-AssigneeObject -Assignee $value -IdentifierField $script:JiraAssigneeIdentifier
    }
    else {
        $value = Resolve-JiraContractValue -Value $value
    }
    $Fields[$fieldId] = ConvertTo-HashtableDeep -InputObject $value
}

function Resolve-ReferenceKey {
    param(
        [AllowNull()][string]$IssueKey,
        [AllowNull()][string]$IssueRef,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs,
        [switch]$AllowPlaceholder
    )

    if (-not [string]::IsNullOrWhiteSpace($IssueKey)) {
        return $IssueKey
    }

    if ([string]::IsNullOrWhiteSpace($IssueRef)) {
        throw "Referencia de issue ausente."
    }

    if ($CreatedIssueRefs.ContainsKey($IssueRef)) {
        return [string]$CreatedIssueRefs[$IssueRef]
    }

    if ($AllowPlaceholder) {
        return "<$IssueRef>"
    }

    throw "A referencia '$IssueRef' ainda nao foi resolvida."
}

function New-IssueFields {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs,
        [Parameter(Mandatory = $true)][string]$AssigneeIdentifier,
        [switch]$AllowPlaceholder
    )

    $fields = @{}
    $customFields = Get-ObjectProperty -Object $Operation -Name "fields"
    if ($null -ne $customFields) {
        $fields = Resolve-JiraContractValue -Value $customFields
    }

    $fields["project"] = @{ key = $Settings.ProjectKey }

    $issueTypeId = [string](Get-ObjectProperty -Object $Operation -Name "issueTypeId" -DefaultValue "")
    $issueType = [string](Get-ObjectProperty -Object $Operation -Name "issueType" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($issueTypeId)) {
        $fields["issuetype"] = @{ id = $issueTypeId }
    }
    else {
        $fields["issuetype"] = @{ name = $issueType }
    }

    $fields["summary"] = [string](Get-ObjectProperty -Object $Operation -Name "summary" -DefaultValue "")

    $descriptionProperty = $Operation.PSObject.Properties["description"]
    if ($null -ne $descriptionProperty) {
        $fields["description"] = ConvertTo-JiraText -Text ([string]$descriptionProperty.Value) -Settings $Settings
    }

    $labelsProperty = $Operation.PSObject.Properties["labels"]
    if ($null -ne $labelsProperty) {
        $fields["labels"] = @(ConvertTo-Array $labelsProperty.Value)
    }

    $componentsProperty = $Operation.PSObject.Properties["components"]
    if ($null -ne $componentsProperty) {
        $fields["components"] = @(ConvertTo-ComponentObjects $componentsProperty.Value)
    }

    $assigneeProperty = $Operation.PSObject.Properties["assignee"]
    if ($null -ne $assigneeProperty) {
        $fields["assignee"] = ConvertTo-AssigneeObject -Assignee $assigneeProperty.Value -IdentifierField $AssigneeIdentifier
    }

    $parentKey = [string](Get-ObjectProperty -Object $Operation -Name "parentKey" -DefaultValue "")
    $parentRef = [string](Get-ObjectProperty -Object $Operation -Name "parentRef" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($parentKey) -or -not [string]::IsNullOrWhiteSpace($parentRef)) {
        $resolvedParent = Resolve-ReferenceKey -IssueKey $parentKey -IssueRef $parentRef -CreatedIssueRefs $CreatedIssueRefs -AllowPlaceholder:$AllowPlaceholder
        $fields["parent"] = @{ key = $resolvedParent }
    }

    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "acceptanceCriteria" -TextValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "storyPoints"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "epicLink"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "sprint"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "refinementOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "developmentOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "testOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "homologationOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "productionOwner" -UserValue

    return $fields
}

function New-UpdateFields {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$AssigneeIdentifier
    )

    $fields = @{}
    $customFields = Get-ObjectProperty -Object $Operation -Name "fields"
    if ($null -ne $customFields) {
        $fields = Resolve-JiraContractValue -Value $customFields
    }

    foreach ($propertyName in @("summary", "priority")) {
        $property = $Operation.PSObject.Properties[$propertyName]
        if ($null -ne $property) {
            if ($propertyName -eq "priority" -and $property.Value -is [string]) {
                $fields[$propertyName] = @{ name = [string]$property.Value }
            }
            else {
                $fields[$propertyName] = ConvertTo-HashtableDeep -InputObject $property.Value
            }
        }
    }

    $descriptionProperty = $Operation.PSObject.Properties["description"]
    if ($null -ne $descriptionProperty) {
        $fields["description"] = ConvertTo-JiraText -Text ([string]$descriptionProperty.Value) -Settings $Settings
    }

    $labelsProperty = $Operation.PSObject.Properties["labels"]
    if ($null -ne $labelsProperty) {
        $fields["labels"] = @(ConvertTo-Array $labelsProperty.Value)
    }

    $componentsProperty = $Operation.PSObject.Properties["components"]
    if ($null -ne $componentsProperty) {
        $fields["components"] = @(ConvertTo-ComponentObjects $componentsProperty.Value)
    }

    $assigneeProperty = $Operation.PSObject.Properties["assignee"]
    if ($null -ne $assigneeProperty) {
        $fields["assignee"] = ConvertTo-AssigneeObject -Assignee $assigneeProperty.Value -IdentifierField $AssigneeIdentifier
    }

    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "acceptanceCriteria" -TextValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "storyPoints"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "epicLink"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "sprint"
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "refinementOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "developmentOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "testOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "homologationOwner" -UserValue
    Set-LogicalMappedField -Fields $fields -Operation $Operation -Settings $Settings -LogicalName "productionOwner" -UserValue

    return $fields
}

function Get-TransitionId {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$IssueKey,
        [Parameter(Mandatory = $true)]$Operation
    )

    $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiPath)/issue/$IssueKey/transitions" -Query @{ expand = "transitions.fields" } -Body $null
    $matched = Get-MatchingTransition -TransitionResponse $response -Operation $Operation -IssueKey $IssueKey
    return [string](Get-ObjectProperty -Object $matched -Name "id" -DefaultValue "")
}

function Show-DryRunOperation {
    param(
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Type,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs
    )

    $target = ""
    if ($Type -notin @("createIssue", "linkIssues")) {
        $target = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs -AllowPlaceholder
    }

    switch ($Type) {
        "createIssue" {
            $operationId = [string](Get-ObjectProperty -Object $Operation -Name "operationId" -DefaultValue "")
            Write-Host ("[{0}] createIssue: tipo='{1}', resumo='{2}', referencia='{3}'" -f $Index, (Get-ObjectProperty -Object $Operation -Name "issueType" -DefaultValue (Get-ObjectProperty -Object $Operation -Name "issueTypeId" -DefaultValue "")), (Get-ObjectProperty -Object $Operation -Name "summary" -DefaultValue ""), $operationId)
            if (-not [string]::IsNullOrWhiteSpace($operationId)) {
                $CreatedIssueRefs[$operationId] = "<$operationId>"
            }
        }
        "updateIssue" { Write-Host "[$Index] updateIssue: $target" }
        "addComment" { Write-Host "[$Index] addComment: $target" }
        "recordDevelopmentEvidence" { Write-Host "[$Index] recordDevelopmentEvidence: $target" }
        "transitionIssue" { Write-Host "[$Index] transitionIssue: $target -> $([string](Get-ObjectProperty -Object $Operation -Name 'targetStatus' -DefaultValue (Get-ObjectProperty -Object $Operation -Name 'transitionId' -DefaultValue '')))" }
        "assignIssue" { Write-Host "[$Index] assignIssue: $target" }
        "modifyLabels" { Write-Host "[$Index] modifyLabels: $target" }
        "linkIssues" {
            $inward = Resolve-ReferenceKey -IssueKey ([string](Get-ObjectProperty -Object $Operation -Name "inwardIssueKey" -DefaultValue "")) -IssueRef ([string](Get-ObjectProperty -Object $Operation -Name "inwardIssueRef" -DefaultValue "")) -CreatedIssueRefs $CreatedIssueRefs -AllowPlaceholder
            $outward = Resolve-ReferenceKey -IssueKey ([string](Get-ObjectProperty -Object $Operation -Name "outwardIssueKey" -DefaultValue "")) -IssueRef ([string](Get-ObjectProperty -Object $Operation -Name "outwardIssueRef" -DefaultValue "")) -CreatedIssueRefs $CreatedIssueRefs -AllowPlaceholder
            Write-Host "[$Index] linkIssues: $inward --$([string](Get-ObjectProperty -Object $Operation -Name 'linkType' -DefaultValue ''))--> $outward"
        }
        "logWork" { Write-Host "[$Index] logWork: $target" }
    }
}


function New-DevelopmentEvidenceComment {
    param([Parameter(Mandatory = $true)]$Operation)

    $notApplicableReason = [string](Get-ObjectProperty -Object $Operation -Name "notApplicableReason" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($notApplicableReason)) {
        return "Evidencia de desenvolvimento Git: nao aplicavel.`n`nMotivo:`n$notApplicableReason"
    }

    $lines = @(
        "Evidencia de desenvolvimento",
        "",
        "Repositorio: $([string](Get-ObjectProperty -Object $Operation -Name 'repository' -DefaultValue ''))",
        "Branch: $([string](Get-ObjectProperty -Object $Operation -Name 'branch' -DefaultValue ''))",
        "Destino: $([string](Get-ObjectProperty -Object $Operation -Name 'targetBranch' -DefaultValue ''))",
        "",
        "Merge Requests:"
    )

    foreach ($mergeRequest in (ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "mergeRequests"))) {
        $reference = [string](Get-ObjectProperty -Object $mergeRequest -Name "reference" -DefaultValue "")
        $role = [string](Get-ObjectProperty -Object $mergeRequest -Name "role" -DefaultValue "")
        $status = [string](Get-ObjectProperty -Object $mergeRequest -Name "status" -DefaultValue "")
        $url = [string](Get-ObjectProperty -Object $mergeRequest -Name "url" -DefaultValue "")
        $details = @()
        if (-not [string]::IsNullOrWhiteSpace($role)) { $details += "papel=$role" }
        if (-not [string]::IsNullOrWhiteSpace($status)) { $details += "status=$status" }
        if (-not [string]::IsNullOrWhiteSpace($url)) { $details += "url=$url" }
        $suffix = ""
        if ($details.Count -gt 0) { $suffix = " (" + ($details -join ", ") + ")" }
        $lines += "- $reference$suffix"
    }

    $tests = @(ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "tests"))
    if ($tests.Count -gt 0) {
        $lines += ""
        $lines += "Testes realizados:"
        foreach ($testEvidence in $tests) {
            $description = [string](Get-ObjectProperty -Object $testEvidence -Name "description" -DefaultValue "")
            $result = [string](Get-ObjectProperty -Object $testEvidence -Name "result" -DefaultValue "")
            $command = [string](Get-ObjectProperty -Object $testEvidence -Name "command" -DefaultValue "")
            $details = [string](Get-ObjectProperty -Object $testEvidence -Name "details" -DefaultValue "")
            $line = "- $description — resultado: $result"
            if (-not [string]::IsNullOrWhiteSpace($command)) { $line += " — comando: $command" }
            if (-not [string]::IsNullOrWhiteSpace($details)) { $line += " — detalhes: $details" }
            $lines += $line
        }
    }

    $summary = [string](Get-ObjectProperty -Object $Operation -Name "summary" -DefaultValue "")
    if (-not [string]::IsNullOrWhiteSpace($summary)) {
        $lines += ""
        $lines += "Escopo/evidencia:"
        $lines += $summary
    }

    return ($lines -join "`n")
}

function Invoke-Operation {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)]$Operation,
        [Parameter(Mandatory = $true)][hashtable]$CreatedIssueRefs,
        [Parameter(Mandatory = $true)][string]$AssigneeIdentifier
    )

    $type = Get-OperationType -Operation $Operation
    $writeApiPath = Get-JiraWriteApiPath -Settings $Settings

    switch ($type) {
        "createIssue" {
            $fields = New-IssueFields -Operation $Operation -Settings $Settings -CreatedIssueRefs $CreatedIssueRefs -AssigneeIdentifier $AssigneeIdentifier
            $response = Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issue" -Query $null -Body @{ fields = $fields }
            $createdKey = [string](Get-ObjectProperty -Object $response -Name "key" -DefaultValue "")
            if ([string]::IsNullOrWhiteSpace($createdKey)) {
                throw "O Jira nao retornou a chave da issue criada."
            }

            $operationId = [string](Get-ObjectProperty -Object $Operation -Name "operationId" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($operationId)) {
                $CreatedIssueRefs[$operationId] = $createdKey
            }
            return [ordered]@{ issueKey = $createdKey; message = "Issue criada" }
        }
        "updateIssue" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $fields = New-UpdateFields -Operation $Operation -Settings $Settings -AssigneeIdentifier $AssigneeIdentifier
            if ($fields.Count -eq 0) {
                throw "updateIssue para $issueKey nao possui campos para atualizar."
            }
            Invoke-JiraRequest -Settings $Settings -Method PUT -Path "$writeApiPath/issue/$issueKey" -Query $null -Body @{ fields = $fields } | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Issue atualizada" }
        }
        "addComment" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $bodyText = [string](Get-ObjectProperty -Object $Operation -Name "body" -DefaultValue "")
            Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issue/$issueKey/comment" -Query $null -Body @{ body = (ConvertTo-JiraText -Text $bodyText -Settings $Settings) } | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Comentario adicionado" }
        }
        "recordDevelopmentEvidence" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $bodyText = New-DevelopmentEvidenceComment -Operation $Operation
            Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issue/$issueKey/comment" -Query $null -Body @{ body = (ConvertTo-JiraText -Text $bodyText -Settings $Settings) } | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Evidencia de desenvolvimento registrada" }
        }
        "transitionIssue" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $transitionId = Get-TransitionId -Settings $Settings -IssueKey $issueKey -Operation $Operation
            $body = [ordered]@{ transition = @{ id = $transitionId } }
            $transitionFields = Get-ObjectProperty -Object $Operation -Name "transitionFields"
            if ($null -eq $transitionFields) {
                $transitionFields = Get-ObjectProperty -Object $Operation -Name "fields"
            }
            if ($null -ne $transitionFields) {
                $body["fields"] = Resolve-JiraContractValue -Value $transitionFields
            }
            $transitionComment = [string](Get-ObjectProperty -Object $Operation -Name "comment" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($transitionComment)) {
                $body["update"] = @{ comment = @(@{ add = @{ body = (ConvertTo-JiraText -Text $transitionComment -Settings $Settings) } }) }
            }
            Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issue/$issueKey/transitions" -Query $null -Body $body | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Transicao aplicada"; transitionId = $transitionId }
        }
        "assignIssue" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $assignee = ConvertTo-AssigneeObject -Assignee (Get-ObjectProperty -Object $Operation -Name "assignee") -IdentifierField $AssigneeIdentifier
            Invoke-JiraRequest -Settings $Settings -Method PUT -Path "$writeApiPath/issue/$issueKey/assignee" -Query $null -Body $assignee | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Responsavel atualizado" }
        }
        "modifyLabels" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $updates = @()
            foreach ($label in (ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "add"))) {
                $updates += ,@{ add = [string]$label }
            }
            foreach ($label in (ConvertTo-Array (Get-ObjectProperty -Object $Operation -Name "remove"))) {
                $updates += ,@{ remove = [string]$label }
            }
            if ($updates.Count -eq 0) {
                throw "modifyLabels para $issueKey nao possui labels em 'add' ou 'remove'."
            }
            Invoke-JiraRequest -Settings $Settings -Method PUT -Path "$writeApiPath/issue/$issueKey" -Query $null -Body @{ update = @{ labels = $updates } } | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Labels atualizadas" }
        }
        "linkIssues" {
            $inward = Resolve-ReferenceKey -IssueKey ([string](Get-ObjectProperty -Object $Operation -Name "inwardIssueKey" -DefaultValue "")) -IssueRef ([string](Get-ObjectProperty -Object $Operation -Name "inwardIssueRef" -DefaultValue "")) -CreatedIssueRefs $CreatedIssueRefs
            $outward = Resolve-ReferenceKey -IssueKey ([string](Get-ObjectProperty -Object $Operation -Name "outwardIssueKey" -DefaultValue "")) -IssueRef ([string](Get-ObjectProperty -Object $Operation -Name "outwardIssueRef" -DefaultValue "")) -CreatedIssueRefs $CreatedIssueRefs
            $body = [ordered]@{
                type = @{ name = [string](Get-ObjectProperty -Object $Operation -Name "linkType" -DefaultValue "") }
                inwardIssue = @{ key = $inward }
                outwardIssue = @{ key = $outward }
            }
            $comment = [string](Get-ObjectProperty -Object $Operation -Name "comment" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($comment)) {
                $body["comment"] = @{ body = (ConvertTo-JiraText -Text $comment -Settings $Settings) }
            }
            Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issueLink" -Query $null -Body $body | Out-Null
            return [ordered]@{ issueKey = "$inward,$outward"; message = "Issues relacionadas" }
        }
        "logWork" {
            $issueKey = Get-IssueKeyFromOperation -Operation $Operation -CreatedIssueRefs $CreatedIssueRefs
            $body = [ordered]@{}
            $timeSpent = [string](Get-ObjectProperty -Object $Operation -Name "timeSpent" -DefaultValue "")
            $timeSpentSeconds = Get-ObjectProperty -Object $Operation -Name "timeSpentSeconds"
            if (-not [string]::IsNullOrWhiteSpace($timeSpent)) {
                $body["timeSpent"] = $timeSpent
            }
            else {
                $body["timeSpentSeconds"] = [int]$timeSpentSeconds
            }
            $started = [string](Get-ObjectProperty -Object $Operation -Name "started" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($started)) {
                $body["started"] = $started
            }
            $comment = [string](Get-ObjectProperty -Object $Operation -Name "comment" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($comment)) {
                $body["comment"] = ConvertTo-JiraText -Text $comment -Settings $Settings
            }
            Invoke-JiraRequest -Settings $Settings -Method POST -Path "$writeApiPath/issue/$issueKey/worklog" -Query $null -Body $body | Out-Null
            return [ordered]@{ issueKey = $issueKey; message = "Trabalho registrado" }
        }
    }
}

$results = @()
$createdIssueRefs = @{}
$contractPath = $null
$contractHash = ""
$settings = $null
$mode = "DryRun"

try {
    if ($DryRun -and $Apply) {
        throw "Use apenas um modo: -DryRun ou -Apply."
    }

    $isApply = [bool]$Apply
    if ($isApply) {
        $mode = "Apply"
    }

    $projectRoot = Get-ProjectRoot -ScriptPath $MyInvocation.MyCommand.Path
    $contractPath = Resolve-RepositoryPath -ProjectRoot $projectRoot -Path $InputFile -MustExist
    $contractHash = (Get-FileHash -LiteralPath $contractPath -Algorithm SHA256).Hash
    $contract = Read-JsonFile -Path $contractPath

    Validate-Contract -Contract $contract

    $contractProjectKey = [string](Get-ObjectProperty -Object $contract -Name "projectKey" -DefaultValue "")
    $operations = @(ConvertTo-Array (Get-ObjectProperty -Object $contract -Name "operations"))
    $optionalConfigPath = Resolve-RepositoryPath -ProjectRoot $projectRoot -Path $ConfigFile

    if ($isApply -or $OnlinePreflight -or (Test-Path -LiteralPath $optionalConfigPath)) {
        if (-not (Test-Path -LiteralPath $optionalConfigPath)) {
            throw "Configuracao Jira local nao encontrada: $optionalConfigPath"
        }
        $config = Read-EffectiveJiraConfig -ProjectRoot $projectRoot -ConfigFile $ConfigFile
        $settings = Get-JiraSettings -Config $config
        $script:JiraAssigneeIdentifier = [string](Get-ObjectProperty -Object $config -Name "assigneeIdentifier" -DefaultValue "accountId")

        if (-not [string]::IsNullOrWhiteSpace($contractProjectKey) -and $contractProjectKey -ine $settings.ProjectKey) {
            throw "O contrato aponta para '$contractProjectKey', mas a configuracao aponta para '$($settings.ProjectKey)'."
        }

        Assert-JiraWorkflowTargetPolicy -Contract $contract -Settings $settings
        Assert-JiraStageEvidencePolicy -Contract $contract -Settings $settings
    }

    if ($isApply -or $OnlinePreflight) {
        $script:JiraCurrentUser = Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.RestApiPath)/myself" -Query $null -Body $null
        Assert-ContractReplayAllowed -ProjectRoot $projectRoot -ContractHash $contractHash -AllowReplay:$AllowReplay
    }

    if (-not $isApply) {
        $displayProjectKey = $contractProjectKey
        if ([string]::IsNullOrWhiteSpace($displayProjectKey)) {
            $displayProjectKey = "(nao informado no contrato)"
        }

        Write-JiraInfo "Projeto Jira (contrato): $displayProjectKey"
        Write-JiraInfo "Contrato: $contractPath"
        Write-JiraInfo "SHA-256: $contractHash"
        Write-JiraInfo "Operacoes: $($operations.Count)"
        Write-JiraWarn "MODO DRY-RUN: nenhuma alteracao sera enviada ao Jira."
        if ($OnlinePreflight) {
            Write-JiraInfo "Preflight online ativo: estado, protecoes e transicoes serao consultados no Jira."
        }
        else {
            Write-JiraWarn "O DryRun local nao garante validadores ocultos do workflow. Use -OnlinePreflight antes da aplicacao."
        }

        $plannedStatuses = @{}
        $plannedIssueMutations = @{}
        $deferredOnlinePreflights = 0

        for ($index = 0; $index -lt $operations.Count; $index++) {
            $operation = $operations[$index]
            $type = Get-OperationType -Operation $operation
            $issueKeyForPlan = ""
            $deferOnlinePreflight = $false

            if ($type -notin @("createIssue", "linkIssues")) {
                $issueKeyForPlan = Get-IssueKeyFromOperation -Operation $operation -CreatedIssueRefs $createdIssueRefs -AllowPlaceholder
                if ((-not [string]::IsNullOrWhiteSpace($issueKeyForPlan)) -and (-not $issueKeyForPlan.StartsWith("<"))) {
                    if ($plannedStatuses.ContainsKey($issueKeyForPlan)) {
                        $deferOnlinePreflight = $true
                        Assert-PlannedIssueStatus -Operation $operation -IssueKey $issueKeyForPlan -PlannedStatus ([string]$plannedStatuses[$issueKeyForPlan])
                    }
                    elseif ($type -eq "transitionIssue" -and $plannedIssueMutations.ContainsKey($issueKeyForPlan)) {
                        # Atribuicoes e outras mutacoes anteriores podem alterar as transicoes
                        # disponibilizadas pelo workflow. A validacao online correta ocorre
                        # sequencialmente no Apply, imediatamente antes da transicao.
                        $deferOnlinePreflight = $true
                    }
                }
            }

            if ($null -ne $settings) {
                Assert-StaticWritePolicy -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
            }
            if ($OnlinePreflight) {
                Assert-DynamicWritePolicy -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
                Assert-TargetAssigneeAllowed -Operation $operation -Settings $settings -AssigneeIdentifier $script:JiraAssigneeIdentifier
                if ($deferOnlinePreflight) {
                    $deferredOnlinePreflights++
                    Write-JiraWarn "Preflight online adiado para a operacao $($index + 1): depende do estado planejado '$([string]$plannedStatuses[$issueKeyForPlan])' em $issueKeyForPlan. A etapa sera revalidada imediatamente antes do Apply."
                }
                else {
                    Invoke-OperationPreflight -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
                }
            }
            Show-DryRunOperation -Index ($index + 1) -Type $type -Operation $operation -CreatedIssueRefs $createdIssueRefs

            if (-not [string]::IsNullOrWhiteSpace($issueKeyForPlan) -and -not $issueKeyForPlan.StartsWith("<")) {
                if ($type -eq "transitionIssue") {
                    $targetStatus = [string](Get-ObjectProperty -Object $operation -Name "targetStatus" -DefaultValue "")
                    if (-not [string]::IsNullOrWhiteSpace($targetStatus)) {
                        $plannedStatuses[$issueKeyForPlan] = $targetStatus
                    }
                    else {
                        $plannedStatuses.Remove($issueKeyForPlan)
                    }
                }

                if ($type -in @("assignIssue", "updateIssue", "transitionIssue")) {
                    $plannedIssueMutations[$issueKeyForPlan] = $true
                }
            }
        }

        if ($OnlinePreflight) {
            if ($deferredOnlinePreflights -gt 0) {
                Write-JiraOk "Estado atual validado. $deferredOnlinePreflights operacao(oes) encadeada(s) sera(ao) revalidada(s) sequencialmente durante o Apply. Nenhuma alteracao foi aplicada."
            }
            else {
                Write-JiraOk "Contrato e estado atual validados. Nenhuma alteracao foi aplicada."
            }
        }
        else {
            Write-JiraOk "Contrato validado localmente em DryRun."
        }
        exit 0
    }

    Write-JiraInfo "Projeto Jira (configuracao efetiva): $($settings.ProjectKey)"
    Write-JiraInfo "Contrato: $contractPath"
    Write-JiraInfo "SHA-256: $contractHash"
    Write-JiraWarn "MODO APPLY: as alteracoes serao enviadas ao Jira."

    for ($index = 0; $index -lt $operations.Count; $index++) {
        $operation = $operations[$index]
        $type = Get-OperationType -Operation $operation
        Write-JiraInfo "Aplicando operacao $($index + 1)/$($operations.Count): $type"

        try {
            Assert-StaticWritePolicy -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
            Assert-DynamicWritePolicy -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
            Assert-TargetAssigneeAllowed -Operation $operation -Settings $settings -AssigneeIdentifier $script:JiraAssigneeIdentifier
            Assert-CurrentAssigneeCanChange -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs
            Invoke-OperationPreflight -Type $type -Operation $operation -Settings $settings -CreatedIssueRefs $createdIssueRefs

            $operationResult = Invoke-Operation -Settings $settings -Operation $operation -CreatedIssueRefs $createdIssueRefs -AssigneeIdentifier $script:JiraAssigneeIdentifier
            $results += ,([ordered]@{
                index = $index + 1
                operation = $type
                status = "success"
                result = $operationResult
            })
            Write-JiraOk "$type concluida."
        }
        catch {
            $results += ,([ordered]@{
                index = $index + 1
                operation = $type
                status = "failed"
                error = $_.Exception.Message
            })
            throw
        }
    }

    $auditDir = Join-Path $projectRoot "_jira_updates_applied"
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $contractBaseName = [System.IO.Path]::GetFileNameWithoutExtension($contractPath)
    $auditPath = Join-Path $auditDir "$contractBaseName-applied-$timestamp.json"
    $audit = [ordered]@{
        schemaVersion = 1
        appliedAt = (Get-Date).ToString("o")
        projectKey = $settings.ProjectKey
        contractPath = $contractPath
        contractSha256 = $contractHash
        createdIssueRefs = $createdIssueRefs
        results = $results
    }
    Write-Utf8File -Path $auditPath -Content ($audit | ConvertTo-Json -Depth 100)
    Add-ContractToReplayLedger -ProjectRoot $projectRoot -ContractHash $contractHash -ContractName $contractBaseName -ProjectKey $settings.ProjectKey

    Write-JiraOk "Todas as operacoes foram aplicadas."
    Write-Host "Auditoria local: $auditPath"
    Write-Host "Registro antirreexecucao: $(Get-JiraReplayLedgerPath -ProjectRoot $projectRoot)"
    exit 0
}
catch {
    if ($mode -eq "Apply" -and $null -ne $contractPath -and $null -ne $settings) {
        try {
            $projectRootForFailure = Get-ProjectRoot -ScriptPath $MyInvocation.MyCommand.Path
            $auditDirForFailure = Join-Path $projectRootForFailure "_jira_updates_applied"
            $timestampForFailure = Get-Date -Format "yyyyMMdd-HHmmss"
            $contractBaseForFailure = [System.IO.Path]::GetFileNameWithoutExtension($contractPath)
            $failurePath = Join-Path $auditDirForFailure "$contractBaseForFailure-failed-$timestampForFailure.json"
            $failureAudit = [ordered]@{
                schemaVersion = 1
                failedAt = (Get-Date).ToString("o")
                projectKey = $settings.ProjectKey
                contractPath = $contractPath
                contractSha256 = $contractHash
                createdIssueRefs = $createdIssueRefs
                results = $results
                error = $_.Exception.Message
            }
            Write-Utf8File -Path $failurePath -Content ($failureAudit | ConvertTo-Json -Depth 100)
            Write-JiraWarn "Auditoria parcial gravada em: $failurePath"
        }
        catch {
            Write-JiraWarn "Nao foi possivel gravar a auditoria parcial: $($_.Exception.Message)"
        }
    }

    Write-JiraFail $_.Exception.Message
    exit 1
}
