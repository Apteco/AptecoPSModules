# Rotates the SystemMonitor logfile and the WriteLog logfiles in logRotation.files with
# WriteLog's Invoke-LogfileRotation: name.log -> name.1.log ... name.<keep>.log
# Also deletes the sent logs of single runs (runlogs folder next to the SystemMonitor log) after 30 days

$keep = 8
If ( $null -ne $Settings.logRotation.keep ) {
    $keep = [int]$Settings.logRotation.keep
}

$files = @( Get-Logfile ) + @( $Settings.logRotation.files ) | Where-Object { -not [String]::IsNullOrWhiteSpace($_) }

# Errors per file (e.g. locked by a running process) fail this check, the other files are still rotated
$files | Invoke-LogfileRotation -Keep $keep -ErrorAction SilentlyContinue -ErrorVariable rotationErrors
"Rotated $( @( $files ).Count - $rotationErrors.Count ) of $( @( $files ).Count ) logfile(s), keeping $( $keep ) copies"

$runLogs = Join-Path -Path ( Split-Path -Path ( Get-Logfile ) -Parent ) -ChildPath "runlogs"
Get-ChildItem -Path $runLogs -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^(Daily|Weekly)_\d{14}\.log$' -and $_.LastWriteTime -lt [DateTime]::Now.AddDays(-30) } |
    Remove-Item -Force

If ( $rotationErrors.Count -gt 0 ) {
    throw ( $rotationErrors.Exception.Message -join "; " )
}
