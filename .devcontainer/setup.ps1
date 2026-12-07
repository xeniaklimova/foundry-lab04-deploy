Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# Tools for labs/04-deploy. Sign-in is deliberately left to the participant.
foreach ($tool in @('az', 'azd', 'python3')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { throw "Install $tool first; the dev container needs it." }
}
$extensions = azd extension list -o json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect azd extensions.' }
foreach ($extension in @(
    @{ Id = 'azure.ai.agents'; Version = '1.2.0' }
    @{ Id = 'azure.ai.evaluations'; Version = $null }
)) {
    if (-not ($extensions | Where-Object { $_.id -eq $extension.Id -and $_.installedVersion })) {
        $installArgs = @('extension', 'install', $extension.Id, '--no-prompt')
        if ($extension.Version) { $installArgs += @('--version', $extension.Version) }
        azd @installArgs
        if ($LASTEXITCODE -ne 0) { throw "Cannot install azd extension $($extension.Id)." }
    }
}
Write-Host 'Tools ready. Sign in with az login and azd auth login, then follow labs/04-deploy/README.md.'
