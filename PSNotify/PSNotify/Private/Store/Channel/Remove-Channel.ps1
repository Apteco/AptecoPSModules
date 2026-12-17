function Remove-Channel {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Name

        ,[Parameter(Mandatory = $false)]
         [ChannelType]$Type = [ChannelType]::All

    )

    process {

        $channel = Get-Channel -Name $Name -Type $Type

        # Exclude the channel
        $Script:store.channels = @( $Script:store.channels | Where-Object { $_.Name -ne $channel.Name } )

        # Now save that
        Set-Store

    }

}
