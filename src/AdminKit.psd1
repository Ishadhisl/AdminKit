@{
    RootModule        = 'AdminKit.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d'
    Author            = 'ishadhi'
    Description       = 'AdminKit: PowerShell framework for People (JML) and Server Health automation.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Import-AkConfig',
        'Test-AkInput',
        'New-AkUsername',
        'New-AkPassword',
        'Resolve-AkDepartment',
        'New-AkHomeFolder',
        'Set-AkLicense',
        'Write-AkLog',
        'Test-AkWebCredential',
        'New-AkReport',
        'Send-AkReport',
        'Invoke-AkPeopleRun',
        'New-AkJoiner',
        'Set-AkMover',
        'Invoke-AkLeaver',
        'Get-AkStaleAccount',
        'Remove-AkStaleAccount',
        'Invoke-AkHealthRun',
        'Get-AkDiskTrend',
        'Test-AkDisk',
        'Test-AkServices',
        'Test-AkReplication',
        'Test-AkDnsTime',
        'Test-AkBackup',
        'Test-AkEventLog',
        'Test-AkIdentityHygiene'
    )
}
