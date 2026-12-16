

function Send-TeamsNotification {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory=$true)]
         [String]$Name                                # The telegram channel to use

        #,[Parameter(Mandatory=$true)][String]$Target                                # The telegram channel to use

        ,[Parameter(Mandatory=$true)]
         [String]$Title                                # The telegram channel to use

        ,[Parameter(Mandatory=$true)]
         [String]$Text                                # The telegram channel to use
        #,[Parameter(Mandatory=$false)][Switch]$DisableNotification = $false                        # The chat id to use

    )

    process {

        # Get the right target for this channel
        $channel = Get-Channel -Name $Name
        #$channelTarget = $channel.Targets | where-object { $_.TargetName -eq $Target }
        #$Script:debug = $target
        #Write-Verbose -Message ( ConvertTo-Json -Depth 99 -InputObject $target -compress) -Verbose

        # Teams refuses messages over 28 KB, so leave room for umlauts and escaped characters
        $maxLength = 10000
        If ( $Text.Length -gt $maxLength ) {
            $Text = "$( $Text.Substring(0, $maxLength) )`n... (shortened)"
        }

        # Adaptive Card, as the webhooks of the Teams Workflows app expect it
        $body = [PSCustomObject]@{
            "type" = "message"
            "attachments" = [Array]@(
                [PSCustomObject]@{
                    "contentType" = "application/vnd.microsoft.card.adaptive"
                    "content" = [PSCustomObject]@{
                        '$schema' = "http://adaptivecards.io/schemas/adaptive-card.json"
                        "type" = "AdaptiveCard"
                        "version" = "1.4"
                        "msteams" = [PSCustomObject]@{ "width" = "Full" }
                        "body" = [Array]@(
                            [PSCustomObject]@{ "type" = "TextBlock"; "text" = $Title; "weight" = "Bolder"; "size" = "Medium"; "wrap" = $true }
                            # Teams only shows a line break for an empty line
                            [PSCustomObject]@{ "type" = "TextBlock"; "text" = ( $Text -replace "(\r?\n)+", "`n`n" ); "wrap" = $true }
                        )
                    }
                }
            )
        }

        Invoke-Teams -Name $Name -Method "POST" -Body $body

    }

}