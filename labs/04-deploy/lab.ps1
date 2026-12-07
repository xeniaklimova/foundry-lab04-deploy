#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Tools', 'Configure', 'Preflight', 'InjectChange', 'Restore', 'Evals', 'Gate', 'GrantTelemetry')][string]$Action,
    [ValidateSet('dev', 'prod')][string]$Environment,
    [string]$ProjectEndpoint,
    [string]$ProjectResourceId,
    [string]$ModelDeploymentName,
    [string]$AgentName,
    [ValidatePattern('^[1-9][0-9]*$')][string]$BaselineVersion,
    [string]$ConfigPath = (Join-Path $PSScriptRoot '.env'),
    [ValidatePattern('^[1-9][0-9]*$')][string]$Version,
    [ValidateSet('server-clock', 'created-at-day', 'skip-lookup')][string]$Change,
    [string]$ResultsPath
)

$ErrorActionPreference = 'Stop'
$serviceKey = 'SUPPORT_AGENT'   # azd normalizes the service key support-agent to SUPPORT_AGENT.
$agentSource = Join-Path $PSScriptRoot 'src/support_agent'
$changesRoot = Join-Path $PSScriptRoot 'changes'

function Invoke-Azd {
    Invoke-LabCli azd @args
}

function Invoke-LabCli([string]$Command) {
    $arguments = $args
    $errorPath = [IO.Path]::GetTempFileName()
    $previousUpdateCheck = $env:AZD_SKIP_UPDATE_CHECK
    try {
        $env:AZD_SKIP_UPDATE_CHECK = 'true'
        $output = & $Command @Arguments 2> $errorPath
        $code = $LASTEXITCODE
        $stderr = (Get-Content -LiteralPath $errorPath -Raw -Encoding utf8)
        if ($code -eq 0 -and $stderr) { Write-Warning $stderr.Trim() }
        return [pscustomobject]@{
            ExitCode = $code
            Text = ($output | Out-String).Trim()
            ErrorText = $stderr
        }
    } finally {
        $env:AZD_SKIP_UPDATE_CHECK = $previousUpdateCheck
        Remove-Item -LiteralPath $errorPath
    }
}

function Read-LabConfig {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "Missing '$ConfigPath'. Copy .env.example to .env and fill in the dashboard values."
    }
    $config = @{}
    $lineNumber = 0
    foreach ($line in Get-Content -LiteralPath $ConfigPath -Encoding utf8) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) { continue }
        if ($line -notmatch '^([A-Za-z][A-Za-z0-9_]*)=(.*)$' -or $config.ContainsKey($Matches[1])) {
            throw "Invalid or duplicate setting on .env line $lineNumber. Use one Key=value per line."
        }
        $config[$Matches[1]] = $Matches[2].Trim()
    }
    return $config
}

function Get-LabEnvironmentValues {
    $result = Invoke-Azd env get-values --output json
    if ($result.ExitCode -ne 0) {
        throw "Cannot read the selected azd environment. Run ./lab.ps1 -Action Configure -Environment dev (or prod). $($result.ErrorText)"
    }
    try { return ConvertFrom-Json -InputObject $result.Text -AsHashtable -ErrorAction Stop }
    catch { throw 'azd returned invalid environment JSON. Upgrade azd and rerun Configure.' }
}

function Read-CliJson($Result, [string]$NextStep) {
    if ($Result.ExitCode -ne 0) { throw "$NextStep $($Result.Text) $($Result.ErrorText)" }
    try { return ConvertFrom-Json -InputObject $Result.Text -AsHashtable -ErrorAction Stop }
    catch { throw "The CLI returned invalid JSON. $NextStep" }
}

function Test-AgentName([string]$Name) {
    return $Name -cmatch '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$'
}

# azure.ai.agents validates the hosted agent name before expanding ${...}, so azure.yaml holds it literally.
function Set-ManifestAgentName([string]$Name) {
    $manifest = Join-Path $PSScriptRoot 'azure.yaml'
    $yaml = Get-Content -LiteralPath $manifest -Raw
    $pattern = '(?m)^(        name: )[^\r\n]*'
    if ([regex]::Matches($yaml, $pattern).Count -ne 1) { throw 'azure.yaml must contain exactly one support-agent name.' }
    Set-Content -LiteralPath $manifest -Value ([regex]::Replace($yaml, $pattern, "`${1}$Name")) -NoNewline
}

