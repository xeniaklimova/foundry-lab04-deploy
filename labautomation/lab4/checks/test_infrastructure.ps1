#requires -Version 7.0
[CmdletBinding()]
param([string]$BicepPath)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$lab4 = Split-Path $PSScriptRoot -Parent

function Assert-Contract([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-Rejected([hashtable]$Candidate, [string]$Message) {
    $rejected = $false
    try { $null = & $hook -Outputs $Candidate -SubscriptionId $subscriptionId -ResourceGroupName $group }
    catch { $rejected = $true }
    Assert-Contract $rejected $Message
}
function ConvertTo-ComparableTemplate([object]$Value) {
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in @($Value.Keys | Sort-Object)) {
            if ($key -eq '_generator') { continue }
            $result[$key] = if ($key -eq 'dependsOn') { @($Value[$key] | Sort-Object) }
                else { ConvertTo-ComparableTemplate $Value[$key] }
        }
        return $result
    }
    if ($Value -is [array]) { return ,@($Value | ForEach-Object { ConvertTo-ComparableTemplate $_ }) }
    return $Value
}

$scripts = @((Join-Path $lab4 'provision-lab4.ps1'), $PSCommandPath)
foreach ($file in $scripts) {
    $tokens = $null
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$parseErrors)
    Assert-Contract ($parseErrors.Count -eq 0) "PowerShell parsing failed: $file"
}
$readme = Get-Content -LiteralPath (Join-Path $lab4 'README.md') -Raw
$blocks = [regex]::Matches($readme, '(?ms)^```powershell\r?\n(.*?)^```')
$blockIndex = 0
foreach ($block in $blocks) {
    $blockIndex++
    $tokens = $null
    $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($block.Groups[1].Value, [ref]$tokens, [ref]$parseErrors)
    Assert-Contract ($parseErrors.Count -eq 0) "Maintainer README PowerShell block $blockIndex failed parsing: $(($parseErrors | ForEach-Object Message) -join '; ')"
}

