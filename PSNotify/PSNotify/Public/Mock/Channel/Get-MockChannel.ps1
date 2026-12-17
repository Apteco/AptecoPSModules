function Get-MockChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Mock"
        } else {
            @( Get-NotificationChannel -Type "Mock" )
        }

    }

}
