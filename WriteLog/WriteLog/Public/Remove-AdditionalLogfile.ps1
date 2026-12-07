Function Remove-AdditionalLogfile {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'ByName')]
        [String] $Name,

        [Parameter(Mandatory = $true, ParameterSetName = 'ByPath')]
        [String] $Path
    )

    Process {

        If ( $PSCmdlet.ParameterSetName -eq 'ByName' ) {
            $found = @( $Script:additionalLogs | Where-Object { $_.Name -eq $Name } )
        } else {
            $found = @( $Script:additionalLogs | Where-Object { $_.Options -and $_.Options.Path -eq $Path } )
        }

        if ($found.Count -eq 0) {
            Write-Error "No additional logfile found for the given criteria."
            return
        }

        foreach ($item in $found) {
            if ($PSCmdlet.ShouldProcess("Additional log '$($item.Name)'", 'Remove')) {
                $Script:additionalLogs.Remove($item)
            }
        }

    }

}
