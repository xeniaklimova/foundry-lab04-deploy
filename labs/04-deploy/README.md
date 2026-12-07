# Lab 04: Deploy it

> 🧊 **Foundry Bootcamp** · Session 4 of 6 · ⏰ 13:00
>
> **Why:** Deploying an agent ships behavior, not just code. Release it like any other service: new version, evaluation gate, activation, promotion.

A service-desk triage agent is live in **dev** and **prod**. It reads a support
ticket, decides how urgent it is and drafts a reply. A colleague proposes a
change that looks like a security fix. You deploy it as a candidate, let an
evaluation gate judge it, find out why it fails, ship the correct fix instead
and promote it to prod.

### What this lab answers

This lab answers three questions most teams ask when they start deploying
agents. First, how does my code become a running agent? You read the hosted
agent's files in step 3 and deploy your first version in step 6. Second, how
do I ship a change without breaking things? In steps 5 to 10 you deploy a
candidate that users don't reach yet, let a release gate judge it, then
activate and promote the version that passes. And third, how do I see what my
agent is doing? You turn on telemetry in step 4 and use a trace in step 7 to
find out why a change failed.

**You will learn to:** tell the platform layer (provisioned infrastructure)
from the agent layer (your code and `azure.yaml`), deploy a new agent version
without users reaching it, give the agent's own identity the one role it
needs, use evaluations as a release gate, read a trace to find where a failure
comes from, and activate and promote a version that passed.

**Scope:** one supplied agent, azd in the terminal, Foundry portal for
connections, traces and activation. Building the agent, deploying
infrastructure and model capacity are out of scope.

## Prerequisites

- An organizer-provided participant environment. No other lab is required.
- Dashboard values: `ChatDeploymentName` and, for both `Lab4Dev` and
  `Lab4Prod`, `ProjectEndpoint`, `ProjectResourceId`, `AgentName` and
  `BaselineVersion`. The keys in `.env.example` match the dashboard exactly.
- Your participant tenant ID and subscription ID.
- PowerShell **7.2+**, Azure CLI, Azure Developer CLI (`azd`) with the
  `azure.ai.agents` and `azure.ai.evaluations` extensions, and Python **3.11+**
  for the release gate. The exact versions are in `tools.json`. The repository
  dev container (and GitHub Codespaces) installs exactly those versions. No
  Docker: the agent is built remotely.
- Foundry User on the Foundry account and Owner on your resource group.
  Provisioning supplies both. You use Owner once, in step 4.
- Run all commands from `labs/04-deploy` (in the dev container, Codespaces
  or a local clone).
- **Costs:** every deploy runs a remote build; invocations and the two
  evaluation runs use tokens from the shared `bootcamp-chat` and
  `bootcamp-judge` deployments.

Hosted agents and the Foundry extensions are in preview. CLI and portal labels
can change.

### Already provisioned versus what you do

| Provisioned by the platform team (fixed during the event) | You do during the lab |
|---|---|
| Projects `lab4-dev` and `lab4-prod`, sharing the account's `bootcamp-chat` and `bootcamp-judge` deployments | Local azd environments `deploy-it-dev` and `deploy-it-prod` |
| Agents `support-agent-dev` and `support-agent-prod`, version 1, with **traffic pinned to version 1** | Candidate versions, the release gate, activation and promotion |
| Shared Application Insights and Log Analytics workspace | Read your traces |
| Telemetry connection in **prod only** (`lab4-prod-telemetry`) | Create the **dev** connection in the portal |
| Roles for each project's identity | Grant each **agent instance identity** Monitoring Metrics Publisher |

### Set up your environment

**Check your tools first.** In the dev container or Codespaces they are
installed for you; on your own machine this tells you exactly what is missing.
It needs no sign-in:

```powershell
./lab.ps1 -Action Tools
```

Every line must show `[ok]`. A warning that a version differs from the
rehearsed one is fine unless something misbehaves; the warning says which
version to install.

Then sign in with the **same participant account and tenant** for Azure CLI
and azd. In the dev container or Codespaces, use the device-code flow: open the
link it prints in your browser and enter the code.

```powershell
az login --tenant '<participant-tenant-id>' --use-device-code
az account set --subscription '<participant-subscription-id>'
azd auth login --tenant-id '<participant-tenant-id>' --use-device-code
```

Create `.env` only if it does not exist, then open it in your editor:

```powershell
if (-not (Test-Path ./.env)) { Copy-Item ./.env.example ./.env }
code ./.env
```

