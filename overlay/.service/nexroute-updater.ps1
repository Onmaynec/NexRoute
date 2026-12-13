[CmdletBinding()]
param(
    [ValidateSet('Auto', 'Check', 'Install', 'Menu', 'Rollback', 'Status')]
    [string]$Mode = 'Menu',
    [string]$Root,
    [string]$ReleaseMetadataPath,
    [string]$AssetDirectory,
    [ValidateRange(1, 168)]
    [int]$CheckIntervalHours = 24,
    [switch]$Force,
    [switch]$Json,
    [switch]$NonInteractive
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = Split-Path -Parent $PSScriptRoot
}
$Root = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
$serviceDirectory = Join-Path $Root '.service'
$versionPath = Join-Path $serviceDirectory 'version.txt'
$statePath = Join-Path $serviceDirectory 'update-state.json'
$autoFlagPath = Join-Path $Root 'utils\check_updates.enabled'
$languagePath = Join-Path $serviceDirectory 'language.txt'
$rootIdentity = $Root
if ($env:OS -eq 'Windows_NT') { $rootIdentity=$rootIdentity.ToLowerInvariant() }
$rootHasher=[Security.Cryptography.SHA256]::Create()
try { $installationId=[BitConverter]::ToString($rootHasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($rootIdentity))).Replace('-','').ToLowerInvariant() }
finally { $rootHasher.Dispose() }
$backupRoot = Join-Path (Join-Path (Split-Path -Parent $Root) 'NexRoute-backups') $installationId
$repository = 'Onmaynec/NexRoute'
$releaseApi = "https://api.github.com/repos/$repository/releases/latest"
$workingRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('nexroute-update-{0}' -f [guid]::NewGuid().ToString('N'))
$mutex = $null
$mutexAcquired = $false
. (Join-Path $PSScriptRoot 'next/nexroute-runtime-safety.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-workers.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-portable-verifier.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-attestation-v2.ps1')
. (Join-Path $PSScriptRoot 'next/nexroute-update-evidence-074.ps1')
$script:NrRuntimeBefore073=$null

function Get-NexRoutePropertyValue {
    param($InputObject, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $InputObject) { return $null }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Write-NexRouteUtf8Json {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Value)
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $jsonText = $Value | ConvertTo-Json -Depth 20
    $temporary=$Path+'.tmp-'+[guid]::NewGuid().ToString('N')
    try {
        [IO.File]::WriteAllText($temporary,$jsonText+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) {
            if ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) { throw 'Refusing to replace linked updater state.' }
            [IO.File]::Replace($temporary,$Path,[NullString]::Value)
        } else { [IO.File]::Move($temporary,$Path) }
    } finally { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
}

function Get-NexRouteCurrentVersion {
    if (-not (Test-Path -LiteralPath $versionPath -PathType Leaf)) {
        throw "NexRoute version file was not found: $versionPath"
    }
    $value = (Get-Content -LiteralPath $versionPath -Raw -Encoding UTF8).Trim()
    if ($value -notmatch '^\d+\.\d+\.\d+$') {
        throw "Invalid installed NexRoute version: $value"
    }
    return $value
}

function ConvertTo-NexRouteVersion {
    param([Parameter(Mandatory)][string]$Value)
    $normalized = $Value.Trim()
    if ($normalized.StartsWith('v', [System.StringComparison]::OrdinalIgnoreCase)) {
        $normalized = $normalized.Substring(1)
    }
    if ($normalized -notmatch '^\d+\.\d+\.\d+$') {
        throw "Invalid semantic version: $Value"
    }
    return [version]$normalized
}

function Get-NexRouteLanguage {
    if (Test-Path -LiteralPath $languagePath -PathType Leaf) {
        try {
            $value = (Get-Content -LiteralPath $languagePath -Raw -Encoding ASCII).Trim().ToUpperInvariant()
            if ($value -eq 'RU') { return 'RU' }
        } catch { }
    }
    return 'EN'
}

function New-NexRouteUpdateState {
    return [ordered]@{
        schemaVersion = 1
        repository = $repository
        currentVersion = $null
        latestVersion = $null
        autoEnabled = $false
        lastCheckUtc = $null
        nextCheckUtc = $null
        lastStatus = 'never-checked'
        lastMessage = $null
        lastUpdateUtc = $null
        lastBackupPath = $null
        lastPackageSha256 = $null
    }
}

function Read-NexRouteUpdateState {
    $state = New-NexRouteUpdateState
    if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        try {
            $stored = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($key in @($state.Keys)) {
                $value = Get-NexRoutePropertyValue -InputObject $stored -Name $key
                if ($null -ne $value) { $state[$key] = $value }
            }
        } catch {
            $state.lastStatus = 'state-recovered'
            $state.lastMessage = $_.Exception.Message
        }
    }
    $state.currentVersion = Get-NexRouteCurrentVersion
    $state.autoEnabled = Test-Path -LiteralPath $autoFlagPath -PathType Leaf
    return $state
}

function Save-NexRouteUpdateState {
    param([Parameter(Mandatory)]$State)
    $State.currentVersion = Get-NexRouteCurrentVersion
    $State.autoEnabled = Test-Path -LiteralPath $autoFlagPath -PathType Leaf
    Write-NexRouteUtf8Json -Path $statePath -Value $State
}

function Get-NexRouteLatestRelease {
    if ($ReleaseMetadataPath) {
        if (-not (Test-Path -LiteralPath $ReleaseMetadataPath -PathType Leaf)) {
            throw "Release metadata file was not found: $ReleaseMetadataPath"
        }
        $release = Get-Content -LiteralPath $ReleaseMetadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        $headers = @{
            Accept = 'application/vnd.github+json'
            'User-Agent' = 'NexRoute-Secure-Updater'
            'X-GitHub-Api-Version' = '2022-11-28'
        }
        $release = Invoke-RestMethod -Uri $releaseApi -Headers $headers -Method Get -TimeoutSec 20
    }

    if ([bool](Get-NexRoutePropertyValue -InputObject $release -Name 'draft')) {
        throw 'The latest GitHub release is a draft.'
    }
    if ([bool](Get-NexRoutePropertyValue -InputObject $release -Name 'prerelease')) {
        throw 'Prerelease builds are not accepted by the stable updater.'
    }

    $tag = [string](Get-NexRoutePropertyValue -InputObject $release -Name 'tag_name')
    if ($tag -notmatch '^v?(\d+\.\d+\.\d+)$') {
        throw "Latest release tag is not a stable semantic version: $tag"
    }
    $latestVersion = $Matches[1]
    $archiveName = "NexRoute-$latestVersion-win-x64.zip"
    $checksumName = "$archiveName.sha256"
    $assetsValue = Get-NexRoutePropertyValue -InputObject $release -Name 'assets'
    $assets = @($assetsValue)
    $archiveAssets = @($assets | Where-Object { [string](Get-NexRoutePropertyValue -InputObject $_ -Name 'name') -eq $archiveName })
    $checksumAssets = @($assets | Where-Object { [string](Get-NexRoutePropertyValue -InputObject $_ -Name 'name') -eq $checksumName })
    if ($archiveAssets.Count -ne 1) {
        throw "Expected exactly one release archive named $archiveName, got $($archiveAssets.Count)."
    }
    if ($checksumAssets.Count -ne 1) {
        throw "Expected exactly one checksum asset named $checksumName, got $($checksumAssets.Count)."
    }

    if (-not $AssetDirectory) {
        foreach ($asset in @($archiveAssets[0], $checksumAssets[0])) {
            $downloadUrl = [string](Get-NexRoutePropertyValue -InputObject $asset -Name 'browser_download_url')
            if ($downloadUrl -notmatch '^https://github\.com/Onmaynec/NexRoute/releases/download/') {
                throw "Release asset URL is outside the trusted NexRoute release path: $downloadUrl"
            }
        }
    }

    return [pscustomobject]@{
        Version = $latestVersion
        RawRelease = $release
        Tag = $tag
        ArchiveName = $archiveName
        ChecksumName = $checksumName
        ArchiveAsset = $archiveAssets[0]
        ChecksumAsset = $checksumAssets[0]
        PublishedAt = [string](Get-NexRoutePropertyValue -InputObject $release -Name 'published_at')
        HtmlUrl = [string](Get-NexRoutePropertyValue -InputObject $release -Name 'html_url')
    }
}

