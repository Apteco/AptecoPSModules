Function Write-KeyfileBytes {

<#
    Creates a NEW keyfile with the given bytes. The file is restricted to the current user
    at the moment it is created, so there is no window in which the key is readable with the
    default (inherited / umask) permissions.

    Windows: the file is created with a security descriptor whose DACL only grants the
             current user full control (inheritance disabled).
    Linux/macOS: the file is created with mode 600. On .NET versions without
             UnixCreateMode (PowerShell < 7.3) the empty file is created first, restricted
             with chmod 600 and only then filled.

    The file must not exist yet (FileMode CreateNew) - callers remove an existing file first.
#>

    param(
         [Parameter(Mandatory=$true)][String]$Path
        ,[Parameter(Mandatory=$true)][Byte[]]$Bytes
    )

    # Resolve relative paths against the PowerShell location, not the process working directory
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)

    $stream = $null
    Try {

        If ( $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows ) {

            $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                [System.Security.Principal.WindowsIdentity]::GetCurrent().Name,
                [System.Security.AccessControl.FileSystemRights]::FullControl,
                [System.Security.AccessControl.AccessControlType]::Allow
            )
            $fileSecurity = New-Object System.Security.AccessControl.FileSecurity
            $fileSecurity.SetAccessRuleProtection($true, $false)
            $fileSecurity.AddAccessRule($rule)

            If ( $PSVersionTable.PSEdition -eq 'Desktop' ) {
                $stream = New-Object System.IO.FileStream(
                    $fullPath,
                    [System.IO.FileMode]::CreateNew,
                    [System.Security.AccessControl.FileSystemRights]::Write,
                    [System.IO.FileShare]::None,
                    4096,
                    [System.IO.FileOptions]::None,
                    $fileSecurity
                )
            } else {
                $stream = [System.IO.FileSystemAclExtensions]::Create(
                    [System.IO.FileInfo]::new($fullPath),
                    [System.IO.FileMode]::CreateNew,
                    [System.Security.AccessControl.FileSystemRights]::Write,
                    [System.IO.FileShare]::None,
                    4096,
                    [System.IO.FileOptions]::None,
                    $fileSecurity
                )
            }

        } elseif ( $null -ne ( [System.IO.FileStreamOptions].GetProperty('UnixCreateMode') ) ) {

            $options = [System.IO.FileStreamOptions]::new()
            $options.Mode = [System.IO.FileMode]::CreateNew
            $options.Access = [System.IO.FileAccess]::Write
            $options.Share = [System.IO.FileShare]::None
            $options.UnixCreateMode = [System.IO.UnixFileMode]::UserRead -bor [System.IO.UnixFileMode]::UserWrite
            $stream = [System.IO.File]::Open($fullPath, $options)

        } else {

            # Older .NET: restrict the still empty file before writing the key into it
            $stream = [System.IO.File]::Open($fullPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            & chmod 600 $fullPath
            If ( $LASTEXITCODE -ne 0 ) {
                throw "Could not restrict the permissions of '$( $fullPath )' with chmod 600."
            }

        }

        $stream.Write($Bytes, 0, $Bytes.Length)
        $stream.Flush()

    } Finally {
        If ( $null -ne $stream ) {
            $stream.Dispose()
        }
    }

}
