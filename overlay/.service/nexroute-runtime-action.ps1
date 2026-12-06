[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Start','Stop','Restart','Remove','PrepareInstall','InstallLegacy','Status')][string]$Action,[string]$Root)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if (-not $Root) { $Root=Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'next/nexroute-runtime-safety.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-workers.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-worker-scopes-072.ps1')
if ($Action -eq 'Status') { Get-NrRuntimeStatus090 -Root $Root | ConvertTo-Json -Compress; return }
if ($Action -in @('Start','Stop','Restart')) {
    $status=Get-NrRuntimeStatus090 -Root $Root
    if (-not $status.('can'+$Action)) { throw 'Runtime action is not available in the current installation state.' }
}
Invoke-NrOwnedServiceAction073 -Root $Root -Action $Action