$hook = Join-Path $lab4 'provision-lab4.ps1'
$subscriptionId = [guid]::NewGuid()
$group = 'offline-contract-fixture'
$scope = "/subscriptions/$subscriptionId/resourceGroups/$group"
$accountId = "$scope/providers/Microsoft.CognitiveServices/accounts/offline-fixture"
$inputValues = @{
    TenantId = [string][guid]::NewGuid()
    Region = 'swedencentral'
    FoundryAccountName = 'offline-fixture'
    ChatDeploymentName = 'reviewed-model'
    ApplicationInsightsResourceId = "$scope/providers/Microsoft.Insights/components/offline-insights"
    LogAnalyticsWorkspaceResourceId = "$scope/providers/Microsoft.OperationalInsights/workspaces/offline-logs"
    Lab4DevProjectResourceId = "$accountId/projects/lab4-dev"
    Lab4TestProjectResourceId = "$accountId/projects/lab4-test"
    Lab4DevProjectEndpoint = 'https://offline-fixture.services.ai.azure.com/api/projects/lab4-dev'
    Lab4TestProjectEndpoint = 'https://offline-fixture.services.ai.azure.com/api/projects/lab4-test'
    Lab4DevRaiPolicyId = "$accountId/raiPolicies/lab4-egress-dev"
    Lab4TestRaiPolicyId = "$accountId/raiPolicies/lab4-egress-test"
}
$prepared = & $hook -Outputs $inputValues -SubscriptionId $subscriptionId -ResourceGroupName $group
Assert-Contract ($prepared -is [hashtable]) 'The upstream hook must return one hashtable.'
Assert-Contract ($prepared.Lab4DevAgentName -eq 'support-agent') 'The hook must report the intended learner agent name.'
Assert-Contract (-not (@($prepared.Keys) -match 'BaselineVersion|ConnectionString|AgentPrincipalId')) 'No baseline versions, connection strings or substitute hosted principals.'
$expectedKeys = @(
    'AZURE_TENANT_ID', 'AZURE_SUBSCRIPTION_ID', 'AZURE_LOCATION', 'AZURE_RESOURCE_GROUP',
    'AZURE_AI_PROJECT_ID', 'FOUNDRY_PROJECT_ENDPOINT', 'AZURE_AI_MODEL_DEPLOYMENT_NAME',
    'AZURE_APPLICATION_INSIGHTS_RESOURCE_ID', 'AZURE_LOG_ANALYTICS_WORKSPACE_RESOURCE_ID', 'RAI_POLICY_ID'
)
foreach ($name in 'Dev', 'Test') {
    $lines = @($prepared["Lab4${name}ValuesEnv"].TrimEnd() -split "`n")
    $actualKeys = @($lines | ForEach-Object { ($_ -split '=', 2)[0] })
    Assert-Contract ($lines.Count -eq $expectedKeys.Count -and -not (Compare-Object $actualKeys $expectedKeys)) 'The exported native environment key set drifted.'
    $values = @{}
    foreach ($line in $lines) {
        Assert-Contract ($line -match '^([A-Z_]+)="([^"\r\n]+)"$') 'The values file must remain a simple non-secret native azd import.'
        $values[$Matches[1]] = $Matches[2]
    }
    Assert-Contract ($values.RAI_POLICY_ID -ceq $inputValues["Lab4${name}RaiPolicyId"]) 'The environment uses the wrong policy.'
    Assert-Contract ($values.AZURE_AI_PROJECT_ID -ceq $inputValues["Lab4${name}ProjectResourceId"]) 'The environment uses the wrong project.'
}
$bad = $inputValues.Clone()
$bad.Remove('Lab4DevRaiPolicyId')
Assert-Rejected $bad 'Missing policy output must fail closed.'
$bad = $inputValues.Clone()
$bad.Lab4TestRaiPolicyId = $bad.Lab4DevRaiPolicyId
Assert-Rejected $bad 'A shared policy would overwrite the dev/test mode distinction.'
$bad = $inputValues.Clone()
$bad.Lab4DevProjectResourceId = $bad.Lab4DevProjectResourceId.Replace($group, 'another-participant')
Assert-Rejected $bad 'A project outside the assigned group must be rejected.'
$bad = $inputValues.Clone()
$bad.ApplicationInsightsResourceId += '/providers/Microsoft.Authorization/roleAssignments/anything'
Assert-Rejected $bad 'A nested scope must not pass as the assigned component.'
$bad = $inputValues.Clone()
$bad.Lab4DevProjectEndpoint = $bad.Lab4DevProjectEndpoint.Replace('https://', 'http://')
Assert-Rejected $bad 'An insecure endpoint must be rejected.'
$bad = $inputValues.Clone()
$bad.Lab4TestProjectEndpoint = $bad.Lab4TestProjectEndpoint.Replace('offline-fixture.', 'another-account.')
Assert-Rejected $bad 'The two projects must share one account authority.'
$bad = $inputValues.Clone()
$bad.Lab4DevProjectEndpoint = $bad.Lab4DevProjectEndpoint.Replace('offline-fixture.', 'another-account.')
$bad.Lab4TestProjectEndpoint = $bad.Lab4TestProjectEndpoint.Replace('offline-fixture.', 'another-account.')
Assert-Rejected $bad 'Matching authorities must still identify the assigned account.'
$bad = $inputValues.Clone()
$bad.TenantId = 'not-a-tenant'
Assert-Rejected $bad 'Malformed tenant IDs must fail.'
$bad = $inputValues.Clone()
$bad.ChatDeploymentName = "reviewed-model`nAZURE_CLIENT_SECRET=not-a-secret"
Assert-Rejected $bad 'Environment-file line injection must be rejected.'

