Describe 'NexRoute updater inventory and crash recovery' {
    BeforeAll {
        $script:sourceRoot=Split-Path -Parent $PSScriptRoot
        $script:driver=Join-Path $script:sourceRoot 'overlay/.service/nexroute-updater.ps1'
        Import-Module (Join-Path $script:sourceRoot 'scripts/NexRoute.PackageInventory.psm1') -Force
    }
    BeforeEach {
        $script:installPath=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:service=Join-Path $script:installPath '.service'
        New-Item -ItemType Directory -Path $script:service -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:service 'version.txt') -Value '0.9.2' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $script:installPath 'nexroute.bat') -Value 'original' -Encoding ASCII
    }
    It 'rejects a malformed <field> in an otherwise complete package' -ForEach @(
        @{field='digest'},@{field='length'},@{field='duplicate'},@{field='version'},@{field='algorithm'}
    ) {
        New-NrPackageInventory090 -Root $script:installPath -Version '0.9.2'
        $path=Join-Path $script:service 'sbom.cdx.json'
        $bom=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        switch ($field) {
            'digest' { $bom.components[0].hashes[0].content='0'*64 }
            'length' { $bom.components[0].properties[0].value='0' }
            'duplicate' { $bom.components[1]=$bom.components[0] }
            'version' { $bom.metadata.component.version='0.8.0' }
            'algorithm' { $bom.components[0].hashes[0].alg='different' }
        }
        $bom | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $path -Encoding UTF8
        { Test-NrPackageInventory090 -Root $script:installPath -Version '0.9.2' } | Should -Throw '*inventory*'
    }
    It 'refuses a directory link even when it points at an empty directory' {
        New-NrPackageInventory090 -Root $script:installPath -Version '0.9.2'
        $target=New-Item -ItemType Directory -Path (Join-Path $TestDrive 'other')
        $kind=if ($env:OS -eq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        $link=New-Item -ItemType $kind -Path (Join-Path $script:installPath 'alias') -Target $target.FullName
        try { { Test-NrPackageInventory090 -Root $script:installPath -Version '0.9.2' } | Should -Throw '*reparse point*' }
        finally { [IO.Directory]::Delete($link.FullName) }
    }
    It 'persists a stopping journal first and restores runtime after a preparation error' {
        . $script:driver -Mode Status -Root $script:installPath -Json | Out-Null
        $marker=Join-Path $script:installPath 'journal.json'
        $trace=New-Object 'System.Collections.Generic.List[string]'
        function Save-NexRouteRuntimeSnapshot { return $true }
        function Stop-NrOwnedRuntime073 {
            param($Root)
            $trace.Add((Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json).phase)
            throw 'fixture stop failed'
        }
        function Start-NexRouteRuntime { param($WasRunning) $trace.Add("restart/$WasRunning") }
        { Start-NexRouteFileChange -JournalPath $marker -Backup 'test' -FromVersion '0.9.2' -ToVersion '0.9.3' } | Should -Throw '*fixture stop failed*'
        $trace.ToArray() | Should -Be @('stopping','restart/True')
        Test-Path -LiteralPath $marker | Should -BeFalse
    }
    It 'does not stop anything if the journal cannot be persisted' {
        . $script:driver -Mode Status -Root $script:installPath -Json | Out-Null
        function Save-NexRouteRuntimeSnapshot { return $false }
        function Write-NexRouteUtf8Json { param($Path,$Value) throw 'fixture no disk space' }
        function Stop-NrOwnedRuntime073 { throw 'stopped too early' }
        { Start-NexRouteFileChange -JournalPath (Join-Path $script:installPath 'journal.json') -Backup 'test' -FromVersion '0.9.2' -ToVersion '0.9.3' } | Should -Throw '*no disk space*'
    }
    It 'resumes a pre-copy interruption without deleting newer user files' {
        . $script:driver -Mode Status -Root $script:installPath -Json | Out-Null
        $source=New-NexRouteBackup -FromVersion '0.9.2' -ToVersion '0.9.3'
        $pendingPath=Join-Path $backupRoot 'pending-update.json'
        Write-NexRouteUtf8Json -Path $pendingPath -Value @{
            schemaVersion=1;installationId=$installationId;backupPath=$source;fromVersion='0.9.2'
            toVersion='0.9.3';wasRunning=$false;runtimeBefore=$null;phase='stopping'
        }
        $personal=Join-Path $script:installPath 'new.txt'
        Set-Content -LiteralPath $personal -Value 'user data'
        & $script:driver -Mode Status -Root $script:installPath -Json | Out-Null
        Test-Path -LiteralPath $pendingPath | Should -BeFalse
        Get-Content -LiteralPath $personal | Should -Be 'user data'
    }
    It 'keeps the journal and rejects <reason> before runtime shutdown' -ForEach @(
        @{reason='unknown-phase';errorText='*Unknown pending update phase*'}
        @{reason='different-version';errorText='*versions do not match*'}
        @{reason='tampered-backup';errorText='*integrity mismatch*'}
        @{reason='wrong-type';errorText='*runtime state is invalid*'}
        @{reason='foreign-installation';errorText='*ownership*'}
    ) {
        . $script:driver -Mode Status -Root $script:installPath -Json | Out-Null
        $source=New-NexRouteBackup -FromVersion '0.9.2' -ToVersion '0.9.3'
        $pendingPath=Join-Path $backupRoot 'pending-update.json'
        $entry=@{
            schemaVersion=1;installationId=$installationId;backupPath=$source;fromVersion='0.9.2'
            toVersion='0.9.3';wasRunning=$false;runtimeBefore=$null;phase='replacing'
        }
        switch ($reason) {
            'unknown-phase' { $entry.phase='other' }
            'different-version' { $entry.fromVersion='0.1.1' }
            'tampered-backup' { Set-Content -LiteralPath (Join-Path $source 'nexroute.bat') -Value 'changed' }
            'wrong-type' { $entry.wasRunning='false' }
            'foreign-installation' { $entry.installationId='elsewhere' }
        }
        Write-NexRouteUtf8Json -Path $pendingPath -Value $entry
        function Stop-NrOwnedRuntime073 { throw 'stopped too early' }
        { Resume-NexRouteFileChange -JournalPath $pendingPath } | Should -Throw $errorText
        Test-Path -LiteralPath $pendingPath | Should -BeTrue
        Get-Content -LiteralPath (Join-Path $script:installPath 'nexroute.bat') | Should -Be 'original'
    }
}
