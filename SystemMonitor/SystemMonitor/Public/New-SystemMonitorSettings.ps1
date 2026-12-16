function New-SystemMonitorSettings {

<#
.SYNOPSIS
    Creates a settings file from settings.example.yaml

.DESCRIPTION
    Copies settings.example.yaml of the module to Path, by default settings.yaml in the
    current folder. An existing file is never overwritten. Without logfile/csvFolder in it,
    Invoke-SystemMonitor writes the log and csv files next to the settings file.

.PARAMETER Path
    Settings file to create, default settings.yaml in the current folder

.EXAMPLE
    New-SystemMonitorSettings
    Invoke-SystemMonitor -Check "30_ssl*" -SettingsFile .\settings.yaml

.NOTES
    Author:  florian.von.bracht@apteco.de
#>

    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$false)][String]$Path = "./settings.yaml"
    )

    If ( Test-Path -Path $Path ) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.IOException]::new("Settings file '$( $Path )' already exists"),
            "SettingsFileExists", [System.Management.Automation.ErrorCategory]::ResourceExists, $Path))
    }
    $folder = Split-Path -Path $Path -Parent
    If ( $folder ) {
        [void](New-Item -Path $folder -ItemType Directory -Force)
    }
    Copy-Item -Path "$( $Script:moduleRoot )/settings.example.yaml" -Destination $Path -PassThru

}
