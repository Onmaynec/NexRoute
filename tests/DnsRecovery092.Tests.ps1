Describe 'NexRoute DNS recovery and task isolation' {
    BeforeAll {
        $repo=Split-Path -Parent $PSScriptRoot
        $next=Join-Path $repo 'overlay/.service/next'
        foreach ($name in @('runtime-safety','workers','network','dot-bootstrap','dot','dot-snapshot-v2')) {
            . (Join-Path $next ("nexroute-$name.ps1"))
        }
        $script:rootA=Join-Path $TestDrive 'Installation A'
        $script:rootB=Join-Path $TestDrive 'Installation B'
        $script:exe=Join-Path $script:rootA '.service/tools/dnsproxy/0.81.4/bin/dnsproxy.exe'
        $script:logFile=Join-Path $script:rootA '.service/dot/dnsproxy.log'
        $script:plan=@(New-NrDnsProxyArguments -Provider (@(Get-NrDnsProviders)[1]) -LogPath $script:logFile)
        $script:identity=[pscustomobject]@{executable=$script:exe;arguments=$script:plan}
        function New-DnsTestTask {
            $action=[pscustomobject]@{Execute=$script:exe;Arguments=(Join-NrDotArguments $script:plan);WorkingDirectory=$script:rootA}
            return [pscustomobject]@{TaskName=(Get-NrDotTaskName074 $script:rootA);TaskPath='\';Actions=@($action)}
        }
    }

    It 'verifies the <case> scenario with the transaction harness' -ForEach @(
        @{case='commit';expected='committed'}
        @{case='direct';expected='rolled-back'}
        @{case='system';expected='rolled-back'}
        @{case='task';expected='rolled-back'}
        @{case='restart';expected='rollback-failed'}
        @{case='partial';expected='rollback-failed'}
        @{case='retain';expected='rollback-failed'}
        @{case='foreign';expected='refused'}
        @{case='stale';expected='refused'}
    ) {
        $result=& (Join-Path $repo 'scripts/Test-DnsRecovery.ps1') -Scenario $case
        $result.status | Should -BeExactly $expected
    }

    It 'checks the executable, argument boundaries, working directory, folder and action count across installations' {
        $task=New-DnsTestTask
        (Get-NrDotTaskName074 $script:rootA) | Should -Not -Be (Get-NrDotTaskName074 $script:rootB)
        $task.Actions[0].Arguments | Should -Match ([regex]::Escape('"'+$script:logFile+'"'))
        Test-NrDotTask $script:rootA $task $script:identity | Should -BeTrue
        Test-NrDotTask $script:rootB $task $script:identity | Should -BeFalse
        $task.TaskPath='\Elsewhere\'
        Test-NrDotTask $script:rootA $task $script:identity | Should -BeFalse
        $task=New-DnsTestTask
        $task.Actions[0].Execute=Join-Path (Split-Path $script:exe) 'other.exe'
        Test-NrDotTask $script:rootA $task $script:identity | Should -BeFalse
        $task=New-DnsTestTask
        $task.Actions[0].Arguments+=' --other'
        Test-NrDotTask $script:rootA $task $script:identity | Should -BeFalse
        $task=New-DnsTestTask
        $task.Actions+=@($task.Actions[0])
        Test-NrDotTask $script:rootA $task $script:identity | Should -BeFalse
    }

    It 'rejects injected options and modified executables before replay' {
        New-Item -ItemType Directory -Path (Split-Path $script:exe) -Force | Out-Null
        $manifest=Join-Path $script:rootA '.service/portable-tools.json'
        Copy-Item -LiteralPath (Join-Path $repo 'overlay/.service/portable-tools.json') -Destination $manifest
        $tool=Read-NrDnsProxyToolDefinition -ManifestPath $manifest
        Set-Content -LiteralPath $script:exe -Value 'fixture' -Encoding ASCII
        $receipt=Join-Path (Split-Path (Split-Path $script:exe)) 'verified-tool.json'
        @{schemaVersion=1;version=$tool.version;archiveSha256=$tool.sha256;executableSha256=(Get-FileHash -LiteralPath $script:exe).Hash} |
            ConvertTo-Json | Set-Content -LiteralPath $receipt -Encoding UTF8
        { Assert-NrDotPlan $script:rootA $script:exe $script:plan } | Should -Not -Throw
        { Assert-NrDotPlan $script:rootA $script:exe ($script:plan+@('--other')) } | Should -Throw '*arguments*'
        Set-Content -LiteralPath $script:exe -Value 'changed' -Encoding ASCII
        { Assert-NrDotPlan $script:rootA $script:exe $script:plan } | Should -Throw '*cache*'
    }

    It 'rejects PID reuse and a different executable without terminating anything' {
        $self=Get-Process -Id $PID
        try {
            $id=[pscustomobject]@{pid=$PID;startedUtc=$self.StartTime.ToUniversalTime().ToString('o');executable=$self.Path}
            $validated=Get-NrDotProcess -Identity $id
            try { $validated.Id | Should -Be $PID } finally { $validated.Dispose() }
            $id.executable=$script:exe
            { Get-NrDotProcess -Identity $id } | Should -Throw '*identity changed*'
            $id.executable=$self.Path
            $id.startedUtc=$self.StartTime.ToUniversalTime().AddSeconds(-1)
            { Get-NrDotProcess -Identity $id } | Should -Throw '*identity changed*'
        } finally { $self.Dispose() }
    }

    It 'rejects a reply from a different IPv6 listener' {
        function Get-NetUDPEndpoint {
            param($LocalPort)
            [pscustomobject]@{LocalAddress='127.0.0.1';OwningProcess=$PID}
            [pscustomobject]@{LocalAddress='::1';OwningProcess=($PID+1)}
        }
        $self=Get-Process -Id $PID
        try {
            $id=[pscustomobject]@{pid=$PID;startedUtc=$self.StartTime.ToUniversalTime();executable=$self.Path}
            { Assert-NrDotListener -Identity $id } | Should -Throw '*loopback listener*'
        } finally { $self.Dispose() }
    }

    It 'continues restoring other families after a write failure and flushes once' {
        $calls=New-Object 'System.Collections.Generic.List[string]'
        $snapshot=@(Get-NrDnsAdapterSnapshot -Adapters @([pscustomobject]@{ifIndex=7;Name='A'},[pscustomobject]@{ifIndex=8;Name='B'}) -AddressReader {
            [pscustomobject]@{ServerAddresses=@()}
        } -ModeReader { 'automatic' })
        {
            Restore-NrDnsAdapterSnapshot -Snapshot $snapshot -FamilySetter {
                param($index,$family)
                $calls.Add("$index/$family")
                if ($index -eq 7 -and $family -eq 'IPv4') { throw 'write failed' }
            } -CacheFlusher { $calls.Add('flush') }
        } | Should -Throw '*Adapter 7 / IPv4*'
        $calls.ToArray() | Should -Be @('7/IPv4','7/IPv6','8/IPv4','8/IPv6','flush')
    }

    It 'rejects duplicate address families before writing anything' {
        $family=[pscustomobject]@{addressFamily='IPv4';mode='automatic';serverAddresses=@()}
        $row=[pscustomobject]@{interfaceIndex=7;families=@($family,$family)}
        { Restore-NrDnsAdapterSnapshot -Snapshot @($row) -FamilySetter { throw 'unexpected write' } -CacheFlusher {} } | Should -Throw '*one IPv4 and one IPv6*'
    }

    It 'does not persist the proposed provider on a failed switch away from DoT' {
        $script:NrState=@{dnsProvider='cloudflare';dnsEncryption='dot'}
        $script:restored=$false
        function Get-NrDnsAdapterSnapshot { param($Adapters) [pscustomobject]@{interfaceIndex=7} }
        function Set-NrWindowsDnsAddresses { param($Provider,$Adapters,$Encryption) }
        function Test-NrDotSystemDns { [pscustomobject]@{ok=$false} }
        function Restore-NrDnsAdapterSnapshot { param($Snapshot) $script:restored=$true }
        function Save-NrState { throw 'unexpected save' }
        { Set-NrDnsProvider -Provider (@(Get-NrDnsProviders)[0]) -Adapters @(7) -Encryption system } | Should -Throw '*resolution failed*'
        $script:restored | Should -BeTrue
        $script:NrState.dnsProvider | Should -Be 'cloudflare'
        $script:NrState.dnsEncryption | Should -Be 'dot'
    }
}
