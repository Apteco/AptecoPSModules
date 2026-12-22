function Get-WebhookChannel {

    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$false)]
        [String]$Name

        ,[Parameter(Mandatory=$false)]
        [Switch]$IncludeDefinition      # also show the settings, including the encrypted secrets
    )

    process {

        If ( $PSBoundParameters.ContainsKey("Name") ) {
            Get-Channel -Name $Name -Type "Webhook" | ConvertTo-StoreOutput -IncludeDefinition:$IncludeDefinition
        } else {
            @( Get-NotificationChannel -Type "Webhook" -IncludeDefinition:$IncludeDefinition )
        }

    }

}
