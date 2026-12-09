// Lab 4 platform layer for one participant: the infrastructure the lab runs on.
// Participants never deploy this; organizers do, once per participant resource group,
// before the event. Agents are deployed afterwards by provision-lab4.ps1.
targetScope = 'resourceGroup'

@description('Explicit scope confirmation; prevents accidental reuse in another subscription.')
param expectedSubscriptionId string
@description('Explicit scope confirmation; must be the participant resource group.')
param expectedResourceGroupName string
@description('Region that supports hosted agents and the selected models.')
param location string = resourceGroup().location
@description('Globally unique Foundry account (and subdomain) name.')
@minLength(2)
param accountName string
param devProjectName string = 'lab4-dev'
param prodProjectName string = 'lab4-prod'
param applicationInsightsName string
param workspaceName string

@description('Agent model. Name and version must be reviewed against regional availability and quota.')
param chatDeploymentName string = 'bootcamp-chat'
param chatModelName string
param chatModelVersion string
@minValue(1)
param chatCapacity int
@description('Judge model for the release-gate evaluator.')
param judgeDeploymentName string = 'bootcamp-judge'
param judgeModelName string
param judgeModelVersion string
@minValue(1)
param judgeCapacity int
param modelSkuName string = 'GlobalStandard'

@description('Participant Entra object IDs (not client IDs).')
@minLength(1)
param participantPrincipalIds string[]
@allowed(['User', 'Group'])
param participantPrincipalType string = 'User'
@description('Participants need Owner on the group to grant the agent identity its telemetry role in step 4.')
param grantParticipantsOwner bool = true
@minValue(1)
param logDailyQuotaGb int = 1
param tags object = {}

var scopeChecks = [
  toLower(subscription().subscriptionId) == toLower(expectedSubscriptionId)
  toLower(resourceGroup().name) == toLower(expectedResourceGroupName)
  toLower(devProjectName) != toLower(prodProjectName)
  length(filter(participantPrincipalIds, id => length(id) != 36)) == 0
]
var selectedAccount = !contains(scopeChecks, false)
  ? accountName
  : fail('Confirm subscription and group, distinct projects and participant object IDs.')

var azureAiUserRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '53ca6127-db72-4b80-b1b0-d745d6d5456d')
var monitoringMetricsPublisherRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')
var monitoringReaderRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '43d0d8ad-25c7-4714-9337-8ba259a9fe05')
var ownerRoleId = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '8e3af657-a8ff-443c-a75c-2fe8c4bcb635')

// dev deliberately gets no telemetry connection: participants create it in the portal (step 4).
var labProjects = [
  { name: devProjectName, displayName: 'Lab 4 - Deploy it (dev)', createTelemetryConnection: false }
  { name: prodProjectName, displayName: 'Lab 4 - Deploy it (prod)', createTelemetryConnection: true }
]

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: selectedAccount
  location: location
  tags: tags
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    allowProjectManagement: true
    customSubDomainName: selectedAccount
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
  }
}

@batchSize(1)
resource projects 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = [for project in labProjects: {
  parent: account
  name: project.name
  location: location
  tags: tags
  identity: { type: 'SystemAssigned' }
  properties: {
    displayName: project.displayName
    description: 'Lab 4 release loop. The support agent is deployed by provision-lab4.ps1.'
  }
}]

// Deployments on one account are created one after another.
resource chat 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: account
  name: chatDeploymentName
  sku: { name: modelSkuName, capacity: chatCapacity }
  properties: {
    model: { format: 'OpenAI', name: chatModelName, version: chatModelVersion }
    versionUpgradeOption: 'NoAutoUpgrade'
  }
  dependsOn: [projects]
}

resource judge 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: account
  name: judgeDeploymentName
  sku: { name: modelSkuName, capacity: judgeCapacity }
  properties: {
    model: { format: 'OpenAI', name: judgeModelName, version: judgeModelVersion }
    versionUpgradeOption: 'NoAutoUpgrade'
  }
  dependsOn: [chat]
}

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  tags: tags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: logDailyQuotaGb }
    features: { disableLocalAuth: true }
  }
}

resource insights 'Microsoft.Insights/components@2020-02-02' = {
  name: applicationInsightsName
  location: location
  tags: tags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: workspace.id
    DisableLocalAuth: true
  }
}

// The resource provider requires this routing metadata even with project-managed identity.
resource telemetry 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = [for (project, i) in labProjects: if (project.createTelemetryConnection) {
  parent: projects[i]
  name: '${project.name}-telemetry'
  properties: {
    category: 'AppInsights'
    target: insights.id
    #disable-next-line BCP036
    authType: 'ProjectManagedIdentity'
    isSharedToAll: true
    metadata: {
      ApiType: 'Azure'
      ResourceId: insights.id
      ApplicationInsightsConnectionString: insights.properties.ConnectionString
    }
  }
}]

resource projectModelAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for (project, i) in labProjects: {
  name: guid(account.id, projects[i].id, azureAiUserRoleId)
  scope: account
  properties: {
    roleDefinitionId: azureAiUserRoleId
    principalId: projects[i].identity.principalId
    principalType: 'ServicePrincipal'
  }
}]

resource projectTracePublisher 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for (project, i) in labProjects: {
  name: guid(insights.id, projects[i].id, monitoringMetricsPublisherRoleId)
  scope: insights
  properties: {
    roleDefinitionId: monitoringMetricsPublisherRoleId
    principalId: projects[i].identity.principalId
    principalType: 'ServicePrincipal'
  }
}]

resource projectTraceReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for (project, i) in labProjects: {
  name: guid(insights.id, projects[i].id, monitoringReaderRoleId)
  scope: insights
  properties: {
    roleDefinitionId: monitoringReaderRoleId
    principalId: projects[i].identity.principalId
    principalType: 'ServicePrincipal'
  }
}]

resource participantFoundryUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(account.id, principalId, azureAiUserRoleId)
  scope: account
  properties: {
    roleDefinitionId: azureAiUserRoleId
    principalId: principalId
    principalType: participantPrincipalType
  }
}]

resource participantOwner 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: if (grantParticipantsOwner) {
  name: guid(resourceGroup().id, principalId, ownerRoleId)
  properties: {
    roleDefinitionId: ownerRoleId
    principalId: principalId
    principalType: participantPrincipalType
  }
}]

var foundryApi = account.properties.endpoints['AI Foundry API']

output Region string = location
output FoundryAccountName string = account.name
output ChatDeploymentName string = chat.name
output JudgeDeploymentName string = judge.name
output ApplicationInsightsResourceId string = insights.id
output Lab4DevProjectEndpoint string = uri(foundryApi, 'api/projects/${projects[0].name}')
output Lab4DevProjectResourceId string = projects[0].id
output Lab4ProdProjectEndpoint string = uri(foundryApi, 'api/projects/${projects[1].name}')
output Lab4ProdProjectResourceId string = projects[1].id
