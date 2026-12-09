#Requires -Version 7.2
#Requires -Modules Az.Accounts, Az.Resources
<#
.SYNOPSIS
    Organizer entry point: deploys the Lab 4 platform layer for one participant
    resource group, then the version 1 support agents, and prints the dashboard values.
.DESCRIPTION
    1. infra/foundation.bicep: Foundry account, two models, lab4-dev and lab4-prod,
       monitoring, telemetry connection for prod only, and roles.
    2. provision-lab4.ps1: deploys support-agent-dev and support-agent-prod version 1
       with azd and pins their traffic to version 1.
    Requires Az PowerShell signed in to the target subscription (Connect-AzAccount),
    the Bicep CLI, and azd with the azure.ai.agents extension signed in to the same tenant.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SubscriptionId,
    [Parameter(Mandatory)][string]$ResourceGroupName,
    [Parameter(Mandatory)][string]$ParametersFile,
    [string]$DeploymentName = 'lab4-foundation'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$context = Get-AzContext
if (-not $context -or $context.Subscription.Id -ne $SubscriptionId) {
    throw "Sign in with Connect-AzAccount and select subscription $SubscriptionId first."
}
$null = Get-AzResourceGroup -Name $ResourceGroupName -ErrorAction Stop

$previousPath = $env:PATH
$pathModified = $false
if (-not (Get-Command bicep -ErrorAction Ignore)) {
    $azBicepCandidates = @(
        if ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.azure\bin\bicep.exe' }
        if ($HOME) { Join-Path $HOME '.azure/bin/bicep' }
    )
    $azBicep = $azBicepCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ($azBicep) {
        $bicepDir = [IO.Path]::GetDirectoryName($azBicep)
        $env:PATH = "$bicepDir$([IO.Path]::PathSeparator)$env:PATH"
        $pathModified = $true
    } else {
        throw 'Bicep CLI was not found on PATH or in ~/.azure/bin. Install Bicep (https://aka.ms/bicep-install) or run "az bicep install", then rerun deploy-lab4.ps1.'
    }
}

try {
    Write-Host "Deploying the Lab 4 platform layer to '$ResourceGroupName'..."
    $deployment = New-AzResourceGroupDeployment -ResourceGroupName $ResourceGroupName -Name $DeploymentName `
        -TemplateFile (Join-Path $PSScriptRoot 'infra/foundation.bicep') -TemplateParameterFile $ParametersFile
} finally {
    if ($pathModified) { $env:PATH = $previousPath }
}
if ($deployment.ProvisioningState -ne 'Succeeded') { throw "Foundation deployment ended as $($deployment.ProvisioningState)." }

$outputs = @{}
foreach ($entry in $deployment.Outputs.GetEnumerator()) { $outputs[$entry.Key] = $entry.Value.Value }

$agents = & (Join-Path $PSScriptRoot 'provision-lab4.ps1') -Outputs $outputs `
    -SubscriptionId $SubscriptionId -ResourceGroupName $ResourceGroupName
if ($agents -isnot [hashtable]) { throw 'Agent provisioning returned no values.' }

Write-Host "`nParticipant dashboard values (paste into labs/04-deploy/.env):"
"ChatDeploymentName=$($outputs.ChatDeploymentName)"
""
foreach ($prefix in 'Lab4Dev', 'Lab4Prod') {
    foreach ($key in 'ProjectEndpoint', 'ProjectResourceId', 'AgentName', 'BaselineVersion') {
        "$prefix$key=$($agents["$prefix$key"])"
    }
    ""
}
