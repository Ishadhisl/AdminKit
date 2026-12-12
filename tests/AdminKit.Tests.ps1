$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $here
Import-Module (Join-Path $repoRoot 'src\AdminKit.psd1') -Force

# Tests never read the repo's real config\*.json (that may point at a live domain): only the examples.
$exampleCfg = Join-Path ([System.IO.Path]::GetTempPath()) "adminkit-example-cfg-$PID"
New-Item -ItemType Directory -Path $exampleCfg -Force | Out-Null
Copy-Item (Join-Path $repoRoot 'config\*.example.json') $exampleCfg -Force

Describe 'AdminKit Core Helpers' {
    It 'Generates first.last username and handles collisions' {
        $u1 = New-AkUsername -FirstName 'Nimal' -LastName 'Perera' -ExistingUsernames @()
        $u1 | Should Be 'nimal.perera'

        $u2 = New-AkUsername -FirstName 'Nimal' -LastName 'Perera' -ExistingUsernames @('nimal.perera')
        $u2 | Should Be 'nimal.perera2'
    }

    It 'Generates cryptographically secure passwords of at least 16 chars' {
        $pwd1 = New-AkPassword -Length 16
        $pwd1.Length | Should Be 16
        $pwd2 = New-AkPassword -Length 20
        $pwd2.Length | Should Be 20
        ($pwd1 -ne $pwd2) | Should Be $true
    }

    It 'Loads example config files' {
        $cfg = Import-AkConfig -ConfigPath $exampleCfg
        $cfg.Settings.domain | Should Be 'lab.local'
        $cfg.Departments.Sales.ou | Should Match 'OU=Sales'
    }

    It 'Validates sample CSV input' {
        $cfg = Import-AkConfig -ConfigPath $exampleCfg
        $res = Test-AkInput -CsvPath (Join-Path $repoRoot 'samples\joiners.sample.csv') -Departments $cfg.Departments
        $res.TotalRows | Should Be 3
        $res.ValidRows.Count | Should Be 3
        $res.InvalidRows.Count | Should Be 0
    }

    It 'Handles a Join row with an empty Username in DryRun mode' {
        $tmpCsv = Join-Path $env:TEMP "adminkit-join-empty-user.csv"
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Kasun,Silva,,Sales,Sales Rep,nimal.perera,2026-01-15" | Set-Content -Path $tmpCsv -Encoding UTF8
        try {
            # New-AkTestConfig is defined further down; for this test the examples are enough, but logs must not
            # land in the repo's logs\ folder, so point logFolder at TestDrive.
            $cfgDir = Join-Path $TestDrive 'join-empty-cfg'
            New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
            Copy-Item (Join-Path $exampleCfg 'departments.example.json') (Join-Path $cfgDir 'departments.json')
            Copy-Item (Join-Path $exampleCfg 'health.example.json') (Join-Path $cfgDir 'health.json')
            $s = Get-Content (Join-Path $exampleCfg 'settings.example.json') -Raw | ConvertFrom-Json
            $s.logFolder = Join-Path $TestDrive 'join-empty-logs'
            $s | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $cfgDir 'settings.json') -Encoding UTF8
            $res = Invoke-AkPeopleRun -CsvPath $tmpCsv -ConfigPath $cfgDir
            $res.Mode | Should Be 'DryRun'
            $res.Succeeded | Should Be 1
            $res.Failed | Should Be 0
        }
        finally {
            Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
        }
    }
}

# ---------------------------------------------------------------------------------------------
# Helpers for the People Engine tests below. Everything is written to $TestDrive, so no run here
# touches the repo's logs\ folder, and no real Active Directory is needed.
# ---------------------------------------------------------------------------------------------
function New-AkTestConfig {
    param(
        [Parameter(Mandatory)] [string]$Root,
        [string]$Domain = 'lab.local',
        [string]$AdServer = '',
        [switch]$NoArchiveFolder
    )
    $cfgDir = Join-Path $Root 'cfg'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    Copy-Item (Join-Path $repoRoot 'config\departments.example.json') (Join-Path $cfgDir 'departments.json')
    Copy-Item (Join-Path $repoRoot 'config\health.example.json') (Join-Path $cfgDir 'health.json')
    $s = Get-Content (Join-Path $repoRoot 'config\settings.example.json') -Raw | ConvertFrom-Json
    $s.domain = $Domain
    $s.adServer = $AdServer
    $s.homeRoot = Join-Path $Root 'home'
    $s.logFolder = Join-Path $Root 'logs'
    $s.welcomeFolder = Join-Path $Root 'welcome'
    $s.archiveRoot = Join-Path $Root 'archive'
    New-Item -ItemType Directory -Path $s.homeRoot -Force | Out-Null
    if (-not $NoArchiveFolder) { New-Item -ItemType Directory -Path $s.archiveRoot -Force | Out-Null }
    $s | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $cfgDir 'settings.json') -Encoding UTF8
    return $cfgDir
}

