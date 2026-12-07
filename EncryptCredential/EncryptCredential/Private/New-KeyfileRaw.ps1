
Function New-KeyfileRaw {

<#
    This function creates a new keyfile
#>

    param(
         [Parameter(Mandatory=$true)][String]$Path
        ,[Parameter(Mandatory=$false)][int]$ByteLength = 32
        ,[Parameter(Mandatory=$false)][Switch]$Force
    )

    $writeFile = $false

    # Evaluate if the file should be created
    if ( (Test-Path -Path $Path) -eq $true ) {

        If ( $Force -eq $true ) {
            $writeFile = $true
            Write-Warning "The keyfile at '$( $Path )' already exists. It will be removed now"
            Remove-Item -Path $Path
        } else {
            # e.g. created by a parallel process in the meantime - keep its key
            Write-Verbose -Message "The keyfile at '$( $Path )' already exists and is kept."
        }

    } else {

        # File does not exist -> create it
        $writeFile = $true

    }

    If ( $writeFile -eq $true) {

        # Checking the path validity
        If ( (Test-Path -Path $Path -IsValid) -eq $true ) {

            Write-Verbose -Message "Path is valid. Creating a new keyfile at '$( $Path )'" #-Verbose

            $Key = New-Object Byte[] $ByteLength   # You can use 16, 24, or 32 for AES
            $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
            $rng.GetBytes($Key)
            $rng.Dispose()

            # Create the file already restricted to the current user only
            Write-KeyfileBytes -Path $Path -Bytes $Key

        } else {

            Write-Warning -Message "Path is invalid. Please check '$( $Path )'"

        }

    }

}