[CmdletBinding()]
param(
    [string]$Root=(Split-Path -Parent $PSScriptRoot),
    [ValidateSet('commit','direct','system','restart','partial','task','foreign','stale','retain')][string]$Scenario='system'
)
# Offline transaction harness for PS 5.1 and 7. No real adapter, resolver or
# scheduled task is changed. Use actual files, provider plans and task checks.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$next=Join-Path $Root 'overlay/.service/next'
foreach ($name in @('runtime-safety','workers','network','dot-bootstrap','dot','dot-snapshot-v2')) {
    . (Join-Path $next ("nexroute-$name.ps1"))
}
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('NexRoute DNS '+[guid]::NewGuid().ToString('N'))
$providers=@(Get-NrDnsProviders)
$logPath=Join-Path $fixture '.service/dot/dnsproxy.log'
$exe=Join-Path $fixture '.service/tools/dnsproxy/0.81.4/bin/dnsproxy.exe'
$oldPlan=@(New-NrDnsProxyArguments -Provider $providers[1] -LogPath $logPath)
$newPlan=@(New-NrDnsProxyArguments -Provider $providers[2] -LogPath $logPath)
$old=[pscustomobject]@{pid=110;executable=$exe;arguments=$oldPlan}
$oldAction=[pscustomobject]@{Execute=$exe;Arguments=(Join-NrDotArguments $oldPlan);WorkingDirectory=$fixture}
$fixtureTask=[pscustomobject]@{TaskName=(Get-NrDotTaskName074 $fixture);TaskPath='\';Actions=@($oldAction);State='Ready'}
if ($Scenario -eq 'foreign') { $oldAction.WorkingDirectory=Split-Path -Parent $fixture }
$sim=@{task=$fixtureTask;running=$old;restores=0;starts=0;stops=0;systemChecks=0;taskWrites=0;switched=$false}
if ($Scenario -eq 'retain') { $sim.task=$null; $sim.running=$null }

function Assert-Fixture {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw "DNS fixture $Scenario failed. $Message" }
}
function Assert-NrDotPlan { param($Root,$Executable,$Arguments) }
function Read-NrDotIdentity074 { param($Root) return $sim.running }
function Get-ScheduledTask { param($TaskPath) if ($sim.task) { return $sim.task } }
function New-ScheduledTaskAction {
    param($Execute,$Argument,$WorkingDirectory)
    return [pscustomobject]@{Execute=$Execute;Arguments=$Argument;WorkingDirectory=$WorkingDirectory}
}
function Set-ScheduledTask {
    param($TaskName,$TaskPath,$Action)
    if ($TaskPath -ne '\' -or $TaskName -ne $fixtureTask.TaskName -or -not $sim.systemChecks) { throw 'Unexpected scheduler mutation.' }
    $sim.task.Actions=@($Action)
    $sim.taskWrites++
    if ($Scenario -eq 'task' -and $sim.taskWrites -eq 1) { throw 'Injected failure after task write.' }
}
function Register-ScheduledTask { throw 'Unexpected task registration.' }
function Unregister-ScheduledTask { throw 'Unexpected task deletion.' }
function Stop-NrDotRuntime {
    param($Root,$Expected,[switch]$KeepTask)
    if (-not $KeepTask -or $Expected -ne $sim.running) { throw 'Unexpected resolver stop.' }
    $sim.stops++
    $sim.running=$null
}
function Start-NrDotRuntime {
    param($Root,$Executable,$Arguments)
    if ($sim.running -or $Executable -ne $exe) { throw 'Unexpected resolver launch.' }
    $sim.starts++
    $plan=if ($sim.starts -eq 1) { $newPlan } else { $oldPlan }
    if ((Join-NrDotArguments $Arguments) -cne (Join-NrDotArguments $plan)) { throw 'Unexpected resolver arguments.' }
    if ($Scenario -eq 'restart' -and $sim.starts -eq 2) { throw 'Injected restart failure.' }
    $sim.running=[pscustomobject]@{pid=(110+$sim.starts);executable=$Executable;arguments=$Arguments}
    return $sim.running
}
function Assert-NrDotListener {
    param($Identity)
    if ($Scenario -eq 'stale' -or $Identity -ne $sim.running) { throw 'Stale resolver identity.' }
}
function Test-NrDotResolver {
    param($Server)
    return [pscustomobject]@{ok=($Scenario -ne 'direct' -or $sim.starts -eq 2)}
}
function Test-NrDotSystemDns {
    $sim.systemChecks++
    return [pscustomobject]@{ok=($Scenario -in @('commit','task') -or ($sim.systemChecks -gt 1 -and $Scenario -notin @('partial','restart')) -or $Scenario -eq 'direct')}
}
$parameters=@{
    Root=$fixture;Provider=$providers[2];Adapters=@([pscustomobject]@{ifIndex=7;Name='Fixture'})
    Executable=$exe;Arguments=$newPlan
    SnapshotReader={ [pscustomobject]@{interfaceIndex=7;serverAddresses=@('192.0.2.1')} }
    LoopbackSetter={ $sim.switched=$true }
    SnapshotRestorer={
        param($Snapshot)
        if ($Snapshot[0].interfaceIndex -ne 7) { throw 'Wrong snapshot.' }
        $sim.restores++
        if ($Scenario -in @('partial','retain')) { throw 'Injected adapter failure.' }
        $sim.switched=$false
    }
}
try {
    $result=$null
    $exception=$null
    try { $result=Invoke-NrDotTransaction @parameters } catch { $exception=$_.Exception.Message }
    $path=Join-Path $fixture '.service/dot/transaction.json'
    if ($Scenario -in @('foreign','stale')) {
        Assert-Fixture ($exception -match 'ownership|Stale resolver') 'Missing preflight error.'
        Assert-Fixture (-not (Test-Path -LiteralPath $path) -and -not $sim.starts -and -not $sim.stops -and -not $sim.taskWrites) 'Preflight had side effects.'
        return [pscustomobject]@{scenario=$Scenario;status='refused'}
    }
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing DNS journal. $exception" }
    $journal=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $expected=if ($Scenario -eq 'commit') { 'committed' } elseif ($Scenario -in @('restart','partial','retain')) { 'rollback-failed' } else { 'rolled-back' }
    Assert-Fixture ($journal.status -eq $expected) "Expected $expected, got $($journal.status). $exception"
    Assert-Fixture (Test-Path -LiteralPath $journal.snapshotPath -PathType Leaf) 'Missing adapter backup.'
    if ($expected -eq 'rollback-failed') {
        Assert-Fixture ($exception -match 'DNS rollback failed') 'Missing partial rollback error.'
        Assert-Fixture ($sim.restores -eq 1) 'Adapter recovery was skipped.'
        if ($Scenario -eq 'restart') {
            Assert-Fixture ($journal.recovery.resolver -eq 'failed' -and $journal.recovery.adapters -eq 'restored') 'Resolver failure masked adapter restore.'
        } elseif ($Scenario -eq 'partial') {
            Assert-Fixture ($journal.recovery.adapters -eq 'failed' -and $journal.recovery.systemProbe -eq 'failed' -and $journal.recovery.resolver -eq 'restored') 'Lost independent failure details.'
        } else {
            Assert-Fixture ($journal.recovery.resolver -eq 'retained' -and $sim.running.pid -eq 111) 'Stranded a loopback adapter.'
        }
    } elseif ($expected -eq 'rolled-back') {
        Assert-Fixture (-not $exception -and -not $result.committed -and $result.runtime.pid -eq 112) 'Original resolver was not relaunched.'
        Assert-Fixture ($sim.stops -eq 2 -and $sim.starts -eq 2 -and -not $sim.switched) 'Incorrect transition order.'
        Assert-Fixture ($journal.recovery.systemProbe -eq 'passed') 'Recovery was not probed.'
        Assert-Fixture (Test-NrDotTask -Root $fixture -Task $sim.task -Identity $old) 'Original task was not preserved.'
        if ($Scenario -eq 'direct') { Assert-Fixture ($sim.restores -eq 0 -and $sim.systemChecks -eq 1) 'Touched adapters before direct verification.' }
        else { Assert-Fixture ($sim.restores -eq 1 -and $sim.systemChecks -eq 2) 'Missing restore or system recheck.' }
        if ($Scenario -eq 'task') { Assert-Fixture ($sim.taskWrites -eq 2) 'Task action was not restored.' }
        else { Assert-Fixture ($sim.taskWrites -eq 0) 'Task was changed before verification.' }
    } else {
        Assert-Fixture ($result.committed -and $sim.starts -eq 1 -and $sim.taskWrites -eq 1 -and $sim.restores -eq 0) 'Commit failed.'
        Assert-Fixture (Test-NrDotTask -Root $fixture -Task $sim.task -Identity $sim.running) 'Wrong logon action.'
    }
    return [pscustomobject]@{scenario=$Scenario;status=$journal.status}
} finally {
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
