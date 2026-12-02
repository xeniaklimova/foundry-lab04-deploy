targetScope = 'resourceGroup'

@description('Explicit scope confirmation; prevents accidental reuse in another subscription.')
param expectedSubscriptionId string
@description('Explicit scope confirmation; must be the assigned participant foundation group.')
param expectedResourceGroupName string
@minLength(2)
param accountName string
@minLength(2)
param devProjectName string
@minLength(2)
param testProjectName string
@minLength(4)
param applicationInsightsName string
@minLength(4)
param workspaceName string
@minLength(1)
param modelDeploymentName string
@description('Existing participant Entra object IDs, not client/application IDs. No identities are created.')
@minLength(1)
param participantPrincipalIds string[]
@allowed(['User', 'Group'])
param participantPrincipalType string = 'User'
@description('False preserves independently verified upstream project-MI grants. True creates the canonical grants for fresh foundations.')
param manageProjectIdentityRoles bool = false
@description('Prefix reserved to this lab on the shared account. Other lab policies are untouched.')
@minLength(1)
param policyNamePrefix string = 'lab4-egress'
@description('Reviewed exact additional platform DNS hosts, if required by the selected runtime. No URLs/wildcards.')
param additionalPlatformHosts string[] = []

var scopeChecks = [
  toLower(subscription().subscriptionId) == toLower(expectedSubscriptionId)
  toLower(resourceGroup().name) == toLower(expectedResourceGroupName)
  toLower(devProjectName) != toLower(testProjectName)
  length(union(participantPrincipalIds, [])) == length(participantPrincipalIds)
  length(filter(participantPrincipalIds, id => length(id) != 36)) == 0
  length(filter(additionalPlatformHosts, host => empty(host) || contains(host, '*') || contains(host, '/') || contains(host, ':') || contains(host, ' '))) == 0
]
var scopeMatches = !contains(scopeChecks, false)
var selectedAccount = scopeMatches ? accountName : fail('Confirm subscription/group, distinct projects, unique principal object IDs and exact platform host names.')

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: selectedAccount
}
resource model 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' existing = {
  parent: account
  name: modelDeploymentName
}
resource insights 'Microsoft.Insights/components@2020-02-02' existing = {
  name: scopeMatches ? applicationInsightsName : fail('Insights target requires the confirmed participant scope.')
}
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: scopeMatches ? workspaceName : fail('Workspace target requires the confirmed participant scope.')
}
resource projects 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' existing = [for name in [devProjectName, testProjectName]: {
  parent: account
  name: name
}]

// Only service-returned endpoints (not participant URLs) are parsed into automatic rules.
var accountApiEndpoint = account.properties.endpoints['AI Foundry API']
var projectEndpoints = map([devProjectName, testProjectName], name => uri(accountApiEndpoint, 'api/projects/${name}'))
var telemetryParts = split(insights.properties.ConnectionString, ';')
var ingestionParts = filter(telemetryParts, part => startsWith(part, 'IngestionEndpoint=https://'))
var liveParts = filter(telemetryParts, part => startsWith(part, 'LiveEndpoint=https://'))
var telemetryHosts = map(concat(ingestionParts, liveParts), part => toLower(parseUri(split(part, '=')[1]).host))
var foundationChecks = [
  toLower(insights.properties.WorkspaceResourceId) == toLower(workspace.id)
  length(ingestionParts) == 1
  !empty(model.properties.model.name)
  !empty(model.properties.model.version)
  !empty(projects[0].identity.principalId)
  !empty(projects[1].identity.principalId)
]
var foundationMatches = !contains(foundationChecks, false)
var allowedHosts = foundationMatches ? union(
  map(filter(items(account.properties.endpoints), endpoint => startsWith(endpoint.value, 'https://')), endpoint => toLower(parseUri(endpoint.value).host)),
  [
    toLower(parseUri(environment().authentication.loginEndpoint).host)
    toLower(parseUri(environment().resourceManager).host)
    'ai.azure.com'
    'cognitiveservices.azure.com'
    '169.254.169.254'
    'learn.microsoft.com'
  ],
  telemetryHosts,
  map(additionalPlatformHosts, host => toLower(host))
) : fail('Require the assigned workspace-backed Insights, explicit ingestion endpoint, existing versioned model and system-assigned project identities.')
var environments = [
  { name: 'dev', mode: 'Audit' }
  { name: 'test', mode: 'Enforced' }
]
var contentFilters = concat(
  flatten(map(['Prompt', 'Completion'], source => map(['Hate', 'Sexual', 'Violence', 'Selfharm'], category => {
    name: category
    severityThreshold: 'Medium'
    blocking: true
    enabled: true
    source: source
  }))),
  [
    { name: 'Jailbreak', blocking: true, enabled: true, source: 'Prompt' }
    { name: 'Protected Material Text', blocking: true, enabled: true, source: 'Completion' }
    { name: 'Protected Material Code', blocking: true, enabled: true, source: 'Completion' }
  ]
)

