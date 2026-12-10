#Requires -Version 5.1
<#
.SYNOPSIS
    Takes the exclusive "one job at a time" lock for a state folder.

.DESCRIPTION
    efc keeps ONE job state per state root, so two simultaneous jobs against the same
    root would overwrite each other's state and log. This opens '<StateRoot>\job.lock'
    with FileShare.None and keeps the handle until Exit-EfcJobLock (or process exit).

    Why a locked file and not a named mutex:
      * the operating system releases it automatically if the process dies or the
        console window is closed - there is never a stale lock to clean up;
      * it is cross-session (console, RDP, scheduled task) and cross-process;
      * no abandoned-mutex semantics, no thread-affinity on release.

    A small 'job.owner.json' written next to it (AFTER the lock is taken) lets a
    second instance say WHO holds the lock. The owner file is informational only;
    the lock itself is the single source of truth.

.PARAMETER StateRoot
    The efc state folder (the same value passed to Invoke-EfcJob).

.OUTPUTS
    [System.IO.FileStream] - pass it to Exit-EfcJobLock.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>
function Enter-EfcJobLock {
    [CmdletBinding()]
    [OutputType([System.IO.FileStream])]
    param(
        [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $StateRoot
    )

    Set-StrictMode -Version Latest

    if (-not (Test-Path -LiteralPath $StateRoot)) {
        New-Item -ItemType Directory -Path $StateRoot -Force | Out-Null
    }

    $lockPath  = Join-Path $StateRoot 'job.lock'
    $ownerPath = Join-Path $StateRoot 'job.owner.json'

    $stream = $null
    try {
        $stream = [System.IO.FileStream]::new(
            $lockPath,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None)
    }
    catch [System.IO.IOException] {
        $holder = 'another efc process'
        try {
            if (Test-Path -LiteralPath $ownerPath) {
                $owner = Get-Content -LiteralPath $ownerPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $holder = 'PID {0} (started {1})' -f $owner.processId, $owner.startedUtc
            }
        }
        catch { Write-Verbose "Owner file unreadable: $($_.Exception.Message)" }

        throw ("Another efc job is already running against this state folder, held by $holder. " +
               "Wait for it to finish (or stop that process) before starting another. State folder: $StateRoot")
    }

    try {
        $owner = [pscustomobject]@{
            processId  = $PID
            startedUtc = [datetime]::UtcNow.ToString('o')
            user       = [System.Environment]::UserName
        }
        [System.IO.File]::WriteAllText($ownerPath, ($owner | ConvertTo-Json),
            (New-Object System.Text.UTF8Encoding($false)))
    }
    catch { Write-Verbose "Could not write the owner file: $($_.Exception.Message)" }

    return $stream
}
