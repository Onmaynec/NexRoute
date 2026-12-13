Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Read-NrDnsProxyToolDefinition {
    [CmdletBinding()]
    param([string]$ManifestPath)
    if (-not $ManifestPath) { $ManifestPath=Join-Path $script:NrService 'portable-tools.json' }
    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) { throw "Portable tools manifest is missing: $ManifestPath" }
    $manifest=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$manifest.schemaVersion -ne 1) { throw 'Portable tools manifest schemaVersion must be 1.' }
    $tool=$manifest.tools.dnsproxy
    if (-not $tool) { throw 'Portable tools manifest has no dnsproxy definition.' }
    if ([string]$tool.version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid resolver version.' }
    if ([string]$tool.repository -ne 'AdguardTeam/dnsproxy') { throw 'DoT resolver repository must be AdguardTeam/dnsproxy.' }
    if ([string]$tool.assetName -cne ('dnsproxy-windows-amd64-v'+$tool.version+'.zip')) { throw 'Invalid resolver archive name.' }
    if ([string]$tool.assetUrl -cne ('https://github.com/AdguardTeam/dnsproxy/releases/download/v'+$tool.version+'/'+$tool.assetName)) { throw 'DoT resolver URL is not an official immutable release URL.' }
    if ([string]$tool.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'DoT resolver SHA-256 is invalid.' }
    if ([long]$tool.minimumBytes -lt 1000000) { throw 'DoT resolver minimumBytes is unsafe.' }
    if ([string]$tool.executableFileName -ne 'dnsproxy.exe') { throw 'DoT resolver executable must be dnsproxy.exe.' }
    return $tool
}

function Test-NrDnsProxyCache {
    param([Parameter(Mandatory)][string]$CacheDirectory,[Parameter(Mandatory)]$Tool,[switch]$SkipVersionProbe)
    $receiptPath=Join-Path $CacheDirectory 'verified-tool.json'
    $executable=Join-Path $CacheDirectory 'bin/dnsproxy.exe'
    if (-not (Test-Path -LiteralPath $receiptPath -PathType Leaf) -or -not (Test-Path -LiteralPath $executable -PathType Leaf)) { return $null }
    try {
        $receipt=Get-Content -LiteralPath $receiptPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([int]$receipt.schemaVersion -ne 1 -or [string]$receipt.version -ne [string]$Tool.version -or [string]$receipt.archiveSha256 -ne ([string]$Tool.sha256).ToLowerInvariant()) { return $null }
        $actual=(Get-FileHash -LiteralPath $executable -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne [string]$receipt.executableSha256) { return $null }
        if (-not $SkipVersionProbe -and $env:OS -eq 'Windows_NT') {
            $output=@(& $executable --version 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0 -or $output -notmatch [regex]::Escape([string]$Tool.version)) { return $null }
        }
        return [pscustomobject]@{ executable=[IO.Path]::GetFullPath($executable); receipt=$receiptPath; executableSha256=$actual; cached=$true }
    } catch { return $null }
}

