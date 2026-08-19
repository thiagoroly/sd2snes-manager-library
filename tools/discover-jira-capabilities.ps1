<#
Descobre, em modo somente leitura, as capacidades de escrita do projeto Jira:
- identidade autenticada;
- permissoes relevantes;
- campos disponiveis e obrigatorios por tipo de issue;
- transicoes disponiveis para o Epic principal, seus filhos e issues adicionais configuradas;
- metadados de edicao para o mesmo escopo resolvido automaticamente.

Uso:
  .\tools\discover-jira-capabilities.ps1
  .\tools\discover-jira-capabilities.ps1 -ConfigFile tools/jira/agent-jira.local.json
#>

[CmdletBinding()]
param(
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [string]$OutputDir,
    [string]$Timestamp,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "jira-common.ps1")

function ConvertTo-AllowedValueSummary {
    param(
        [AllowNull()]$AllowedValues,
        [int]$Limit = 50,
        [Parameter(Mandatory = $true)]$Settings
    )

    $result = @()
    $values = @(ConvertTo-Array $AllowedValues)
    $count = 0
    foreach ($value in $values) {
        if ($count -ge $Limit) {
            break
        }

        if (Test-JiraUserIgnored -User $value -Settings $Settings) {
            continue
        }

        if ($value -is [string] -or $value -is [System.ValueType]) {
            $result += (Remove-JiraIgnoredUserReferences -Text ([string]$value) -Settings $Settings)
            $count++
            continue
        }

        $summary = [ordered]@{}
        foreach ($propertyName in @("id", "key", "name", "value", "displayName", "accountId")) {
            $propertyValue = [string](Get-ObjectProperty -Object $value -Name $propertyName -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($propertyValue)) {
                $summary[$propertyName] = Remove-JiraIgnoredUserReferences -Text $propertyValue -Settings $Settings
            }
        }

        if ($summary.Count -gt 0) {
            $result += ,$summary
        }
        else {
            $result += ,(ConvertTo-HashtableDeep -InputObject $value)
        }
        $count++
    }

    return [ordered]@{
        total = $values.Count
        truncated = ($values.Count -gt $Limit)
        values = @($result)
    }
}

function ConvertTo-FieldMetadataSummary {
    param(
        [Parameter(Mandatory = $true)]$Field,
        [int]$AllowedValuesLimit = 50,
        [Parameter(Mandatory = $true)]$Settings
    )

    $schema = Get-ObjectProperty -Object $Field -Name "schema"
    $fieldId = [string](Get-ObjectProperty -Object $Field -Name "fieldId" -DefaultValue "")
    if ([string]::IsNullOrWhiteSpace($fieldId)) {
        $fieldId = [string](Get-ObjectProperty -Object $Field -Name "key" -DefaultValue "")
    }

    return [ordered]@{
        fieldId = $fieldId
        key = [string](Get-ObjectProperty -Object $Field -Name "key" -DefaultValue $fieldId)
        name = [string](Get-ObjectProperty -Object $Field -Name "name" -DefaultValue "")
        required = [bool](Get-ObjectProperty -Object $Field -Name "required" -DefaultValue $false)
        hasDefaultValue = [bool](Get-ObjectProperty -Object $Field -Name "hasDefaultValue" -DefaultValue $false)
        operations = @(ConvertTo-Array (Get-ObjectProperty -Object $Field -Name "operations"))
        schema = [ordered]@{
            type = [string](Get-ObjectProperty -Object $schema -Name "type" -DefaultValue "")
            items = [string](Get-ObjectProperty -Object $schema -Name "items" -DefaultValue "")
            custom = [string](Get-ObjectProperty -Object $schema -Name "custom" -DefaultValue "")
            customId = Get-ObjectProperty -Object $schema -Name "customId"
            system = [string](Get-ObjectProperty -Object $schema -Name "system" -DefaultValue "")
        }
        allowedValues = ConvertTo-AllowedValueSummary -AllowedValues (Get-ObjectProperty -Object $Field -Name "allowedValues") -Limit $AllowedValuesLimit -Settings $Settings
    }
}