function Receive-NexRouteReleaseAsset {
    param(
        [Parameter(Mandatory)]$Asset,
        [Parameter(Mandatory)][string]$Destination
    )
    $name = [string](Get-NexRoutePropertyValue -InputObject $Asset -Name 'name')
    if ($AssetDirectory) {
        $source = Join-Path $AssetDirectory $name
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "Local release asset was not found: $source"
        }
        Copy-Item -LiteralPath $source -Destination $Destination -Force
        return
    }

    $headers = @{
        Accept = 'application/octet-stream'
        'User-Agent' = 'NexRoute-Secure-Updater'
    }
    $url = [string](Get-NexRoutePropertyValue -InputObject $Asset -Name 'browser_download_url')
    Invoke-WebRequest -Uri $url -Headers $headers -OutFile $Destination -UseBasicParsing -TimeoutSec 60
}

function Get-NexRoutePackageRoot {
    param(
        [Parameter(Mandatory)][string]$ExtractDirectory,
        [Parameter(Mandatory)][string]$ExpectedVersion
    )

    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $directVersion = Join-Path $ExtractDirectory '.service\version.txt'
    if ((Test-Path -LiteralPath $directVersion -PathType Leaf) -and
        (Test-Path -LiteralPath (Join-Path $ExtractDirectory 'nexroute.bat') -PathType Leaf)) {
        [void]$candidates.Add([System.IO.Path]::GetFullPath($ExtractDirectory))
    }

    $versionFiles = @(Get-ChildItem -LiteralPath $ExtractDirectory -Filter 'version.txt' -File -Recurse -ErrorAction Stop | Where-Object {
        $_.Directory.Name -eq '.service'
    })
    foreach ($file in $versionFiles) {
        $candidate = Split-Path -Parent $file.Directory.FullName
        if (Test-Path -LiteralPath (Join-Path $candidate 'nexroute.bat') -PathType Leaf) {
            $fullCandidate = [System.IO.Path]::GetFullPath($candidate)
            if (-not $candidates.Contains($fullCandidate)) { [void]$candidates.Add($fullCandidate) }
        }
    }

    if ($candidates.Count -ne 1) {
        throw "Expected exactly one NexRoute package root, got $($candidates.Count)."
    }

    $packageRoot = $candidates[0]
    $required = @(
        'nexroute.bat',
        'nexroute-update.cmd',
        'service.bat',
        '.service/version.txt',
        '.service/nexroute-updater.ps1',
        '.service/upstream-lock.json',
        '.service/patch-report.json',
        '.service/i18n/nexroute-pages-update.ps1',
        'bin/winws.exe'
    )
    if ([version]$ExpectedVersion -ge [version]'0.7.4') {
        $required += @(
        'service.bat','nexroute.bat','nexroute-update.cmd','nexroute-tray.cmd','nexroute-tray-install.cmd','nexroute-validation.cmd',
        '.service/legacy-service.bat','.service/nexroute-console.ps1','.service/nexroute-monitor.ps1','.service/nexroute-tray.ps1',
        '.service/nexroute-updater.ps1','.service/nexroute-updater-entry.ps1','.service/nexroute-runtime-action.ps1','.service/nexroute-worker-host.ps1','.service/portable-tools.json',
        '.service/native/NexRoute.Tray.exe','.service/native/NexRoute.Notifier.exe','.service/native/NexRoute.Dashboard.exe','.service/native/NexRoute.Validation.exe',
        '.service/next/nexroute-common.ps1','.service/next/nexroute-strategies.ps1','.service/next/nexroute-runtime-safety.ps1',
        '.service/next/nexroute-network.ps1','.service/next/nexroute-diagnostics.ps1','.service/next/nexroute-management.ps1',
        '.service/next/nexroute-update.ps1','.service/next/nexroute-workers.ps1','.service/next/nexroute-worker-scopes-072.ps1','.service/next/nexroute-worker-plans.ps1',
        '.service/next/nexroute-runtime-extensions.ps1','.service/next/nexroute-portable-verifier.ps1','.service/next/nexroute-attestation-v2.ps1',
        '.service/next/nexroute-dot.ps1','.service/next/nexroute-dot-snapshot-v2.ps1','.service/next/nexroute-tray-install.ps1',
        '.service/next/nexroute-notifications.ps1','.service/next/nexroute-network-profiles-v2.ps1','.service/next/nexroute-network-profiles-v2-fixes.ps1',
        '.service/next/nexroute-repair-v2.ps1','.service/next/nexroute-repair-v2-fixes.ps1',
        '.service/next/nexroute-strategy-builder-v2.ps1','.service/next/nexroute-strategy-builder-v2-fixes.ps1',
        '.service/next/nexroute-strategy-manifest.ps1','.service/strategy-manifest.json',
        '.service/next/nexroute-diagnostics-071.ps1','.service/next/nexroute-worker-ui-072.ps1',
        '.service/strategy-refresh-report.json',
        '.service/next/nexroute-ipv6-runtime-v2.ps1','.service/next/nexroute-ipv6-runtime-v2-fixes.ps1','.service/next/nexroute-family-probe.ps1',
        '.service/next/nexroute-media.ps1','.service/next/nexroute-strategy-lab-v2.ps1','.service/next/nexroute-strategy-lab-classic.ps1',
        '.service/next/nexroute-update-transaction.ps1','.service/next/nexroute-diagnostics-fixes.ps1','utils/test zapret.ps1',
        '.service/next/nexroute-update-evidence-074.ps1','bin/WinDivert.dll','bin/WinDivert64.sys','bin/winws.exe',
        'NexRoute.lnk','.service/nexroute.ico','.service/nexroute-ui.ps1','.service/nexroute-services.ps1','.service/services.json','.service/services-state.json','.service/i18n/ru.json','.service/i18n/en.json','.service/i18n/nexroute-theme.ps1','.service/i18n/nexroute-pages.ps1','.service/i18n/nexroute-services-ui.ps1','.service/language.txt','assets/nexroute-mark.svg','docs/SERVICES.md','NEXROUTE_BUILD_INFO.txt','.service/next/nexroute-dot-bootstrap.ps1','.service/next/nexroute-hotfix-062.ps1'
        )
    }
    foreach ($relativePath in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $packageRoot $relativePath) -PathType Leaf)) {
            throw "Downloaded package is incomplete. Missing: $relativePath"
        }
    }

    $packageVersion = (Get-Content -LiteralPath (Join-Path $packageRoot '.service/version.txt') -Raw -Encoding UTF8).Trim()
    if ($packageVersion -ne $ExpectedVersion) {
        throw "Downloaded package version $packageVersion differs from release version $ExpectedVersion."
    }

    $patchReport = Get-Content -LiteralPath (Join-Path $packageRoot '.service/patch-report.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $targetCount = [int](Get-NexRoutePropertyValue -InputObject (Get-NexRoutePropertyValue -InputObject $patchReport -Name 'summary') -Name 'targetCount')
    $expectedStrategyCount = switch ($targetCount) {
        23 { 21 }
        24 { 22 }
        default { throw "Downloaded package patch report contains unsupported target count: $targetCount." }
    }

    $strategies = @(Get-ChildItem -LiteralPath $packageRoot -Filter '*.bat' -File | Where-Object {
        $_.Name -notin @('service.bat', 'nexroute.bat', 'nexroute-update.cmd')
    })
    if ($strategies.Count -ne $expectedStrategyCount) {
        throw "Downloaded package contains $($strategies.Count) strategies, but its patch report requires $expectedStrategyCount."
    }

    if ([version]$ExpectedVersion -ge [version]'0.7.4') {
        if ($targetCount -ne 24) { throw 'This NexRoute version requires 24 upstream patch targets.' }
        . (Join-Path $PSScriptRoot 'next/nexroute-strategy-manifest.ps1')
        $manifest=Read-NrStrategyManifest -Path (Join-Path $packageRoot '.service/strategy-manifest.json') -PayloadRoot $packageRoot
        if (@($manifest.Catalog).Count -ne 21) { throw 'NexRoute strategy manifest is incomplete.' }
        $serviceManifest=Get-Content -LiteralPath (Join-Path $packageRoot '.service/services.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([int]$serviceManifest.schemaVersion -ne 2 -or @($serviceManifest.services).Count -ne 15 -or @($serviceManifest.services.id | Sort-Object -Unique).Count -ne 15) { throw 'NexRoute service manifest is incomplete.' }
    }
    if ([version]$ExpectedVersion -ge [version]'0.9.0') {
        foreach($relativePath in @('.service/sbom.cdx.json','.service/next/nexroute-observability-090.ps1')) {
            if (-not (Test-Path -LiteralPath (Join-Path $packageRoot $relativePath) -PathType Leaf)) { throw "Incomplete $ExpectedVersion package: $relativePath" }
        }
        # Load from the installed updater, never from downloaded scripts.
        # Recovery must still work if the last copy stopped before this file.
        . (Join-Path $PSScriptRoot 'next/nexroute-package-inventory.ps1')
        $null=Test-NrPackageInventory090 -Root $packageRoot -Version $ExpectedVersion
    }
    if ([version]$ExpectedVersion -ge [version]'0.9.3' -and
        -not (Test-Path -LiteralPath (Join-Path $packageRoot '.service/next/nexroute-package-inventory.ps1') -PathType Leaf)) {
        throw 'Downloaded package is missing the updater inventory verifier.'
    }
    return $packageRoot
}

function Get-NexRouteVerifiedPackage {
    param([Parameter(Mandatory)]$Release)

    $downloadDirectory = Join-Path $workingRoot 'download'
    $extractDirectory = Join-Path $workingRoot 'extract'
    New-Item -ItemType Directory -Path $downloadDirectory, $extractDirectory -Force | Out-Null

    $archivePath = Join-Path $downloadDirectory $Release.ArchiveName
    $checksumPath = Join-Path $downloadDirectory $Release.ChecksumName
    Receive-NexRouteReleaseAsset -Asset $Release.ArchiveAsset -Destination $archivePath
    Receive-NexRouteReleaseAsset -Asset $Release.ChecksumAsset -Destination $checksumPath

    if ((Get-Item -LiteralPath $archivePath).Length -lt 100KB) {
        throw 'Downloaded NexRoute archive is unexpectedly small.'
    }

    $checksumLines = @(Get-Content -LiteralPath $checksumPath -Encoding ASCII | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_)
    })
    if ($checksumLines.Count -ne 1) {
        throw 'Checksum asset must contain exactly one non-empty line.'
    }
    $checksumMatch = [regex]::Match(
        $checksumLines[0].Trim(),
        '^(?<hash>[0-9a-fA-F]{64})\s+\*?(?<name>NexRoute-\d+\.\d+\.\d+-win-x64\.zip)$'
    )
    if (-not $checksumMatch.Success) {
        throw 'Checksum asset has an invalid format.'
    }
    if ($checksumMatch.Groups['name'].Value -ne $Release.ArchiveName) {
        throw 'Checksum asset references a different archive.'
    }

    $expectedSha256 = $checksumMatch.Groups['hash'].Value.ToLowerInvariant()
    $actualSha256 = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $expectedSha256) {
        throw "NexRoute package SHA-256 mismatch. Expected $expectedSha256, got $actualSha256."
    }

    $download={ param($asset,$destination) Receive-NexRouteReleaseAsset -Asset $asset -Destination $destination }
    $evidence=Confirm-NrUpdateEvidence074 -Release $Release.RawRelease -ArchivePath $archivePath -ChecksumPath $checksumPath -EvidenceDirectory (Join-Path $workingRoot 'evidence') -ManifestPath (Join-Path $PSScriptRoot 'portable-tools.json') -Download $download

    Expand-NrPortableToolArchive -ArchivePath $archivePath -Destination $extractDirectory | Out-Null
    $packageRoot = Get-NexRoutePackageRoot -ExtractDirectory $extractDirectory -ExpectedVersion $Release.Version

    if ($evidence) {
        Install-NrSignedValidationReport -Root $packageRoot -JsonPath $evidence.json -MarkdownPath $evidence.markdown -Validation $evidence.validation -Verifier $evidence.verifier -VerifiedSubjects $evidence.subjects -SourceAssetName $evidence.sourceAsset | Out-Null
    }
    return [pscustomobject]@{
        Root = $packageRoot
        Archive = $archivePath
        Sha256 = $actualSha256
        Version = $Release.Version
    }
}

