targetScope = 'resourceGroup'

@description('Use a NEW isolated group approved for rehearsal; this template never creates a group.')
param expectedSubscriptionId string
param expectedResourceGroupName string
@description('Reviewed region supporting the selected model and hosted runtime.')
param location string
@description('Globally unique reviewed Foundry account/subdomain name.')
@minLength(2)
param accountName string
param devProjectName string = 'lab4-dev'
param testProjectName string = 'lab4-test'
param applicationInsightsName string
param workspaceName string
@description('Explicitly reviewed existing-model equivalent; there are no model/capacity defaults.')
param modelDeploymentName string
param modelName string
param modelVersion string
param modelFormat string
param modelSkuName string
@minValue(1)
param modelCapacity int
@minLength(1)
param participantPrincipalIds string[]
@allowed(['User', 'Group'])
param participantPrincipalType string = 'User'
@minValue(1)
param logDailyQuotaGb int = 1
param additionalPlatformHosts string[] = []
param tags object = {}

var scopeChecks = [
  toLower(subscription().subscriptionId) == toLower(expectedSubscriptionId)
  toLower(resourceGroup().name) == toLower(expectedResourceGroupName)
  toLower(devProjectName) != toLower(testProjectName)
]
var selectedAccount = !contains(scopeChecks, false) ? accountName : fail('Target the reviewed isolated subscription/resource group and distinct projects.')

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
resource model 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: account
  name: modelDeploymentName
  sku: {
    name: modelSkuName
    capacity: modelCapacity
  }
  properties: {
    model: {
      name: modelName
      version: modelVersion
      format: modelFormat
    }
    versionUpgradeOption: 'NoAutoUpgrade'
  }
  // Avoid concurrent project/model updates on the shared Foundry account.
  dependsOn: [projects]
}
resource projects 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = [for name in [devProjectName, testProjectName]: {
  parent: account
  name: name
  location: location
  tags: tags
  identity: { type: 'SystemAssigned' }
  properties: {
    displayName: name
    description: 'Isolated participant-equivalent Lab 4 project; no agent or Insights connection is precreated.'
  }
}]
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: workspaceName
  location: location
  tags: tags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
    workspaceCapping: { dailyQuotaGb: logDailyQuotaGb }
    features: {
      disableLocalAuth: true
      enableLogAccessUsingOnlyResourcePermissions: true
    }
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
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
    RetentionInDays: 30
    publicNetworkAccessForIngestion: 'Enabled'
    publicNetworkAccessForQuery: 'Enabled'
  }
}

module lab4 'lab4.bicep' = {
  name: 'lab4-preparation'
  params: {
    expectedSubscriptionId: expectedSubscriptionId
    expectedResourceGroupName: expectedResourceGroupName
    accountName: account.name
    devProjectName: devProjectName
    testProjectName: testProjectName
    applicationInsightsName: insights.name
    workspaceName: workspace.name
    modelDeploymentName: model.name
    participantPrincipalIds: participantPrincipalIds
    participantPrincipalType: participantPrincipalType
    manageProjectIdentityRoles: true
    additionalPlatformHosts: additionalPlatformHosts
  }
  dependsOn: [projects]
}

output TenantId string = lab4.outputs.TenantId
output Region string = lab4.outputs.Region
output FoundryAccountName string = lab4.outputs.FoundryAccountName
output ChatDeploymentName string = lab4.outputs.ChatDeploymentName
output ApplicationInsightsResourceId string = lab4.outputs.ApplicationInsightsResourceId
output LogAnalyticsWorkspaceResourceId string = lab4.outputs.LogAnalyticsWorkspaceResourceId
output Lab4DevProjectEndpoint string = lab4.outputs.Lab4DevProjectEndpoint
output Lab4DevProjectResourceId string = lab4.outputs.Lab4DevProjectResourceId
output Lab4DevRaiPolicyId string = lab4.outputs.Lab4DevRaiPolicyId
output Lab4TestProjectEndpoint string = lab4.outputs.Lab4TestProjectEndpoint
output Lab4TestProjectResourceId string = lab4.outputs.Lab4TestProjectResourceId
output Lab4TestRaiPolicyId string = lab4.outputs.Lab4TestRaiPolicyId
output Lab4AllowedHosts array = lab4.outputs.Lab4AllowedHosts
