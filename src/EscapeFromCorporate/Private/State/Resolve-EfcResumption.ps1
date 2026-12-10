#Requires -Version 5.1
<#
.SYNOPSIS
    Reconciles an existing state.json against the current job request.

.DESCRIPTION
    Compares persisted source/destination signatures with the incoming request and
    determines the correct resumption posture:
      - Resume       : signatures match, job incomplete, not forced -> continue.
      - ForceRestart : -Force supplied -> discard old state, start clean.
      - Conflict     : signatures differ from an active job -> refuse unless -Force.
      - FreshStart   : no prior state -> brand new job.
    A resume is always a NEW robocopy attempt with its own log and a cursor at zero, so
    nothing about the previous log has to be valid: robocopy re-lists what is still
    pending and skips identical files by itself.

.PARAMETER ExistingState
    The deserialized prior state (or $null for a fresh run).

.PARAMETER SourcePath
    The requested source path.

.PARAMETER DestinationPath
    The requested destination path.

.PARAMETER Force
    When set, always resolves to ForceRestart regardless of prior state.

.OUTPUTS
    PSCustomObject: Decision, Reason.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>
function Resolve-EfcResumption {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [pscustomobject] $ExistingState,
        [Parameter(Mandatory)] [string] $SourcePath,
        [Parameter(Mandatory)] [string] $DestinationPath,
        [switch] $Force
    )

    Set-StrictMode -Version Latest

    $requestSourceSig = Get-EfcSignature -Path $SourcePath
    $requestDestSig   = Get-EfcSignature -Path $DestinationPath
    $requestKey       = '{0}-{1}' -f $requestSourceSig.Hash.Substring(0, 8),
                                       $requestDestSig.Hash.Substring(0, 8)

    if ($Force) {
        return [pscustomobject]@{
            Decision = 'ForceRestart'
            Reason   = 'Force requested; discarding any prior state.'
        }
    }

    if ($null -eq $ExistingState) {
        return [pscustomobject]@{
            Decision = 'FreshStart'
            Reason   = 'No prior state found; starting a new job.'
        }
    }

    $existingKey = $ExistingState.signatures.combinedKey

    if ($existingKey -ne $requestKey) {
        # A different job occupies the state slot.
        return [pscustomobject]@{
            Decision = 'Conflict'
            Reason   = "Existing state targets a different source/destination pair (key '$existingKey' vs '$requestKey'). Use -Force to override."
        }
    }

    if ($ExistingState.status -eq 'Completed') {
        return [pscustomobject]@{
            Decision = 'AlreadyCompleted'
            Reason   = 'Matching job already completed; nothing to resume.'
        }
    }

    return [pscustomobject]@{
        Decision = 'Resume'
        Reason   = 'Matching incomplete job found; resuming with a fresh log (identical files are skipped).'
    }
}
