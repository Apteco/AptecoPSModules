function Get-SlackConversation {

    [CmdletBinding()]
    param (

        [Parameter(Mandatory=$true)]
        [String]$Name                                # The slack channel to use

    )

    process {

        # shortcut: one page only, follow response_metadata.next_cursor for workspaces with more than 1000 channels
        ( Invoke-Slack -Name $Name -Path "conversations.list?limit=1000" -Method "Get" ).channels

    }

}