function Set-AkAdStub {
    # GroupAdd = @{ 'GG-Sales' = 'already'; 'GG-IT' = 'denied' } controls what Add-ADGroupMember does per group.
    param([hashtable]$GroupAdd = @{})
    $global:AkStubGroupAdd = $GroupAdd
    $global:AkStubCalls = New-Object System.Collections.ArrayList
    # Every stubbed AD call that can be pointed at a server records "<cmdlet>|<Server>|<Credential user>" here.
    $global:AkStubTargets = New-Object System.Collections.ArrayList
    $global:AkStubDomainFail = $false
    $global:AkStubCnTaken = @()    # e.g. '(cn=Nimal Perera)': that CN already exists in the OU
    $global:AkStubSams = @()       # usernames that already exist, returned to the first.last* lookup
    $global:AkStubNewName = $null  # the -Name (CN) New-ADUser was called with
    $global:AkStubDisabled = @()   # usernames that are disabled but NOT in the Disabled OU
    $global:AkStubLeft = @()       # usernames that are disabled AND in the Disabled OU (a finished Leave)
    $global:AkStubMemberOf = @('CN=GG-Sales,OU=Staff,DC=x')   # group DNs every stubbed user is a member of
    $global:AkStubMissing = @()    # usernames Get-ADUser -Identity cannot find
    $global:AkStubRemoved = New-Object System.Collections.ArrayList   # groups Remove-ADGroupMember was called for
    $global:AkStubManager = $null  # the -Manager New-ADUser / Set-ADUser got
    $global:AkStubNoSid = $false   # $true: users come back without a SID, so a made-up domain name cannot be resolved
    function global:Get-ADDomain {
        [CmdletBinding()] param($Server, $Credential)
        $null = $global:AkStubTargets.Add("Get-ADDomain|$Server|$($Credential.UserName)")
        if ($global:AkStubDomainFail) { throw 'Unable to contact the server.' }
        [pscustomobject]@{ NetBIOSName = 'LAB' }
    }
    function global:Get-ADUser {
        [CmdletBinding()] param($Identity, $Filter, $LDAPFilter, $SearchScope, $Properties, $SearchBase, $Server, $Credential)
        $null = $global:AkStubTargets.Add("Get-ADUser|$Server|$($Credential.UserName)")
        if ($LDAPFilter -and $LDAPFilter -like '(cn=*' -and $global:AkStubCnTaken -contains $LDAPFilter) { return [pscustomobject]@{ SamAccountName = 'someone.else' } }
        if ($LDAPFilter -and $LDAPFilter -like '(sAMAccountName=*') { return $global:AkStubSams | ForEach-Object { [pscustomobject]@{ SamAccountName = $_ } } }
        if ($Identity -and $global:AkStubMissing -contains $Identity) { throw "Cannot find an object with identity: '$Identity'." }
        if ($Identity) {
            $enabled = $global:AkStubDisabled -notcontains $Identity -and $global:AkStubLeft -notcontains $Identity
            $dn = if ($global:AkStubLeft -contains $Identity) { "CN=$Identity,OU=Disabled-Users,DC=lab,DC=local" } else { "CN=$Identity,OU=Sales,OU=Staff,DC=x" }
            [pscustomobject]@{ Enabled = $enabled; MemberOf = $global:AkStubMemberOf; DistinguishedName = $dn; Title = 't'; Manager = ''; SamAccountName = $Identity; SID = $(if ($global:AkStubNoSid) { $null } else { [System.Security.Principal.WindowsIdentity]::GetCurrent().User }) }
        }
    }
    function global:New-ADUser { [CmdletBinding()] param($SamAccountName, $UserPrincipalName, $Name, $GivenName, $Surname, $Title, $Department, $Path, $AccountPassword, $Enabled, $ChangePasswordAtLogon, $DisplayName, $Manager, $Server, $Credential) $null = $global:AkStubCalls.Add('New-ADUser'); $global:AkStubNewName = $Name; $global:AkStubManager = $Manager; $null = $global:AkStubTargets.Add("New-ADUser|$Server|$($Credential.UserName)") }
    function global:Add-ADGroupMember {
        [CmdletBinding()] param($Identity, $Members, $Server, $Credential)
        $null = $global:AkStubTargets.Add("Add-ADGroupMember|$Server|$($Credential.UserName)")
        $mode = $global:AkStubGroupAdd[$Identity]
        if ($mode -eq 'already') { throw 'The specified account name is already a member of the group' }
        if ($mode -eq 'denied') { throw 'Insufficient access rights to perform the operation' }
    }
    function global:Move-ADObject { [CmdletBinding()] param($Identity, $TargetPath) $null = $global:AkStubCalls.Add('Move-ADObject') }
    function global:Set-ADUser { [CmdletBinding()] param($Identity, $Department, $Title, $Description, $Manager) $null = $global:AkStubCalls.Add('Set-ADUser'); if ($Manager) { $global:AkStubManager = $Manager } }
    function global:Set-ADAccountPassword { [CmdletBinding()] param($Identity, $NewPassword, [switch]$Reset) $null = $global:AkStubCalls.Add('Set-ADAccountPassword') }
    function global:Disable-ADAccount { [CmdletBinding()] param($Identity) $null = $global:AkStubCalls.Add('Disable-ADAccount') }
    function global:Remove-ADGroupMember { [CmdletBinding()] param($Identity, $Members, $Confirm) $null = $global:AkStubCalls.Add('Remove-ADGroupMember'); $null = $global:AkStubRemoved.Add("$Identity") }
}

