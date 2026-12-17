function Remove-NotificationGroup {

    [CmdletBinding()]
    param (

        [Parameter(Mandatory = $true)]
        [String]$Name

    )

    process {

        $group = @( $Script:store.groups | Where-Object { $_.Name -eq $Name } )
        If ( $group.Count -eq 0 ) {
            throw "Group $( $Name ) does not exist"
        }

        # Drop the memberships together with the group
        $Script:store.channels.Targets | Where-Object { $null -ne $_ } | ForEach-Object {
            $_.MemberOf = @( $_.MemberOf | Where-Object { $group.GroupId -notcontains $_ } )
        }

        $Script:store.groups = @( $Script:store.groups | Where-Object { $_.Name -ne $Name } )

        # Now save that
        Set-Store

    }

}
