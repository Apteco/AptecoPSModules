# Deletes files older than retentionDays (default 30) in the log folder of every FastStats system in faststatsBuilds.
# Only files with a date (8 digits, e.g. fs32svrMsg20261206-0000.log, -20261206-034143.log, DB01-20261206.xml) in
# their name are touched; files like build_log.txt, DataBuilderLog.txt or designer.xml are kept even when they are old,
# so the evidence of the last build stays when builds stopped

If ( $null -eq $Settings.faststatsBuilds ) {
    "No faststatsBuilds section in the settings, skipped"
    return
}

$errors = [System.Collections.Generic.List[String]]::new()

foreach ( $build in @( $Settings.faststatsBuilds ) ) {

    $logFolder = If ( $build.logFolder ) { $build.logFolder } else { "C:\FastStats\Build\$( $build.system )\log" }
    $retentionDays = If ( $null -ne $build.retentionDays ) { [int]$build.retentionDays } else { 30 }
    $cutoff = [DateTime]::Today.AddDays(-$retentionDays)

    If ( ( Test-Path -Path $logFolder ) -eq $false ) {
        "'$( $logFolder )' not found, skipped"
        continue
    }

    $oldFiles = @( Get-ChildItem -Path $logFolder -File | Where-Object { $_.Name -match '\d{8}' -and $_.LastWriteTime -lt $cutoff } )
    $oldFiles | Remove-Item -Force -ErrorAction SilentlyContinue -ErrorVariable deleteErrors
    $deleteErrors | ForEach-Object { $errors.Add($_.Exception.Message) }
    "Deleted $( $oldFiles.Count - @( $deleteErrors ).Count ) dated file(s) older than $( $retentionDays ) days in '$( $logFolder )'"

}

If ( $errors.Count -gt 0 ) {
    throw "$( $errors.Count ) file(s) could not be deleted: $( ( $errors | Select-Object -First 5 ) -join '; ' )"
}
