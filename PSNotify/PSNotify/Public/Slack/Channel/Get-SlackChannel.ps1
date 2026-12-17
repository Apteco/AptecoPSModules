function Get-SlackChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Slack"
        } else {
            @( Get-NotificationChannel -Type "Slack" )
        }

    }

}
