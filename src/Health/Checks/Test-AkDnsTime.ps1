function ConvertFrom-AkW32tmOutput {
    <#
    .SYNOPSIS
        Reads the clock offset in seconds (absolute) from "w32tm /stripchart ... /dataonly" output, or $null.
    .DESCRIPTION
        w32tm prints several lines; the sample line looks like "11:07:37, +00.0000313s". The output is an
        array of lines, so it is joined first: -match on an array filters it and never fills $Matches.
    #>
    [CmdletBinding()]
    param([Parameter()] [AllowNull()] [object[]]$Output)

    $text = (@($Output) | ForEach-Object { "$_" }) -join "`n"
    if ($text -match '(?m)^\s*\d{1,2}:\d{2}:\d{2},\s*([+-]?\d+(?:\.\d+)?)s') {
        return [math]::Abs([double]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture))
    }
    return $null
}

function Test-AkDnsTime {
    <#
    .SYNOPSIS
        Checks DNS name resolution and clock offset against thresholds (read-only).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$Server,
        [Parameter(Mandatory)] [PSCustomObject]$TimeConfig
    )

    try {
        $null = Resolve-DnsName -Name $Server -ErrorAction Stop
        $w32tm = w32tm /stripchart /computer:$Server /samples:3 /period:1 /dataonly 2>&1   # 3 tries: a single NTP packet is sometimes lost
        $offsetSec = ConvertFrom-AkW32tmOutput -Output $w32tm
        if ($null -eq $offsetSec) {
            # No sample (e.g. UDP 123 blocked): say so instead of pretending the clock is fine.
            $first = @($w32tm | Where-Object { "$_".Trim() } | Select-Object -Last 1) -join ''
            return [PSCustomObject]@{ Server = $Server; Check = 'DnsAndTime'; Value = 'no time sample'; Status = 'Yellow'; Message = "DNS OK, but the clock offset could not be read (NTP, UDP 123): $first" }
        }

        $offsetSec = [math]::Round($offsetSec, 3)   # 0.0000127 -> 0 (readable, and well under any threshold)
        $status = if ($offsetSec -ge $TimeConfig.redSeconds) { 'Red' }
                  elseif ($offsetSec -ge $TimeConfig.yellowSeconds) { 'Yellow' }
                  else { 'Green' }

        return [PSCustomObject]@{ Server = $Server; Check = 'DnsAndTime'; Value = "${offsetSec}s"; Status = $status; Message = "DNS OK, clock offset ${offsetSec}s" }
    }
    catch {
        return [PSCustomObject]@{ Server = $Server; Check = 'DnsAndTime'; Value = 'unreachable'; Status = 'Red'; Message = $_.Exception.Message }
    }
}