function Get-NrDnsProxyBinary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$ManifestPath,
        [string]$ArchivePath,
        [switch]$SkipVersionProbe
    )
    $rootPath=[IO.Path]::GetFullPath($Root)
    if (-not $ManifestPath) { $ManifestPath=Join-Path $rootPath '.service/portable-tools.json' }
    $tool=Read-NrDnsProxyToolDefinition -ManifestPath $ManifestPath
    $cacheDirectory=Join-Path $rootPath ('.service/tools/dnsproxy/'+[string]$tool.version)
    foreach ($relative in @('bin/dnsproxy.exe','verified-tool.json')) { $null=Assert-NrRegularPath090 (Join-Path $cacheDirectory $relative) }
    $null=Assert-NrRegularPath090 (Join-Path $rootPath '.service/tools/downloads')
    $cached=Test-NrDnsProxyCache -CacheDirectory $cacheDirectory -Tool $tool -SkipVersionProbe:$SkipVersionProbe
    if ($cached) { return $cached }

    $downloads=Join-Path $rootPath '.service/tools/downloads'
    New-Item -ItemType Directory -Path $downloads -Force | Out-Null
    $temporaryArchive=Join-Path $downloads (([string]$tool.assetName)+'.tmp-'+[guid]::NewGuid().ToString('N'))
    $staging=$cacheDirectory+'.staging-'+[guid]::NewGuid().ToString('N')
    try {
        if ($ArchivePath) { Copy-Item -LiteralPath $ArchivePath -Destination $temporaryArchive -Force }
        else {
            Invoke-WebRequest -Uri ([string]$tool.assetUrl) -OutFile $temporaryArchive -UseBasicParsing -TimeoutSec 180 -Headers @{
                Accept='application/octet-stream'
                'User-Agent'='NexRoute-DoT-Resolver/0.6.0'
            }
        }
        $archive=Test-NrPortableToolArchive -Path $temporaryArchive -Tool $tool
        $expanded=Join-Path $staging 'expanded'
        Expand-NrPortableToolArchive -ArchivePath $temporaryArchive -Destination $expanded | Out-Null
        $matches=@(Get-ChildItem -LiteralPath $expanded -Filter 'dnsproxy.exe' -File -Recurse -ErrorAction Stop)
        if ($matches.Count -ne 1) { throw "Expected exactly one dnsproxy.exe in the resolver archive, found $($matches.Count)." }
        $bin=Join-Path $staging 'bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $canonical=Join-Path $bin 'dnsproxy.exe'
        Copy-Item -LiteralPath $matches[0].FullName -Destination $canonical -Force
        Remove-Item -LiteralPath $expanded -Recurse -Force
        if (-not $SkipVersionProbe -and $env:OS -eq 'Windows_NT') {
            $output=@(& $canonical --version 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0 -or $output -notmatch [regex]::Escape([string]$tool.version)) { throw "dnsproxy version probe failed. Expected $($tool.version)." }
        }
        $executableSha=(Get-FileHash -LiteralPath $canonical -Algorithm SHA256).Hash.ToLowerInvariant()
        $receipt=[ordered]@{
            schemaVersion=1; verifiedUtc=[DateTime]::UtcNow.ToString('o'); version=[string]$tool.version;
            repository=[string]$tool.repository; assetName=[string]$tool.assetName; archiveSha256=[string]$archive.sha256;
            executableRelativePath='bin/dnsproxy.exe'; executableSha256=$executableSha
        }
        [IO.File]::WriteAllText((Join-Path $staging 'verified-tool.json'),($receipt | ConvertTo-Json -Depth 8)+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $cacheDirectory) { Remove-Item -LiteralPath $cacheDirectory -Recurse -Force }
        $parent=Split-Path -Parent $cacheDirectory
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        Move-Item -LiteralPath $staging -Destination $cacheDirectory -Force
        $verified=Test-NrDnsProxyCache -CacheDirectory $cacheDirectory -Tool $tool -SkipVersionProbe:$SkipVersionProbe
        if (-not $verified) { throw 'DoT resolver cache verification failed after installation.' }
        $verified.cached=$false
        return $verified
    } finally {
        Remove-Item -LiteralPath $temporaryArchive -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function ConvertTo-NrDotUpstreamUri {
    param([Parameter(Mandatory)]$Provider)
    $value=[string]$Provider.dot
    if ([string]::IsNullOrWhiteSpace($value)) { throw "DNS provider '$($Provider.id)' has no DNS-over-TLS endpoint." }
    if ($value -notmatch '^tls://') { $value='tls://'+$value }
    $uri=[Uri]$value
    if ($uri.Scheme -ne 'tls' -or [string]::IsNullOrWhiteSpace($uri.Host)) { throw "Invalid DNS-over-TLS endpoint: $value" }
    return $value
}

function New-NrDnsProxyArguments {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Provider,[Parameter(Mandatory)][string]$LogPath)
    $upstream=ConvertTo-NrDotUpstreamUri -Provider $Provider
    $arguments=New-Object 'System.Collections.Generic.List[string]'
    foreach ($item in @('-l','127.0.0.1','-l','::1','-p','53','-u',$upstream,'--upstream-mode','parallel','--cache','--cache-size','4194304','--pending-requests-enabled','--refuse-any','--timeout','10s','--output',$LogPath)) { $arguments.Add([string]$item) }
    foreach ($address in @($Provider.ipv4 | Select-Object -First 2)) {
        if ([string]$address) { $arguments.Add('-b'); $arguments.Add(([string]$address)+':53') }
    }
    return $arguments.ToArray()
}

