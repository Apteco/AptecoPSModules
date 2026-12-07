Function Resize-SingleLogfile {

    [cmdletbinding()]
    param(

       [Parameter(Mandatory=$true)]
       [String]$Path

       ,[Parameter(Mandatory=$true)]
       [int]$RowsToKeep

    )

    # No begin/process blocks on purpose: `return` must leave the whole function
    If ( ( Test-Path -Path $Path -IsValid ) -eq $false ) {
        Write-Error -Message "The path '$( $Path )' is invalid."
        return
    }

    If ( ( Test-Path -Path $Path ) -eq $false ) {
        Write-Verbose -Message "Skipping '$( $Path )' - file does not exist yet."
        return
    }

    # Temp file next to the log, so the final move is a rename on the same volume
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $tempFile = Join-Path -Path ( Split-Path -Path $Path -Parent ) -ChildPath "$( [guid]::newguid().toString() ).tmp"

    # Write only last lines to the new file
    Get-Content -Tail $RowsToKeep -Encoding utf8 -Path $Path | Set-Content -Path $tempFile -Encoding utf8

    # shortcut: lines other processes append between Get-Content and this move are lost, add a lock file if resize runs while others write
    Move-Item -Path $tempFile -Destination $Path -Force

    Write-Verbose -Message "Resized '$( $Path )' to last $( $RowsToKeep ) lines"

}
