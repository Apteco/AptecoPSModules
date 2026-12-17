

function Add-NotificationGroupTarget {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Group

        ,[Parameter(Mandatory = $true)]
         [String]$Channel

        ,[Parameter(Mandatory = $true)]
         [String]$Target
         
    )

    process {

        # Get all the data
        $chosenGroup = $Script:store.groups | Where-Object { $_.Name -eq $Group }
        If ( $null -eq $chosenGroup ) {
            throw "Group $( $Group ) does not exist"
        }
        $chosenChannel = Get-Channel -Name $Channel
        $chosenTarget = $chosenChannel.Targets | where-object { $_.TargetName -eq $Target }
        If ( $null -eq $chosenTarget ) {
            throw "Target $( $Target ) not found in channel $( $Channel )"
        }

        # Modify the target and add the group id to it
        $chosenTarget."MemberOf" = @( @( $chosenTarget."MemberOf" ) -ne $chosenGroup.GroupId ) + $chosenGroup.GroupId

        Update-Channel -Name $Channel -NewChannel $chosenChannel

    }

}