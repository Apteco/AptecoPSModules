function Add-SlackTarget {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Name        # Give the channel a name, this is the "identifier for this channel"

        ,[Parameter(Mandatory = $true)]
         [String]$TargetName

    )

    process {

        # Choose the slack channel to post into
        $conversation = Get-SlackConversations -Name $Name | Out-GridView -PassThru | Select-Object -First 1
        If ( $null -eq $conversation ) {
            throw "No Slack conversation chosen"
        }

        # Build the target object
        Add-Target -Name $Name -TargetName $TargetName -Definition ([PSCustomObject]@{
            "ConversationChannel" = $conversation.id
        })

    }

}
