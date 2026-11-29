Describe 'NexRoute installation layout verification' {
    BeforeAll {
        $repo=Split-Path -Parent $PSScriptRoot
        . (Join-Path $repo 'overlay/.service/next/nexroute-common.ps1')
    }
    BeforeEach {
        $root=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
    }
    It 'rejects the source overlay instead of displaying a misleading runtime' {
        { Assert-NrInstallationLayout -RootPath (Join-Path $repo 'overlay') } | Should -Throw '*NR-LAYOUT-INCOMPLETE*'
    }
    It 'rejects a partial extraction with version and engine but no strategy files' {
        New-Item -ItemType Directory -Path (Join-Path $root '.service'),(Join-Path $root 'bin') | Out-Null
        Set-Content -LiteralPath (Join-Path $root '.service/version.txt') -Value '0.7.3' -Encoding ASCII
        New-Item -ItemType File -Path (Join-Path $root 'bin/winws.exe'),(Join-Path $root 'service.bat') | Out-Null
        { Assert-NrInstallationLayout -RootPath $root } | Should -Throw '*strategy BAT files*'
    }
    It 'accepts a complete layout with a canonical version and a strategy' {
        New-Item -ItemType Directory -Path (Join-Path $root '.service'),(Join-Path $root 'bin') | Out-Null
        Set-Content -LiteralPath (Join-Path $root '.service/version.txt') -Value '0.7.3' -Encoding ASCII
        New-Item -ItemType File -Path (Join-Path $root 'bin/winws.exe'),(Join-Path $root 'general (ALT).bat') | Out-Null
        { Assert-NrInstallationLayout -RootPath $root } | Should -Not -Throw
        Set-Content -LiteralPath (Join-Path $root '.service/version.txt') -Value 'unknown' -Encoding ASCII
        { Assert-NrInstallationLayout -RootPath $root } | Should -Throw '*Invalid .service/version.txt*'
    }
    It 'guards entrypoints before invoking the updater, console or elevation' {
        foreach ($name in @('nexroute.bat','service.bat')) {
            $source=Get-Content -LiteralPath (Join-Path $repo ('overlay/'+$name)) -Raw
            $source | Should -Match 'if not exist "%NEXROUTE_ROOT%\\.service\\version\.txt" goto :incomplete_package'
            $source | Should -Match 'Incomplete installation or source overlay'
        }
        $common=Get-Content -LiteralPath (Join-Path $repo 'overlay/.service/next/nexroute-common.ps1') -Raw -Encoding UTF8
        $common | Should -Not -Match "else \{ '0\.6\.5' \}"
    }
}
