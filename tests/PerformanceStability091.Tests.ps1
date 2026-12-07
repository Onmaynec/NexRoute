Describe 'NexRoute 0.9.1 performance and stability' {
    BeforeAll {
        $script:repo=Split-Path -Parent $PSScriptRoot
        $script:modulePath=Join-Path $script:repo 'overlay/.service/next/nexroute-observability-090.ps1'
        . $script:modulePath
        . (Join-Path $script:repo 'overlay/.service/next/nexroute-workers.ps1')
        . (Join-Path $script:repo 'overlay/.service/next/nexroute-runtime-safety.ps1')
        . (Join-Path $script:repo 'overlay/.service/next/nexroute-strategies.ps1')
        . (Join-Path $script:repo 'overlay/.service/next/nexroute-strategy-lab-classic.ps1')
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function Get-CimInstance { param($ClassName,$Filter) } }
    }
    BeforeEach {
        $script:fixture=Join-Path ([IO.Path]::GetTempPath()) ('nr091-'+[guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixture | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $script:fixture -Recurse -Force -ErrorAction SilentlyContinue }

    It 'serializes concurrent writers without dropping accepted records' {
        $path=Join-Path $script:fixture 'parallel.jsonl'
        $jobs=@()
        try {
            foreach($id in 1..2) {
                $jobs+=Start-Job -ScriptBlock {
                    param($Module,$Path,$Worker)
                    $ErrorActionPreference='Stop'
                    . $Module
                    foreach($i in 1..40) {
                        Write-NrBoundedJsonLine090 -Path $Path -Line ('{"id":"'+$Worker+'-'+$i+'"}') -MaximumBytes 8192
                    }
                } -ArgumentList $script:modulePath,$path,$id
            }
            $null=Wait-Job -Job $jobs -Timeout 45
            foreach($job in $jobs) {
                $job.State | Should -Be 'Completed'
                Receive-Job -Job $job -ErrorAction Stop
            }
            $records=@(Get-NrBoundedJsonLines090 -Path $path | ForEach-Object { ($_ | ConvertFrom-Json).id })
            $records.Count | Should -Be 80
            @($records | Sort-Object -Unique).Count | Should -Be 80
        } finally { foreach($job in $jobs) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } }
    }

    It 'rejects a directory at an exact rotation leaf before modifying the active file' {
        $path=Join-Path $script:fixture 'unsafe.jsonl'
        [IO.File]::WriteAllText($path,'{"keep":true}')
        New-Item -ItemType Directory -Path ($path+'.1') | Out-Null
        { Write-NrBoundedJsonLine090 -Path $path -Line '{"new":true}' } | Should -Throw
        [IO.File]::ReadAllText($path) | Should -Be '{"keep":true}'
    }

    It 'rejects linked directories without touching the target' {
        $target=Join-Path $script:fixture 'target'
        $link=Join-Path $script:fixture 'link'
        New-Item -ItemType Directory -Path $target | Out-Null
        $kind=if($env:OS -eq 'Windows_NT'){'Junction'}else{'SymbolicLink'}
        New-Item -ItemType $kind -Path $link -Target $target | Out-Null
        try {
            { Write-NrBoundedJsonLine090 -Path (Join-Path $link 'log.jsonl') -Line '{}' } | Should -Throw
            Test-Path (Join-Path $target 'log.jsonl') | Should -BeFalse
        } finally { [IO.Directory]::Delete($link) }
    }

    It 'keeps only whole records when rotating a historical oversized file' {
        $path=Join-Path $script:fixture 'oversized.jsonl'
        $content=(1..30 | ForEach-Object { '{"n":'+$_+'}' }) -join "`n"
        [IO.File]::WriteAllText($path,($content+"`n"+'{"partial":'))
        Write-NrBoundedJsonLine090 -Path $path -Line '{"n":31}' -MaximumBytes 128
        $records=@(Get-NrBoundedJsonLines090 -Path $path | ForEach-Object { ($_ | ConvertFrom-Json -ErrorAction Stop).n })
        $records[-1] | Should -Be 31
        $records.Count | Should -BeGreaterThan 1
        (Get-Item -LiteralPath ($path+'.1')).Length | Should -BeLessOrEqual 128
    }

    It 'refuses a lab run with active or unverified worker state' {
        Mock Get-NrWorkerStates { [pscustomobject]@{status='identity-unverified'} }
        Mock Get-CimInstance { throw 'must not inspect services' }
        { Get-NrLabRuntimeSnapshot091 -Root $script:fixture } | Should -Throw '*NR-LAB-ACTIVE-WORKERS*'
        Should -Invoke Get-CimInstance -Times 0
    }

    It 'refuses a foreign legacy service before starting a lab run' {
        Mock Get-NrWorkerStates {}
        Mock Get-CimInstance { [pscustomobject]@{Name='zapret';State='Running';PathName='foreign';ProcessId=123} }
        Mock Test-NrOwnedServiceCommand073 { $false }
        { Get-NrLabRuntimeSnapshot091 -Root $script:fixture } | Should -Throw '*NR-LAB-FOREIGN-SERVICE*'
    }

    It 'never restarts a previously stopped service' {
        Mock Get-NrWorkerStates {}
        Mock Get-CimInstance { [pscustomobject]@{Name='zapret';State='Stopped';PathName='owned';ProcessId=0} }
        Mock Test-NrOwnedServiceCommand073 { $true }
        Mock Get-NrOwnedEngineProcesses073 {}
        Mock Stop-NrStrategyRuntime {}
        Mock Invoke-NrOwnedServiceAction073 {}
        Mock Get-NrOwnedService073 { [pscustomobject]@{State='Stopped';PathName='owned'} }
        $snapshot=Get-NrLabRuntimeSnapshot091 -Root $script:fixture
        $snapshot.wasRunning | Should -BeFalse
        Restore-NrLabRuntime091 -Root $script:fixture -Snapshot $snapshot | Should -Be 'restored'
        Should -Invoke Invoke-NrOwnedServiceAction073 -Times 0
    }

    It 'refuses restoration when a service command has changed' {
        Mock Get-NrWorkerStates {}
        Mock Get-CimInstance { [pscustomobject]@{Name='zapret';State='Stopped';PathName='changed';ProcessId=0} }
        Mock Stop-NrStrategyRuntime {}
        Mock Test-NrOwnedServiceCommand073 { $true }
        { Restore-NrLabRuntime091 -Root $script:fixture -Snapshot @{exists=$true;wasRunning=$true;command='original'} } | Should -Throw '*NR-LAB-RESTORE-CHANGED*'
        Should -Invoke Stop-NrStrategyRuntime -Times 0
    }

    It 'requires both desktop interfaces to use the same validated asynchronous status reader' {
        foreach($app in @('Tray','Dashboard')) {
            $source=Get-Content -LiteralPath (Join-Path $script:repo "native/NexRoute.$app/Program.cs") -Raw
            $source | Should -Match 'RuntimeStatus\.Read\(root\)'
            $source | Should -Match 'RuntimeStatus\.SelfTest\(\)'
            $source | Should -Match 'QueueUserWorkItem'
            $source | Should -Match 'RuntimeStatus\.Describe'
        }
        $shared=Get-Content -LiteralPath (Join-Path $script:repo 'native/NexRoute.Shared/RuntimeStatus.cs') -Raw
        $shared | Should -Match 'Environment.SpecialFolder.System'
        $shared | Should -Match 'WaitForExit\(4500\)'
    }
}