function Save-NrDnsAdapterSnapshot {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][object[]]$Snapshot)
    $directory=Assert-NrRegularPath090 (Join-Path $Root '.service/dns-backups')
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $path=Join-Path $directory ('dns-before-dot-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')+'-'+[guid]::NewGuid().ToString('N')+'.json')
    $document=[ordered]@{ schemaVersion=1; createdUtc=[DateTime]::UtcNow.ToString('o'); entries=$Snapshot }
    [IO.File]::WriteAllText($path,($document | ConvertTo-Json -Depth 12)+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
    return $path
}

function Get-NrDotRuntimeDirectory {
    param([Parameter(Mandatory)][string]$Root)
    $path=Assert-NrRegularPath090 (Join-Path $Root '.service/dot')
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    return $path
}

function Get-NrDotTaskName074 {
    param([string]$Root)
    $hash=[Security.Cryptography.SHA256]::Create()
    try { $id=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Root).TrimEnd('\','/').ToLowerInvariant()))).Replace('-','').Substring(0,24) }
    finally { $hash.Dispose() }
    return "NexRoute DoT Resolver $id"
}

function Join-NrDotArguments {
    param([Parameter(Mandatory)][string[]]$Arguments)
    return (($Arguments | ForEach-Object { ConvertTo-NrWorkerArgument072 -Value $_ }) -join ' ')
}

# An identity file describes an earlier process. It is not authority to replay
# an arbitrary command. Only the pinned cache and built-in provider plans qualify.
function Assert-NrDotPlan {
    param([string]$Root,[string]$Executable,[string[]]$Arguments)
    $tool=Read-NrDnsProxyToolDefinition -ManifestPath (Join-Path $Root '.service/portable-tools.json')
    $cache=Join-Path $Root ('.service/tools/dnsproxy/'+$tool.version)
    $expected=Assert-NrRegularPath090 (Join-Path $cache 'bin/dnsproxy.exe')
    $null=Assert-NrRegularPath090 (Join-Path $cache 'verified-tool.json')
    if ($Executable -ine $expected -or -not (Test-NrDnsProxyCache -CacheDirectory $cache -Tool $tool -SkipVersionProbe)) {
        throw 'Resolver executable does not match the verified installation cache.'
    }
    $logPath=Assert-NrRegularPath090 (Join-Path $Root '.service/dot/dnsproxy.log')
    foreach ($provider in @(Get-NrDnsProviders)) {
        if (-not $provider.dot) { continue }
        $plan=@(New-NrDnsProxyArguments -Provider $provider -LogPath $logPath)
        if ($plan.Count -ne $Arguments.Count) { continue }
        $matchesPlan=$true
        for ($i=0;$i -lt $plan.Count;$i++) {
            if ($Arguments[$i] -cne $plan[$i]) { $matchesPlan=$false; break }
        }
        if ($matchesPlan) { return }
    }
    throw 'Unrecognized resolver arguments. Refusing to replay the command.'
}

function Read-NrDotIdentity074 {
    param([string]$Root)
    $path=Join-Path $Root '.service/dot/resolver-identity.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $null=Assert-NrRegularPath090 $path
    $identity=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$identity.schemaVersion -ne 1 -or [int]$identity.pid -le 0 -or -not $identity.startedUtc) {
        throw 'Invalid resolver identity.'
    }
    Assert-NrDotPlan -Root $Root -Executable $identity.executable -Arguments $identity.arguments
    return $identity
}

