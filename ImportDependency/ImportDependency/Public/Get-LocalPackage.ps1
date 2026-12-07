
Function Get-LocalPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]
        [String[]]$NugetRoot   # e.g. "$HOME\.nuget\packages\myPkg\1.0.0"
    )

    begin {

        $existing = $NugetRoot | Where-Object { Test-Path $_ }

    }

    process {

        $existing | ForEach-Object {

            Get-ChildItem -Path $_ -Recurse -File | Where-Object { $_.Extension -in ".nuspec", ".nupkg" } | Group-Object DirectoryName | ForEach-Object {

                # The global cache keeps both files per package: read it once, from the .nuspec, which is cheaper than the zip
                $pkgFolder = $_.Name
                $file = $_.Group | Sort-Object { $_.Extension -ne ".nuspec" } | Select-Object -First 1

                $meta = $null
                If ( $file.Extension -eq ".nuspec" ) {

                    [xml]$xml = Get-Content -Path $file.FullName -Raw
                    $meta = $xml.package.metadata
                    $source = "nuspec"

                } else {

                    # Read the nuspec inside the zip. Always close the zip, an open one locks the .nupkg
                    $zip = [System.IO.Compression.ZipFile]::OpenRead($file.FullName)
                    try {
                        $entry = $zip.Entries | Where-Object { $_.FullName -like "*.nuspec" } | Select-Object -First 1
                        If ( $null -ne $entry ) {
                            $reader = [System.IO.StreamReader]::new($entry.Open())
                            try {
                                [xml]$xml = $reader.ReadToEnd()
                            } finally {
                                $reader.Dispose()
                            }
                            $meta = $xml.package.metadata
                            $source = "zip"
                        }
                    } finally {
                        $zip.Dispose()
                    }

                }

                If ( $null -ne $meta ) {

                    $sizeBytes = ( Get-ChildItem -Path $pkgFolder -Recurse -File | Measure-Object Length -Sum ).Sum

                    [PSCustomObject]@{
                        Id          = $meta.id
                        Version     = $meta.version
                        Description = $meta.description
                        Authors     = $meta.authors
                        Path        = $pkgFolder   # the package folder, not the .nupkg file -- Install-Package -Destination extracts lib/ref/runtimes as siblings of the kept .nupkg
                        Source      = $source
                        SizeMB      = [math]::Round(($sizeBytes / 1MB), 2)
                    }

                }

            }
        }

    }

}
