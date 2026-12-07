function Install-NuGetPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackageId,

        [Parameter(Mandatory = $false)]
        [string]$Version = "",

        [Parameter(Mandatory = $false)]
        [string]$OutputDir = "./lib",

        [Parameter(Mandatory = $false)]
        [switch]$KeepPackage = $false
    )

    # Resolve latest stable version if not specified. The index lists pre-releases too (sorted ascending),
    # so its last entry can be e.g. a 10.0.0-rc.1
    if (-not $Version) {
        $indexUrl = "https://api.nuget.org/v3-flatcontainer/$($PackageId.ToLower())/index.json"
        $index = Invoke-RestMethod -Uri $indexUrl
        $Version = @( $index.versions | Where-Object { $_ -notmatch '-' } )[-1]
        if (-not $Version) {
            throw "No stable version of $PackageId found on nuget.org. Pass -Version to install a pre-release."
        }
    }

    $pkgId    = $PackageId.ToLower()
    $Version  = $Version.ToLower()      # The flat container only serves lowercase ids and versions
    $url      = "https://api.nuget.org/v3-flatcontainer/$pkgId/$Version/$pkgId.$Version.nupkg"
    $outFile  = Join-Path $OutputDir "$pkgId.$Version.nupkg"
    $unzipDir = Join-Path $OutputDir "$pkgId.$Version"
    $zipFile  = "$unzipDir.zip"         # Expand-Archive on Windows PowerShell 5.1 only accepts the .zip extension

    New-Item -Path $OutputDir -ItemType Directory -Force | Out-Null

    # Without this, Windows PowerShell 5.1 redraws the progress bar per chunk, which makes big downloads very slow
    $ProgressPreference = 'SilentlyContinue'

    Write-Verbose "Downloading $PackageId $Version ..."
    Invoke-WebRequest -Uri $url -OutFile $zipFile -UseBasicParsing

    Write-Verbose "Extracting to $unzipDir ..."
    Expand-Archive -Path $zipFile -DestinationPath $unzipDir -Force

    if ($KeepPackage) {
        Move-Item -Path $zipFile -Destination $outFile -Force
    } else {
        Write-Verbose "Removing $zipFile ..."
        Remove-Item -Path $zipFile -Force
    }

    Write-Verbose "Done: $unzipDir"
    return $unzipDir

}