function ConvertTo-AkEffectiveDate {
    <#
    .SYNOPSIS
        Reads a CSV EffectiveDate (yyyy-MM-dd) and returns it as a date, or $null when it is not a valid date.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [Parameter()] [AllowEmptyString()] [AllowNull()] [string]$Text
    )

    $parsed = [datetime]::MinValue
    if ([datetime]::TryParseExact(("$Text").Trim(), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) {
        return $parsed
    }
    return $null
}