function Copy-NexRouteDirectoryContents {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $Source -Force -ErrorAction Stop)) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing to copy reparse point: $($item.Name)" }
        $target = Join-Path $Destination $item.Name
        if (Test-Path -LiteralPath $target) {
            $targetItem=Get-Item -LiteralPath $target -Force
            if (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing to overwrite reparse point: $($item.Name)" }
        }
        if ($item.PSIsContainer) {
            if (-not (Test-Path -LiteralPath $target -PathType Container)) {
                New-Item -ItemType Directory -Path $target -Force | Out-Null
            }
            Copy-NexRouteDirectoryContents -Source $item.FullName -Destination $target
        } else {
            Copy-Item -LiteralPath $item.FullName -Destination $target -Force
        }
    }
}

function Copy-NexRoutePreservedState {
    param([Parameter(Mandatory)][string]$SourceRoot,[Parameter(Mandatory)][string]$Destination)
    $preserved = @(
        '.service/language.txt',
        '.service/services-state.json',
        '.service/update-state.json',
        '.service/next-state.json',
        '.service/custom-services.json',
        '.service/user-list-integrity.json',
        '.service/monitor-state.json',
        '.service/ui-settings.json',
        '.service/network-profiles-v2.json',
        '.service/dot',
        '.service/dns-backups',
        '.service/history',
        '.service/logs',
        '.service/profiles',
        '.service/ip-source-cache',
        '.service/backups',
        'utils/check_updates.enabled',
        'utils/game_filter.enabled',
        'lists/list-general-user.txt',
        'lists/list-exclude-user.txt',
        'lists/ipset-services-user.txt',
        'lists/ipset-exclude-user.txt',
        'lists/ipset-all.txt'
    )
    foreach ($relativePath in $preserved) {
        $source = Join-Path $SourceRoot $relativePath
        if (-not (Test-Path -LiteralPath $source)) { continue }
        $target = Join-Path $Destination $relativePath
        $targetParent = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $targetParent -PathType Container)) {
            New-Item -ItemType Directory -Path $targetParent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $source -PathType Container) {
            if (-not (Test-Path -LiteralPath $target -PathType Container)) {
                New-Item -ItemType Directory -Path $target -Force | Out-Null
            }
            Copy-NexRouteDirectoryContents -Source $source -Destination $target
        } else {
            Copy-Item -LiteralPath $source -Destination $target -Force
        }
    }
}

