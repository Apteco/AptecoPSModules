function Test-CheckName {

    # True when the check file matches one of the names, with or without extension, wildcards allowed

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][System.IO.FileInfo]$File
        ,[Parameter(Mandatory=$true)][String[]]$Name
    )

    @( $Name | Where-Object { $File.BaseName -like $_ -or $File.Name -like $_ } ).Count -gt 0

}
