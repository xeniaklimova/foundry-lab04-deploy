# Lab 4 maintainer preparation

This directory is **organizer infrastructure**, not learner tooling. The learner entry point is `labs\04-deploy\README.md`. These files were authored and checked offline; they have not provisioned Azure or proven participant acceptance.

The policy/access patterns adapt the read-only engineering foundation and guardrail design, without its assigned environments, hardcoded rehearsal-name restrictions, obsolete Cosmos rules, saved state, or hosted-agent deployment. Retain repository attribution and notices when porting this contribution.

## Standalone lab scope

The complete lab requires **one Foundry account, two projects (`lab4-dev` and
`lab4-test`), one shared compatible model deployment, and shared Insights/workspace
resources**. Separate account-scoped policies give dev Audit and test Enforced
behavior. No second account, AI Gateway, or other bootcamp project is required.

The success criterion is the participant flow: deploy the starter in dev, observe
and repair its quality failures, review the evaluation, then deploy the unchanged
repaired source to test and verify its distinct hosted identity, manual telemetry
connection, smoke result and Enforced behavior. Capacity tuning and wider bootcamp
restructuring are outside this scope. Model deployment parameters remain explicit
inputs; no additional sizing study is part of this lab.

## One canonical preparation layer

| File | Responsibility |
|---|---|
| `infra\lab4.bicep` | Apply two account-scoped policies and scoped access to **existing** assigned foundations. Does not create models, projects, agents, connections, or identities. |
| `infra\project-access.bicep` | Small shared per-project permission module called by `lab4.bicep`. |
| `infra\rehearsal.bicep` | Fresh isolated foundation bootstrap: one account, one explicitly reviewed shared model, dev/test projects, one Insights component and one workspace. Invokes the **same** `lab4.bicep`. |
| `provision-lab4.ps1` | Native upstream signature: `Outputs`, `SubscriptionId`, `ResourceGroupName`. Default `Report` is offline. Explicit `Apply` confirms/preflights and invokes **only** `infra\lab4.bicep`, then reports its actual outputs. |
| `checks\test_infrastructure.ps1` | Maintainer-only offline compiler, parser and contract checks; no Azure credentials required. |
| `.gitignore` | Ignore `.local` organizer parameter files; Apply removes its own transient parameter file even on failure. |

Both templates target an existing **resource group**, not a subscription. Supply `expectedSubscriptionId` and `expectedResourceGroupName` explicitly; they must match the target. Supply actual foundation names rather than engineering-specific naming conventions. The existing-foundations layer additionally checks distinct projects, existing project MIs, a versioned model, the assigned Insights/workspace relationship and an explicit ingestion endpoint. All foundations must be in that assigned group/account topology. It does not discover or change unrelated labs.

The rehearsal template is not an alternative participant setup path. It must only be considered for a new, empty, separately approved isolated group. Its scope confirmation does **not** prove emptiness or stop ARM from reconciling existing resources with the same names. A future organizer preflight must check that. Participants must never run these templates or `azd up`/`azd provision`.

## Required upstream integration (not performed here)

Replacing the hook alone **does not fix `foundry-core.bicep`**. Coordinate the following changes in the future bootcamp contribution; do not apply them to the live event or another checkout as part of this offline authoring task:

1. Keep the existing participant account, `lab4-dev`/`lab4-test`, shared compatible model, Insights and workspace.
2. Stop precreating **only** the two Lab 4 project-to-Insights connections (`lab4Telemetry` in the inspected core). Keep other labs' connections. A connection is deliberately created later by the learner using Project Managed Identity.
3. Use this **existing hook's explicit `-Mode Apply` path** after the core foundations exist. It invokes `infra\lab4.bicep` with names derived from the reviewed foundation IDs, participant object IDs and confirmed subscription/group. Do not copy the layer into the core or create a competing foundation pipeline.
4. Add `TenantId`, `ApplicationInsightsResourceId` and `LogAnalyticsWorkspaceResourceId` to the flattened hook inputs from the actual core resource/context references. `Region` can continue to come from the selected core location. **Apply does not require either policy ID in advance**; it consumes the canonical deployment's real policy outputs. Report-only callers must supply already-produced canonical policy outputs.
5. Replace the old baseline-agent hook with this hook, explicitly selecting Apply in the approved organizer orchestration and supplying the reviewed inventory/participant parameters below. The unchanged three-argument invocation remains offline Report for compatibility, not implicit provisioning. Remove `Lab4DevBaselineVersion` and `Lab4TestBaselineVersion` validation; return no invented baseline versions. Agent-name outputs describe the intended `support-agent`, not an existing agent.
6. Publish the dev/test native environment values, policy IDs and assigned foundation identifiers in the participant dashboard. The old caller currently requires baseline versions, so an unmodified caller is **not compatible**.
7. Preserve upstream project-MI grants using the default Apply choice `-ProjectIdentityRoles Preserve`. The layer then does not create those assignments at all. The hook verifies the four required principal/role/scope triples per project, both in the reviewed receipt and live, **regardless of their assignment GUID names**. Missing grants stop Apply. Explicit `Manage` is available only when all required triples are absent, allowing the same canonical implementation to create them without `RoleAssignmentExists` collisions. Mixed/partial contexts fail closed for explicit organizer/core remediation; they are not silently accepted or deleted.

