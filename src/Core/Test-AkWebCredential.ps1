function Test-AkWebCredential {
    <#
    .SYNOPSIS
        Checks a Web UI sign-in: the password must be valid AND the account must be in the allowed group.
    .DESCRIPTION
        With -Server (settings.adServer) the account is checked against that domain controller over AD Web
        Services, so this works on a computer that is not on the domain (e.g. the Hyper-V host); the returned
        Credential is then used to run the changes as that account.
        Without -Server: on a domain-joined machine the account is checked against Active Directory, otherwise
        against the local machine accounts.
        Accepts "user", "DOMAIN\user" or "user@domain". Never logs the password.
    .OUTPUTS
        PSCustomObject with Ok (bool), User (DOMAIN\user when Ok), Reason (why it failed) and Credential
        (only with -Server, else $null).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The Web UI sign-in form delivers the password as text. It is turned into a PSCredential only to check it against Active Directory and is never logged.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'These two values come straight from the Web UI sign-in form as text, not from a PSCredential.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$UserName,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Password,
        [Parameter()] [string]$AllowedGroup,
        # Domain controller to check against (settings.adServer). Empty = the old behaviour.
        [Parameter()] [string]$Server,
        # DNS domain name (settings.domain): a bare "user" becomes user@Domain when -Server is used.
        [Parameter()] [string]$Domain
    )

    $fail = { param($why) [PSCustomObject]@{ Ok = $false; User = $null; Reason = $why; Credential = $null } }
    if ([string]::IsNullOrWhiteSpace($UserName) -or [string]::IsNullOrEmpty($Password)) { return & $fail 'Username and password are required.' }

    if (-not [string]::IsNullOrWhiteSpace($Server)) {
        $Server = Resolve-AkAdServer -Server $Server -Domain $Domain
        if (-not (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue)) {
            return & $fail 'The ActiveDirectory PowerShell module (RSAT) is not installed on this computer.'
        }
        if (-not $AllowedGroup) { $AllowedGroup = 'Domain Admins' }

        $given = $UserName.Trim()
        $sam = if ($given.Contains('\')) { $given.Split('\')[-1] } elseif ($given.Contains('@')) { $given.Split('@')[0] } else { $given }
        # A bare name from a computer outside the domain would be read as a local account: make it user@domain.
        $credName = if ($given -match '[\\@]' -or [string]::IsNullOrWhiteSpace($Domain)) { $given } else { "$given@$Domain" }
        $cred = New-Object System.Management.Automation.PSCredential($credName, (ConvertTo-SecureString $Password -AsPlainText -Force))
        $ad = @{ Server = $Server; Credential = $cred; ErrorAction = 'Stop' }

        try {
            $group = Get-ADGroup -Identity $AllowedGroup @ad
        }
        catch {
            if ($_.Exception.Message -match 'rejected the client credentials|user name or password|logon failure|password is incorrect') {
                return & $fail 'Wrong username or password.'
            }
            return & $fail "Cannot reach AD server '$Server': $($_.Exception.Message)"
        }

        try {
            # RFC 4515 escaping, then "member of the group, also through nested groups" (LDAP_MATCHING_RULE_IN_CHAIN).
            $samEsc = ($sam -replace '\\', '\5c' -replace '\*', '\2a' -replace '\(', '\28' -replace '\)', '\29' -replace "`0", '\00')
            $user = Get-ADUser -LDAPFilter "(&(sAMAccountName=$samEsc)(memberOf:1.2.840.113556.1.4.1941:=$($group.DistinguishedName)))" @ad
            if (-not $user) { return & $fail "Account is not a member of '$AllowedGroup'." }
            $netbios = (Get-ADDomain @ad).NetBIOSName
            return [PSCustomObject]@{ Ok = $true; User = "$netbios\$($user.SamAccountName)"; Reason = $null; Credential = $cred }
        }
        catch {
            return & $fail "Sign-in check failed: $($_.Exception.Message)"
        }
    }

    Add-Type -AssemblyName System.DirectoryServices.AccountManagement
    $am = 'System.DirectoryServices.AccountManagement'
    $onDomain = [bool](Get-CimInstance -ClassName Win32_ComputerSystem).PartOfDomain
    if (-not $AllowedGroup) { $AllowedGroup = if ($onDomain) { 'Domain Admins' } else { 'Administrators' } }

    # "DOMAIN\user" -> "user"; "user@domain" is understood as-is by ValidateCredentials.
    $name = $UserName.Trim()
    if ($name.Contains('\')) { $name = $name.Split('\')[-1] }

    $ctx = $null
    try {
        $ctx = if ($onDomain) { New-Object "$am.PrincipalContext" ([System.DirectoryServices.AccountManagement.ContextType]::Domain) }
               else { New-Object "$am.PrincipalContext" ([System.DirectoryServices.AccountManagement.ContextType]::Machine) }

        if (-not $ctx.ValidateCredentials($name, $Password)) { return & $fail 'Wrong username or password.' }

        $user = [System.DirectoryServices.AccountManagement.UserPrincipal]::FindByIdentity($ctx, $name)
        if (-not $user) { return & $fail 'Account not found.' }

        # GetAuthorizationGroups follows nested groups; fall back to direct groups if it cannot be read.
        $groups = try { @($user.GetAuthorizationGroups() | ForEach-Object { $_.Name }) } catch { @($user.GetGroups() | ForEach-Object { $_.Name }) }
        if ($groups -notcontains $AllowedGroup) { return & $fail "Account is not a member of '$AllowedGroup'." }

        $prefix = if ($onDomain) { $env:USERDOMAIN } else { $env:COMPUTERNAME }
        return [PSCustomObject]@{ Ok = $true; User = "$prefix\$($user.SamAccountName)"; Reason = $null; Credential = $null }
    }
    catch {
        return & $fail "Sign-in check failed: $($_.Exception.Message)"
    }
    finally {
        if ($ctx) { $ctx.Dispose() }
    }
}
