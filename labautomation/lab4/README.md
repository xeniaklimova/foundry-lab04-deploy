# Lab 4 organizer preparation

This directory is **organizer infrastructure**, not participant tooling. The
participant guide is [`labs/04-deploy/README.md`](../../labs/04-deploy/README.md);
facilitator notes are in [`FACILITATOR.md`](FACILITATOR.md).

The lab separates two layers, and so does this preparation:

| Layer | Who deploys it | What it is |
|---|---|---|
| Platform | Organizer, before the event | `infra/foundation.bicep`: Foundry account, models, `lab4-dev` and `lab4-prod`, monitoring, roles |
| Agent baseline | Organizer, before the event | `provision-lab4.ps1`: `support-agent-dev` and `support-agent-prod` version 1, traffic pinned to version 1 |
| Agent versions 2+ | Participants, during the lab | `azd deploy` from `labs/04-deploy` |

## What the platform layer creates

| Resource | Notes |
|---|---|
| Foundry account (`AIServices`, S0) | Local auth disabled, public network access (a lab environment, not a production setup) |
| Model deployments `bootcamp-chat` and `bootcamp-judge` | Agent model and release-gate judge. Names, versions and capacities are parameters; review them against quota |
| Projects `lab4-dev` and `lab4-prod` | Each with a system-assigned identity |
| Log Analytics workspace and Application Insights | Shared by both projects |
| Connection `lab4-prod-telemetry` | AppInsights with Project Managed Identity. **`lab4-dev` deliberately has none**: participants create it in step 4 |
| Project identity roles | Azure AI User on the account; Monitoring Metrics Publisher and Monitoring Reader on Application Insights |
| Participant roles | Azure AI User on the account; Owner on the resource group (`grantParticipantsOwner`, default true), used to grant the agent's identity its telemetry role |

Agent instance identities do not exist until an agent is deployed, so no
template can grant them a role in advance: participants grant dev in step 4 and
prod in step 9 (`./lab.ps1 -Action GrantTelemetry -Environment prod`).

## What the agent baseline does

`provision-lab4.ps1` copies `agent/` (the provisioning copy of the participant
agent; a check keeps them identical) to a temporary folder, writes the literal
agent name into `azure.yaml`, runs `azd deploy support-agent` for each project
and waits until version 1 is active. It then pins 100% of the agent's traffic to
version 1 with a `PATCH` of the agent endpoint's `version_selector`, so a
participant's first deploy does not go live. The pin is best effort: if it
fails, provisioning warns and the participant's Preflight asks them to pin in
the portal. On a rerun, an existing agent and its traffic selector are never
changed.

## Run it

Prerequisites: PowerShell 7.2+, Az PowerShell (`Az.Accounts`, `Az.Resources`)
signed in to the target subscription, the Bicep CLI, and azd with the
`azure.ai.agents` extension signed in to the same tenant. You need Owner (or
Contributor plus User Access Administrator) on the participant resource group.

```powershell
Connect-AzAccount -Tenant '<tenant-id>' -Subscription '<subscription-id>'
azd auth login --tenant-id '<tenant-id>'
New-Item -ItemType Directory -Force .\labautomation\lab4\.local | Out-Null
Copy-Item .\labautomation\lab4\infra\foundation.example.bicepparam .\labautomation\lab4\.local\participant1.bicepparam
# Edit the copy: scope, names, reviewed models and capacities, participant object IDs.
# Point its "using" line at ../infra/foundation.bicep.
.\labautomation\lab4\deploy-lab4.ps1 -SubscriptionId '<subscription-id>' `
    -ResourceGroupName '<participant-resource-group>' `
    -ParametersFile .\labautomation\lab4\.local\participant1.bicepparam
```

The script prints the values participants paste into `labs/04-deploy/.env`.
Every deploy runs a remote build; models and hosted agents incur charges.
Delete the resource group after the event.

## Maintainer checks

```powershell
.\labautomation\lab4\checks\run-checks.ps1
```

Compiles the Bicep, parses every PowerShell script and runs the offline Python
tests: routing against all 12 cases, the expected gate result of every version
(v1 11/12 PASS, #57 6/12 BLOCKED on weekdays, #58 12/12 PASS, #42 BLOCKED),
that the evaluators, their data mappings and the dataset fit together, that the
README lists every helper action, and that the provisioning copy of the agent
matches the participant agent.
Nothing calls Azure.
