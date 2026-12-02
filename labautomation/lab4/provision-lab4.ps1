#requires -Version 7.0
<#
.SYNOPSIS
Reports participant values or explicitly applies the existing-foundations layer.
.DESCRIPTION
Report mode is offline. Apply mode requires a fresh reviewed clean-start inventory,
performs read-only live preflight after confirmation, and invokes only infra\lab4.bicep.
It never deploys agents, creates connections/foundations, or deletes participant state.
Outputs must be a flattened ARM output dictionary (name -> value).
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][hashtable]$Outputs,
    [Parameter(Mandatory)][guid]$SubscriptionId,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ResourceGroupName,
    [ValidateSet('Report', 'Apply')][string]$Mode = 'Report',
    [guid[]]$ParticipantPrincipalIds = @(),
    [ValidateSet('User', 'Group')][string]$ParticipantPrincipalType = 'User',
    [ValidateSet('Preserve', 'Manage')][string]$ProjectIdentityRoles = 'Preserve',
    [hashtable]$Inventory,
    [ValidatePattern('^[a-zA-Z0-9.-]+$')][string[]]$AdditionalPlatformHosts = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-Lab4Output([string]$Name) {
    if (-not $Outputs.ContainsKey($Name) -or $Outputs[$Name] -isnot [string] -or
        [string]::IsNullOrWhiteSpace($Outputs[$Name])) {
        throw "Lab 4 preparation requires the flattened nonempty string output '$Name'."
    }
    $value = $Outputs[$Name]
    if ($value -ne $value.Trim() -or $value -match '[\r\n"]') {
        throw "Lab 4 output '$Name' contains unsupported whitespace or quoting."
    }
    return $value
}

function Assert-Lab4ResourceId([string]$Id, [string]$Prefix, [string]$Label) {
    if (-not $Id.StartsWith("$Prefix/", [StringComparison]::OrdinalIgnoreCase) -or
        $Id.Substring($Prefix.Length + 1) -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_.-]*$') {
        throw "Lab 4 $Label is not an immediate child of the assigned scope."
    }
}

function Invoke-Lab4AzureCli([string[]]$Arguments) {
    $result = & az @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Lab 4 Azure CLI failed (exit $LASTEXITCODE): $($result -join "`n")"
    }
    try { return ($result -join "`n") | ConvertFrom-Json -AsHashtable -Depth 100 }
    catch { throw "Lab 4 Azure CLI returned invalid JSON: $($_.Exception.Message)" }
}

function Assert-Lab4ProjectRoles(
    [object[]]$Assignments, [string]$PrincipalId, [object[]]$RequiredRoles, [string]$Management, [string]$Source
) {
    foreach ($role in $RequiredRoles) {
        $matches = @($Assignments | Where-Object {
            if ($_ -isnot [Collections.IDictionary] -or -not $_.Contains('properties') -or
                $_.properties -isnot [Collections.IDictionary]) {
                throw "$Source role inventory contains an unknown assignment."
            }
            $properties = $_.properties
            foreach ($key in 'principalId', 'roleDefinitionId', 'scope') {
                if (-not $properties.Contains($key) -or $properties[$key] -isnot [string]) {
                    throw "$Source role inventory is incomplete."
                }
            }
            $properties.principalId -ieq $PrincipalId -and
                $properties.roleDefinitionId -ieq $role.RoleDefinitionId -and $properties.scope -ieq $role.Scope
        })
        if ($Management -eq 'Preserve' -and $matches.Count -eq 0) {
            throw "$Source is missing required project-MI access: $($role.RoleDefinitionId) at $($role.Scope). Nothing is silently skipped."
        }
        if ($Management -eq 'Manage' -and $matches.Count -gt 0) {
            throw "$Source already contains a required project-MI role triple. Use Preserve after reviewing all grants; no alternate-name assignment will be created."
        }
    }
}

