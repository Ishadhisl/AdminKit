function Test-AkInput {
    <#
    .SYNOPSIS
        Validates a People Engine CSV file against required fields and department rules.
    .DESCRIPTION
        Checks every row in the CSV for Action (Join|Move|Leave), required columns per action,
        duplicate rows, and whether the Department exists in departments.json.
    .PARAMETER CsvPath
        Path to the input CSV file.
    .PARAMETER Departments
        Parsed departments.json object.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$CsvPath,

        [Parameter(Mandatory)]
        [PSCustomObject]$Departments
    )

    if (-not (Test-Path $CsvPath)) {
        throw "CSV file not found: $CsvPath"
    }

    # @() matters: Import-Csv returns a bare object for a one-row file, and a bare object has no .Count (TotalRows came out empty).
    $rows = @(Import-Csv -Path $CsvPath -Encoding UTF8)
    $validRows = @()
    $invalidRows = @()
    $seenKeys = @{}
    $deptNames = $Departments.PSObject.Properties.Name

    $rowNumber = 1
    foreach ($row in $rows) {
        $rowNumber++
        $errors = @()
        $action = ($row.Action -as [string]).Trim()

        if ($action -notin @('Join', 'Move', 'Leave')) {
            $errors += "Invalid Action '$action'. Must be Join, Move, or Leave."
        }
        else {
            if ([string]::IsNullOrWhiteSpace($row.EffectiveDate)) {
                $errors += "Missing EffectiveDate."
            }
            elseif ($null -eq (ConvertTo-AkEffectiveDate -Text $row.EffectiveDate)) {
                $errors += "EffectiveDate '$($row.EffectiveDate)' is not a valid date. Use yyyy-MM-dd, for example 2026-12-15."
            }

            switch ($action) {
                'Join' {
                    if ([string]::IsNullOrWhiteSpace($row.FirstName)) { $errors += "Missing FirstName." }
                    if ([string]::IsNullOrWhiteSpace($row.LastName)) { $errors += "Missing LastName." }
                    if ([string]::IsNullOrWhiteSpace($row.Department)) { $errors += "Missing Department." }
                    elseif ($row.Department -notin $deptNames) { $errors += "Unknown Department '$($row.Department)'." }
                    if ([string]::IsNullOrWhiteSpace($row.JobTitle)) { $errors += "Missing JobTitle." }
                    if ([string]::IsNullOrWhiteSpace($row.Manager)) { $errors += "Missing Manager." }
                }
                'Move' {
                    if ([string]::IsNullOrWhiteSpace($row.Username)) { $errors += "Missing Username." }
                    if ([string]::IsNullOrWhiteSpace($row.Department)) { $errors += "Missing Department." }
                    elseif ($row.Department -notin $deptNames) { $errors += "Unknown Department '$($row.Department)'." }
                }
                'Leave' {
                    if ([string]::IsNullOrWhiteSpace($row.Username)) { $errors += "Missing Username." }
                }
            }
        }

        $dupKey = "$action|$($row.FirstName)|$($row.LastName)|$($row.Username)|$($row.EffectiveDate)"
        if ($seenKeys.ContainsKey($dupKey)) {
            $errors += "Duplicate row detected in CSV."
        }
        else {
            $seenKeys[$dupKey] = $true
        }

        if ($errors.Count -gt 0) {
            $invalidRows += [PSCustomObject]@{
                RowNumber = $rowNumber
                Row       = $row
                Errors    = $errors
            }
        }
        else {
            $validRows += $row
        }
    }

    return [PSCustomObject]@{
        ValidRows   = $validRows
        InvalidRows = $invalidRows
        TotalRows   = $rows.Count
    }
}
