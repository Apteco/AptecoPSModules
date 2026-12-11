# Fails (and so notifies) when a local fixed drive has less than diskSpace.minFreeGB (default 20) free.
# A low drive is reported once and then again every remindHours (default 24) while it stays low,
# so a frequent schedule does not send a message every run. diskspace_state.json next to the
# SystemMonitor log remembers when each drive was reported last.

If ( $null -eq $Settings.diskSpace ) {
    "No diskSpace section in the settings, skipped"
    return
}

$minFreeGB = 20
If ( $null -ne $Settings.diskSpace.minFreeGB ) {
    $minFreeGB = [double]$Settings.diskSpace.minFreeGB
}
$remindHours = 24
If ( $null -ne $Settings.diskSpace.remindHours ) {
    $remindHours = [double]$Settings.diskSpace.remindHours
}

$stateFile = Join-Path -Path ( Split-Path -Path ([System.IO.Path]::GetFullPath(( Get-Logfile ))) -Parent ) -ChildPath "diskspace_state.json"
$lastReported = @{}
If ( Test-Path -Path $stateFile ) {
    ( Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json ).PSObject.Properties | ForEach-Object {
        $lastReported[$_.Name] = [DateTime]::new([long]$_.Value)   # ticks, as pwsh would turn date strings into DateTime on its own
    }
}

$now = [DateTime]::Now
$problems = [System.Collections.Generic.List[String]]::new()
$newState = @{}

# DriveType 3 = local fixed disk
foreach ( $disk in @( Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType = 3" ) ) {

    $freeGB = [Math]::Round($disk.FreeSpace / 1GB, 1)
    "$( $disk.DeviceID ) $( $freeGB ) GB free of $( [Math]::Round($disk.Size / 1GB, 1) ) GB"

    If ( $freeGB -ge $minFreeGB ) {
        continue
    }

    $last = $lastReported[$disk.DeviceID]
    If ( $null -ne $last -and $last -gt $now.AddHours(-$remindHours) ) {
        $newState[$disk.DeviceID] = $last.Ticks
        continue
    }

    $newState[$disk.DeviceID] = $now.Ticks
    $problems.Add("$( $disk.DeviceID ) only $( $freeGB ) GB free (limit $( $minFreeGB ) GB)")

}

# Drives that recovered drop out of the state, so they are reported at once when they get low again
$newState | ConvertTo-Json | Set-Content -Path $stateFile -Encoding UTF8

If ( $problems.Count -gt 0 ) {
    throw "Low disk space on $( $env:COMPUTERNAME ): $( $problems -join '; ' )"
}