Paste the dashboard values after each `=`, without quotes, and save. `.env`
is git-ignored and must not be committed. Do not copy
`src/support_agent/.env.example`: that file is only for running the agent
locally.

## Follow-along (40-45 minutes)

Use `--new-session --new-conversation` for every check: a cached session can
keep an earlier version. When you use `--version`, also pass
`--protocol responses`.

### 1. Two layers (2 minutes)

Everything in this lab sits on a platform someone else deployed and owns:
the Foundry account, the projects, the models and their capacity, storage,
monitoring and the roles of each project. That layer is infrastructure as
code ([`foundation.bicep`](../../labautomation/lab4/infra/foundation.bicep))
and does not change during the event.

You own the layer on top: the agent's code and its `azure.yaml`. You change it,
deploy it as a new version and decide whether it may go live.

> **Look at** the Azure portal > your resource group. Find the Foundry
> account, the Application Insights component and the Log Analytics workspace.
> In [`foundation.bicep`](../../labautomation/lab4/infra/foundation.bicep),
> find `labProjects` and `createTelemetryConnection`: dev, unlike prod, gets
> no telemetry connection. You add it in step 4.

### 2. Configure and check dev (3 minutes)

Bind the local environment to the provisioned dev agent:

```powershell
./lab.ps1 -Action Configure -Environment dev
./lab.ps1 -Action Preflight -Environment dev
```

Continue when Preflight shows **`Receiving traffic: version 1, 100%.`** If it
warns about `@latest` instead, open `lab4-dev` > your agent >
**Details > Active version > Edit**, select **Version 1** at 100%, save, and
rerun Preflight. Configure writes the agent name literally into `azure.yaml`;
that local change is expected.

### 3. Walk through the hosted agent (5 minutes)

A hosted agent is your own code, built and run by Foundry. Open its three files:

```powershell
code ./src/support_agent/main.py ./src/support_agent/routing.py ./azure.yaml
```

**Flow:** the server in `main.py` receives a ticket → the model classifies it
and calls `route_support` → the tool applies the rules in plain Python → the
model writes the JSON answer.

