function Remove-Target {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Name

        ,[Parameter(Mandatory = $true)]
         [String]$TargetName

    )

    process {

        $channel = Get-Channel -Name $Name

        $channel.Targets = @( $channel.Targets | Where-Object { $_.TargetName -ne $TargetName } )

        Update-Channel -Name $Name -NewChannel $channel

    }

}
