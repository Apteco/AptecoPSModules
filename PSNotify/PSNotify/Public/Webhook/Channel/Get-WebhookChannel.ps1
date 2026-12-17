function Get-WebhookChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Webhook"
        } else {
            @( Get-NotificationChannel -Type "Webhook" )
        }

    }

}
