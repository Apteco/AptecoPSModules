
function Install-MailKit {
    [CmdletBinding()]
    param (

    )

    begin {

    }

    process {

        # InstallDependency is only needed for this setup, so it is no RequiredModule of PSNotify
        # 0.4.0 or newer: older versions can crash under pwsh with the PackageManagement shipped with Windows
        $minVersion = "0.4.0"
        If ( @( Get-Module -ListAvailable -Name InstallDependency | Where-Object { $_.Version -ge $minVersion } ).Count -lt 1 ) {
            Write-Verbose "Missing dependency, executing: 'Install-Module InstallDependency'"
            Install-Module InstallDependency -MinimumVersion $minVersion -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
        }
        Import-Module InstallDependency -MinimumVersion $minVersion -ErrorAction Stop

        # This installation includes Mimekit
        Install-Dependency -LocalPackage MailKitLite -LocalPackageFolder "$( $Script:localLibFolder )"

        # TODO save an indikator or bool flag, if it already has been installed

    }

    end {

    }
}