resource policies 'Microsoft.CognitiveServices/accounts/raiPolicies@2026-09-01' = [for item in environments: {
  parent: account
  name: '${policyNamePrefix}-${item.name}'
  properties: {
    basePolicyName: 'Microsoft.DefaultV2'
    mode: 'Blocking'
    contentFilters: contentFilters
    egressPolicy: {
      defaultAction: 'Deny'
      mode: item.mode
      description: 'Lab 4 ${item.name}: exact assigned endpoints and Learn; OWASP reference explicitly denied.'
      rules: concat([
        {
          name: 'deny-owasp-reference'
          ruleType: 'Fqdn'
          match: { host: 'cheatsheetseries.owasp.org' }
          action: { actionType: 'Deny' }
        }
      ], map(allowedHosts, host => {
        name: 'allow-${uniqueString(host)}'
        ruleType: 'Fqdn'
        match: { host: host }
        action: { actionType: 'Allow' }
      }))
    }
  }
}]

module projectAccess 'project-access.bicep' = [for (name, i) in [devProjectName, testProjectName]: {
  name: 'lab4-access-${i}'
  params: {
    accountName: account.name
    projectName: name
    applicationInsightsName: insights.name
    workspaceName: workspace.name
    participantPrincipalIds: participantPrincipalIds
    participantPrincipalType: participantPrincipalType
    manageProjectIdentityRoles: manageProjectIdentityRoles
  }
}]

var openAIUserRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd')
var readerRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'acdd72a7-3385-48ef-bd42-f606fba81ae7')
var logReaderRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '73c42c96-874c-492b-b04d-ab87d138a893')
var delegationRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'f58310d9-a9f6-439a-9e8d-f62e7b41a168')

resource participantModelAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(account.id, principalId, openAIUserRole)
  scope: account
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: openAIUserRole
  }
}]
resource participantAccountReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(account.id, principalId, readerRole)
  scope: account
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: readerRole
  }
}]
resource participantInsightsReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(insights.id, principalId, logReaderRole)
  scope: insights
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: logReaderRole
  }
}]
resource participantWorkspaceReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(workspace.id, principalId, logReaderRole)
  scope: workspace
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: logReaderRole
  }
}]
resource participantTelemetryDelegation 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(insights.id, principalId, delegationRole)
  scope: insights
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: delegationRole
    description: 'Add only Monitoring Metrics Publisher for service principals on this component. No deletion.'
    conditionVersion: '2.0'
    condition: '''
(
  !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
  OR
  (
    @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {3913510d-42f4-4e42-8a64-420c390055eb}
    AND
    @Request[Microsoft.Authorization/roleAssignments:PrincipalType] ForAnyOfAnyValues:StringEqualsIgnoreCase {'ServicePrincipal'}
  )
)
AND
(
  !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
)
'''
  }
}]

output TenantId string = tenant().tenantId
output Region string = account.location
output FoundryAccountName string = account.name
output ChatDeploymentName string = model.name
output ApplicationInsightsResourceId string = insights.id
output LogAnalyticsWorkspaceResourceId string = workspace.id
output Lab4DevProjectEndpoint string = projectEndpoints[0]
output Lab4DevProjectResourceId string = projects[0].id
output Lab4DevRaiPolicyId string = policies[0].id
output Lab4TestProjectEndpoint string = projectEndpoints[1]
output Lab4TestProjectResourceId string = projects[1].id
output Lab4TestRaiPolicyId string = policies[1].id
output Lab4AllowedHosts array = allowedHosts