The upstream caller currently bootstraps azd for Lab 4 and may grant participant Owner at resource-group scope. Neither hook mode needs azd. Apply requires Azure CLI authentication and organizer permissions; Report requires neither. Do not silently change the global permission model: obtain separate agreement if removing broader event permissions would affect other labs. A successful role grant with inherited Owner is **not evidence** that constrained delegation works.

Existing agents and connections are **not deleted**. Inventory populated environments and make an explicit reset/reassignment decision before handing them to participants. Nothing here touches `bootcamp\deploy-it-lab` or the engineering deployment.

## Approved existing-foundations invocation

**The commands in this and the next section are future organizer operations, not commands executed during authoring. Obtain separate target/resource/cost/cleanup approval first.** Run from the repository root in PowerShell 7. The existing-foundations path never invokes `rehearsal.bicep`.

The Apply hook requires the same ten foundation fields listed below **without the two policy IDs**, plus unique participant object GUIDs, their `User`/`Group` type and a fresh reviewed inventory. No policy ID needs to exist before the canonical layer runs.

### Obtain actual foundation fields and complete inventory

The example below reads the named **actual** successful core deployment. It does not guess unpublished upstream output names for Insights/workspace: the approved Insights ID is supplied explicitly and its actual workspace reference is read from ARM. Future core wiring should supply these same resource-derived values directly.

```powershell
$assignedSubscriptionId = [guid](Read-Host 'Approved subscription ID')
$assignedResourceGroupName = Read-Host 'Approved existing participant resource group'
$coreDeploymentName = Read-Host 'Actual successful core deployment name'
$approvedInsightsId = Read-Host 'Reviewed assigned Application Insights full ARM resource ID'
$participantPrincipalIds = @((Read-Host 'Approved participant object GUIDs, comma-separated') -split ',' |
    ForEach-Object { [guid]$_.Trim() })
$participantPrincipalType = Read-Host 'Approved participant principal type: User or Group'

function Read-Lab4Json([string[]]$Arguments) {
    $text = & az @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Read failed: az $($Arguments -join ' ')" }
    return ($text -join "`n") | ConvertFrom-Json -AsHashtable -Depth 100
}
function Read-Lab4CompleteList([string]$Url) {
    $page = Read-Lab4Json @('rest', '--method', 'get', '--subscription',
        [string]$assignedSubscriptionId, '--url', $Url, '--output', 'json')
    if (-not $page.Contains('value') -or $page.value -isnot [array] -or
        ($page.Contains('nextLink') -and $page.nextLink)) {
        throw 'Incomplete ARM inventory; do not approve or apply.'
    }
    return ,@($page.value)
}

$context = Read-Lab4Json @('account', 'show', '--subscription',
    [string]$assignedSubscriptionId, '--output', 'json')
$core = Read-Lab4Json @('deployment', 'group', 'show', '--subscription',
    [string]$assignedSubscriptionId, '--resource-group', $assignedResourceGroupName,
    '--name', $coreDeploymentName, '--output', 'json')
if ($core.properties.provisioningState -cne 'Succeeded') { throw 'Core deployment is not successful.' }
$foundation = @{}
foreach ($entry in $core.properties.outputs.GetEnumerator()) { $foundation[$entry.Key] = $entry.Value.value }
$accountId = "/subscriptions/$assignedSubscriptionId/resourceGroups/$assignedResourceGroupName/providers/Microsoft.CognitiveServices/accounts/$($foundation.FoundryAccountName)"
$account = Read-Lab4Json @('rest', '--method', 'get', '--subscription',
    [string]$assignedSubscriptionId, '--url', "https://management.azure.com$accountId`?api-version=2025-06-01", '--output', 'json')
