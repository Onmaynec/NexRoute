Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:InventoryName='.service/sbom.cdx.json'

function Get-NrPackageFiles090 {
    param([string]$Root)
    $base=[IO.Path]::GetFullPath($Root).TrimEnd([char[]]'\/')
    foreach ($file in @(Get-ChildItem -LiteralPath $base -File -Recurse -Force | Sort-Object FullName)) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Package contains a reparse point.' }
        $relative=$file.FullName.Substring($base.Length+1).Replace('\','/')
        if ($relative -eq $script:InventoryName) { continue }
        [pscustomobject]@{
            type='file'; 'bom-ref'=('file:'+$relative); name=$relative
            hashes=@([pscustomobject]@{alg='SHA-256';content=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()})
            properties=@([pscustomobject]@{name='nexroute:bytes';value=[string]$file.Length})
        }
    }
}

function New-NrPackageInventory090 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Version)
    $path=Join-Path $Root $script:InventoryName
    $properties=@([pscustomobject]@{name='nexroute:signature-policy';value='GitHub artifact attestation and SHA-256 for the complete ZIP; native Authenticode not claimed'})
    $upstreamPath=Join-Path $Root '.service/upstream-manifest.json'
    if (Test-Path -LiteralPath $upstreamPath -PathType Leaf) {
        $upstream=Get-Content -LiteralPath $upstreamPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $properties+=@([pscustomobject]@{name='nexroute:pinned-upstream';value=($upstream.repository+'@'+$upstream.tag+' sha256:'+ $upstream.expectedSha256)})
    }
    $portablePath=Join-Path $Root '.service/portable-tools.json'
    if (Test-Path -LiteralPath $portablePath -PathType Leaf) {
        $portable=Get-Content -LiteralPath $portablePath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach($tool in $portable.tools.PSObject.Properties) {
            $properties+=@([pscustomobject]@{name=('nexroute:pinned-runtime-tool:'+$tool.Name);value=($tool.Value.repository+'@'+$tool.Value.version+' sha256:'+$tool.Value.sha256)})
        }
    }
    $bom=[ordered]@{
        bomFormat='CycloneDX';specVersion='1.5';version=1
        metadata=[ordered]@{component=[ordered]@{type='application';name='NexRoute';version=$Version};properties=$properties}
        components=@(Get-NrPackageFiles090 -Root $Root)
    }
    [IO.File]::WriteAllText($path,($bom|ConvertTo-Json -Depth 12)+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
}

function Test-NrPackageInventory090 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Version)
    $bom=Get-Content -LiteralPath (Join-Path $Root $script:InventoryName) -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($bom.bomFormat -ne 'CycloneDX' -or $bom.specVersion -ne '1.5' -or $bom.metadata.component.name -ne 'NexRoute' -or $bom.metadata.component.version -ne $Version) { throw 'Invalid package inventory metadata.' }
    $actual=@(Get-NrPackageFiles090 -Root $Root)
    if (@($bom.components).Count -ne $actual.Count) { throw 'Package inventory file count mismatch.' }
    $byName=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($component in @($bom.components)) {
        if ($component.type -ne 'file' -or $component.'bom-ref' -cne ('file:'+$component.name) -or $byName.ContainsKey([string]$component.name)) { throw 'Invalid or duplicate package inventory component.' }
        $byName.Add([string]$component.name,$component)
    }
    foreach($file in $actual) {
        if (-not $byName.ContainsKey([string]$file.name)) { throw "Missing inventory component: $($file.name)" }
        $expected=$byName[$file.name]
        if (@($expected.hashes).Count -ne 1 -or $expected.hashes[0].alg -ne 'SHA-256' -or $expected.hashes[0].content -cne $file.hashes[0].content -or @($expected.properties).Count -ne 1 -or $expected.properties[0].name -ne 'nexroute:bytes' -or $expected.properties[0].value -cne $file.properties[0].value) { throw "Package inventory mismatch: $($file.name)" }
    }
    return [pscustomobject]@{status='passed';fileCount=$actual.Count;format='CycloneDX 1.5'}
}
Export-ModuleMember -Function New-NrPackageInventory090,Test-NrPackageInventory090
