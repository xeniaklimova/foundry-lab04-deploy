#Requires -Version 7.2
# Offline maintainer checks for Lab 4. No Azure credentials are needed.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$failures = 0

$bicep = Get-Command bicep -ErrorAction Ignore
if ($bicep) {
    & $bicep.Source build (Join-Path $root 'labautomation/lab4/infra/foundation.bicep') --stdout | Out-Null
    if ($LASTEXITCODE -ne 0) { $failures++; Write-Host '[!!] foundation.bicep does not compile' } else { Write-Host '[ok] foundation.bicep compiles' }
} elseif (Get-Command az -ErrorAction Ignore) {
    az bicep build --file (Join-Path $root 'labautomation/lab4/infra/foundation.bicep') --stdout | Out-Null
    if ($LASTEXITCODE -ne 0) { $failures++; Write-Host '[!!] foundation.bicep does not compile' } else { Write-Host '[ok] foundation.bicep compiles' }
} else { Write-Host '[--] Bicep not found; skipped the template build' }

foreach ($script in Get-ChildItem -Path $root -Recurse -Filter '*.ps1' -File | Where-Object FullName -notmatch '[\\/]\.git[\\/]') {
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($script.FullName, [ref]$null, [ref]$errors)
    if ($errors.Count) { $failures++; Write-Host "[!!] $($script.Name): $($errors[0].Message)" }
}
Write-Host '[ok] PowerShell scripts parsed'

$python = (Get-Command python3 -ErrorAction Ignore) ?? (Get-Command python -ErrorAction Ignore)
if (-not $python) { throw 'Python 3.11+ with pytest and pydantic is needed (see checks/requirements.txt).' }
& $python.Source -m pytest -q (Join-Path $PSScriptRoot 'test_support_agent.py')
if ($LASTEXITCODE -ne 0) { $failures++ }

if ($failures) { throw "$failures check(s) failed." }
Write-Host 'All Lab 4 checks passed.'
