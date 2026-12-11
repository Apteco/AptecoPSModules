# Deletes Orbit log files older than orbitLogs.retentionDays (default 30)
# The folders and file names come from the Serilog "RollingFile" sinks (Args.pathFormat) in each
# orbitLogs.appSettingsFiles entry; only files matching that pattern are touched

If ( $null -eq $Settings.orbitLogs ) {
    "No orbitLogs section in the settings, skipped"
    return
}

$retentionDays = 30
If ( $null -ne $Settings.orbitLogs.retentionDays ) {
    $retentionDays = [int]$Settings.orbitLogs.retentionDays
}
$cutoff = [DateTime]::Today.AddDays(-$retentionDays)

# RollingFile sinks can sit directly in Serilog.WriteTo or nested, e.g. in an Async sink
function Get-RollingFilePathFormat {
    param($Node)
    If ( $Node -is [Array] ) {
        $Node | ForEach-Object { Get-RollingFilePathFormat -Node $_ }
    } elseif ( $Node -is [System.Management.Automation.PSCustomObject] ) {
        If ( $Node.Name -eq "RollingFile" -and $null -ne $Node.Args.pathFormat ) {
            $Node.Args.pathFormat
        }
        $Node.PSObject.Properties | ForEach-Object { Get-RollingFilePathFormat -Node $_.Value }
    }
}

foreach ( $appSettingsFile in $Settings.orbitLogs.appSettingsFiles ) {

    If ( (Test-Path -Path $appSettingsFile) -eq $false ) {
        "'$( $appSettingsFile )' not found, skipped"
        continue
    }

    # shortcut: Windows PowerShell 5.1 cannot parse appsettings.json with comments; run with pwsh when they have them
    $appSettings = Get-Content -Path $appSettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json

    foreach ( $pathFormat in @( Get-RollingFilePathFormat -Node $appSettings | Select-Object -Unique ) ) {

        $folder = Split-Path -Path $pathFormat -Parent
        $filter = ( Split-Path -Path $pathFormat -Leaf ) -replace "\{[^}]+\}", "*"   # OrbitAPI-{Date}.txt -> OrbitAPI-*.txt

        If ( (Test-Path -Path $folder) -eq $false ) {
            "Log folder '$( $folder )' not found, skipped"
            continue
        }

        $oldFiles = @( Get-ChildItem -Path $folder -Filter $filter -File | Where-Object { $_.LastWriteTime -lt $cutoff } )
        $oldFiles | Remove-Item -Force
        "Deleted $( $oldFiles.Count ) file(s) '$( $filter )' older than $( $retentionDays ) days in '$( $folder )'"

    }

}
