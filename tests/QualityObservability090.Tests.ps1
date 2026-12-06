Describe 'NexRoute 0.9.0 quality and observability' {
    BeforeAll {
        $root=Split-Path -Parent $PSScriptRoot
        . (Join-Path $root 'overlay/.service/next/nexroute-observability-090.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-strategy-ranking.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-strategies.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-worker-scopes-072.ps1')
        Import-Module (Join-Path $root 'scripts/NexRoute.PackageInventory.psm1') -Force
        if (-not (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) { function Get-CimInstance { param($ClassName,$Filter) } }
    }
    BeforeEach {
        $script:fixture=Join-Path ([IO.Path]::GetTempPath()) ('nr090-'+[guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixture | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $script:fixture -Recurse -Force -ErrorAction SilentlyContinue }

    It 'reports nonzero uncertainty even with five successful measurements' {
        $interval=Get-NrWilsonInterval090 5 5
        $interval.lowerPercent | Should -BeLessThan 60
        $interval.upperPercent | Should -Be 100
        (Get-NrWilsonInterval090 0 0) | Should -BeNullOrEmpty
        $spread=Get-NrLatencySpread090 @(@{success=$true;latencyMs=12},@{success=$true;latencyMs=2},@{success=$false;latencyMs=999})
        $spread.medianMs | Should -Be 7
        $spread.maxMs | Should -Be 12
    }

    It 'rejects duplicate or missing HTTPS probe slots' {
        $targets=@([pscustomobject]@{name='Test'})
        $known=@([pscustomobject]@{target='Test';protocol='HTTPS';round=1},[pscustomobject]@{target='Test';protocol='HTTPS';round=2})
        Test-NrCompleteSchedule090 $known $targets 2 | Should -BeTrue
        Test-NrCompleteSchedule090 @($known[0],$known[0]) $targets 2 | Should -BeFalse
        Test-NrCompleteSchedule090 @($known[0]) $targets 2 | Should -BeFalse
    }

    It 'rotates only managed streams and returns recent records in chronological order' {
        $path=Join-Path $script:fixture 'test.jsonl'
        $other=Join-Path $script:fixture 'backup.json'
        'keep' | Set-Content -LiteralPath $other
        foreach($i in 1..30) { Write-NrBoundedJsonLine090 -Path $path -Line ('{"n":'+$i+',"data":"'+('x'*40)+'"}') -MaximumBytes 128 -Rotations 3 }
        $files=@(Get-ChildItem -LiteralPath $script:fixture -Filter 'test.jsonl*')
        $files.Count | Should -Be 4
        ($files | Measure-Object Length -Maximum).Maximum | Should -BeLessOrEqual 128
        $numbers=@(Get-NrBoundedJsonLines090 -Path $path | ForEach-Object { ($_ | ConvertFrom-Json).n })
        $numbers[-1] | Should -Be 30
        ($numbers -join ',') | Should -Be (($numbers | Sort-Object) -join ',')
        Get-Content -LiteralPath $other | Should -Be 'keep'
        { Write-NrBoundedJsonLine090 -Path $path -Line ('x'*129) -MaximumBytes 128 } | Should -Throw
    }

    It 'prunes report pairs by timestamp but preserves unrelated user files' {
        foreach($i in 1..4) {
            foreach($ext in @('json','csv')) { [IO.File]::WriteAllText((Join-Path $script:fixture ('20261206-00000'+$i+'.'+$ext)),'fixture') }
        }
        [IO.File]::WriteAllText((Join-Path $script:fixture 'notes.json'),'keep')
        Remove-NrOldLabReports090 -Directory $script:fixture -MaxReports 2
        @(Get-ChildItem -LiteralPath $script:fixture -File).Count | Should -Be 5
        Test-Path -LiteralPath (Join-Path $script:fixture '20261206-000001.json') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:fixture 'notes.json') | Should -BeTrue
    }

    It 'detects package inventory tampering, missing and additional files' {
        New-Item -ItemType Directory -Path (Join-Path $script:fixture '.service') | Out-Null
        $file=Join-Path $script:fixture 'payload.txt'
        [IO.File]::WriteAllText($file,'original')
        New-NrPackageInventory090 -Root $script:fixture -Version '0.9.0'
        (Test-NrPackageInventory090 -Root $script:fixture -Version '0.9.0').fileCount | Should -Be 1
        [IO.File]::WriteAllText($file,'tampered')
        { Test-NrPackageInventory090 -Root $script:fixture -Version '0.9.0' } | Should -Throw
        [IO.File]::WriteAllText($file,'original')
        [IO.File]::WriteAllText((Join-Path $script:fixture 'extra.txt'),'extra')
        { Test-NrPackageInventory090 -Root $script:fixture -Version '0.9.0' } | Should -Throw
        Remove-Item -LiteralPath $file
        Remove-Item -LiteralPath (Join-Path $script:fixture 'extra.txt')
        { Test-NrPackageInventory090 -Root $script:fixture -Version '0.9.0' } | Should -Throw
    }

    It 'never presents foreign legacy service as owned' {
        Mock Get-CimInstance { [pscustomobject]@{State='Running';PathName='C:\other\bin\winws.exe'} }
        Mock Get-NrWorkerRuntimeReport072 { [pscustomobject]@{total=0;running=0;unhealthy=0;stopped=0} }
        $s=Get-NrRuntimeStatus090 -Root $script:fixture
        $s.mode | Should -Be 'foreign'
        $s.canStart | Should -BeFalse
        $s.canStop | Should -BeFalse
        $s.canRestart | Should -BeFalse
    }

    It 'reports workers and permits stop but not a legacy restart' {
        Mock Get-CimInstance { $null }
        Mock Get-NrWorkerRuntimeReport072 { [pscustomobject]@{total=2;running=1;unhealthy=1;stopped=0} }
        $s=Get-NrRuntimeStatus090 -Root $script:fixture
        $s.mode | Should -Be 'workers'
        $s.workersRunning | Should -Be 1
        $s.workersUnhealthy | Should -Be 1
        $s.canStop | Should -BeTrue
        $s.canRestart | Should -BeFalse
    }
}
