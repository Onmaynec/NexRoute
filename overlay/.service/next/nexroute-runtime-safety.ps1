Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# The same installation-scoped lock is used by worker host, updater and tray.
function Invoke-NrRuntimeLock073 {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][scriptblock]$Action,[int]$TimeoutMs=10000)
    $canonical=[IO.Path]::GetFullPath($Root).TrimEnd('\','/').ToLowerInvariant()
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($canonical))).Replace('-','') }
    finally { $sha.Dispose() }
    $mutex=[Threading.Mutex]::new($false,('Global\NexRoute.WorkerOperation.'+$hash.Substring(0,24)))
    $owns=$false
    try {
        try { $owns=$mutex.WaitOne($TimeoutMs) }
        catch [Threading.AbandonedMutexException] { $owns=$true }
        if (-not $owns) { throw 'NexRoute runtime is busy; retry after the active operation finishes.' }
        & $Action
    } finally {
        if ($owns) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Test-NrOwnedServiceCommand073 {
    param([Parameter(Mandatory)][string]$Root,[AllowEmptyString()][string]$Command)
    $expected=[IO.Path]::GetFullPath((Join-Path $Root 'bin/winws.exe'))
    $commandLine=$Command.Trim()
    if ($commandLine.StartsWith('"')) {
        $end=$commandLine.IndexOf('"',1)
        if ($end -lt 1 -or ($commandLine.Length -gt ($end+1) -and -not [char]::IsWhiteSpace($commandLine[$end+1]))) { return $false }
        $executable=$commandLine.Substring(1,$end-1)
    } else {
        # Unquoted whitespace is ambiguous to the Windows service manager.
        $executable=($commandLine -split '\s+',2)[0]
    }
    if (-not [IO.Path]::IsPathRooted($executable)) { return $false }
    try { return [string]::Equals([IO.Path]::GetFullPath($executable),$expected,[StringComparison]::OrdinalIgnoreCase) }
    catch { return $false }
}

function Get-NrOwnedService073 {
    param([Parameter(Mandatory)][string]$Root,[string]$Name='zapret',[switch]$RequireOwnership)
    if ($env:OS -ne 'Windows_NT') { return $null }
    if ($Name -notmatch '^(zapret|NexRoute_[A-Za-z0-9_]+)$') { throw 'Unsupported NexRoute service name.' }
    $service=Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $Name) -ErrorAction Stop
    if (-not $service) { return $null }
    if (-not (Test-NrOwnedServiceCommand073 -Root $Root -Command ([string]$service.PathName))) {
        if ($RequireOwnership) { throw "Service '$Name' belongs to another installation or its ownership cannot be verified." }
        return $null
    }
    return $service
}

function Get-NrOwnedEngineProcesses073 {
    param([Parameter(Mandatory)][string]$Root)
    if ($env:OS -ne 'Windows_NT') { return }
    $expected=[IO.Path]::GetFullPath((Join-Path $Root 'bin/winws.exe'))
    foreach ($process in @(Get-Process -Name winws -ErrorAction SilentlyContinue)) {
        try {
            if ($process.HasExited -or -not $process.Path) { continue }
            if (-not [string]::Equals([IO.Path]::GetFullPath($process.Path),$expected,[StringComparison]::OrdinalIgnoreCase)) { continue }
            [pscustomobject]@{pid=$process.Id;executable=$expected;processStartedUtc=$process.StartTime.ToUniversalTime().ToString('o')}
        } catch { continue }
        finally { $process.Dispose() }
    }
}