function Get-PagedValues {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$CollectionProperty,
        [int]$PageSize = 50
    )

    $result = @()
    $startAt = 0

    while ($true) {
        $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path $Path -Query @{
            startAt = $startAt
            maxResults = $PageSize
        } -Body $null

        $pageItems = @(ConvertTo-Array (Get-ObjectProperty -Object $response -Name $CollectionProperty))
        foreach ($item in $pageItems) {
            $result += ,$item
        }

        $isLast = [bool](Get-ObjectProperty -Object $response -Name "isLast" -DefaultValue $false)
        $total = [int](Get-ObjectProperty -Object $response -Name "total" -DefaultValue $result.Count)
        if ($pageItems.Count -eq 0 -or $isLast -or $result.Count -ge $total) {
            break
        }

        $startAt += $pageItems.Count
    }

    return $result
}


function Test-JiraSearchEndpointUnavailable {
    param([Parameter(Mandatory = $true)]$ErrorRecord)

    $message = [string]$ErrorRecord.Exception.Message
    return (
        $message -match "404 \(Not Found\)" -or
        $message -match "405 \(Method Not Allowed\)" -or
        $message -match "410 \(Gone\)"
    )
}

function Invoke-JiraDiscoverySearchPage {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][ValidateSet("legacy", "enhanced")][string]$Mode,
        [Parameter(Mandatory = $true)][string]$Jql,
        [Parameter(Mandatory = $true)][int]$PageSize,
        [int]$StartAt = 0,
        [AllowNull()][string]$NextPageToken
    )

    $fields = @("key", "summary", "issuetype", "parent")
    if ($Mode -eq "legacy") {
        $body = [ordered]@{
            jql = $Jql
            startAt = $StartAt
            maxResults = $PageSize
            fields = $fields
        }
        return Invoke-JiraRequest -Settings $Settings -Method POST -Path $Settings.SearchPath -Query $null -Body $body
    }

    $body = [ordered]@{
        jql = $Jql
        maxResults = $PageSize
        fields = $fields
    }
    if (-not [string]::IsNullOrWhiteSpace($NextPageToken)) {
        $body["nextPageToken"] = $NextPageToken
    }
    return Invoke-JiraRequest -Settings $Settings -Method POST -Path $Settings.EnhancedSearchPath -Query $null -Body $body
}

