Set-StrictMode -Version Latest

function Assert-NrRegularPath090 {
    param([Parameter(Mandatory)][string]$Path)
    $full=[IO.Path]::GetFullPath($Path)
    $candidate=$full
    while ($candidate) {
        if (Test-Path -LiteralPath $candidate) {
            if ((Get-Item -LiteralPath $candidate -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse path refused: $candidate" }
        }
        $parent=[IO.Path]::GetDirectoryName($candidate)
        if (-not $parent -or $parent -eq $candidate) { break }
        $candidate=$parent
    }
    return $full
}

function Invoke-NrDataLock090 {
    param([string]$Path,[scriptblock]$Action)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Path).ToLowerInvariant()))).Replace('-','') }
    finally { $sha.Dispose() }
    $name='NexRoute.Data.'+$hash.Substring(0,32)
    if ($env:OS -eq 'Windows_NT') { $name='Global\'+$name }
    $mutex=[Threading.Mutex]::new($false,$name)
    $owned=$false
    try {
        try { $owned=$mutex.WaitOne(3000) } catch [Threading.AbandonedMutexException] { $owned=$true }
        if (-not $owned) { throw 'Local data lock timed out.' }
        & $Action
    } finally { if ($owned) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
}

# Each stream is bounded by the active file plus three rotations. Only the exact
# generated names are touched. This function never prunes recovery/backups.
function Write-NrBoundedJsonLine090 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Line,
        [ValidateRange(128,67108864)][long]$MaximumBytes=4194304,
        [ValidateRange(1,10)][int]$Rotations=3)
    $path=Assert-NrRegularPath090 $Path
    if ($Line -match '[\r\n]') { throw 'JSONL record contains a raw newline.' }
    $encoding=[Text.UTF8Encoding]::new($false)
    $record=$Line+[Environment]::NewLine
    $length=$encoding.GetByteCount($record)
    if ($length -gt $MaximumBytes) { throw 'JSONL record exceeds local retention limit.' }
    Invoke-NrDataLock090 -Path $path -Action {
        $null=Assert-NrRegularPath090 $path
        for ($i=1;$i -le $Rotations;$i++) { $null=Assert-NrRegularPath090 ($path+'.'+$i) }
        $parent=Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        if ((Test-Path -LiteralPath $path -PathType Leaf) -and ((Get-Item -LiteralPath $path).Length+$length -gt $MaximumBytes)) {
            # Migrate an oversized legacy stream to a bounded complete-line suffix.
            if ((Get-Item -LiteralPath $path).Length -gt $MaximumBytes) {
                $stream=[IO.File]::OpenRead($path)
                try {
                    $null=$stream.Seek(-$MaximumBytes,[IO.SeekOrigin]::End)
                    $buffer=New-Object byte[] ([int]$MaximumBytes)
                    $read=0
                    while($read -lt $buffer.Length) {
                        $n=$stream.Read($buffer,$read,$buffer.Length-$read)
                        if($n -eq 0){break};$read+=$n
                    }
                } finally { $stream.Dispose() }
                $first=[Array]::IndexOf($buffer,[byte]10)
                $suffix=if($first -ge 0 -and $first -lt ($read-1)) { [byte[]]$buffer[($first+1)..($read-1)] } else { [byte[]]@() }
                [IO.File]::WriteAllBytes($path,[byte[]]$suffix)
            }
            for ($i=$Rotations;$i -ge 2;$i--) {
                    $previous=$path+'.'+($i-1); $next=$path+'.'+$i
                    if (Test-Path -LiteralPath $previous -PathType Leaf) { Move-Item -LiteralPath $previous -Destination $next -Force -ErrorAction Stop }
                }
            Move-Item -LiteralPath $path -Destination ($path+'.1') -Force -ErrorAction Stop
        }
        # Historical oversize rotations are outside the current budget.
        for ($i=1;$i -le $Rotations;$i++) {
            $rotated=$path+'.'+$i
            if ((Test-Path -LiteralPath $rotated -PathType Leaf) -and (Get-Item -LiteralPath $rotated).Length -gt $MaximumBytes) { Remove-Item -LiteralPath $rotated -Force -ErrorAction Stop }
        }
        [IO.File]::AppendAllText($path,$record,$encoding)
    }
}

function Get-NrBoundedJsonLines090 {
    param([Parameter(Mandatory)][string]$Path,[ValidateRange(1,50000)][int]$Tail=5000,[ValidateRange(1,10)][int]$Rotations=3)
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $path=Assert-NrRegularPath090 $Path
    Invoke-NrDataLock090 -Path $path -Action {
        for ($i=$Rotations;$i -ge 0;$i--) {
            $file=if($i -eq 0){$path}else{$path+'.'+$i}
            $null=Assert-NrRegularPath090 $file
            if (Test-Path -LiteralPath $file -PathType Leaf) {
                foreach ($line in @(Get-Content -LiteralPath $file -Encoding UTF8 -Tail $Tail)) { $lines.Add([string]$line) }
            }
        }
        return @($lines.ToArray() | Select-Object -Last $Tail)
    }
}

function Remove-NrOldLabReports090 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Directory,[ValidateRange(1,1000)][int]$MaxReports=30,
        [ValidateRange(1024,268435456)][long]$MaximumBytes=67108864)
    $dir=Assert-NrRegularPath090 $Directory
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return }
    # Match only timestamped report files produced by NexRoute, not arbitrary
    # documents a user might store here. Preserve JSON/CSV pairs.
    $files=@(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name -match '^\d{8}-\d{6}(?:-\d{3}-[0-9a-f]{8})?\.(json|csv)$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    $groups=@($files | Group-Object BaseName | Sort-Object Name -Descending)
    $kept=0; $bytes=0L
    foreach($group in $groups) {
        $size=[long](($group.Group | Measure-Object Length -Sum).Sum)
        if (($kept -ge $MaxReports -or $bytes+$size -gt $MaximumBytes) -and $kept -gt 0) {
            foreach($file in $group.Group) { Remove-Item -LiteralPath (Assert-NrRegularPath090 $file.FullName) -Force -ErrorAction Stop }
        } else { $kept++; $bytes+=$size }
    }
}
