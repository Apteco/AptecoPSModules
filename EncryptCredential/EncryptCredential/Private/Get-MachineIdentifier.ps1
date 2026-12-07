Function Get-MachineIdentifier {

<#
    Returns a stable identifier for the current machine on non-Windows platforms.
    Used to derive the machine-bound outer encryption key where DPAPI is not available.

    Sources in priority order:
      - environment variable ENCRYPTCREDENTIAL_MACHINE_ID (explicit override, e.g. for containers)
      - /etc/machine-id (systemd)
      - /var/lib/dbus/machine-id (dbus)
      - IOPlatformUUID (macOS)

    If none of them is available, this function throws. Up to 0.4.0 it silently fell back to
    the machine name, which is not stable in containers (the hostname of a Docker container is
    its container id and changes whenever the container is recreated) - so secrets encrypted
    there became undecryptable later.
#>

    [CmdletBinding()]
    param(
        # Only for tests: the machine-id files to look at
        [Parameter(Mandatory=$false)][String[]]$IdPaths = @( '/etc/machine-id', '/var/lib/dbus/machine-id' )
    )

    # Explicit override
    $override = [System.Environment]::GetEnvironmentVariable('ENCRYPTCREDENTIAL_MACHINE_ID')
    If ( -not [String]::IsNullOrWhiteSpace($override) ) {
        return $override.Trim()
    }

    # systemd/dbus machine id. An empty file (common in container images) or 'uninitialized'
    # (systemd during early boot) is not a usable id.
    ForEach ( $idPath in $IdPaths ) {
        If ( Test-Path -Path $idPath -PathType Leaf ) {
            $id = ( [System.IO.File]::ReadAllText($idPath) ).Trim()
            If ( $id.Length -gt 0 -and $id -ne 'uninitialized' ) {
                return $id
            }
        }
    }

    # macOS
    If ( $null -ne ( Get-Command -Name "ioreg" -ErrorAction SilentlyContinue ) ) {
        $line = & ioreg -rd1 -c IOPlatformExpertDevice 2>$null | Select-String -Pattern 'IOPlatformUUID' | Select-Object -First 1
        If ( $null -ne $line ) {
            $parts = "$( $line )" -split '"'
            If ( $parts.Count -ge 2 -and $parts[-2].Trim().Length -gt 0 ) {
                return $parts[-2].Trim()
            }
        }
    }

    throw ( "No stable machine id found (checked ENCRYPTCREDENTIAL_MACHINE_ID, $( $IdPaths -join ', ' ) and IOPlatformUUID). " +
            "This happens e.g. in containers without /etc/machine-id. Set the environment variable " +
            "ENCRYPTCREDENTIAL_MACHINE_ID to a stable value that is unique for this machine/deployment, or use -Scope Portable. " +
            "If you encrypted strings on this machine with version 0.4.0 or older, these used the machine name as fallback - " +
            "set ENCRYPTCREDENTIAL_MACHINE_ID to '$( [System.Environment]::MachineName )' to decrypt them." )

}
