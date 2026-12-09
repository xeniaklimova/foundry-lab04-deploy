// Copy to a .local/ file (git-ignored), fill in the reviewed values, and pass it to deploy-lab4.ps1.
using 'foundation.bicep'

param expectedSubscriptionId = '<subscription-guid>'
param expectedResourceGroupName = '<participant-resource-group>'
param accountName = '<globally-unique-foundry-name>'
param applicationInsightsName = 'appi-lab4'
param workspaceName = 'log-lab4'

// Use the models, versions and capacities your quota review approved.
// The bootcamp uses gpt-5.4-mini for the agent and gpt-5.4-nano as the judge.
param chatModelName = 'gpt-5.4-mini'
param chatModelVersion = '2026-03-17'
param chatCapacity = 80
param judgeModelName = 'gpt-5.4-nano'
param judgeModelVersion = '2026-03-17'
param judgeCapacity = 150

param participantPrincipalIds = [
  '<participant-object-guid>'
]