function Get-EpicChildIssueKeys {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$EpicKey,
        [int]$PageSize = 100
    )

    if ([string]::IsNullOrWhiteSpace($EpicKey)) {
        return @()
    }

    $escapedEpicKey = $EpicKey.Replace('"', '\"')
    $jql = "parent = `"$escapedEpicKey`" ORDER BY created ASC"
    $result = New-Object System.Collections.Generic.List[string]
    $startAt = 0
    $nextPageToken = ""
    $fallbackUsed = $false
    $activeSearchMode = if ($Settings.SearchMode -eq "auto") { "enhanced" } else { $Settings.SearchMode }

    while ($true) {
        try {
            $response = Invoke-JiraDiscoverySearchPage -Settings $Settings -Mode $activeSearchMode -Jql $jql -PageSize $PageSize -StartAt $startAt -NextPageToken $nextPageToken
        }
        catch {
            if ($Settings.SearchMode -eq "auto" -and -not $fallbackUsed -and (Test-JiraSearchEndpointUnavailable -ErrorRecord $_)) {
                $activeSearchMode = if ($activeSearchMode -eq "enhanced") { "legacy" } else { "enhanced" }
                $fallbackUsed = $true
                $startAt = 0
                $nextPageToken = ""
                $result.Clear()
                Write-JiraWarn "Endpoint de busca indisponivel ao descobrir filhos do Epic; tentando modo '$activeSearchMode'."
                continue
            }
            throw
        }

        $pageIssues = @(ConvertTo-Array (Get-ObjectProperty -Object $response -Name "issues"))
        foreach ($issue in $pageIssues) {
            $key = [string](Get-ObjectProperty -Object $issue -Name "key" -DefaultValue "")
            if (-not [string]::IsNullOrWhiteSpace($key)) {
                $result.Add($key.Trim())
            }
        }

        if ($activeSearchMode -eq "legacy") {
            $total = [int](Get-ObjectProperty -Object $response -Name "total" -DefaultValue $result.Count)
            if ($pageIssues.Count -eq 0 -or $result.Count -ge $total) {
                break
            }
            $startAt += $pageIssues.Count
            continue
        }

        $isLast = [bool](Get-ObjectProperty -Object $response -Name "isLast" -DefaultValue $false)
        $nextPageToken = [string](Get-ObjectProperty -Object $response -Name "nextPageToken" -DefaultValue "")
        if ($pageIssues.Count -eq 0 -or $isLast -or [string]::IsNullOrWhiteSpace($nextPageToken)) {
            break
        }
    }

    return @($result)
}

function Merge-JiraIssueKeys {
    param([object[]]$Groups)

    $result = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($group in @($Groups)) {
        foreach ($rawKey in @(ConvertTo-Array $group)) {
            $key = [string]$rawKey
            if ([string]::IsNullOrWhiteSpace($key)) {
                continue
            }
            $key = $key.Trim()
            $normalized = $key.ToUpperInvariant()
            if (-not $seen.ContainsKey($normalized)) {
                $seen[$normalized] = $true
                $result.Add($key)
            }
        }
    }
    return @($result)
}

function Get-CreateMetadata {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string[]]$RequestedIssueTypes,
        [int]$AllowedValuesLimit = 50
    )

    $issueTypePath = "$($Settings.RestApiV3Path)/issue/createmeta/$($Settings.ProjectKey)/issuetypes"
    $availableTypes = @(Get-PagedValues -Settings $Settings -Path $issueTypePath -CollectionProperty "issueTypes")
    $selectedTypes = @()

    foreach ($requestedName in $RequestedIssueTypes) {
        $matches = @($availableTypes | Where-Object {
            [string](Get-ObjectProperty -Object $_ -Name "name" -DefaultValue "") -ieq $requestedName
        })

        if ($matches.Count -eq 0) {
            $selectedTypes += ,([ordered]@{
                id = ""
                name = $requestedName
                available = $false
                subtask = $false
                fields = @()
                error = "Tipo de issue nao encontrado no projeto."
            })
            continue
        }

        foreach ($issueType in $matches) {
            $issueTypeId = [string](Get-ObjectProperty -Object $issueType -Name "id" -DefaultValue "")
            $fieldPath = "$($Settings.RestApiV3Path)/issue/createmeta/$($Settings.ProjectKey)/issuetypes/$issueTypeId"
            $rawFields = @(Get-PagedValues -Settings $Settings -Path $fieldPath -CollectionProperty "fields")
            $fields = @()
            foreach ($field in $rawFields) {
                $fields += ,(ConvertTo-FieldMetadataSummary -Field $field -AllowedValuesLimit $AllowedValuesLimit -Settings $Settings)
            }

            $selectedTypes += ,([ordered]@{
                id = $issueTypeId
                name = [string](Get-ObjectProperty -Object $issueType -Name "name" -DefaultValue "")
                available = $true
                subtask = [bool](Get-ObjectProperty -Object $issueType -Name "subtask" -DefaultValue $false)
                fields = @($fields | Sort-Object @{ Expression = { -not $_.required } }, name)
                error = ""
            })
        }
    }

    return [ordered]@{
        availableIssueTypes = @($availableTypes | ForEach-Object {
            [ordered]@{
                id = [string](Get-ObjectProperty -Object $_ -Name "id" -DefaultValue "")
                name = [string](Get-ObjectProperty -Object $_ -Name "name" -DefaultValue "")
                subtask = [bool](Get-ObjectProperty -Object $_ -Name "subtask" -DefaultValue $false)
            }
        })
        selectedIssueTypes = @($selectedTypes)
    }
}

function Get-TransitionMetadata {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string[]]$IssueKeys,
        [int]$AllowedValuesLimit = 50
    )

    $result = @()
    foreach ($issueKey in $IssueKeys) {
        if ([string]::IsNullOrWhiteSpace($issueKey)) {
            continue
        }

        try {
            $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiV3Path)/issue/$issueKey/transitions" -Query @{
                expand = "transitions.fields"
                includeUnavailableTransitions = "true"
            } -Body $null

            $transitions = @()
            foreach ($transition in (ConvertTo-Array (Get-ObjectProperty -Object $response -Name "transitions"))) {
                $to = Get-ObjectProperty -Object $transition -Name "to"
                $fieldsObject = Get-ObjectProperty -Object $transition -Name "fields"
                $transitionFields = @()
                if ($null -ne $fieldsObject) {
                    foreach ($property in $fieldsObject.PSObject.Properties) {
                        $fieldSummary = ConvertTo-FieldMetadataSummary -Field $property.Value -AllowedValuesLimit $AllowedValuesLimit -Settings $Settings
                        if ([string]::IsNullOrWhiteSpace([string]$fieldSummary.fieldId)) {
                            $fieldSummary["fieldId"] = $property.Name
                            $fieldSummary["key"] = $property.Name
                        }
                        $transitionFields += ,$fieldSummary
                    }
                }

                $transitions += ,([ordered]@{
                    id = [string](Get-ObjectProperty -Object $transition -Name "id" -DefaultValue "")
                    name = [string](Get-ObjectProperty -Object $transition -Name "name" -DefaultValue "")
                    available = [bool](Get-ObjectProperty -Object $transition -Name "isAvailable" -DefaultValue $true)
                    to = [ordered]@{
                        id = [string](Get-ObjectProperty -Object $to -Name "id" -DefaultValue "")
                        name = [string](Get-ObjectProperty -Object $to -Name "name" -DefaultValue "")
                        category = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $to -Name "statusCategory") -Name "name" -DefaultValue "")
                    }
                    fields = @($transitionFields)
                })
            }

            $result += ,([ordered]@{
                issueKey = $issueKey
                transitions = @($transitions)
                error = ""
            })
        }
        catch {
            $result += ,([ordered]@{
                issueKey = $issueKey
                transitions = @()
                error = $_.Exception.Message
            })
        }
    }

    return $result
}

function Get-EditMetadata {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string[]]$IssueKeys,
        [int]$AllowedValuesLimit = 50
    )

    $result = @()
    foreach ($issueKey in $IssueKeys) {
        if ([string]::IsNullOrWhiteSpace($issueKey)) {
            continue
        }

        try {
            $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiV3Path)/issue/$issueKey/editmeta" -Query $null -Body $null
            $fieldsObject = Get-ObjectProperty -Object $response -Name "fields"
            $fields = @()
            if ($null -ne $fieldsObject) {
                foreach ($property in $fieldsObject.PSObject.Properties) {
                    $summary = ConvertTo-FieldMetadataSummary -Field $property.Value -AllowedValuesLimit $AllowedValuesLimit -Settings $Settings
                    if ([string]::IsNullOrWhiteSpace([string]$summary.fieldId)) {
                        $summary["fieldId"] = $property.Name
                        $summary["key"] = $property.Name
                    }
                    $fields += ,$summary
                }
            }

            $result += ,([ordered]@{
                issueKey = $issueKey
                fields = @($fields | Sort-Object name)
                error = ""
            })
        }
        catch {
            $result += ,([ordered]@{
                issueKey = $issueKey
                fields = @()
                error = $_.Exception.Message
            })
        }
    }

    return $result
}

function Get-PermissionSummary {
    param([Parameter(Mandatory = $true)]$Settings)

    $permissionKeys = @(
        "BROWSE_PROJECTS",
        "CREATE_ISSUES",
        "EDIT_ISSUES",
        "ASSIGN_ISSUES",
        "TRANSITION_ISSUES",
        "ADD_COMMENTS",
        "WORK_ON_ISSUES",
        "LINK_ISSUES"
    )

    try {
        $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path "$($Settings.RestApiV3Path)/mypermissions" -Query @{
            projectKey = $Settings.ProjectKey
            permissions = ($permissionKeys -join ",")
        } -Body $null

        $permissionsObject = Get-ObjectProperty -Object $response -Name "permissions"
        $result = @()
        foreach ($key in $permissionKeys) {
            $permission = Get-DynamicProperty -Object $permissionsObject -PropertyName $key
            $result += ,([ordered]@{
                key = $key
                name = [string](Get-ObjectProperty -Object $permission -Name "name" -DefaultValue "")
                havePermission = [bool](Get-ObjectProperty -Object $permission -Name "havePermission" -DefaultValue $false)
            })
        }
        return [ordered]@{ values = @($result); error = "" }
    }
    catch {
        return [ordered]@{ values = @(); error = $_.Exception.Message }
    }
}

function New-CapabilitiesMarkdown {
    param([Parameter(Mandatory = $true)]$Context)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Capacidades Jira - $($Context.projectKey)")
    $lines.Add("")
    $lines.Add("Gerado em: $($Context.generatedAt)")
    $lines.Add("")
    $lines.Add("## Conta autenticada")
    $lines.Add("")
    $lines.Add("- Nome: **$($Context.currentUser.displayName)**")
    $lines.Add("- Conta ativa: $($Context.currentUser.active)")
    $lines.Add("- Account ID presente: $(-not [string]::IsNullOrWhiteSpace([string]$Context.currentUser.accountId))")
    $lines.Add("")
    $lines.Add("## Escopo de descoberta")
    $lines.Add("")
    $lines.Add("- Epic principal: **$($Context.discoveryScope.mainEpic)**")
    $lines.Add("- Descoberta automatica de filhos: $($Context.discoveryScope.autoDiscoverEpicChildren)")
    $lines.Add("- Filhos diretos descobertos: $($Context.discoveryScope.epicChildIssueKeys.Count)")
    $lines.Add("- Issues consultadas para transicoes: $($Context.discoveryScope.resolvedTransitionIssueKeys.Count)")
    $lines.Add("- Issues consultadas para edicao: $($Context.discoveryScope.resolvedEditMetadataIssueKeys.Count)")
    $lines.Add("")

    $lines.Add("## Permissoes no projeto")
    $lines.Add("")
    if (-not [string]::IsNullOrWhiteSpace([string]$Context.permissions.error)) {
        $lines.Add("Falha ao consultar permissoes: $($Context.permissions.error)")
    }
    else {
        $lines.Add("| Permissao | Disponivel |")
        $lines.Add("|---|---|")
        foreach ($permission in $Context.permissions.values) {
            $lines.Add("| $($permission.key) | $($permission.havePermission) |")
        }
    }
    $lines.Add("")

    $lines.Add("## Metadados de criacao")
    $lines.Add("")
    foreach ($issueType in $Context.createMetadata.selectedIssueTypes) {
        $lines.Add("### $($issueType.name)")
        $lines.Add("")
        if (-not $issueType.available) {
            $lines.Add("Tipo indisponivel: $($issueType.error)")
            $lines.Add("")
            continue
        }

        $requiredFields = @($issueType.fields | Where-Object { $_.required })
        if ($requiredFields.Count -eq 0) {
            $lines.Add("Nenhum campo adicional obrigatorio foi informado pela API.")
        }
        else {
            $lines.Add("**Campos obrigatorios**")
            $lines.Add("")
            $lines.Add("| ID | Nome | Tipo |")
            $lines.Add("|---|---|---|")
            foreach ($field in $requiredFields) {
                $lines.Add("| $($field.fieldId) | $($field.name) | $($field.schema.type) |")
            }
        }
        $lines.Add("")

        $interestingIds = @("parent", "description", "assignee", "labels", "priority", "duedate", "timetracking")
        $interestingFields = @($issueType.fields | Where-Object {
            $_.fieldId -in $interestingIds -or $_.name -match "(?i)criter|story point|carga hor|estim"
        })
        if ($interestingFields.Count -gt 0) {
            $lines.Add("**Campos relevantes localizados**")
            $lines.Add("")
            $lines.Add("| ID | Nome | Obrigatorio | Tipo |")
            $lines.Add("|---|---|---|---|")
            foreach ($field in $interestingFields) {
                $lines.Add("| $($field.fieldId) | $($field.name) | $($field.required) | $($field.schema.type) |")
            }
            $lines.Add("")
        }
    }

    $lines.Add("## Transicoes consultadas")
    $lines.Add("")
    foreach ($issue in $Context.transitions) {
        $lines.Add("### $($issue.issueKey)")
        $lines.Add("")
        if (-not [string]::IsNullOrWhiteSpace([string]$issue.error)) {
            $lines.Add("Falha: $($issue.error)")
        }
        elseif ($issue.transitions.Count -eq 0) {
            $lines.Add("Nenhuma transicao disponivel para a conta autenticada.")
        }
        else {
            $lines.Add("| ID | Transicao | Destino | Disponivel |")
            $lines.Add("|---|---|---|---|")
            foreach ($transition in $issue.transitions) {
                $lines.Add("| $($transition.id) | $($transition.name) | $($transition.to.name) | $($transition.available) |")
            }
        }
        $lines.Add("")
    }

    $lines.Add("## Metadados de edicao")
    $lines.Add("")
    foreach ($issue in $Context.editMetadata) {
        $lines.Add("### $($issue.issueKey)")
        $lines.Add("")
        if (-not [string]::IsNullOrWhiteSpace([string]$issue.error)) {
            $lines.Add("Falha: $($issue.error)")
        }
        else {
            $lines.Add("Campos editaveis: $($issue.fields.Count)")
        }
        $lines.Add("")
    }

    return ($lines -join [Environment]::NewLine)
}

try {
    $projectRoot = Get-ProjectRoot -ScriptPath $MyInvocation.MyCommand.Path
    $config = Read-EffectiveJiraConfig -ProjectRoot $projectRoot -ConfigFile $ConfigFile
    $settings = Get-JiraSettings -Config $config

    $resolvedOutputDir = $OutputDir
    if ([string]::IsNullOrWhiteSpace($resolvedOutputDir)) {
        $resolvedOutputDir = Join-Path $projectRoot "_jira_export"
    }
    elseif (-not [System.IO.Path]::IsPathRooted($resolvedOutputDir)) {
        $resolvedOutputDir = Join-Path $projectRoot $resolvedOutputDir
    }

    $discoveryConfig = $settings.Discovery
    $requestedIssueTypes = @(ConvertTo-Array (Get-ObjectProperty -Object $discoveryConfig -Name "issueTypes"))
    if ($requestedIssueTypes.Count -eq 0) {
        $requestedIssueTypes = @("Story", "Tarefa", "Sub-task")
    }

    $explicitTransitionIssueKeys = @(ConvertTo-Array (Get-ObjectProperty -Object $discoveryConfig -Name "transitionIssueKeys"))
    $explicitEditMetadataIssueKeys = @(ConvertTo-Array (Get-ObjectProperty -Object $discoveryConfig -Name "editMetadataIssueKeys"))
    $autoDiscoverEpicChildren = [bool](Get-ObjectProperty -Object $discoveryConfig -Name "autoDiscoverEpicChildren" -DefaultValue $true)
    $includeMainEpic = [bool](Get-ObjectProperty -Object $discoveryConfig -Name "includeMainEpic" -DefaultValue $true)
    $discoveryPageSize = [int](Get-ObjectProperty -Object $discoveryConfig -Name "pageSize" -DefaultValue 100)
    if ($discoveryPageSize -le 0) {
        $discoveryPageSize = 100
    }
    $allowedValuesLimit = [int](Get-ObjectProperty -Object $discoveryConfig -Name "allowedValuesLimit" -DefaultValue 50)
    if ($allowedValuesLimit -le 0) {
        $allowedValuesLimit = 50
    }

    $epicChildIssueKeys = @()
    if ($autoDiscoverEpicChildren -and -not [string]::IsNullOrWhiteSpace($settings.MainEpic)) {
        Write-JiraInfo "Descobrindo automaticamente filhos do Epic $($settings.MainEpic)..."
        $epicChildIssueKeys = @(Get-EpicChildIssueKeys -Settings $settings -EpicKey $settings.MainEpic -PageSize $discoveryPageSize)
        Write-JiraOk "$($epicChildIssueKeys.Count) filho(s) direto(s) do Epic descoberto(s)."
    }
    elseif ($autoDiscoverEpicChildren) {
        Write-JiraWarn "Descoberta automatica de filhos habilitada, mas 'mainEpic' nao esta configurado."
    }

    $mainEpicKeys = @()
    if ($includeMainEpic -and -not [string]::IsNullOrWhiteSpace($settings.MainEpic)) {
        $mainEpicKeys = @($settings.MainEpic)
    }

    $transitionIssueKeys = @(Merge-JiraIssueKeys -Groups @($mainEpicKeys, $epicChildIssueKeys, $explicitTransitionIssueKeys))
    $editMetadataIssueKeys = @(Merge-JiraIssueKeys -Groups @($mainEpicKeys, $epicChildIssueKeys, $explicitEditMetadataIssueKeys))

    Write-JiraInfo "Escopo de transicoes resolvido: $($transitionIssueKeys.Count) issue(s)."
    Write-JiraInfo "Escopo de metadados de edicao resolvido: $($editMetadataIssueKeys.Count) issue(s)."

    Write-JiraInfo "Consultando identidade autenticada..."
    $currentUserResponse = Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.RestApiV3Path)/myself" -Query $null -Body $null
    $currentUser = [ordered]@{
        displayName = [string](Get-ObjectProperty -Object $currentUserResponse -Name "displayName" -DefaultValue "")
        emailAddress = [string](Get-ObjectProperty -Object $currentUserResponse -Name "emailAddress" -DefaultValue "")
        accountId = [string](Get-ObjectProperty -Object $currentUserResponse -Name "accountId" -DefaultValue "")
        active = [bool](Get-ObjectProperty -Object $currentUserResponse -Name "active" -DefaultValue $false)
    }
    Write-JiraOk "Conta autenticada reconhecida."

    Write-JiraInfo "Consultando permissoes do projeto..."
    $permissions = Get-PermissionSummary -Settings $settings

    Write-JiraInfo "Consultando metadados de criacao para: $($requestedIssueTypes -join ', ')"
    $createMetadata = Get-CreateMetadata -Settings $settings -RequestedIssueTypes $requestedIssueTypes -AllowedValuesLimit $allowedValuesLimit
    Write-JiraOk "$($createMetadata.selectedIssueTypes.Count) tipo(s) analisado(s)."

    Write-JiraInfo "Consultando transicoes de referencia..."
    $transitions = @(Get-TransitionMetadata -Settings $settings -IssueKeys $transitionIssueKeys -AllowedValuesLimit $allowedValuesLimit)

    Write-JiraInfo "Consultando metadados de edicao..."
    $editMetadata = @(Get-EditMetadata -Settings $settings -IssueKeys $editMetadataIssueKeys -AllowedValuesLimit $allowedValuesLimit)

    $context = [ordered]@{
        schemaVersion = 1
        generatedAt = (Get-Date).ToString("o")
        projectKey = $settings.ProjectKey
        currentUser = $currentUser
        permissions = $permissions
        createMetadata = $createMetadata
        discoveryScope = [ordered]@{
            mainEpic = $settings.MainEpic
            autoDiscoverEpicChildren = $autoDiscoverEpicChildren
            includeMainEpic = $includeMainEpic
            epicChildIssueKeys = @($epicChildIssueKeys)
            explicitTransitionIssueKeys = @($explicitTransitionIssueKeys)
            explicitEditMetadataIssueKeys = @($explicitEditMetadataIssueKeys)
            resolvedTransitionIssueKeys = @($transitionIssueKeys)
            resolvedEditMetadataIssueKeys = @($editMetadataIssueKeys)
        }
        transitions = @($transitions)
        editMetadata = @($editMetadata)
    }

    if ([string]::IsNullOrWhiteSpace($Timestamp)) {
        $Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    }
    $safeProjectKey = $settings.ProjectKey.ToLowerInvariant() -replace "[^a-z0-9-]", "-"
    $baseName = "$safeProjectKey-jira-capabilities-$Timestamp"
    $jsonPath = Join-Path $resolvedOutputDir "$baseName.json"
    $markdownPath = Join-Path $resolvedOutputDir "$baseName.md"
    $reportPath = Join-Path $resolvedOutputDir "$baseName-report.txt"

    Write-Utf8File -Path $jsonPath -Content ($context | ConvertTo-Json -Depth 100)
    Write-Utf8File -Path $markdownPath -Content (New-CapabilitiesMarkdown -Context $context)

    $requiredFieldCount = 0
    foreach ($issueType in $createMetadata.selectedIssueTypes) {
        $requiredFieldCount += @($issueType.fields | Where-Object { $_.required }).Count
    }
    $permissionCount = @($permissions.values | Where-Object { $_.havePermission }).Count
    $transitionCount = 0
    foreach ($issue in $transitions) {
        $transitionCount += $issue.transitions.Count
    }

    $reportLines = @(
        "Projeto Jira: $($settings.ProjectKey)",
        "Gerado em: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))",
        "Tipos de issue analisados: $($createMetadata.selectedIssueTypes.Count)",
        "Campos obrigatorios catalogados: $requiredFieldCount",
        "Permissoes confirmadas: $permissionCount/$($permissions.values.Count)",
        "Filhos do Epic descobertos automaticamente: $($epicChildIssueKeys.Count)",
        "Issues no escopo de transicoes: $($transitionIssueKeys.Count)",
        "Transicoes catalogadas: $transitionCount",
        "Issues com metadados de edicao: $($editMetadata.Count)",
        "",
        "JSON: $jsonPath",
        "Markdown: $markdownPath"
    )
    Write-Utf8File -Path $reportPath -Content ($reportLines -join [Environment]::NewLine)

    Write-JiraOk "Capacidades Jira exportadas com sucesso."
    Write-Host "JSON:      $jsonPath"
    Write-Host "Markdown:  $markdownPath"
    Write-Host "Relatorio: $reportPath"

    if ($PassThru) {
        return [pscustomobject]@{
            Kind = "jira-capabilities"
            ProjectKey = $settings.ProjectKey
            MainEpic = $settings.MainEpic
            Timestamp = $Timestamp
            JsonPath = $jsonPath
            MarkdownPath = $markdownPath
            ReportPath = $reportPath
            EpicChildCount = $epicChildIssueKeys.Count
            TransitionScopeCount = $transitionIssueKeys.Count
            EditMetadataScopeCount = $editMetadataIssueKeys.Count
        }
    }

    exit 0
}
catch {
    Write-JiraFail $_.Exception.Message
    if ($PassThru) {
        throw
    }
    exit 1
}
