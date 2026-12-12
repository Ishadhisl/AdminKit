<#
.SYNOPSIS
    Starts the AdminKit Web UI (Backend + Frontend). Everything except the page itself requires signing in.
.DESCRIPTION
    Sign-in uses Windows accounts: Active Directory on a domain-joined server, local accounts otherwise.
    The account must also be in -AllowedGroup (default: Domain Admins on a domain, Administrators otherwise).
    Without -AllowRemote the server only answers http://localhost. With -AllowRemote it listens on every
    network address of this machine (run PowerShell as Administrator, and open the port in Windows Firewall).
    Traffic is plain HTTP: only use -AllowRemote on a private lab network.
.EXAMPLE
    .\web\Start-AkWebServer.ps1
.EXAMPLE
    .\web\Start-AkWebServer.ps1 -AllowRemote -Port 8080
#>
[CmdletBinding()]
param(
    [Parameter()] [int]$Port = 8080,
    [Parameter()] [switch]$AllowRemote,
    [Parameter()] [string]$AllowedGroup,
    # For automated tests only: replaces the Windows account check. Returns @{ Ok; User; Reason }.
    [Parameter(DontShow)] [scriptblock]$CredentialValidator
)

$repoRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $repoRoot 'src\AdminKit.psd1') -Force

# Disable Windows Console QuickEdit Mode so accidental clicks never pause the server
try {
    $kernel32 = Add-Type -MemberDefinition @'
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr GetStdHandle(int nStdHandle);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@ -Name 'ConsoleHelper' -Namespace 'AdminKit' -PassThru -ErrorAction SilentlyContinue
    if ($kernel32) {
        $handle = $kernel32::GetStdHandle(-10)
        $mode = 0
        if ($kernel32::GetConsoleMode($handle, [ref]$mode)) {
            $null = $kernel32::SetConsoleMode($handle, ($mode -band (-bnot 0x0040)))
        }
    }
} catch {}

$webRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$allowedExtensions = @{
    '.html'  = 'text/html; charset=utf-8'
    '.css'   = 'text/css; charset=utf-8'
    '.js'    = 'application/javascript; charset=utf-8'
    '.json'  = 'application/json; charset=utf-8'
    '.woff2' = 'font/woff2'
    '.svg'   = 'image/svg+xml'
    '.png'   = 'image/png'
    '.ico'   = 'image/x-icon'
}

# ---- sign-in state -------------------------------------------------------------------------
$sessions        = @{}   # token -> @{ User; Created; LastSeen }
$failedSignIns   = @{}   # remote IP -> @{ Count; LockedUntil }
$idleMinutes     = 30
$maxSessionHours = 8
$maxFailures     = 5
$lockMinutes     = 5
$akSettings      = (Import-AkConfig 3>$null).Settings
$signInLog       = Join-Path $akSettings.logFolder 'web-signins.csv'
# settings.adServer set = this computer is not the domain controller: sign-in is checked against that server,
# and every run uses the signed-in account (kept in memory only, for the life of the session).
$adServer        = [string]$akSettings.adServer
if (-not $CredentialValidator) {
    $CredentialValidator = { param($u, $p) Test-AkWebCredential -UserName $u -Password $p -AllowedGroup $AllowedGroup -Server $adServer -Domain $akSettings.domain }
}

function Send-AkJson {
    param($Response, $Object, [int]$Status = 200)
    $Response.StatusCode = $Status
    $buf = [System.Text.Encoding]::UTF8.GetBytes(($Object | ConvertTo-Json -Depth 6))
    $Response.ContentType = 'application/json; charset=utf-8'
    $Response.OutputStream.Write($buf, 0, $buf.Length)
}

function Read-AkBody {
    param($Request)
    $reader = New-Object System.IO.StreamReader($Request.InputStream, [System.Text.Encoding]::UTF8)
    $text = $reader.ReadToEnd()
    if ([string]::IsNullOrWhiteSpace($text)) { return [PSCustomObject]@{} }
    return $text | ConvertFrom-Json
}