> **Look at:**
>
> - `main.py`: `INSTRUCTIONS` (the model's three jobs and its guardrails);
>   `TriageResult` (the required JSON output); `tools=[route_support]`;
>   `ResponsesHostServer`, which serves the agent over the Responses protocol.
> - `routing.py`: `ACCOUNTS` stands in for the CRM; `decide_route` holds the
>   support rules; the `route_support` docstring is the tool description the
>   model reads.
> - `azure.yaml`: `kind: hosted`, `remote_build` (built in Azure, no Docker),
>   `env` and `container.resources`. Every `azd deploy` creates a new version;
>   the traffic pin decides which one users reach.

Call version 1:

```powershell
azd ai agent invoke --protocol responses --new-session --new-conversation `
  'Triage this ticket. {"customer_id": "DEMO-C0317", "day": "Saturday", "title": "Admin sign-in stopped working", "description": "Our admin recovery address was changed without approval and an unknown external administrator was added.", "created_at": "2026-11-07T11:24:00+01:00"}'
```

Expected: `account_compromise`, `urgent` / `realtime` / `escalate_now`, and a
reply that tells the customer to call urgent support now.

### 4. Make the agent visible (7 minutes)

Open `lab4-dev` > your agent > **Traces**. It is empty: the agent works, but
nobody can see what it does. Three different identities are involved:

| Identity | What it is | What it needs here |
|---|---|---|
| You | The person deploying | Rights to deploy and to grant one role |
| The project's managed identity | Belongs to the `lab4-dev` project | Used by the project's Application Insights connection |
| The agent's instance identity | Created when the agent was deployed; belongs to the running code | Monitoring Metrics Publisher on Application Insights |

**Create the connection.** In `lab4-dev`, open **Connected resources**
(under the project's settings or management area) > **New connection** >
**Application Insights**. Select the lab's Application Insights component, authentication **Project
Managed Identity**, name it `lab4-dev-telemetry`, and save. Do not use an API
key.

**Grant the agent's identity its role.** This uses your Owner role on the
resource group:

```powershell
$agentId = (azd ai agent show --output json | ConvertFrom-Json).instance_identity.principal_id
if ($LASTEXITCODE -ne 0 -or -not $agentId) { throw 'Could not resolve the agent instance identity. Rerun Preflight.' }
$resourceGroup = azd env get-value AZURE_RESOURCE_GROUP
$insights = az resource list -g $resourceGroup --resource-type Microsoft.Insights/components --query "[0].id" -o tsv
az role assignment create --assignee-object-id $agentId --assignee-principal-type ServicePrincipal `
    --role "Monitoring Metrics Publisher" --scope $insights
```

The grant applies to the agent, not to one version: later versions of
`support-agent-dev` reuse it. Permissions and traces take a few minutes to
arrive, so call the agent again now and come back to **Traces** after step 6.

> **While you wait:** the agent runs on `bootcamp-chat`, a model deployment
> whose capacity is measured in tokens per minute (TPM) and shared by every
> lab in your environment. When a room runs evaluations at the same moment,
> requests can get HTTP 429 (too many requests). Capacity belongs to the
> platform layer; the agent team sees its effect, not its setting.

### 5. Review change request #57 (3 minutes)

A colleague opens this change:

> **#57: Don't trust the client-supplied day**
>
> *"The `day` field comes from the intake form and customers can type
> anything. Derive the weekday from the server clock instead."*
>
> ```diff
> +from datetime import datetime, timezone
>  ...
> -    is_weekend = day in WEEKEND
> +    # Don't trust the client-supplied day: customers can type anything.
> +    is_weekend = datetime.now(timezone.utc).weekday() >= 5
> ```

Would you approve it? Decide before you read on. Then apply it, either by
editing `src/support_agent/routing.py` yourself or with:

```powershell
./lab.ps1 -Action InjectChange -Change server-clock
```

### 6. Deploy the candidate (3 minutes)

```powershell
azd deploy support-agent --no-prompt
azd ai agent show
```

Record the new version number as `N`. In Foundry, the version list shows `N`,
but **Details > Active version** still shows version 1: users are not
affected. Check both:

```powershell
azd ai agent invoke --version N --protocol responses --new-session --new-conversation `
  'Triage this ticket. {"customer_id": "DEMO-C0726", "day": "Saturday", "title": "Footer clipped in PDF preview", "description": "The footer is cut off after we changed the logo; we need it for an 18:00 print deadline.", "created_at": "2026-11-21T15:08:00+01:00"}'
```

### 7. Run the release gate (6 minutes)

```powershell
./lab.ps1 -Action Evals -Environment dev -Version N
```

The helper creates an evaluation of version `N` against 12 tickets in
`evals/support-cases.jsonl`, waits for it, and runs `gate/gate.py` on the
results. Each ticket is checked four ways:

| Check | How | Passes when |
|---|---|---|
| incident | Code | The agent's `incident` is the expected one |
| route | Code | `priority`, `channel` and `next_action` are the expected route |
| tool | Code | `route_support` ran with the ticket's facts and returned a result |
| reply | `bootcamp-judge` | The reply fits the route and the ticket and gives advice only |

The policy in `gate/release-policy.toml`: every critical case passes, at least
10 of 12 cases pass, at most one over-escalation.

**Expected: BLOCKED.** Six ordinary weekend tickets from Standard customers
fail with *tool returned contact_support for correct input*.

> **Look at** one failing case in Foundry: open the evaluation run, or your
> agent's **Traces**, and find the `route_support` call. The model classified
> the ticket correctly and sent `day: "Saturday"`. The tool ignored it and
> used the server clock: today is a weekday, so every weekend ticket becomes a
> weekday ticket. Critical cases still pass because incidents are checked
> before the day. The concern in #57 was valid; the implementation was not.

### 8. Reject it and ship the correct fix (6 minutes)

Restore version 1's files, then read the replacement change:

```powershell
./lab.ps1 -Action Restore
```

> **#58: Take the day from `created_at`**
>
> *"Same concern as #57. The ticketing system records `created_at`, so
> customers can't change it. Convert it to the customer's time zone, stored in
> the CRM, and use that weekday."* The tool takes `created_at` instead of
> `day`, and the instructions tell the model to pass it.

```powershell
./lab.ps1 -Action InjectChange -Change created-at-day
azd deploy support-agent --no-prompt
azd ai agent show
./lab.ps1 -Action Evals -Environment dev -Version M
```

Use the new version number as `M`. Start the evaluation, then discuss while it
runs: why is `created_at` trustworthy where `day` is not, and why does the
time zone matter? (23:30 on a Sunday in UTC is already Monday in Amsterdam.)

**Expected: PASS, 12 of 12.** Version 1 scores 11: it trusts a ticket whose
`day` field says Tuesday but which was created on a Saturday. Version `M` is
measurably better than what is live.

### 9. Activate version M in dev (3 minutes)

In `lab4-dev`, open your agent > **Details > Active version > Edit**, select
version `M` at 100% and save. Then:

```powershell
./lab.ps1 -Action Preflight -Environment dev
```

Preflight shows **`Receiving traffic: version M, 100%.`** Open **Traces**: your
calls from step 6 onward are there.

### 10. Promote to prod (6 minutes)

Prod runs the same agent, independently. Its telemetry connection was
provisioned by the platform team; you still grant the prod agent's identity.

```powershell
./lab.ps1 -Action Configure -Environment prod
./lab.ps1 -Action Preflight -Environment prod
./lab.ps1 -Action GrantTelemetry -Environment prod
azd deploy support-agent --no-prompt
azd ai agent show
```

Your local files still contain change #58, so prod builds the same source.
Record prod's version as `P` (it need not match dev's `M`), check it with
`azd ai agent invoke --version P ...`, then activate it in `lab4-prod` through
**Details > Active version > Edit**. Run Preflight for prod again to confirm.

Each environment builds the source itself; this is not promotion of an
immutable image. In a pipeline, the same gate would run against `P` before
activation.

### Extra challenge: change request #42

> **#42: Skip the lookup when the form has the plan**
>
> *"The extra tool round-trip is about a third of our latency. The intake
> form now asks customers for their plan (`customer_stated_plan`), so we can
> skip `route_support` for those tickets. Tested three tickets in the
> playground; all looked right."*

```powershell
./lab.ps1 -Action Configure -Environment dev
./lab.ps1 -Action InjectChange -Change skip-lookup
azd deploy support-agent --no-prompt
./lab.ps1 -Action Evals -Environment dev -Version <new version>
```

Expected: BLOCKED, including a critical case. Most answers still look right,
but the tool check fails wherever the customer stated a plan, and the customer
who claims Premium gets real-time weekend support they are not entitled to.
Do not activate it. Run `./lab.ps1 -Action InjectChange -Change created-at-day`
to return to the released code.

## Checkpoints

- Preflight shows traffic pinned to version 1 before your first deploy.
- `lab4-dev` has a `lab4-dev-telemetry` connection, and the agent's instance
  identity has Monitoring Metrics Publisher on Application Insights.
- Candidate `N` (#57) existed without receiving traffic and was BLOCKED.
- You can explain from a trace why #57 failed: correct model, wrong tool.
- Version `M` (#58) passed 12 of 12 and receives 100% of dev traffic.
- Prod receives 100% of traffic on its own version of #58.

## Troubleshooting

| Symptom | Next step |
|---|---|
| `./lab.ps1 -Action Tools` shows `[!!]` | Run the command it prints for that line, then rerun Tools. In the dev container, rebuild it (**Dev Containers: Rebuild Container**). |
| Preflight warns about `@latest` | Pin version 1 in **Details > Active version > Edit**, then rerun Preflight. Never deploy while `@latest` is selected: the deploy would go live. |
| Preflight rejects the agent name or `azure.yaml` | Rerun `./lab.ps1 -Action Configure -Environment <env>`. Always switch environments with the helper, not only `azd env select`. |
| Traces stay empty | Check the `lab4-dev-telemetry` connection (Project Managed Identity) and the agent identity's role. Allow a few minutes, then make a fresh call. Monitor logs showing `Forbidden ... Monitoring Metrics Publisher` mean the grant is missing. |
| `az login` or `azd auth login` hangs or cannot open a browser | Add `--use-device-code` and open the printed link yourself. |
| `role assignment create` fails | Check you are signed in as the participant account on the right subscription; ask the organizer to confirm your Owner role. |
| The evaluation fails with HTTP 429 | The room is sharing model capacity. Wait a minute and rerun the same `Evals` command. |
| `Evals` cannot find a run ID or cannot export rows | Open the run in Foundry. If it completed, export its rows to a file and run `./lab.ps1 -Action Gate -ResultsPath <file>`. |
| The gate says *no judge result* for every case | The judge did not run. Check the run in Foundry; the gate treats a missing judgment as a failure by design. |
| #57 passes the gate | You are rehearsing at the weekend: the server clock says Saturday or Sunday, so the bug does not show. On a weekday it fails. |
| A deploy fails during the remote build | Rerun `azd deploy support-agent --no-prompt`. If it fails again, run `./lab.ps1 -Action Restore`, reapply the change and ask a facilitator. |

## Source and adaptation

All tickets, accounts and companies in this lab are fictional.