$insights = Read-Lab4Json @('rest', '--method', 'get', '--subscription',
    [string]$assignedSubscriptionId, '--url', "https://management.azure.com$approvedInsightsId`?api-version=2020-02-02", '--output', 'json')
$foundation.TenantId = $context.tenantId
$foundation.Region = $account.location
$foundation.ApplicationInsightsResourceId = $insights.id
$foundation.LogAnalyticsWorkspaceResourceId = $insights.properties.WorkspaceResourceId

# Snapshot time is before inventory reads. Do not freshen the timestamp without recapturing.
$capturedAt = [DateTimeOffset]::UtcNow.ToString('o')
$roleAssignments = @()
foreach ($resourceScope in @($accountId, $foundation.ApplicationInsightsResourceId,
    $foundation.LogAnalyticsWorkspaceResourceId)) {
    $roleAssignments += Read-Lab4CompleteList "https://management.azure.com$resourceScope/providers/Microsoft.Authorization/roleAssignments?api-version=2022-04-01"
}
$projectInventory = @()
foreach ($environment in 'Dev', 'Test') {
    $projectId = $foundation["Lab4${environment}ProjectResourceId"]
    $endpoint = ([string]$foundation["Lab4${environment}ProjectEndpoint"]).TrimEnd('/')
    $project = Read-Lab4Json @('rest', '--method', 'get', '--subscription',
        [string]$assignedSubscriptionId, '--url', "https://management.azure.com$projectId`?api-version=2025-06-01", '--output', 'json')
    $agents = Read-Lab4Json @('rest', '--method', 'get', '--subscription',
        [string]$assignedSubscriptionId, '--resource', 'https://ai.azure.com/',
        '--url', "$endpoint/agents?api-version=v1&limit=1", '--output', 'json')
    if ($agents.data -isnot [array] -or $agents.has_more -isnot [bool] -or $agents.has_more) {
        throw 'Incomplete agent inventory; do not approve or apply.'
    }
    $connections = Read-Lab4CompleteList "https://management.azure.com$projectId/connections?api-version=2025-06-01"
    $projectInventory += @{
        ProjectResourceId = $projectId
        PrincipalId = $project.identity.principalId
        AgentNames = @($agents.data | ForEach-Object { $_.name })
        AppInsightsConnectionNames = @($connections |
            Where-Object { $_.properties.category -ieq 'AppInsights' } |
            ForEach-Object { $_.name })
        RoleAssignments = @($roleAssignments |
            Where-Object { $_.properties.principalId -ieq $project.identity.principalId })
    }
}
$inventory = @{
    CapturedAtUtc = $capturedAt
    ReviewedBy = Read-Host 'Responsible organizer reviewing this captured inventory'
    SubscriptionId = [string]$assignedSubscriptionId
    ResourceGroupName = $assignedResourceGroupName
    FoundryAccountResourceId = $accountId
    ModelDeploymentResourceId = "$accountId/deployments/$($foundation.ChatDeploymentName)"
    ApplicationInsightsResourceId = $foundation.ApplicationInsightsResourceId
    LogAnalyticsWorkspaceResourceId = $foundation.LogAnalyticsWorkspaceResourceId
    Projects = $projectInventory
}
$inventory | ConvertTo-Json -Depth 20
```

Review the printed scope, both actual project principals, all role triples and the empty agent/Insights-connection lists. Apply rejects stale/future receipts, missing project coverage, populated lists, changed live identities, missing required upstream roles and incomplete live pagination. A receipt expires after **15 minutes**. There is deliberately no "trust the inventory anyway" or reset/delete switch.

### Plan, confirm and invoke the canonical layer

```powershell
$applyArguments = @{
    Mode = 'Apply'
    Outputs = $foundation
    SubscriptionId = $assignedSubscriptionId
    ResourceGroupName = $assignedResourceGroupName
    ParticipantPrincipalIds = $participantPrincipalIds
    ParticipantPrincipalType = $participantPrincipalType
    ProjectIdentityRoles = 'Preserve'
    Inventory = $inventory
    AdditionalPlatformHosts = @() # Add only separately reviewed exact runtime platform hosts.
}
$plan = & .\labautomation\lab4\provision-lab4.ps1 @applyArguments -WhatIf
$plan.TemplateFile
$plan.TemplateParameters | ConvertTo-Json -Depth 10

