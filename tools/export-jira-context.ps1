<#
Exporta o estado atual de um projeto Jira para arquivos JSON e Markdown.
O script e somente leitura e nao altera nenhuma issue.

Uso:
  .\tools\export-jira-context.ps1
  .\tools\export-jira-context.ps1 -ConfigFile tools/jira/agent-jira.local.json
  .\tools\export-jira-context.ps1 -MaxIssues 100
#>

[CmdletBinding()]
param(
    [string]$ConfigFile = "tools/jira/agent-jira.local.json",
    [string]$OutputDir,
    [int]$MaxIssues = 0,
    [string]$Timestamp,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "jira-common.ps1")

function ConvertTo-UserSummary {
    param(
        [AllowNull()]$User,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ($null -eq $User -or (Test-JiraUserIgnored -User $User -Settings $Settings)) {
        return $null
    }

    return [ordered]@{
        displayName = [string](Get-ObjectProperty -Object $User -Name "displayName" -DefaultValue "")
        emailAddress = [string](Get-ObjectProperty -Object $User -Name "emailAddress" -DefaultValue "")
        accountId = [string](Get-ObjectProperty -Object $User -Name "accountId" -DefaultValue "")
        name = [string](Get-ObjectProperty -Object $User -Name "name" -DefaultValue "")
    }
}

function ConvertTo-NameList {
    param([AllowNull()]$Items)

    $result = @()
    foreach ($item in (ConvertTo-Array $Items)) {
        $name = [string](Get-ObjectProperty -Object $item -Name "name" -DefaultValue "")
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $result += $name
        }
    }
    return $result
}

function ConvertTo-Comments {
    param(
        [AllowNull()]$CommentContainer,
        [Parameter(Mandatory = $true)]$Settings
    )

    if ($null -eq $CommentContainer) {
        return @()
    }

    $comments = Get-ObjectProperty -Object $CommentContainer -Name "comments"
    if ($null -eq $comments) {
        $comments = $CommentContainer
    }

    $result = @()
    foreach ($comment in (ConvertTo-Array $comments)) {
        $author = Get-ObjectProperty -Object $comment -Name "author"
        if (Test-JiraUserIgnored -User $author -Settings $Settings) {
            continue
        }

        $body = ConvertFrom-JiraText (Get-ObjectProperty -Object $comment -Name "body")
        $commentId = [string](Get-ObjectProperty -Object $comment -Name "id" -DefaultValue "")
        $created = [string](Get-ObjectProperty -Object $comment -Name "created" -DefaultValue "")
        $updated = [string](Get-ObjectProperty -Object $comment -Name "updated" -DefaultValue "")
        $authorSummary = ConvertTo-UserSummary -User $author -Settings $Settings
        $sanitizedBody = Remove-JiraIgnoredUserReferences -Text $body -Settings $Settings

        if ([string]::IsNullOrWhiteSpace($commentId) -and
            [string]::IsNullOrWhiteSpace($created) -and
            [string]::IsNullOrWhiteSpace($updated) -and
            [string]::IsNullOrWhiteSpace($sanitizedBody) -and
            $null -eq $authorSummary) {
            continue
        }

        $result += ,([ordered]@{
            id = $commentId
            author = $authorSummary
            created = $created
            updated = $updated
            body = $sanitizedBody
        })
    }

    return $result
}

function ConvertTo-IssueLinks {
    param([AllowNull()]$IssueLinks)

    $result = @()
    foreach ($link in (ConvertTo-Array $IssueLinks)) {
        $type = Get-ObjectProperty -Object $link -Name "type"
        $inwardIssue = Get-ObjectProperty -Object $link -Name "inwardIssue"
        $outwardIssue = Get-ObjectProperty -Object $link -Name "outwardIssue"

        if ($null -ne $inwardIssue) {
            $result += ,([ordered]@{
                direction = "inward"
                relation = [string](Get-ObjectProperty -Object $type -Name "inward" -DefaultValue "")
                key = [string](Get-ObjectProperty -Object $inwardIssue -Name "key" -DefaultValue "")
                summary = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $inwardIssue -Name "fields") -Name "summary" -DefaultValue "")
            })
        }

        if ($null -ne $outwardIssue) {
            $result += ,([ordered]@{
                direction = "outward"
                relation = [string](Get-ObjectProperty -Object $type -Name "outward" -DefaultValue "")
                key = [string](Get-ObjectProperty -Object $outwardIssue -Name "key" -DefaultValue "")
                summary = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $outwardIssue -Name "fields") -Name "summary" -DefaultValue "")
            })
        }
    }

    return $result
}