function Select-LabEnvironment {
    if (-not $Environment) { return }
    $result = Invoke-Azd env select "deploy-it-$Environment"
    if ($result.ExitCode -ne 0) {
        throw "azd environment 'deploy-it-$Environment' was not found. Run -Action Configure first."
    }
    $name = Invoke-Azd env get-value FOUNDRY_AGENT_NAME -e "deploy-it-$Environment"
    if ($name.ExitCode -ne 0 -or -not (Test-AgentName $name.Text)) {
        throw "azd environment 'deploy-it-$Environment' has no valid FOUNDRY_AGENT_NAME. Run -Action Configure again."
    }
    Set-ManifestAgentName $name.Text
}

function Show-FileChange([string]$Before, [string]$After) {
    $label = [IO.Path]::GetFileName($After)
    if (Get-Command git -ErrorAction Ignore) {
        $diff = & git --no-pager diff --no-index --no-color -- $Before $After 2>$null
        if ($diff) { $diff | Select-Object -Skip 4 | ForEach-Object { Write-Output $_ } }
        return
    }
    $old = Get-Content -LiteralPath $Before
    $new = Get-Content -LiteralPath $After
    foreach ($line in Compare-Object $old $new) {
        $sign = if ($line.SideIndicator -eq '=>') { '+' } else { '-' }
        Write-Output "$sign $($line.InputObject)"
    }
}

function Copy-AgentFiles([string]$From, [string]$Title) {
    $files = @(Get-ChildItem -LiteralPath $From -Filter '*.py' -File)
    if (-not $files.Count) { throw "No agent files in '$From'. Restore labs/04-deploy from the repository." }
    foreach ($file in $files) {
        $target = Join-Path $agentSource $file.Name
        if ((Get-FileHash -LiteralPath $target).Hash -eq (Get-FileHash -LiteralPath $file.FullName).Hash) { continue }
        Write-Output "--- src/support_agent/$($file.Name)"
        Show-FileChange $target $file.FullName
        Copy-Item -LiteralPath $file.FullName -Destination $target -Force
    }
    Write-Output $Title
}

function ConvertTo-LabVersion([string]$Text) {
    if ($Text -notmatch '^\s*v?(\d+\.\d+\.\d+)(?:-([0-9A-Za-z.-]+))?') { return $null }
    return [pscustomobject]@{ Core = [version]$Matches[1]; Pre = $Matches[2]; Text = $Matches[0].Trim() }
}

function Test-LabVersionAtLeast($Installed, $Minimum) {
    if ($Installed.Core -ne $Minimum.Core) { return $Installed.Core -gt $Minimum.Core }
    if (-not $Installed.Pre) { return $true }        # 1.0.0 is newer than 1.0.0-beta.2
    if (-not $Minimum.Pre) { return $false }
    return [string]::CompareOrdinal($Installed.Pre, $Minimum.Pre) -ge 0
}

