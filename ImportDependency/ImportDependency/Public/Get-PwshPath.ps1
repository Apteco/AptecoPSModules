function Get-PwshPath {

    # Found at module import: the first pwsh on the PATH, which is the one a plain "pwsh" call starts
    $pwshPath = $Script:defaultPsCorePath

    if ($null -eq $pwshPath) {
        Write-Verbose "pwsh is not installed or not found."
    } else {
        Write-Verbose "pwsh Path: $( $pwshPath )"
    }

    return $pwshPath

}