function ConvertTo-Subtasks {
    param([AllowNull()]$Subtasks)

    $result = @()
    foreach ($subtask in (ConvertTo-Array $Subtasks)) {
        $fields = Get-ObjectProperty -Object $subtask -Name "fields"
        $result += ,([ordered]@{
            key = [string](Get-ObjectProperty -Object $subtask -Name "key" -DefaultValue "")
            summary = [string](Get-ObjectProperty -Object $fields -Name "summary" -DefaultValue "")
            status = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $fields -Name "status") -Name "name" -DefaultValue "")
        })
    }

    return $result
}

function ConvertTo-AdditionalFieldMap {
    param(
        [Parameter(Mandatory = $true)]$Fields,
        [Parameter(Mandatory = $true)]$Settings
    )

    $result = [ordered]@{}
    foreach ($fieldName in $Settings.AdditionalFields) {
        $fieldNameString = [string]$fieldName
        if ([string]::IsNullOrWhiteSpace($fieldNameString)) {
            continue
        }

        $result[$fieldNameString] = Get-DynamicProperty -Object $Fields -PropertyName $fieldNameString
    }
    return $result
}

function ConvertTo-IssueSummary {
    param(
        [Parameter(Mandatory = $true)]$Issue,
        [Parameter(Mandatory = $true)]$Settings
    )

    $fields = Get-ObjectProperty -Object $Issue -Name "fields"
    $issueType = Get-ObjectProperty -Object $fields -Name "issuetype"
    $status = Get-ObjectProperty -Object $fields -Name "status"
    $statusCategory = Get-ObjectProperty -Object $status -Name "statusCategory"
    $priority = Get-ObjectProperty -Object $fields -Name "priority"
    $resolution = Get-ObjectProperty -Object $fields -Name "resolution"
    $parent = Get-ObjectProperty -Object $fields -Name "parent"

    $acceptanceCriteriaField = Get-JiraFieldMapping -Settings $Settings -LogicalName "acceptanceCriteria"
    $storyPointsField = Get-JiraFieldMapping -Settings $Settings -LogicalName "storyPoints"
    $epicLinkField = Get-JiraFieldMapping -Settings $Settings -LogicalName "epicLink"
    $sprintField = Get-JiraFieldMapping -Settings $Settings -LogicalName "sprint"

    $parentSummary = ""
    if ($null -ne $parent) {
        $parentSummary = [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $parent -Name "fields") -Name "summary" -DefaultValue "")
    }

    return [ordered]@{
        id = [string](Get-ObjectProperty -Object $Issue -Name "id" -DefaultValue "")
        key = [string](Get-ObjectProperty -Object $Issue -Name "key" -DefaultValue "")
        summary = Remove-JiraIgnoredUserReferences -Text ([string](Get-ObjectProperty -Object $fields -Name "summary" -DefaultValue "")) -Settings $Settings
        description = Remove-JiraIgnoredUserReferences -Text (ConvertFrom-JiraText (Get-ObjectProperty -Object $fields -Name "description")) -Settings $Settings
        issueType = [ordered]@{
            id = [string](Get-ObjectProperty -Object $issueType -Name "id" -DefaultValue "")
            name = [string](Get-ObjectProperty -Object $issueType -Name "name" -DefaultValue "")
            subtask = [bool](Get-ObjectProperty -Object $issueType -Name "subtask" -DefaultValue $false)
        }
        status = [ordered]@{
            id = [string](Get-ObjectProperty -Object $status -Name "id" -DefaultValue "")
            name = [string](Get-ObjectProperty -Object $status -Name "name" -DefaultValue "")
            category = [string](Get-ObjectProperty -Object $statusCategory -Name "name" -DefaultValue "")
        }
        priority = [string](Get-ObjectProperty -Object $priority -Name "name" -DefaultValue "")
        assignee = ConvertTo-UserSummary -User (Get-ObjectProperty -Object $fields -Name "assignee") -Settings $Settings
        reporter = ConvertTo-UserSummary -User (Get-ObjectProperty -Object $fields -Name "reporter") -Settings $Settings
        labels = @(ConvertTo-Array (Get-ObjectProperty -Object $fields -Name "labels"))
        components = @(ConvertTo-NameList (Get-ObjectProperty -Object $fields -Name "components"))
        fixVersions = @(ConvertTo-NameList (Get-ObjectProperty -Object $fields -Name "fixVersions"))
        created = [string](Get-ObjectProperty -Object $fields -Name "created" -DefaultValue "")
        updated = [string](Get-ObjectProperty -Object $fields -Name "updated" -DefaultValue "")
        resolution = [string](Get-ObjectProperty -Object $resolution -Name "name" -DefaultValue "")
        resolutionDate = [string](Get-ObjectProperty -Object $fields -Name "resolutiondate" -DefaultValue "")
        parent = if ($null -eq $parent) { $null } else { [ordered]@{
            key = [string](Get-ObjectProperty -Object $parent -Name "key" -DefaultValue "")
            summary = $parentSummary
        }}
        subtasks = @(ConvertTo-Subtasks (Get-ObjectProperty -Object $fields -Name "subtasks"))
        links = @(ConvertTo-IssueLinks (Get-ObjectProperty -Object $fields -Name "issuelinks"))
        comments = @(ConvertTo-Comments -CommentContainer (Get-ObjectProperty -Object $fields -Name "comment") -Settings $Settings)
        acceptanceCriteria = Remove-JiraIgnoredUserReferences -Text (ConvertFrom-JiraText (Get-DynamicProperty -Object $fields -PropertyName $acceptanceCriteriaField)) -Settings $Settings
        storyPoints = Get-DynamicProperty -Object $fields -PropertyName $storyPointsField
        epicLink = ConvertTo-CompactText (Get-DynamicProperty -Object $fields -PropertyName $epicLinkField)
        sprint = Get-DynamicProperty -Object $fields -PropertyName $sprintField
        additionalFields = ConvertTo-AdditionalFieldMap -Fields $fields -Settings $Settings
    }
}

