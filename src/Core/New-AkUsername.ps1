function New-AkUsername {
    <#
    .SYNOPSIS
        Generates a unique username in first.last format.
    .DESCRIPTION
        Builds a lowercase username from FirstName and LastName, stripping non-alphanumeric characters.
        If the username already exists in AD (checked via ExistingUsernames or Get-ADUser), appends 2, 3, etc.
    .PARAMETER FirstName
        User's first name.
    .PARAMETER LastName
        User's last name.
    .PARAMETER ExistingUsernames
        Optional list of existing usernames (used for unit testing without AD).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FirstName,

        [Parameter(Mandatory)]
        [string]$LastName,

        [Parameter()]
        [string[]]$ExistingUsernames
    )

    $cleanFirst = ($FirstName.ToLower() -replace '[^a-z0-9]', '')
    $cleanLast = ($LastName.ToLower() -replace '[^a-z0-9]', '')
    $baseName = "$cleanFirst.$cleanLast"

    # One AD query for every name that starts with first.last (instead of one query per candidate):
    # each AD call can take seconds when AdminKit runs on another computer.
    if (-not $PSBoundParameters.ContainsKey('ExistingUsernames') -and (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue)) {
        try {
            $ExistingUsernames = @(Get-ADUser -LDAPFilter "(sAMAccountName=$baseName*)" -ErrorAction Stop | ForEach-Object { "$($_.SamAccountName)".ToLower() })
        }
        catch {
            # AD not reachable (e.g. a dry-run on a PC outside the domain): suggest the base name. An Execute run
            # checks AD is reachable before it starts, so this only affects previews.
            Write-Verbose "Username lookup skipped: $($_.Exception.Message)"
            $ExistingUsernames = @()
        }
    }

    $candidate = $baseName
    $suffix = 2

    while ($true) {
        $exists = $candidate -in @($ExistingUsernames)

        if (-not $exists) {
            return $candidate
        }

        $candidate = "$baseName$suffix"
        $suffix++
    }
}
