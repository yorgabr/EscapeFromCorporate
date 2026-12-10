#Requires -Version 5.1
<#
.SYNOPSIS
    Releases the lock taken by Enter-EfcJobLock.

.DESCRIPTION
    Disposes the lock handle and removes the informational owner file. Never throws:
    it runs in 'finally' blocks and must not mask the real error.

.PARAMETER Lock
    The stream returned by Enter-EfcJobLock. $null is accepted (no-op).

.PARAMETER StateRoot
    The same state folder passed to Enter-EfcJobLock.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>
function Exit-EfcJobLock {
    [CmdletBinding()]
    param(
        [AllowNull()] [System.IO.FileStream] $Lock,
        [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $StateRoot
    )

    Set-StrictMode -Version Latest

    if ($null -eq $Lock) { return }

    try { $Lock.Dispose() }
    catch { Write-Verbose "Lock dispose failed: $($_.Exception.Message)" }

    foreach ($name in 'job.owner.json', 'job.lock') {
        $p = Join-Path $StateRoot $name
        # Best effort: if a new holder already re-locked job.lock, the delete simply fails.
        Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    }
}
