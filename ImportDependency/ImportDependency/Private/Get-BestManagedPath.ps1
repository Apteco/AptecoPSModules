Function Get-BestManagedPath {

    <#
    .SYNOPSIS
        Returns the folder with the managed assemblies to load for a package, or $null when there is none.
    .DESCRIPTION
        Candidates are runtimes/<rid>/lib/<tfm> for each runtime id in preference order, then lib/<tfm>. The
        candidate with the best framework match wins; on a tie the platform-specific build wins over lib/. That
        matters because for packages like Microsoft.Data.SqlClient or System.IO.Ports, lib/ only holds a stub
        that throws "not supported on this platform", while the real code sits in runtimes/<rid>/lib.
    #>

    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [String]$PackageRoot   # e.g. "$HOME\.nuget\packages\myPkg\1.0.0"
    )

    process {

        # Only roots with a lib folder, so a package without runtimes costs one lookup, not one per runtime id
        $roots = @( @( $Script:runtimePreference | ForEach-Object { Join-Path $PackageRoot "runtimes/$( $_ )" } ) + @( $PackageRoot ) |
            Where-Object { Test-Path -Path ( Join-Path $_ "lib" ) -PathType Container } )

        $best = $null
        $bestRank = [int]::MaxValue
        foreach ( $root in $roots ) {
            # Get-BestFrameworkPath throws when nothing matches
            try {
                $folder = Get-BestFrameworkPath -PackageRoot $root -ErrorAction Stop
            } catch {
                continue
            }
            $rank = [array]::IndexOf( @( $Script:frameworkPreference ), ( Split-Path -Path $folder -Leaf ).ToLower() )
            If ( $rank -ge 0 -and $rank -lt $bestRank ) {
                $best = $folder
                $bestRank = $rank
            }
        }

        $best

    }
}
