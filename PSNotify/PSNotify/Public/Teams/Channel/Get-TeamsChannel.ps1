function Get-TeamsChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name

        ,[Parameter(Mandatory=$false)]
        [Switch]$IncludeDefinition      # also show the settings, including the encrypted secrets
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Teams" | ConvertTo-StoreOutput -IncludeDefinition:$IncludeDefinition
        } else {
            @( Get-NotificationChannel -Type "Teams" -IncludeDefinition:$IncludeDefinition )
        }

    }

}