function Get-NrDotProcess {
    param([Parameter(Mandatory)]$Identity)
    try { $process=Get-Process -Id ([int]$Identity.pid) -ErrorAction Stop }
    catch {
        if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { return $null }
        throw
    }
    try {
        $null=$process.Handle
        if ($process.HasExited) { $process.Dispose(); return $null }
        $expected=if ($Identity.startedUtc -is [datetime]) { $Identity.startedUtc.ToUniversalTime() } else { [datetime]::Parse([string]$Identity.startedUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }
        if ($process.StartTime.ToUniversalTime() -ne $expected -or $process.Path -ine $Identity.executable) {
            throw 'Resolver process identity changed. Refusing to operate on it.'
        }
        return $process
    } catch { $process.Dispose(); throw }
}

function Assert-NrDotListener {
    param([Parameter(Mandatory)]$Identity)
    $process=Get-NrDotProcess -Identity $Identity
    if (-not $process) { throw 'The expected DNS resolver is no longer running.' }
    try {
        $listeners=@(Get-NetUDPEndpoint -LocalPort 53 -ErrorAction Stop)
        foreach ($ip in @('127.0.0.1','::1')) {
            $bound=@($listeners | Where-Object { $_.LocalAddress -eq $ip })
            if ($bound.Count -eq 0 -or @($bound | Where-Object { $_.OwningProcess -ne $process.Id }).Count) {
                throw "The DNS resolver does not own the loopback listener on $ip."
            }
        }
        if ($process.HasExited) { throw 'The DNS resolver exited during verification.' }
    } finally { $process.Dispose() }
}

function Get-NrDotTask {
    param([string]$Root)
    $name=Get-NrDotTaskName074 -Root $Root
    # Enumerating the root folder distinguishes absence from a failed lookup.
    $tasks=@(Get-ScheduledTask -TaskPath '\' -ErrorAction Stop | Where-Object { $_.TaskName -eq $name })
    if ($tasks.Count -eq 0) { return $null }
    if ($tasks.Count -ne 1 -or $tasks[0].TaskPath -ne '\' -or $tasks[0].State -ne 'Ready') {
        throw 'Resolver task is ambiguous, disabled or active. Inspect Task Scheduler before retrying.'
    }
    return $tasks[0]
}

function Test-NrDotTask {
    param([string]$Root,$Task,$Identity)
    if (-not $Task -or -not $Identity) { return ($null -eq $Task -and $null -eq $Identity) }
    if ($Task.TaskPath -ne '\' -or $Task.TaskName -ne (Get-NrDotTaskName074 -Root $Root)) { return $false }
    return (Test-NrOwnedTask080 -Task $Task -Executable $Identity.executable -Arguments (Join-NrDotArguments $Identity.arguments) -Root $Root)
}

# Keep the original logon action until both DNS probes succeed. Recheck it at
# commit and rollback. Never force registration over an unrecognized task.
function Set-NrDotRuntimeTask {
    param([string]$Root,$Previous,$Desired)
    $task=Get-NrDotTask -Root $Root
    if (Test-NrDotTask -Root $Root -Task $task -Identity $Desired) { return }
    if (-not (Test-NrDotTask -Root $Root -Task $task -Identity $Previous)) {
        throw 'Resolver task ownership could not be verified.'
    }
    $name=Get-NrDotTaskName074 -Root $Root
    if (-not $Desired) {
        Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false -ErrorAction Stop
    } else {
        Assert-NrDotPlan -Root $Root -Executable $Desired.executable -Arguments $Desired.arguments
        $action=New-ScheduledTaskAction -Execute $Desired.executable -Argument (Join-NrDotArguments $Desired.arguments) -WorkingDirectory $Root
        if ($task) {
            Set-ScheduledTask -TaskName $name -TaskPath '\' -Action $action -ErrorAction Stop | Out-Null
        } else {
            $trigger=New-ScheduledTaskTrigger -AtLogOn
            $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1)
            Register-ScheduledTask -TaskName $name -TaskPath '\' -Action $action -Trigger $trigger -Settings $settings -RunLevel Highest -ErrorAction Stop | Out-Null
        }
    }
    if (-not (Test-NrDotTask -Root $Root -Task (Get-NrDotTask -Root $Root) -Identity $Desired)) {
        throw 'Failed to verify the resolver task after the change.'
    }
}

function Stop-NrDotRuntime {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[switch]$KeepTask,$Expected)
    $runtime=Get-NrDotRuntimeDirectory -Root $Root
    $pidPath=Assert-NrRegularPath090 (Join-Path $runtime 'dnsproxy.pid')
    $identityPath=Join-Path $runtime 'resolver-identity.json'
    $identity=Read-NrDotIdentity074 -Root $Root
    if ($PSBoundParameters.ContainsKey('Expected') -and -not $Expected -and $identity) { throw 'A different resolver appeared during the DNS transaction.' }
    if ($Expected -and (-not $identity -or $identity.pid -ne $Expected.pid -or
        ([datetime]$identity.startedUtc).ToUniversalTime() -ne ([datetime]$Expected.startedUtc).ToUniversalTime())) {
        throw 'Resolver changed during the DNS transaction.'
    }
    if (-not $identity -and (Test-Path -LiteralPath $pidPath -PathType Leaf)) {
        $legacyPid=0
        if (-not [int]::TryParse((Get-Content -LiteralPath $pidPath -Raw).Trim(),[ref]$legacyPid)) { throw 'Legacy DNS resolver PID is invalid. Inspect the resolver manually.' }
        if ($legacyPid -gt 0 -and (Get-Process -Id $legacyPid -ErrorAction SilentlyContinue)) { throw 'Legacy DNS resolver has no verified identity. Stop it manually before continuing.' }
    }
    $process=if ($identity) { Get-NrDotProcess -Identity $identity }
    try {
        if (-not $KeepTask -and $env:OS -eq 'Windows_NT') {
            Set-NrDotRuntimeTask -Root $Root -Previous $identity -Desired $null
        }
        if ($process -and -not $process.HasExited) {
            $process.Kill()
            if (-not $process.WaitForExit(5000)) { throw 'DNS resolver did not stop.' }
        }
    } finally { if ($process) { $process.Dispose() } }
    Remove-Item -LiteralPath $pidPath,$identityPath -Force -ErrorAction SilentlyContinue
}

function Start-NrDotRuntime {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Executable,[Parameter(Mandatory)][string[]]$Arguments)
    Assert-NrDotPlan -Root $Root -Executable $Executable -Arguments $Arguments
    $runtime=Get-NrDotRuntimeDirectory -Root $Root
    $identityPath=Assert-NrRegularPath090 (Join-Path $runtime 'resolver-identity.json')
    $pidPath=Assert-NrRegularPath090 (Join-Path $runtime 'dnsproxy.pid')
    if (Test-Path -LiteralPath $identityPath) { throw 'A resolver identity already exists.' }
    $temporary=$identityPath+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    $process=Start-Process -FilePath $Executable -ArgumentList (Join-NrDotArguments $Arguments) -WorkingDirectory $Root -WindowStyle Hidden -PassThru
    try {
        $null=$process.Handle
        $identity=[ordered]@{schemaVersion=1;pid=$process.Id;startedUtc=$process.StartTime.ToUniversalTime().ToString('o');executable=[IO.Path]::GetFullPath($Executable);arguments=@($Arguments)}
        [IO.File]::WriteAllText($temporary,($identity | ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText($pidPath,[string]$process.Id,[Text.Encoding]::ASCII)
        [IO.File]::Move($temporary,$identityPath)
        return [pscustomobject]$identity
    } catch {
        if (-not $process.HasExited) { $process.Kill(); $null=$process.WaitForExit(5000) }
        Remove-Item -LiteralPath $pidPath,$temporary -Force -ErrorAction SilentlyContinue
        throw
    } finally { $process.Dispose() }
}

function Test-NrDotResolver {
    [CmdletBinding()]
    param([string]$Server='127.0.0.1',[string]$Name='example.com',[int]$Attempts=20)
    $lastError=$null
    for ($attempt=1;$attempt -le $Attempts;$attempt++) {
        try {
            $answer=@(Resolve-DnsName -Name $Name -Server $Server -DnsOnly -ErrorAction Stop)
            if ($answer.Count -gt 0) { return [pscustomobject]@{ ok=$true; server=$Server; name=$Name; attempts=$attempt; answers=$answer.Count; error=$null } }
        } catch { $lastError=$_.Exception.Message }
        Start-Sleep -Milliseconds 250
    }
    return [pscustomobject]@{ ok=$false; server=$Server; name=$Name; attempts=$Attempts; answers=0; error=$lastError }
}

function Test-NrDotSystemDns {
    try {
        $answer=@(Resolve-DnsName -Name 'example.com' -DnsOnly -ErrorAction Stop)
        return [pscustomobject]@{ok=($answer.Count -gt 0);answers=$answer.Count}
    } catch { return [pscustomobject]@{ok=$false;error=$_.Exception.Message} }
}

function Write-NrDotTransactionRecord {
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Status,[Parameter(Mandatory)]$Provider,[string]$SnapshotPath,[object]$Probe,[object]$Runtime,[string]$Message,[object]$Recovery)
    $runtimeDirectory=Get-NrDotRuntimeDirectory -Root $Root
    $record=[ordered]@{
        schemaVersion=1; timestampUtc=[DateTime]::UtcNow.ToString('o'); status=$Status; provider=[string]$Provider.id;
        upstream=ConvertTo-NrDotUpstreamUri -Provider $Provider; snapshotPath=$SnapshotPath; probe=$Probe; runtime=$Runtime; message=$Message; recovery=$Recovery
    }
    $path=Assert-NrRegularPath090 (Join-Path $runtimeDirectory 'transaction.json')
    $temporary=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::WriteAllText($temporary,($record | ConvertTo-Json -Depth 12)+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temporary,$path,[NullString]::Value) }
        else { [IO.File]::Move($temporary,$path) }
    } finally { [IO.File]::Delete($temporary) }
    return $path
}

