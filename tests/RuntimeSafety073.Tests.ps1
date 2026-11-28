Describe 'NexRoute 0.7.3 runtime safety' {
    BeforeAll {
        $repo=Split-Path -Parent $PSScriptRoot
        . (Join-Path $repo 'overlay/.service/next/nexroute-runtime-safety.ps1')
        . (Join-Path $repo 'overlay/.service/next/nexroute-workers.ps1')
        . (Join-Path $repo 'overlay/.service/next/nexroute-worker-scopes-072.ps1')
        . (Join-Path $repo 'overlay/.service/next/nexroute-update-transaction.ps1')
    }
    BeforeEach {
        $fixture=Join-Path ([IO.Path]::GetTempPath()) ('Nex Route Test '+[guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $fixture '.service/workers') -Force | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue }

    It 'accepts only the exact explicitly quoted installation service executable' {
        $exe=Join-Path $fixture 'bin/winws.exe'
        Test-NrOwnedServiceCommand073 -Root $fixture -Command ('"'+$exe+'" --test') | Should -BeTrue
        Test-NrOwnedServiceCommand073 -Root $fixture -Command ($exe+' --test') | Should -BeFalse
        Test-NrOwnedServiceCommand073 -Root $fixture -Command ('"'+$exe+'.other" --test') | Should -BeFalse
        Test-NrOwnedServiceCommand073 -Root $fixture -Command '"winws.exe" --test' | Should -BeFalse
        Test-NrOwnedServiceCommand073 -Root $fixture -Command ('"'+(Join-Path ($fixture+'-other') 'bin/winws.exe')+'"') | Should -BeFalse
    }

    It 'does not act on a process whose captured identity does not match' {
        $process=Get-Process -Id $PID
        try {
            $identity=[pscustomobject]@{pid=$PID;executable=$process.Path;processStartedUtc=$process.StartTime.ToUniversalTime().AddHours(-1).ToString('o')}
            { Stop-NrOwnedEngineProcess073 -Identity $identity } | Should -Throw '*identity changed*'
        } finally { $process.Dispose() }
    }

    It 'serializes and releases the shared installation lock after failure' {
        { Invoke-NrRuntimeLock073 -Root $fixture -Action { throw 'test failure' } } | Should -Throw '*test failure*'
        Invoke-NrRuntimeLock073 -Root $fixture -Action { Invoke-NrRuntimeLock073 -Root ($fixture+[IO.Path]::DirectorySeparatorChar) -Action { 'released' } } | Should -Be 'released'
    }

    It 'isolates one malformed state while preserving its original bytes' {
        $corrupt=Join-Path $fixture '.service/workers/bad.json'
        '{ broken' | Set-Content -LiteralPath $corrupt
        $before=(Get-FileHash -LiteralPath $corrupt).Hash
        Write-NrWorkerState -Root $fixture -State @{serviceId='healthy';strategy='sample';pid=0;generation=1;status='stopped'} | Out-Null
        $report=Get-NrWorkerRuntimeReport072 -Root $fixture
        $report.total | Should -Be 2
        $report.stopped | Should -Be 1
        ($report.workers | Where-Object serviceId -eq 'bad').status | Should -Be 'state-invalid'
        (Get-FileHash -LiteralPath $corrupt).Hash | Should -Be $before
        { Stop-NrWorkerSet -Root $fixture } | Should -Throw '*Corrupt worker state*'
    }

    It 'records a thrown rollback as rollback-failed' {
        $health=@([pscustomobject]@{name='Internet';ok=$false})
        { Complete-NrUpdateTransaction -Root $fixture -FromVersion '0.7.2' -ToVersion '0.7.3' -HealthResults $health -ControlNodeProbe { [pscustomobject]@{passed=$true} } -Rollback { throw 'restore error' } } | Should -Throw '*rollback also failed*'
        (Get-Content -LiteralPath (Join-Path $fixture '.service/update-handoff.json') -Raw | ConvertFrom-Json).status | Should -Be 'rollback-failed'
    }

    It 'rejects a rollback reply with the wrong restored version' {
        $health=@([pscustomobject]@{name='Internet';ok=$false})
        { Complete-NrUpdateTransaction -Root $fixture -FromVersion '0.7.2' -ToVersion '0.7.3' -HealthResults $health -ControlNodeProbe { [pscustomobject]@{passed=$true} } -Rollback { [pscustomobject]@{Status='rolled-back';CurrentVersion='0.7.1'} } } | Should -Throw '*unexpected version*'
        (Get-Content -LiteralPath (Join-Path $fixture '.service/update-handoff.json') -Raw | ConvertFrom-Json).status | Should -Be 'rollback-failed'
    }

    It 'rolls back before marking committed when launching the new version fails' {
        $health=@([pscustomobject]@{name='Internet';ok=$true},[pscustomobject]@{name='Discord';ok=$true})
        $result=Complete-NrUpdateTransaction -Root $fixture -FromVersion '0.7.2' -ToVersion '0.7.3' -HealthResults $health -ControlNodeProbe { [pscustomobject]@{passed=$true} } -Rollback { [pscustomobject]@{Status='rolled-back';CurrentVersion='0.7.2'} } -Launch { param($r,$v,$status) if($v -eq '0.7.3'){throw 'launch error'} }
        $result.committed | Should -BeFalse
        $result.status | Should -Be 'rolled-back'
    }

    It 'records launch-failed if even the restored version cannot launch' {
        $health=@([pscustomobject]@{name='Internet';ok=$false})
        { Complete-NrUpdateTransaction -Root $fixture -FromVersion '0.7.2' -ToVersion '0.7.3' -HealthResults $health -ControlNodeProbe { [pscustomobject]@{passed=$true} } -Rollback { [pscustomobject]@{Status='rolled-back';CurrentVersion='0.7.2'} } -Launch { throw 'launch error' } } | Should -Throw '*launcher failed*'
        (Get-Content -LiteralPath (Join-Path $fixture '.service/update-handoff.json') -Raw | ConvertFrom-Json).status | Should -Be 'launch-failed'
    }

    It 'uses the safe runtime entrypoint from both tray implementations and the updater' {
        $root=Split-Path -Parent $PSScriptRoot
        foreach($relative in @('overlay/.service/nexroute-tray.ps1','native/NexRoute.Tray/Program.cs','overlay/.service/nexroute-updater.ps1','overlay/.service/next/nexroute-strategies.ps1')) {
            $source=Get-Content -LiteralPath (Join-Path $root $relative) -Raw
            $source | Should -Not -Match '(?i)Get-Process[^\r\n]*winws[^\r\n]*\|\s*Stop-Process'
        }
        (Get-Content -LiteralPath (Join-Path $root 'native/NexRoute.Tray/Program.cs') -Raw) | Should -Match 'nexroute-runtime-action\.ps1'
    }
}