function Get-AkSession {
    param($Request)
    $cookie = $Request.Cookies['ak_session']
    if (-not $cookie -or -not $sessions.ContainsKey($cookie.Value)) { return $null }
    $s = $sessions[$cookie.Value]
    $now = Get-Date
    if ($now - $s.LastSeen -gt [TimeSpan]::FromMinutes($idleMinutes) -or $now - $s.Created -gt [TimeSpan]::FromHours($maxSessionHours)) {
        $sessions.Remove($cookie.Value)
        return $null
    }
    $s.LastSeen = $now
    return $s
}

function New-AkSessionToken {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes); $rng.Dispose()
    return -join ($bytes | ForEach-Object { $_.ToString('x2') })
}

# ---- listener ------------------------------------------------------------------------------
$listener = New-Object System.Net.HttpListener
$prefix = if ($AllowRemote) { "http://+:$Port/" } else { "http://localhost:$Port/" }
$listener.Prefixes.Add($prefix)
try { $listener.Start() }
catch {
    if ($AllowRemote) { Write-Host "Could not listen on $prefix. Run PowerShell as Administrator (and check the port is free)." -ForegroundColor Red }
    throw
}

if ($AllowRemote) {
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object { $_.IPAddress })
    Write-Host "AdminKit Web UI is listening on port $Port for other computers too. Open one of:" -ForegroundColor Cyan
    foreach ($ip in $ips) { Write-Host "   http://${ip}:$Port/" -ForegroundColor Cyan }
    Write-Host "Plain HTTP: use this on a private lab network only. (Press Ctrl+C to stop)" -ForegroundColor Yellow
}
else {
    Write-Host "AdminKit Web UI running at $prefix (Press Ctrl+C to stop)" -ForegroundColor Cyan
}
if ($adServer) { Write-Host "Active Directory: $(if ($adServer.Contains('.')) { $adServer } else { "$adServer.$($akSettings.domain)" }) (sign in with a domain account, e.g. $($akSettings.domain.Split('.')[0].ToUpper())\Administrator)" -ForegroundColor Cyan }
else           { Write-Host 'Active Directory: this computer (set "adServer" in config\settings.json to manage a domain from another PC)' -ForegroundColor DarkGray }

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $req = $context.Request
        $res = $context.Response
        $path = $req.Url.AbsolutePath
        $remoteIp = "$($req.RemoteEndPoint.Address)"
        $res.AddHeader('X-Content-Type-Options', 'nosniff')
        $res.AddHeader('X-Frame-Options', 'DENY')

        try {
            # Every POST must carry this header. Browsers cannot add it to cross-site requests without a CORS
            # preflight (which this server never approves), so another website cannot drive AdminKit for you.
            if ($req.HttpMethod -eq 'POST' -and $req.Headers['X-AdminKit'] -ne '1') {
                Send-AkJson $res @{ error = 'Missing X-AdminKit header.' } 403
            }
            elseif ($path -eq '/api/login' -and $req.HttpMethod -eq 'POST') {
                $f = $failedSignIns[$remoteIp]
                if ($f -and $f.LockedUntil -and (Get-Date) -lt $f.LockedUntil) {
                    $wait = [math]::Ceiling(($f.LockedUntil - (Get-Date)).TotalMinutes)
                    Send-AkJson $res @{ error = "Too many failed sign-ins. Try again in $wait minute(s)." } 429
                }
                else {
                    $body = Read-AkBody $req
                    $check = & $CredentialValidator ([string]$body.username) ([string]$body.password)
                    if ($check -and $check.Ok) {
                        $failedSignIns.Remove($remoteIp)
                        $token = New-AkSessionToken
                        $sessions[$token] = @{ User = $check.User; Credential = $check.Credential; Created = Get-Date; LastSeen = Get-Date }
                        $res.AppendHeader('Set-Cookie', "ak_session=$token; Path=/; HttpOnly; SameSite=Strict")
                        Write-AkLog -LogPath $signInLog -RunId 'web' -Action 'SignIn' -Target $check.User -Step 'Login' -Result 'Success' -Details "from $remoteIp"
                        Send-AkJson $res @{ user = $check.User }
                    }
                    else {
                        if (-not $f) { $f = @{ Count = 0; LockedUntil = $null }; $failedSignIns[$remoteIp] = $f }
                        $f.Count++
                        if ($f.Count -ge $maxFailures) { $f.LockedUntil = (Get-Date).AddMinutes($lockMinutes); $f.Count = 0 }
                        $reason = if ($check) { $check.Reason } else { 'No result from the credential check.' }
                        Write-AkLog -LogPath $signInLog -RunId 'web' -Action 'SignIn' -Target ([string]$body.username) -Step 'Login' -Result 'Failed' -Details "from ${remoteIp}: $reason"
                        # Same message for every account failure, so the page never reveals whether the password was right.
                        # Set-up problems (RSAT missing, AD server unreachable) are shown, so they can be fixed.
                        $msg = 'Sign-in failed. Check the username and password, and that the account is allowed to use AdminKit.'
                        if ($reason -and $reason -notmatch '^(Wrong username|Account |Username and password)') { $msg = "Sign-in failed: $reason" }
                        Send-AkJson $res @{ error = $msg } 401
                    }
                }
            }
            elseif ($path -eq '/api/logout' -and $req.HttpMethod -eq 'POST') {
                $cookie = $req.Cookies['ak_session']
                if ($cookie) { $sessions.Remove($cookie.Value) }
                $res.AppendHeader('Set-Cookie', 'ak_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0')
                Send-AkJson $res @{ ok = $true }
            }
            elseif ($path.StartsWith('/api/')) {
                $session = Get-AkSession $req
                if (-not $session) {
                    Send-AkJson $res @{ error = 'Please sign in.' } 401
                }
                elseif ($path -eq '/api/me' -and $req.HttpMethod -eq 'GET') {
                    Send-AkJson $res @{ user = $session.User }
                }
                elseif ($path -eq '/api/config' -and $req.HttpMethod -eq 'GET') {
                    Send-AkJson $res (Import-AkConfig)
                }
                elseif ($path -eq '/api/people/run' -and $req.HttpMethod -eq 'POST') {
                    $body = Read-AkBody $req
                    $tmpCsv = Join-Path $env:TEMP "adminkit-web-$([guid]::NewGuid().ToString('N')).csv"
                    $body.csvContent | Set-Content -Path $tmpCsv -Encoding UTF8
                    $env:ADMINKIT_RUNBY = "$($session.User) (web)"
                    $runArgs = @{ CsvPath = $tmpCsv; Execute = [bool]$body.execute }
                    if ($session.Credential) { $runArgs.Credential = $session.Credential }
                    try {
                        Send-AkJson $res (Invoke-AkPeopleRun @runArgs)
                    }
                    finally {
                        Remove-Item Env:\ADMINKIT_RUNBY -ErrorAction SilentlyContinue
                        Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
                    }
                }
                elseif ($path -eq '/api/health/run' -and $req.HttpMethod -eq 'POST') {
                    $runArgs = @{}
                    if ($session.Credential) { $runArgs.Credential = $session.Credential }
                    Send-AkJson $res (Invoke-AkHealthRun @runArgs)
                }
                else {
                    Send-AkJson $res @{ error = 'Not found.' } 404
                }
            }
            elseif ($req.HttpMethod -eq 'GET') {
                $relPath = if ($path -eq '/') { 'index.html' } else { $path.TrimStart('/') }
                if ($relPath.Contains('..')) {
                    $res.StatusCode = 404
                }
                else {
                    $fullPath = [System.IO.Path]::GetFullPath((Join-Path $webRoot $relPath))
                    $ext = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
                    if ($fullPath.StartsWith($webRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
                        $allowedExtensions.ContainsKey($ext) -and
                        (Test-Path -Path $fullPath -PathType Leaf)) {
                        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
                        $res.ContentType = $allowedExtensions[$ext]
                        $res.OutputStream.Write($bytes, 0, $bytes.Length)
                    }
                    else {
                        $res.StatusCode = 404
                    }
                }
            }
            else {
                $res.StatusCode = 404
            }
        }
        catch {
            try { Send-AkJson $res @{ error = $_.Exception.Message } 500 } catch {}
        }
        finally {
            $res.Close()
        }
    }
}
finally {
    $listener.Stop()
}
