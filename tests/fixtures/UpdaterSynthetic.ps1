# Historical fixtures exercise copy, checksum and rollback independently of
# GitHub signing infrastructure. Only the test-local copy stubs evidence.
function New-NrSyntheticUpdater {
    param([Parameter(Mandatory)][string]$RepositoryRoot)
    $temp=Join-Path ([IO.Path]::GetTempPath()) ('nexroute-updater-fixture-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $RepositoryRoot 'overlay/.service') -Destination $temp -Recurse -Force
    $service=Join-Path $temp '.service'
    $module=Join-Path $service 'next/nexroute-update-evidence-074.ps1'
    Add-Content -LiteralPath $module -Encoding UTF8 -Value @'
function Confirm-NrUpdateEvidence074 {
    param($Release,$ArchivePath,$ChecksumPath,$EvidenceDirectory,$ManifestPath,$Download)
    return $null
}
'@
    return Join-Path $service 'nexroute-updater.ps1'
}
