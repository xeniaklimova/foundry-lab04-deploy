targetScope = 'resourceGroup'

param accountName string
param projectName string
param applicationInsightsName string
param workspaceName string
param participantPrincipalIds string[]
@allowed(['User', 'Group'])
param participantPrincipalType string
param manageProjectIdentityRoles bool

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: accountName
}
resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' existing = {
  parent: account
  name: projectName
}
resource insights 'Microsoft.Insights/components@2020-02-02' existing = {
  name: applicationInsightsName
}
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: workspaceName
}

var foundryUserRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '53ca6127-db72-4b80-b1b0-d745d6d5456d')
var contributorRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'b24988ac-6180-42a0-ab88-20f7382dd24c')
var publisherRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '3913510d-42f4-4e42-8a64-420c390055eb')
var monitoringReaderRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '43d0d8ad-25c7-4714-9337-8ba259a9fe05')
var logReaderRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '73c42c96-874c-492b-b04d-ab87d138a893')

resource projectModelAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (manageProjectIdentityRoles) {
  name: guid(account.id, project.id, foundryUserRole)
  scope: account
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: foundryUserRole
  }
}
resource projectTelemetryAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (manageProjectIdentityRoles) {
  name: guid(insights.id, project.id, publisherRole)
  scope: insights
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: publisherRole
  }
}
resource projectTraceAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (manageProjectIdentityRoles) {
  name: guid(insights.id, project.id, monitoringReaderRole)
  scope: insights
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: monitoringReaderRole
  }
}
resource projectWorkspaceAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (manageProjectIdentityRoles) {
  name: guid(workspace.id, project.id, logReaderRole)
  scope: workspace
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: logReaderRole
  }
}
resource participantProjectData 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(project.id, principalId, foundryUserRole)
  scope: project
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: foundryUserRole
  }
}]
resource participantProjectManagement 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for principalId in participantPrincipalIds: {
  name: guid(project.id, principalId, contributorRole)
  scope: project
  properties: {
    principalId: principalId
    principalType: participantPrincipalType
    roleDefinitionId: contributorRole
  }
}]
