function Set-AkMover {
    <#
    .SYNOPSIS
        Moves an existing user to a new department (groups, OU, attributes, undo-info.json).
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Row,
        [Parameter(Mandatory)] [PSCustomObject]$Config,
        [Parameter(Mandatory)] [string]$LogPath,
        [Parameter(Mandatory)] [string]$RunId,
        [Parameter()] [switch]$Execute
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $username = $Row.Username.Trim().ToLower()
    if ($username -in $Config.Settings.protectedAccounts) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'ProtectedCheck' -Result 'Failed' -Details 'Protected account cannot be modified.' -DurationMs $sw.ElapsedMilliseconds
        throw "Protected account '$username' cannot be modified."
    }

    $newDept = Resolve-AkDepartment -DepartmentName $Row.Department -Departments $Config.Departments

    # A disabled account, or one in the Disabled OU, belongs to someone who left: moving it into a department
    # would quietly put a leaver back among staff. Refuse it, also in a dry-run when AD can be reached,
    # so the preview already shows the problem.
    $leftReason = {
        param($u)
        $inDisabledOu = $Config.Settings.disabledOu -and "$($u.DistinguishedName)".EndsWith(",$($Config.Settings.disabledOu)", [System.StringComparison]::OrdinalIgnoreCase)
        if ($u.Enabled -eq $false) { 'Account is disabled (the person has left). Re-enable it first if they are back, then run the Move again.' }
        elseif ($inDisabledOu) { "Account is in the Disabled OU ($($Config.Settings.disabledOu)). Move it out first if the person is back, then run the Move again." }
    }

    if (-not $Execute) {
        $probe = $null
        if (Get-Command -Name 'Get-ADUser' -ErrorAction SilentlyContinue) {
            try { $probe = Get-ADUser -Identity $username -Properties Enabled, DistinguishedName -ErrorAction Stop } catch { $probe = $null }
        }
        if ($probe) {
            $why = & $leftReason $probe
            if ($why) {
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'LeaverCheck' -Result 'Failed' -Details $why -DurationMs $sw.ElapsedMilliseconds
                throw "Move for '$username' refused: $why"
            }
        }
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'Plan' -Result 'DryRun' `
            -Details "Would move to $($newDept.ou), new groups: $($newDept.groups -join ',')" -DurationMs $sw.ElapsedMilliseconds
        return [PSCustomObject]@{ Username = $username; Status = 'DryRun'; DurationMs = $sw.ElapsedMilliseconds }
    }

    $user = Get-ADUser -Identity $username -Properties MemberOf, Department, Title, Manager, DistinguishedName, Enabled
    $why = & $leftReason $user
    if ($why) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'LeaverCheck' -Result 'Failed' -Details $why -DurationMs $sw.ElapsedMilliseconds
        throw "Move for '$username' refused: $why"
    }
    # The run folder only exists once something was logged, so create it first. Undo info is a safety net:
    # if it cannot be saved (-ErrorAction Stop) we abort BEFORE touching the account.
    $undoDir = Split-Path $LogPath -Parent
    if (-not (Test-Path $undoDir)) { New-Item -ItemType Directory -Path $undoDir -Force | Out-Null }
    $undoFile = Join-Path $undoDir "undo-$username.json"
    [PSCustomObject]@{
        Username          = $username
        PreviousOU        = $user.DistinguishedName
        PreviousGroups    = @($user.MemberOf)
        PreviousTitle     = $user.Title
        PreviousManager   = $user.Manager
        Timestamp         = (Get-Date).ToString('o')
    } | ConvertTo-Json | Set-Content -Path $undoFile -Encoding UTF8 -ErrorAction Stop

    if ($PSCmdlet.ShouldProcess($username, "Move to $($newDept.ou)")) {
        # Running the same CSV twice must not fail: skip the OU move when the account is already there.
        $currentParent = (($user.DistinguishedName -split '(?<!\\),', 2)[1])
        if ($currentParent -ne $newDept.ou) {
            Move-ADObject -Identity $user.DistinguishedName -TargetPath $newDept.ou
        }
        $setParams = @{ Identity = $username; Department = $Row.Department }
        if (-not [string]::IsNullOrWhiteSpace($Row.JobTitle)) { $setParams['Title'] = $Row.JobTitle }

        # Manager is optional on a Move. A manager that is not in AD is reported, not guessed.
        if (-not [string]::IsNullOrWhiteSpace($Row.Manager)) {
            $mgrDn = Resolve-AkManager -Manager $Row.Manager
            if ($mgrDn) {
                $setParams['Manager'] = $mgrDn
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'SetManager' -Result 'Success' -Details "Manager: $($Row.Manager.Trim())" -DurationMs $sw.ElapsedMilliseconds
            }
            else {
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'SetManager' -Result 'Skipped' -Details "Manager '$($Row.Manager.Trim())' was not found in Active Directory, so the Manager attribute was left as it is." -DurationMs $sw.ElapsedMilliseconds
            }
        }
        Set-ADUser @setParams

        foreach ($grp in $newDept.groups) {
            try { Add-ADGroupMember -Identity $grp -Members $username -ErrorAction Stop }
            catch {
                if ($_.Exception.Message -notmatch 'already a member') {
                    Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step "AddGroup:$grp" -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
                    throw
                }
            }
        }
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step 'MoveUser' -Result 'Success' -Details "Moved to $($Row.Department)" -DurationMs $sw.ElapsedMilliseconds

        # Take the user out of the groups of their OLD department. Only groups that departments.json hands out
        # are touched (a project group someone added by hand stays), the new department's groups stay, and
        # protected groups are never removed.
        $groupNameOf = { param($dn) if ("$dn" -match '^CN=((?:\\.|[^,\\])+)') { $Matches[1] -replace '\\(.)', '$1' } else { "$dn" } }
        $managed = @($Config.Departments.PSObject.Properties | ForEach-Object { @($_.Value.groups) } | Where-Object { $_ } | Select-Object -Unique)
        $keep = @($newDept.groups) + @($Config.Settings.protectedGroups)
        $removeErrors = @()
        foreach ($dn in @($user.MemberOf)) {
            $name = & $groupNameOf $dn
            if ($name -in $managed -and $name -notin $keep) {
                try {
                    Remove-ADGroupMember -Identity $dn -Members $username -Confirm:$false -ErrorAction Stop
                    Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step "RemoveGroup:$name" -Result 'Success' -Details 'Old department group.' -DurationMs $sw.ElapsedMilliseconds
                }
                catch {
                    $removeErrors += "RemoveGroup:$name"
                    Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Move' -Target $username -Step "RemoveGroup:$name" -Result 'Failed' -Details $_.Exception.Message -DurationMs $sw.ElapsedMilliseconds
                }
            }
        }
        if ($removeErrors.Count -gt 0) {
            throw "Move for '$username' finished with failed steps: $($removeErrors -join ', ')"
        }
    }

    $sw.Stop()
    return [PSCustomObject]@{ Username = $username; Status = 'Success'; DurationMs = $sw.ElapsedMilliseconds }
}
