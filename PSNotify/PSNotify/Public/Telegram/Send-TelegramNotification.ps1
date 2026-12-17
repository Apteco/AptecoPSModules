

function Send-TelegramNotification {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory=$true)]
         [String]$Name                                # The telegram channel to use

        ,[Parameter(Mandatory=$true)]
         [String]$Target                                # The telegram target to use

        ,[Parameter(Mandatory=$true)]
         [String]$Text                                # The text to send

        ,[Parameter(Mandatory=$false)]
         [Switch]$DisableNotification = $false                        # The chat id to use

    )

    process {

        # Get the right target for this channel
        $channel = Get-Channel -Name $Name
        $channelTarget = $channel.Targets | where-object { $_.TargetName -eq $Target }

        # Handle the switch (otherwise will be passed with a "IsPresent" property")
        If ( $DisableNotification -eq $true ) {
            $disable = $true
        } else {
            $disable = $false
        }

        # Telegram refuses messages over 4096 characters
        If ( $Text.Length -gt 4096 ) {
            $Text = "$( $Text.Substring(0, 4000) )`n... (shortened)"
        }

        # Build the body
        $body = [PSCustomObject]@{
            "chat_id" = $channelTarget.Definition.ChatId       # replace this from channel
            "text" = $Text
            "disable_notification" = $disable
        }

        # Send the message
        Invoke-Telegram -Name $Name -Path "sendMessage" -Method "POST" -Body $body

    }

}