function Stop-NrOwnedEngineProcess073 {
    param([Parameter(Mandatory)]$Identity)
    $process=$null
    try {
        $process=Get-Process -Id ([int]$Identity.pid) -ErrorAction Stop
        if ($process.HasExited) { return }
        # Open a process handle before inspecting and acting, so PID reuse
        # cannot redirect the termination to another process.
        $null=$process.Handle
        $expectedStart=if ($Identity.processStartedUtc -is [datetime]) { $Identity.processStartedUtc } else { [datetime]::Parse([string]$Identity.processStartedUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) }
        if ($process.StartTime.ToUniversalTime() -ne $expectedStart.ToUniversalTime() -or
            -not [string]::Equals($process.Path,[string]$Identity.executable,[StringComparison]::OrdinalIgnoreCase)) {
            throw 'NexRoute engine identity changed; refusing to terminate.'
        }
        $process.Kill()
        if (-not $process.WaitForExit(5000)) { throw 'NexRoute engine did not stop.' }
    } catch {
        if ($null -eq $process -and $_.FullyQualifiedErrorId -like '*NoProcessFound*') { return }
        throw
    } finally { if ($process) { $process.Dispose() } }
}

function Stop-NrOwnedLegacyServices073 {
    param([Parameter(Mandatory)][string]$Root,[switch]$Remove)
    if ($env:OS -ne 'Windows_NT') { return }
    foreach ($entry in @(Get-CimInstance Win32_Service -Filter "Name='zapret' OR Name LIKE 'NexRoute[_]%'" -ErrorAction Stop)) {
        $name=[string]$entry.Name
        if (-not (Get-NrOwnedService073 -Root $Root -Name $name)) { continue }
        $service=Get-Service -Name $name -ErrorAction Stop
        if ($service.Status -ne 'Stopped') {
            # Re-check the service executable just before acting.
            Get-NrOwnedService073 -Root $Root -Name $name -RequireOwnership | Out-Null
            Stop-Service -InputObject $service -ErrorAction Stop
            $service.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(10))
        }
        $service.Dispose()
        if ($Remove) {
            Get-NrOwnedService073 -Root $Root -Name $name -RequireOwnership | Out-Null
            & sc.exe delete $name | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Could not remove owned service '$name'." }
        }
    }
}

function Stop-NrOwnedRuntime073 {
    param([Parameter(Mandatory)][string]$Root,[switch]$Remove)
    if ($env:OS -ne 'Windows_NT') { return }
    # Stop registered workers through their ownership contract first.
    if (Get-Command Get-NrWorkerStates -ErrorAction SilentlyContinue) {
        $states=@(Get-NrWorkerStates -Root $Root)
        $expected=[IO.Path]::GetFullPath((Join-Path $Root 'bin/winws.exe'))
        $failures=New-Object 'System.Collections.Generic.List[string]'
        foreach ($state in $states) {
            if ($state.status -eq 'state-invalid') { $failures.Add("Corrupt worker state: $($state.serviceId)"); continue }
            if ($state.status -eq 'stopped') { continue }
            try {
                if (-not [string]::Equals([IO.Path]::GetFullPath([string]$state.executable),$expected,[StringComparison]::OrdinalIgnoreCase) -or
                    (Get-NrWorkerProcessIdentity -State $state).status -notin @('verified','exited')) { $failures.Add("Worker ownership unverified: $($state.serviceId)"); continue }
                if (-not (Stop-NrServiceWorker -Root $Root -ServiceId $state.serviceId)) { $failures.Add("Worker ownership unverified: $($state.serviceId)") }
            } catch { $failures.Add("Worker stop failed: $($state.serviceId)") }
        }
        if ($failures.Count) { throw ($failures -join '; ') }
    }
    Stop-NrOwnedLegacyServices073 -Root $Root -Remove:$Remove
    foreach ($identity in @(Get-NrOwnedEngineProcesses073 -Root $Root)) { Stop-NrOwnedEngineProcess073 -Identity $identity }
}

