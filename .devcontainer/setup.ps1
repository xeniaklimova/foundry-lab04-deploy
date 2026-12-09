Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Installs the exact azd extensions from labs/04-deploy/tools.json, then runs the lab's tool check.
# Sign-in is deliberately left to the participant.
$lab = Join-Path (Split-Path $PSScriptRoot -Parent) 'labs/04-deploy'
$spec = Get-Content -LiteralPath (Join-Path $lab 'tools.json') -Raw | ConvertFrom-Json
$installed = @(azd extension list --installed -o json | ConvertFrom-Json)
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect azd extensions.' }
foreach ($extension in $spec.extensions) {
    $current = $installed | Where-Object { $_.id -eq $extension.id } | Select-Object -First 1
    if ($current -and $current.installedVersion -eq $extension.rehearsed) { continue }
    azd extension install $extension.id --version $extension.rehearsed --force --no-prompt
    if ($LASTEXITCODE -ne 0) { throw "Cannot install azd extension $($extension.id) $($extension.rehearsed)." }
}
& (Join-Path $lab 'lab.ps1') -Action Tools
Write-Host 'Sign in with az login --use-device-code and azd auth login --use-device-code, then follow labs/04-deploy/README.md.'
