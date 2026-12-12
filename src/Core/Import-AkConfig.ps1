function Import-AkConfig {
    <#
    .SYNOPSIS
        Loads AdminKit JSON configuration files (settings, departments, health).
    .DESCRIPTION
        Reads settings.json, departments.json, and health.json from the specified config directory.
        Falls back to *.example.json if real config files do not exist yet (useful for dry-runs/tests).
    .PARAMETER ConfigPath
        Path to the config directory. Defaults to <repoRoot>\config.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$ConfigPath = (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'config')
    )

    $files = @{
        Settings    = 'settings.json'
        Departments = 'departments.json'
        Health      = 'health.json'
    }

    $result = @{}
    foreach ($key in $files.Keys) {
        $realFile = Join-Path $ConfigPath $files[$key]
        $exampleFile = Join-Path $ConfigPath ($files[$key] -replace '\.json$', '.example.json')

        if (Test-Path $realFile) {
            $result[$key] = Get-Content -Path $realFile -Raw -Encoding UTF8 | ConvertFrom-Json
        }
        elseif (Test-Path $exampleFile) {
            Write-Warning "Using example config for $key ($exampleFile). Copy to $($files[$key]) for lab use."
            $result[$key] = Get-Content -Path $exampleFile -Raw -Encoding UTF8 | ConvertFrom-Json
        }
        else {
            throw "Configuration file not found: $realFile (or $exampleFile)"
        }
    }

    return [PSCustomObject]$result
}
