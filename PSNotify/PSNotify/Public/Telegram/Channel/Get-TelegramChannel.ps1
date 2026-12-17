function Get-TelegramChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Telegram"
        } else {
            @( Get-NotificationChannel -Type "Telegram" )
        }

    }

}
