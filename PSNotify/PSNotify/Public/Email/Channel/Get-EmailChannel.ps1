function Get-EmailChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Email"
        } else {
            @( Get-NotificationChannel -Type "Email" )
        }

    }

}