function Invoke-NrOwnedServiceAction073 {
    param([Parameter(Mandatory)][string]$Root,[ValidateSet('Start','Stop','Restart','Remove','PrepareInstall','InstallLegacy')][string]$Action)
    Invoke-NrRuntimeLock073 -Root $Root -Action {
        if ($Action -in @('Start','Restart','PrepareInstall','InstallLegacy')) {
            $service=Get-NrOwnedService073 -Root $Root -RequireOwnership
            if (-not $service -and $Action -notin @('PrepareInstall','InstallLegacy')) { throw 'The owned NexRoute legacy service is not installed.' }
        }
        if ($Action -in @('Stop','Restart','Remove','PrepareInstall','InstallLegacy')) {
            Stop-NrOwnedRuntime073 -Root $Root -Remove:($Action -in @('Remove','PrepareInstall','InstallLegacy'))
        }
        if ($Action -eq 'InstallLegacy') {
            if ([string]::IsNullOrWhiteSpace($env:NEXROUTE_LEGACY_ARGUMENTS)) { throw 'Missing legacy service arguments.' }
            $binary='"'+[IO.Path]::GetFullPath((Join-Path $Root 'bin/winws.exe'))+'" '+$env:NEXROUTE_LEGACY_ARGUMENTS
            New-Service -Name zapret -BinaryPathName $binary -DisplayName zapret -StartupType Automatic -Description 'NexRoute route control service' -ErrorAction Stop | Out-Null
            Get-NrOwnedService073 -Root $Root -RequireOwnership | Out-Null
            Start-Service -Name zapret -ErrorAction Stop
        }
        if ($Action -in @('Start','Restart')) {
            Get-NrOwnedService073 -Root $Root -RequireOwnership | Out-Null
            Start-Service -Name zapret -ErrorAction Stop
        }
    }
}

# Scheduled actions are installation-owned only when the executable, arguments
# and working directory all match. A recognizable task name is not ownership.
function Test-NrOwnedTask080 {
    param($Task,[string]$Executable,[string]$Arguments,[string]$Root)
    if (-not $Task -or @($Task.Actions).Count -ne 1) { return $false }
    try {
        $action=@($Task.Actions)[0]
        return ([IO.Path]::GetFullPath([string]$action.Execute) -ieq [IO.Path]::GetFullPath($Executable) -and
            [IO.Path]::GetFullPath([string]$action.WorkingDirectory) -ieq [IO.Path]::GetFullPath($Root) -and
            [string]$action.Arguments -ceq $Arguments)
    } catch { return $false }
}

function Get-NrInstallationTaskName080 {
    param([string]$Root,[string]$Prefix)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $key=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Root).TrimEnd([char[]]'\/').ToLowerInvariant()))).Replace('-','').Substring(0,16) }
    finally { $sha.Dispose() }
    return ($Prefix+' '+$key)
}

# Read-only shared tray/status contract. A foreign legacy service never grants
# permission to operate on it; worker mode is not restarted as legacy service.
function Get-NrRuntimeStatus090 {
    param([Parameter(Mandatory)][string]$Root)
    $legacy='unknown'; $total=0; $running=0; $unhealthy=0; $active=0; $known=$false
    try {
        $service=Get-CimInstance Win32_Service -Filter "Name='zapret'" -ErrorAction Stop
        $legacy=if(-not $service){'missing'}elseif(-not(Test-NrOwnedServiceCommand073 -Root $Root -Command ([string]$service.PathName))){'foreign'}elseif($service.State -eq 'Running'){'running'}elseif($service.State -eq 'Stopped'){'stopped'}else{'transition'}
        $report=Get-NrWorkerRuntimeReport072 -Root $Root
        $total=[int]$report.total; $running=[int]$report.running; $unhealthy=[int]$report.unhealthy
        $active=$total-[int]$report.stopped
        $known=$true
    } catch { }
    $mode=if(-not $known){'unknown'}elseif($active -gt 0){'workers'}elseif($legacy -eq 'running'){'legacy'}elseif($legacy -eq 'foreign'){'foreign'}elseif($legacy -eq 'transition'){'transition'}else{'inactive'}
    return [pscustomobject]@{
        schemaVersion=1;mode=$mode;legacyState=$legacy;workersTotal=$total;workersRunning=$running;workersUnhealthy=$unhealthy
        canStart=($known -and $active -eq 0 -and $legacy -eq 'stopped')
        canStop=($known -and ($running -gt 0 -or $legacy -eq 'running'))
        canRestart=($known -and $active -eq 0 -and $legacy -eq 'running')
    }
}
