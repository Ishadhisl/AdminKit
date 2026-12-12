function Invoke-AkLeaver {
    <#
    .SYNOPSIS
        Offboards a user safely: disables account, resets password, saves undo-info.json, removes groups, moves to Disabled OU. Never deletes.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'A random password is generated here by New-AkPassword to lock the leaver out, and must be handed to Set-ADAccountPassword as a SecureString. It is never logged or stored.')]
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
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ProtectedCheck' -Result 'Failed' -Details 'Protected account cannot be disabled.' -DurationMs $sw.ElapsedMilliseconds
        throw "Protected account '$username' cannot be modified."
    }

    if (-not $Execute) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'Plan' -Result 'DryRun' `
            -Details "Would disable, remove groups, move to $($Config.Settings.disabledOu), archive home folder to $($Config.Settings.archiveRoot)." -DurationMs $sw.ElapsedMilliseconds
        return [PSCustomObject]@{ Username = $username; Status = 'DryRun'; DurationMs = $sw.ElapsedMilliseconds }
    }

    $user = Get-ADUser -Identity $username -Properties MemberOf, Enabled, DistinguishedName
    # Only a finished Leave is skipped: disabled AND already in the Disabled OU. A disabled account that is
    # somewhere else (e.g. moved back by mistake) still gets the rest of the Leave steps.
    $inDisabledOu = $Config.Settings.disabledOu -and "$($user.DistinguishedName)".EndsWith(",$($Config.Settings.disabledOu)", [System.StringComparison]::OrdinalIgnoreCase)
    if (-not $user.Enabled -and $inDisabledOu) {
        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'Disable' -Result 'Skipped' -Details 'Already disabled and in the Disabled OU.' -DurationMs $sw.ElapsedMilliseconds
        return [PSCustomObject]@{ Username = $username; Status = 'Skipped'; DurationMs = $sw.ElapsedMilliseconds }
    }

    # The run folder only exists once something was logged, so create it first. Undo info is a safety net:
    # if it cannot be saved (-ErrorAction Stop) we abort BEFORE touching the account.
    $undoDir = Split-Path $LogPath -Parent
    if (-not (Test-Path $undoDir)) { New-Item -ItemType Directory -Path $undoDir -Force | Out-Null }
    $undoFile = Join-Path $undoDir "undo-$username.json"
    [PSCustomObject]@{
        Username       = $username
        PreviousOU     = $user.DistinguishedName
        PreviousGroups = @($user.MemberOf)
        LeaveDate      = $Row.EffectiveDate
    } | ConvertTo-Json | Set-Content -Path $undoFile -Encoding UTF8 -ErrorAction Stop

    if ($PSCmdlet.ShouldProcess($username, 'Disable and archive leaver')) {
        $pwdSecure = ConvertTo-SecureString (New-AkPassword -Length $Config.Settings.passwordLength) -AsPlainText -Force
        Set-ADAccountPassword -Identity $username -NewPassword $pwdSecure -Reset
        Disable-ADAccount -Identity $username
        Set-ADUser -Identity $username -Description "Left on $($Row.EffectiveDate)"

        foreach ($grpDn in $user.MemberOf) {
            Remove-ADGroupMember -Identity $grpDn -Members $username -Confirm:$false -ErrorAction SilentlyContinue
        }
        Move-ADObject -Identity $user.DistinguishedName -TargetPath $Config.Settings.disabledOu

        Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'DisableAndMove' -Result 'Success' -Details "Moved to $($Config.Settings.disabledOu)" -DurationMs $sw.ElapsedMilliseconds

        # Archive the home folder last: the account is already safe, and a problem here must not undo that.
        $archiveFailed = $false
        $homeRoot = [string]$Config.Settings.homeRoot
        $archiveRoot = [string]$Config.Settings.archiveRoot
        $homePath = if ($homeRoot) { Join-Path $homeRoot $username } else { $null }
        if (-not $homePath -or -not $archiveRoot) {
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ArchiveHome' -Result 'Skipped' -Details 'homeRoot or archiveRoot is not set in settings.json.' -DurationMs $sw.ElapsedMilliseconds
        }
        elseif (-not (Test-Path -LiteralPath $homePath)) {
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ArchiveHome' -Result 'Skipped' -Details "No home folder at $homePath." -DurationMs $sw.ElapsedMilliseconds
        }
        elseif (-not (Test-Path -LiteralPath $archiveRoot)) {
            $archiveFailed = $true
            Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ArchiveHome' -Result 'Failed' -Details "Archive location '$archiveRoot' was not found, so the home folder was left where it is. Create it (or fix archiveRoot in settings.json) and archive the folder by hand." -DurationMs $sw.ElapsedMilliseconds
        }
        else {
            $target = Join-Path $archiveRoot "$username-$((Get-Date).ToString('yyyyMMdd'))"
            $n = 2
            while (Test-Path -LiteralPath $target) { $target = Join-Path $archiveRoot "$username-$((Get-Date).ToString('yyyyMMdd'))-$n"; $n++ }
            $verified = $false
            try {
                Copy-Item -LiteralPath $homePath -Destination $target -Recurse -Force -ErrorAction Stop
                # Only delete the original once the copy is proven complete (same number of files, same total size).
                $src = @(Get-ChildItem -LiteralPath $homePath -Recurse -Force -File -ErrorAction Stop)
                $dst = @(Get-ChildItem -LiteralPath $target -Recurse -Force -File -ErrorAction Stop)
                $srcBytes = ($src | Measure-Object -Property Length -Sum).Sum
                $dstBytes = ($dst | Measure-Object -Property Length -Sum).Sum
                if ($src.Count -ne $dst.Count -or $srcBytes -ne $dstBytes) {
                    throw "The copy does not match the original ($($dst.Count) of $($src.Count) files), so the original was kept."
                }
                $verified = $true
                Remove-Item -LiteralPath $homePath -Recurse -Force -ErrorAction Stop
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ArchiveHome' -Result 'Success' -Details "Archived $($src.Count) file(s) to $target" -DurationMs $sw.ElapsedMilliseconds
            }
            catch {
                $archiveFailed = $true
                $note = ''
                if (Test-Path -LiteralPath $target) {
                    if ($verified) {
                        # The copy is complete and only the delete failed: nothing is lost, so keep the copy and say so.
                        $note = " A complete copy is at $target; the original could not be fully removed."
                    }
                    else {
                        # An incomplete copy would mislead: drop it so a retry starts clean. The original is untouched.
                        Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
                Write-AkLog -LogPath $LogPath -RunId $RunId -Action 'Leave' -Target $username -Step 'ArchiveHome' -Result 'Failed' -Details "$($_.Exception.Message)$note" -DurationMs $sw.ElapsedMilliseconds
            }
        }
        if ($archiveFailed) { throw "Leave for '$username' finished with failed steps: ArchiveHome" }
    }

    $sw.Stop()
    return [PSCustomObject]@{ Username = $username; Status = 'Success'; DurationMs = $sw.ElapsedMilliseconds }
}
