
#-----------------------------------------------
#region: VERBOSE OUTPUT
#-----------------------------------------------

param(
    [bool]$Verbose = $false
)

If ( $Verbose -eq $true ) {
    $previousVerbosePreference = $VerbosePreference
    $VerbosePreference = "Continue"
} else {
    $VerbosePreference = "SilentlyContinue"
}

#endregion: VERBOSE OUTPUT


#-----------------------------------------------
#region: NOTES
#-----------------------------------------------

<#

Inspired by Tutorial of RamblingCookieMonster in
http://ramblingcookiemonster.github.io/Building-A-PowerShell-Module/
and
https://github.com/RamblingCookieMonster/PSStackExchange/blob/db1277453374cb16684b35cf93a8f5c97288c41f/PSStackExchange/PSStackExchange.psm1

The PSModulePath/PATH clean-up and the environment checks (elevation, architecture, installed modules
and packages) are done by ImportDependency, which is a RequiredModule and so is always loaded first.
Install-Dependency gets them from Get-PSEnvironment.

#>

#endregion: NOTES


#-----------------------------------------------
# OS CHECK
#-----------------------------------------------

Write-Verbose "Checking the Core and OS"

$preCheckisCore = $PSVersionTable.Keys -contains "PSEdition" -and $PSVersionTable.PSEdition -eq 'Core'

# Check the operating system, if Core
if ($preCheckisCore -eq $true) {
    If ( $IsWindows -eq $true ) {
        $preCheckOs = "Windows"
    } elseif ( $IsLinux -eq $true ) {
        $preCheckOs = "Linux"
    } elseif ( $IsMacOS -eq $true ) {
        $preCheckOs = "MacOS"
    } else {
        throw "Unknown operating system"
    }
} else {
    $preCheckOs = "Windows"
}

# Windows PowerShell 5.1 on older servers does not offer TLS 1.2 by default, which nuget.org and
# Microsoft's download servers require (Install-NuGetPackage, Install-VcRedist)
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12


#-----------------------------------------------
# LOAD PUBLIC AND PRIVATE FUNCTIONS
#-----------------------------------------------

Write-Verbose "Loading public and private functions"

$Public  = @( Get-ChildItem -Path "$( $PSScriptRoot )/Public/*.ps1" -ErrorAction SilentlyContinue )
$Private = @( Get-ChildItem -Path "$( $PSScriptRoot )/Private/*.ps1" -ErrorAction SilentlyContinue )

# dot source the files
@( $Public + $Private ) | ForEach-Object {
    $import = $_
    Write-Verbose "Load function $( $import.fullname )"
    Try {
        . $import.fullname
    } Catch {
        Write-Error -Message "Failed to import function $( $import.fullname ): $( $_ )"
    }
}


#-----------------------------------------------
# SET SOME VARIABLES ONLY VISIBLE TO MODULE AND FUNCTIONS
#-----------------------------------------------

New-Variable -Name os -Value $preCheckOs -Scope Script -Force    # Operating system name (Windows, Linux, MacOS)


#-----------------------------------------------
# MAKE PUBLIC FUNCTIONS PUBLIC
#-----------------------------------------------

Write-Verbose "Exporting public functions"

Export-ModuleMember -Function $Public.Basename


#-----------------------------------------------
# SET THE VERBOSE PREFERENCE BACK TO THE ORIGINAL VALUE
#-----------------------------------------------

If ( $Verbose -eq $true ) {
    $VerbosePreference = $previousVerbosePreference
}