function Assert-Lab4Inventory(
    [hashtable]$Receipt, [hashtable]$ExpectedResources, [string[]]$ProjectIds, [object[]]$RequiredRoles
) {
    if (-not $Receipt) { throw 'Apply requires a fresh reviewed clean-start Inventory receipt.' }
    foreach ($key in $ExpectedResources.Keys) {
        if (-not $Receipt.ContainsKey($key) -or $Receipt[$key] -isnot [string] -or
            $Receipt[$key] -ine $ExpectedResources[$key]) {
            throw "Inventory '$key' does not match the assigned foundations."
        }
    }
    $captured = [DateTimeOffset]::MinValue
    if (-not $Receipt.ContainsKey('CapturedAtUtc') -or $Receipt.CapturedAtUtc -isnot [string] -or
        $Receipt.CapturedAtUtc -notmatch '^\d{4}-\d{2}-\d{2}T' -or
        -not [DateTimeOffset]::TryParse($Receipt.CapturedAtUtc, [ref]$captured) -or
        $captured.Offset -ne [TimeSpan]::Zero) {
        throw 'Inventory CapturedAtUtc must be an explicit UTC ISO timestamp.'
    }
    $age = [DateTimeOffset]::UtcNow - $captured
    if ($age.TotalMinutes -lt 0 -or $age.TotalMinutes -gt 15) {
        throw 'Inventory is stale or future-dated; recapture and review it within 15 minutes of Apply.'
    }
    if (-not $Receipt.ContainsKey('ReviewedBy') -or $Receipt.ReviewedBy -isnot [string] -or
        [string]::IsNullOrWhiteSpace($Receipt.ReviewedBy)) {
        throw 'Inventory requires the responsible organizer ReviewedBy value.'
    }
    if (-not $Receipt.ContainsKey('Projects') -or $Receipt.Projects -isnot [array] -or $Receipt.Projects.Count -ne 2) {
        throw 'Inventory must explicitly cover both assigned projects.'
    }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($project in $Receipt.Projects) {
        if ($project -isnot [Collections.IDictionary] -or -not $project.Contains('ProjectResourceId') -or
            $project.ProjectResourceId -notin $ProjectIds -or -not $seen.Add($project.ProjectResourceId)) {
            throw 'Inventory project coverage differs from the assigned dev/test pair.'
        }
        foreach ($list in 'AgentNames', 'AppInsightsConnectionNames') {
            if (-not $project.Contains($list) -or $project[$list] -isnot [array] -or $project[$list].Count -ne 0) {
                throw "Inventory identifies populated or unknown $list; explicitly reset/reassign outside this hook."
            }
        }
        $principal = [guid]::Empty
        if (-not $project.Contains('PrincipalId') -or $project.PrincipalId -isnot [string] -or
            -not [guid]::TryParse($project.PrincipalId, [ref]$principal) -or $principal -eq [guid]::Empty -or
            -not $project.Contains('RoleAssignments') -or $project.RoleAssignments -isnot [array]) {
            throw 'Inventory must include each actual project MI object ID and explicit role-assignment inventory.'
        }
        Assert-Lab4ProjectRoles $project.RoleAssignments $project.PrincipalId $RequiredRoles $ProjectIdentityRoles 'Reviewed inventory'
    }
}

