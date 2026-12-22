function Invoke-Telegram {

    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Name       # The telegram channel to use
        ,[Parameter(Mandatory=$true)][String]$Path       # The bot API method
        ,[Parameter(Mandatory=$false)]$Body
        ,[Parameter(Mandatory=$false)][String]$Method = "Post"
        ,[Parameter(Mandatory=$false)][Int]$TimeoutSec = 60
    )

    process {

        $channel = Get-Channel -Name $Name -Type "Telegram"
        $token = Convert-SecureToPlaintext -String $channel.Definition.token

        $answer = Invoke-NotificationRequest -Uri "https://api.telegram.org/bot$( $token )/$( $Path )" -Method $Method -Body $Body -TimeoutSec $TimeoutSec

        If ( $answer.ok -ne $true ) {
            throw "Error at telegram request"
        }

        $answer.result

    }

}
