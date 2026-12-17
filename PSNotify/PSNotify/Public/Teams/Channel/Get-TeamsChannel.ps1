function Get-TeamsChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Teams"
        } else {
            @( Get-NotificationChannel -Type "Teams" )
        }

    }

}
