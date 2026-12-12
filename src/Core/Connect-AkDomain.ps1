function Resolve-AkAdServer {
    <#
    .SYNOPSIS
        Returns the AD server name to use: a short name such as "SVR1DC" becomes "SVR1DC.<domain>".
    .DESCRIPTION
        From a computer outside the domain, Kerberos only finds the domain for a FULL server name. With a short
        name every AD call first spends ~10 seconds failing over to NTLM. IP addresses and names that already
        contain a dot are returned unchanged.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter()] [AllowEmptyString()] [string]$Server,
        [Parameter()] [AllowEmptyString()] [string]$Domain
    )

    if ([string]::IsNullOrWhiteSpace($Server)) { return '' }
    $s = $Server.Trim()
    $ip = $null
    if ($s.Contains('.') -or [System.Net.IPAddress]::TryParse($s, [ref]$ip) -or [string]::IsNullOrWhiteSpace($Domain)) { return $s }
    return "$s.$($Domain.Trim())"
}

function Get-AkRemoteAuth {
    <#
    .SYNOPSIS
        Parameters for New-CimSession / Invoke-Command: -Credential and, for a full DNS name, Kerberos.
    .DESCRIPTION
        From a computer outside the domain, WinRM refuses Negotiate unless the server is in TrustedHosts.
        Kerberos (which needs the full name, e.g. svr1dc.lab.local) works without that and also proves the
        server's identity. IP addresses and short names keep the default, which needs TrustedHosts.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter()] [pscredential]$Credential
    )

    $p = @{}
    if ($Credential) {
        $p.Credential = $Credential
        $ip = $null
        if ($Server.Contains('.') -and -not [System.Net.IPAddress]::TryParse($Server, [ref]$ip)) { $p.Authentication = 'Kerberos' }
    }
    return $p
}

function Get-AkAdDefaults {
    <#
    .SYNOPSIS
        Builds a $PSDefaultParameterValues table that points every *-AD* cmdlet at settings.adServer,
        signed in with -Credential.
    .DESCRIPTION
        Lets AdminKit run on a computer that is NOT the domain controller (for example the Hyper-V host):
        set "adServer" in settings.json, then pass -Credential. With adServer empty and no credential the
        table is returned unchanged, so a run on the domain controller behaves exactly as before.
        Use it as:  $PSDefaultParameterValues = Get-AkAdDefaults -Settings $s -Credential $c -Current $PSDefaultParameterValues
        Functions called from there on (in this module) inherit the local value.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Settings,
        [Parameter()] [pscredential]$Credential,
        [Parameter()] [System.Collections.IDictionary]$Current
    )

    $d = @{}
    if ($Current) { foreach ($k in $Current.Keys) { $d[$k] = $Current[$k] } }

    $server = Resolve-AkAdServer -Server ([string]$Settings.adServer) -Domain ([string]$Settings.domain)
    if ($server) { $d['*-AD*:Server'] = $server }
    if ($Credential) { $d['*-AD*:Credential'] = $Credential }
    return $d
}

function Test-AkAdReady {
    <#
    .SYNOPSIS
        Before an Execute run: fails early, with a clear message, if Active Directory cannot be used from here.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [PSCustomObject]$Settings
    )

    if (-not (Get-Command -Name 'Get-ADDomain' -ErrorAction SilentlyContinue)) {
        throw ('The ActiveDirectory PowerShell module is not installed on this computer, so no changes were made. ' +
               'On Windows 10/11 run this once in PowerShell as Administrator: ' +
               'Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0')
    }

    $where = if ([string]::IsNullOrWhiteSpace([string]$Settings.adServer)) { 'the domain' } else { "AD server '$($Settings.adServer)'" }
    try {
        $null = Get-ADDomain -ErrorAction Stop
    }
    catch {
        $hint = if ([string]::IsNullOrWhiteSpace([string]$Settings.adServer)) {
            'This computer is not on the domain: set "adServer" in config\settings.json and sign in with a domain account.'
        } else {
            'Check the name resolves (hosts file), TCP 9389 is allowed in the server firewall, and the account and password are right.'
        }
        throw "Cannot connect to ${where}, so no changes were made: $($_.Exception.Message.TrimEnd('.')). $hint"
    }
}

function Connect-AkShare {
    <#
    .SYNOPSIS
        Opens a network share (e.g. the homeRoot) with explicit credentials, so files can be created there
        from a computer that is not on the domain. Returns the PSDrive name to remove afterwards.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Root,
        [Parameter(Mandatory)] [pscredential]$Credential
    )

    $name = 'AkShare' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    try {
        $null = New-PSDrive -Name $name -PSProvider FileSystem -Root $Root -Credential $Credential -Scope Global -ErrorAction Stop
    }
    catch {
        throw "Cannot open the share '$Root' with the signed-in account, so no changes were made: $($_.Exception.Message.TrimEnd('.')). Check TCP 445 is allowed in the server firewall."
    }
    return $name
}