function Assert-Lab4LiveCleanStart([object[]]$Projects, [string]$ExpectedTenantId, [object[]]$RequiredRoles) {
    $context = Invoke-Lab4AzureCli @('account', 'show', '--subscription', [string]$SubscriptionId, '--output', 'json', '--only-show-errors')
    if ($context.id -ine [string]$SubscriptionId -or $context.tenantId -ine $ExpectedTenantId -or
        $context.environmentName -cne 'AzureCloud') {
        throw 'Apply requires the assigned public-Azure subscription and tenant authentication context.'
    }
    foreach ($project in $Projects) {
        $liveProject = Invoke-Lab4AzureCli @(
            'rest', '--method', 'get', '--subscription', [string]$SubscriptionId,
            '--url', "https://management.azure.com$($project.ResourceId)?api-version=2025-06-01",
            '--output', 'json', '--only-show-errors'
        )
        $reviewed = @($Inventory.Projects | Where-Object { $_.ProjectResourceId -ieq $project.ResourceId })[0]
        if ($liveProject.identity.principalId -ine $reviewed.PrincipalId) {
            throw 'A project MI changed after inventory review; recapture the assigned context before Apply.'
        }
        $agents = Invoke-Lab4AzureCli @(
            'rest', '--method', 'get', '--subscription', [string]$SubscriptionId,
            '--resource', 'https://ai.azure.com/',
            '--url', "$($project.Endpoint)/agents?api-version=v1&limit=1",
            '--output', 'json', '--only-show-errors'
        )
        if ($agents -isnot [Collections.IDictionary] -or -not $agents.Contains('data') -or
            $agents.data -isnot [array] -or $agents.data.Count -ne 0 -or
            -not $agents.Contains('has_more') -or $agents.has_more -isnot [bool] -or $agents.has_more) {
            throw 'Live project inventory is populated or incomplete; no layer was applied and nothing was deleted.'
        }
        $connections = Invoke-Lab4AzureCli @(
            'rest', '--method', 'get', '--subscription', [string]$SubscriptionId,
            '--url', "https://management.azure.com$($project.ResourceId)/connections?api-version=2025-06-01",
            '--output', 'json', '--only-show-errors'
        )
        if ($connections -isnot [Collections.IDictionary] -or -not $connections.Contains('value') -or
            $connections.value -isnot [array] -or
            ($connections.Contains('nextLink') -and $connections.nextLink)) {
            throw 'Live connection inventory is incomplete; no layer was applied.'
        }
        foreach ($connection in $connections.value) {
            if ($connection -isnot [Collections.IDictionary] -or -not $connection.Contains('properties') -or
                $connection.properties -isnot [Collections.IDictionary] -or -not $connection.properties.Contains('category')) {
                throw 'Live connection inventory has an unknown category; no layer was applied.'
            }
            if ($connection.properties.category -ieq 'AppInsights') {
                throw 'A project Insights connection already exists; explicitly reset/reassign outside this hook.'
            }
        }
    }
    $liveAssignments = @()
    foreach ($roleScope in @($RequiredRoles.Scope | Select-Object -Unique)) {
        $assignments = Invoke-Lab4AzureCli @(
            'rest', '--method', 'get', '--subscription', [string]$SubscriptionId,
            '--url', "https://management.azure.com$roleScope/providers/Microsoft.Authorization/roleAssignments?api-version=2022-04-01",
            '--output', 'json', '--only-show-errors'
        )
        if ($assignments -isnot [Collections.IDictionary] -or -not $assignments.Contains('value') -or
            $assignments.value -isnot [array] -or ($assignments.Contains('nextLink') -and $assignments.nextLink)) {
            throw 'Live project-MI role inventory is incomplete; no layer was applied.'
        }
        $liveAssignments += $assignments.value
    }
    foreach ($project in $Inventory.Projects) {
        Assert-Lab4ProjectRoles $liveAssignments $project.PrincipalId $RequiredRoles $ProjectIdentityRoles 'Live inventory'
    }
}

if ($ResourceGroupName -match '[/\\\r\n"]' -or $ResourceGroupName -ne $ResourceGroupName.Trim()) {
    throw 'Supply the assigned resource group name, not a resource ID.'
}
$scope = "/subscriptions/$SubscriptionId/resourceGroups/$ResourceGroupName"
$tenantId = Get-Lab4Output TenantId
if (-not [guid]::TryParse($tenantId, [ref]([guid]::Empty))) {
    throw 'TenantId must be an Entra tenant GUID.'
}
$accountName = Get-Lab4Output FoundryAccountName
if ($accountName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9-]*$') {
    throw 'FoundryAccountName must be the assigned account name.'
}
$accountId = "$scope/providers/Microsoft.CognitiveServices/accounts/$accountName"
$location = Get-Lab4Output Region
$modelName = Get-Lab4Output ChatDeploymentName
if ($location -notmatch '^[a-zA-Z0-9]+$' -or $modelName -notmatch '^[a-zA-Z0-9][a-zA-Z0-9_.-]*$') {
    throw 'Supply the assigned Azure location and model deployment name.'
}
$insightsId = Get-Lab4Output ApplicationInsightsResourceId
$workspaceId = Get-Lab4Output LogAnalyticsWorkspaceResourceId
Assert-Lab4ResourceId $insightsId "$scope/providers/Microsoft.Insights/components" 'Insights component'
Assert-Lab4ResourceId $workspaceId "$scope/providers/Microsoft.OperationalInsights/workspaces" 'workspace'

$projects = @()
$seenProjects = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($environment in 'Dev', 'Test') {
    $projectId = Get-Lab4Output "Lab4${environment}ProjectResourceId"
    $projectEndpoint = (Get-Lab4Output "Lab4${environment}ProjectEndpoint").TrimEnd('/')
    Assert-Lab4ResourceId $projectId "$accountId/projects" "$environment project"
    if (-not $seenProjects.Add($projectId)) { throw 'Lab 4 dev/test must have distinct projects.' }
    $projectName = $projectId.Split('/')[-1]
    $endpoint = $null
    if (-not [uri]::TryCreate($projectEndpoint, [UriKind]::Absolute, [ref]$endpoint) -or
        $endpoint.Scheme -ne 'https' -or -not $endpoint.IsDefaultPort -or
        $endpoint.DnsSafeHost -ine "$accountName.services.ai.azure.com" -or
        $endpoint.UserInfo -or $endpoint.Query -or $endpoint.Fragment -or
        $endpoint.AbsolutePath -cne "/api/projects/$projectName") {
        throw "Lab 4 $environment endpoint must be the assigned public-Azure Foundry account/project HTTPS API endpoint."
    }
    $projects += @{
        Environment = $environment
        Name = $projectName
        ResourceId = $projectId
        Endpoint = $projectEndpoint
    }
}