function Remove-AkAdStub {
    foreach ($n in 'Get-ADDomain', 'Get-ADUser', 'New-ADUser', 'Add-ADGroupMember', 'Move-ADObject', 'Set-ADUser', 'Set-ADAccountPassword', 'Disable-ADAccount', 'Remove-ADGroupMember') {
        Remove-Item "function:\$n" -ErrorAction SilentlyContinue
    }
    Remove-Variable -Name AkStubGroupAdd -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name AkStubCalls -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name AkStubTargets -Scope Global -ErrorAction SilentlyContinue
    Remove-Variable -Name AkStubDomainFail -Scope Global -ErrorAction SilentlyContinue
    foreach ($v in 'AkStubCnTaken', 'AkStubSams', 'AkStubNewName', 'AkStubDisabled', 'AkStubLeft', 'AkStubMemberOf', 'AkStubMissing', 'AkStubRemoved', 'AkStubManager', 'AkStubNoSid') { Remove-Variable -Name $v -Scope Global -ErrorAction SilentlyContinue }
}

Describe 'People Engine run (dry-run and logging)' {
    It 'Dry-runs every action type in the sample CSV, including Leave' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'dryrun')
        $res = Invoke-AkPeopleRun -CsvPath (Join-Path $repoRoot 'samples\joiners.sample.csv') -ConfigPath $cfg
        $res.Succeeded | Should Be 3
        $res.Failed | Should Be 0
        @($res.Actions | Where-Object { $_.Action -eq 'Leave' -and $_.Result -eq 'DryRun' }).Count | Should Be 1
    }

    It 'Labels failed validation rows with the person and the CSV row number' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'labels')
        $csv = Join-Path $TestDrive 'bad.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Bad,Dept,,Marketing,Exec,boss,2026-01-15',
          'Leave,,,,,,,2026-02-10',
          'Move,,,nimal.perera,Nowhere,x,y,2026-02-10') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $res.Failed | Should Be 3
        $failed = @($res.Actions | Where-Object { $_.Result -eq 'Failed' })
        ($failed | Where-Object { $_.Target -eq 'Bad Dept' }).Details | Should Match '^Row 2: .*Marketing'
        ($failed | Where-Object { $_.Target -eq '(unnamed)' }).Details | Should Match '^Row 3: Missing Username'
        ($failed | Where-Object { $_.Target -eq 'nimal.perera' }).Details | Should Match '^Row 4: '
    }

    It 'Counts the rows of a one-row CSV (TotalRows must not be empty)' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'count')
        $csv = Join-Path $TestDrive 'count.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Kasun,Silva,,Sales,Sales Rep,nimal.perera,2026-01-15') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $res.TotalRows | Should Be 1
    }

    It 'Gives two runs started in the same second their own log folder' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'twice')
        $csv = Join-Path $TestDrive 'twice.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Kasun,Silva,,Sales,Sales Rep,nimal.perera,2026-01-15') | Set-Content $csv -Encoding UTF8
        $one = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $two = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $two.RunId | Should Not Be $one.RunId
        @($two.Actions).Count | Should Be 1
    }

    It 'Returns Actions as a JSON array even when only one row is logged' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'single')
        $csv = Join-Path $TestDrive 'one.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Kasun,Silva,,Sales,Sales Rep,nimal.perera,2026-01-15') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        ($res.Actions -is [array]) | Should Be $true
        $roundTrip = $res | ConvertTo-Json -Depth 5 | ConvertFrom-Json
        ($roundTrip.Actions -is [array]) | Should Be $true
    }

    It 'HTML-encodes CSV content in summary.html' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'xss')
        $csv = Join-Path $TestDrive 'xss.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Evil,Row,,<script>alert(1)</script>,Exec,boss,2026-01-15') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $html = Get-Content $res.SummaryPath -Raw
        $html | Should Not Match '<script>alert'
        $html | Should Match '&lt;script&gt;alert'
    }
}

Describe 'Home folder creation' {
    It 'Rolls the folder back when permissions cannot be applied' {
        $root = Join-Path $TestDrive 'homes'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        { New-AkHomeFolder -Username 'nobody.test' -HomeRoot $root -Domain 'NO-SUCH-DOMAIN-XYZ' -Confirm:$false } | Should Throw
        (Test-Path (Join-Path $root 'nobody.test')) | Should Be $false
    }

    It 'Grants the user by SID, so it works on a computer that cannot resolve domain names' {
        $root = Join-Path $TestDrive 'homes-sid'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        # The domain name does not exist: only the SID can make this succeed.
        $res = New-AkHomeFolder -Username 'sid.test' -HomeRoot $root -Domain 'NO-SUCH-DOMAIN-XYZ' -UserSid $sid -Confirm:$false
        $res.Status | Should Be 'Created'
        $acl = (Get-Item (Join-Path $root 'sid.test')).GetAccessControl('Access')
        $acl.AreAccessRulesProtected | Should Be $true
        $sids = @($acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value })
        ($sids -contains $sid.Value) | Should Be $true
        ($sids -contains 'S-1-5-32-544') | Should Be $true
    }
}

