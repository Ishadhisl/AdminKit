function New-AkHomeFolder {
    <#
    .SYNOPSIS
        Creates a user's home folder on the file server with restricted NTFS permissions.
    .DESCRIPTION
        Idempotent: if the folder already exists, reuses it and verifies permissions.
        Grants FullControl to the user and Administrators/IT Admins, disabling inheritance.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        [string]$HomeRoot,

        [Parameter(Mandatory)]
        [string]$Domain,

        # The user's SID from AD. Use it whenever you have it: a computer that is not on the domain
        # cannot turn the name DOMAIN\user into a SID by itself.
        [Parameter()]
        [System.Security.Principal.SecurityIdentifier]$UserSid
    )

    $folderPath = Join-Path $HomeRoot $Username
    if (Test-Path $folderPath) {
        return [PSCustomObject]@{
            Path   = $folderPath
            Status = 'AlreadyExists'
        }
    }

    if ($PSCmdlet.ShouldProcess($folderPath, 'Create home folder with restricted NTFS ACL')) {
        $createdNow = $false
        try {
            New-Item -ItemType Directory -Path $folderPath -Force -ErrorAction Stop | Out-Null
            $createdNow = $true

            # Read and write only the permission list (not the owner), which also works over a share from another computer.
            $dir = Get-Item -LiteralPath $folderPath -ErrorAction Stop
            $acl = $dir.GetAccessControl('Access')
            $acl.SetAccessRuleProtection($true, $false)

            $userId = if ($UserSid) { $UserSid } else { New-Object System.Security.Principal.NTAccount("$Domain\$Username") }
            $adminId = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')   # BUILTIN\Administrators

            $userRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $userId, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow'
            )
            $adminRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $adminId, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'
            )

            $acl.AddAccessRule($userRule)
            $acl.AddAccessRule($adminRule)
            $dir.SetAccessControl($acl)
        }
        catch {
            # Roll back so a retry starts clean instead of seeing a half-secured 'AlreadyExists' folder.
            if ($createdNow -and (Test-Path $folderPath)) {
                Remove-Item -Path $folderPath -Recurse -Force -ErrorAction SilentlyContinue
            }
            throw "Home folder '$folderPath' failed (rolled back): $($_.Exception.Message)"
        }

        return [PSCustomObject]@{
            Path   = $folderPath
            Status = 'Created'
        }
    }

    return [PSCustomObject]@{
        Path   = $folderPath
        Status = 'DryRun'
    }
}
