function Send-SlackNotification {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory=$true)]
         [String]$Name                                # The slack channel to use

        ,[Parameter(Mandatory=$true)]
         [String]$Target                              # The slack target to use

        ,[Parameter(Mandatory=$true)]
         [String]$Text                                # The text to send

    )

    process {

        # Get the right target for this channel
        $channel = Get-Channel -Name $Name
        $channelTarget = $channel.Targets | Where-Object { $_.TargetName -eq $Target }

        # Build the body
        $body = [PSCustomObject]@{
            "channel" = $channelTarget.Definition.ConversationChannel
            "text" = $Text
        }

        # Send the message
        Invoke-Slack -Name $Name -Path "chat.postMessage" -Body $body

    }

}