# Checks every tool against tools.json. Needs no sign-in and no .env.
function Test-LabTools {
    $spec = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'tools.json') -Raw | ConvertFrom-Json
    $problems = [System.Collections.Generic.List[string]]::new()
    $warnings = [System.Collections.Generic.List[string]]::new()
    function Report([string]$Name, [string]$Found, [string]$Fix, [bool]$Ok, [string]$Rehearsed) {
        if (-not $Ok) { Write-Output "  [!!] $Name $Found"; $problems.Add("${Name}: $Fix"); return }
        if ($Rehearsed -and $Found -ne $Rehearsed) {
            Write-Output "  [ok] $Name $Found (rehearsed with $Rehearsed)"
            $warnings.Add("$Name $Found differs from the rehearsed $Rehearsed; if something behaves differently, install $Rehearsed.")
        } else { Write-Output "  [ok] $Name $Found" }
    }

    $ps = ConvertTo-LabVersion "$($PSVersionTable.PSVersion)"
    Report 'PowerShell' $ps.Text "install PowerShell $($spec.powershell.minimum) or later" (Test-LabVersionAtLeast $ps (ConvertTo-LabVersion $spec.powershell.minimum)) $null

    if (Get-Command az -ErrorAction Ignore) { Report 'Azure CLI' 'installed' '' $true $null }
    else { Report 'Azure CLI' 'missing' 'install the Azure CLI' $false $null }

    if (-not (Get-Command azd -ErrorAction Ignore)) {
        Report 'azd' 'missing' "install azd $($spec.azd.rehearsed)" $false $null
    } else {
        $text = (Invoke-Azd version).Text
        $azd = if ($text -match 'azd version (\S+)') { ConvertTo-LabVersion $Matches[1] }
        $ok = $azd -and (Test-LabVersionAtLeast $azd (ConvertTo-LabVersion $spec.azd.minimum))
        Report 'azd' $(if ($azd) { $azd.Text } else { 'unreadable' }) "install azd $($spec.azd.rehearsed)" $ok $spec.azd.rehearsed
        $listed = Invoke-Azd extension list --installed --output json
        $installed = @()
        if ($listed.ExitCode -eq 0) {
            try { $installed = @(ConvertFrom-Json -InputObject $listed.Text -ErrorAction Stop) } catch { }
        }
        foreach ($extension in $spec.extensions) {
            $entry = $installed | Where-Object { $_.id -eq $extension.id } | Select-Object -First 1
            $found = if ($entry) { ConvertTo-LabVersion $entry.installedVersion }
            $ok = $found -and (Test-LabVersionAtLeast $found (ConvertTo-LabVersion $extension.minimum)) -and
                -not ($extension.stableOnly -and $found.Pre)
            $fix = "azd extension install $($extension.id) --version $($extension.rehearsed)"
            Report $extension.id $(if ($found) { $found.Text } else { 'missing' }) $fix $ok $extension.rehearsed
        }
    }

    $python = $null
    foreach ($candidate in 'python3', 'python') {
        $command = Get-Command $candidate -ErrorAction Ignore
        if ($command) {
            $version = ConvertTo-LabVersion ((& $command.Source --version 2>&1) -replace '^Python\s+', '')
            if ($version) { $python = $version; break }
        }
    }
    Report 'Python' $(if ($python) { $python.Text } else { 'missing' }) "install Python $($spec.python.minimum) or later" ($python -and (Test-LabVersionAtLeast $python (ConvertTo-LabVersion $spec.python.minimum))) $null

    foreach ($warning in $warnings) { Write-Warning $warning }
    if ($problems.Count) {
        throw "Fix these first, then rerun ./lab.ps1 -Action Tools:`n - $($problems -join "`n - ")"
    }
}

function Find-Python {
    foreach ($candidate in 'python3', 'python') {
        $command = Get-Command $candidate -ErrorAction Ignore
        if ($command) {
            $version = & $command.Source -c 'import sys; print(sys.version_info >= (3, 11))' 2>$null
            if ($version -eq 'True') { return $command.Source }
        }
    }
    throw 'Python 3.11 or later is needed for the release gate. Use the dev container, or install Python and rerun.'
}

function Invoke-ReleaseGate([string]$Path) {
    $python = Find-Python
    & $python (Join-Path $PSScriptRoot 'gate/gate.py') --results $Path | ForEach-Object { Write-Output $_ }
    $code = $LASTEXITCODE
    if ($code -eq 1) { throw 'The release gate BLOCKED this version: do not activate it.' }
    if ($code -ne 0) { throw "The release gate could not read '$Path'. Check that the evaluation run completed." }
}

function Get-RunId([string]$Text) {
    try {
        $json = ConvertFrom-Json -InputObject $Text -AsHashtable -ErrorAction Stop
        foreach ($key in 'id', 'run_id', 'runId', 'name') { if ($json[$key]) { return [string]$json[$key] } }
    } catch { }
    if ($Text -match '(?i)\brun[ _-]?id\b["'':= ]+([A-Za-z0-9_.-]+)') { return $Matches[1] }
    return $null
}

Push-Location -LiteralPath $PSScriptRoot
$previousEncoding = [Console]::OutputEncoding
$previousOutputEncoding = $OutputEncoding
try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    switch ($Action) {
        'Configure' {
            if (-not $Environment) { throw 'Choose -Environment dev or prod, then rerun Configure.' }
            $config = Read-LabConfig
            $prefix = if ($Environment -eq 'dev') { 'Lab4Dev' } else { 'Lab4Prod' }
            $inputs = [ordered]@{
                ChatDeploymentName = $ModelDeploymentName
                "${prefix}ProjectEndpoint" = $ProjectEndpoint
                "${prefix}ProjectResourceId" = $ProjectResourceId
                "${prefix}AgentName" = $AgentName
                "${prefix}BaselineVersion" = $BaselineVersion
            }
            $missing = @()
            foreach ($key in @($inputs.Keys)) {
                if (-not $inputs[$key]) { $inputs[$key] = $config[$key] }
                if ([string]::IsNullOrWhiteSpace($inputs[$key]) -or $inputs[$key] -match '[<>"'']|^\s*(TODO|TBD|REPLACE.*)\s*$') {
                    $missing += $key
                }
            }
            if ($missing.Count) { throw "Fill in these dashboard values in .env (without quotes): $($missing -join ', ')." }
            $ModelDeploymentName = $inputs.ChatDeploymentName
            $ProjectEndpoint = $inputs["${prefix}ProjectEndpoint"]
            $ProjectResourceId = $inputs["${prefix}ProjectResourceId"]
            $AgentName = $inputs["${prefix}AgentName"]
            $BaselineVersion = $inputs["${prefix}BaselineVersion"]
            if ($BaselineVersion -notmatch '^[1-9][0-9]*$') { throw "Set ${prefix}BaselineVersion to the positive version number from the dashboard." }
            $endpoint = [uri]$ProjectEndpoint
            if ($endpoint.Scheme -ne 'https' -or $endpoint.Host -notmatch '^[a-z0-9-]+\.services\.ai\.azure\.com$' -or
                $endpoint.AbsolutePath.TrimEnd('/') -notmatch '^/api/projects/([A-Za-z0-9-]+)$') {
                throw 'ProjectEndpoint must be a Foundry project endpoint ending in /api/projects/<project>.'
            }
            $projectName = $Matches[1]
            if ($ProjectResourceId -notmatch '^/subscriptions/([0-9a-fA-F-]{36})/resourceGroups/([^/]+)/providers/Microsoft\.CognitiveServices/accounts/([^/]+)/projects/([^/]+)$' -or
                $Matches[4] -ne $projectName) {
                throw 'ProjectResourceId must be the resource ID of the project in ProjectEndpoint.'
            }
            $subscriptionId = $Matches[1]; $resourceGroup = $Matches[2]; $accountName = $Matches[3]
            if ($endpoint.Host -ine "$accountName.services.ai.azure.com" -or $projectName -ine "lab4-$Environment") {
                throw "Use the matching lab4-$Environment endpoint and resource ID from the dashboard."
            }
            if (-not (Test-AgentName $AgentName)) {
                throw 'AgentName must be 1-63 lowercase letters, numbers and hyphens, starting and ending with a letter or number.'
            }
            if ($ModelDeploymentName -notmatch '^[A-Za-z0-9._-]{1,64}$') { throw 'ModelDeploymentName is not a deployment name.' }

            $account = Read-CliJson (Invoke-LabCli az account show --output json) 'Run az login --tenant <participant-tenant-id>, then rerun Configure.'
            if ($account.id -ine $subscriptionId) {
                throw "Wrong Azure CLI subscription. Run az account set --subscription $subscriptionId, then rerun Configure."
            }
            $tenantId = $account.tenantId
            if (-not $tenantId) { throw 'No tenant in Azure CLI account. Run az login --tenant <participant-tenant-id>.' }
            $accountId = ($ProjectResourceId -split '/projects/')[0]
            $resource = Read-CliJson (Invoke-LabCli az resource show --ids $accountId --output json) 'Could not read the Foundry account. Check the participant subscription and ask the organizer to verify access.'
            $location = $resource.location
            if (-not $location) { throw 'Foundry account has no location. Ask the organizer to verify provisioning.' }

            $environmentName = "deploy-it-$Environment"
            $environments = @(Read-CliJson (Invoke-Azd env list --output json) 'Cannot list azd environments. Check azd installation and rerun Configure.')
            if ($environments | Where-Object { $_.Name -eq $environmentName }) {
                $selected = Invoke-Azd env select $environmentName
                if ($selected.ExitCode -ne 0) { throw "Could not select '$environmentName'. $($selected.ErrorText)" }
            } else {
                $created = Invoke-Azd env new $environmentName --no-prompt
                if ($created.ExitCode -ne 0) { throw "Could not create '$environmentName'. $($created.Text) $($created.ErrorText)" }
            }
            $existing = Get-LabEnvironmentValues
            $sameAgent = $existing["AGENT_${serviceKey}_NAME"] -ceq $AgentName -and
                $existing.FOUNDRY_PROJECT_ENDPOINT -eq $ProjectEndpoint.TrimEnd('/')
            $savedVersion = $existing["AGENT_${serviceKey}_VERSION"]
            if ($sameAgent -and $savedVersion -and $savedVersion -notmatch '^[1-9][0-9]*$') {
                throw "Saved AGENT_${serviceKey}_VERSION is invalid. Inspect azd env get-values before reconfiguring."
            }
            $agentVersion = if ($sameAgent -and $savedVersion -and [bigint]$savedVersion -gt [bigint]$BaselineVersion) {
                $savedVersion
            } else { $BaselineVersion }
            $values = [ordered]@{
                AZURE_TENANT_ID = $tenantId
                AZURE_SUBSCRIPTION_ID = $subscriptionId
                AZURE_RESOURCE_GROUP = $resourceGroup
                AZURE_LOCATION = $location
                AZURE_AI_ACCOUNT_NAME = $accountName
                AZURE_AI_PROJECT_NAME = $projectName
                AZURE_AI_PROJECT_ID = $ProjectResourceId
                AZURE_AI_PROJECT_RESOURCE_ID = $ProjectResourceId
                AZURE_AI_PROJECT_ENDPOINT = $ProjectEndpoint.TrimEnd('/')
                USE_EXISTING_AI_PROJECT = 'true'
                FOUNDRY_PROJECT_ENDPOINT = $ProjectEndpoint.TrimEnd('/')
                AZURE_AI_MODEL_DEPLOYMENT_NAME = $ModelDeploymentName
                FOUNDRY_AGENT_NAME = $AgentName
                "AGENT_${serviceKey}_NAME" = $AgentName
                "AGENT_${serviceKey}_VERSION" = $agentVersion
            }
            foreach ($entry in $values.GetEnumerator()) {
                $set = Invoke-Azd env set $entry.Key ([string]$entry.Value) -e $environmentName
                if ($set.ExitCode -ne 0) { throw "Could not set $($entry.Key). Rerun Configure. $($set.Text) $($set.ErrorText)" }
            }
            Set-ManifestAgentName $AgentName
            Write-Output "Configured and selected azd environment '$environmentName' for agent '$AgentName'."
        }
        'Tools' {
            Write-Output 'Checking tools against tools.json:'
            Test-LabTools
            Write-Output 'Tools are ready. Next: sign in, fill in .env, then ./lab.ps1 -Action Configure -Environment dev.'
        }
        'Preflight' {
            $failures = 0
            Test-LabTools
            if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'azure.yaml') -PathType Leaf) {
                Write-Output '  [ok] azure.yaml found'
            } else { throw 'azure.yaml not found. Restore labs/04-deploy from the repository.' }
            $account = Read-CliJson (Invoke-LabCli az account show --output json) 'Run az login --tenant <participant-tenant-id>, then az account set --subscription <participant-subscription-id>.'
            Select-LabEnvironment
            $found = Get-LabEnvironmentValues
            foreach ($name in 'AZURE_TENANT_ID', 'AZURE_SUBSCRIPTION_ID', 'FOUNDRY_PROJECT_ENDPOINT',
                'AZURE_AI_MODEL_DEPLOYMENT_NAME', 'FOUNDRY_AGENT_NAME',
                "AGENT_${serviceKey}_NAME", "AGENT_${serviceKey}_VERSION") {
                if ($found[$name]) { Write-Output "  [ok] azd env has $name" }
                else { Write-Output "  [!!] Missing $name. Rerun Configure for this environment."; $failures++ }
            }
            if ($failures) { throw "Preflight found $failures issue(s). Rerun Configure, then Preflight." }
            if ($account.tenantId -ine $found.AZURE_TENANT_ID -or $account.id -ine $found.AZURE_SUBSCRIPTION_ID) {
                throw "Azure CLI context differs from azd. Run az login --tenant $($found.AZURE_TENANT_ID), then az account set --subscription $($found.AZURE_SUBSCRIPTION_ID)."
            }
            $auth = Read-CliJson (Invoke-Azd auth login --check-status --tenant-id $found.AZURE_TENANT_ID --output json) "Run azd auth login --tenant-id $($found.AZURE_TENANT_ID)."
            if ($auth.status -ne 'success') { throw "azd is not signed in to the participant tenant. Run azd auth login --tenant-id $($found.AZURE_TENANT_ID)." }
            & (Join-Path $PSScriptRoot 'check-deploy.ps1') -AgentName $found.FOUNDRY_AGENT_NAME
            if ($found["AGENT_${serviceKey}_NAME"] -cne $found.FOUNDRY_AGENT_NAME -or
                $found["AGENT_${serviceKey}_VERSION"] -notmatch '^[1-9][0-9]*$') {
                throw 'azd agent metadata does not match this environment. Rerun Configure before deploying.'
            }
            $show = Read-CliJson (Invoke-Azd ai agent show --output json) 'Cannot resolve the agent. Rerun Configure; if it persists, ask the organizer to verify the hosted agent.'
            if ($show.status -notin @('active', 'idle')) {
                throw "Agent version $($show.version) is '$($show.status)'. Inspect it in Foundry and ask the organizer before deploying."
            }
            Write-Output "Latest locally recorded deployment: version $($show.version) ($($show.status)). This is not the traffic selector."
            $endpoint = Read-CliJson (Invoke-Azd ai agent endpoint show --output json) 'Cannot read traffic routing. Open Foundry > agent > Details > Active version and ask the organizer.'
            $rules = @($endpoint.agent_endpoint.version_selector.version_selection_rules | Where-Object { $null -ne $_ })
            if (-not $rules.Count -or $rules.agent_version -contains '@latest') {
                Write-Output 'Receiving traffic: @latest is selected (not a fixed release).'
                Write-Warning 'Traffic follows @latest: a deploy can go live immediately. Before deploying, pin the dashboard baseline via Foundry > Details > Active version > Edit, then rerun Preflight.'
            } else {
                foreach ($rule in $rules) { Write-Output "Receiving traffic: version $($rule.agent_version), $($rule.traffic_percentage)%." }
            }
            Write-Output 'Preflight passed.'
        }
        'InjectChange' {
            if (-not $Change) { throw 'Choose -Change server-clock, created-at-day or skip-lookup.' }
            $folder = Join-Path $changesRoot $Change
            $description = Join-Path $folder 'CHANGE.md'
            if (Test-Path -LiteralPath $description) {
                (Get-Content -LiteralPath $description -Encoding utf8 | Select-Object -First 1) -replace '^#\s*', '' | ForEach-Object { Write-Output $_ }
            }
            Copy-AgentFiles $folder "Applied change '$Change' to src/support_agent. Deploy it with: azd deploy support-agent --no-prompt"
        }
        'Restore' {
            Copy-AgentFiles (Join-Path $changesRoot 'baseline') 'Restored the version 1 agent files in src/support_agent.'
        }
        'Evals' {
            if (-not $Environment) { throw 'Choose -Environment dev or prod.' }
            if (-not $Version) { throw 'Choose the agent version to evaluate, for example -Version 2 (from azd ai agent show).' }
            Select-LabEnvironment
            $found = Get-LabEnvironmentValues
            $agent = $found.FOUNDRY_AGENT_NAME
            $evalName = "support-triage-$Environment-v$Version"
            $runDir = Join-Path $PSScriptRoot "evals/.generated/$Environment-v$Version"
            $null = New-Item -ItemType Directory -Force -Path $runDir
            foreach ($file in 'support-cases.jsonl', 'reply-quality.json') {
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot "evals/$file") -Destination $runDir -Force
            }
            $template = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'evals/azure.eval.yaml') -Raw
            foreach ($placeholder in 'AGENT_NAME', 'AGENT_VERSION', '- name: support-triage') {
                if ($template -notmatch [regex]::Escape($placeholder)) { throw "evals/azure.eval.yaml is missing '$placeholder'. Restore it from the repository." }
            }
            $definition = $template.Replace('AGENT_VERSION', $Version).Replace('AGENT_NAME', $agent).Replace('- name: support-triage', "- name: $evalName")
            Set-Content -LiteralPath (Join-Path $runDir 'azure.eval.yaml') -Value $definition -NoNewline
            Write-Output "Evaluating $agent version $Version with 12 cases. This takes a few minutes."
            $created = Invoke-Azd ai eval create $evalName --path $runDir -e "deploy-it-$Environment"
            if ($created.ExitCode -ne 0 -and "$($created.Text) $($created.ErrorText)" -notmatch '(?i)already exists') {
                throw "Could not create the evaluation. $($created.Text) $($created.ErrorText)"
            }
            $runName = "gate-$(Get-Date -Format 'HHmmss')"
            $started = Invoke-Azd ai eval run start --path $runDir --eval $evalName --name $runName --output json -e "deploy-it-$Environment"
            if ($started.ExitCode -ne 0) { throw "The evaluation run failed to complete. $($started.Text) $($started.ErrorText)" }
            $runId = Get-RunId $started.Text
            if (-not $runId) { throw "Could not find the run ID in the output. Open the run in Foundry, then run -Action Gate -ResultsPath <exported rows>. Output: $($started.Text)" }
            Write-Output "Run $runId completed. Exporting its rows."
            $rows = Invoke-Azd ai eval run output list --path $runDir --eval $evalName --run $runId --all --output json -e "deploy-it-$Environment"
            if ($rows.ExitCode -ne 0) { throw "Could not export the run rows. $($rows.Text) $($rows.ErrorText)" }
            $results = Join-Path $runDir 'results.json'
            Set-Content -LiteralPath $results -Value $rows.Text -Encoding utf8
            Invoke-ReleaseGate $results
        }
        'GrantTelemetry' {
            # The same grant step 4 of the guide types by hand, for the second agent or as a fallback.
            if (-not $Environment) { throw 'Choose -Environment dev or prod.' }
            Select-LabEnvironment
            $show = Read-CliJson (Invoke-Azd ai agent show --output json) 'Cannot read the agent. Rerun Preflight.'
            $agentId = $show.instance_identity.principal_id
            if (-not $agentId) { throw 'Could not resolve the agent instance identity. Rerun Preflight.' }
            $found = Get-LabEnvironmentValues
            $insights = Invoke-LabCli az resource list -g $found.AZURE_RESOURCE_GROUP --resource-type Microsoft.Insights/components --query '[0].id' -o tsv
            if ($insights.ExitCode -ne 0 -or -not $insights.Text) { throw 'No Application Insights component found. Ask the organizer.' }
            $grant = Invoke-LabCli az role assignment create --assignee-object-id $agentId --assignee-principal-type ServicePrincipal `
                --role 'Monitoring Metrics Publisher' --scope $insights.Text --output none
            if ($grant.ExitCode -ne 0) { throw "Telemetry role assignment failed. Check participant Owner access with the organizer. $($grant.ErrorText)" }
            Write-Output "Granted Monitoring Metrics Publisher to $($found.FOUNDRY_AGENT_NAME)'s instance identity on $($insights.Text)."
        }
        'Gate' {
            if (-not $ResultsPath) {
                if (-not $Environment -or -not $Version) { throw 'Give -Environment and -Version of an earlier Evals run, or -ResultsPath.' }
                $ResultsPath = Join-Path $PSScriptRoot "evals/.generated/$Environment-v$Version/results.json"
            }
            if (-not (Test-Path -LiteralPath $ResultsPath -PathType Leaf)) { throw "No results at '$ResultsPath'. Run -Action Evals first." }
            Invoke-ReleaseGate $ResultsPath
        }
    }
} finally {
    [Console]::OutputEncoding = $previousEncoding
    $OutputEncoding = $previousOutputEncoding
    Pop-Location
}