function Restore-NexRoutePreservedState {
    param([Parameter(Mandatory)][string]$Source)
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { return }
    Copy-NexRouteDirectoryContents -Source $Source -Destination $Root
}

function Save-NexRouteRuntimeSnapshot {
    if ($env:OS -ne 'Windows_NT') { return $false }
    $legacy=Get-NrOwnedService073 -Root $Root
    $workers=@(Get-NrWorkerStates -Root $Root | Where-Object { $_.status -eq 'running' })
    $active=@($workers | Where-Object { (Get-NrWorkerProcessIdentity -State $_).status -eq 'verified' })
    $script:NrRuntimeBefore073=[pscustomobject]@{legacyRunning=($null -ne $legacy -and $legacy.State -eq 'Running');workers=$active}
    return ($script:NrRuntimeBefore073.legacyRunning -or $active.Count -gt 0)
}

function Start-NexRouteRuntime {
    param([bool]$WasRunning)
    if (-not $WasRunning -or $env:OS -ne 'Windows_NT') { return $null }
    if ($script:NrRuntimeBefore073.legacyRunning) {
        $service=Get-NrOwnedService073 -Root $Root -RequireOwnership
        if (-not $service) { throw 'Previously running owned NexRoute service is missing.' }
        if ($service.State -ne 'Running') { Start-Service -Name zapret -ErrorAction Stop }
        (Get-Service -Name zapret).WaitForStatus('Running',[TimeSpan]::FromSeconds(10))
    }
    foreach ($worker in @($script:NrRuntimeBefore073.workers)) {
        $state=Read-NrWorkerState -Root $Root -ServiceId $worker.serviceId
        if ($state -and (Test-NrWorkerProcess -State $state)) { continue }
        Start-NrServiceWorker -Root $Root -ServiceId $worker.serviceId -Strategy $worker.strategy -Executable $worker.executable -Arguments ([string[]]$worker.arguments) -FilterTokens ([string[]]$worker.filterTokens) -Generation ([int]$worker.generation+1) | Out-Null
    }
    return 'Owned NexRoute runtime restored.'
}

