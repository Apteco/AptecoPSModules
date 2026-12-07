Function Get-MachineBoundKeyPair {

<#
    Linux/macOS only: derives the encryption and MAC keys of the machine-bound layer from the
    keyfile bytes and the machine context (machine id, plus the username for scope 'User').
    Shared by Protect- and Unprotect-MachineBoundString - any change here changes the keys,
    so all existing ApSec2 strings on Linux/macOS would become undecryptable.
#>

    param(
         [Parameter(Mandatory=$true)][Byte[]]$KeyBytes
        ,[Parameter(Mandatory=$true)][ValidateSet('Machine','User')][String]$Scope
    )

    $context = Get-MachineIdentifier
    If ( $Scope -eq 'User' ) {
        $context = "$( $context )|$( [System.Environment]::UserName )"
    }

    $kdf = [System.Security.Cryptography.HMACSHA256]::new($KeyBytes)
    Try {
        @{
            EncKey = $kdf.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("enc|$( $context )"))
            MacKey = $kdf.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("mac|$( $context )"))
        }
    } Finally {
        $kdf.Dispose()
    }

}
