Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:InventoryName='.service/sbom.cdx.json'

# Shared by the packager and the installed updater. Inspect each directory
# before descending. A recursive file-only enumeration misses directory links.
function Get-NrInventoryFile {
    param([string]$Directory)
    $item=Get-Item -LiteralPath $Directory -Force -ErrorAction Stop
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Package root must be a regular directory.'
    }
    foreach ($child in @(Get-ChildItem -LiteralPath $Directory -Force -ErrorAction Stop)) {
        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Package contains a reparse point.' }
        if ($child.PSIsContainer) { Get-NrInventoryFile -Directory $child.FullName }
        else { $child }
    }
}

function Get-NrPackageFiles090 {
    param([string]$Root)
    $base=[IO.Path]::GetFullPath($Root).TrimEnd([char[]]'\/')
    $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @(Get-NrInventoryFile -Directory $base | Sort-Object FullName)) {
        $relative=$file.FullName.Substring($base.Length+1).Replace('\','/')
        if (-not $names.Add($relative)) { throw "Ambiguous Windows package path: $relative" }
        if ($relative -ceq $script:InventoryName) { continue }
        if ($relative -eq $script:InventoryName) { throw 'Non-canonical inventory file name.' }
        [pscustomobject]@{
            type='file'; 'bom-ref'=('file:'+$relative); name=$relative
            hashes=@([pscustomobject]@{alg='SHA-256';content=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()})
            properties=@([pscustomobject]@{name='nexroute:bytes';value=[string]$file.Length})
        }
    }
}

function Test-NrPackageInventory090 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Version)
    # Hash only the extracted tree. User data and attestation receipts are
    # installed later and are intentionally absent from the archive inventory.
    $actual=@(Get-NrPackageFiles090 -Root $Root)
    $bom=Get-Content -LiteralPath (Join-Path $Root $script:InventoryName) -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($bom -is [array] -or $bom.bomFormat -cne 'CycloneDX' -or $bom.specVersion -cne '1.5' -or
        $bom.metadata.component.type -cne 'application' -or $bom.metadata.component.name -cne 'NexRoute' -or
        $bom.metadata.component.version -cne $Version -or $bom.components -isnot [array]) {
        throw 'Invalid package inventory metadata.'
    }
    if (@($bom.components).Count -ne $actual.Count) { throw 'Package inventory file count mismatch.' }
    $byName=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($component in @($bom.components)) {
        if ($component.name -isnot [string] -or $component.type -cne 'file' -or $component.'bom-ref' -cne ('file:'+$component.name) -or $byName.ContainsKey([string]$component.name)) { throw 'Invalid or duplicate package inventory component.' }
        $byName.Add([string]$component.name,$component)
    }
    foreach($file in $actual) {
        if (-not $byName.ContainsKey([string]$file.name)) { throw "Missing inventory component: $($file.name)" }
        $expected=$byName[$file.name]
        if ($expected.hashes -isnot [array] -or $expected.hashes.Count -ne 1 -or
            $expected.hashes[0].alg -cne 'SHA-256' -or $expected.hashes[0].content -isnot [string] -or
            $expected.hashes[0].content -cne $file.hashes[0].content -or
            $expected.properties -isnot [array] -or $expected.properties.Count -ne 1 -or
            $expected.properties[0].name -cne 'nexroute:bytes' -or $expected.properties[0].value -isnot [string] -or
            $expected.properties[0].value -cne $file.properties[0].value) {
            throw "Package inventory mismatch: $($file.name)"
        }
    }
    return [pscustomobject]@{status='passed';fileCount=$actual.Count;format='CycloneDX 1.5'}
}