# ONLY after the separate review/approval above. PowerShell asks for confirmation.
$prepared = & .\labautomation\lab4\provision-lab4.ps1 @applyArguments -Confirm
```

`-WhatIf` does **not even query Azure**, create parameter files or return participant environment values. It returns `NotApplied`, the canonical template path and exact proposed parameters; it is not ARM deployment what-if. Declining confirmation likewise does nothing. Apply rechecks the supplied public-Azure tenant/subscription, actual project MIs, live agent/connection lists and actual role triples, then performs one **Incremental** deployment of `infra\lab4.bicep`. It never invokes rehearsal, deploys agents or creates project connections.

Apply uses a unique ignored project-local `.local` parameter file to avoid Windows JSON argument quoting problems, and removes its own file in `finally`, including after CLI failure. CLI nonzero exit codes become terminating errors containing the original code; a non-`Succeeded` result or drifted canonical foundation output also fails without publishing participant values. ARM deployments are not transactional: a failed deployment can leave **partial policy/access changes**; this hook does not roll them back or delete anything. Re-read state before a separately approved retry.

Default `Preserve` sets Bicep `manageProjectIdentityRoles = false` and verifies the four required upstream MI role triples per project, regardless of assignment names. For an explicitly reviewed existing foundation with **none** of those triples, `-ProjectIdentityRoles Manage` sets that parameter true and requires the receipt and live inventory to prove their absence before canonical creation. Partial/mixed grants are rejected for explicit remediation rather than duplicate assignment creation. Fresh rehearsal explicitly enables that same canonical MI role implementation.

The canonical deployment outputs, not supplied/precomputed policy IDs, are flattened and validated to produce `$prepared`. Successful Apply returns `ExistingFoundationsLayerAppliedNotParticipantAccepted`. If an agent/connection appears between preflight and deployment, there is no cross-service atomic lock; preserve exclusive organizer ownership of the assigned projects and complete acceptance before release.

## Fresh standalone rehearsal: future approved commands only

This is the independent **fresh foundation bootstrap**, not a second participant deployment pipeline. It invokes `infra\lab4.bicep` itself; afterward use **Report**, never Apply a second time.

Every model choice below is explicit. Use the organizer's compatible model deployment settings. Obtain separate approval for target names, public access, participant IDs, model/runtime region compatibility, logging cost/retention, cleanup owner and cleanup date **before running any command that contacts or changes Azure**. The account name must be globally unique. These commands were authored/parsed, not executed.

```powershell
$approvedTenantId = [guid](Read-Host 'Approved tenant ID')
$approvedSubscriptionId = [guid](Read-Host 'Approved subscription ID')
$approvedGroup = Read-Host 'Approved NEW resource group name'
$approvedLocation = Read-Host 'Approved hosted-runtime and model-compatible Azure region'
$rehearsalParameters = @{
    expectedSubscriptionId = [string]$approvedSubscriptionId
    expectedResourceGroupName = $approvedGroup
    location = $approvedLocation
    accountName = Read-Host 'Approved globally unique Foundry account/subdomain name'
    devProjectName = Read-Host 'Approved dev project name'
    testProjectName = Read-Host 'Approved distinct test project name'
    applicationInsightsName = Read-Host 'Approved new Application Insights name'
    workspaceName = Read-Host 'Approved new Log Analytics workspace name'
    modelDeploymentName = Read-Host 'Approved shared model deployment name'
    modelName = Read-Host 'Approved exact model name'
    modelVersion = Read-Host 'Approved exact model version'
    modelFormat = Read-Host 'Approved model format'
    modelSkuName = Read-Host 'Approved model deployment SKU'
    modelCapacity = [int](Read-Host 'Approved positive model deployment capacity')
    participantPrincipalIds = @((Read-Host 'Approved participant object GUIDs, comma-separated') -split ',' |
        ForEach-Object { [string][guid]$_.Trim() })
    participantPrincipalType = Read-Host 'Approved participant type: User or Group'
    logDailyQuotaGb = [int](Read-Host 'Approved positive logging ingestion quota in GB; not a spending cap')
    additionalPlatformHosts = @() # Populate only separately reviewed exact platform hosts.
    tags = @{
        purpose = 'lab4-isolated-rehearsal'
        cleanupOwner = Read-Host 'Approved cleanup owner'
        cleanupDate = Read-Host 'Approved cleanup date'
    }
}
if ((Read-Host 'Only after separate resource/cost/cleanup approval, type APPROVED') -cne 'APPROVED') {
    throw 'No cloud operations authorized.'
}
az login --tenant $approvedTenantId --output none
if ($LASTEXITCODE -ne 0) { throw 'Organizer authentication failed.' }
$contextJson = az account show --subscription $approvedSubscriptionId --output json
if ($LASTEXITCODE -ne 0) { throw 'Assigned subscription is unavailable.' }
$context = ($contextJson -join "`n") | ConvertFrom-Json
if ($context.tenantId -ine [string]$approvedTenantId -or $context.environmentName -cne 'AzureCloud') {
    throw 'Wrong tenant or cloud.'
}
$exists = az group exists --subscription $approvedSubscriptionId --name $approvedGroup --output tsv
if ($LASTEXITCODE -ne 0 -or ($exists -join '').Trim() -cne 'false') {
    throw 'Fresh rehearsal requires a NEW group; do not reuse or delete an existing group.'
}
az group create --subscription $approvedSubscriptionId --name $approvedGroup `
    --location $approvedLocation --output none
if ($LASTEXITCODE -ne 0) { throw 'New approved resource group creation failed.' }

$parameterEnvelope = @{}
foreach ($key in $rehearsalParameters.Keys) { $parameterEnvelope[$key] = @{ value = $rehearsalParameters[$key] } }
$local = Join-Path (Resolve-Path .\labautomation\lab4).Path '.local'
$null = New-Item -ItemType Directory -Path $local -Force
$parameterPath = Join-Path $local "rehearsal-$([guid]::NewGuid().ToString('N')).parameters.json"
$null = New-Item -ItemType File -Path $parameterPath `
    -Value ($parameterEnvelope | ConvertTo-Json -Depth 20)
