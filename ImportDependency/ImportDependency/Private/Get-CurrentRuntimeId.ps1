
<#
.SYNOPSIS
Returns the current .NET runtime identifier for the running PowerShell process. Function written by chatGPT-5

.DESCRIPTION
Detects the .NET runtime version used by the current PowerShell session and returns a string such as "net6.0", "net5.0", or "net48".
#>
function Get-CurrentRuntimeId {
    [CmdletBinding()]
    param()

    $ver = [System.Environment]::Version
    # Windows PowerShell ($IsWindows does not exist there). .NET Framework 4.x always reports 4.0.30319, and
    # Windows PowerShell 5.1 runs on 4.8 -- the same assumption as the module's framework preference
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        return "net48"
    }
    # PowerShell 7+ runs on .NET (Core) – map major.minor to netX.Y
    return "net$($ver.Major).$($ver.Minor)"        # e.g. net6.0
}
