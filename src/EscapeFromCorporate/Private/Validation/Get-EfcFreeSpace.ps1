#Requires -Version 5.1
<#
.SYNOPSIS
    Reports the free space available to the current user at a destination path.

.DESCRIPTION
    Calls GetDiskFreeSpaceExW, which works for local drives AND UNC shares and honors
    per-user quotas ("available to the caller"). No admin rights, no WMI.

    * The destination usually does not exist yet: the NEAREST EXISTING ANCESTOR is queried.
    * Long paths (>= 240 chars) get the \\?\ / \\?\UNC\ prefix.
    * The call runs on a worker thread and is abandoned after -TimeoutSeconds, so a dead
      or sleeping NAS can never hang the preflight.
    * It never throws: an unknown answer is reported as Known = $false with a Reason, and
      the caller decides (efc only warns - it never refuses on an unknown).

.PARAMETER Path
    Destination path (local or UNC), existing or not.

.PARAMETER TimeoutSeconds
    Upper bound for the native call. Default 10.

.PARAMETER Provider
    Injectable seam for tests: { param($Dir, $TimeoutMs) -> object with FreeBytes (long),
    TimedOut (bool), Error (int) }.

.OUTPUTS
    PSCustomObject: Known, FreeBytes, QueriedPath, Reason.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>
function Get-EfcFreeSpace {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [ValidateRange(1, 300)] [int] $TimeoutSeconds = 10,
        [scriptblock] $Provider
    )

    Set-StrictMode -Version Latest

    $unknown = {
        param($why, $queried)
        [pscustomobject]@{ Known = $false; FreeBytes = [long]0; QueriedPath = $queried; Reason = $why }
    }

    if ([string]::IsNullOrWhiteSpace($Path)) { return (& $unknown 'empty path' $Path) }

    # Nearest existing ancestor.
    $probe = $Path.TrimEnd('\', '/')
    while ($probe -and -not (Test-Path -LiteralPath $probe)) {
        $parent = [System.IO.Path]::GetDirectoryName($probe)
        if ([string]::IsNullOrEmpty($parent) -or $parent -eq $probe) { $probe = $null; break }
        $probe = $parent
    }
    if (-not $probe) { return (& $unknown 'no existing ancestor to query' $Path) }

    $query = $probe
    if ($query.Length -ge 240 -and -not $query.StartsWith('\\?\')) {
        $query = if ($query.StartsWith('\\')) { '\\?\UNC\' + $query.Substring(2) } else { '\\?\' + $query }
    }
    if (-not $query.EndsWith('\')) { $query += '\' }

    if (-not $Provider) {
        $Provider = {
            param($Dir, $TimeoutMs)
            if (-not ('Efc.DiskSpace' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
namespace Efc {
    public sealed class DiskSpaceResult {
        public long FreeBytes; public bool TimedOut; public int Error;
    }
    public static class DiskSpace {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetDiskFreeSpaceExW(string dir, out ulong avail, out ulong total, out ulong free);

        public static DiskSpaceResult Query(string dir, int timeoutMs) {
            DiskSpaceResult r = new DiskSpaceResult();
            Task<DiskSpaceResult> t = Task.Factory.StartNew(delegate {
                DiskSpaceResult x = new DiskSpaceResult();
                ulong a, tot, f;
                if (GetDiskFreeSpaceExW(dir, out a, out tot, out f)) {
                    x.FreeBytes = a > (ulong)long.MaxValue ? long.MaxValue : (long)a;
                } else {
                    x.Error = Marshal.GetLastWin32Error();
                }
                return x;
            }, TaskCreationOptions.LongRunning);
            if (!t.Wait(timeoutMs)) { r.TimedOut = true; return r; }
            return t.Result;
        }
    }
}
'@
            }
            return [Efc.DiskSpace]::Query($Dir, $TimeoutMs)
        }
    }

    try {
        $r = & $Provider $query ($TimeoutSeconds * 1000)
    }
    catch {
        return (& $unknown "query failed: $($_.Exception.Message)" $probe)
    }

    if ($null -eq $r)  { return (& $unknown 'no answer' $probe) }
    if ($r.TimedOut)   { return (& $unknown "no answer within $TimeoutSeconds s" $probe) }
    if ([int]$r.Error -ne 0) { return (& $unknown ('Win32 error {0}' -f [int]$r.Error) $probe) }

    return [pscustomobject]@{
        Known = $true; FreeBytes = [long]$r.FreeBytes; QueriedPath = $probe; Reason = ''
    }
}