az deployment group what-if --subscription $approvedSubscriptionId --resource-group $approvedGroup `
    --template-file .\labautomation\lab4\infra\rehearsal.bicep --parameters "@$parameterPath"
if ($LASTEXITCODE -ne 0) { throw 'Deployment preview failed; review the new group and do not continue.' }
if ((Read-Host 'After reviewing that exact preview, type APPLY') -cne 'APPLY') { throw 'Deployment not approved.' }
$deploymentJson = az deployment group create --subscription $approvedSubscriptionId `
    --resource-group $approvedGroup --name lab4-fresh-rehearsal --mode Incremental `
    --template-file .\labautomation\lab4\infra\rehearsal.bicep --parameters "@$parameterPath" --output json
if ($LASTEXITCODE -ne 0) { throw 'Deployment failed; inspect partial resources before any separately approved retry.' }
$deployment = ($deploymentJson -join "`n") | ConvertFrom-Json -AsHashtable -Depth 100
if ($deployment.properties.provisioningState -cne 'Succeeded') { throw 'Deployment did not succeed.' }
$reviewedFoundationOutputs = @{}
foreach ($entry in $deployment.properties.outputs.GetEnumerator()) {
    $reviewedFoundationOutputs[$entry.Key] = $entry.Value.value
}
$prepared = & .\labautomation\lab4\provision-lab4.ps1 -Mode Report `
    -Outputs $reviewedFoundationOutputs -SubscriptionId $approvedSubscriptionId `
    -ResourceGroupName $approvedGroup
