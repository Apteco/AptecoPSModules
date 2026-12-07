
Function Export-Keyfile {

<#
.SYNOPSIS
    Exporting/copying the keyfile to another path

.DESCRIPTION
    This function is using the currently defined keyfile or the automatically generated one and exports it to the defined $Path

.PARAMETER Path
    The place where you want to export it to

.PARAMETER Force
    Use this parameter to enforce overwriting of existing keys

.EXAMPLE
    Export-Keyfile -Path "C:\temp\key.aes"

.INPUTS
    String

.OUTPUTS
    FileItem

.NOTES
    Author:  florian.von.bracht@apteco.de

#>

    [CmdletBinding()]
    param(
          [Parameter(Mandatory=$true,ValueFromPipeline=$true)][String]$Path
         ,[Parameter(Mandatory=$false)][Switch]$Force
    )

    Process {

        # Full path: a relative path would later be read relative to the process working
        # directory instead of the current PowerShell location
        $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)

        # Guard against source and destination being the same path
        $resolvedSource = Resolve-Path -Path $Script:keyfile -ErrorAction SilentlyContinue
        $resolvedDest   = Resolve-Path -Path $Path -ErrorAction SilentlyContinue
        If ( $resolvedSource -and $resolvedDest -and ($resolvedSource.Path -eq $resolvedDest.Path) ) {
            Write-Warning "Source and destination are the same file. Skipping."
            return
        }

        # Create the file, if not existing yet
        If ( (Test-Path -Path $Script:keyfile) -eq $false ) {
            New-KeyfileRaw -Path $Script:keyfile -ByteLength 32
        }

        # Copy the keyfile to the new destination - only switch to it if the copy succeeded
        If ( (Test-Path -Path $Path -IsValid) -eq $true ) {
            If ( (Test-Path -Path $Path) -eq $true -and $Force -eq $false ) {
                Write-Error "There is already an file at the path '$( $Path )'. Please use -Force to overwrite the file"
            } else {

                # Not Copy-Item: a copy would inherit the destination folder permissions
                # until restricted afterwards. Write a new file that is restricted from the start.
                $keyBytes = [System.IO.File]::ReadAllBytes(( Resolve-Path -Path $Script:keyfile ).ProviderPath)
                If ( (Test-Path -Path $Path) -eq $true ) {
                    Remove-Item -Path $Path -Force
                }
                Write-KeyfileBytes -Path $Path -Bytes $keyBytes

                # Change it to the new path
                $Script:keyfile = $Path

                # Return
                ( Get-Item -Path $Script:keyfile )

            }
        } else {
            Write-Error "The path '$( $Path )' is not valid"
        }

    }

    End {}

}