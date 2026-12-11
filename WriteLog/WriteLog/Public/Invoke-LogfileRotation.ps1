Function Invoke-LogfileRotation {

<#
.SYNOPSIS
    Rotates logfiles: the current file becomes name.1.log, older copies move up by one

.DESCRIPTION
    For every logfile the rotated copies are shifted (name.1.log -> name.2.log ...), the copy
    name.<Keep>.log is deleted and the current file is renamed to name.1.log. The next
    Write-Log then starts a new file. Empty or missing files are skipped.
    Without -Path or -All the main logfile ($Script:logfile) is rotated.

.PARAMETER Path
    One or more logfiles to rotate, also from the pipeline

.PARAMETER Keep
    Number of rotated copies to keep, default 7

.PARAMETER All
    Rotates all registered log files: the main logfile and all additional textfile log files

.EXAMPLE
    Invoke-LogfileRotation -Keep 4

.EXAMPLE
    "C:\Logs\a.log", "C:\Logs\b.log" | Invoke-LogfileRotation -Keep 10

.EXAMPLE
    Invoke-LogfileRotation -All

.NOTES
    Author:  florian.von.bracht@apteco.de

#>

    [cmdletbinding()]
    param(
       [Parameter(Mandatory=$false, ValueFromPipeline)][String[]]$Path = @()
      ,[Parameter(Mandatory=$false)][ValidateRange(1, 10000)][int]$Keep = 7
      ,[Parameter(Mandatory=$false)][Switch]$All
    )

    Begin {
        $files = [System.Collections.Generic.List[String]]::new()
    }

    Process {
        $Path | Where-Object { -not [String]::IsNullOrWhiteSpace($_) } | ForEach-Object { $files.Add($_) }
    }

    End {

        If ( $files.Count -eq 0 ) {
            $files.Add($Script:logfile)
            If ( $All ) {
                $Script:additionalLogs | Where-Object { $_.Type -eq "textfile" } | ForEach-Object { $files.Add($_.Options.Path) }
            }
        }

        foreach ( $file in $files ) {

            If ( ( Test-Path -Path $file -PathType Leaf ) -eq $false -or ( Get-Item -Path $file ).Length -eq 0 ) {
                Write-Verbose -Message "Skipping '$( $file )' - file does not exist or is empty."
                continue
            }

            $file = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($file)
            $folder = Split-Path -Path $file -Parent
            $baseName = [System.IO.Path]::GetFileNameWithoutExtension($file)
            $extension = [System.IO.Path]::GetExtension($file)

            try {
                # Only the copies 1..Keep are touched, so other files in the folder are never deleted
                $oldest = Join-Path $folder "$( $baseName ).$( $Keep )$( $extension )"
                If ( Test-Path -Path $oldest ) {
                    Remove-Item -Path $oldest -Force -ErrorAction Stop
                }
                for ( $i = $Keep - 1; $i -ge 1; $i-- ) {
                    $copy = Join-Path $folder "$( $baseName ).$( $i )$( $extension )"
                    If ( Test-Path -Path $copy ) {
                        Move-Item -Path $copy -Destination (Join-Path $folder "$( $baseName ).$( $i + 1 )$( $extension )") -Force -ErrorAction Stop
                    }
                }
                Move-Item -Path $file -Destination (Join-Path $folder "$( $baseName ).1$( $extension )") -Force -ErrorAction Stop
                Write-Verbose -Message "Rotated '$( $file )', keeping $( $Keep ) copies"
            } catch {
                # e.g. another process holds the file open; the other files are still rotated
                Write-Error -Message "Could not rotate '$( $file )': $( $_.Exception.Message )"
            }

        }

    }

}
