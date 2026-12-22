function Invoke-Webhook {

    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Name       # The webhook channel to use
        ,[Parameter(Mandatory=$true)]$Body
    )

    process {

        $channel = Get-Channel -Name $Name -Type "Webhook"
        $url = Convert-SecureToPlaintext -String $channel.Definition.url

        Invoke-NotificationRequest -Uri $url -Body $Body -Raw

    }

}