Describe 'Joining a second person with the same name' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    It 'Picks the next free username with one AD lookup, and gives the account a unique object name' {
        $global:AkStubSams = @('nimal.perera', 'Nimal.Perera2', 'nimal.perera3')
        $global:AkStubCnTaken = @('(cn=Nimal Perera)')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'dup')
        $csv = Join-Path $TestDrive 'dup.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Nimal,Perera,,Sales,Rep,boss,2026-01-15" | Set-Content $csv
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $global:AkStubNewName | Should Be 'Nimal Perera (nimal.perera4)'
        @($res.Actions | Where-Object { $_.Step -eq 'CreateUser' -and $_.Target -eq 'nimal.perera4' -and $_.Result -eq 'Success' }).Count | Should Be 1
        # first.last* lookup + manager + already-exists check + CN check + SID lookup: no per-candidate queries
        @($global:AkStubTargets -like 'Get-ADUser|*').Count | Should Be 5
    }

    It 'Keeps the plain name when it is free in the OU' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'dup2')
        $csv = Join-Path $TestDrive 'dup2.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Kasun,Silva,,Sales,Rep,boss,2026-01-15" | Set-Content $csv
        $null = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $global:AkStubNewName | Should Be 'Kasun Silva'
    }
}

Describe 'People who have left' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    It 'Move refuses a disabled account and changes nothing' {
        $global:AkStubDisabled = @('gone.user')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'left1')
        $csv = Join-Path $TestDrive 'left1.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nMove,,,gone.user,Finance,Analyst,boss,2026-01-20" | Set-Content $csv
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Failed | Should Be 1
        ($global:AkStubCalls -contains 'Move-ADObject') | Should Be $false
        ($global:AkStubCalls -contains 'Set-ADUser') | Should Be $false
        @($res.Actions | Where-Object { $_.Step -eq 'LeaverCheck' -and $_.Details -match 'disabled' }).Count | Should Be 1
    }

    It 'Move refuses an account in the Disabled OU, already in the dry-run' {
        $global:AkStubLeft = @('gone.user')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'left2')
        $csv = Join-Path $TestDrive 'left2.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nMove,,,gone.user,Finance,Analyst,boss,2026-01-20" | Set-Content $csv
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg
        $res.Mode | Should Be 'DryRun'
        $res.Failed | Should Be 1
        $global:AkStubCalls.Count | Should Be 0
    }

    It 'Leave finishes a disabled account that is outside the Disabled OU' {
        $global:AkStubDisabled = @('half.left')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'left3')
        $csv = Join-Path $TestDrive 'left3.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nLeave,,,half.left,,,,2026-02-10" | Set-Content $csv
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Failed | Should Be 0
        ($global:AkStubCalls -contains 'Move-ADObject') | Should Be $true
    }

    It 'Leave skips an account that already finished leaving' {
        $global:AkStubLeft = @('done.left')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'left4')
        $csv = Join-Path $TestDrive 'left4.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nLeave,,,done.left,,,,2026-02-10" | Set-Content $csv
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $global:AkStubCalls.Count | Should Be 0
        @($res.Actions | Where-Object { $_.Result -eq 'Skipped' }).Count | Should Be 1
    }
}

Describe 'Running from another computer (settings.adServer + -Credential)' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    It 'Completes a short adServer name with the domain (Kerberos needs the full name)' {
        $m = Get-Module AdminKit
        & $m { Resolve-AkAdServer -Server 'SVR1DC' -Domain 'nextgencampus.com' } | Should Be 'SVR1DC.nextgencampus.com'
        & $m { Resolve-AkAdServer -Server 'dc1.lab.local' -Domain 'other.com' } | Should Be 'dc1.lab.local'
        & $m { Resolve-AkAdServer -Server '192.168.77.10' -Domain 'nextgencampus.com' } | Should Be '192.168.77.10'
        & $m { Resolve-AkAdServer -Server '' -Domain 'nextgencampus.com' } | Should Be ''
    }

    It 'Sends every AD call to adServer with the signed-in account' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'remote1') -AdServer 'DC-TEST'
        $csv = Join-Path $TestDrive 'remote1.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Rem,Ote,rem.ote,Sales,Rep,boss,2026-01-15" | Set-Content $csv
        $cred = New-Object System.Management.Automation.PSCredential('LAB\tester', (ConvertTo-SecureString 'not-a-real-password' -AsPlainText -Force))
        $null = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute -Credential $cred
        $global:AkStubTargets.Count | Should BeGreaterThan 3
        @($global:AkStubTargets | Where-Object { $_ -notlike '*|DC-TEST.lab.local|LAB\tester' }).Count | Should Be 0
        ($global:AkStubTargets -like 'Get-ADDomain|*').Count | Should Be 1
        ($global:AkStubTargets -like 'New-ADUser|*').Count | Should Be 1
    }

    It 'Leaves AD calls untouched when adServer is empty (running on the domain controller)' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'remote2')
        $csv = Join-Path $TestDrive 'remote2.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Loc,Al,loc.al,Sales,Rep,boss,2026-01-15" | Set-Content $csv
        $null = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        @($global:AkStubTargets | Where-Object { $_ -ne ($_.Split('|')[0] + '||') }).Count | Should Be 0
    }

    It 'Stops before any change, with a clear message, when the AD server cannot be reached' {
        $global:AkStubDomainFail = $true
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'remote3') -AdServer 'DC-DOWN'
        $csv = Join-Path $TestDrive 'remote3.csv'
        "Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate`nJoin,Do,Wn,do.wn,Sales,Rep,boss,2026-01-15" | Set-Content $csv
        $err = $null
        try { Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute } catch { $err = $_.Exception.Message }
        $err | Should Match "Cannot connect to AD server 'DC-DOWN'"
        $global:AkStubCalls.Count | Should Be 0
    }
}

