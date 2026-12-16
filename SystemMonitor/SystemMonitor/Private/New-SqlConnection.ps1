function New-SqlConnection {

    # Returns a closed connection with the SQL login of the settings, or Windows authentication without one
    # $sqlCredential comes from Invoke-SystemMonitor, visible here like $Settings in the checks. Not $Script:,
    # that is the scope of the check file (and empty) when a *.ps1 check is the caller

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][String]$SqlServer
        ,[Parameter(Mandatory=$true)][String]$Database
    )

    $builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
    $builder["Data Source"] = $SqlServer
    $builder["Initial Catalog"] = $Database
    $builder["Application Name"] = "SystemMonitor"

    If ( $null -eq $sqlCredential ) {
        $builder["Integrated Security"] = $true
        [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
    } else {
        # The password stays a SecureString, it never shows up in the connection string
        [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString, $sqlCredential)
    }

}
