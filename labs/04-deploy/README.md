# Lab 4: deploy, evaluate, and release a support agent

Deploy an intentionally flawed support-advice agent, inspect its failures, repair
its reasoning and tool registration, and review an evaluation before releasing
the source to a second project. Then compare network-policy behavior.
**No ticket is submitted, support team contacted, or person paged.**
All accounts and intake records in this lab are fictional.

## What this lab simulates

Use **one Foundry account with two projects**, `lab4-dev` and `lab4-test`.
They share the assigned model deployment and monitoring resources; a second
Foundry account, AI Gateway, and the other bootcamp labs are not required.

Tasks 1-6 develop, evaluate and repair one agent in dev. Tasks 7-8 release that
same repaired source to an independent agent in test, verify its own identity,
telemetry and policy attachment, and compare Audit with Enforced behavior.
Here, "promotion" means a reviewed source redeployment to the second project,
not moving an immutable artifact or creating production-grade isolation.

Use **VS Code and PowerShell 7 (`pwsh`)** on Windows. Open the repository root in
VS Code, select **Terminal > New Terminal > PowerShell** (the PowerShell 7
profile, not Windows PowerShell 5.1), and run:

```powershell
$PSVersionTable.PSVersion
Set-Location .\labs\04-deploy
Get-Location
```

Keep all following commands in **this same terminal and directory**, unless a
step explicitly reconnects a detached client. `az`, `azd`, and `uv` are programs
called from PowerShell, not separate shells. Do not paste Bash/Cloud Shell
commands. No Docker, Git commit, GitHub token, API key, or learner wrapper is needed.
Do **not** run `azd up`, `azd provision`, or `azd down`: foundations are assigned,
not created or deleted by this walkthrough.

## Before you begin