Remove-Item -LiteralPath $parameterPath
```

The new-group check deliberately refuses an existing empty group as well as a populated one. Rehearsal creates the foundations and canonical MI grants once; its actual `deployment.properties.outputs` supply all Report inputs, including both policy IDs. A failure/cancellation can leave the group, local parameter review file or partial Azure resources: inventory them and use the separately approved cleanup plan. No automatic cleanup/deletion of Azure resources is provided.

## Access model and identity boundary

No participant receives Owner, User Access Administrator, unconstrained RBAC Administrator, or account-level Contributor from this module.

| Principal | Role | Exact scope / purpose |
|---|---|---|
| Participant | Foundry User (`53ca6127-db72-4b80-b1b0-d745d6d5456d`) | Each assigned project: agent deploy/invoke and evaluation data actions. |
| Participant | Contributor (`b24988ac-6180-42a0-ab88-20f7382dd24c`) | Each assigned project only: project/connection control plane, including creating the manual Insights connection. No authorization writes. Not on the account/group/subscription. |
| Participant | Cognitive Services OpenAI User (`5e0bd9bd-7b93-4f28-af87-19fc36ad61bd`) | Assigned shared account: model invocation/evaluation. This is participant-account isolation, not model-deployment-level isolation. |
| Participant | Reader (`acdd72a7-3385-48ef-bd42-f606fba81ae7`) | Assigned account: inspect model/project/policy destination. |
| Participant | Log Analytics Reader (`73c42c96-874c-492b-b04d-ab87d138a893`) | Assigned Insights component **and** workspace: trace/resource and workspace queries. |
| Participant | Role Based Access Control Administrator (`f58310d9-a9f6-439a-9e8d-f62e7b41a168`), constrained | Assigned Insights component only, with the condition below. |
| Existing project system MI | Foundry User | Assigned account: foundational model/platform access; not the future hosted identity. |
| Existing project system MI | Monitoring Metrics Publisher (`3913510d-42f4-4e42-8a64-420c390055eb`) | Assigned Insights: project-managed-identity telemetry connection. |
| Existing project system MI | Monitoring Reader (`43d0d8ad-25c7-4714-9337-8ba259a9fe05`) and Log Analytics Reader | Insights and workspace respectively: foundational project trace access. |
| Future hosted-agent principal | **No grant here** | Learner discovers the real hosted service principal after first deployment, then grants Monitoring Metrics Publisher on the assigned component. |

The component-scoped delegation uses ARM `conditionVersion: '2.0'`:

- `roleAssignments/write` is allowed only for **Monitoring Metrics Publisher** and **ServicePrincipal** together.
- `roleAssignments/delete` is never authorized through this assignment.
- There is no precreated substitute hosted identity and no general-purpose role-administration grant.
- This condition restricts this role assignment; it is **not** an Azure deny assignment and cannot override permissions granted by another/inherited role.
- The condition cannot prove that a service principal belongs to the intended agent; the learner must verify the discovered object ID and assigned component.

The organizer applying the access template must already be authorized to create the listed scoped role assignments and policies. No identity creation or privilege escalation is automated here. Role propagation, agent remote-build permissions, first-deploy identity creation and the participant-only constrained grant remain acceptance items, not offline guarantees.

## Egress policy contract

Policies are `Microsoft.CognitiveServices/accounts/raiPolicies@2026-09-01`, **not** project children. On a shared account they are separately named `lab4-egress-dev` and `lab4-egress-test` (a reviewed lab-specific prefix is configurable).

| Property | Dev | Test |
|---|---|---|
| `properties.egressPolicy.mode` | `Audit` | `Enforced` |
| `properties.egressPolicy.defaultAction` | `Deny` | `Deny` |
| `properties.mode` | `Blocking` | `Blocking` |

`properties.mode` is the content-filter mode; it is not the dev/test egress switch. Retain the DefaultV2 text content-filter baseline in both environments.

Rules explicitly deny `cheatsheetseries.owasp.org` **first**, then allow exact assigned account service endpoints (including project/model API hosts), the Azure environment's login and Resource Manager hosts, `ai.azure.com`, `cognitiveservices.azure.com`, IMDS `169.254.169.254`, actual Insights ingestion/live-metrics hosts, and `learn.microsoft.com`. IMDS is platform managed-identity traffic, not a participant backend. The account and telemetry host values come from ARM-returned endpoints; no assigned endpoints or telemetry connection strings are exported. No Cosmos/job backend is introduced; workflow response/checkpoint persistence belongs to the hosting platform.

`additionalPlatformHosts` permits reviewed **exact** platform DNS hosts if the selected runtime needs more; it rejects empty names, wildcards, URLs and ports. It is not a workaround for application-deny failures. Inspect actual platform/authentication needs in a later controlled rehearsal rather than widening to `*.azure.com` or `*`. The explicit OWASP deny stays first even if a later allow is misconfigured. Redirect destinations are distinct hosts and are not implicitly approved.

Learner readiness can GET each full policy ID with `?api-version=2026-09-01` and inspect `properties.egressPolicy.mode` / `defaultAction`. Report output is a structural report of supplied values. Apply additionally requires successful canonical layer deployment, but **neither mode** proves participant authorization or policy attachment to a hosted agent. The learner attaches the selected full policy ID in `azure.yaml`; it must not be left as an unexpanded `${RAI_POLICY_ID}`.

## Output / native environment contract

After a future approved foundation deployment, flatten ARM outputs (`name -> value`, not `{type,value}` objects) before calling:

```powershell
$prepared = & .\labautomation\lab4\provision-lab4.ps1 `
    -Outputs $reviewedFoundationOutputs `
    -SubscriptionId $assignedSubscriptionId `
    -ResourceGroupName $assignedResourceGroupName
```