Describe 'People Engine -Execute path (Active Directory cmdlets stubbed)' {
    AfterEach { Remove-AkAdStub }

    It 'Runs a Leave row end to end and saves the undo file even when Leave is the first row' {
        Set-AkAdStub
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'leave')
        $csv = Join-Path $TestDrive 'leave.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Leave,,,nimal.perera,,,,2026-02-10') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Succeeded | Should Be 1
        $res.Failed | Should Be 0
        @($res.Actions | Where-Object { $_.Step -eq 'DisableAndMove' -and $_.Result -eq 'Success' }).Count | Should Be 1
        @(Get-ChildItem (Join-Path $TestDrive 'leave\logs') -Recurse -Filter 'undo-nimal.perera.json').Count | Should Be 1
    }

    It 'Refuses protected accounts in Execute mode without touching Active Directory' {
        Set-AkAdStub
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'protected')
        $csv = Join-Path $TestDrive 'protected.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Leave,,,administrator,,,,2026-02-10',
          'Move,,,krbtgt,Sales,x,y,2026-02-10') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Succeeded | Should Be 0
        $res.Failed | Should Be 2
        @($res.Actions | Where-Object { $_.Step -eq 'ProtectedCheck' }).Count | Should Be 2
        # nothing destructive may have been called for either protected account
        $global:AkStubCalls.Count | Should Be 0
    }

    It 'Join logs every step honestly, keeps going after a failure, and fails the row at the end' {
        Set-AkAdStub -GroupAdd @{ 'GG-Sales' = 'already'; 'GG-VPN-Users' = 'denied' }
        $global:AkStubNoSid = $true
        # An unresolvable domain makes the home-folder ACL step fail, like a mistyped domain would.
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'join') -Domain 'NO-SUCH-DOMAIN-XYZ'
        $csv = Join-Path $TestDrive 'join.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Join,Nimal,Perera,,Sales,Sales Executive,kamal.silva,2026-01-15') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Failed | Should Be 1
        $step = @{}
        foreach ($a in $res.Actions) { $step[$a.Step] = $a }
        $step['CreateUser'].Result | Should Be 'Success'
        $step['AddGroup:GG-Sales'].Result | Should Be 'Skipped'
        $step['AddGroup:GG-VPN-Users'].Result | Should Be 'Failed'
        $step['AddGroup:GG-VPN-Users'].Details | Should Match 'Insufficient'
        $step['HomeFolder'].Result | Should Be 'Failed'
        $step['M365License'].Result | Should Be 'Skipped'
        $step['Execute'].Result | Should Be 'Failed'
        $step['Execute'].Details | Should Match 'AddGroup:GG-VPN-Users, HomeFolder'
        # one consistent target name on every row, and no half-secured home folder left behind
        (@($res.Actions | Where-Object { $_.Target -cne 'nimal.perera' })).Count | Should Be 0
        (Test-Path (Join-Path $TestDrive 'join\home\nimal.perera')) | Should Be $false
    }

    It 'Move saves its undo file, and fails loudly when a group cannot be added' {
        Set-AkAdStub -GroupAdd @{ 'GG-Finance' = 'denied' }
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'move')
        $csv = Join-Path $TestDrive 'move.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate',
          'Move,,,nimal.perera,Finance,Finance Assistant,sunil.fernando,2026-01-20') | Set-Content $csv -Encoding UTF8
        $res = Invoke-AkPeopleRun -CsvPath $csv -ConfigPath $cfg -Execute
        $res.Failed | Should Be 1
        @($res.Actions | Where-Object { $_.Step -eq 'AddGroup:GG-Finance' -and $_.Result -eq 'Failed' }).Count | Should Be 1
        @(Get-ChildItem (Join-Path $TestDrive 'move\logs') -Recurse -Filter 'undo-nimal.perera.json').Count | Should Be 1
    }
}

