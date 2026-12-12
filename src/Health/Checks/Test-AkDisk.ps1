function Test-AkDisk {
    <#
    .SYNOPSIS
        Checks free disk space percentage on a target server (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter(Mandatory)] [PSCustomObject]$DiskConfig,
        # Needed from a computer that is not on the domain: the account to connect with (over WinRM).
        [Parameter()] [pscredential]$Credential
    )

    $session = $null
    try {
        $target = @{ ComputerName = $Server }
        if ($Credential) {
            $remoteAuth = Get-AkRemoteAuth -Server $Server -Credential $Credential
            $session = New-CimSession -ComputerName $Server @remoteAuth -ErrorAction Stop
            $target = @{ CimSession = $session }
        }
        $disks = Get-CimInstance -ClassName Win32_LogicalDisk @target -Filter 'DriveType=3' -ErrorAction Stop
        $minFreePct = 100
        foreach ($d in $disks) {
            if ($d.Size -gt 0) {
                $pct = [math]::Round(($d.FreeSpace / $d.Size) * 100, 1)
                if ($pct -lt $minFreePct) { $minFreePct = $pct }
            }
        }

        $status = if ($minFreePct -lt $DiskConfig.redFreePercent) { 'Red' }
                  elseif ($minFreePct -lt $DiskConfig.yellowFreePercent) { 'Yellow' }
                  else { 'Green' }

        return [PSCustomObject]@{ Server = $Server; Check = 'Disk'; Value = "$minFreePct%"; Status = $status; Message = "Lowest free space: $minFreePct%" }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'Disk'; Value = 'unreachable'; Status = 'Red'; Message = $_.Exception.Message }
    }
    finally {
        if ($session) { Remove-CimSession -CimSession $session -ErrorAction SilentlyContinue }
    }
}
