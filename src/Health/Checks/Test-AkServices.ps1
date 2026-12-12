function Test-AkServices {
    <#
    .SYNOPSIS
        Checks required Windows services on a target server (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter(Mandatory)] [string[]]$RequiredServices,
        # Needed from a computer that is not on the domain: the account to connect with (over WinRM).
        [Parameter()] [pscredential]$Credential
    )

    $session = $null
    try {
        $stopped = @()
        if ($Credential) {
            # Get-Service has no -Credential, so ask WMI over WinRM instead. A missing service counts as stopped.
            $remoteAuth = Get-AkRemoteAuth -Server $Server -Credential $Credential
            $session = New-CimSession -ComputerName $Server @remoteAuth -ErrorAction Stop
            $all = @(Get-CimInstance -ClassName Win32_Service -CimSession $session -ErrorAction Stop)
            foreach ($svcName in $RequiredServices) {
                $svc = $all | Where-Object { $_.Name -eq $svcName }
                if (-not $svc -or $svc.State -ne 'Running') { $stopped += $svcName }
            }
        }
        else {
            foreach ($svcName in $RequiredServices) {
                $svc = Get-Service -ComputerName $Server -Name $svcName -ErrorAction Stop
                if ($svc.Status -ne 'Running') { $stopped += $svcName }
            }
        }

        if ($stopped.Count -gt 0) {
            return [PSCustomObject]@{ Server = $Server; Check = 'Services'; Value = ($stopped -join ','); Status = 'Red'; Message = "Stopped: $($stopped -join ', ')" }
        }
        return [PSCustomObject]@{ Server = $Server; Check = 'Services'; Value = 'All Running'; Status = 'Green'; Message = 'All required services running.' }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'Services'; Value = 'unreachable'; Status = 'Red'; Message = $_.Exception.Message }
    }
    finally {
        if ($session) { Remove-CimSession -CimSession $session -ErrorAction SilentlyContinue }
    }
}
