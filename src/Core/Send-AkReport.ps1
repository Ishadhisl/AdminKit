function Send-AkReport {
    <#
    .SYNOPSIS
        Optionally emails the daily HTML report using SecretManagement/Credential Manager.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ReportPath,

        [Parameter(Mandatory)]
        [string]$Subject,

        [Parameter(Mandatory)]
        [PSCustomObject]$EmailConfig
    )

    if (-not $EmailConfig.enabled) {
        return [PSCustomObject]@{ Status = 'Skipped'; Message = 'Email is disabled in health.json.' }
    }

    if (-not (Test-Path $ReportPath)) {
        throw "Report file not found: $ReportPath"
    }

    $body = Get-Content -Path $ReportPath -Raw -Encoding UTF8
    $cred = $null
    if (Get-Command -Name 'Get-Secret' -ErrorAction SilentlyContinue) {
        $cred = Get-Secret -Name 'AdminKitSmtpCred' -ErrorAction SilentlyContinue
    }

    $mailParams = @{
        SmtpServer = $EmailConfig.smtpServer
        From       = $EmailConfig.from
        To         = $EmailConfig.to
        Subject    = $Subject
        Body       = $body
        BodyAsHtml = $true
    }
    if ($cred) { $mailParams['Credential'] = $cred }

    Send-MailMessage @mailParams
    return [PSCustomObject]@{ Status = 'Sent'; Message = "Report emailed to $($EmailConfig.to -join ', ')" }
}
