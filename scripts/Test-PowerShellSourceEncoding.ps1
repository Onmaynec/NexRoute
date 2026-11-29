[CmdletBinding()]
param([string]$Root=(Split-Path -Parent $PSScriptRoot))

Set-StrictMode -Version Latest
$Root=[IO.Path]::GetFullPath($Root)
$ErrorActionPreference='Stop'

# Windows PowerShell 5.1 defaults to the active ANSI code page when a
# source file has no BOM. ASCII-only scripts are safe in either edition.
$utf8=[System.Text.UTF8Encoding]::new($false,$true)
$failures=New-Object 'System.Collections.Generic.List[string]'
$files=@(
    foreach ($directory in @('scripts','overlay','tests')) {
        Get-ChildItem -LiteralPath (Join-Path $Root $directory) -File -Recurse -Force |
            Where-Object { $_.Extension -in @('.ps1','.psm1','.psd1') }
    }
)
if ($files.Count -eq 0) { throw 'No PowerShell source files found.' }
foreach ($file in $files) {
    $bytes=[System.IO.File]::ReadAllBytes($file.FullName)
    $relative=$file.FullName.Substring($Root.TrimEnd('\','/').Length).TrimStart('\','/')
    $bom=$bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    try { $decoded=$utf8.GetString($bytes) }
    catch { $failures.Add(('{0}: invalid UTF-8' -f $relative)); continue }
    if (-not $bom -and [regex]::IsMatch($decoded,'[^\x00-\x7F]')) {
        $failures.Add(('{0}: non-ASCII PowerShell source requires UTF-8 BOM' -f $relative))
        continue
    }
    $tokens=$null; $errors=$null
    $null=[System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    foreach ($parseError in @($errors)) {
        $failures.Add(('{0}:{1}:{2} {3}' -f $relative,$parseError.Extent.StartLineNumber,$parseError.Extent.StartColumnNumber,$parseError.Message))
    }
}
if ($failures.Count) { throw ("PowerShell source compatibility failed:`n" + ($failures -join "`n")) }
Write-Host ("PowerShell source encoding and parser verified: {0} files, PowerShell {1}" -f $files.Count,$PSVersionTable.PSVersion)
