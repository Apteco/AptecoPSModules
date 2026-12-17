Function Set-Store {
    [CmdletBinding()]
    param()

    Process {

        $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Script:defaultStorefile)
        $tempPath = "$( $path ).$( [guid]::NewGuid().ToString() ).tmp"

        # Stamp the modification time right before writing
        $Script:store.lastChange = [datetime]::Now.ToString("yyyyMMddHHmmss")

        try {

            # Write next to the store and swap afterwards, so there is always a complete store file
            ConvertTo-Json -InputObject $Script:store -Depth 99 | Set-Content -LiteralPath $tempPath -Encoding utf8 -ErrorAction Stop

            If ( Test-Path -LiteralPath $path ) {
                $backupPath = "$( $path ).$( [Datetime]::Now.ToString("yyyyMMddHHmmssffff") )"
                [System.IO.File]::Replace($tempPath, $path, $backupPath)
            } else {
                [System.IO.File]::Move($tempPath, $path)
            }

        } catch {
            Remove-Item -LiteralPath $tempPath -ErrorAction SilentlyContinue
            throw "Failed to save store to '$( $path )': $( $_.Exception.Message )"
        }

        # Keep the newest 10 backups, they contain old secrets
        $backupPattern = "^$( [regex]::Escape((Split-Path -Path $path -Leaf)) )\.\d{18}$"
        Get-ChildItem -LiteralPath (Split-Path -Path $path -Parent) -File |
            Where-Object { $_.Name -match $backupPattern } |
            Sort-Object -Property Name -Descending |
            Select-Object -Skip 10 |
            Remove-Item -ErrorAction SilentlyContinue

    }

}