function Invoke-NrDotTransaction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)]$Provider,
        [Parameter(Mandatory)][object[]]$Adapters,
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string[]]$Arguments,
        [scriptblock]$SnapshotReader,
        [scriptblock]$RuntimeStarter,
        [scriptblock]$LoopbackSetter,
        [scriptblock]$Probe,
        [scriptblock]$SnapshotRestorer,
        [scriptblock]$RuntimeStopper
    )
    $previousResolver=$null
    $previousTaskPlan=$null
    if (-not $RuntimeStarter) {
        Assert-NrDotPlan -Root $Root -Executable $Executable -Arguments $Arguments
        $previousResolver=Read-NrDotIdentity074 -Root $Root
        $task=Get-NrDotTask -Root $Root
        if ($task) {
            if (-not (Test-NrDotTask -Root $Root -Task $task -Identity $previousResolver)) {
                throw 'Resolver task ownership could not be verified.'
            }
            $previousTaskPlan=$previousResolver
        }
        if ($previousResolver) { Assert-NrDotListener -Identity $previousResolver }
    }
    $snapshot=@(if ($SnapshotReader) { & $SnapshotReader $Adapters } else { Get-NrDnsAdapterSnapshot -Adapters $Adapters })
    $snapshotPath=Save-NrDnsAdapterSnapshot -Root $Root -Snapshot $snapshot
    $record=@{Root=$Root;Provider=$Provider;SnapshotPath=$snapshotPath}
    Write-NrDotTransactionRecord @record -Status 'verifying' -Message 'Starting local DNS-over-TLS resolver.' | Out-Null
    $runtime=$null
    $taskAttempted=$false
    $previousStopped=$false
    $switchAttempted=$false
    try {
        if (-not $RuntimeStarter) {
            Stop-NrDotRuntime -Root $Root -Expected $previousResolver -KeepTask
            $previousStopped=$true
        }
        $runtime=if ($RuntimeStarter) { & $RuntimeStarter $Root $Executable $Arguments } else { Start-NrDotRuntime -Root $Root -Executable $Executable -Arguments $Arguments }
        $directProbe=if ($Probe) { & $Probe 'direct' } else { Test-NrDotResolver -Server '127.0.0.1' }
        if (-not $directProbe -or -not [bool]$directProbe.ok) { throw 'Local DNS-over-TLS resolver did not answer a direct loopback query.' }
        if (-not $RuntimeStarter) { Assert-NrDotListener -Identity $runtime }
        $switchAttempted=$true
        if ($LoopbackSetter) { & $LoopbackSetter $Adapters | Out-Null }
        else {
            foreach ($adapter in $Adapters) { Set-DnsClientServerAddress -InterfaceIndex ([int]$adapter.ifIndex) -ServerAddresses @('127.0.0.1','::1') -ErrorAction Stop }
            Clear-DnsClientCache -ErrorAction SilentlyContinue
        }
        $systemProbe=if ($Probe) { & $Probe 'system' } else { Test-NrDotSystemDns }
        if (-not $systemProbe -or -not [bool]$systemProbe.ok) { throw 'Windows DNS resolution failed after switching adapters to the local DoT resolver.' }
        if (-not $RuntimeStarter) {
            Assert-NrDotListener -Identity $runtime
            $taskAttempted=$true
            Set-NrDotRuntimeTask -Root $Root -Previous $previousTaskPlan -Desired $runtime
        }
        $message='DNS-over-TLS resolver was committed.'
        Write-NrDotTransactionRecord @record -Status 'committed' -Probe $systemProbe -Runtime $runtime -Message $message | Out-Null
        return [pscustomobject]@{ status='committed'; committed=$true; snapshotPath=$snapshotPath; runtime=$runtime; directProbe=$directProbe; systemProbe=$systemProbe; message=$message }
    } catch {
        $failure=$_.Exception.Message
        $errors=New-Object 'System.Collections.Generic.List[string]'
        $recovery=[ordered]@{task='unchanged';resolver='unchanged';adapters='unchanged';systemProbe='not-run'}
        $restored=$null
        if ($taskAttempted) {
            try {
                Set-NrDotRuntimeTask -Root $Root -Previous $runtime -Desired $previousTaskPlan
                $recovery.task='restored'
            } catch { $recovery.task='failed'; $errors.Add('task: '+$_.Exception.Message) }
        }
        if ($previousResolver) {
            try {
                if (-not $previousStopped) { throw 'Could not verify that the original resolver stopped.' }
                if ($runtime) { Stop-NrDotRuntime -Root $Root -Expected $runtime -KeepTask }
                $restored=Start-NrDotRuntime -Root $Root -Executable $previousResolver.executable -Arguments $previousResolver.arguments
                if (-not (Test-NrDotResolver -Server '127.0.0.1').ok) { throw 'Previous resolver did not recover.' }
                Assert-NrDotListener -Identity $restored
                $recovery.resolver='restored'
            } catch { $recovery.resolver='failed'; $errors.Add('resolver: '+$_.Exception.Message) }
        }
        # A failed resolver restart must not skip independent adapter recovery.
        # Before the first setter no Windows adapter was touched.
        if ($switchAttempted) {
            try {
                if ($SnapshotRestorer) { & $SnapshotRestorer $snapshot | Out-Null } else { Restore-NrDnsAdapterSnapshot -Snapshot $snapshot }
                $recovery.adapters='restored'
            } catch { $recovery.adapters='failed'; $errors.Add('adapters: '+$_.Exception.Message) }
        }
        if (-not $previousResolver -and $runtime) {
            # Do not deliberately strand an adapter that may still use loopback.
            if ($recovery.adapters -eq 'failed' -and $switchAttempted) {
                $recovery.resolver='retained'
            } else {
                try {
                    if ($RuntimeStopper) { & $RuntimeStopper $Root | Out-Null }
                    else { Stop-NrDotRuntime -Root $Root -Expected $runtime -KeepTask }
                    $recovery.resolver='stopped'
                } catch { $recovery.resolver='failed'; $errors.Add('cleanup: '+$_.Exception.Message) }
            }
        }
        if (-not $RuntimeStarter -and ($previousResolver -or $switchAttempted)) {
            try {
                if (-not (Test-NrDotSystemDns).ok) { throw 'System DNS did not recover.' }
                $recovery.systemProbe='passed'
            } catch { $recovery.systemProbe='failed'; $errors.Add('system: '+$_.Exception.Message) }
        }
        if ($errors.Count) {
            $message=$failure+' DNS rollback failed: '+($errors -join ' / ')
            Write-NrDotTransactionRecord @record -Status 'rollback-failed' -Runtime $restored -Recovery $recovery -Message $message | Out-Null
            throw $message
        }
        $message=$failure+' Previous DNS settings were restored.'
        Write-NrDotTransactionRecord @record -Status 'rolled-back' -Runtime $restored -Recovery $recovery -Message $message | Out-Null
        return [pscustomobject]@{ status='rolled-back'; committed=$false; snapshotPath=$snapshotPath; runtime=$restored; directProbe=$null; systemProbe=$null; recovery=$recovery; message=$message }
    }
}