Default Report does not read local azd/Azure state, call Azure or write files. Explicit Apply follows the confirmation/preflight/deployment path above. Both successful paths return one hashtable. `Lab4DevValuesEnv` / `Lab4TestValuesEnv` are newline-delimited quoted non-secret file **contents**, suitable for publishing separately as `dev.values.env` and `test.values.env` for native `azd env set --file`. Do not commit assigned files. No whole organizer `.azure` folder, credentials, connection strings, baseline versions, hosted principals or execution IDs are copied.

| Learner key | Foundation output supplying its value |
|---|---|
| `AZURE_TENANT_ID` | `TenantId` |
| `AZURE_SUBSCRIPTION_ID` | Explicit hook `SubscriptionId` |
| `AZURE_LOCATION` | `Region` |
| `AZURE_RESOURCE_GROUP` | Explicit hook `ResourceGroupName` |
| `AZURE_AI_PROJECT_ID` | `Lab4DevProjectResourceId` / `Lab4TestProjectResourceId` |
| `FOUNDRY_PROJECT_ENDPOINT` | `Lab4DevProjectEndpoint` / `Lab4TestProjectEndpoint` |
| `AZURE_AI_MODEL_DEPLOYMENT_NAME` | `ChatDeploymentName` |
| `AZURE_APPLICATION_INSIGHTS_RESOURCE_ID` | `ApplicationInsightsResourceId` |
| `AZURE_LOG_ANALYTICS_WORKSPACE_RESOURCE_ID` | `LogAnalyticsWorkspaceResourceId` |
| `RAI_POLICY_ID` | `Lab4DevRaiPolicyId` / `Lab4TestRaiPolicyId` |

`FoundryAccountName` is additionally required by the hook for resource-scope validation. Foundation names are not inferred from rehearsal naming rules. The hook returns individual `Lab4Dev/TestProjectEndpoint`, `ProjectResourceId`, `RaiPolicyId`, and intended `AgentName` fields, plus `Lab4TenantId`, `Lab4SubscriptionId`, `Lab4Region`, `Lab4ResourceGroupName`, `Lab4FoundryAccountName`, `Lab4ModelDeploymentName`, `Lab4ApplicationInsightsResourceId`, `Lab4LogAnalyticsWorkspaceResourceId` and `Lab4PreparationStatus`. Report uses `ReportedFromSuppliedOutputsNotLiveVerified`; successful Apply uses `ExistingFoundationsLayerAppliedNotParticipantAccepted`. A declined/WhatIf Apply returns only `NotApplied` and the template plan, without participant values.

Both infrastructure entry points produce the same required flat foundation output names; `Lab4AllowedHosts` is organizer review information and is not included in participant imports. The current bootcamp hook validates public-Azure `account.services.ai.azure.com` project endpoints against the supplied account name; other cloud endpoint conventions require a separately reviewed adaptation.

The accompanying offline learner validation successfully created fresh synthetic native environments, imported **only** the template keys, selected dev/test and resolved the configured destination with `azd ai project show`. The endpoint key is **`FOUNDRY_PROJECT_ENDPOINT`**, not `AZURE_AI_PROJECT_ENDPOINT`. This is local configuration evidence, not Azure resource/authorization acceptance. A clean authenticated participant deployment remains pending.

## Offline validation

From the repository root in PowerShell 7, with an **already installed** Bicep compiler:

```powershell
.\labautomation\lab4\checks\test_infrastructure.ps1
# If the compiler is not on PATH or in the usual Windows Azure CLI bin directory:
.\labautomation\lab4\checks\test_infrastructure.ps1 -BicepPath 'C:\tools\bicep.exe'
```

