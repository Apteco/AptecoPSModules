Function Compare-PackageVersion {

    <#
    .SYNOPSIS
        Compares two module/package version strings: 1 when -Version is newer than -Other, -1 when it is older,
        0 when they are equal.
    .DESCRIPTION
        Same order as ImportDependency (Select-CompatiblePackage, Update-BackgroundJob): first the version before
        any "-" or "+", then a release beats its pre-releases (8.0.0 is newer than 8.0.0-rc.2). Two pre-releases of
        the same version are compared by their label. Missing parts count as 0, so 1.0 equals 1.0.0.
    .EXAMPLE
        Compare-PackageVersion -Version "8.0.0-rc.2" -Other "8.0.0"    # -1
    #>

    [CmdletBinding()]
    Param(
         [Parameter(Mandatory=$true)][String]$Version
        ,[Parameter(Mandatory=$true)][String]$Other
    )

    $toBaseVersion = {
        param([String]$Text)
        $base = ( $Text -split '[-+]' )[0]
        If ( $base -notmatch '\.' ) { $base += ".0" }    # [version] needs at least major.minor
        $v = $base -as [version]
        If ( $null -eq $v ) { return [version]"0.0.0.0" }    # not a version at all: counts as the lowest
        [version]::new( $v.Major, $v.Minor, [Math]::Max( $v.Build, 0 ), [Math]::Max( $v.Revision, 0 ) )
    }

    $baseCompare = ( & $toBaseVersion $Version ).CompareTo( ( & $toBaseVersion $Other ) )
    If ( $baseCompare -ne 0 ) {
        return [Math]::Sign( $baseCompare )
    }

    $label      = ( ( $Version -split '\+' )[0] -split '-', 2 )[1]
    $otherLabel = ( ( $Other -split '\+' )[0] -split '-', 2 )[1]

    If ( [String]::IsNullOrEmpty( $label ) -and [String]::IsNullOrEmpty( $otherLabel ) ) { return 0 }
    If ( [String]::IsNullOrEmpty( $label ) ) { return 1 }          # release beats pre-release
    If ( [String]::IsNullOrEmpty( $otherLabel ) ) { return -1 }
    [Math]::Sign( [String]::Compare( $label, $otherLabel, [StringComparison]::OrdinalIgnoreCase ) )

}
