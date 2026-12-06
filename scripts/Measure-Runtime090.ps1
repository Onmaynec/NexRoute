[CmdletBinding()]
param([string]$OutputPath='runtime-benchmark.json')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'overlay/.service/next/nexroute-observability-090.ps1')
$dir=Join-Path ([IO.Path]::GetTempPath()) ('nr-benchmark-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    $shell=(Get-Process -Id $PID).Path
    $cold=@(foreach($i in 1..3) {
        $sw=[Diagnostics.Stopwatch]::StartNew()
        & $shell -NoProfile -NonInteractive -Command 'exit 0'
        if($LASTEXITCODE -ne 0){throw 'Cold process start failed.'}
        $sw.Stop(); [math]::Round($sw.Elapsed.TotalMilliseconds,2)
    })
    $record='{"fixture":"'+('x'*256)+'"}'
    $unbounded=Join-Path $dir 'before.jsonl'
    $bounded=Join-Path $dir 'after.jsonl'
    $encoding=[Text.UTF8Encoding]::new($false)
    $sw=[Diagnostics.Stopwatch]::StartNew()
    foreach($i in 1..300){[IO.File]::AppendAllText($unbounded,$record+[Environment]::NewLine,$encoding)}
    $sw.Stop(); $beforeMs=$sw.Elapsed.TotalMilliseconds
    $sw.Restart()
    foreach($i in 1..300){Write-NrBoundedJsonLine090 -Path $bounded -Line $record -MaximumBytes 8192}
    $sw.Stop(); $afterMs=$sw.Elapsed.TotalMilliseconds
    $afterBytes=(Get-ChildItem -LiteralPath $dir -Filter 'after.jsonl*' -File|Measure-Object Length -Sum).Sum
    if($afterBytes -gt 32768){throw 'Retention benchmark exceeded its limit.'}
    $report=[ordered]@{
        schemaVersion=1;fixture='synthetic local write test; not WinDivert throughput or real service recovery'
        os=[Environment]::OSVersion.VersionString;powerShell=$PSVersionTable.PSVersion.ToString()
        records=300;coldPowerShellStartMs=$cold
        before=[ordered]@{bytes=(Get-Item -LiteralPath $unbounded).Length;elapsedMs=[math]::Round($beforeMs,2)}
        after=[ordered]@{bytes=$afterBytes;elapsedMs=[math]::Round($afterMs,2);limitBytes=32768}
    }
    $report|ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
} finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
