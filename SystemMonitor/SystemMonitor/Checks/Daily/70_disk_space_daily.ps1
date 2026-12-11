# Appends today's size and free space of every local fixed drive to disk_space_daily.csv in the csv folder

# DriveType 3 = local fixed disk
$drives = @( Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType = 3" | ForEach-Object {
    [PSCustomObject]@{
        Drive  = $_.DeviceID
        SizeGB = [Math]::Round($_.Size / 1GB, 1)
        FreeGB = [Math]::Round($_.FreeSpace / 1GB, 1)
    }
} )

Add-CsvSnapshot -CsvFile (Join-Path -Path $csvFolder -ChildPath "disk_space_daily.csv") -Columns "Drive", "SizeGB", "FreeGB" -Rows $drives
