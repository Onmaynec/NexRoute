[CmdletBinding()]
param(
    [ValidateSet('Install','Uninstall','Start','Stop','Status')][string]$Mode='Status',
    [string]$Root,
    [switch]$Json
)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if (-not $Root) { $Root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$Root=[IO.Path]::GetFullPath($Root)
 . (Join-Path $PSScriptRoot 'nexroute-runtime-safety.ps1')
. (Join-Path $PSScriptRoot 'nexroute-workers.ps1')
$legacyTaskName='NexRoute Native Tray'
$taskName=Get-NrInstallationTaskName080 -Root $Root -Prefix $legacyTaskName
$executable=Join-Path $Root '.service/native/NexRoute.Tray.exe'
$arguments='--root '+(ConvertTo-NrWorkerArgument072 -Value $Root)
# Legacy task always quoted the root. Preserve that exact action for migration.
$legacyArguments='--root "'+$Root+'"'

function Test-NrTrayTaskOwned {
    param($Task)
    return ((Test-NrOwnedTask080 -Task $Task -Executable $executable -Arguments $arguments -Root $Root) -or (Test-NrOwnedTask080 -Task $Task -Executable $executable -Arguments $legacyArguments -Root $Root))
}

function Remove-NrOwnedTrayTasks {
    foreach ($name in @($taskName,$legacyTaskName)) {
        $task=Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        if (Test-NrTrayTaskOwned $task) { Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop }
    }
}

function Get-NrTrayProcesses {
    $expected=[IO.Path]::GetFullPath($executable)
    $result=New-Object 'System.Collections.Generic.List[object]'
    foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='NexRoute.Tray.exe'" -ErrorAction SilentlyContinue)) {
        $path=$null
        try { $path=[IO.Path]::GetFullPath([string]$process.ExecutablePath) } catch { }
        if ($path -and $path.Equals($expected,[StringComparison]::OrdinalIgnoreCase)) { $result.Add($process) }
    }
    return $result.ToArray()
}

function Stop-NrTrayProcesses {
    $stopped=0
    foreach ($process in @(Get-NrTrayProcesses)) {
        $held=$null
        try {
            $held=Get-Process -Id ([int]$process.ProcessId) -ErrorAction Stop
            $null=$held.Handle
            if ($held.Path -ine $executable -or [Math]::Abs(($held.StartTime.ToUniversalTime()-([datetime]$process.CreationDate).ToUniversalTime()).TotalMilliseconds) -gt 1) { throw 'Tray process identity changed.' }
            $held.Kill(); if (-not $held.WaitForExit(5000)) { throw 'Tray did not stop.' }; $stopped++
        } finally { if ($held) { $held.Dispose() } }
    }
    return $stopped
}

function Start-NrNativeTray {
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw "Native tray executable is missing: $executable" }
    if (@(Get-NrTrayProcesses).Count -gt 0) { return $false }
    Start-Process -FilePath $executable -ArgumentList $arguments -WorkingDirectory $Root | Out-Null
    return $true
}

function Register-NrNativeTrayTask {
    if ($env:OS -ne 'Windows_NT') { throw 'Native tray installation is supported on Windows only.' }
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw "Native tray executable is missing: $executable" }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    if ([string]::IsNullOrWhiteSpace($identity)) { throw 'Unable to resolve the current Windows user.' }
    $existing=Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($existing -and -not (Test-NrTrayTaskOwned $existing)) { throw 'Tray task name is occupied by a foreign action.' }
    $action=New-ScheduledTaskAction -Execute $executable -Argument $arguments -WorkingDirectory $Root
    $trigger=New-ScheduledTaskTrigger -AtLogOn -User $identity
    $principal=New-ScheduledTaskPrincipal -UserId $identity -LogonType Interactive -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'NexRoute native tray controller and service status monitor.' -Force | Out-Null
    $legacy=Get-ScheduledTask -TaskName $legacyTaskName -ErrorAction SilentlyContinue
    if (Test-NrTrayTaskOwned $legacy) { Unregister-ScheduledTask -TaskName $legacyTaskName -Confirm:$false -ErrorAction Stop }
    return $identity
}

function Get-NrTrayStatus {
    $task=$null
    try { $task=Get-ScheduledTask -TaskName $taskName -ErrorAction Stop } catch { }
    if (-not (Test-NrTrayTaskOwned $task)) { $task=$null }
    if (-not $task) {
        $legacy=Get-ScheduledTask -TaskName $legacyTaskName -ErrorAction SilentlyContinue
        if (Test-NrTrayTaskOwned $legacy) { $task=$legacy }
    }
    $processes=@(Get-NrTrayProcesses)
    return [pscustomobject]@{
        schemaVersion=1
        root=$Root
        executable=$executable
        executableExists=(Test-Path -LiteralPath $executable -PathType Leaf)
        installed=($null -ne $task)
        taskState=$(if ($task) { [string]$task.State } else { 'Missing' })
        running=($processes.Count -gt 0)
        processIds=[int[]]@($processes | ForEach-Object { [int]$_.ProcessId })
    }
}

switch ($Mode) {
    'Install' {
        $user=Register-NrNativeTrayTask
        Stop-NrTrayProcesses | Out-Null
        Start-NrNativeTray | Out-Null
        $result=Get-NrTrayStatus
        $result | Add-Member -NotePropertyName installedFor -NotePropertyValue $user
    }
    'Uninstall' {
        Stop-NrTrayProcesses | Out-Null
        Remove-NrOwnedTrayTasks
        $result=Get-NrTrayStatus
    }
    'Start' {
        Start-NrNativeTray | Out-Null
        $result=Get-NrTrayStatus
    }
    'Stop' {
        Stop-NrTrayProcesses | Out-Null
        $result=Get-NrTrayStatus
    }
    'Status' { $result=Get-NrTrayStatus }
}

if ($Json) { $result | ConvertTo-Json -Depth 8 }
else { $result | Format-List }