function Enable-NrDnsOverTls {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Provider,[Parameter(Mandatory)][object[]]$Adapters)
    if ($env:OS -ne 'Windows_NT') { throw 'The NexRoute DoT resolver is supported on Windows only.' }
    $resolver=Get-NrDnsProxyBinary -Root $script:NrRoot
    $runtime=Get-NrDotRuntimeDirectory -Root $script:NrRoot
    $logPath=Join-Path $runtime 'dnsproxy.log'
    $arguments=New-NrDnsProxyArguments -Provider $Provider -LogPath $logPath
    $transaction=Invoke-NrDotTransaction -Root $script:NrRoot -Provider $Provider -Adapters $Adapters -Executable $resolver.executable -Arguments $arguments
    if (-not $transaction.committed) { throw $transaction.message }
    $script:NrState.dnsProvider=[string]$Provider.id
    $script:NrState.dnsEncryption='dot'
    $script:NrState.dotResolverVersion=[string](Read-NrDnsProxyToolDefinition).version
    $script:NrState.dotSnapshotPath=[string]$transaction.snapshotPath
    Save-NrState
    Write-NrLog -Level INFO -Message 'DNS-over-TLS resolver committed' -Data @{ provider=$Provider.id; pid=$transaction.runtime.pid; snapshot=$transaction.snapshotPath }
    return $transaction
}

