Describe 'NexRoute runtime architecture 0.8.0' {
    BeforeAll {
        $root=Split-Path -Parent $PSScriptRoot
        . (Join-Path $root 'overlay/.service/next/nexroute-workers.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-runtime-safety.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-strategies.ps1')
        function New-NrTestWorker080 {
            param([string]$Id='one',[int]$Failovers=0)
            Write-NrWorkerState -Root $script:fixture -State @{serviceId=$Id;strategy='primary';status='running';pid=0;generation=1;consecutiveFailures=0;consecutiveFailovers=$Failovers;executable=(Get-Process -Id $PID).Path} | Out-Null
        }
    }
    BeforeEach {
        $script:fixture=Join-Path ([IO.Path]::GetTempPath()) ('nr080-'+[guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixture -Force | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $script:fixture -Recurse -Force -ErrorAction SilentlyContinue }

    It 'exhausts the failover budget and never starts another replacement' {
        New-NrTestWorker080 -Failovers 3
        $events=@(Invoke-NrWorkerSupervisorCycle -Root $script:fixture -Probe {$false} -ResolveReplacement {throw 'must not run'} -FailureThreshold 1 -CooldownSeconds 0)
        $events[0].action | Should -Be 'failover-limit'
        $state=Read-NrWorkerState -Root $script:fixture -ServiceId one
        $state.status | Should -Be 'failed'
        $state.lastErrorCode | Should -Be 'NR-WORKER-FAILOVER-LIMIT'
        @(Invoke-NrWorkerSupervisorCycle -Root $script:fixture -Probe {$false} -ResolveReplacement {throw 'must not run'} -FailureThreshold 1).Count | Should -Be 0
    }

    It 'retries failed starts within the same bounded budget' {
        New-NrTestWorker080
        $replacement={param($state) [pscustomobject]@{strategy='secondary';executable=(Join-Path $script:fixture 'missing.exe');arguments=@();filterTokens=@('hostlist:one')}}
        foreach ($attempt in 1..3) {
            $events=@(Invoke-NrWorkerSupervisorCycle -Root $script:fixture -Probe {$false} -ResolveReplacement $replacement -FailureThreshold 1 -CooldownSeconds 0)
            $events[0].action | Should -Be 'restart-failed'
            (Read-NrWorkerState -Root $script:fixture -ServiceId one).consecutiveFailovers | Should -Be $attempt
        }
        (Read-NrWorkerState -Root $script:fixture -ServiceId one).lastErrorCode | Should -Be 'NR-WORKER-FAILOVER-LIMIT'
        @(Invoke-NrWorkerSupervisorCycle -Root $script:fixture -Probe {$false} -ResolveReplacement $replacement -FailureThreshold 1).Count | Should -Be 0
    }

    It 'discards a probe if another operation changes worker revision' {
        New-NrTestWorker080
        Mock Get-NrWorkerProcessIdentity { [pscustomobject]@{status='verified';reason='fixture'} }
        $events=@(Invoke-NrWorkerSupervisorCycle -Root $script:fixture -Probe {
            param($snapshot)
            $state=ConvertTo-NrWorkerMutable080 $snapshot
            $state.status='stopped'
            Write-NrWorkerState -Root $script:fixture -State $state | Out-Null
            $true
        } -ResolveReplacement {throw 'must not run'} -FailureThreshold 1)
        $events[0].action | Should -Be 'stale-probe-discarded'
        (Read-NrWorkerState -Root $script:fixture -ServiceId one).status | Should -Be 'stopped'
    }

    It 'preserves corrupt state while stopping valid neighbors' {
        New-NrTestWorker080 -Id good
        $bad=Get-NrWorkerStatePath -Root $script:fixture -ServiceId bad
        [IO.File]::WriteAllText($bad,'broken')
        { Stop-NrWorkerSet -Root $script:fixture } | Should -Throw '*Corrupt worker state*'
        (Read-NrWorkerState -Root $script:fixture -ServiceId good).status | Should -Be 'stopped'
        [IO.File]::ReadAllText($bad) | Should -Be 'broken'
    }

    It 'kills a newly launched process when state registration fails' {
        $workerScript=Join-Path $script:fixture 'child.ps1'
        'Start-Sleep -Seconds 90' | Set-Content -LiteralPath $workerScript -Encoding ASCII
        $script:capturedPid=0
        Mock Write-NrWorkerState { param($Root,$State) $script:capturedPid=$State.pid; throw 'injected state failure' }
        try {
            { Start-NrServiceWorker -Root $script:fixture -ServiceId one -Strategy primary -Executable (Get-Process -Id $PID).Path -Arguments @('-NoProfile','-File',$workerScript) -FilterTokens @('hostlist:one') } | Should -Throw '*injected state failure*'
            $script:capturedPid | Should -BeGreaterThan 0
            Get-Process -Id $script:capturedPid -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        } finally { if ($script:capturedPid -gt 0) { Stop-Process -Id $script:capturedPid -Force -ErrorAction SilentlyContinue } }
    }

    It 'rejects stale, future, foreign and legacy recommendation evidence' {
        $now=[datetime]::UtcNow
        $run=[pscustomobject]@{createdUtc=$now.AddHours(-1).ToString('o');contextFingerprint='fixture'}
        Test-NrLabEvidenceCurrent080 -Run $run -ContextToken fixture -Now $now | Should -BeTrue
        Test-NrLabEvidenceCurrent080 -Run $run -ContextToken other -Now $now | Should -BeFalse
        $run.createdUtc=$now.AddHours(-25).ToString('o')
        Test-NrLabEvidenceCurrent080 -Run $run -ContextToken fixture -Now $now | Should -BeFalse
        $run.createdUtc=$now.AddMinutes(1).ToString('o')
        Test-NrLabEvidenceCurrent080 -Run $run -ContextToken fixture -Now $now | Should -BeFalse
        Test-NrLabEvidenceCurrent080 -Run ([pscustomobject]@{createdUtc=$now}) -ContextToken fixture -Now $now | Should -BeFalse
    }

    It 'rejects foreign, altered and multi-action scheduled tasks' {
        $exe=Join-Path $script:fixture 'tray.exe'
        $action=[pscustomobject]@{Execute=$exe;Arguments='--root fixture';WorkingDirectory=$script:fixture}
        $task=[pscustomobject]@{Actions=@($action)}
        Test-NrOwnedTask080 -Task $task -Executable $exe -Arguments '--root fixture' -Root $script:fixture | Should -BeTrue
        Test-NrOwnedTask080 -Task $task -Executable $exe -Arguments '--root other' -Root $script:fixture | Should -BeFalse
        $task.Actions=@($action,$action)
        Test-NrOwnedTask080 -Task $task -Executable $exe -Arguments '--root fixture' -Root $script:fixture | Should -BeFalse
        (Get-NrInstallationTaskName080 -Root $script:fixture -Prefix 'NexRoute') | Should -Not -Be (Get-NrInstallationTaskName080 -Root (Join-Path $script:fixture 'other') -Prefix 'NexRoute')
    }
}
