function Invoke-Slack {

    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Name       # The slack channel to use
        ,[Parameter(Mandatory=$true)][String]$Path       # The slack API method, including query parameters
        ,[Parameter(Mandatory=$false)]$Body
        ,[Parameter(Mandatory=$false)][String]$Method = "Post"
    )

    process {

        $channel = Get-Channel -Name $Name -Type "Slack"
        $headers = @{ "Authorization" = "Bearer $( Convert-SecureToPlaintext -String $channel.Definition.token )" }

        $answer = Invoke-NotificationRequest -Uri "https://slack.com/api/$( $Path )" -Method $Method -Headers $headers -Body $Body

        # Slack answers errors with status 200 and ok=false
        If ( $answer.ok -ne $true ) {
            throw "Error at slack request: $( $answer.error )"
        }

        $answer

    }

}