function Set-NrDnsProvider {
    param([Parameter(Mandatory)]$Provider,[Parameter(Mandatory)][object[]]$Adapters,[ValidateSet('system','plain','doh','dot')][string]$Encryption='plain')
    # Loopback and adapter DNS are machine-wide, even with two installations.
    $mutex=[Threading.Mutex]::new($false,'Global\NexRoute.DnsProvider')
    $owned=$false
    try {
        try { $owned=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned=$true }
        if (-not $owned) { throw 'Another NexRoute DNS change is in progress.' }
        if ($Encryption -eq 'dot') { return Enable-NrDnsOverTls -Provider $Provider -Adapters $Adapters }
        $snapshot=@(Get-NrDnsAdapterSnapshot -Adapters $Adapters)
        try {
            Set-NrWindowsDnsAddresses -Provider $Provider -Adapters $Adapters -Encryption $Encryption
            if (-not (Test-NrDotSystemDns).ok) { throw 'DNS resolution failed after provider change.' }
        } catch {
            $failure=$_.Exception.Message
            try { Restore-NrDnsAdapterSnapshot -Snapshot $snapshot }
            catch { throw "$failure. DNS rollback failed: $($_.Exception.Message)" }
            throw $failure
        }
        $script:NrState.dnsProvider=[string]$Provider.id
        $script:NrState.dnsEncryption=$Encryption
        $script:NrState.dotResolverVersion=$null
        $script:NrState.dotSnapshotPath=$null
        Save-NrState
        Write-NrLog -Level INFO -Message 'DNS provider changed' -Data @{ provider=$Provider.id; encryption=$Encryption }
        # Other adapters can still use loopback. Keep their resolver alive.
        $loopback=@(Get-DnsClientServerAddress -ErrorAction Stop | Where-Object { @($_.ServerAddresses) -contains '127.0.0.1' -or @($_.ServerAddresses) -contains '::1' })
        if ($loopback.Count -eq 0) { Stop-NrDotRuntime -Root $script:NrRoot }
    } finally {
        if ($owned) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Show-NrDnsProviderMenu {
    $providers=Get-NrDnsProviders
    $providerItems=@($providers | ForEach-Object { New-NrMenuItem -Id $_.id -Label $_.name -Section (T 'dnsProvider') -Status $(if ($_.id -eq [string]$script:NrState.dnsProvider) { T 'current' } else { '' }) })
    $providerId=Invoke-NrMenu -Title (T 'dnsProvider') -Items $providerItems -AllowEscape
    if (-not $providerId) { return }
    $provider=$providers | Where-Object { $_.id -eq $providerId } | Select-Object -First 1
    $adapters=@(Get-NrActiveAdapters)
    if ($adapters.Count -eq 0) { Show-NrMessage -Title (T 'dnsProvider') -Message 'No active adapters.' -Color Red; return }
    $adapterItems=@($adapters | ForEach-Object { [pscustomobject]@{ Id=[string]$_.ifIndex; Label=[string]$_.Name; Status=[string]$_.LinkSpeed } })
    $selected=Invoke-NrMultiSelect -Title (T 'adapters') -Items $adapterItems -SelectedIds @($adapterItems | ForEach-Object { $_.Id })
    if ($null -eq $selected -or $selected.Count -eq 0) { return }
    $chosen=@($adapters | Where-Object { $selected -contains [string]$_.ifIndex })
    $encryption='system'
    if ($provider.id -ne 'system') {
        $encryptionItems=@(
            New-NrMenuItem -Id 'plain' -Label 'Plain DNS' -Section (T 'dnsProvider')
            New-NrMenuItem -Id 'doh' -Label (T 'doh') -Section (T 'dnsProvider')
            New-NrMenuItem -Id 'dot' -Label (T 'dot') -Section (T 'dnsProvider') -Status 'LOCAL TLS RESOLVER'
        )
        $encryption=Invoke-NrMenu -Title (T 'dnsProvider') -Items $encryptionItems -AllowEscape
        if (-not $encryption) { return }
    }
    try { Set-NrDnsProvider -Provider $provider -Adapters $chosen -Encryption $encryption; Show-NrMessage -Title (T 'dnsProvider') -Message (T 'operationComplete') -Color Green }
    catch {
        $message=$_.Exception.Message
        if ($message -match 'DNS rollback failed:') { $message=(T 'dnsRollbackFailed')+' '+$message }
        elseif ($message -match 'Previous DNS settings were restored') { $message=(T 'dnsRolledBack')+' '+$message }
        Show-NrMessage -Title (T 'operationFailed') -Message $message -Color Red
    }
}