Describe 'Health checks from a computer outside the domain' {
    It 'Reads the clock offset from real w32tm output (an array of lines)' {
        $m = Get-Module AdminKit
        $ok = @('Tracking SVR1DC.nextgencampus.com [192.168.77.10:123].', 'Collecting 1 samples.', 'The current time is 12/12/2026 11:07:37 AM.', '11:07:37, -02.5000313s')
        $off = & $m { param($o) ConvertFrom-AkW32tmOutput -Output $o } $ok
        [math]::Round($off, 2) | Should Be 2.5
        $bad = @('Tracking DC01 [10.0.0.1:123].', 'Collecting 1 samples.', '11:07:37, error: 0x800705B4')
        (& $m { param($o) ConvertFrom-AkW32tmOutput -Output $o } $bad) | Should Be $null
    }

    It 'Uses Kerberos for full server names (no TrustedHosts needed), the default otherwise' {
        $m = Get-Module AdminKit
        $cred = New-Object System.Management.Automation.PSCredential('LAB\tester', (ConvertTo-SecureString 'not-a-real-password' -AsPlainText -Force))
        (& $m { param($c) Get-AkRemoteAuth -Server 'svr1dc.lab.local' -Credential $c } $cred).Authentication | Should Be 'Kerberos'
        (& $m { param($c) Get-AkRemoteAuth -Server '192.168.77.10' -Credential $c } $cred).ContainsKey('Authentication') | Should Be $false
        (& $m { param($c) Get-AkRemoteAuth -Server 'svr1dc.lab.local' } $null).Count | Should Be 0
    }

    It 'Asks the target DC itself for replication failures (the cmdlet has no -Server)' {
        function global:Get-ADReplicationFailure { [CmdletBinding()] param($Target, $EnumeratingServer, $Credential) $global:AkReplArgs = "$Target|$EnumeratingServer"; @() }
        try {
            $r = Test-AkReplication -Server 'svr1dc.lab.local'
            $r.Status | Should Be 'Green'
            $global:AkReplArgs | Should Be 'svr1dc.lab.local|svr1dc.lab.local'
        }
        finally {
            Remove-Item function:\Get-ADReplicationFailure -ErrorAction SilentlyContinue
            Remove-Variable -Name AkReplArgs -Scope Global -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Event log check with -Credential (remote query)' {
    BeforeEach {
        # Stand-in for WinRM: run the script block here, on this computer's own logs.
        function global:Invoke-Command { [CmdletBinding()] param($ComputerName, $Credential, $Authentication, $ArgumentList, $ScriptBlock) & $ScriptBlock @ArgumentList }
        $script:cred = New-Object System.Management.Automation.PSCredential('LAB\tester', (ConvertTo-SecureString 'not-a-real-password' -AsPlainText -Force))
        $script:cfgEv = [pscustomobject]@{ hours = 87600; logs = @('System') }
    }
    AfterEach { Remove-Item function:\Invoke-Command -ErrorAction SilentlyContinue }

    It 'Counts events instead of reporting the server unreachable' {
        $r = Test-AkEventLog -Server 'svr1dc.lab.local' -EventLogConfig $script:cfgEv -Credential $script:cred
        $r.Value | Should Not Be 'unreachable'
        $r.Value | Should Match '^\d+ Crit / \d+ Err$'
    }

    It 'Names a log it cannot read and never shows Green for it' {
        $cfg = [pscustomobject]@{ hours = 1; logs = @('NoSuchLog-Xyz') }
        $r = Test-AkEventLog -Server 'svr1dc.lab.local' -EventLogConfig $cfg -Credential $script:cred
        $r.Status | Should Be 'Yellow'
        $r.Message | Should Match 'NoSuchLog-Xyz'
    }
}

Describe 'Replication check detail' {
    It 'Says which partner is failing and why' {
        function global:Get-ADReplicationFailure { [CmdletBinding()] param($Target, $EnumeratingServer) [pscustomobject]@{ Partner = 'CN=NTDS Settings,CN=SVRADC,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=x'; FailureCount = 12; FirstFailureTime = [datetime]'2026-12-01 08:00'; LastError = 1722 } }
        try {
            $r = Test-AkReplication -Server 'svr1dc.lab.local'
            $r.Status | Should Be 'Red'
            $r.Message | Should Match 'failed 12x since 2026-12-01'
            $r.Message | Should Match 'last error 1722'
        }
        finally { Remove-Item function:\Get-ADReplicationFailure -ErrorAction SilentlyContinue }
    }
}

Describe 'Move: old department groups' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    function Invoke-AkMoveRun { param($Name, $Csv)
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive $Name)
        $f = Join-Path $TestDrive "$Name.csv"
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', $Csv) | Set-Content $f
        Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute
    }

    It 'Removes the old department group and adds the new one' {
        $res = Invoke-AkMoveRun 'mv1' 'Move,,,sam.mover,Finance,Analyst,,2026-01-20'
        $res.Failed | Should Be 0
        @($global:AkStubRemoved) -contains 'CN=GG-Sales,OU=Staff,DC=x' | Should Be $true
        @($res.Actions | Where-Object { $_.Step -eq 'RemoveGroup:GG-Sales' -and $_.Result -eq 'Success' }).Count | Should Be 1
    }

    It 'Keeps groups the new department also gives, groups outside departments.json, and protected groups' {
        $global:AkStubMemberOf = @('CN=GG-Sales,OU=Staff,DC=x', 'CN=GG-VPN-Users,OU=Staff,DC=x', 'CN=Project-X,OU=Staff,DC=x', 'CN=Domain Admins,CN=Users,DC=x')
        $res = Invoke-AkMoveRun 'mv2' 'Move,,,sam.mover,IT,Engineer,,2026-01-20'
        $res.Failed | Should Be 0
        @($global:AkStubRemoved).Count | Should Be 1
        @($global:AkStubRemoved)[0] | Should Be 'CN=GG-Sales,OU=Staff,DC=x'
    }

    It 'Does not fail when the same Move is run twice (already in the OU)' {
        $global:AkStubMemberOf = @()
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'mv3')
        $ou = (Get-Content (Join-Path $cfg 'departments.json') -Raw | ConvertFrom-Json).Finance.ou
        function global:Get-ADUser { [CmdletBinding()] param($Identity, $Server, $Credential, $Properties) [pscustomobject]@{ Enabled = $true; MemberOf = @(); DistinguishedName = "CN=$Identity,$ou"; Title = 't'; Manager = '' } }
        $f = Join-Path $TestDrive 'mv3.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', 'Move,,,sam.mover,Finance,Analyst,,2026-01-20') | Set-Content $f
        $res = Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute
        $res.Failed | Should Be 0
        ($global:AkStubCalls -contains 'Move-ADObject') | Should Be $false
    }

    It 'Reports a failed group removal instead of hiding it' {
        function global:Remove-ADGroupMember { [CmdletBinding()] param($Identity, $Members, $Confirm) throw 'Insufficient access rights' }
        $res = Invoke-AkMoveRun 'mv4' 'Move,,,sam.mover,Finance,Analyst,,2026-01-20'
        $res.Failed | Should Be 1
        @($res.Actions | Where-Object { $_.Step -eq 'RemoveGroup:GG-Sales' -and $_.Result -eq 'Failed' }).Count | Should Be 1
    }
}

