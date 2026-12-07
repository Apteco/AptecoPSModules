
Function Get-TemporaryPath {

    <#
    .SYNOPSIS
        Returns the path to the system's temporary directory, cross-platform, without a trailing separator.
    #>

    [CmdletBinding()]
    param()

    process {

        # TMP/TEMP on Windows, TMPDIR or /tmp on Linux and macOS
        [System.IO.Path]::GetTempPath().TrimEnd([System.IO.Path]::DirectorySeparatorChar)

    }

}
