Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../overlay/.service/next/nexroute-package-inventory.ps1')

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

Export-ModuleMember -Function New-NrPackageInventory090,Test-NrPackageInventory090
