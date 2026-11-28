[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Start','Stop','Restart','Remove','PrepareInstall','InstallLegacy')][string]$Action,[string]$Root)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if (-not $Root) { $Root=Split-Path -Parent $PSScriptRoot }
. (Join-Path $PSScriptRoot 'next/nexroute-runtime-safety.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-workers.ps1')
Invoke-NrOwnedServiceAction073 -Root $Root -Action $Action