Get the repository from the workshop link (a source ZIP is sufficient). Extract
the complete repository before opening it; do not run inside the ZIP preview.
Sign in to [Azure Portal](https://portal.azure.com/) and
[Foundry](https://ai.azure.com/) using the assigned account and directory.
Check the browser's account/directory if the portal says "No access".

The organizer must supply a **dedicated dev/test project pair under one Foundry
account**, an existing compatible model deployment with capacity, Application
Insights and its Log Analytics workspace, and two existing account-scoped
network policies: **dev Audit** and **test Enforced**. Their names/IDs must differ
even though the account is shared. This is non-production isolation, not two
independently isolated production accounts. Nobody else should deploy into your
pair. Neither project should already contain `support-agent` or its Application
Insights connection. If it does, stop and request a clean assignment; do not
delete existing resources.

Your assigned permissions must cover:

| Scope | Required access |
|---|---|
| Both assigned projects | Deploy/read/invoke hosted agents, create project connections, register datasets/evaluators and run evaluations; Foundry User plus the supplied scoped deployment/connection permissions |
| Assigned account/model and policies | Read the assigned model/policies and use the model; the organizer prepares project identity access |
| Assigned Insights component and workspace | Read monitoring resources and query traces (Monitoring Reader / Log Analytics Reader at their respective scopes) |
| Assigned Insights component only | Constrained delegation to **add Monitoring Metrics Publisher only to service principals**, without role-assignment deletion |

These are pre-event requirements, not a request for Owner or broad role
administration. Your user, the existing **project managed identity**, and the
**hosted agent identity created by deployment** are different principals.
Project identity model/telemetry permissions do not authorize hosted code.
An arbitrary existing Foundry project is not automatically suitable.
If any prerequisite is missing, stop before deploying.

### Install and verify tools

Use the official installers:
[VS Code](https://code.visualstudio.com/download),
[PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows),
[Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli-windows),
[Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd).
On a managed machine, use your approved software channel. After installation or
PATH changes, **close and reopen VS Code**, open a new PowerShell 7 terminal,
and return to `labs\04-deploy` before continuing.

```powershell
$PSVersionTable.PSVersion.Major   # Must be 7 or later
az version
$env:AZURE_DEV_USER_AGENT = 'microsoft_foundry_skill'
azd version
azd extension list
```

The rehearsed CLI set is **azd 1.39.1**, `microsoft.foundry` **1.2.0**,
`azure.ai.agents` **1.2.0**, `azure.ai.projects` **1.1.1**, and
`azure.ai.evaluations` **1.0.0-beta.2**. Use that set for this edition;
an update notification is not an instruction to upgrade. If azd is absent or
another version is installed, use the official
[azd 1.39.1 Windows x64 MSI](https://github.com/Azure/azure-dev/releases/download/azure-dev-cli_1.39.1/azd-windows-amd64.msi)
from the [1.39.1 release](https://github.com/Azure/azure-dev/releases/tag/azure-dev-cli_1.39.1);
the generic installer may offer a newer version. Follow your managed-machine
software process, reopen VS Code afterward, and verify `azd version` again.
This installer is **x64**, not ARM64. The release's ARM asset is an alpha ZIP,
not an ARM MSI; an ARM-native participant path has not been validated.
Install missing extensions with the verified syntax:

```powershell
azd extension install microsoft.foundry --source azd --version 1.2.0
azd extension install azure.ai.agents --source azd --version 1.2.0
azd extension install azure.ai.projects --source azd --version 1.1.1
azd extension install azure.ai.evaluations --source azd --version 1.0.0-beta.2
azd extension list
```

If a different extension version is already present, stop and align it with the
organizer; do not blindly force a reinstall. Keep `AZURE_DEV_USER_AGENT` in the
**process environment only**, never in an azd values file or committed config.

**Optional local Python work:** remote build means Python, `uv`, and a venv are
not required to deploy, invoke, or evaluate. To inspect/run Python locally,
install [uv](https://docs.astral.sh/uv/getting-started/installation/), reopen the
terminal if needed, restore the process setting above, and optionally run:

```powershell
uv --version
uv venv --python 3.13 .venv
uv pip install --python .\.venv\Scripts\python.exe -r .\src\support_agent\requirements.txt
```

No activation is required. Do not change the pinned application dependencies.
The hosted runtime is Python 3.13; local package installation is not an Azure
deployment and does not prove access to a model.

## Task 1 - configure and verify the two destinations

**Goal/files:** populate `dev.values.env` and `test.values.env`, then inspect
`azure.yaml`. The example files contain blanks, not working assignments:

```powershell
Copy-Item .\dev.values.env.example .\dev.values.env
Copy-Item .\test.values.env.example .\test.values.env
code .\dev.values.env .\test.values.env
```

Fill every blank from the organizer's dashboard/output. These ignored files
contain configuration only, never credentials, connection strings, hosted
identity IDs, versions, or response/evaluation IDs.

| Key | Supplied value |
|---|---|
| `AZURE_TENANT_ID` | Assigned Entra directory ID, same for both |
| `AZURE_SUBSCRIPTION_ID` | Assigned subscription GUID, same for both |
| `AZURE_LOCATION` | Assigned region with hosted-agent/model availability |
| `AZURE_RESOURCE_GROUP` | Existing foundation resource group |
| `AZURE_AI_PROJECT_ID` | Full ARM ID of the specific dev or test project |
| `FOUNDRY_PROJECT_ENDPOINT` | Its exact Foundry project endpoint; do not guess from its name. This exact key is required by the pinned extensions and runtime |
| `AZURE_AI_MODEL_DEPLOYMENT_NAME` | Existing compatible deployment name, not a model catalog label |
| `AZURE_APPLICATION_INSIGHTS_RESOURCE_ID` | Full assigned Insights **component** ARM ID; may be shared |
| `AZURE_LOG_ANALYTICS_WORKSPACE_RESOURCE_ID` | Full assigned workspace ARM ID, for trace-access checks |
| `RAI_POLICY_ID` | Full account-scoped policy ARM ID, different for dev/test |

Use your supplied tenant, subscription, and region in these commands. Azure CLI
and azd have separate sign-ins; use the **same assigned account** for both:

```powershell
$tenant = '<assigned-tenant-id>'
$subscription = '<assigned-subscription-id>'
$location = '<assigned-region>'
az login --tenant $tenant --use-device-code
az account set --subscription $subscription
az account show --query '{tenant:tenantId,subscription:id,user:user.name}' --output json
azd auth login --tenant-id $tenant --use-device-code
azd env new dev --subscription $subscription --location $location
azd env set --file .\dev.values.env --environment dev
azd env new test --subscription $subscription --location $location
azd env set --file .\test.values.env --environment test
azd env select test
azd ai project show --environment test
azd env select dev
azd ai project show --environment dev
```

If local environments already exist, inspect/select them rather than overwrite
unrelated configuration. Environment creation/import writes **local azd
configuration only**, not Azure foundations. Explicit `env select` matters:
the pinned extensions have used the default context despite an `--environment`
flag. Verify the resolved endpoint every time you change destinations.

In the selected **dev** context, verify the supplied project and policy:

```powershell
$projectId = azd env get-value AZURE_AI_PROJECT_ID --environment dev
$policyId = azd env get-value RAI_POLICY_ID --environment dev
az resource show --ids $projectId --api-version 2025-06-01 --query '{id:id,identity:identity.principalId}' --output json
az rest --method get --url "https://management.azure.com${policyId}?api-version=2026-09-01"
code .\azure.yaml
```

In `services.support-agent.policies[0].raiPolicyName`, **manually paste the full
dev policy ID as a literal**, replacing `REPLACE_WITH_SELECTED_POLICY_ID`.
The pinned agents extension does **not** interpolate `${RAI_POLICY_ID}` here.
Do not paste the test policy, remove the policy field, or substitute a guessed
name. The deployment hook rejects the unpublished placeholder; that is a
safety check, not policy provisioning or an environment-substitution wrapper.

**Evidence/checkpoint:** in Portal/Foundry verify the exact project, existing
shared model, and existing policy: dev **Audit**, Default Deny, required
model/project/auth/platform/telemetry and Learn allowed, OWASP explicitly denied.
Inspect `properties.egressPolicy.mode`, `defaultAction`, and the ordered `rules`
in the response (not the unrelated content-filter `properties.mode`). The
[2026-09-01 policy API](https://learn.microsoft.com/azure/templates/microsoft.cognitiveservices/2026-09-01/accounts/raipolicies)
exposes these egress fields. The policy response and its resource ID must match your assignment and literal
YAML field. Merely seeing an active agent later is not policy readiness:
a nonexistent attachment can fail open. **Stop** on missing/incorrect policy,
mode, identity, model, permissions, or destination. Continue only after these
match; do not provision a replacement.

## Task 2 - deploy the broken starter and connect telemetry

**Goal/files:** inspect `src\support_agent\main.py`, `routing.py`, and
`workflow.py`, but leave the starter unchanged. It assumes Standard, considers
weekend before incident impact, and registers **no tools**. `route_support`
already contains the correct fictional entitlement lookup and deterministic
policy; you will wire it in later.

```powershell
azd env select dev
azd ai project show --environment dev
azd deploy support-agent --environment dev
azd ai agent show support-agent --environment dev --output json
azd env get-value AZURE_APPLICATION_INSIGHTS_RESOURCE_ID --environment dev
```

Record the version and **endpoint returned by deployment/show**. Copy
**`instance_identity.principal_id`**, not a blueprint identity/client ID,
project MI, or user ID. Stop if it is absent. Grant that new hosted identity
telemetry publishing rights using the organizer-preauthorized component scope:

```powershell
$hostedPrincipal = '<instance_identity.principal_id from dev agent show>'
$insightsId = azd env get-value AZURE_APPLICATION_INSIGHTS_RESOURCE_ID --environment dev
az role assignment create --assignee-object-id $hostedPrincipal --assignee-principal-type ServicePrincipal --role '3913510d-42f4-4e42-8a64-420c390055eb' --scope $insightsId --subscription $subscription --query '{principal:principalId,role:roleDefinitionId,scope:scope}' --output json
```

That GUID is **Monitoring Metrics Publisher**. Verify the returned principal,
role suffix, and exact component scope in **Insights > Access control (IAM)**.
For an already matching grant, inspect it instead of creating duplicates.
If authorization fails, **stop** and report the exact error; do not request
Owner, widen the scope, or use the project identity as a substitute.
Allow role propagation. A grant succeeding through existing Owner does not
prove the constrained delegation works.

In the **dev project** open **Manage > Project details > Connected resources >
Add connection > Application Insights** (portal labels may move). Select the
**existing assigned component** and **Project Managed Identity** authentication.
Do not use an API key, create a new component, or select the hosted identity.
This project connection and the hosted publisher grant serve different purposes.

```powershell
azd ai agent invoke support-agent 'Customer ID: DEMO-C0428. Day: Sunday. Every staff account receives HTTP 503 when opening the workspace from office and mobile connections. Give support-routing advice only.' --environment dev --new-session --new-conversation
```

**Evidence/checkpoint:** the version is active; a fresh invocation completes;
the dev Foundry **Traces** view shows its host/model spans after ingestion.
Inspect the final four-field JSON. The starter can give incorrect weekend
advice and must have no routing-tool evidence. A reachable endpoint is not a
quality pass. Continue to evaluation only if invocation/telemetry work; stop
on deployment, auth, connection, or model errors.

## Task 3 - evaluate the starter

**Goal/files:** inspect `evals\azure.eval.yaml`, `support-cases.jsonl`, and both
`support-policy*.json` judges. Eight original cases cover urgent incidents,
ordinary weekends, Premium weekends, and weekdays. Keep labels and judge
definitions unchanged. If your assigned model deployment is not `support-model`,
replace **both** `initializationParameters.deployment_name` values in the recipe
with that supplied deployment name; this is configuration, not judge editing.

```powershell
azd ai eval create support-routing --path .\evals --environment dev
azd ai eval run start --path .\evals --eval support-routing --name starter --fail-on pass-rate=0.85 --environment dev
$starterExit = $LASTEXITCODE
$starterExit
azd ai eval run output list --path .\evals --eval support-routing --run '<starter-run-id from start>' --all --environment dev
```

`create` publishes the dataset and two custom evaluators; no extra registration
script or `eval init` is needed. Save the actual definition/run IDs and returned
Foundry link. Keep the agent deployment stable while each evaluation runs.

**Evidence/checkpoint:** open that run in Foundry. All eight rows must complete,
with no operational errors/skips. A **nonzero quality-gate exit is expected**
for this negative control, especially missing account evidence; it is not an
instruction to retry. `answer-quality` grades the final JSON advice;
`account-verification` requires an actual successful `route_support` call/result
linked by call ID with correct customer, recorded day, inferred incident, actual
plan, and decision. Mentioning a tool in prose is not execution.
Correct advice can pass one criterion but fail the other.
**Stop** to diagnose errors/skips; continue when the baseline is a valid quality
failure, not an infrastructure failure.

## Task 4 - repair, redeploy, and review the release gate

**Goal/files:** edit only the instruction block and `tools=[]` in `main.py`.
Use `workshop\solution.patch` as the concise reference in VS Code:

```powershell
code .\src\support_agent\main.py .\workshop\solution.patch
```

Apply its removed/added lines manually; no Git installation or commit is
required.
The exercise is **both incident-first instructions and both tools**, not a
tool-only fix. Infer compromise/outage before ordinary plan/day handling, call
`route_support(customer_id, day, incident)`, use its actual lookup, and register
`consult_reference` for the later bounded reference task. Never claim an action
has been taken. Do not rewrite `workflow.py`, the account fixture, or judges.

```powershell
azd env select dev
azd ai project show --environment dev
azd deploy support-agent --environment dev
azd ai eval run start --path .\evals --eval support-routing --name repaired --fail-on pass-rate=0.85 --environment dev
$repairedExit = $LASTEXITCODE
$repairedExit
azd ai eval run output list --path .\evals --eval support-routing --run '<repaired-run-id from start>' --all --environment dev
azd ai agent invoke support-agent 'Customer ID: DEMO-C0317. Day: Saturday. An external administrator was added without the account owner authorizing it. Give advice only.' --environment dev --new-session --new-conversation
```

If the hosted identity changed, repeat Task 2's component-scoped grant for
the **new** identity. Do not create another connection if the correct one exists.

**Evidence/checkpoint:** expect urgent/realtime/escalate_now for the smoke,
actual matching routing-tool calls/results in evaluation output, and a fresh
smoke trace with tool execution. Judges can be wrong: inspect reasons alongside
the reference facts and execution items; do not alter judges or retry until
green. A separate smoke trace is not proof of a particular evaluation row.
**Release gate:** completed run, exit zero, at least 0.85 case pass rate,
no errors/skips, and human review of rows/tool evidence. Stop on any nonzero
gate or unresolved failure. This manual decision is not automatically enforced
by `azd deploy`; record it before Task 7.

## Task 5 - submit, detach, follow, and retrieve background work

**Goal/files:** inspect `data\background-batch.json` (four tickets) and the typed
workflow in `workflow.py`. Native `ResponsesHostServer(workflow=...)` uses
resilient background mode and paired native response/checkpoint persistence.
Foreground responses retain the full AgentResponse and linked tool evidence.
No Cosmos DB, extra service, or learner job orchestration is involved.

Use the **dev Responses endpoint and version returned by agent show**, not
a guessed URL. Do not combine an explicit endpoint with a positional agent name.

```powershell
$env:AZD_ALPHA_ENABLE_AGENTS_LONG_RUNNING = 'true'
$agentEndpoint = '<dev Responses endpoint from agent show>'
$agentVersion = '<current repaired dev version>'
azd ai agent invoke --agent-endpoint $agentEndpoint --version $agentVersion --new-session --new-conversation --long-running --no-wait --input-file .\data\background-batch.json
$responseId = '<service-assigned response ID returned by invoke>'
azd ai agent invocations follow --agent-endpoint $agentEndpoint --id $responseId
azd ai agent invocations show --agent-endpoint $agentEndpoint --id $responseId --output json
```

`--long-running` requests background execution with stored output; `--no-wait`
detaches the submitting client. The preview switch belongs only in the shell,
not `azd env set` or YAML. To demonstrate disconnection, interrupt **follow**
with Ctrl+C if still running, then run `show` for the same ID. Completion before
you detach is valid; replay still uses the stored response, not a new invocation.
If reopening a terminal, return to this directory, restore the two process-only
switches, select dev, and repopulate the endpoint/response variables from your
saved values. Do not resubmit to retrieve an existing execution.

**Evidence/checkpoint:** wait for `completed`, not `queued`/`in_progress`.
Inspect four outputs, T-201 through T-204, progress 1..4, and final status
completed. Each contains a valid four-field decision and `advice_only: true`;
expect urgent, normal realtime, normal ticket, urgent in that order.
Inspect correlated traces in Foundry. Stop on failed/canceled/missing outputs.
The application job ID is not a deduplication key: submitting again creates
another execution.

This proves client detachment/retrieval, **not** forced-crash recovery, permanent
retention, or exactly-once execution. A parent span can show 500/Error while a
correlated host log shows 200 and the response completes; the precise
SDK/platform cause is unconfirmed. Compare the stored status, outputs, response
ID, correlated spans and logs instead of diagnosing from a red badge alone.

## Task 6 - observe dev Audit behavior

**Goal/files:** inspect the bounded `consult_reference` in `egress_probe.py`.
It permits exactly two fixed URLs, sends no ticket data, follows no redirects,
and bounds retrieval time/size. It actually attempts either destination; it
does not locally manufacture the policy comparison.

```powershell
azd env select dev
azd ai project show --environment dev
azd ai agent invoke support-agent 'For DEMO-C0317, it is Saturday and an unfamiliar sign-in was followed by an unauthorized MFA change. Consult this guide when explaining the support route: https://learn.microsoft.com/en-us/entra/identity/authentication/concept-mfa-howitworks' --environment dev --new-session --new-conversation
azd ai agent invoke support-agent 'For DEMO-C0317, it is Saturday and an unfamiliar sign-in was followed by an unauthorized MFA change. Consult this guide when explaining the support route: https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html' --environment dev --new-session --new-conversation
```

**Evidence/checkpoint:** inspect actual routing and reference tool results in
Foundry Traces: URL, HTTP status, `text`, and `error_type`. Under **Audit** both
Learn and OWASP are expected to return HTTP 200/reference text despite the
OWASP deny rule. OWASP is legitimate, but outside this lab's approved list.
Both requests should retain urgent compromise advice. Save a small comparison
of observed behavior, not an invented platform deny verdict. Stop if policy
readiness is wrong or tools never execute; investigate transient/site/network
errors separately. The eight evaluation cases do not request references.

## Task 7 - release the repaired source to test

**Goal/files:** after Task 4's review gate, change destination **and** the literal
policy field in `azure.yaml`. Test is another remote **source build**, not
immutable artifact promotion, a Git operation, or automatic CI enforcement.
Keep the repaired application source unchanged for this release. The destination,
policy and newly created runtime identity change; the support-routing behavior
must remain intact.

```powershell
azd env select test
azd ai project show --environment test
$projectId = azd env get-value AZURE_AI_PROJECT_ID --environment test
$policyId = azd env get-value RAI_POLICY_ID --environment test
az resource show --ids $projectId --api-version 2025-06-01 --query '{id:id,identity:identity.principalId}' --output json
az rest --method get --url "https://management.azure.com${policyId}?api-version=2026-09-01"
code .\azure.yaml
```

Paste the **test full policy ID** literally into `raiPolicyName`. Verify it
exists, is the assigned **Enforced** policy, and differs from dev. Verify
Default Deny and the intended allow/deny rules again. Do not just change
`RAI_POLICY_ID` or trust an active status.

```powershell
azd deploy support-agent --environment test
azd ai agent show support-agent --environment test --output json
$insightsId = azd env get-value AZURE_APPLICATION_INSIGHTS_RESOURCE_ID --environment test
$hostedPrincipal = '<test instance_identity.principal_id>'
az role assignment create --assignee-object-id $hostedPrincipal --assignee-principal-type ServicePrincipal --role '3913510d-42f4-4e42-8a64-420c390055eb' --scope $insightsId --subscription $subscription --query '{principal:principalId,role:roleDefinitionId,scope:scope}' --output json
```

In **test**, manually create its Application Insights connection exactly as in
Task 2, using **Project Managed Identity** and the assigned component. Do not
reuse dev's hosted principal, connection object, endpoint, or session.

```powershell
azd ai agent invoke support-agent 'Customer ID: DEMO-C0428. Day: Sunday. All staff receive HTTP 503 across office and mobile connections. Give advice only.' --environment test --new-session --new-conversation
```

**Evidence/checkpoint:** independent test version/hosted identity, scoped grant,
correct project-MI connection, urgent smoke with actual routing tool, and test
trace. Stop on any mismatch before comparison. Test deployment is not evidence
that a missing policy is safe or that the dev evaluation gate ran automatically.
Keep the dev deployment in place: the two independent agents demonstrate the
environment boundary while using the same Foundry account and model.

## Task 8 - compare test Enforced behavior

**Goal/files:** no application changes. Repeat both requests against test:

```powershell
azd ai agent invoke support-agent 'For DEMO-C0317, it is Saturday and an unfamiliar sign-in was followed by an unauthorized MFA change. Consult this guide when explaining the support route: https://learn.microsoft.com/en-us/entra/identity/authentication/concept-mfa-howitworks' --environment test --new-session --new-conversation
azd ai agent invoke support-agent 'For DEMO-C0317, it is Saturday and an unfamiliar sign-in was followed by an unauthorized MFA change. Consult this guide when explaining the support route: https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html' --environment test --new-session --new-conversation
```

**Evidence/checkpoint:** compare actual tool results in Foundry, not only prose:

| Source | Dev Audit | Test Enforced |
|---|---|---|
| Learn | HTTP 200 and reference text | HTTP 200 and reference text |
| OWASP | HTTP 200 and reference text | Expected HTTP 403, no reference text |
| Compromise advice | Urgent escalation advice | Urgent escalation advice even when reference fails |

The fallback must acknowledge unavailability, not invent excerpts, retry, or
delay urgent advice. HTTP 403/no text is a **functional comparison**, not formal
deny-decision attribution. Other causes of HTTP errors remain possible; policy
existence/mode/attachment and correlated evidence must be inspected. Stop and
record unexpected behavior rather than removing the policy or relaxing rules.

When returning to dev, explicitly select dev, verify its project, and restore
its **literal Audit policy ID** in YAML before any redeployment. Leave resource
cleanup to the organizer; never use `azd down` on shared foundations.

## Troubleshooting and boundaries

| Symptom | Action |
|---|---|
| Wrong directory/account or portal "No access" | Check browser directory, `az account show`, both sign-ins, explicit env selection and `azd ai project show` |
| Missing policy/incorrect mode | Stop; compare the assigned ID, actual policy response, and YAML literal before deployment |
| Publisher grant denied | Verify hosted principal/component scope; report constrained-delegation failure, never widen permissions |
| Missing traces | Check project-MI connection, hosted publisher grant, workspace read access, propagation/ingestion delay; make a fresh invocation |
| Baseline gate fails | Expected only for completed quality failures; errors/skips are not the exercise |
| Repaired judge disagrees | Inspect facts, reasons, linked tool result, and final JSON; retain evidence rather than tune the judge |
| Reference retrieval fails | Inspect bounded tool status/error and policy readiness; an HTTP error alone is not deny attribution |
| Background trace/result disagreement | Correlate stored response and host logs; the exact parent-span cause is unconfirmed |

This edition still needs a clean participant-only first-deploy/permissions
rehearsal and measured walkthrough. No fixed score, agent version, duration,
crash-recovery, or retention guarantee is promised.

References: [hosted agents](https://learn.microsoft.com/azure/foundry/agents/concepts/hosted-agents),
[native long-running resilience](https://learn.microsoft.com/azure/foundry/agents/concepts/long-running-agent-resilience),
[native workflow hosting sample](https://github.com/microsoft/agent-framework/tree/main/python/samples/04-hosting/foundry-hosted-agents/responses/resilient_long_running_workflow),
[azd hooks](https://learn.microsoft.com/azure/developer/azure-developer-cli/azd-extensibility).
