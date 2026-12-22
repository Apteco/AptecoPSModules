function Invoke-Teams {

    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Name       # The teams channel to use
        ,[Parameter(Mandatory=$true)]$Body
    )

    process {

        $channel = Get-Channel -Name $Name -Type "Teams"
        $webhook = Convert-SecureToPlaintext -String $channel.Definition.webhook

        # Workflows answers with 202 Accepted: the message is queued, the run history of the workflow shows the rest
        Invoke-NotificationRequest -Uri $webhook -Body $Body -Raw

    }

}
