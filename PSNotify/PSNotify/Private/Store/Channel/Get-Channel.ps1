function Get-Channel {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Name        # Give the channel a name, this is the "identifier for this channel"

        ,[Parameter(Mandatory = $false)]
         [ChannelType]$Type = [ChannelType]::All

    )

    process {

        # -eq, not -like: names like "[CRM] x" are no patterns
        $channel = $Script:store.channels |
            Where-Object { $_.Name -eq $Name -and ( $Type -eq [ChannelType]::All -or $_.Type -eq $Type ) } |
            Select-Object -Last 1

        If ( $null -eq $channel ) {
            throw "Channel $( $Name ) not found!"
        }

        $channel

    }

}
