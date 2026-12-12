function Resolve-AkDepartment {
    <#
    .SYNOPSIS
        Looks up department configuration (OU, groups, sharedFolders, license).
    .PARAMETER DepartmentName
        Name of the department from the CSV.
    .PARAMETER Departments
        Parsed departments.json object.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$DepartmentName,

        [Parameter(Mandatory)]
        [PSCustomObject]$Departments
    )

    $prop = $Departments.PSObject.Properties[$DepartmentName]
    if ($null -eq $prop) {
        throw "Department '$DepartmentName' not found in departments.json."
    }

    return $prop.Value
}
