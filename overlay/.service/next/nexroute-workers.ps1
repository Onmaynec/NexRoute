Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-NrWorkerId {
    param([Parameter(Mandatory)][string]$ServiceId)
    $id = ($ServiceId.Trim().ToLowerInvariant() -replace '[^a-z0-9._-]','-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($id)) { throw 'Service worker id is empty.' }
    return $id
}

function Get-NrWorkerRuntimeDirectory {
    param([Parameter(Mandatory)][string]$Root)
    $path = Join-Path $Root '.service/workers'
    foreach ($candidate in @($Root,(Join-Path $Root '.service'),$path)) {
        if ((Test-Path -LiteralPath $candidate) -and ((Get-Item -LiteralPath $candidate -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Worker state directory must not be a reparse point.'
        }
    }
    if (-not (Test-Path -LiteralPath $path -PathType Container)) { New-Item -ItemType Directory -Path $path -Force | Out-Null }
    return $path
}

function Get-NrWorkerStatePath {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$ServiceId)
    return Join-Path (Get-NrWorkerRuntimeDirectory -Root $Root) ((ConvertTo-NrWorkerId $ServiceId) + '.json')
}

function Write-NrWorkerState {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][hashtable]$State)
    $path = Get-NrWorkerStatePath -Root $Root -ServiceId ([string]$State.serviceId)
    $temporary = $path + '.tmp-' + [guid]::NewGuid().ToString('N')
    try {
        if ((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Worker state file is a reparse point.' }
        $State.revision=[guid]::NewGuid().ToString('N')
        [IO.File]::WriteAllText($temporary,($State | ConvertTo-Json -Depth 12),(New-Object Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temporary -Destination $path -Force
    } finally { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
    return $path
}

function Read-NrWorkerState {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$ServiceId)
    $path = Get-NrWorkerStatePath -Root $Root -ServiceId $ServiceId
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try {
        if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point.' }
        return Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch { throw "Worker state is invalid: $path" }
}

function Get-NrWorkerStates {
    param([Parameter(Mandatory)][string]$Root)
    $states = New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in @(Get-ChildItem -LiteralPath (Get-NrWorkerRuntimeDirectory -Root $Root) -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        try {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse point.' }
            $state=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $state -or (ConvertTo-NrWorkerId ([string]$state.serviceId)) -ne $file.BaseName -or
                [string]$state.status -notin @('running','stopped','failed','identity-unverified') -or
                $null -eq $state.strategy -or $null -eq $state.generation -or $null -eq $state.pid -or
                [int]$state.generation -lt 0 -or [int]$state.pid -lt 0) { throw 'Invalid worker state.' }
            $states.Add($state)
        } catch {
            # Preserve corrupt bytes for recovery, never infer ownership from them.
            $states.Add([pscustomobject]@{serviceId=$file.BaseName;strategy='';pid=0;generation=0;status='state-invalid';lastErrorCode='NR-WORKER-STATE'})
        }
    }
    return $states.ToArray()
}

function Get-NrWorkerProcessIdentity {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$State)
    $pidValue=0
    try { $pidValue=[int]$State.pid } catch { }
    if ($pidValue -le 0) { return [pscustomobject]@{ status='exited'; pid=$pidValue; reason='invalid-pid' } }
    $process=$null
    try {
        $process=Get-Process -Id $pidValue -ErrorAction Stop
    } catch {
        # No process with this PID: the child has already exited.
        if ($_.FullyQualifiedErrorId -like '*NoProcessFound*' -or
            $_.FullyQualifiedErrorId -like '*ProcessNotFound*' -or
            $_.Exception -is [ArgumentException]) {
            return [pscustomobject]@{status='exited';pid=$pidValue;reason='not-found'}
        }
        return [pscustomobject]@{status='unverified';pid=$pidValue;reason='process-lookup-failed'}
    }
    try {
        if ($process.HasExited) { return [pscustomobject]@{status='exited';pid=$pidValue;reason='exited'} }
        $storedStart=[datetime]::MinValue
        $storedValue=$null
        if ($State.PSObject.Properties['processStartedUtc']) { $storedValue=$State.processStartedUtc }
        if ($storedValue -is [datetime]) { $storedStart=$storedValue }
        elseif (-not $storedValue -or -not [DateTime]::TryParse([string]$storedValue,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$storedStart)) {
            return [pscustomobject]@{status='unverified';pid=$pidValue;reason='missing-process-identity'}
        }
        $actualStart=$process.StartTime.ToUniversalTime()
        $distance=[Math]::Abs(($actualStart-$storedStart.ToUniversalTime()).TotalMilliseconds)
        if ($distance -gt $(if($env:OS -eq 'Windows_NT'){0}else{1000})) {
            return [pscustomobject]@{status='mismatch';pid=$pidValue;reason='start-time-mismatch'}
        }
        $expected=[IO.Path]::GetFullPath([string]$State.executable)
        $actual=$process.Path
        if ([string]::IsNullOrWhiteSpace($actual)) {
            try { $actual=[string]$process.MainModule.FileName } catch { }
        }
        if ([string]::IsNullOrWhiteSpace($actual)) {
            return [pscustomobject]@{status='unverified';pid=$pidValue;reason='executable-unavailable'}
        }
        if (-not [string]::Equals([IO.Path]::GetFullPath($actual),$expected,[StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject]@{status='mismatch';pid=$pidValue;reason='executable-mismatch'}
        }
        return [pscustomobject]@{status='verified';pid=$pidValue;reason='start-time-and-executable-match'}
    } catch {
        return [pscustomobject]@{status='unverified';pid=$pidValue;reason='identity-inspection-failed'}
    } finally { if ($process) { $process.Dispose() } }
}

function Test-NrWorkerProcess {
    param([Parameter(Mandatory)][object]$State)
    return (Get-NrWorkerProcessIdentity -State $State).status -eq 'verified'
}

function ConvertTo-NrWorkerArgument072 {
    param([AllowEmptyString()][string]$Value)
    if ($Value.IndexOfAny([char[]]@([char]0,[char]10,[char]13)) -ge 0) {
        throw 'Worker argument contains unsupported control characters.'
    }
    if ($Value -notmatch '[\s"]' -and $Value.Length -gt 0) { return $Value }
    $result='"'
    $slashes=0
    foreach ($char in $Value.ToCharArray()) {
        if ($char -eq [char]92) { $slashes++; continue }
        if ($char -eq [char]34) {
            $result+=('\' * ($slashes*2+1))+'"'
            $slashes=0
            continue
        }
        $result+=('\' * $slashes)+$char
        $slashes=0
    }
    return $result+('\' * ($slashes*2))+'"'
}

function New-NrWorkerStartInfo {
    param([Parameter(Mandatory)][string]$Executable,[Parameter(Mandatory)][string[]]$Arguments,[Parameter(Mandatory)][string]$WorkingDirectory)
    if (-not (Test-Path -LiteralPath $Executable -PathType Leaf)) { throw "Worker executable does not exist: $Executable" }
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = [IO.Path]::GetFullPath($Executable)
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $false
    $info.RedirectStandardError = $false
    # Native ArgumentList avoids platform-specific parsing on PowerShell 7.
    # Windows PowerShell 5.1 / .NET Framework lacks this property, so it
    # uses the Windows command-line quoting fallback.
    if ($info.PSObject.Properties['ArgumentList']) {
        foreach ($argument in $Arguments) { [void]$info.ArgumentList.Add([string]$argument) }
    } else {
        $info.Arguments=(@($Arguments | ForEach-Object { ConvertTo-NrWorkerArgument072 -Value ([string]$_) }) -join ' ')
    }
    return $info
}

function Start-NrServiceWorker {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$ServiceId,
        [Parameter(Mandatory)][string]$Strategy,
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string[]]$Arguments,
        [string[]]$FilterTokens = @(),
        [int]$Generation = 1,
        [int]$ConsecutiveFailovers = 0,
        [string]$CooldownUntilUtc = ''
    )
    $workerId = ConvertTo-NrWorkerId $ServiceId
    $runtime = Get-NrWorkerRuntimeDirectory -Root $Root
    $logs = Join-Path $runtime 'logs'
    if ((Test-Path -LiteralPath $logs) -and ((Get-Item -LiteralPath $logs -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Worker log directory is a reparse point.' }
    New-Item -ItemType Directory -Path $logs -Force | Out-Null
    $stdout = Join-Path $logs ($workerId + '.stdout.log')
    $stderr = Join-Path $logs ($workerId + '.stderr.log')
    foreach ($logPath in @($stdout,$stderr)) {
        if ((Test-Path -LiteralPath $logPath) -and ((Get-Item -LiteralPath $logPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Worker log file is a reparse point.' }
    }

    $existing = Read-NrWorkerState -Root $Root -ServiceId $ServiceId
    if ($existing -and [string]$existing.status -ne 'stopped') {
        $identity=Get-NrWorkerProcessIdentity -State $existing
        if ($identity.status -ne 'exited') {
            throw "Worker for '$ServiceId' already owns PID $($existing.pid) (identity: $($identity.status)); refusing to launch a duplicate."
        }
    }

    $process = [Diagnostics.Process]::new()
    $launched=$false
    try {
    $process.StartInfo = New-NrWorkerStartInfo -Executable $Executable -Arguments $Arguments -WorkingDirectory $Root
    if (-not $process.Start()) { throw "Failed to start worker for '$ServiceId'." }
    $launched=$true
    $null=$process.Handle
    $processStartUtc=$process.StartTime.ToUniversalTime().ToString('o')

    $metadata = "{0} START service={1} strategy={2} pid={3} generation={4}{5}" -f [DateTime]::UtcNow.ToString('o'),$ServiceId,$Strategy,$process.Id,$Generation,[Environment]::NewLine
    [IO.File]::WriteAllText($stdout,$metadata,(New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($stderr,'',(New-Object Text.UTF8Encoding($false)))

    $state = [ordered]@{
        schemaVersion=1; workerId=$workerId; serviceId=$ServiceId; strategy=$Strategy; executable=$Executable
        arguments=@($Arguments); filterTokens=@($FilterTokens); pid=$process.Id; generation=$Generation
        startedUtc=[DateTime]::UtcNow.ToString('o'); processStartedUtc=$processStartUtc
        lastHealthyUtc=$null; consecutiveFailures=0; healthyCycles=0
        consecutiveFailovers=$ConsecutiveFailovers; cooldownUntilUtc=$CooldownUntilUtc
        status='running'
        stdout=$stdout; stderr=$stderr
    }
    Write-NrWorkerState -Root $Root -State $state | Out-Null
    return [pscustomobject]$state
    } catch {
        $failure=$_.Exception.Message
        if ($launched) {
            try {
                if (-not $process.HasExited) { $process.Kill(); if (-not $process.WaitForExit(5000)) { throw 'Process did not exit.' } }
            } catch { throw "Worker registration failed: $failure; compensating stop failed: $($_.Exception.Message)" }
        }
        throw "Worker registration failed: $failure"
    } finally { $process.Dispose() }
}

function Stop-NrServiceWorker {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$ServiceId,[int]$TimeoutSeconds=5)
    $state = Read-NrWorkerState -Root $Root -ServiceId $ServiceId
    if (-not $state) { return $false }
    if ([string]$state.status -eq 'stopped') { return $true }
    $identity=Get-NrWorkerProcessIdentity -State $state
    if ($identity.status -in @('unverified','mismatch')) {
        # Fail closed. A PID is not an ownership token: never terminate a
        # process whose start time and executable do not match our record.
        $unsafe=@{}
        foreach($property in $state.PSObject.Properties){$unsafe[$property.Name]=$property.Value}
        $unsafe.status='identity-unverified'
        $unsafe.lastErrorCode='NR-WORKER-IDENTITY'
        Write-NrWorkerState -Root $Root -State $unsafe | Out-Null
        return $false
    }
    if ($identity.status -eq 'verified') {
        $process=$null
        try {
            $process=Get-Process -Id ([int]$state.pid) -ErrorAction Stop
            if (-not $process.HasExited) {
                # The held handle pins the process being inspected and terminated.
                $null=$process.Handle
                $started=Get-NrWorkerStateValue072 $state 'processStartedUtc'
                $expectedStart=if ($started -is [datetime]) {$started}else{[datetime]::Parse([string]$started,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)}
                if ([Math]::Abs(($process.StartTime.ToUniversalTime()-$expectedStart.ToUniversalTime()).TotalMilliseconds) -gt $(if($env:OS -eq 'Windows_NT'){0}else{1000}) -or
                    -not [string]::Equals([IO.Path]::GetFullPath($process.Path),[IO.Path]::GetFullPath([string]$state.executable),[StringComparison]::OrdinalIgnoreCase)) { return $false }
                [void]$process.CloseMainWindow()
                if (-not $process.WaitForExit(([Math]::Max(1,$TimeoutSeconds))*1000)) {
                    $process.Kill()
                }
                if (-not $process.WaitForExit(5000)) { throw 'Owned worker did not stop.' }
            }
        } finally { if($process){$process.Dispose()} }
    }
    $newState = @{}
    foreach ($property in $state.PSObject.Properties) { $newState[$property.Name] = $property.Value }
    $newState.status='stopped'; $newState.stoppedUtc=[DateTime]::UtcNow.ToString('o')
    Write-NrWorkerState -Root $Root -State $newState | Out-Null
    return $true
}

function Assert-NrWorkerFilterIsolation {
    param([Parameter(Mandatory)][object[]]$Plans)
    $owners=@{}
    $services=@{}
    foreach ($plan in $Plans) {
        $serviceId=ConvertTo-NrWorkerId ([string]$plan.serviceId)
        if ($services.ContainsKey($serviceId)) {
            throw "Duplicate normalized worker service id: $serviceId"
        }
        $services[$serviceId]=$true
        foreach ($token in @($plan.filterTokens)) {
            $normalized=([string]$token).Trim().ToLowerInvariant()
            if (-not $normalized) { continue }
            if ($owners.ContainsKey($normalized)) { throw "Worker filter collision '$normalized' between '$($owners[$normalized])' and '$($plan.serviceId)'." }
            $owners[$normalized]=[string]$plan.serviceId
        }
    }
    return $true
}

function Start-NrWorkerSet {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][object[]]$Plans)
    Assert-NrWorkerFilterIsolation -Plans $Plans | Out-Null
    $started=New-Object 'System.Collections.Generic.List[object]'
    try {
        foreach ($plan in $Plans) {
            $started.Add((Start-NrServiceWorker -Root $Root -ServiceId $plan.serviceId -Strategy $plan.strategy -Executable $plan.executable -Arguments ([string[]]$plan.arguments) -FilterTokens ([string[]]$plan.filterTokens)))
        }
        return $started.ToArray()
    } catch {
        foreach ($worker in $started) { try { Stop-NrServiceWorker -Root $Root -ServiceId $worker.serviceId | Out-Null } catch { } }
        throw
    }
}

function Get-NrWorkerStateValue072 {
    param($State,[Parameter(Mandatory)][string]$Name,$Default=$null)
    if ($null -eq $State) { return $Default }
    if ($State -is [System.Collections.IDictionary]) {
        if ($State.Contains($Name)) { return $State[$Name] }
        return $Default
    }
    $property=$State.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $Default
}

function Get-NrWorkerCooldown072 {
    param($State)
    $text=Get-NrWorkerStateValue072 $State 'cooldownUntilUtc' ''
    if (-not $text) { return $false }
    $until=[datetime]::MinValue
    if ($text -is [datetime]) { $until=$text }
    elseif (-not [DateTime]::TryParse([string]$text,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$until)) { return $false }
    return [DateTime]::UtcNow -lt $until.ToUniversalTime()
}

function ConvertTo-NrWorkerMutable080 {
    param([Parameter(Mandatory)]$State)
    $mutable=@{}
    foreach ($property in $State.PSObject.Properties) { $mutable[$property.Name]=$property.Value }
    return $mutable
}

function Invoke-NrWorkerTransition080 {
    param([string]$Root,$Snapshot,[bool]$Passed,[scriptblock]$ResolveReplacement,[int]$FailureThreshold,[int]$CooldownSeconds,[int]$MaximumCooldownSeconds,[int]$MaximumFailovers)
    $state=Read-NrWorkerState -Root $Root -ServiceId ([string]$Snapshot.serviceId)
    if (-not $state -or $state.status -ne $Snapshot.status -or $state.pid -ne $Snapshot.pid -or $state.generation -ne $Snapshot.generation -or
        (Get-NrWorkerStateValue072 $state 'revision' '') -ne (Get-NrWorkerStateValue072 $Snapshot 'revision' '')) {
        return [pscustomobject]@{serviceId=$Snapshot.serviceId;action='stale-probe-discarded'}
    }
    $identity=Get-NrWorkerProcessIdentity -State $state
    $mutable=ConvertTo-NrWorkerMutable080 $state
    if ($identity.status -notin @('verified','exited')) {
        $mutable.status='identity-unverified'; $mutable.lastErrorCode='NR-WORKER-IDENTITY'
        Write-NrWorkerState -Root $Root -State $mutable | Out-Null
        return [pscustomobject]@{serviceId=$state.serviceId;action='identity-unverified';pid=$state.pid;reason=$identity.reason}
    }
    if ($state.status -eq 'running' -and $identity.status -eq 'verified' -and $Passed) {
        $mutable.consecutiveFailures=0
        $mutable.healthyCycles=[int](Get-NrWorkerStateValue072 $state 'healthyCycles' 0)+1
        $mutable.lastHealthyUtc=[DateTime]::UtcNow.ToString('o')
        $mutable.lastErrorCode=$null
        if ($mutable.healthyCycles -ge 3) { $mutable.consecutiveFailovers=0; $mutable.cooldownUntilUtc='' }
        Write-NrWorkerState -Root $Root -State $mutable | Out-Null
        return [pscustomobject]@{serviceId=$state.serviceId;action='healthy';pid=$state.pid;strategy=$state.strategy}
    }
    if ($state.status -eq 'running') {
        $mutable.healthyCycles=0
        $mutable.consecutiveFailures=[int](Get-NrWorkerStateValue072 $state 'consecutiveFailures' 0)+1
        $mutable.lastErrorCode=if ($identity.status -eq 'exited') {'NR-WORKER-EXITED'}else{'NR-WORKER-PROBE'}
        Write-NrWorkerState -Root $Root -State $mutable | Out-Null
        if ($mutable.consecutiveFailures -lt $FailureThreshold) { return [pscustomobject]@{serviceId=$state.serviceId;action='failure-recorded';pid=$state.pid;strategy=$state.strategy} }
    }
    if (Get-NrWorkerCooldown072 -State $state) { return [pscustomobject]@{serviceId=$state.serviceId;action='cooldown';pid=$state.pid;strategy=$state.strategy} }
    $count=[int](Get-NrWorkerStateValue072 $state 'consecutiveFailovers' 0)
    if (-not (Stop-NrServiceWorker -Root $Root -ServiceId ([string]$state.serviceId))) { return [pscustomobject]@{serviceId=$state.serviceId;action='identity-unverified';pid=$state.pid;reason='stop-refused'} }
    $halted=Read-NrWorkerState -Root $Root -ServiceId ([string]$state.serviceId)
    $failed=ConvertTo-NrWorkerMutable080 $halted
    $failed.pid=0
    if ($count -ge $MaximumFailovers) {
        $failed.status='failed'; $failed.lastErrorCode='NR-WORKER-FAILOVER-LIMIT'; $failed.cooldownUntilUtc=''
        Write-NrWorkerState -Root $Root -State $failed | Out-Null
        return [pscustomobject]@{serviceId=$state.serviceId;action='failover-limit';pid=$state.pid;strategy=$state.strategy}
    }
    $count++
    $factor=[Math]::Pow(2,[Math]::Min(4,[Math]::Max(0,$count-1)))
    $seconds=[int][Math]::Min($MaximumCooldownSeconds,$CooldownSeconds*$factor)
    $cooldown=if($seconds -gt 0){[DateTime]::UtcNow.AddSeconds($seconds).ToString('o')}else{''}
    try {
        $replacement=& $ResolveReplacement $state
        if (-not $replacement) {
            $failed.status='failed'; $failed.lastErrorCode='NR-WORKER-NO-FALLBACK'
            Write-NrWorkerState -Root $Root -State $failed | Out-Null
            return [pscustomobject]@{serviceId=$state.serviceId;action='stopped-no-replacement';pid=$state.pid;strategy=$state.strategy}
        }
        $args=@{Root=$Root;ServiceId=[string]$state.serviceId;Strategy=[string]$replacement.strategy;Executable=[string]$replacement.executable;Arguments=[string[]]$replacement.arguments;FilterTokens=[string[]]$replacement.filterTokens;Generation=([int]$state.generation+1);ConsecutiveFailovers=$count;CooldownUntilUtc=$cooldown}
        $next=Start-NrServiceWorker @args
        return [pscustomobject]@{serviceId=$state.serviceId;action='failover';oldPid=$state.pid;newPid=$next.pid;oldStrategy=$state.strategy;newStrategy=$next.strategy;generation=$next.generation;cooldownSeconds=$seconds}
    } catch {
        $failed.status='failed'; $failed.consecutiveFailovers=$count; $failed.cooldownUntilUtc=$cooldown
        $failed.lastErrorCode=if($count -ge $MaximumFailovers){'NR-WORKER-FAILOVER-LIMIT'}else{'NR-WORKER-RESTART'}
        Write-NrWorkerState -Root $Root -State $failed | Out-Null
        return [pscustomobject]@{serviceId=$state.serviceId;action='restart-failed';pid=$state.pid;errorCode=$failed.lastErrorCode}
    }
}

function Invoke-NrWorkerSupervisorCycle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][scriptblock]$Probe,
        [Parameter(Mandatory)][scriptblock]$ResolveReplacement,
        [ValidateRange(1,100)][int]$FailureThreshold=3,
        [ValidateRange(0,3600)][int]$CooldownSeconds=30,
        [ValidateRange(0,3600)][int]$MaximumCooldownSeconds=300,
        [ValidateRange(1,20)][int]$MaximumFailovers=3,
        [switch]$LockTransitions
    )
    $events=New-Object 'System.Collections.Generic.List[object]'
    $states=@(Get-NrWorkerStates -Root $Root | Where-Object { $_.status -eq 'running' -or ($_.status -eq 'failed' -and (Get-NrWorkerStateValue072 $_ 'lastErrorCode' '') -eq 'NR-WORKER-RESTART') })
    foreach ($snapshot in $states) {
        $passed=$false
        if ($snapshot.status -eq 'running' -and (Get-NrWorkerProcessIdentity -State $snapshot).status -eq 'verified') {
            try { $passed=[bool](& $Probe $snapshot) } catch { $passed=$false }
        }
        $action={ Invoke-NrWorkerTransition080 -Root $Root -Snapshot $snapshot -Passed $passed -ResolveReplacement $ResolveReplacement -FailureThreshold $FailureThreshold -CooldownSeconds $CooldownSeconds -MaximumCooldownSeconds $MaximumCooldownSeconds -MaximumFailovers $MaximumFailovers }
        try {
            $event=if ($LockTransitions) { Invoke-NrRuntimeLock073 -Root $Root -Action $action } else { & $action }
            if ($event) { $events.Add($event) }
        } catch { $events.Add([pscustomobject]@{serviceId=$snapshot.serviceId;action='transition-failed';errorCode='NR-WORKER-TRANSITION'}) }
    }
    return $events.ToArray()
}

function Stop-NrWorkerSet {
    param([Parameter(Mandatory)][string]$Root)
    $failures=New-Object 'System.Collections.Generic.List[string]'
    foreach ($state in @(Get-NrWorkerStates -Root $Root | Where-Object { $_.status -ne 'stopped' })) {
        if ($state.status -eq 'state-invalid') { $failures.Add("Corrupt worker state: $($state.serviceId)"); continue }
        try {
            if (-not (Stop-NrServiceWorker -Root $Root -ServiceId ([string]$state.serviceId))) { $failures.Add("Worker identity unverified: $($state.serviceId)") }
        } catch { $failures.Add("Worker stop failed: $($state.serviceId)") }
    }
    if ($failures.Count) { throw ($failures -join '; ') }
}