function Get-AgilePagedValues {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][string]$Path,
        [hashtable]$BaseQuery = @{}
    )

    $startAt = 0
    $pageSize = 50
    $result = @()

    while ($true) {
        $query = @{}
        foreach ($key in $BaseQuery.Keys) {
            $query[$key] = $BaseQuery[$key]
        }
        $query["startAt"] = $startAt
        $query["maxResults"] = $pageSize

        $response = Invoke-JiraRequest -Settings $Settings -Method GET -Path $Path -Query $query -Body $null
        $values = @(ConvertTo-Array (Get-ObjectProperty -Object $response -Name "values"))
        $result += $values

        $isLast = [bool](Get-ObjectProperty -Object $response -Name "isLast" -DefaultValue ($values.Count -lt $pageSize))
        if ($isLast -or $values.Count -eq 0) {
            break
        }

        $startAt += $values.Count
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

function Invoke-JiraIssueSearchPage {
    param(
        [Parameter(Mandatory = $true)]$Settings,
        [Parameter(Mandatory = $true)][ValidateSet("legacy", "enhanced")][string]$Mode,
        [Parameter(Mandatory = $true)][string]$Jql,
        [Parameter(Mandatory = $true)][object[]]$Fields,
        [Parameter(Mandatory = $true)][int]$PageSize,
        [int]$StartAt = 0,
        [AllowNull()][string]$NextPageToken
    )

    if ($Mode -eq "legacy") {
        $body = [ordered]@{
            jql = $Jql
            startAt = $StartAt
            maxResults = $PageSize
            fields = $Fields
        }

        return Invoke-JiraRequest `
            -Settings $Settings `
            -Method POST `
            -Path $Settings.SearchPath `
            -Query $null `
            -Body $body
    }

    $body = [ordered]@{
        jql = $Jql
        maxResults = $PageSize
        fields = $Fields
    }

    if (-not [string]::IsNullOrWhiteSpace($NextPageToken)) {
        $body["nextPageToken"] = $NextPageToken
    }

    return Invoke-JiraRequest `
        -Settings $Settings `
        -Method POST `
        -Path $Settings.EnhancedSearchPath `
        -Query $null `
        -Body $body
}

function New-MarkdownContext {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [switch]$IncludeCustomFieldCatalog
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $project = $Context.project

    $lines.Add("# Contexto Jira - $($project.key)")
    $lines.Add("")
    $lines.Add("Gerado em: $($Context.generatedAt)")
    $lines.Add("")
    $lines.Add("## Projeto")
    $lines.Add("")
    $lines.Add("- Chave: **$($project.key)**")
    $lines.Add("- Nome: **$($project.name)**")
    $lines.Add("- Tipo: $($project.projectTypeKey)")

    if ($null -ne $Context.board) {
        $lines.Add("")
        $lines.Add("## Board")
        $lines.Add("")
        $lines.Add("- ID: $($Context.board.id)")
        $lines.Add("- Nome: $($Context.board.name)")
        $lines.Add("- Tipo: $($Context.board.type)")
    }

    if ($IncludeCustomFieldCatalog -and $Context.customFields.Count -gt 0) {
        $lines.Add("")
        $lines.Add("## Campos customizados disponiveis")
        $lines.Add("")
        $lines.Add("| ID | Nome | Tipo |")
        $lines.Add("|---|---|---|")
        foreach ($field in $Context.customFields) {
            $lines.Add("| $(Escape-MarkdownCell $field.id) | $(Escape-MarkdownCell $field.name) | $(Escape-MarkdownCell $field.schemaType) |")
        }
    }

    if ($Context.issueLinkTypes.Count -gt 0) {
        $lines.Add("")
        $lines.Add("## Tipos de vinculo")
        $lines.Add("")
        $lines.Add("| Nome | Relacao interna | Relacao externa |")
        $lines.Add("|---|---|---|")
        foreach ($linkType in $Context.issueLinkTypes) {
            $lines.Add("| $(Escape-MarkdownCell $linkType.name) | $(Escape-MarkdownCell $linkType.inward) | $(Escape-MarkdownCell $linkType.outward) |")
        }
    }

    if ($Context.sprints.Count -gt 0) {
        $lines.Add("")
        $lines.Add("## Sprints")
        $lines.Add("")
        $lines.Add("| ID | Nome | Estado | Inicio | Fim |")
        $lines.Add("|---:|---|---|---|---|")
        foreach ($sprint in $Context.sprints) {
            $lines.Add("| $($sprint.id) | $(Escape-MarkdownCell $sprint.name) | $(Escape-MarkdownCell $sprint.state) | $(Escape-MarkdownCell $sprint.startDate) | $(Escape-MarkdownCell $sprint.endDate) |")
        }
    }

    $lines.Add("")
    $lines.Add("## Issues")
    $lines.Add("")
    $lines.Add("| Chave | Tipo | Status | Resumo | Responsavel | Pai/Epico |")
    $lines.Add("|---|---|---|---|---|---|")

    foreach ($issue in $Context.issues) {
        $assignee = if ($null -eq $issue.assignee) { "" } else { $issue.assignee.displayName }
        $parentOrEpic = if ($null -ne $issue.parent) { $issue.parent.key } else { $issue.epicLink }
        $lines.Add("| $($issue.key) | $(Escape-MarkdownCell $issue.issueType.name) | $(Escape-MarkdownCell $issue.status.name) | $(Escape-MarkdownCell $issue.summary) | $(Escape-MarkdownCell $assignee) | $(Escape-MarkdownCell $parentOrEpic) |")
    }

    foreach ($issue in $Context.issues) {
        $lines.Add("")
        $lines.Add("### $($issue.key) - $($issue.summary)")
        $lines.Add("")
        $lines.Add("- Tipo: $($issue.issueType.name)")
        $lines.Add("- Status: $($issue.status.name)")
        $lines.Add("- Prioridade: $(if ([string]::IsNullOrWhiteSpace($issue.priority)) { '-' } else { $issue.priority })")
        $lines.Add("- Responsavel: $(if ($null -eq $issue.assignee -or [string]::IsNullOrWhiteSpace($issue.assignee.displayName)) { '-' } else { $issue.assignee.displayName })")
        $lines.Add("- Labels: $(if ($issue.labels.Count -eq 0) { '-' } else { $issue.labels -join ', ' })")

        if (-not [string]::IsNullOrWhiteSpace($issue.description)) {
            $lines.Add("")
            $lines.Add("**Descricao**")
            $lines.Add("")
            $lines.Add($issue.description)
        }

        if (-not [string]::IsNullOrWhiteSpace($issue.acceptanceCriteria)) {
            $lines.Add("")
            $lines.Add("**Criterios de aceite**")
            $lines.Add("")
            $lines.Add($issue.acceptanceCriteria)
        }

        if ($issue.comments.Count -gt 0) {
            $lines.Add("")
            $lines.Add("**Comentarios exportados**")
            foreach ($comment in $issue.comments) {
                $author = if ($null -eq $comment.author) { "" } else { $comment.author.displayName }
                $lines.Add("")
                $lines.Add("- $author - $($comment.created)")
                $lines.Add("")
                $lines.Add("  $($comment.body -replace "`n", "`n  ")")
            }
        }
    }

    return ($lines -join [Environment]::NewLine)
}

try {
    $projectRoot = Get-ProjectRoot -ScriptPath $MyInvocation.MyCommand.Path
    $configPath = Resolve-RepositoryPath -ProjectRoot $projectRoot -Path $ConfigFile -MustExist
    $config = Read-EffectiveJiraConfig -ProjectRoot $projectRoot -ConfigFile $ConfigFile
    $settings = Get-JiraSettings -Config $config

    $resolvedOutputDir = if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        Join-Path $projectRoot "_jira_export"
    }
    else {
        Resolve-RepositoryPath -ProjectRoot $projectRoot -Path $OutputDir
    }

    if (-not (Test-Path -LiteralPath $resolvedOutputDir)) {
        New-Item -ItemType Directory -Path $resolvedOutputDir -Force | Out-Null
    }

    Write-JiraInfo "Projeto local: $projectRoot"
    Write-JiraInfo "Configuracao: $configPath"
    Write-JiraInfo "Consultando projeto Jira '$($settings.ProjectKey)'..."

    $projectResponse = Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.RestApiPath)/project/$($settings.ProjectKey)" -Query $null -Body $null
    Write-JiraOk "Projeto encontrado: $([string](Get-ObjectProperty -Object $projectResponse -Name 'name' -DefaultValue $settings.ProjectKey))"

    $customFields = @()
    try {
        $fieldResponses = @(ConvertTo-Array (Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.RestApiPath)/field" -Query $null -Body $null))
        foreach ($fieldResponse in $fieldResponses) {
            $isCustom = [bool](Get-ObjectProperty -Object $fieldResponse -Name "custom" -DefaultValue $false)
            if (-not $isCustom) {
                continue
            }
            $schema = Get-ObjectProperty -Object $fieldResponse -Name "schema"
            $customFields += ,([ordered]@{
                id = [string](Get-ObjectProperty -Object $fieldResponse -Name "id" -DefaultValue "")
                name = [string](Get-ObjectProperty -Object $fieldResponse -Name "name" -DefaultValue "")
                schemaType = [string](Get-ObjectProperty -Object $schema -Name "type" -DefaultValue "")
                schemaCustom = [string](Get-ObjectProperty -Object $schema -Name "custom" -DefaultValue "")
            })
        }
        $customFields = @($customFields | Sort-Object name)
        Write-JiraOk "$($customFields.Count) campo(s) customizado(s) catalogado(s)."
    }
    catch {
        Write-JiraWarn "Nao foi possivel catalogar campos customizados: $($_.Exception.Message)"
    }

    $issueLinkTypes = @()
    try {
        $linkTypeResponse = Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.RestApiPath)/issueLinkType" -Query $null -Body $null
        foreach ($linkType in (ConvertTo-Array (Get-ObjectProperty -Object $linkTypeResponse -Name "issueLinkTypes"))) {
            $issueLinkTypes += ,([ordered]@{
                id = [string](Get-ObjectProperty -Object $linkType -Name "id" -DefaultValue "")
                name = [string](Get-ObjectProperty -Object $linkType -Name "name" -DefaultValue "")
                inward = [string](Get-ObjectProperty -Object $linkType -Name "inward" -DefaultValue "")
                outward = [string](Get-ObjectProperty -Object $linkType -Name "outward" -DefaultValue "")
            })
        }
    }
    catch {
        Write-JiraWarn "Nao foi possivel catalogar tipos de vinculo: $($_.Exception.Message)"
    }

    $board = $null
    $sprints = @()
    if ($null -ne $settings.BoardId -and -not [string]::IsNullOrWhiteSpace([string]$settings.BoardId)) {
        try {
            Write-JiraInfo "Consultando board $($settings.BoardId)..."
            $boardResponse = Invoke-JiraRequest -Settings $settings -Method GET -Path "$($settings.AgileApiPath)/board/$($settings.BoardId)" -Query $null -Body $null
            $board = [ordered]@{
                id = Get-ObjectProperty -Object $boardResponse -Name "id"
                name = [string](Get-ObjectProperty -Object $boardResponse -Name "name" -DefaultValue "")
                type = [string](Get-ObjectProperty -Object $boardResponse -Name "type" -DefaultValue "")
            }
            Write-JiraOk "Board encontrado: $($board.name) ($($board.type))."
        }
        catch {
            Write-JiraWarn "Nao foi possivel exportar o board. O restante do projeto sera exportado. Detalhe: $($_.Exception.Message)"
        }

        if ($null -ne $board) {
            if ($board.type -ieq "scrum") {
                try {
                    $sprintResponses = Get-AgilePagedValues -Settings $settings -Path "$($settings.AgileApiPath)/board/$($settings.BoardId)/sprint" -BaseQuery @{ state = "active,future" }
                    foreach ($sprintResponse in $sprintResponses) {
                        $sprints += ,([ordered]@{
                            id = Get-ObjectProperty -Object $sprintResponse -Name "id"
                            name = [string](Get-ObjectProperty -Object $sprintResponse -Name "name" -DefaultValue "")
                            state = [string](Get-ObjectProperty -Object $sprintResponse -Name "state" -DefaultValue "")
                            startDate = [string](Get-ObjectProperty -Object $sprintResponse -Name "startDate" -DefaultValue "")
                            endDate = [string](Get-ObjectProperty -Object $sprintResponse -Name "endDate" -DefaultValue "")
                            goal = [string](Get-ObjectProperty -Object $sprintResponse -Name "goal" -DefaultValue "")
                        })
                    }
                    Write-JiraOk "$($sprints.Count) sprint(s) ativa(s)/futura(s) exportada(s)."
                }
                catch {
                    Write-JiraWarn "O board foi exportado, mas as sprints nao puderam ser consultadas. Detalhe: $($_.Exception.Message)"
                }
            }
            else {
                Write-JiraInfo "Board do tipo '$($board.type)' nao utiliza sprints; consulta de sprints ignorada."
            }
        }
    }

    $exportConfig = $settings.Export
    $jql = [string](Get-ObjectProperty -Object $exportConfig -Name "jql" -DefaultValue "project = $($settings.ProjectKey) ORDER BY created ASC")
    $configuredLimit = [int](Get-ObjectProperty -Object $exportConfig -Name "maxIssues" -DefaultValue 500)
    $pageSize = [int](Get-ObjectProperty -Object $exportConfig -Name "pageSize" -DefaultValue 100)

    if ($MaxIssues -gt 0) {
        $configuredLimit = $MaxIssues
    }
    if ($configuredLimit -le 0) {
        $configuredLimit = 500
    }
    if ($pageSize -le 0 -or $pageSize -gt 100) {
        $pageSize = 100
    }

    $baseFields = @(
        "summary", "description", "issuetype", "status", "priority", "assignee", "reporter",
        "labels", "components", "fixVersions", "created", "updated", "resolution", "resolutiondate",
        "parent", "subtasks", "issuelinks", "comment"
    )

    foreach ($logicalName in @("acceptanceCriteria", "storyPoints", "epicLink", "sprint")) {
        $mappedField = Get-JiraFieldMapping -Settings $settings -LogicalName $logicalName
        if (-not [string]::IsNullOrWhiteSpace($mappedField)) {
            $baseFields += $mappedField
        }
    }
    foreach ($additionalField in $settings.AdditionalFields) {
        if (-not [string]::IsNullOrWhiteSpace([string]$additionalField)) {
            $baseFields += [string]$additionalField
        }
    }
    $fields = @($baseFields | Select-Object -Unique)

    Write-JiraInfo "Exportando issues com JQL: $jql"
    $startAt = 0
    $nextPageToken = ""
    $issues = @()
    $reportedTotal = 0
    $activeSearchMode = if ($settings.SearchMode -eq "auto") { "enhanced" } else { $settings.SearchMode }
    $fallbackUsed = $false

    while ($issues.Count -lt $configuredLimit) {
        $remaining = $configuredLimit - $issues.Count
        $currentPageSize = [Math]::Min($pageSize, $remaining)

        try {
            $searchResponse = Invoke-JiraIssueSearchPage `
                -Settings $settings `
                -Mode $activeSearchMode `
                -Jql $jql `
                -Fields $fields `
                -PageSize $currentPageSize `
                -StartAt $startAt `
                -NextPageToken $nextPageToken
        }
        catch {
            if ($settings.SearchMode -eq "auto" -and -not $fallbackUsed -and (Test-JiraSearchEndpointUnavailable -ErrorRecord $_)) {
                $fallbackUsed = $true
                $activeSearchMode = if ($activeSearchMode -eq "enhanced") { "legacy" } else { "enhanced" }
                $startAt = 0
                $nextPageToken = ""
                $issues = @()
                Write-JiraWarn "Endpoint de busca indisponivel; tentando modo '$activeSearchMode'."
                continue
            }
            throw
        }

        $pageIssues = @(ConvertTo-Array (Get-ObjectProperty -Object $searchResponse -Name "issues"))
        foreach ($issue in $pageIssues) {
            $issues += ,(ConvertTo-IssueSummary -Issue $issue -Settings $settings)
        }

        if ($activeSearchMode -eq "legacy") {
            $reportedTotal = [int](Get-ObjectProperty -Object $searchResponse -Name "total" -DefaultValue ($issues.Count + $pageIssues.Count))
            if ($pageIssues.Count -eq 0 -or $issues.Count -ge $reportedTotal) {
                break
            }

            $startAt += $pageIssues.Count
            Write-JiraInfo "Issues exportadas: $($issues.Count)/$([Math]::Min($reportedTotal, $configuredLimit))"
            continue
        }

        $isLast = [bool](Get-ObjectProperty -Object $searchResponse -Name "isLast" -DefaultValue $false)
        $nextPageToken = [string](Get-ObjectProperty -Object $searchResponse -Name "nextPageToken" -DefaultValue "")
        if ($pageIssues.Count -eq 0 -or $isLast -or [string]::IsNullOrWhiteSpace($nextPageToken)) {
            break
        }

        Write-JiraInfo "Issues exportadas: $($issues.Count)"
    }

    if ($activeSearchMode -eq "enhanced") {
        $reportedTotal = $issues.Count
    }
    Write-JiraOk "$($issues.Count) issue(s) exportada(s) usando busca '$activeSearchMode'."

    $project = [ordered]@{
        id = [string](Get-ObjectProperty -Object $projectResponse -Name "id" -DefaultValue "")
        key = [string](Get-ObjectProperty -Object $projectResponse -Name "key" -DefaultValue $settings.ProjectKey)
        name = [string](Get-ObjectProperty -Object $projectResponse -Name "name" -DefaultValue "")
        projectTypeKey = [string](Get-ObjectProperty -Object $projectResponse -Name "projectTypeKey" -DefaultValue "")
        lead = ConvertTo-UserSummary -User (Get-ObjectProperty -Object $projectResponse -Name "lead") -Settings $settings
        issueTypes = @(ConvertTo-Array (Get-ObjectProperty -Object $projectResponse -Name "issueTypes") | ForEach-Object {
            [ordered]@{
                id = [string](Get-ObjectProperty -Object $_ -Name "id" -DefaultValue "")
                name = [string](Get-ObjectProperty -Object $_ -Name "name" -DefaultValue "")
                subtask = [bool](Get-ObjectProperty -Object $_ -Name "subtask" -DefaultValue $false)
            }
        })
    }

    $context = [ordered]@{
        schemaVersion = 1
        generatedAt = (Get-Date).ToString("o")
        source = [ordered]@{
            baseUrl = $settings.BaseUrl
            restApiPath = $settings.RestApiPath
            agileApiPath = $settings.AgileApiPath
            searchMode = $activeSearchMode
            searchPath = if ($activeSearchMode -eq "enhanced") { $settings.EnhancedSearchPath } else { $settings.SearchPath }
            jql = $jql
            configuredMaxIssues = $configuredLimit
            reportedTotalIssues = $reportedTotal
            exportedIssues = $issues.Count
        }
        project = $project
        board = $board
        customFields = @($customFields)
        issueLinkTypes = @($issueLinkTypes)
        sprints = @($sprints)
        issues = @($issues)
    }

    if ([string]::IsNullOrWhiteSpace($Timestamp)) {
        $Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    }
    $safeProjectKey = $settings.ProjectKey.ToLowerInvariant() -replace "[^a-z0-9-]", "-"
    $baseName = "$safeProjectKey-jira-context-$Timestamp"
    $jsonPath = Join-Path $resolvedOutputDir "$baseName.json"
    $markdownPath = Join-Path $resolvedOutputDir "$baseName.md"
    $reportPath = Join-Path $resolvedOutputDir "$baseName-report.txt"

    Write-Utf8File -Path $jsonPath -Content ($context | ConvertTo-Json -Depth 100)
    $includeCustomFieldCatalogInMarkdown = [bool](Get-ObjectProperty -Object $exportConfig -Name "includeCustomFieldCatalogInMarkdown" -DefaultValue $false)
    Write-Utf8File -Path $markdownPath -Content (New-MarkdownContext -Context $context -IncludeCustomFieldCatalog:$includeCustomFieldCatalogInMarkdown)

    $statusCounts = $issues | Group-Object { $_.status.name } | Sort-Object Name
    $typeCounts = $issues | Group-Object { $_.issueType.name } | Sort-Object Name
    $reportLines = @(
        "Projeto Jira: $($project.key) - $($project.name)",
        "Gerado em: $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))",
        "JQL: $jql",
        "Issues informadas pelo Jira: $reportedTotal",
        "Issues exportadas: $($issues.Count)",
        "Campos customizados catalogados: $($customFields.Count)",
        "Tipos de vinculo catalogados: $($issueLinkTypes.Count)",
        "Sprints exportadas: $($sprints.Count)",
        "",
        "Por tipo:"
    )
    foreach ($group in $typeCounts) {
        $reportLines += "- $($group.Name): $($group.Count)"
    }
    $reportLines += ""
    $reportLines += "Por status:"
    foreach ($group in $statusCounts) {
        $reportLines += "- $($group.Name): $($group.Count)"
    }
    $reportLines += ""
    $reportLines += "JSON: $jsonPath"
    $reportLines += "Markdown: $markdownPath"

    Write-Utf8File -Path $reportPath -Content ($reportLines -join [Environment]::NewLine)

    Write-JiraOk "Contexto Jira exportado com sucesso."
    Write-Host "JSON:      $jsonPath"
    Write-Host "Markdown:  $markdownPath"
    Write-Host "Relatorio: $reportPath"

    if ($PassThru) {
        return [pscustomobject]@{
            Kind = "jira-context"
            ProjectKey = $settings.ProjectKey
            Timestamp = $Timestamp
            JsonPath = $jsonPath
            MarkdownPath = $markdownPath
            ReportPath = $reportPath
            IssueCount = $issues.Count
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
