# Watches WriteLog logfiles (logWatch.files, wildcards allowed) and fails with the new WARNING/ERROR
# lines since the last run, so they are sent to the notification group
# The read position per file is kept in logwatch_state.json next to the SystemMonitor log. A file seen
# for the first time is only read from its current end, so old entries do not trigger a notification
# The SystemMonitor log itself is skipped, otherwise every report would trigger the next one

If ( $null -eq $Settings.logWatch ) {
    "No logWatch section in the settings, skipped"
    return
}

$severities = @( "WARNING", "ERROR" )
If ( $null -ne $Settings.logWatch.severities ) {
    $severities = @( $Settings.logWatch.severities )
}
# WriteLog's default format separates the fields with tabs: TIMESTAMP PROCESSID SEVERITY MESSAGE
$pattern = "\t($( $severities -join '|' ))\t"
$maxLines = 20

$ownLog = [System.IO.Path]::GetFullPath(( Get-Logfile ))
$stateFile = Join-Path -Path ( Split-Path -Path $ownLog -Parent ) -ChildPath "logwatch_state.json"
$state = @{}
$previousRun = $null
If ( Test-Path -Path $stateFile ) {
    $previousRun = ( Get-Item -Path $stateFile ).LastWriteTime
    ( Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json ).PSObject.Properties | ForEach-Object { $state[$_.Name] = [long]$_.Value }
}

$files = @( $Settings.logWatch.files | ForEach-Object { Resolve-Path -Path $_ -ErrorAction SilentlyContinue } | ForEach-Object { [System.IO.Path]::GetFullPath($_.ProviderPath) } | Where-Object { $_ -ne $ownLog } | Select-Object -Unique )
$found = [System.Collections.Generic.List[String]]::new()

foreach ( $file in $files ) {

    $item = Get-Item -Path $file
    $length = $item.Length

    If ( $state.ContainsKey($file) -eq $false ) {
        If ( $null -ne $previousRun -and $item.CreationTime -gt $previousRun ) {
            # Created since the last run, e.g. the log of a new day: all of it is new
            $state[$file] = 0
            "Watching new '$( $file )' from its start"
        } else {
            # There before the watcher knew it: its old entries are not news
            $state[$file] = $length
            "Watching '$( $file )' from now on"
            continue
        }
    }

    # shortcut: a smaller file counts as rotated/resized and is read from the start; a rotated file that already grew past the old position is missed until then
    $offset = $state[$file]
    If ( $length -lt $offset ) {
        $offset = 0
    }
    If ( $length -eq $offset ) {
        continue
    }

    # Share ReadWrite, as WriteLog may be writing to the file right now
    $stream = [System.IO.FileStream]::new($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        [void]$stream.Seek($offset, [System.IO.SeekOrigin]::Begin)
        $buffer = [byte[]]::new($length - $offset)
        $read = $stream.Read($buffer, 0, $buffer.Length)
    } finally {
        $stream.Dispose()
    }

    # Only complete lines; a line still being written is read with the next run
    $complete = [Array]::LastIndexOf($buffer, [byte]10, $read - 1)
    If ( $complete -lt 0 ) {
        continue
    }
    $state[$file] = $offset + $complete + 1

    [System.Text.Encoding]::UTF8.GetString($buffer, 0, $complete + 1) -split "\r?\n" | Where-Object { $_ -match $pattern } | ForEach-Object {
        $found.Add("$( Split-Path -Path $file -Leaf ): $( $_ )")
    }

}

# Only the files still watched, so deleted dated logs do not pile up in the state
$newState = @{}
foreach ( $file in $files ) {
    $newState[$file] = $state[$file]
}
$newState | ConvertTo-Json | Set-Content -Path $stateFile -Encoding UTF8
"Scanned $( $files.Count ) logfile(s), $( $found.Count ) new $( $severities -join '/' ) line(s)"

If ( $found.Count -gt 0 ) {
    $more = ""
    If ( $found.Count -gt $maxLines ) {
        $more = "`n... and $( $found.Count - $maxLines ) more"
    }
    throw "$( $found.Count ) new $( $severities -join '/' ) line(s):`n$( ( $found | Select-Object -First $maxLines ) -join "`n" )$( $more )"
}