& {
    $projectPrincipals = @{
        $inputValues.Lab4DevProjectResourceId = [string][guid]::NewGuid()
        $inputValues.Lab4TestProjectResourceId = [string][guid]::NewGuid()
    }
    $rolePrefix = "/subscriptions/$subscriptionId/providers/Microsoft.Authorization/roleDefinitions"
    $fixtureRoles = @(
        @{ Scope = $accountId; RoleDefinitionId = "$rolePrefix/53ca6127-db72-4b80-b1b0-d745d6d5456d" }
        @{ Scope = $inputValues.ApplicationInsightsResourceId; RoleDefinitionId = "$rolePrefix/3913510d-42f4-4e42-8a64-420c390055eb" }
        @{ Scope = $inputValues.ApplicationInsightsResourceId; RoleDefinitionId = "$rolePrefix/43d0d8ad-25c7-4714-9337-8ba259a9fe05" }
        @{ Scope = $inputValues.LogAnalyticsWorkspaceResourceId; RoleDefinitionId = "$rolePrefix/73c42c96-874c-492b-b04d-ab87d138a893" }
    )
    $fixtureAssignments = @(
        foreach ($principal in $projectPrincipals.Values) {
            foreach ($role in $fixtureRoles) {
                @{
                    name = [string][guid]::NewGuid()
                    properties = @{ principalId = $principal; roleDefinitionId = $role.RoleDefinitionId; scope = $role.Scope }
                }
            }
        }
    )
    function New-CleanInventory {
        return @{
            CapturedAtUtc = [DateTimeOffset]::UtcNow.ToString('o')
            ReviewedBy = 'offline-contract-fixture'
            SubscriptionId = [string]$subscriptionId
            ResourceGroupName = $group
            FoundryAccountResourceId = $accountId
            ModelDeploymentResourceId = "$accountId/deployments/$($inputValues.ChatDeploymentName)"
            ApplicationInsightsResourceId = $inputValues.ApplicationInsightsResourceId
            LogAnalyticsWorkspaceResourceId = $inputValues.LogAnalyticsWorkspaceResourceId
            Projects = @(
                foreach ($id in @($inputValues.Lab4DevProjectResourceId, $inputValues.Lab4TestProjectResourceId)) {
                    @{
                        ProjectResourceId = $id
                        PrincipalId = $projectPrincipals[$id]
                        AgentNames = @()
                        AppInsightsConnectionNames = @()
                        RoleAssignments = @($fixtureAssignments | Where-Object { $_.properties.principalId -eq $projectPrincipals[$id] })
                    }
                }
            )
        }
    }
    $fakeState = @{
        Calls = [Collections.Generic.List[object]]::new()
        DeploymentFailure = $false
        PopulatedAgents = $false
        PopulatedConnections = $false
        OutputDrift = $false
        MissingLiveRole = $false
        ChangedPrincipal = $false
        NoExistingRoles = $false
    }
    # This function shadows the executable for every Apply-path test; it never dispatches a real CLI.
    function az {
        $arguments = @($args)
        $fakeState.Calls.Add($arguments)
        $global:LASTEXITCODE = 0
        switch ($arguments[0]) {
            'account' {
                return @{ id = [string]$subscriptionId; tenantId = $inputValues.TenantId; environmentName = 'AzureCloud' } | ConvertTo-Json -Compress
            }
            'rest' {
                $url = $arguments[[array]::IndexOf($arguments, '--url') + 1]
                if ($url -match '/projects/[^/?]+\?api-version=2025-06-01$') {
                    $id = $url.Replace('https://management.azure.com', '').Split('?')[0]
                    $principal = if ($fakeState.ChangedPrincipal) { [string][guid]::NewGuid() } else { $projectPrincipals[$id] }
                    return @{ identity = @{ principalId = $principal } } | ConvertTo-Json -Compress
                }
                if ($url -match '/agents\?api-version=v1&limit=1$') {
                    $data = if ($fakeState.PopulatedAgents) { @(@{ name = 'support-agent' }) } else { @() }
                    return @{ data = @($data); has_more = $false } | ConvertTo-Json -Depth 10 -Compress
                }
                if ($url -match '/connections\?api-version=2025-06-01$') {
                    $data = if ($fakeState.PopulatedConnections) { @(@{ properties = @{ category = 'AppInsights' } }) } else { @() }
                    return @{ value = @($data) } | ConvertTo-Json -Depth 10 -Compress
                }
                if ($url -match '/providers/Microsoft.Authorization/roleAssignments\?api-version=2022-04-01$') {
                    $id = $url.Replace('https://management.azure.com', '') -replace '/providers/Microsoft.Authorization/roleAssignments\?.*$', ''
                    $data = @($fixtureAssignments | Where-Object { $_.properties.scope -eq $id })
                    if ($fakeState.MissingLiveRole) { $data = @($data | Select-Object -Skip 1) }
                    if ($fakeState.NoExistingRoles) { $data = @() }
                    return @{ value = @($data) } | ConvertTo-Json -Depth 10 -Compress
                }
                throw "Unexpected mocked read: $url"
            }
            'deployment' {
                $parameterArgument = $arguments[[array]::IndexOf($arguments, '--parameters') + 1]
                Assert-Contract ($parameterArgument.StartsWith('@')) 'Use a parameter file to avoid Windows native JSON argument quoting.'
                $fakeState.ParameterFile = $parameterArgument.Substring(1)
                $fakeState.Parameters = Get-Content -LiteralPath $fakeState.ParameterFile -Raw | ConvertFrom-Json -AsHashtable
                if ($fakeState.DeploymentFailure) {
                    $global:LASTEXITCODE = 23
                    return 'synthetic deployment failure'
                }
                $envelope = @{}
                foreach ($key in $inputValues.Keys) { $envelope[$key] = @{ value = $inputValues[$key] } }
                if ($fakeState.OutputDrift) { $envelope.ChatDeploymentName.value = 'unreviewed-model' }
                return @{ properties = @{ provisioningState = 'Succeeded'; outputs = $envelope } } | ConvertTo-Json -Depth 10 -Compress
            }
            default { throw "Unexpected mocked command: $($arguments -join ' ')" }
        }
    }
    $applyInputs = $inputValues.Clone()
    $applyInputs.Remove('Lab4DevRaiPolicyId')
    $applyInputs.Remove('Lab4TestRaiPolicyId')
    $applyArguments = @{
        Outputs = $applyInputs
        SubscriptionId = $subscriptionId
        ResourceGroupName = $group
        Mode = 'Apply'
        ParticipantPrincipalIds = @([guid]::NewGuid())
        Inventory = New-CleanInventory
        Confirm = $false
    }
    $plan = & $hook @applyArguments -WhatIf
    Assert-Contract ($fakeState.Calls.Count -eq 0) 'WhatIf must perform no Azure reads or deployment.'
    Assert-Contract ($plan.Lab4PreparationStatus -eq 'NotApplied' -and -not $plan.ContainsKey('Lab4DevValuesEnv')) 'WhatIf must not publish participant values or invented policies.'
    Assert-Contract ($plan.TemplateFile -eq (Join-Path $lab4 'infra\lab4.bicep')) 'Apply must target only the canonical existing-foundations layer.'
    $result = & $hook @applyArguments
    Assert-Contract ($result.Lab4DevRaiPolicyId -eq $inputValues.Lab4DevRaiPolicyId -and $result.Lab4TestRaiPolicyId -eq $inputValues.Lab4TestRaiPolicyId) 'Apply must consume canonical module outputs without requiring prior policy IDs.'
    Assert-Contract ($result.Lab4PreparationStatus -eq 'ExistingFoundationsLayerAppliedNotParticipantAccepted') 'Apply must not claim participant acceptance.'
    Assert-Contract ($fakeState.Calls.Count -eq 11) 'Apply requires account/project identity binding, clean-start and role inventories, and exactly one deployment.'
    $calls = @($fakeState.Calls | Where-Object { $_[0] -eq 'deployment' })
    Assert-Contract ($calls.Count -eq 1) 'The hook must apply one canonical layer, not a second bootstrap.'
    $arguments = $calls[0]
    Assert-Contract ($arguments[[array]::IndexOf($arguments, '--template-file') + 1] -eq $plan.TemplateFile) 'The command uses the wrong template.'
    Assert-Contract ($arguments[[array]::IndexOf($arguments, '--mode') + 1] -eq 'Incremental') 'The hook must never use Complete-mode deletion.'
    Assert-Contract ($arguments[[array]::IndexOf($arguments, '--resource-group') + 1] -eq $group) 'The deployment uses the wrong group.'
    foreach ($call in $fakeState.Calls) {
        Assert-Contract ($call[[array]::IndexOf($call, '--subscription') + 1] -eq [string]$subscriptionId) 'Every Azure call must use the assigned subscription explicitly.'
    }
    $parameters = $fakeState.Parameters
    Assert-Contract (-not (Test-Path -LiteralPath $fakeState.ParameterFile)) 'Apply must clean up its own local parameter file.'
    Assert-Contract ($parameters.Count -eq $plan.TemplateParameters.Count) 'Apply has missing or extra module parameters.'
    foreach ($key in $plan.TemplateParameters.Keys) {
        Assert-Contract (($parameters[$key].value | ConvertTo-Json -Compress) -eq ($plan.TemplateParameters[$key] | ConvertTo-Json -Compress)) "Incorrect canonical parameter: $key"
    }
    Assert-Contract ($parameters.accountName.value -eq $inputValues.FoundryAccountName -and
        $parameters.devProjectName.value -eq 'lab4-dev' -and $parameters.testProjectName.value -eq 'lab4-test' -and
        $parameters.applicationInsightsName.value -eq 'offline-insights' -and $parameters.workspaceName.value -eq 'offline-logs' -and
        $parameters.modelDeploymentName.value -eq $inputValues.ChatDeploymentName -and
        $parameters.participantPrincipalIds.value[0] -eq [string]$applyArguments.ParticipantPrincipalIds[0]) 'Foundation names or participant grants were mapped incorrectly.'
    Assert-Contract ($parameters.manageProjectIdentityRoles.value -eq $false) 'Existing-foundations Apply must preserve verified upstream project-MI grants regardless of their assignment GUID names.'

    foreach ($case in 'Stale', 'PopulatedReceipt', 'WrongReceiptScope', 'MissingReceiptRole', 'LiveAgents', 'LiveConnection', 'MissingLiveRole', 'ChangedPrincipal', 'DeploymentFailure', 'OutputDrift') {
        $fakeState.Calls.Clear()
        $applyArguments.Inventory = New-CleanInventory
        $fakeState.PopulatedAgents = $case -eq 'LiveAgents'
        $fakeState.PopulatedConnections = $case -eq 'LiveConnection'
        $fakeState.DeploymentFailure = $case -eq 'DeploymentFailure'
        $fakeState.OutputDrift = $case -eq 'OutputDrift'
        $fakeState.MissingLiveRole = $case -eq 'MissingLiveRole'
        $fakeState.ChangedPrincipal = $case -eq 'ChangedPrincipal'
        switch ($case) {
            'Stale' { $applyArguments.Inventory.CapturedAtUtc = [DateTimeOffset]::UtcNow.AddMinutes(-16).ToString('o') }
            'PopulatedReceipt' { $applyArguments.Inventory.Projects[0].AgentNames = @('support-agent') }
            'WrongReceiptScope' { $applyArguments.Inventory.ResourceGroupName = 'another-participant' }
            'MissingReceiptRole' { $applyArguments.Inventory.Projects[0].RoleAssignments = @($applyArguments.Inventory.Projects[0].RoleAssignments | Select-Object -Skip 1) }
        }
        $message = ''
        try { $null = & $hook @applyArguments }
        catch { $message = $_.Exception.Message }
        Assert-Contract (-not [string]::IsNullOrWhiteSpace($message)) "Apply must fail closed: $case"
        $deployments = @($fakeState.Calls | Where-Object { $_[0] -eq 'deployment' })
        if ($case -in @('Stale', 'PopulatedReceipt', 'WrongReceiptScope', 'MissingReceiptRole')) {
            Assert-Contract ($fakeState.Calls.Count -eq 0) 'Invalid reviewed inventory must fail before any Azure call.'
        }
        if ($case -in @('LiveAgents', 'LiveConnection', 'MissingLiveRole', 'ChangedPrincipal')) {
            Assert-Contract ($deployments.Count -eq 0) 'Live populated context must stop before applying, never delete.'
        }
        if ($case -eq 'DeploymentFailure') {
            Assert-Contract ($message.Contains('exit 23') -and $deployments.Count -eq 1) 'Native CLI failure must terminate the hook and preserve its failure code in the error.'
            Assert-Contract (-not (Test-Path -LiteralPath $fakeState.ParameterFile)) 'CLI failure must also clean up its own parameter file.'
        }
    }
    $fakeState.OutputDrift = $false
    $fakeState.DeploymentFailure = $false
    $fakeState.ChangedPrincipal = $false
    $fakeState.Calls.Clear()
    $applyArguments.Inventory = New-CleanInventory
    $applyArguments.ProjectIdentityRoles = 'Manage'
    $message = ''
    try { $null = & $hook @applyArguments }
    catch { $message = $_.Exception.Message }
    Assert-Contract ($message.Contains('already contains') -and $fakeState.Calls.Count -eq 0) 'Manage must refuse alternate-name duplicate project-MI role triples.'
    foreach ($project in $applyArguments.Inventory.Projects) { $project.RoleAssignments = @() }
    $fakeState.Calls.Clear()
    $message = ''
    try { $null = & $hook @applyArguments }
    catch { $message = $_.Exception.Message }
    Assert-Contract ($message.Contains('already contains') -and @($fakeState.Calls | Where-Object { $_[0] -eq 'deployment' }).Count -eq 0) 'A stale empty receipt must not bypass live duplicate-role detection.'
    $fakeState.NoExistingRoles = $true
    $null = & $hook @applyArguments
    Assert-Contract ($fakeState.Parameters.manageProjectIdentityRoles.value -eq $true) 'Explicit Manage must enable the same canonical MI grants only when inventory proves they are absent.'
}

