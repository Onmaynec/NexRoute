Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# Standalone DNS tests and the console use the same path validation.
if (-not (Get-Command Assert-NrRegularPath090 -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'nexroute-observability-090.ps1')
}
