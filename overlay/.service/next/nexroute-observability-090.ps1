Set-StrictMode -Version Latest

# File-system APIs avoid repeated provider discovery and PowerShell object
# construction. Never cache trust in a directory or leaf across appends.
function Get-NrPathAttributes091 {
    param([Parameter(Mandatory)][string]$Path)
    try { return [IO.File]::GetAttributes($Path) }
    catch [System.IO.FileNotFoundException] { return $null }
    catch [System.IO.DirectoryNotFoundException] { return $null }
}

function Assert-NrRegularPath090 {
    param([Parameter(Mandatory)][string]$Path)
    $full=[IO.Path]::GetFullPath($Path)
    $candidate=$full
    while ($candidate) {
        $attributes=Get-NrPathAttributes091 $candidate
        if ($null -ne $attributes -and ($attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Reparse path refused: $candidate" }
        $parent=[IO.Path]::GetDirectoryName($candidate)
        if (-not $parent -or $parent -eq $candidate) { break }
        $candidate=$parent
    }
    return $full
}

function Get-NrRegularLogLength091 {
    param([Parameter(Mandatory)][string]$Path)
    $attributes=Get-NrPathAttributes091 $Path
    if ($null -eq $attributes) { return -1L }
    if ($attributes -band [IO.FileAttributes]::ReparsePoint -or $attributes -band [IO.FileAttributes]::Directory) { throw "Non-regular log path refused: $Path" }
    return ([IO.FileInfo]::new($Path)).Length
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
    $path=[IO.Path]::GetFullPath($Path)
    if ($Line -match '[\r\n]') { throw 'JSONL record contains a raw newline.' }
    $encoding=[Text.UTF8Encoding]::new($false)
    $record=$Line+[Environment]::NewLine
    $length=$encoding.GetByteCount($record)
    if ($length -gt $MaximumBytes) { throw 'JSONL record exceeds local retention limit.' }
    Invoke-NrDataLock090 -Path $path -Action {
        # The directory chain is common to every rotation: validate it once
        # under the same cross-process lock, then inspect every exact leaf.
        $parent=[IO.Path]::GetDirectoryName($path)
        $null=Assert-NrRegularPath090 $parent
        $null=[IO.Directory]::CreateDirectory($parent)
        $null=Assert-NrRegularPath090 $parent
        $activeLength=Get-NrRegularLogLength091 $path
        $rotationLengths=@(for ($i=1;$i -le $Rotations;$i++) { Get-NrRegularLogLength091 ($path+'.'+$i) })
        if ($activeLength -ge 0 -and $activeLength+$length -gt $MaximumBytes) {
            if ($activeLength -gt $MaximumBytes) {
                # Read only a bounded suffix, and retain complete lines.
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
                $first=[Array]::IndexOf([array]$buffer,[object][byte]10)
                $last=if ($read -gt 0) { [Array]::LastIndexOf([array]$buffer,[object][byte]10,([int]$read-1)) } else { -1 }
                $suffix=if($first -ge 0 -and $last -gt $first) { [byte[]]$buffer[($first+1)..$last] } else { [byte[]]@() }
                $null=Get-NrRegularLogLength091 $path
                [IO.File]::WriteAllBytes($path,[byte[]]$suffix)
            }
            for ($i=$Rotations;$i -ge 1;$i--) {
                $previous=if($i -eq 1){$path}else{$path+'.'+($i-1)}
                $next=$path+'.'+$i
                if ((Get-NrRegularLogLength091 $previous) -ge 0) {
                    if ((Get-NrRegularLogLength091 $next) -ge 0) { [IO.File]::Delete($next) }
                    [IO.File]::Move($previous,$next)
                }
            }
        }
        for ($i=1;$i -le $Rotations;$i++) {
            $rotated=$path+'.'+$i
            # Re-read after rotation; otherwise use the validated snapshot.
            $bytes=if($activeLength -ge 0 -and $activeLength+$length -gt $MaximumBytes){Get-NrRegularLogLength091 $rotated}else{$rotationLengths[$i-1]}
            if ($bytes -gt $MaximumBytes) { $null=Get-NrRegularLogLength091 $rotated; [IO.File]::Delete($rotated) }
        }
        $null=Get-NrRegularLogLength091 $path
        [IO.File]::AppendAllText($path,$record,$encoding)
    }
}

function Get-NrBoundedJsonLines090 {
    param([Parameter(Mandatory)][string]$Path,[ValidateRange(1,50000)][int]$Tail=5000,[ValidateRange(1,10)][int]$Rotations=3)
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $path=[IO.Path]::GetFullPath($Path)
    Invoke-NrDataLock090 -Path $path -Action {
        $null=Assert-NrRegularPath090 ([IO.Path]::GetDirectoryName($path))
        for ($i=$Rotations;$i -ge 0;$i--) {
            $file=if($i -eq 0){$path}else{$path+'.'+$i}
            if ((Get-NrRegularLogLength091 $file) -ge 0) {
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