function New-NexRouteBackup {
    param(
        [Parameter(Mandatory)][string]$FromVersion,
        [Parameter(Mandatory)][string]$ToVersion,
        [string]$Prefix = 'update'
    )
    foreach ($directory in @((Split-Path -Parent $backupRoot),$backupRoot)) {
        if (Test-Path -LiteralPath $directory) {
            if (((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Backup store is a reparse point.' }
        }
        else { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    }
    $name = '{0}-{1}-to-{2}-{3}' -f $Prefix, $FromVersion, $ToVersion, ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fffffff')+'-'+[guid]::NewGuid().ToString('N'))
    $path = Join-Path $backupRoot $name
    New-Item -ItemType Directory -Path $path -Force | Out-Null
    Assert-NrTreeNoReparse074 -Path $Root
    Copy-NexRouteDirectoryContents -Source $Root -Destination $path
    $files=@(Get-ChildItem -LiteralPath $path -File -Recurse -Force | ForEach-Object {
        [pscustomobject]@{path=$_.FullName.Substring($path.Length).TrimStart('\','/');sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}
    })
    Write-NexRouteUtf8Json -Path ($path+'.json') -Value ([ordered]@{schemaVersion=1;installationId=$installationId;fromVersion=$FromVersion;toVersion=$ToVersion;files=$files})
    return $path
}

function Assert-NexRouteBackupOwnership {
    param([Parameter(Mandatory)][string]$Path)
    $full=[IO.Path]::GetFullPath($Path)
    if ((Split-Path -Parent $full) -ne [IO.Path]::GetFullPath($backupRoot)) { throw 'Backup is outside the installation backup store.' }
    foreach ($directory in @((Split-Path -Parent $backupRoot),$backupRoot,$full,($full+'.json'))) {
        if (((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Backup store contains a reparse point.' }
    }
    $record=Get-Content -LiteralPath ($full+'.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$record.schemaVersion -ne 1 -or [string]$record.installationId -ne $installationId) { throw 'Backup ownership is invalid.' }
    return $record
}

function Assert-NrTreeNoReparse074 {
    param([string]$Path)
    $item=Get-Item -LiteralPath $Path -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Refusing to operate on a reparse point.' }
    if ($item.PSIsContainer) {
        foreach ($child in @(Get-ChildItem -LiteralPath $Path -Force)) { Assert-NrTreeNoReparse074 -Path $child.FullName }
    }
}

function Assert-NexRouteBackupIntegrity {
    param([Parameter(Mandatory)][string]$Source)
    $record=Assert-NexRouteBackupOwnership -Path $Source
    Assert-NrTreeNoReparse074 -Path $Source
    $actualFiles=@(Get-ChildItem -LiteralPath $Source -File -Recurse -Force)
    if ($actualFiles.Count -ne @($record.files).Count) { throw 'Backup file count mismatch.' }
    $expected=@{}
    foreach ($entry in @($record.files)) {
        if ($expected.ContainsKey([string]$entry.path)) { throw 'Duplicate backup manifest path.' }
        $expected[[string]$entry.path]=[string]$entry.sha256
    }
    foreach ($file in $actualFiles) {
        $relative=$file.FullName.Substring($Source.Length).TrimStart('\','/')
        if (-not $expected.ContainsKey($relative) -or (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $expected[$relative]) { throw 'Backup file integrity mismatch.' }
    }
    $originalVersion=(Get-Content -LiteralPath (Join-Path $Source '.service/version.txt') -Raw -Encoding UTF8).Trim()
    if ($originalVersion -ne $record.fromVersion) { throw 'Backup source version mismatch.' }
    $null=ConvertTo-NexRouteVersion -Value $originalVersion
    return $record
}

function Restore-NexRouteExactBackup {
    param([Parameter(Mandatory)][string]$Source)
    $null=Assert-NexRouteBackupIntegrity -Source $Source
    Assert-NrTreeNoReparse074 -Path $Root
    function Restore-NrTree074 {
        param([string]$From,[string]$To)
        foreach ($item in @(Get-ChildItem -LiteralPath $To -Force)) {
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Cannot restore through a reparse point.' }
            $original=Join-Path $From $item.Name
            if (-not (Test-Path -LiteralPath $original)) {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            } else {
                $sourceItem=Get-Item -LiteralPath $original -Force
                if ($sourceItem.PSIsContainer -ne $item.PSIsContainer) { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop }
                elseif ($item.PSIsContainer) { Restore-NrTree074 -From $original -To $item.FullName }
            }
        }
    }
    Restore-NrTree074 -From $Source -To $Root
    Copy-NexRouteDirectoryContents -Source $Source -Destination $Root
}

function Limit-NexRouteBackups {
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) { return }
    $backups = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath ($_.FullName+'.json') -PathType Leaf } | Sort-Object LastWriteTimeUtc -Descending)
    foreach ($backup in @($backups | Select-Object -Skip 4)) {
        Assert-NexRouteBackupOwnership -Path $backup.FullName | Out-Null
        Assert-NrTreeNoReparse074 -Path $backup.FullName
        Remove-Item -LiteralPath $backup.FullName -Recurse -Force -ErrorAction Stop
        Remove-Item -LiteralPath ($backup.FullName+'.json') -Force -ErrorAction Stop
    }
}

function Test-NexRoutePostUpdateHealth {
    param(
        [Parameter(Mandatory)][string]$ExpectedVersion,
        [bool]$WasRunning = $false
    )

    if ([Environment]::GetEnvironmentVariable('NEXROUTE_UPDATE_FORCE_HEALTH_FAILURE') -eq '1') {
        throw 'NexRoute post-update health check was forced to fail for rollback validation.'
    }

    foreach ($relativePath in @(
        '.service/version.txt',
        '.service/nexroute-updater.ps1',
        '.service/upstream-lock.json',
        '.service/patch-report.json',
        'nexroute.bat',
        'nexroute-update.cmd',
        'service.bat'
    )) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $relativePath) -PathType Leaf)) {
            throw "NexRoute post-update health check failed: required file is missing: $relativePath"
        }
    }

    $installedVersion = Get-NexRouteCurrentVersion
    if ($installedVersion -ne $ExpectedVersion) {
        throw "NexRoute post-update health check failed: expected version $ExpectedVersion, got $installedVersion."
    }

    $patchReport = Get-Content -LiteralPath (Join-Path $Root '.service/patch-report.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $summary = Get-NexRoutePropertyValue -InputObject $patchReport -Name 'summary'
    $targetCount = [int](Get-NexRoutePropertyValue -InputObject $summary -Name 'targetCount')
    $expectedStrategyCount = switch ($targetCount) {
        23 { 21 }
        24 { 22 }
        default { throw "NexRoute post-update health check failed: unsupported patch target count: $targetCount." }
    }
    $installedStrategies = @(Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File | Where-Object {
        $_.Name -notin @('service.bat', 'nexroute.bat', 'nexroute-update.cmd')
    })
    if ($installedStrategies.Count -ne $expectedStrategyCount) {
        throw "NexRoute post-update health check failed: found $($installedStrategies.Count) strategies, but patch report requires $expectedStrategyCount."
    }

    if ($WasRunning -and $env:OS -eq 'Windows_NT') {
        $runtimeHealthy=$true
        if ($script:NrRuntimeBefore073.legacyRunning) {
            $service=Get-NrOwnedService073 -Root $Root -RequireOwnership
            $runtimeHealthy=($null -ne $service -and $service.State -eq 'Running')
        }
        foreach ($worker in @($script:NrRuntimeBefore073.workers)) {
            $state=Read-NrWorkerState -Root $Root -ServiceId $worker.serviceId
            if (-not $state -or -not (Test-NrWorkerProcess -State $state)) { $runtimeHealthy=$false }
        }
        if (-not $runtimeHealthy) {
            throw 'NexRoute post-update health check failed: runtime was active before the update but did not return to a healthy running state.'
        }
    }
    return $true
}
# Both update and manual rollback persist the pre-stop state first. A crash
# while stopping never warrants deleting or replacing the installation tree.
function Start-NexRouteFileChange {
    param([string]$JournalPath,[string]$Backup,[string]$FromVersion,[string]$ToVersion)
    if (Test-Path -LiteralPath $JournalPath) { throw 'A pending update must be resolved first.' }
    $wasRunning=Save-NexRouteRuntimeSnapshot
    $journal=[ordered]@{
        schemaVersion=1;installationId=$installationId;backupPath=$Backup
        fromVersion=$FromVersion;toVersion=$ToVersion;wasRunning=$wasRunning
        runtimeBefore=$script:NrRuntimeBefore073;phase='stopping'
    }
    Write-NexRouteUtf8Json -Path $JournalPath -Value $journal
    try {
        Stop-NrOwnedRuntime073 -Root $Root
        $journal.phase='replacing'
        Write-NexRouteUtf8Json -Path $JournalPath -Value $journal
        return $wasRunning
    } catch {
        $reason=$_.Exception.Message
        try {
            $null=Start-NexRouteRuntime -WasRunning $wasRunning
            Remove-Item -LiteralPath $JournalPath -Force -ErrorAction Stop
        } catch { throw "Preparation failed: $reason. Runtime recovery is pending: $($_.Exception.Message)" }
        throw "Update preparation failed before file replacement: $reason"
    }
}

function Resume-NexRouteFileChange {
    param([string]$JournalPath)
    if ((Get-Item -LiteralPath $JournalPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Pending update journal is a reparse point.'
    }
    $journal=Get-Content -LiteralPath $JournalPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$journal.schemaVersion -ne 1 -or [string]$journal.installationId -ne $installationId -or
        $journal.wasRunning -isnot [bool]) { throw 'Pending update ownership or runtime state is invalid.' }
    # Pre-0.9.3 journals were written only after stopping the runtime.
    $phase=if ($journal.PSObject.Properties['phase']) { [string]$journal.phase } else { 'replacing' }
    if ($phase -notin @('stopping','replacing')) { throw 'Unknown pending update phase.' }
    $source=[IO.Path]::GetFullPath([string]$journal.backupPath)
    $manifest=Assert-NexRouteBackupIntegrity -Source $source
    if ($manifest.fromVersion -ne $journal.fromVersion -or $manifest.toVersion -ne $journal.toVersion) {
        throw 'Pending update versions do not match the backup.'
    }
    $script:NrRuntimeBefore073=$journal.runtimeBefore
    if ($journal.wasRunning) {
        if (-not $journal.runtimeBefore -or $journal.runtimeBefore.legacyRunning -isnot [bool] -or
            $journal.runtimeBefore.workers -isnot [array]) { throw 'Invalid pending runtime snapshot.' }
        # A journal is not permission to execute a new command. Rehydrate
        # only matching workers from their integrity-checked backup records.
        $workers=@(foreach ($entry in $journal.runtimeBefore.workers) {
            $id=ConvertTo-NrWorkerId -ServiceId $entry.serviceId
            $saved=Get-Content -LiteralPath (Join-Path $source ".service/workers/$id.json") -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($saved.serviceId -ne $id -or $saved.status -ne 'running' -or
                $saved.executable -ine (Join-Path $Root 'bin/winws.exe') -or $entry.pid -ne $saved.pid -or
                $entry.generation -ne $saved.generation) { throw 'Pending worker does not match the backup.' }
            $saved
        })
        $script:NrRuntimeBefore073.workers=$workers
    }
    Assert-NrTreeNoReparse074 -Path $Root
    if ($phase -eq 'replacing') {
        Stop-NrOwnedRuntime073 -Root $Root
        Restore-NexRouteExactBackup -Source $source
    }
    if ((Get-NexRouteCurrentVersion) -ne [string]$journal.fromVersion) { throw 'Interrupted update recovery version mismatch.' }
    $null=Start-NexRouteRuntime -WasRunning $journal.wasRunning
    Remove-Item -LiteralPath $JournalPath -Force -ErrorAction Stop
}

function Install-NexRouteVerifiedPackage {
    param(
        [Parameter(Mandatory)]$VerifiedPackage,
        [Parameter(Mandatory)]$Release,
        [Parameter(Mandatory)]$State
    )

    $currentVersion = Get-NexRouteCurrentVersion
    $currentSemantic = ConvertTo-NexRouteVersion -Value $currentVersion
    $targetSemantic = ConvertTo-NexRouteVersion -Value $Release.Version
    if ($targetSemantic -lt $currentSemantic) { throw 'Downgrade requires an owned backup, not a release install.' }
    if (-not $Force -and $targetSemantic -le $currentSemantic) {
        return [pscustomobject]@{
            Status = 'current'
            CurrentVersion = $currentVersion
            LatestVersion = $Release.Version
            Updated = $false
            BackupPath = $null
            PackageSha256 = $VerifiedPackage.Sha256
            Message = 'NexRoute is already current.'
        }
    }

    $preserveDirectory = Join-Path $workingRoot 'preserved'
    New-Item -ItemType Directory -Path $preserveDirectory -Force | Out-Null
    $backupPath = New-NexRouteBackup -FromVersion $currentVersion -ToVersion $Release.Version
    Copy-NexRoutePreservedState -SourceRoot $backupPath -Destination $preserveDirectory
    $journalPath=Join-Path $backupRoot 'pending-update.json'
    $wasRunning=Start-NexRouteFileChange -JournalPath $journalPath -Backup $backupPath -FromVersion $currentVersion -ToVersion $Release.Version

    try {
        Copy-NexRouteDirectoryContents -Source $VerifiedPackage.Root -Destination $Root
        Restore-NexRoutePreservedState -Source $preserveDirectory

        $installedVersion = Get-NexRouteCurrentVersion
        if ($installedVersion -ne $Release.Version) {
            throw "Installed version validation failed. Expected $($Release.Version), got $installedVersion."
        }

        $restartMessage = Start-NexRouteRuntime -WasRunning $wasRunning
        [void](Test-NexRoutePostUpdateHealth -ExpectedVersion $Release.Version -WasRunning $wasRunning)
        $State.latestVersion = $Release.Version
        $State.lastStatus = 'updated'
        $State.lastMessage = if ($restartMessage) { [string]$restartMessage } else { 'Update installed successfully.' }
        $State.lastUpdateUtc = [DateTime]::UtcNow.ToString('o')
        $State.lastBackupPath = $backupPath
        $State.lastPackageSha256 = $VerifiedPackage.Sha256
        Save-NexRouteUpdateState -State $State
        Remove-Item -LiteralPath $journalPath -Force
        try { Limit-NexRouteBackups } catch { Write-Warning ('Backup rotation failed: '+$_.Exception.Message) }

        return [pscustomobject]@{
            Status = 'updated'
            CurrentVersion = $installedVersion
            LatestVersion = $Release.Version
            Updated = $true
            BackupPath = $backupPath
            PackageSha256 = $VerifiedPackage.Sha256
            Message = $State.lastMessage
        }
    } catch {
        $failure=$_.Exception.Message
        try {
            Stop-NrOwnedRuntime073 -Root $Root
            Restore-NexRouteExactBackup -Source $backupPath
            if ((Get-NexRouteCurrentVersion) -ne $currentVersion) { throw 'Restored version does not match the backup.' }
            [void](Start-NexRouteRuntime -WasRunning $wasRunning)
            Remove-Item -LiteralPath $journalPath -Force
        } catch { throw "Update failed: $failure; automatic rollback failed: $($_.Exception.Message)" }
        throw "Update failed and the previous package was restored: $failure"
    }
}

function Invoke-NexRouteCheck {
    param([Parameter(Mandatory)]$State)
    $currentVersion = Get-NexRouteCurrentVersion
    $release = Get-NexRouteLatestRelease
    $available = (ConvertTo-NexRouteVersion -Value $release.Version) -gt (ConvertTo-NexRouteVersion -Value $currentVersion)
    $now = [DateTime]::UtcNow
    $State.latestVersion = $release.Version
    $State.lastCheckUtc = $now.ToString('o')
    $State.nextCheckUtc = $now.AddHours($CheckIntervalHours).ToString('o')
    $State.lastStatus = if ($available) { 'available' } else { 'current' }
    $State.lastMessage = if ($available) { "NexRoute $($release.Version) is available." } else { 'NexRoute is already current.' }
    Save-NexRouteUpdateState -State $State

    return [pscustomobject]@{
        Status = $State.lastStatus
        CurrentVersion = $currentVersion
        LatestVersion = $release.Version
        UpdateAvailable = $available
        Release = $release
        Message = $State.lastMessage
    }
}

function Test-NexRouteCheckDue {
    param([Parameter(Mandatory)]$State)
    if ($Force) { return $true }
    if ([string]::IsNullOrWhiteSpace([string]$State.nextCheckUtc)) { return $true }
    [DateTime]$next = [DateTime]::MinValue
    if ($State.nextCheckUtc -is [DateTime]) { $next = $State.nextCheckUtc }
    elseif (-not [DateTime]::TryParse([string]$State.nextCheckUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$next)) { return $true }
    return [DateTime]::UtcNow -ge $next.ToUniversalTime()
}

function Invoke-NexRouteInstallLatest {
    param([Parameter(Mandatory)]$State)
    $check = Invoke-NexRouteCheck -State $State
    if (-not $check.UpdateAvailable -and -not $Force) {
        return [pscustomobject]@{
            Status = 'current'
            CurrentVersion = $check.CurrentVersion
            LatestVersion = $check.LatestVersion
            Updated = $false
            BackupPath = $null
            PackageSha256 = $null
            Message = $check.Message
        }
    }
    $verified = Get-NexRouteVerifiedPackage -Release $check.Release
    return Invoke-NrRuntimeLock073 -Root $Root -Action { Install-NexRouteVerifiedPackage -VerifiedPackage $verified -Release $check.Release -State $State }
}

function Invoke-NexRouteRollbackCore073 {
    param([Parameter(Mandatory)]$State)
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) {
        throw 'No NexRoute update backups are available.'
    }
    $backup = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction Stop |
        Where-Object { $_.Name -like 'update-*' -and (Test-Path -LiteralPath ($_.FullName+'.json') -PathType Leaf) } |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1)
    if ($backup.Count -ne 1) {
        throw 'No NexRoute update backups are available.'
    }

    Assert-NexRouteBackupIntegrity -Source $backup[0].FullName | Out-Null
    $backupVersionPath = Join-Path $backup[0].FullName '.service\version.txt'
    if (-not (Test-Path -LiteralPath $backupVersionPath -PathType Leaf)) {
        throw 'The latest update backup is incomplete.'
    }
    $backupVersion = (Get-Content -LiteralPath $backupVersionPath -Raw -Encoding UTF8).Trim()
    [void](ConvertTo-NexRouteVersion -Value $backupVersion)
    $currentVersion = Get-NexRouteCurrentVersion
    $safetyPath = New-NexRouteBackup -FromVersion $currentVersion -ToVersion $backupVersion -Prefix 'rollback-safety'
    $journalPath=Join-Path $backupRoot 'pending-update.json'
    $wasRunning=Start-NexRouteFileChange -JournalPath $journalPath -Backup $safetyPath -FromVersion $currentVersion -ToVersion $backupVersion

    try {
        Restore-NexRouteExactBackup -Source $backup[0].FullName
        $restoredVersion = Get-NexRouteCurrentVersion
        if ($restoredVersion -ne $backupVersion) {
            throw "Rollback validation failed. Expected $backupVersion, got $restoredVersion."
        }
        $restartMessage = Start-NexRouteRuntime -WasRunning $wasRunning
        $restoredState = Read-NexRouteUpdateState
        $restoredState.lastStatus = 'rolled-back'
        $restoredState.lastMessage = if ($restartMessage) { [string]$restartMessage } else { "Rolled back to NexRoute $backupVersion." }
        $restoredState.lastUpdateUtc = [DateTime]::UtcNow.ToString('o')
        $restoredState.lastBackupPath = $safetyPath
        Save-NexRouteUpdateState -State $restoredState
        Remove-Item -LiteralPath $journalPath -Force
        try { Limit-NexRouteBackups } catch { Write-Warning ('Backup rotation failed: '+$_.Exception.Message) }
        return [pscustomobject]@{
            Status = 'rolled-back'
            CurrentVersion = $restoredVersion
            LatestVersion = $State.latestVersion
            Updated = $true
            BackupPath = $safetyPath
            PackageSha256 = $null
            Message = $restoredState.lastMessage
        }
    } catch {
        $failure=$_.Exception.Message
        try {
            Stop-NrOwnedRuntime073 -Root $Root
            Restore-NexRouteExactBackup -Source $safetyPath
            if ((Get-NexRouteCurrentVersion) -ne $currentVersion) { throw 'Safety backup version mismatch.' }
            [void](Start-NexRouteRuntime -WasRunning $wasRunning)
            Remove-Item -LiteralPath $journalPath -Force
        } catch { throw "Rollback failed: $failure; safety restoration failed: $($_.Exception.Message)" }
        throw "Rollback failed and the current package was restored: $failure"
    }
}

function Invoke-NexRouteRollback {
    param([Parameter(Mandatory)]$State)
    return Invoke-NrRuntimeLock073 -Root $Root -Action { Invoke-NexRouteRollbackCore073 -State $State }
}

function Invoke-NexRouteMenu {
    param([Parameter(Mandatory)]$State)
    $language = Get-NexRouteLanguage
    while ($true) {
        $currentVersion = Get-NexRouteCurrentVersion
        $enabled = Test-Path -LiteralPath $autoFlagPath -PathType Leaf
        Clear-Host
        Write-Host '============================================================' -ForegroundColor Cyan
        Write-Host '  NEXROUTE SECURE UPDATE CENTER' -ForegroundColor Cyan
        Write-Host '============================================================' -ForegroundColor Cyan
        if ($language -eq 'RU') {
            Write-Host ("  Текущая версия : {0}" -f $currentVersion)
            Write-Host ("  Автообновление : {0}" -f $(if ($enabled) { 'ВКЛЮЧЕНО' } else { 'ВЫКЛЮЧЕНО' }))
            Write-Host ''
            Write-Host '  [1] Включить/выключить автообновление'
            Write-Host '  [2] Проверить и установить обновление сейчас'
            Write-Host '  [3] Откатиться к последней резервной копии'
            Write-Host '  [0] Назад'
            Write-Host ''
            $choice = (Read-Host '  Выберите действие').Trim()
        } else {
            Write-Host ("  Current version : {0}" -f $currentVersion)
            Write-Host ("  Auto update     : {0}" -f $(if ($enabled) { 'ENABLED' } else { 'DISABLED' }))
            Write-Host ''
            Write-Host '  [1] Toggle automatic updates'
            Write-Host '  [2] Check and install the latest version now'
            Write-Host '  [3] Roll back to the latest backup'
            Write-Host '  [0] Back'
            Write-Host ''
            $choice = (Read-Host '  Select action').Trim()
        }

        if ($choice -eq '0') {
            return [pscustomobject]@{
                Status = 'menu-exit'
                CurrentVersion = Get-NexRouteCurrentVersion
                LatestVersion = $State.latestVersion
                Updated = $false
                Message = 'Update menu closed.'
            }
        }
        if ($choice -eq '1') {
            if ($enabled) {
                Remove-Item -LiteralPath $autoFlagPath -Force -ErrorAction SilentlyContinue
            } else {
                $flagParent = Split-Path -Parent $autoFlagPath
                New-Item -ItemType Directory -Path $flagParent -Force | Out-Null
                [System.IO.File]::WriteAllText($autoFlagPath, "ENABLED`r`n", [System.Text.Encoding]::ASCII)
            }
            $State.autoEnabled = -not $enabled
            $State.nextCheckUtc = $null
            $State.lastStatus = if ($State.autoEnabled) { 'auto-enabled' } else { 'auto-disabled' }
            $State.lastMessage = $State.lastStatus
            Save-NexRouteUpdateState -State $State
            continue
        }

        try {
            if ($choice -eq '2') {
                $result = Invoke-NexRouteInstallLatest -State $State
            } elseif ($choice -eq '3') {
                $result = Invoke-NexRouteRollback -State $State
            } else {
                continue
            }
            Write-Host ''
            Write-Host $result.Message -ForegroundColor Green
        } catch {
            Write-Host ''
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
        if ($language -eq 'RU') { [void](Read-Host 'Нажмите Enter') }
        else { [void](Read-Host 'Press Enter') }
    }
}

function Write-NexRouteResult {
    param([Parameter(Mandatory)]$Result)
    if ($Json) {
        $Result | ConvertTo-Json -Depth 12 -Compress
    } else {
        $Result
    }
}

try {
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        throw "NexRoute root directory was not found: $Root"
    }
    if (-not (Test-Path -LiteralPath $serviceDirectory -PathType Container)) {
        throw "NexRoute service directory was not found: $serviceDirectory"
    }

    $mutexSeed = [System.Text.Encoding]::UTF8.GetBytes($Root.ToLowerInvariant())
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $mutexHash = ([BitConverter]::ToString($sha.ComputeHash($mutexSeed))).Replace('-', '').Substring(0, 24) }
    finally { $sha.Dispose() }
    $mutexName="NexRouteUpdater-$mutexHash"
    if ($env:OS -eq 'Windows_NT') { $mutexName='Global\'+$mutexName }
    $mutex = New-Object System.Threading.Mutex($false, $mutexName)
    try { $mutexAcquired = $mutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $mutexAcquired=$true }
    if (-not $mutexAcquired) {
        throw 'Another NexRoute update operation is already running.'
    }

    New-Item -ItemType Directory -Path $workingRoot -Force | Out-Null
    $pending=Join-Path $backupRoot 'pending-update.json'
    if (Test-Path -LiteralPath $pending -PathType Leaf) {
        Invoke-NrRuntimeLock073 -Root $Root -Action {
            Resume-NexRouteFileChange -JournalPath $pending
        }
    }
    $state=Read-NexRouteUpdateState

    switch ($Mode) {
        'Status' {
            $result = [pscustomobject]@{
                Status = [string]$state.lastStatus
                CurrentVersion = Get-NexRouteCurrentVersion
                LatestVersion = $state.latestVersion
                AutoEnabled = Test-Path -LiteralPath $autoFlagPath -PathType Leaf
                LastCheckUtc = $state.lastCheckUtc
                NextCheckUtc = $state.nextCheckUtc
                LastBackupPath = $state.lastBackupPath
                Message = $state.lastMessage
            }
        }
        'Check' {
            $result = Invoke-NexRouteCheck -State $state
        }
        'Install' {
            $result = Invoke-NexRouteInstallLatest -State $state
        }
        'Rollback' {
            $result = Invoke-NexRouteRollback -State $state
        }
        'Menu' {
            if ($NonInteractive) {
                $result = [pscustomobject]@{
                    Status = [string]$state.lastStatus
                    CurrentVersion = Get-NexRouteCurrentVersion
                    LatestVersion = $state.latestVersion
                    AutoEnabled = Test-Path -LiteralPath $autoFlagPath -PathType Leaf
                    Message = $state.lastMessage
                }
            } else {
                $result = Invoke-NexRouteMenu -State $state
            }
        }
        'Auto' {
            if (-not (Test-Path -LiteralPath $autoFlagPath -PathType Leaf)) {
                $result = [pscustomobject]@{
                    Status = 'disabled'
                    CurrentVersion = Get-NexRouteCurrentVersion
                    LatestVersion = $state.latestVersion
                    Updated = $false
                    Message = 'Automatic updates are disabled.'
                }
            } elseif (-not (Test-NexRouteCheckDue -State $state)) {
                $result = [pscustomobject]@{
                    Status = 'cooldown'
                    CurrentVersion = Get-NexRouteCurrentVersion
                    LatestVersion = $state.latestVersion
                    Updated = $false
                    Message = 'Automatic update check is not due yet.'
                }
            } else {
                # Automatic mode performs a quiet availability check only. Installation is
                # always initiated from [+] Check Update and requires an explicit Y confirmation.
                $result = Invoke-NexRouteCheck -State $state
                if ($result.UpdateAvailable) {
                    Write-Host ("[NexRoute] Update {0} is available. Open [+] Check Update to install." -f $result.LatestVersion) -ForegroundColor Yellow
                }
            }
        }
    }

    Write-NexRouteResult -Result $result
} catch {
    try {
        if (-not $mutexAcquired) { throw 'No lock to update failure state.' }
        $failureState = Read-NexRouteUpdateState
        $failureState.lastStatus = 'error'
        $failureState.lastMessage = $_.Exception.Message
        $failureState.lastCheckUtc = [DateTime]::UtcNow.ToString('o')
        Save-NexRouteUpdateState -State $failureState
    } catch { }

    if ($Mode -eq 'Auto') {
        Write-Warning ("NexRoute automatic update skipped: {0}" -f $_.Exception.Message)
        Write-NexRouteResult -Result ([pscustomobject]@{
            Status = 'error'
            CurrentVersion = $(try { Get-NexRouteCurrentVersion } catch { $null })
            LatestVersion = $null
            Updated = $false
            Message = $_.Exception.Message
        })
    } else {
        throw
    }
} finally {
    if ($mutexAcquired -and $mutex) {
        try { $mutex.ReleaseMutex() } catch { }
    }
    if ($mutex) { $mutex.Dispose() }
    if (Test-Path -LiteralPath $workingRoot) {
        Remove-Item -LiteralPath $workingRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
