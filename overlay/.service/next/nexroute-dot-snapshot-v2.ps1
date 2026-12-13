Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Get-NrDnsAdapterSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Adapters,
        [scriptblock]$AddressReader,
        [scriptblock]$ModeReader
    )
    $rows=New-Object 'System.Collections.Generic.List[object]'
    foreach ($adapter in $Adapters) {
        $index=[int]$adapter.ifIndex
        $addresses=New-Object 'System.Collections.Generic.List[string]'
        $families=New-Object 'System.Collections.Generic.List[object]'
        $guid=''
        if (-not $AddressReader) {
            $current=@(Get-NetAdapter -ErrorAction Stop | Where-Object { [int]$_.ifIndex -eq $index })
            if ($current.Count -ne 1) { throw 'Cannot determine unique DNS adapter identity.' }
            $current=$current[0]
            $guid=([guid]$current.InterfaceGuid).ToString('B')
            if ($adapter.PSObject.Properties['InterfaceGuid'] -and [guid]$adapter.InterfaceGuid -ne [guid]$guid) {
                throw 'DNS adapter identity changed before snapshot.'
            }
        } elseif ($adapter.PSObject.Properties['InterfaceGuid']) { $guid=([guid]$adapter.InterfaceGuid).ToString('B') }
        foreach ($family in @('IPv4','IPv6')) {
            if ($AddressReader) { $entries=@(& $AddressReader $index $family) }
            else { $entries=@(Get-DnsClientServerAddress -InterfaceIndex $index -AddressFamily $family -ErrorAction Stop) }
            if ($entries.Count -ne 1) { throw "Cannot obtain complete DNS snapshot for adapter $index / $family." }
            $values=@($entries[0].ServerAddresses | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() })
            foreach ($value in $values) { if ($value -and -not $addresses.Contains($value)) { $addresses.Add($value) } }
            $mode='unknown'
            if ($ModeReader) { $mode=[string](& $ModeReader $index $family $guid) }
            elseif (-not $AddressReader) {
                $service=if ($family -eq 'IPv4') {'Tcpip'}else{'Tcpip6'}
                $key="HKLM:\SYSTEM\CurrentControlSet\Services\$service\Parameters\Interfaces\$guid"
                if (-not (Test-Path -LiteralPath $key)) { throw "Cannot determine DNS configuration mode for adapter $index / $family." }
                $properties=Get-ItemProperty -LiteralPath $key -ErrorAction Stop
                $nameServer=$properties.PSObject.Properties['NameServer']
                $mode=if ($nameServer -and -not [string]::IsNullOrWhiteSpace([string]$nameServer.Value)) {'static'}else{'automatic'}
            }
            if ($mode -eq 'static' -and $values.Count -eq 0) { throw "Static DNS snapshot has no addresses for adapter $index / $family." }
            if ($mode -notin @('static','automatic') -and (-not $AddressReader -or $ModeReader)) { throw 'Unknown DNS configuration mode.' }
            $families.Add([pscustomobject]@{addressFamily=$family;mode=$mode;serverAddresses=[string[]]$values})
        }
        $rows.Add([pscustomobject]@{interfaceIndex=$index;interfaceAlias=[string]$adapter.Name;interfaceGuid=$guid;serverAddresses=[string[]]$addresses.ToArray();families=$families.ToArray()})
    }
    return $rows.ToArray()
}

function Restore-NrDnsAdapterSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Snapshot,
        [scriptblock]$AddressSetter,
        [scriptblock]$CacheFlusher,
        [scriptblock]$FamilySetter
    )
    if (-not $AddressSetter) {
        foreach ($entry in $Snapshot) {
            $families=@($entry.families)
            if ($families.Count -ne 2 -or $families.addressFamily -notcontains 'IPv4' -or $families.addressFamily -notcontains 'IPv6') {
                throw 'DNS snapshot must contain one IPv4 and one IPv6 entry per adapter.'
            }
            foreach ($family in $families) {
                if ($family.mode -notin @('static','automatic') -or
                    ($family.mode -eq 'static' -and -not @($family.serverAddresses | Where-Object { $_ }).Count)) {
                    throw 'DNS snapshot is incomplete.'
                }
            }
        }
    }
    # Validate all adapter identities before changing any adapter.
    if (-not $AddressSetter -and -not $FamilySetter) {
        foreach ($entry in $Snapshot) {
            if (-not $entry.PSObject.Properties['interfaceGuid'] -or -not $entry.interfaceGuid -or -not $entry.PSObject.Properties['families']) { throw 'DNS snapshot has no verified adapter identity or address family modes.' }
            $current=@(Get-NetAdapter -ErrorAction Stop | Where-Object { [int]$_.ifIndex -eq [int]$entry.interfaceIndex })
            if ($current.Count -ne 1) { throw 'Cannot determine unique DNS adapter identity.' }
            $current=$current[0]
            if ([guid]$current.InterfaceGuid -ne [guid]$entry.interfaceGuid) { throw 'DNS adapter identity has changed; refusing restore.' }
        }
    }
    $failures=New-Object 'System.Collections.Generic.List[string]'
    foreach ($entry in $Snapshot) {
        if ($AddressSetter) {
            $addresses=[string[]]@($entry.serverAddresses | Where-Object { $_ })
            & $AddressSetter ([int]$entry.interfaceIndex) $addresses ($addresses.Count -eq 0)
            continue
        }
        foreach ($family in @($entry.families)) {
            try {
                $addresses=[string[]]@($family.serverAddresses | Where-Object { $_ })
                $reset=$family.mode -eq 'automatic'
                if ($FamilySetter) { & $FamilySetter $entry.interfaceIndex $family.addressFamily $addresses $reset; continue }
                $targets=@(Get-DnsClientServerAddress -InterfaceIndex ([int]$entry.interfaceIndex) -AddressFamily $family.addressFamily -ErrorAction Stop)
                if ($targets.Count -ne 1) { throw 'Cannot determine a unique DNS target.' }
                if ($reset) { Set-DnsClientServerAddress -InputObject $targets[0] -ResetServerAddresses -ErrorAction Stop }
                else { Set-DnsClientServerAddress -InputObject $targets[0] -ServerAddresses $addresses -ErrorAction Stop }
            } catch {
                $failures.Add("Adapter $($entry.interfaceIndex) / $($family.addressFamily): $($_.Exception.Message)")
            }
        }
    }
    if ($CacheFlusher) { & $CacheFlusher }
    else { Clear-DnsClientCache -ErrorAction SilentlyContinue }
    if ($failures.Count) { throw ($failures -join ' / ') }
}
