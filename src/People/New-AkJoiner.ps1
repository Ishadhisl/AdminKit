function New-AkJoiner {
    <#
    .SYNOPSIS
        Onboards a new user (AD account, department groups, home folder, optional M365 license, welcome sheet).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The temporary password is generated here by New-AkPassword and must be handed to New-ADUser as a SecureString. It is never logged.')]
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Row,
        [Parameter(Mandatory)] [PSCustomObject]$Config,
        [Parameter(Mandatory)] [string]$LogPath,
        [Parameter(Mandatory)] [string]$RunId,
        [Parameter()] [switch]$Execute
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $dept = Resolve-AkDepartment -DepartmentName $Row.Department -Departments $Config.Departments
    $username = if ([string]::IsNullOrWhiteSpace($Row.Username)) {
        New-AkUsername -FirstName $Row.FirstName -LastName $Row.LastName
    } else { $Row.Username.Trim().ToLower() }

    if (-not $Execute) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'Plan' -Result 'DryRun' `
            -Details "Would create user in $($dept.ou), groups: $($dept.groups -join ','), home: $($Config.Settings.homeRoot)\$username" -DurationMs $sw.ElapsedMilliseconds
        return [PSCustomObject]@{ Username = $username; Status = 'DryRun'; DurationMs = $sw.ElapsedMilliseconds }
    }

    # Check if user already exists (idempotent)
    $existing = $null
    if (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue) {
        $existing = Get-ADUser -Filter "SamAccountName -eq '$username'" -ErrorAction SilentlyContinue
    }

    if ($existing) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'CreateUser' -Result 'Skipped' -Details 'User already exists.' -DurationMs $sw.ElapsedMilliseconds
    }
    elseif ($PSCmdlet.ShouldProcess($username, 'Create AD User')) {
        $pwdPlain = New-AkPassword -Length $Config.Settings.passwordLength
        $pwdSecure = ConvertTo-SecureString $pwdPlain -AsPlainText -Force
        $upn = "$username@$($Config.Settings.domain)"

        # The object name (CN) must be unique inside the OU, not only the username: a second "Nimal Perera"
        # in Sales gets the CN "Nimal Perera (nimal.perera2)" and keeps "Nimal Perera" as display name.
        $displayName = "$($Row.FirstName) $($Row.LastName)"
        $cn = $displayName
        $cnFilter = ($displayName -replace '\\', '\5c' -replace '\*', '\2a' -replace '\(', '\28' -replace '\)', '\29')
        if (Get-ADUser -LDAPFilter "(cn=$cnFilter)" -SearchBase $dept.ou -SearchScope OneLevel -ErrorAction SilentlyContinue) {
            $cn = "$displayName ($username)"
        }

        $mgrDn = Resolve-AkManager -Manager $Row.Manager
        $newUser = @{
            SamAccountName = $username; UserPrincipalName = $upn; Name = $cn; DisplayName = $displayName
            GivenName = $Row.FirstName; Surname = $Row.LastName; Title = $Row.JobTitle; Department = $Row.Department
            Path = $dept.ou; AccountPassword = $pwdSecure; Enabled = $true; ChangePasswordAtLogon = $true
        }
        if ($mgrDn) { $newUser['Manager'] = $mgrDn }

        try {
            New-ADUser @newUser -ErrorAction Stop
        }
        catch {
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'CreateUser' -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
            throw "Join for '$username' failed: $($_.Exception.Message)"
        }

        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'CreateUser' -Result 'Success' -Details "Created '$cn' in $($dept.ou)" -DurationMs $sw.ElapsedMilliseconds

        if ($mgrDn) {
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'SetManager' -Result 'Success' -Details "Manager: $($Row.Manager.Trim())" -DurationMs $sw.ElapsedMilliseconds
        }
        else {
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'SetManager' -Result 'Skipped' -Details "Manager '$($Row.Manager)' was not found in Active Directory, so the account was created without a Manager." -DurationMs $sw.ElapsedMilliseconds
        }

        # Welcome sheet (never logged)
        $welcomeDir = $Config.Settings.welcomeFolder
        if (-not (Test-Path $welcomeDir)) { New-Item -ItemType Directory -Path $welcomeDir -Force | Out-Null }
        $welcomeFile = Join-Path $welcomeDir "welcome-$username.txt"
        "Username: $username`nTemporary Password: $pwdPlain`nNote: Change password at first logon." | Set-Content -Path $welcomeFile -Encoding UTF8
    }

    $stepErrors = @()

    foreach ($grp in $dept.groups) {
        if ($PSCmdlet.ShouldProcess($username, "Add to group $grp")) {
            try {
                Add-ADGroupMember -Identity $grp -Members $username -ErrorAction Stop
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step "AddGroup:$grp" -Result 'Success' -DurationMs $sw.ElapsedMilliseconds
            }
            catch {
                if ($_.Exception.Message -match 'already a member') {
                    Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step "AddGroup:$grp" -Result 'Skipped' -Details 'Already a member.' -DurationMs $sw.ElapsedMilliseconds
                }
                else {
                    $stepErrors += "AddGroup:$grp"
                    Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step "AddGroup:$grp" -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
                }
            }
        }
    }

    # Look up the SID so the home folder permission does not depend on this computer resolving domain names.
    $homeArgs = @{ Username = $username; HomeRoot = $Config.Settings.homeRoot; Domain = $Config.Settings.domain }
    try { $sid = (Get-ADUser -Identity $username -ErrorAction Stop).SID; if ($sid) { $homeArgs.UserSid = $sid } } catch { }

    try {
        $homeRes = New-AkHomeFolder @homeArgs -WhatIf:(-not $Execute)
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'HomeFolder' -Result 'Success' -Details $homeRes.Status -DurationMs $sw.ElapsedMilliseconds
    }
    catch {
        $stepErrors += 'HomeFolder'
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'HomeFolder' -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
    }

    try {
        $licRes = Set-AkLicense -UserPrincipalName "$username@$($Config.Settings.domain)" -LicenseSku $dept.license -Operation 'Assign' -M365Config $Config.Settings.m365 -WhatIf:(-not $Execute)
        $licResult = if ($licRes.Status -eq 'Skipped') { 'Skipped' } else { 'Success' }
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'M365License' -Result $licResult -Details $licRes.Details -DurationMs $sw.ElapsedMilliseconds
    }
    catch {
        $stepErrors += 'M365License'
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Join' -Target $username -Step 'M365License' -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
    }

    if ($stepErrors.Count -gt 0) {
        throw "Join for '$username' finished with failed steps: $($stepErrors -join ', ')"
    }

    $sw.Stop()
    return [PSCustomObject]@{ Username = $username; Status = 'Success'; DurationMs = $sw.ElapsedMilliseconds }
}
