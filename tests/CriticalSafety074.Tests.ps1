Describe 'NexRoute 0.7.4 critical safety' {
    BeforeAll {
        $root=Split-Path -Parent $PSScriptRoot
        . (Join-Path $root 'overlay/.service/next/nexroute-portable-verifier.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-attestation-v2.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-update-evidence-074.ps1')
        function Set-NrDnsProvider { param($Provider,$Adapters,$Encryption) return 'legacy' }
        . (Join-Path $root 'overlay/.service/next/nexroute-dot-bootstrap.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-dot.ps1')
        . (Join-Path $root 'overlay/.service/next/nexroute-dot-snapshot-v2.ps1')
        function New-NrEvidenceFixture074 {
            $folder=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $folder | Out-Null
            $names=@('NexRoute-0.7.4-win-x64.zip','NexRoute-0.7.4-win-x64.zip.sha256','NexRoute-0.7.4-validation.json','NexRoute-0.7.4-validation.md')
            $archive=Join-Path $folder $names[0]
            $checksum=Join-Path $folder $names[1]
            Set-Content -LiteralPath $archive -Value 'fixture package' -Encoding ASCII
            $sha=(Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
            Set-Content -LiteralPath $checksum -Value "$sha  $($names[0])" -Encoding ASCII
            $report=[ordered]@{schemaVersion=1;product='NexRoute';version='0.7.4';overallStatus='passed';release=@{packageSha256=$sha};checks=@(@{id='fixture';required=$true;status='passed'})}
            $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $folder $names[2]) -Encoding UTF8
            Set-Content -LiteralPath (Join-Path $folder $names[3]) -Value 'fixture report' -Encoding UTF8
            $release=[pscustomobject]@{tag_name='v0.7.4';draft=$false;prerelease=$false;assets=@($names | ForEach-Object { [pscustomobject]@{name=$_;browser_download_url="https://github.com/Onmaynec/NexRoute/releases/download/v0.7.4/$_"} })}
            $download={param($asset,$destination) Copy-Item -LiteralPath (Join-Path $folder $asset.name) -Destination $destination}.GetNewClosure()
            return @{Release=$release;ArchivePath=$archive;ChecksumPath=$checksum;EvidenceDirectory=(Join-Path $folder 'verified');ManifestPath='fixture';Download=$download;VerifierResolver={ [pscustomobject]@{executable='fixture'} };SubjectVerifier={param($exe,$path) [pscustomobject]@{verified=$true;subject=$path}}}
        }
    }
    It 'requires verification of all four release subjects' {
        $fixture=New-NrEvidenceFixture074
        $result=Confirm-NrUpdateEvidence074 @fixture
        @($result.subjects).Count | Should -Be 4
        $result.validation.valid | Should -BeTrue
    }
    It 'rejects missing report before invoking a verifier' {
        $fixture=New-NrEvidenceFixture074
        $fixture.Release.assets=@($fixture.Release.assets | Where-Object name -NotLike '*validation.json')
        { Confirm-NrUpdateEvidence074 @fixture } | Should -Throw '*exactly one validation JSON*'
    }
    It 'rejects a report with a different package digest' {
        $fixture=New-NrEvidenceFixture074
        $reportPath=Join-Path (Split-Path $fixture.ArchivePath) 'NexRoute-0.7.4-validation.json'
        $report=Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
        $report.release.packageSha256='0'*64
        $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $reportPath -Encoding UTF8
        { Confirm-NrUpdateEvidence074 @fixture } | Should -Throw '*package SHA-256 mismatch*'
    }
    It 'rejects a failed subject attestation' {
        $fixture=New-NrEvidenceFixture074
        $fixture.SubjectVerifier={param($exe,$path) [pscustomobject]@{verified=($path -notlike '*.md');subject=$path}}
        { Confirm-NrUpdateEvidence074 @fixture } | Should -Throw '*Attestation verification failed*'
    }
    It 'rejects an asset URL with the correct prefix but incorrect filename' {
        $fixture=New-NrEvidenceFixture074
        $fixture.Release.assets[0].browser_download_url+='?unexpected=1'
        { Confirm-NrUpdateEvidence074 @fixture } | Should -Throw '*Unexpected release asset URL*'
    }
    It 'refuses a live legacy PID without process identity' {
        $folder=Join-Path $TestDrive 'legacy-pid'
        $runtime=Get-NrDotRuntimeDirectory -Root $folder
        Set-Content -LiteralPath (Join-Path $runtime 'dnsproxy.pid') -Value $PID -Encoding ASCII
        { Stop-NrDotRuntime -Root $folder -KeepTask } | Should -Throw '*no verified identity*'
    }
    It 'preserves static IPv4 and automatic IPv6 mode separately' {
        $rows=@(Get-NrDnsAdapterSnapshot -Adapters @([pscustomobject]@{ifIndex=5;Name='Fixture'}) -AddressReader {
            param($index,$family)
            [pscustomobject]@{ServerAddresses=@(if($family -eq 'IPv4') {'192.0.2.53'}else{'2001:db8::53'})}
        } -ModeReader {param($index,$family,$guid) if($family -eq 'IPv4') {'static'}else{'automatic'}})
        $rows[0].families[0].mode | Should -Be 'static'
        $rows[0].families[1].mode | Should -Be 'automatic'
        $script:restored074=@()
        Restore-NrDnsAdapterSnapshot -Snapshot $rows -FamilySetter {param($index,$family,$addresses,$reset) $script:restored074+=@("$family/$reset")} -CacheFlusher {}
        $script:restored074 | Should -Be @('IPv4/False','IPv6/True')
    }
    It 'rejects a missing family instead of silently constructing a partial snapshot' {
        { Get-NrDnsAdapterSnapshot -Adapters @([pscustomobject]@{ifIndex=5;Name='Fixture'}) -AddressReader {
            param($index,$family)
            if($family -eq 'IPv4') { [pscustomobject]@{ServerAddresses=@('192.0.2.53')} }
        } } | Should -Throw '*complete DNS snapshot*'
    }
}
