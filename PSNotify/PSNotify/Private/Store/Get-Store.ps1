Function Get-Store {
    [CmdletBinding()]
    param()

    Process {

        $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Script:defaultStorefile)

        # A store that cannot be read must never be treated as an empty one, the next save would overwrite it
        try {
            $store = Get-Content -LiteralPath $path -Encoding utf8 -Raw -ErrorAction Stop | ConvertFrom-Json
            If ( $null -eq $store.PSObject.Properties["channels"] ) {
                throw "The file has no 'channels' entry"
            }
        } catch {
            throw "Failed to load store from '$( $path )', restore one of the backups next to it: $( $_.Exception.Message )"
        }

        # Force lists: older versions saved a list with one entry as a single object
        $store.channels = @( $store.channels | Where-Object { $null -ne $_ } )
        $store | Add-Member -MemberType NoteProperty -Name "groups" -Value @( $store.groups | Where-Object { $null -ne $_ } ) -Force

        $store.channels | ForEach-Object {
            # ConvertFrom-Json has no notion of the ChannelType enum
            $_.Type = [ChannelType]$_.Type
            $_.Targets = @( $_.Targets | Where-Object { $null -ne $_ } )
        }

        $Script:store = $store

    }

}