Describe 'Manager column' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    It 'Join sets the Manager attribute from the CSV' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'mg1')
        $f = Join-Path $TestDrive 'mg1.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', 'Join,Ann,Boss,,Sales,Rep,kamal.silva,2026-01-15') | Set-Content $f
        $res = Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute
        $global:AkStubManager | Should Be 'CN=kamal.silva,OU=Sales,OU=Staff,DC=x'
        @($res.Actions | Where-Object { $_.Step -eq 'SetManager' -and $_.Result -eq 'Success' }).Count | Should Be 1
    }

    It 'Join still creates the account, and says so, when the manager is not in AD' {
        $global:AkStubMissing = @('ghost.boss')
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'mg2')
        $f = Join-Path $TestDrive 'mg2.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', 'Join,Ann,Nomanager,,Sales,Rep,ghost.boss,2026-01-15') | Set-Content $f
        $res = Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute
        $res.Failed | Should Be 0
        ($global:AkStubCalls -contains 'New-ADUser') | Should Be $true
        $global:AkStubManager | Should Be $null
        $skip = @($res.Actions | Where-Object { $_.Step -eq 'SetManager' -and $_.Result -eq 'Skipped' })
        $skip.Count | Should Be 1
        $skip[0].Details | Should Match "ghost.boss"
    }

    It 'Move sets the Manager when one is given' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'mg3')
        $f = Join-Path $TestDrive 'mg3.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', 'Move,,,sam.mover,Finance,Analyst,sunil.fernando,2026-01-20') | Set-Content $f
        $null = Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute
        $global:AkStubManager | Should Be 'CN=sunil.fernando,OU=Sales,OU=Staff,DC=x'
    }
}

Describe 'Leave: archive the home folder' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    function New-AkHomeWithFiles { param($Cfg, $User)
        $s = Get-Content (Join-Path $Cfg 'settings.json') -Raw | ConvertFrom-Json
        $h = Join-Path $s.homeRoot $User
        New-Item -ItemType Directory -Path (Join-Path $h 'sub') -Force | Out-Null
        'one' | Set-Content (Join-Path $h 'a.txt'); 'two two' | Set-Content (Join-Path $h 'sub\b.txt')
        return $s
    }
    function Invoke-AkLeaveRun { param($Cfg, $Name, $User)
        $f = Join-Path $TestDrive "$Name.csv"
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', "Leave,,,$User,,,,2026-02-10") | Set-Content $f
        Invoke-AkPeopleRun -CsvPath $f -ConfigPath $Cfg -Execute
    }

    It 'Copies the folder to archiveRoot, checks it, then removes the original' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ar1')
        $s = New-AkHomeWithFiles $cfg 'leaver.one'
        $res = Invoke-AkLeaveRun $cfg 'ar1' 'leaver.one'
        $res.Failed | Should Be 0
        (Test-Path (Join-Path $s.homeRoot 'leaver.one')) | Should Be $false
        $arch = @(Get-ChildItem $s.archiveRoot -Directory)
        $arch.Count | Should Be 1
        $arch[0].Name | Should Match '^leaver\.one-\d{8}$'
        (Test-Path (Join-Path $arch[0].FullName 'a.txt')) | Should Be $true
        (Test-Path (Join-Path $arch[0].FullName 'sub\b.txt')) | Should Be $true
        @($res.Actions | Where-Object { $_.Step -eq 'ArchiveHome' -and $_.Result -eq 'Success' }).Count | Should Be 1
    }

    It 'Leaves the folder alone, and fails the row, when the archive location does not exist' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ar2') -NoArchiveFolder
        $s = New-AkHomeWithFiles $cfg 'leaver.two'
        $res = Invoke-AkLeaveRun $cfg 'ar2' 'leaver.two'
        $res.Failed | Should Be 1
        (Test-Path (Join-Path $s.homeRoot 'leaver.two\a.txt')) | Should Be $true
        ($global:AkStubCalls -contains 'Disable-ADAccount') | Should Be $true
        @($res.Actions | Where-Object { $_.Step -eq 'ArchiveHome' -and $_.Result -eq 'Failed' }).Count | Should Be 1
    }

    It 'Skips quietly when the person never had a home folder' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ar3')
        $res = Invoke-AkLeaveRun $cfg 'ar3' 'leaver.none'
        $res.Failed | Should Be 0
        @($res.Actions | Where-Object { $_.Step -eq 'ArchiveHome' -and $_.Result -eq 'Skipped' }).Count | Should Be 1
    }

    It 'Keeps the original, and removes the partial copy, when the copy turns out incomplete' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ar5')
        $s = New-AkHomeWithFiles $cfg 'leaver.five'
        # A copy that silently loses the sub folder (like a flaky share would).
        function global:Copy-Item { [CmdletBinding()] param($LiteralPath, $Destination, [switch]$Recurse, [switch]$Force)
            New-Item -ItemType Directory -Path $Destination -Force | Out-Null
            Microsoft.PowerShell.Management\Copy-Item -LiteralPath (Join-Path $LiteralPath 'a.txt') -Destination $Destination }
        try { $res = Invoke-AkLeaveRun $cfg 'ar5' 'leaver.five' }
        finally { Remove-Item function:\Copy-Item -ErrorAction SilentlyContinue }
        $res.Failed | Should Be 1
        (Test-Path (Join-Path $s.homeRoot 'leaver.five\sub\b.txt')) | Should Be $true
        @(Get-ChildItem $s.archiveRoot -Directory).Count | Should Be 0
        @($res.Actions | Where-Object { $_.Step -eq 'ArchiveHome' -and $_.Result -eq 'Failed' -and $_.Details -match 'does not match' }).Count | Should Be 1
    }

    It 'Never reuses an archive folder that already exists' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ar4')
        $s = New-AkHomeWithFiles $cfg 'leaver.four'
        New-Item -ItemType Directory -Path (Join-Path $s.archiveRoot "leaver.four-$((Get-Date).ToString('yyyyMMdd'))") -Force | Out-Null
        $null = Invoke-AkLeaveRun $cfg 'ar4' 'leaver.four'
        @(Get-ChildItem $s.archiveRoot -Directory).Count | Should Be 2
    }
}

