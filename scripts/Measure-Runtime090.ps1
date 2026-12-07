[CmdletBinding()]
param([string]$OutputPath='runtime-benchmark.json')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$module=Join-Path $root 'overlay/.service/next/nexroute-observability-090.ps1'
$baseline=Join-Path $root 'scripts/fixtures/retention-090-baseline.ps1'
. $module
. (Join-Path $root 'overlay/.service/next/nexroute-workers.ps1')
$dir=Join-Path ([IO.Path]::GetTempPath()) ('nr-benchmark-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
$workerRoot=Join-Path $dir 'worker'
$worker=$null
try {
    $shell=(Get-Process -Id $PID).Path
    $cold=@(foreach($i in 1..3) {
        $sw=[Diagnostics.Stopwatch]::StartNew()
        & $shell -NoProfile -NonInteractive -Command 'exit 0'
        if($LASTEXITCODE -ne 0){throw 'Cold process start failed.'}
        $sw.Stop(); [math]::Round($sw.Elapsed.TotalMilliseconds,2)
    })
    $record='{"fixture":"'+('x'*256)+'"}'
    $unbounded=Join-Path $dir 'unbounded.jsonl'
    $encoding=[Text.UTF8Encoding]::new($false)
    $sw=[Diagnostics.Stopwatch]::StartNew()
    foreach($i in 1..300){[IO.File]::AppendAllText($unbounded,$record+[Environment]::NewLine,$encoding)}
    $sw.Stop(); $unboundedMs=$sw.Elapsed.TotalMilliseconds
    # Compare the exact historical writer and current writer in independent
    # scopes, identical workload and limits, on the same runner.
    $measure={
        param($Source,$Path,$Line)
        . $Source
        $cpuBefore=(Get-Process -Id $PID).TotalProcessorTime.TotalMilliseconds
        $watch=[Diagnostics.Stopwatch]::StartNew()
        foreach($n in 1..300){Write-NrBoundedJsonLine090 -Path $Path -Line $Line -MaximumBytes 8192}
        $watch.Stop()
        $cpu=(Get-Process -Id $PID).TotalProcessorTime.TotalMilliseconds-$cpuBefore
        $files=@(Get-ChildItem -LiteralPath ([IO.Path]::GetDirectoryName($Path)) -Filter (([IO.Path]::GetFileName($Path))+'*') -File)
        $bytes=($files|Measure-Object Length -Sum).Sum
        if($bytes -gt 32768 -or $files.Count -gt 4 -or ($files|Measure-Object Length -Maximum).Maximum -gt 8192){throw 'Retention benchmark exceeded its limit.'}
        [pscustomobject]@{bytes=$bytes;elapsedMs=[math]::Round($watch.Elapsed.TotalMilliseconds,2);cpuMs=[math]::Round($cpu,2);recordsPerSecond=[math]::Round(300/$watch.Elapsed.TotalSeconds,2);limitBytes=32768}
    }
    $before=@();$after=@()
    foreach($i in 1..3) {
        if($i%2 -eq 1){ $before+=& $measure $baseline (Join-Path $dir "before-$i.jsonl") $record; $after+=& $measure $module (Join-Path $dir "after-$i.jsonl") $record }
        else { $after+=& $measure $module (Join-Path $dir "after-$i.jsonl") $record; $before+=& $measure $baseline (Join-Path $dir "before-$i.jsonl") $record }
    }
    $beforeMedian=($before.elapsedMs|Sort-Object)[1]
    $afterMedian=($after.elapsedMs|Sort-Object)[1]
    if ($afterMedian -ge $beforeMedian) { throw 'Optimized writer did not improve median elapsed time on the same runner.' }
    # Local process identity/stop/restart fixture, no network/WinDivert.
    New-Item -ItemType Directory -Path $workerRoot | Out-Null
    $child=Join-Path $workerRoot 'child.ps1'
    'Start-Sleep -Seconds 60' | Set-Content -LiteralPath $child -Encoding ASCII
    $arguments=@('-NoProfile','-NonInteractive','-File',$child)
    $sw.Restart()
    $worker=Start-NrServiceWorker -Root $workerRoot -ServiceId benchmark -Strategy synthetic -Executable $shell -Arguments $arguments
    $sw.Stop(); $startMs=$sw.Elapsed.TotalMilliseconds
    if ((Get-NrWorkerProcessIdentity -State $worker).status -ne 'verified') { throw 'Synthetic worker identity was not verified.' }
    # Simulate a process crash by killing only the fixture process.
    $childProcess=Get-Process -Id $worker.pid -ErrorAction Stop
    try { $childProcess.Kill(); if(-not $childProcess.WaitForExit(5000)){throw 'Synthetic process did not exit.'} } finally { $childProcess.Dispose() }
    $sw.Restart()
    $worker=Start-NrServiceWorker -Root $workerRoot -ServiceId benchmark -Strategy synthetic -Executable $shell -Arguments $arguments -Generation 2
    if ((Get-NrWorkerProcessIdentity -State $worker).status -ne 'verified') { throw 'Synthetic restart identity was not verified.' }
    $sw.Stop();$restartMs=$sw.Elapsed.TotalMilliseconds
    $sw.Restart()
    if(-not (Stop-NrServiceWorker -Root $workerRoot -ServiceId benchmark -TimeoutSeconds 1)){throw 'Synthetic stop failed.'}
    $sw.Stop();$stopMs=$sw.Elapsed.TotalMilliseconds
    $worker=$null
    $report=[ordered]@{
        schemaVersion=2;fixture='synthetic local write and owned process recovery; not WinDivert throughput or real service recovery'
        os=[Environment]::OSVersion.VersionString;powerShell=$PSVersionTable.PSVersion.ToString()
        records=300;coldPowerShellStartMs=$cold
        unbounded=[ordered]@{bytes=(Get-Item -LiteralPath $unbounded).Length;elapsedMs=[math]::Round($unboundedMs,2)}
        baselineVersion='0.9.0';baselineSourceSha256=(Get-FileHash -LiteralPath $baseline -Algorithm SHA256).Hash.ToLowerInvariant()
        before=$before;after=$after;beforeMedianMs=$beforeMedian;afterMedianMs=$afterMedian
        speedup=[math]::Round($beforeMedian/$afterMedian,2)
        workerFixture=[ordered]@{startMs=[math]::Round($startMs,2);restartAfterExitMs=[math]::Round($restartMs,2);stopMs=[math]::Round($stopMs,2)}
    }
    $report|ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
} finally {
    if($worker){try { $null=Stop-NrServiceWorker -Root $workerRoot -ServiceId benchmark -TimeoutSeconds 1 } catch { Write-Warning 'Synthetic fixture cleanup requires attention.' }}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