if (-not $BicepPath) {
    $installed = Get-Command bicep -ErrorAction SilentlyContinue
    if ($installed) { $BicepPath = $installed.Source }
    elseif (Test-Path -LiteralPath (Join-Path $HOME '.azure\bin\bicep.exe')) {
        $BicepPath = Join-Path $HOME '.azure\bin\bicep.exe'
    } else { throw 'Supply -BicepPath for an already-installed compiler. This check never installs tools.' }
}
$compiled = @{}
foreach ($template in 'lab4', 'rehearsal') {
    $json = & $BicepPath build (Join-Path $lab4 "infra\$template.bicep") --stdout --no-restore
    Assert-Contract ($LASTEXITCODE -eq 0) "Offline compilation failed: $template"
    $compiled[$template] = ($json -join "`n") | ConvertFrom-Json -AsHashtable -Depth 100
}
$layer = $compiled.lab4
$layerResources = @($layer.resources.Values)
foreach ($resource in 'account', 'model', 'projects', 'insights', 'workspace') {
    Assert-Contract ($layer.resources[$resource].existing -eq $true) 'The reusable layer must not create or reconcile foundations.'
}
$policies = @($layerResources | Where-Object type -eq 'Microsoft.CognitiveServices/accounts/raiPolicies')
Assert-Contract ($policies.Count -eq 1 -and $policies[0].copy.count -eq "[length(variables('environments'))]") 'Policies must be the distinct dev/test account-scoped loop.'
Assert-Contract ($policies[0].apiVersion -eq '2026-09-01') 'Use the reviewed official egress policy API.'
Assert-Contract ($policies[0].properties.egressPolicy.defaultAction -eq 'Deny') 'Unmatched egress must be denied.'
Assert-Contract ($layer.variables.environments[0].mode -eq 'Audit' -and $layer.variables.environments[1].mode -eq 'Enforced') 'Dev/test modes must not drift.'
$policyJson = $policies[0] | ConvertTo-Json -Depth 100 -Compress
Assert-Contract ($policyJson.Contains('cheatsheetseries.owasp.org') -and $policyJson.Contains('deny-owasp-reference')) 'Keep the explicit OWASP deny before allows.'
$delegations = @($layerResources | Where-Object {
    $_.type -eq 'Microsoft.Authorization/roleAssignments' -and $_.properties.ContainsKey('condition')
})
Assert-Contract ($delegations.Count -eq 1) 'Exactly one constrained telemetry delegation loop is expected.'
$delegation = $delegations[0]
Assert-Contract ($delegation.scope.Contains('Microsoft.Insights/components')) 'Delegation must stay on the component, not the group/account.'
Assert-Contract ($delegation.properties.conditionVersion -eq '2.0') 'Delegation must use ABAC condition version 2.0.'
$condition = $delegation.properties.condition.Replace("`r`n", "`n")
Assert-Contract ($condition.Contains('3913510d-42f4-4e42-8a64-420c390055eb') -and $condition.Contains("'ServicePrincipal'")) 'Delegation must constrain both role and principal type.'
Assert-Contract ($condition.TrimEnd().EndsWith("!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})`n)")) 'Deletion must be unconditionally excluded by this delegation.'
$rehearsal = $compiled.rehearsal
Assert-Contract ($layer.parameters.manageProjectIdentityRoles.defaultValue -eq $false) 'The existing-foundations layer must preserve project-MI roles by default.'
Assert-Contract ($rehearsal.resources.lab4.properties.parameters.manageProjectIdentityRoles.value -eq $true) 'Fresh rehearsal must enable the same canonical project-MI role implementation.'
$projectModule = $layer.resources.projectAccess.properties.template
foreach ($resource in 'projectModelAccess', 'projectTelemetryAccess', 'projectTraceAccess', 'projectWorkspaceAccess') {
    Assert-Contract ($projectModule.resources[$resource].condition -eq "[parameters('manageProjectIdentityRoles')]") 'Every project-MI grant must honor the explicit management choice.'
}
Assert-Contract ($rehearsal.resources.account.type -eq 'Microsoft.CognitiveServices/accounts' -and $rehearsal.resources.projects.copy.count -eq "[length(createArray(parameters('devProjectName'), parameters('testProjectName')))]") 'The isolated bootstrap must keep one shared account and two projects.'
$foundationResources = @($rehearsal.resources.Values)
Assert-Contract (@($foundationResources | Where-Object type -eq 'Microsoft.CognitiveServices/accounts').Count -eq 1 -and @($foundationResources | Where-Object type -eq 'Microsoft.CognitiveServices/accounts/deployments').Count -eq 1) 'Both environments must share exactly one Foundry account and one model deployment.'
Assert-Contract (@($rehearsal.resources.model.dependsOn) -contains 'projects') 'Create both projects before the model to avoid concurrent account updates.'
$nested = @($rehearsal.resources.Values | Where-Object type -eq 'Microsoft.Resources/deployments')
$canonicalLayer = ConvertTo-ComparableTemplate $layer | ConvertTo-Json -Depth 100 -Compress
$embeddedLayer = ConvertTo-ComparableTemplate $nested[0].properties.template | ConvertTo-Json -Depth 100 -Compress
Assert-Contract ($nested.Count -eq 1 -and $embeddedLayer -ceq $canonicalLayer) 'Rehearsal must embed the same lab4 layer, ignoring generator hashes and dependency-set ordering.'
foreach ($parameter in 'modelName', 'modelVersion', 'modelSkuName', 'modelCapacity', 'modelDeploymentName', 'modelFormat') {
    Assert-Contract (-not $rehearsal.parameters[$parameter].ContainsKey('defaultValue')) "Review $parameter explicitly; do not silently select model capacity."
}
foreach ($template in $compiled.Values) {
    $serialized = $template | ConvertTo-Json -Depth 100 -Compress
    Assert-Contract ($serialized -notmatch 'Microsoft\.DocumentDB|Microsoft\.App/jobs|projects/connections|hostedAgents|Microsoft\.ManagedIdentity/userAssignedIdentities') 'Foundations must not precreate excluded runtime/connection/identity infrastructure.'
}
Write-Host 'PASS: offline Bicep compilation, PowerShell parsing, report/apply mocks, WhatIf and infrastructure guardrails.'
