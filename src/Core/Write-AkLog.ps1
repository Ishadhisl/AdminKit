function Write-AkLog {
    <#
    .SYNOPSIS
        Appends a structured audit row to actions.csv.
    .DESCRIPTION
        Writes Timestamp, RunBy, RunId, Action, Target, Step, Result, Details, DurationMs
        to actions.csv inside the run's log folder. Never logs passwords.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$LogPath,

        [Parameter(Mandatory)]
        [string]$RunId,

        [Parameter()]
        [AllowEmptyString()]
        [string]$Action = '',

        [Parameter()]
        [AllowEmptyString()]
        [string]$Target = '',

        [Parameter()]
        [AllowEmptyString()]
        [string]$Step = '',

        [Parameter(Mandatory)]
        [ValidateSet('Success', 'Skipped', 'Failed', 'DryRun')]
        [string]$Result,

        [Parameter()]
        [string]$Details = '',

        [Parameter()]
        [long]$DurationMs = 0
    )

    $dir = Split-Path $LogPath -Parent
    if ($dir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $entry = [PSCustomObject]@{
        Timestamp  = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
        # The Web UI sets ADMINKIT_RUNBY to the signed-in person, so the audit log shows who clicked, not the server account.
        RunBy      = if ($env:ADMINKIT_RUNBY) { $env:ADMINKIT_RUNBY } else { "$env:USERDOMAIN\$env:USERNAME" }
        RunId      = $RunId
        Action     = $Action
        Target     = $Target
        Step       = $Step
        Result     = $Result
        Details    = $Details
        DurationMs = $DurationMs
    }

    $entry | Export-Csv -Path $LogPath -Append -NoTypeInformation -Encoding UTF8
}
