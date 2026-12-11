# Rotates the SystemMonitor logfile and the WriteLog logfiles in logRotation.files with
# WriteLog's Invoke-LogfileRotation: name.log -> name.1.log ... name.<keep>.log

$keep = 8
If ( $null -ne $Settings.logRotation.keep ) {
    $keep = [int]$Settings.logRotation.keep
}

$files = @( Get-Logfile ) + @( $Settings.logRotation.files ) | Where-Object { -not [String]::IsNullOrWhiteSpace($_) }

# Errors per file (e.g. locked by a running process) fail this check, the other files are still rotated
$files | Invoke-LogfileRotation -Keep $keep -ErrorAction SilentlyContinue -ErrorVariable rotationErrors
"Rotated $( @( $files ).Count - $rotationErrors.Count ) of $( @( $files ).Count ) logfile(s), keeping $( $keep ) copies"
If ( $rotationErrors.Count -gt 0 ) {
    throw ( $rotationErrors.Exception.Message -join "; " )
}