The check invokes the executable directly with `build --stdout --no-restore`, compiling both entry points and local modules without Azure/registry calls or generated ARM files. It parses the hook/check and README PowerShell blocks, runs synthetic Report cases and function-mocked Apply/preflight/deployment cases, checks WhatIf nonexecution, template/path/parameter mapping, CLI failure propagation and local parameter cleanup, stale/populated/missing-role rejection, existing arbitrary-name MI grant preservation and explicit canonical MI management. It checks policy modes/default deny and delegation, and compares canonical/embedded templates while ignoring generator hashes and dependency-set ordering. **Every Apply test shadows `az` with a local fake; no test dispatches the real CLI.** The runner does not install dependencies, sign in, validate against ARM or prove live authorization.

Related learner export validation is separate: source wheel/sdist packaging and runtime/reference/workflow/export tests can use an existing matching dependency environment read-only with bytecode writes disabled. The observed fresh pinned dependency restore was blocked by a TLS `HandshakeFailure`; do not call it a successful clean restore. Native `azd package` still looks up a subscription's tenant even when packaging, so a synthetic subscription cannot prove native ZIP creation without authentication. Leave that check pending rather than substituting real assigned IDs or claiming a wheel proves native remote-build packaging.

## Review before any future resource change

- Approve the target tenant/subscription/group, participant isolation and cleanup owner; inspect existing agents/connections/assignments before reusing a group.
- Review region and runtime support, model **deployment name, format, model name, exact version, SKU and capacity**. All model choices/capacity in rehearsal are explicit parameters, without defaults. Verify tool use, structured output and judge/evaluation compatibility, not just model existence.
- Review resource inventory: one Foundry account, two project MIs, one shared model deployment, Insights/workspace, two policies and the listed scoped assignments. No hosted agent, substitute hosted MI, project Insights connection, Cosmos or job infrastructure.
- Review prices, logging ingestion/retention, account/model/hosted-compute charges after learners deploy, and cleanup ownership. The workspace daily ingestion quota is a guardrail, **not a hard spending cap**. Do not quote a cost estimate or measured duration without separate review/evidence.
- Use only the separately approved invocation paths above. Default Report and all checks remain offline; Apply requires explicit selection and confirmation. Neither hook mode supplies Azure cleanup commands.
- Rehearse a clean native first deployment as a participant **without inherited broad role administration**; prove identity discovery, allowed publisher/SP grant, rejected other-role/user/delete operations, Project MI connection creation, model invoke/evaluation, trace queries and both policy attachments.
- Compare Learn/OWASP behavior under Audit/Enforced without attributing every HTTP failure to a policy deny. Complete the learner starter/repair/background flow and check other labs were unchanged.
- Decide cleanup of hosted versions, data, model capacity, telemetry retention and only then isolated foundations; respect other labs and any shared components. No automatic deletion is supplied.

No live acceptance, participant-only first-deploy proof, constrained-delegation proof, cost approval or measured timing is claimed.

## Official references

- [RAI policy schema and ordered egress rules (2026-09-01)](https://learn.microsoft.com/azure/templates/microsoft.cognitiveservices/2026-09-01/accounts/raipolicies)
- [Foundry project schema (2025-06-01)](https://learn.microsoft.com/azure/templates/microsoft.cognitiveservices/2025-06-01/accounts/projects)
- [Role assignment schema and conditions](https://learn.microsoft.com/azure/templates/microsoft.authorization/2022-04-01/roleassignments)
- [Authorization action/attribute support for delegation conditions](https://learn.microsoft.com/azure/role-based-access-control/conditions-authorization-actions-attributes)
- [AI built-in role definitions](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/ai-machine-learning)
- [Monitoring built-in role definitions](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/monitor)
- [Bicep `parseUri`](https://learn.microsoft.com/azure/azure-resource-manager/bicep/bicep-functions-string#parseuri)
- [Hosted-agent identity and platform lifecycle](https://learn.microsoft.com/azure/foundry/agents/concepts/hosted-agents)
- [Native Azure CLI resource-group deployment commands](https://learn.microsoft.com/cli/azure/deployment/group)
- [Project connection resource schema](https://learn.microsoft.com/azure/templates/microsoft.cognitiveservices/2025-06-01/accounts/projects/connections)
