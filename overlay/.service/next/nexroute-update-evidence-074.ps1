Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Confirm-NrUpdateEvidence074 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Release,
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$ChecksumPath,
        [Parameter(Mandatory)][string]$EvidenceDirectory,
        [Parameter(Mandatory)][string]$ManifestPath,
        [Parameter(Mandatory)][scriptblock]$Download,
        [scriptblock]$VerifierResolver,
        [scriptblock]$SubjectVerifier
    )
    $assets=Get-NrReleaseAttestationAssets -Release $Release
    foreach ($asset in @($assets.archive,$assets.checksum,$assets.validationJson,$assets.validationMarkdown)) {
        $expected="https://github.com/Onmaynec/NexRoute/releases/download/$($Release.tag_name)/$($asset.name)"
        if ([string]$asset.browser_download_url -cne $expected) { throw "Unexpected release asset URL for $($asset.name)." }
    }
    $checksum=Test-NrReleaseChecksumFile -ArchivePath $ArchivePath -ChecksumPath $ChecksumPath
    New-Item -ItemType Directory -Path $EvidenceDirectory -Force | Out-Null
    $json=Join-Path $EvidenceDirectory $assets.validationJsonName
    $markdown=Join-Path $EvidenceDirectory $assets.validationMarkdownName
    & $Download $assets.validationJson $json
    & $Download $assets.validationMarkdown $markdown
    $report=Test-NrSignedValidationReport -JsonPath $json -ExpectedVersion $assets.version
    $document=Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$document.release.packageSha256 -ne $checksum.sha256) { throw 'Validation report package SHA-256 mismatch.' }
    if ($VerifierResolver) { $portable=& $VerifierResolver }
    else { $portable=Get-NrPortableGithubCli -Root $EvidenceDirectory -ManifestPath $ManifestPath }
    if (-not $portable -or -not $portable.executable) { throw 'Attestation verifier unavailable.' }
    $subjects=@(foreach ($path in @($ArchivePath,$ChecksumPath,$json,$markdown)) {
        if ($SubjectVerifier) { $verified=& $SubjectVerifier $portable.executable $path }
        else { $verified=Invoke-NrGithubAttestationVerify -VerifierPath $portable.executable -SubjectPath $path -Repository 'Onmaynec/NexRoute' }
        if (-not $verified -or -not [bool]$verified.verified) { throw "Attestation verification failed for $(Split-Path $path -Leaf)." }
        $verified
    })
    return [pscustomobject]@{validation=$report;json=$json;markdown=$markdown;verifier=$portable.executable;subjects=$subjects;sourceAsset=$assets.validationJsonName}
}
