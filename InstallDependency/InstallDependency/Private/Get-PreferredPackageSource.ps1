Function Get-PreferredPackageSource {

    <#
    .SYNOPSIS
        Returns the package source to install from for one provider: the one named -PreferredName, otherwise the
        first one. Returns nothing when there is no source.
    .DESCRIPTION
        When the provider has no source at all, -Register is run first instead of prompting the user: a prompt
        hangs non-interactive/service/CI runs. A caller that wants another source can register it before calling
        Install-Dependency.
        The trust setting of the source is not changed, that would be a surprising side effect. The installs
        pass -Force, so an untrusted source does not prompt either.
    #>

    [CmdletBinding()]
    Param(
         [Parameter(Mandatory=$true)][String]$ProviderName
        ,[Parameter(Mandatory=$true)][String]$PreferredName
        ,[Parameter(Mandatory=$true)][ScriptBlock]$Register
    )

    $sources = @( Get-PackageSource -ProviderName $ProviderName )

    If ( $sources.Count -eq 0 ) {
        Write-Log -Message "No $( $ProviderName ) source registered -- registering '$( $PreferredName )' now" -Severity WARNING
        & $Register
        $sources = @( Get-PackageSource -ProviderName $ProviderName -ErrorAction SilentlyContinue )
    }

    If ( $sources.Count -eq 0 ) {
        Write-Log -Message "There is no $( $ProviderName ) source available" -Severity WARNING
        return
    }

    $source = @( @( $sources | Where-Object { $_.Name -eq $PreferredName } ) + $sources )[0]

    If ( $sources.Count -gt 1 ) {
        Write-Log -Message "Multiple $( $ProviderName ) sources found -- using '$( $source.Name )'" -Severity VERBOSE
    }

    If ( $source.IsTrusted -eq $false ) {
        Write-Log -Message "Source '$( $source.Name )' is not marked trusted; installing with -Force so it does not prompt. Run 'Set-PackageSource -Name ""$( $source.Name )"" -Trusted' to silence this." -Severity VERBOSE
    }

    $source

}
