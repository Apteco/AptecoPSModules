Function Get-BestRuntimePath {

    <#
    .SYNOPSIS
        Returns the folder with the native libraries of a package for this platform, e.g. runtimes/win-x64/native.
    .DESCRIPTION
        Goes through the runtime ids in preference order and returns the folder of the first native library
        (.dll on Windows, .so on Linux, .dylib on macOS) it finds below runtimes/<rid>. Managed assemblies in
        runtimes/<rid>/lib are skipped here, Get-BestManagedPath handles them. Throws when nothing matches.
    #>

    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [String]$PackageRoot   # e.g. "$HOME\.nuget\packages\myPkg\1.0.0"
    )

    process {

        $filter = switch ( $Script:os ) {
            "Windows" { "*.dll" }
            "MacOS"   { "*.dylib" }
            default   { "*.so*" }
        }

        foreach ( $runtimeId in $Script:runtimePreference ) {

            # Full path, so its length matches the FullName of the files below it
            $runtimePath = [System.IO.Path]::GetFullPath( ( Join-Path $PackageRoot "runtimes/$( $runtimeId )" ) )

            $native = Get-ChildItem -Path $runtimePath -Filter $filter -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName.Substring($runtimePath.Length) -notmatch '^[\\/]lib[\\/]' } |
                Select-Object -First 1

            If ( $null -ne $native ) {
                return $native.DirectoryName
            }

        }

        throw "No compatible native library found in $( $PackageRoot ) for runtime $( $Script:runtimePreference -join ',' )"

    }
}