if ($Mode -eq 'Apply') {
    if ($ParticipantPrincipalIds.Count -eq 0 -or
        @($ParticipantPrincipalIds | Where-Object { $_ -eq [guid]::Empty }).Count -gt 0 -or
        @($ParticipantPrincipalIds | Select-Object -Unique).Count -ne $ParticipantPrincipalIds.Count) {
        throw 'Apply requires unique, nonempty participant object GUIDs.'
    }
    $expectedResources = @{
        SubscriptionId = [string]$SubscriptionId
        ResourceGroupName = $ResourceGroupName
        FoundryAccountResourceId = $accountId
        ModelDeploymentResourceId = "$accountId/deployments/$modelName"
        ApplicationInsightsResourceId = $insightsId
        LogAnalyticsWorkspaceResourceId = $workspaceId
    }
    $rolePrefix = "/subscriptions/$SubscriptionId/providers/Microsoft.Authorization/roleDefinitions"
    $requiredProjectRoles = @(
        @{ Scope = $accountId; RoleDefinitionId = "$rolePrefix/53ca6127-db72-4b80-b1b0-d745d6d5456d" }
        @{ Scope = $insightsId; RoleDefinitionId = "$rolePrefix/3913510d-42f4-4e42-8a64-420c390055eb" }
        @{ Scope = $insightsId; RoleDefinitionId = "$rolePrefix/43d0d8ad-25c7-4714-9337-8ba259a9fe05" }
        @{ Scope = $workspaceId; RoleDefinitionId = "$rolePrefix/73c42c96-874c-492b-b04d-ab87d138a893" }
    )
    Assert-Lab4Inventory $Inventory $expectedResources @($projects.ResourceId) $requiredProjectRoles
    $template = Join-Path $PSScriptRoot 'infra\lab4.bicep'
    $parameters = @{
        expectedSubscriptionId = [string]$SubscriptionId
        expectedResourceGroupName = $ResourceGroupName
        accountName = $accountName
        devProjectName = $projects[0].Name
        testProjectName = $projects[1].Name
        applicationInsightsName = $insightsId.Split('/')[-1]
        workspaceName = $workspaceId.Split('/')[-1]
        modelDeploymentName = $modelName
        participantPrincipalIds = @($ParticipantPrincipalIds | ForEach-Object { [string]$_ })
        participantPrincipalType = $ParticipantPrincipalType
        manageProjectIdentityRoles = $ProjectIdentityRoles -eq 'Manage'
        additionalPlatformHosts = $AdditionalPlatformHosts
    }
    if (-not $PSCmdlet.ShouldProcess($scope, "Apply existing-foundations policy/access layer '$template' after clean-start preflight")) {
        return @{
            Lab4PreparationStatus = 'NotApplied'
            TemplateFile = $template
            TemplateParameters = $parameters
        }
    }
    Assert-Lab4Inventory $Inventory $expectedResources @($projects.ResourceId) $requiredProjectRoles
    Assert-Lab4LiveCleanStart $projects $tenantId $requiredProjectRoles
    Assert-Lab4Inventory $Inventory $expectedResources @($projects.ResourceId) $requiredProjectRoles
    $armParameters = @{}
    foreach ($key in $parameters.Keys) { $armParameters[$key] = @{ value = $parameters[$key] } }
    $localDirectory = Join-Path $PSScriptRoot '.local'
    $parameterFile = Join-Path $localDirectory "lab4-$([guid]::NewGuid().ToString('N')).parameters.json"
    $createdDirectory = $false
    $createdFile = $false
    try {
        if (-not (Test-Path -LiteralPath $localDirectory)) {
            $null = New-Item -ItemType Directory -Path $localDirectory
            $createdDirectory = $true
        }
        $stream = [IO.File]::Open($parameterFile, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        $createdFile = $true
        $writer = [IO.StreamWriter]::new($stream, [Text.UTF8Encoding]::new($false))
        try { $writer.Write(($armParameters | ConvertTo-Json -Depth 10)) }
        finally { $writer.Dispose() }
        $deployment = Invoke-Lab4AzureCli @(
            'deployment', 'group', 'create', '--subscription', [string]$SubscriptionId,
            '--resource-group', $ResourceGroupName, '--name', 'lab4-existing-foundations',
            '--mode', 'Incremental', '--template-file', $template,
            '--parameters', "@$parameterFile", '--output', 'json', '--only-show-errors'
        )
    } finally {
        if ($createdFile) { Remove-Item -LiteralPath $parameterFile -Force }
        if ($createdDirectory) {
            try { [IO.Directory]::Delete($localDirectory, $false) }
            catch { Write-Verbose 'The local parameter directory is no longer empty; it was preserved.' }
        }
    }
    if ($deployment.properties.provisioningState -cne 'Succeeded') {
        throw 'Canonical Lab 4 layer did not report Succeeded; no participant values were published.'
    }
    $canonicalOutputs = @{}
    foreach ($key in $deployment.properties.outputs.Keys) {
        $canonicalOutputs[$key] = $deployment.properties.outputs[$key].value
    }
    foreach ($key in @('TenantId', 'Region', 'FoundryAccountName', 'ChatDeploymentName',
        'ApplicationInsightsResourceId', 'LogAnalyticsWorkspaceResourceId',
        'Lab4DevProjectResourceId', 'Lab4DevProjectEndpoint', 'Lab4TestProjectResourceId', 'Lab4TestProjectEndpoint')) {
        if (-not $canonicalOutputs.ContainsKey($key) -or $canonicalOutputs[$key] -ine $Outputs[$key]) {
            throw "Canonical output '$key' differs from the reviewed foundations; no participant values were published."
        }
    }
    $applied = & $PSCommandPath -Mode Report -Outputs $canonicalOutputs `
        -SubscriptionId $SubscriptionId -ResourceGroupName $ResourceGroupName
    $applied.Lab4PreparationStatus = 'ExistingFoundationsLayerAppliedNotParticipantAccepted'
    return $applied
}

$prepared = @{
    Lab4TenantId = $tenantId
    Lab4SubscriptionId = [string]$SubscriptionId
    Lab4Region = $location
    Lab4ResourceGroupName = $ResourceGroupName
    Lab4FoundryAccountName = $accountName
    Lab4ModelDeploymentName = $modelName
    Lab4ApplicationInsightsResourceId = $insightsId
    Lab4LogAnalyticsWorkspaceResourceId = $workspaceId
    Lab4PreparationStatus = 'ReportedFromSuppliedOutputsNotLiveVerified'
}
$seenPolicies = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($project in $projects) {
    $environment = $project.Environment
    $prefix = "Lab4$environment"
    $projectId = $project.ResourceId
    $projectEndpoint = $project.Endpoint
    $policyId = Get-Lab4Output "${prefix}RaiPolicyId"
    Assert-Lab4ResourceId $policyId "$accountId/raiPolicies" "$environment policy"
    if (-not $seenPolicies.Add($policyId)) {
        throw 'Lab 4 dev/test must have distinct account-scoped policies.'
    }
    $values = [ordered]@{
        AZURE_TENANT_ID = $tenantId
        AZURE_SUBSCRIPTION_ID = [string]$SubscriptionId
        AZURE_LOCATION = $location
        AZURE_RESOURCE_GROUP = $ResourceGroupName
        AZURE_AI_PROJECT_ID = $projectId
        FOUNDRY_PROJECT_ENDPOINT = $projectEndpoint
        AZURE_AI_MODEL_DEPLOYMENT_NAME = $modelName
        AZURE_APPLICATION_INSIGHTS_RESOURCE_ID = $insightsId
        AZURE_LOG_ANALYTICS_WORKSPACE_RESOURCE_ID = $workspaceId
        RAI_POLICY_ID = $policyId
    }
    $prepared["${prefix}ProjectEndpoint"] = $projectEndpoint
    $prepared["${prefix}ProjectResourceId"] = $projectId
    $prepared["${prefix}RaiPolicyId"] = $policyId
    $prepared["${prefix}AgentName"] = 'support-agent'
    $prepared["${prefix}ValuesEnv"] = (($values.GetEnumerator() | ForEach-Object {
        '{0}="{1}"' -f $_.Key, $_.Value
    }) -join "`n") + "`n"
}
return $prepared
