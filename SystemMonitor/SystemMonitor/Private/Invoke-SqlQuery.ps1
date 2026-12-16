function Invoke-SqlQuery {

    # Runs a query with Windows authentication, or the SQL login of the settings ($Script:sqlCredential),
    # and returns the rows of its first result set
    # Also available to the *.ps1 checks, as they run inside this module

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][String]$Query
        ,[Parameter(Mandatory=$true)][String]$SqlServer
        ,[Parameter(Mandatory=$true)][String]$Database
        ,[Parameter(Mandatory=$false)][Hashtable]$Parameters = @{}
        ,[Parameter(Mandatory=$false)][String]$LogPrefix = $Database
    )

    $builder = [System.Data.SqlClient.SqlConnectionStringBuilder]::new()
    $builder["Data Source"] = $SqlServer
    $builder["Initial Catalog"] = $Database
    $builder["Application Name"] = "SystemMonitor"

    If ( $null -eq $Script:sqlCredential ) {
        $builder["Integrated Security"] = $true
        $connection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
    } else {
        # The password stays a SecureString, it never shows up in the connection string
        $connection = [System.Data.SqlClient.SqlConnection]::new($builder.ConnectionString, $Script:sqlCredential)
    }

    # PRINT/RAISERROR ... WITH NOWAIT progress lands in the log while the script is still running
    # The handler is invoked synchronously on this thread, so it sees $LogPrefix without a closure
    # 8153 "Null value is eliminated by an aggregate" comes from every SUM/AVG/MAX over a NULL, it is no news
    $connection.add_InfoMessage({
        param($source, $e)
        foreach ( $sqlMessage in $e.Errors ) {
            If ( $sqlMessage.Number -ne 8153 ) {
                Write-Log -Message "[$( $LogPrefix )] $( $sqlMessage.Message )" -Severity INFO
            }
        }
    })

    try {
        $connection.Open()
        $command = $connection.CreateCommand()
        # shortcut: the whole query is sent as one batch, so no GO separators; split on GO when a check needs them
        $command.CommandText = $Query
        $command.CommandTimeout = 0     # cleanups can run for hours
        foreach ( $key in $Parameters.Keys ) {
            [void]$command.Parameters.AddWithValue("@$( $key )", $Parameters[$key])
        }
        $dataSet = [System.Data.DataSet]::new()
        [void]([System.Data.SqlClient.SqlDataAdapter]::new($command)).Fill($dataSet)
        If ( $dataSet.Tables.Count -gt 0 ) {
            $dataSet.Tables[0].Rows
        }
    } finally {
        $connection.Dispose()
    }

}