Describe 'EffectiveDate' {
    BeforeEach { Set-AkAdStub }
    AfterEach { Remove-AkAdStub }

    function Invoke-AkDatedRun { param($Name, $Date, [switch]$Execute, $Setting)
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive $Name)
        if ($null -ne $Setting) {
            $sp = Join-Path $cfg 'settings.json'
            $j = Get-Content $sp -Raw | ConvertFrom-Json
            $j | Add-Member -NotePropertyName honorEffectiveDate -NotePropertyValue $Setting -Force
            $j | ConvertTo-Json -Depth 6 | Set-Content $sp -Encoding UTF8
        }
        $f = Join-Path $TestDrive "$Name.csv"
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', "Join,Dee,Later,,Sales,Rep,boss,$Date") | Set-Content $f
        Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg -Execute:$Execute
    }
    $future = (Get-Date).AddDays(10).ToString('yyyy-MM-dd')
    $today  = (Get-Date).ToString('yyyy-MM-dd')

    It 'Execute leaves a future-dated row alone and counts it as scheduled' {
        $res = Invoke-AkDatedRun 'ed1' $future -Execute
        $res.Scheduled | Should Be 1
        $res.Succeeded | Should Be 0
        $res.Failed | Should Be 0
        $global:AkStubCalls.Count | Should Be 0
        @($res.Actions | Where-Object { $_.Step -eq 'Schedule' -and $_.Result -eq 'Skipped' -and $_.Details -match '10 day' }).Count | Should Be 1
    }

    It 'Applies a row dated today' {
        $res = Invoke-AkDatedRun 'ed2' $today -Execute
        $res.Scheduled | Should Be 0
        $res.Succeeded | Should Be 1
        ($global:AkStubCalls -contains 'New-ADUser') | Should Be $true
    }

    It 'The dry-run warns that Execute will wait, and still plans the row' {
        $res = Invoke-AkDatedRun 'ed3' $future
        $res.Scheduled | Should Be 1
        $res.Failed | Should Be 0
        @($res.Actions | Where-Object { $_.Step -eq 'Plan' }).Count | Should Be 1
        @($res.Actions | Where-Object { $_.Step -eq 'Schedule' -and $_.Result -eq 'DryRun' }).Count | Should Be 1
    }

    It 'honorEffectiveDate = false applies it at once' {
        $res = Invoke-AkDatedRun 'ed4' $future -Execute -Setting $false
        $res.Scheduled | Should Be 0
        ($global:AkStubCalls -contains 'New-ADUser') | Should Be $true
    }

    It 'Rejects a date that is not yyyy-MM-dd' {
        $cfg = New-AkTestConfig -Root (Join-Path $TestDrive 'ed5')
        $f = Join-Path $TestDrive 'ed5.csv'
        @('Action,FirstName,LastName,Username,Department,JobTitle,Manager,EffectiveDate', 'Join,Dee,Baddate,,Sales,Rep,boss,15/12/2026') | Set-Content $f
        $res = Invoke-AkPeopleRun -CsvPath $f -ConfigPath $cfg
        $res.Failed | Should Be 1
        @($res.Actions | Where-Object { $_.Details -match 'not a valid date' }).Count | Should Be 1
    }
}
