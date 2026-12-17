function Invoke-Webhook {

    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Name       # The webhook channel to use
        ,[Parameter(Mandatory=$true)]$Body
    )

    process {

        $channel = Get-WebhookChannel -Name $Name
        $url = Convert-SecureToPlaintext -String $channel.Definition.url

        Invoke-NotificationRequest -Uri $url -Body $Body -Raw

    }

}
