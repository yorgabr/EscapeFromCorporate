#Requires -Version 5.1
<#
.SYNOPSIS
    Resumes an interrupted efc job from its persisted state.

.DESCRIPTION
    Convenience wrapper that reads the persisted state and re-invokes Invoke-EfcJob
    using the stored source/destination signatures, continuing from the last
    checkpoint offset. Fails if no resumable state exists.

.PARAMETER AllowSameDrive
    Forwarded to Invoke-EfcJob. Needed again on resume when the original job was started
    with -AllowSameDrive (source and destination on the same drive).

.PARAMETER StateRoot
    Override for the state directory.

.EXAMPLE
    Resume-EfcJob

    Resumes the most recent interrupted transfer.

.OUTPUTS
    PSCustomObject final job state.

.NOTES
    Author  : Yorga Babuscan <yorgabr@gmail.com>
    License : Apache License 2.0
#>
function Resume-EfcJob {
    <#
    .EXTERNALHELP EscapeFromCorporate-help.xml
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch] $AllowSameDrive,

        [string] $StateRoot = (Join-Path $env:LOCALAPPDATA 'EscapeFromCorporate')
    )

    Set-StrictMode -Version Latest

    $state = Get-EfcState -StateRoot $StateRoot
    if (-not $state) {
        throw 'No persisted job state found; nothing to resume.'
    }
    if ($state.status -eq 'Completed') {
        Write-Host 'Job already completed; nothing to resume.' -ForegroundColor Green
        return $state
    }

    # Repeat the switches the job was started with (state schema 1.2.0+; older states get
    # the defaults from Get-EfcState). -AllowSameDrive can be added now but never removed.
    $options = $state.options
    $allow   = $AllowSameDrive -or [bool]$options.allowSameDrive

    Write-Verbose "Resuming job $($state.jobId) (attempt $([int]$state.control.resumeCount + 2))."
    # The caller already asked explicitly to resume: do not prompt a second time.
    return Invoke-EfcJob -Source $state.signatures.source.path `
        -Destination $state.signatures.destination.path -StateRoot $StateRoot `
        -Restartable:([bool]$options.restartable) `
        -SampleHashCount ([int]$options.sampleHashCount) `
        -Verify ([string]$options.verify) `
        -SkipFreeSpaceCheck:([bool]$options.skipFreeSpaceCheck) `
        -AllowSameDrive:$allow `
        -Confirm:$false
}
