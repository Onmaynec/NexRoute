[CmdletBinding()]
param(
    [string]$ArtifactsDirectory=(Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts'),
    [string]$OutputPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if ($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSVersion.Major -lt 7) { throw 'Use PowerShell 7 on a disposable Windows runner.' }

# Test the file transaction on two real ZIPs. The PR candidate does not yet
# have attestations. Never install it into a user-supplied directory or add
# a trust bypass to the shipped updater. The release workflow verifies all
# four signed subjects independently before publication.
$repositoryRoot=Split-Path -Parent $PSScriptRoot
$driver=Join-Path $repositoryRoot 'overlay/.service/nexroute-updater.ps1'
$target=(Get-Content -LiteralPath (Join-Path $repositoryRoot '.service/version.txt') -Raw).Trim()
$archive=Join-Path ([IO.Path]::GetFullPath($ArtifactsDirectory)) "NexRoute-$target-win-x64.zip"
# Published by https://github.com/Onmaynec/NexRoute/actions/runs/47772277778
$baseline='0.9.1'
$baselineHash='cb3ce47ebe9371babc625539a29e4144852d040cc6dba5400c2c5e215fa556e9'
$work=Join-Path ([IO.Path]::GetTempPath()) ('NR '+[char]0x0422+[char]0x0435+[char]0x0441+[char]0x0442+' '+[guid]::NewGuid().ToString('N').Substring(0,12))
$installed=Join-Path $work 'Installed'
$stage=Join-Path $work 'Candidate'
$preserve=@('.service/language.txt','.service/next-state.json','.service/history/strategy-switches.jsonl',
    '.service/dot/transaction.json','.service/dns-backups/fixture.json','lists/list-general-user.txt')
function Assert-Preserved {
    foreach ($relative in $preserve) {
        if ((Get-FileHash -LiteralPath (Join-Path $installed $relative)).Hash -ne $hashes[$relative]) {
            throw "Migration changed user file $relative."
        }
    }
}
function Assert-Baseline {
    Assert-Preserved
    if ((Get-NexRouteCurrentVersion) -ne $baseline -or (Test-Path -LiteralPath (Join-Path $backupRoot 'pending-update.json'))) {
        throw 'Rollback did not restore the previous version and clear the journal.'
    }
    foreach ($relative in $original.Keys) {
        if ((Get-FileHash -LiteralPath (Join-Path $installed $relative)).Hash -ne $original[$relative]) {
            throw "Rollback changed $relative."
        }
    }
    if (Test-Path -LiteralPath (Join-Path $installed '.service/next/nexroute-package-inventory.ps1')) {
        throw 'Rollback left a new updater file behind.'
    }
}
try {
    New-Item -ItemType Directory -Path $work -ErrorAction Stop | Out-Null
    $previousZip=Join-Path $work 'baseline.zip'
    Invoke-WebRequest -Uri "https://github.com/Onmaynec/NexRoute/releases/download/v$baseline/NexRoute-$baseline-win-x64.zip" -OutFile $previousZip -TimeoutSec 120
    if ((Get-FileHash -LiteralPath $previousZip).Hash -ne $baselineHash) { throw 'Published baseline digest mismatch.' }
    Expand-Archive -LiteralPath $previousZip -DestinationPath $installed
    # Status initializes the normal installed-root layout without downloading
    # anything. Invoke only the transaction layer on the isolated installation.
    . $driver -Mode Status -Root $installed -Json | Out-Null
    $workingRoot=Join-Path $work 'transaction'
    if ((Get-NexRouteCurrentVersion) -ne $baseline) { throw 'Wrong baseline version.' }
    $digest=Test-NrReleaseChecksumFile -ArchivePath $archive -ChecksumPath ($archive+'.sha256')
    $null=Expand-NrPortableToolArchive -ArchivePath $archive -Destination $stage
    $candidateRoot=Get-NexRoutePackageRoot -ExtractDirectory $stage -ExpectedVersion $target
    $candidate=[pscustomobject]@{Root=$candidateRoot;Sha256=$digest.sha256;Version=$target}
    $candidateRelease=[pscustomobject]@{Version=$target}
    $hashes=@{}
    foreach ($relative in $preserve) {
        $path=Join-Path $installed $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        $data=if ($relative -eq '.service/language.txt') { 'RU' } elseif ($relative.EndsWith('.txt')) { 'fixture.example' } else { '{"fixture":"migration"}' }
        [IO.File]::WriteAllText($path,$data,[Text.UTF8Encoding]::new($false))
        $hashes[$relative]=(Get-FileHash -LiteralPath $path).Hash
    }
    $original=@{}
    foreach ($file in Get-ChildItem -LiteralPath $installed -File -Recurse -Force) {
        $original[$file.FullName.Substring($installed.Length+1)]=(Get-FileHash -LiteralPath $file.FullName).Hash
    }
    $probePath=Join-Path $stage '.service/next/nexroute-common.ps1'
    $bytes=[IO.File]::ReadAllBytes($probePath)
    try {
        $bytes[0]=$bytes[0] -bxor 1
        [IO.File]::WriteAllBytes($probePath,$bytes)
        try {
            $null=Get-NexRoutePackageRoot -ExtractDirectory $stage -ExpectedVersion $target
            throw 'The updater accepted altered extracted bytes.'
        } catch { if ($_.Exception.Message -notmatch 'Package inventory mismatch') { throw } }
    } finally {
        $bytes[0]=$bytes[0] -bxor 1
        [IO.File]::WriteAllBytes($probePath,$bytes)
    }
    $null=Get-NexRoutePackageRoot -ExtractDirectory $stage -ExpectedVersion $target
    $operation={ Install-NexRouteVerifiedPackage -VerifiedPackage $candidate -Release $candidateRelease -State (Read-NexRouteUpdateState) }
    $updated=Invoke-NrRuntimeLock073 -Root $installed -Action $operation
    if ($updated.Status -ne 'updated' -or $updated.CurrentVersion -ne $target -or $updated.PackageSha256 -ne $digest.sha256) { throw 'Candidate migration failed.' }
    Assert-Preserved
    $second=Invoke-NrRuntimeLock073 -Root $installed -Action $operation
    if ($second.Status -ne 'current' -or $second.Updated) { throw 'Repeat install was not idempotent.' }
    $rollback=Invoke-NexRouteRollback -State (Read-NexRouteUpdateState)
    if ($rollback.Status -ne 'rolled-back') { throw 'Manual rollback failed.' }
    Assert-Baseline

    $priorFlag=$env:NEXROUTE_UPDATE_FORCE_HEALTH_FAILURE
    try {
        $env:NEXROUTE_UPDATE_FORCE_HEALTH_FAILURE='1'
        try {
            $null=Invoke-NrRuntimeLock073 -Root $installed -Action $operation
            throw 'Forced health failure was ignored.'
        } catch { if ($_.Exception.Message -notmatch 'previous package was restored: .*post-update health check') { throw } }
    } finally { $env:NEXROUTE_UPDATE_FORCE_HEALTH_FAILURE=$priorFlag }
    Assert-Baseline

    # End only the disposable child after real journal creation and a partial
    # copy. No crash switch or alternative verification path ships in NexRoute.
    $child=Join-Path $work 'interrupt.ps1'
    @'
param($DriverPath,$InstallPath,$CandidatePath,$NewVersion)
$ErrorActionPreference='Stop'
. $DriverPath -Mode Status -Root $InstallPath -Json | Out-Null
Invoke-NrRuntimeLock073 -Root $InstallPath -Action {
    $old=Get-NexRouteCurrentVersion
    $backup=New-NexRouteBackup -FromVersion $old -ToVersion $NewVersion
    $null=Start-NexRouteFileChange -JournalPath (Join-Path $backupRoot 'pending-update.json') -Backup $backup -FromVersion $old -ToVersion $NewVersion
    foreach ($name in @('.service/version.txt','.service/next/nexroute-package-inventory.ps1')) {
        Copy-Item -LiteralPath (Join-Path $CandidatePath $name) -Destination (Join-Path $InstallPath $name) -Force
    }
    [Environment]::Exit(91)
}
'@ | Set-Content -LiteralPath $child -Encoding UTF8
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=Join-Path $PSHOME 'pwsh.exe'
    $info.UseShellExecute=$false
    foreach ($arg in @('-NoProfile','-NonInteractive','-File',$child,$driver,$installed,$stage,$target)) { $info.ArgumentList.Add($arg) }
    $process=[Diagnostics.Process]::Start($info)
    try {
        if (-not $process.WaitForExit(90000)) { $process.Kill(); $process.WaitForExit(); throw 'Interruption fixture timed out.' }
        $code=$process.ExitCode
    } finally { $process.Dispose() }
    if ($code -ne 91 -or (Get-NexRouteCurrentVersion) -ne $target -or
        -not (Test-Path -LiteralPath (Join-Path $backupRoot 'pending-update.json'))) { throw 'Did not reach the interruption checkpoint.' }
    $status=(& $driver -Mode Status -Root $installed -Json | Select-Object -Last 1) | ConvertFrom-Json
    if ($status.CurrentVersion -ne $baseline) { throw 'A fresh updater invocation did not recover the baseline.' }
    Assert-Baseline
    $report=[ordered]@{
        schemaVersion=1;status='passed';fromVersion=$baseline;toVersion=$target;fromSha256=$baselineHash;toSha256=$digest.sha256
        scope='file-transaction';candidateAttestationTested=$false;baselineFilesCompared=$original.Count
        preservedFiles=$preserve;inventoryTamperingRejected=$true;idempotent=$true;manualRollback=$true
        forcedHealthRollback=$true;childExitCode=91;interruptionRecovered=$true
    }
    if ($OutputPath) { $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $OutputPath -Encoding UTF8 }
    [pscustomobject]$report
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop }
}
