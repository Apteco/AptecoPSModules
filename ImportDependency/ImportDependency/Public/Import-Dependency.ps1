
Function Import-Dependency {

    <#
    .SYNOPSIS
        Imports modules and global/local packages. Local packages are loaded by default from the .\lib folder in the current directory
    .DESCRIPTION
        Module to import dependencies from the PowerShell Gallery and NuGet.

        Please make sure to have the Modules WriteLog and PowerShellGet (>= 2.2.4) installed.

    .EXAMPLE
        Import-Dependency -Module WriteLog, AptecoPSFramework
    .EXAMPLE
        Import-Dependency -GlobalPackage MailKit
    .EXAMPLE
        Import-Dependency -LocalPackage MimeKit, Mailkit
    .EXAMPLE
        Import-Dependency -LocalPackageFolder lib -LoadWholePackageFolder # the default is a lib subfolder, so that does not need to be used
    .EXAMPLE
        Import-Dependency -LocalPackage Npgsql, System.Memory, System.Text.Json -RedirectAssemblies # Windows PowerShell: tolerate differing assembly versions between packages

    .PARAMETER Module
        Array of modules to install on local machine via PowerShellGallery.
    .PARAMETER GlobalPackage
        Array of NuGet packages to install on local machine.
    .PARAMETER LocalPackage
        Array of NuGet packages to install in a subfolder of the current folder. Can be changed with parameter LocalPackageFolder.
    .PARAMETER LocalPackageFolder
        Folder name of the local package folder. Default is "lib".
    .PARAMETER InstallScriptAndModuleForCurrentUser
        By default, the modules and scripts will be installed for all users. If you want to install them only for the current user, then set this parameter to $true.
    .PARAMETER SuppressWarnings
        Flag to log warnings, but not put redirect to the host
    .PARAMETER KeepLogfile
        Keep logging into the caller's logfile. By default the function logs into .\dependencies_import.log and
        switches back to the caller's logfile when it is done.
    .PARAMETER RedirectAssemblies
        Registers a process-wide assembly redirect (see Register-AssemblyRedirect) before loading the packages.
        Needed on Windows PowerShell when packages were built against slightly different versions of a shared
        assembly like System.Memory, otherwise the first use fails with a FileNotFoundException. Harmless on pwsh.
    .NOTES
        Created by : gitfvb
    .LINK
        Project Site: https://github.com/Apteco/Install-Dependencies/tree/main/ImportDependency

    #>

    [CmdletBinding()]
    Param(

        #[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()][String[]]$Script = [Array]@()              # Define specific scripts you want to load -> not needed as PATH will be added

        [Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [String[]]$Module = [Array]@()              # Define specific modules you want to load

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [String[]]$GlobalPackage = [Array]@()       # Define specific global package to load

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [String[]]$LocalPackage = [Array]@()        # Define a specific local package to load

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [String]$LocalPackageFolder = "lib"         # Where to find local packages

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [Switch]$LoadWholePackageFolder = $false    # Load whole local package folder

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [Switch]$SuppressWarnings = $false           # Flag to log warnings, but not put redirect to the host

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [Switch]$KeepLogfile = $false           # Keep logging into the caller's logfile instead of dependencies_import.log

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [Switch]$RedirectAssemblies = $false    # Register an AssemblyResolve handler that tolerates differing assembly versions

    )

    Begin {

        #-----------------------------------------------
        # START
        #-----------------------------------------------

        $processStart = [datetime]::now

        # Without -KeepLogfile, log into dependencies_import.log and switch back to the caller's logfile in End
        $switchedLogfile = $false
        If ( $KeepLogfile -eq $false ) {
            $currentLogfile = Get-Logfile -WarningAction SilentlyContinue
            $currentLogfileOverride = Get-LogfileOverride
            $logfileAbsolute = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(".\dependencies_import.log")
            Set-Logfile -Path $logfileAbsolute
            $switchedLogfile = $true
            Write-Log -message "----------------------------------------------------" -Severity VERBOSE
            Write-Log -Message "Changed logfile from '$( $currentLogfile )' to '$( $logfileAbsolute )'"
        } else {
            Write-Log -message "----------------------------------------------------" -Severity VERBOSE
        }

        # Only global packages need the scan of the NuGet cache, which takes seconds
        If ( $GlobalPackage.Count -gt 0 ) {
            Write-Verbose "Updating the background scan for global packages"
            Update-BackgroundJob
        }

        # Remember the current processID
        $processId = Get-ProcessId

        $writeToHost = $true
        If ( $SuppressWarnings -eq $true ) {
            $writeToHost = $false
        }


        #-----------------------------------------------
        # DOING SOME CHECKS
        #-----------------------------------------------

        Write-Log -Message "Using PowerShell version $( $Script:psVersion ) and $( $Script:powerShellEdition ) edition"
        Write-Log -Message "Using OS: $( $Script:os )"
        Write-Log -Message "Using architecture: $( $Script:architecture )"

        # Check elevation
        if ($Script:os -eq "Windows") {
            Write-Log -Message "User: $( $Script:executingUser )"
            Write-Log -Message "Elevated: $( $Script:isElevated )"
        } else {
            Write-Log -Message "No user and elevation check due to OS"
        }

        # Check environment and process
        Write-Log -Message "OS is 64bit: $( $Script:is64BitOS )"
        Write-Log -Message "Process is 64bit: $( $Script:is64BitProcess )"


    }

    Process {


        #-----------------------------------------------
        # LOAD MODULES
        #-----------------------------------------------

        $modCount = 0
        $successfulModules = [Array]@()
        $failedModules = [Array]@()
        $Module | Where-Object { @("WriteLog", "ImportDependency") -notcontains $_ } | ForEach-Object {
            $mod = $_
            try {
                Write-Verbose "Loading $( $mod )"
                Import-Module -Name $mod -ErrorAction Stop
                $successfulModules += $mod
                $modCount += 1
            } catch {
                $failedModules += $mod
                Write-Warning -Message "Failed loading module '$( $mod )'" -Verbose #-Severity WARNING
            }
        }

        # Reset the process ID if another module loaded it
        Set-ProcessId -Id $processId

        Write-Log -Message "Loaded $( $modCount ) modules" #-Severity VERBOSE
        Write-Log -Message "  Success: $( $successfulModules -join ", " )" #-Severity VERBOSE
        Write-Log -Message "  Failed: $( $failedModules -join ", " )" #-Severity VERBOSE


        #-----------------------------------------------
        # LOAD KERNEL32 FOR ALTERNATIVE DLL LOADING
        #-----------------------------------------------

        $kernel32Loaded = $false
        If ( ( $LocalPackage.Count -gt 0 -or $GlobalPackage.Count -gt 0 -or $LoadWholePackageFolder -eq $true ) -and $Script:os -eq "Windows" ) {

            # Compiled once per process; Add-Type cannot redefine an existing type. Keep it C# 5 compatible for Windows PowerShell
            If ( $null -eq ( "ImportDependency.NativeLoader" -as [type] ) ) {
                Add-Type -Language CSharp -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace ImportDependency {
    public static class NativeLoader {
        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern IntPtr LoadLibraryExW(string lpFileName, IntPtr hFile, uint dwFlags);

        // LOAD_WITH_ALTERED_SEARCH_PATH: the DLL's own dependencies are also searched in its folder.
        // The error is read right after the call, before anything else can overwrite it.
        public static IntPtr Load(string path, out int error) {
            IntPtr handle = LoadLibraryExW(path, IntPtr.Zero, 0x00000008);
            error = handle == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
            return handle;
        }
    }
}
"@
            }

            $kernel32Loaded = $true

            # Log Kernel32 environment
            Write-Log -Message "[kernel32] is 64bit: $( [System.Environment]::Is64BitProcess )"

        }

        Write-Log "[kernel32] loaded: $( $kernel32Loaded )"


        #-----------------------------------------------
        # REGISTER ASSEMBLY REDIRECT
        #-----------------------------------------------

        # Registered before loading, so it is already in place for anything resolved during the load itself
        If ( $RedirectAssemblies -eq $true ) {
            Register-AssemblyRedirect
            Write-Log -Message "Registered assembly redirect for differing assembly versions"
        }


        #-----------------------------------------------
        # LOAD LIB FOLDER (DLLs AND ASSEMBLIES)
        #-----------------------------------------------

        Write-Log -Message "Using runtimes in this order: $( $Script:runtimePreference -join ", " )"

        $successCounter = 0
        $failureCounter = 0
        $runtimeSuccessCounter = 0
        $runtimeFailureCounter = 0

        If ( $LocalPackage.Count -gt 0 -or $GlobalPackage.Count -gt 0 -or $LoadWholePackageFolder -eq $true) {

            Write-Log -message "Loading libs..."
            Write-Log -message "Using libs in this order: $( $Script:frameworkPreference -join ", " )"

            # Load the packages we can find
            $localPackages = @()
            If ( $LocalPackage.Count -gt 0 -or $LoadWholePackageFolder -eq $true) {
                $libPathToCheck = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LocalPackageFolder)
                Write-Log "Checking path '$( $libPathToCheck )' for local packages"
                $localPackages = @( Get-LocalPackage -NugetRoot $libPathToCheck )
            }
            $globalPackages = $Script:installedGlobalPackages

            # Filter the packages
            $packagesToLoad = [System.Collections.ArrayList]@()
            $packagesToLoad.AddRange( @( $globalPackages | Where-Object { $_.Id -in $GlobalPackage } ))

            # Decide whether to load all local packages or just a selection
            If ( $LoadWholePackageFolder -eq $true ) {
                $packagesToLoad.AddRange( @( $localPackages ))
            } else {
                $packagesToLoad.AddRange( @($localPackages | Where-Object { $_.Id -in $LocalPackage } ))
            }

            # A requested package that is not there would otherwise only show up much later as "type not found"
            $localIds = @( $localPackages | ForEach-Object { $_.Id } )
            $globalIds = @( $globalPackages | ForEach-Object { $_.Id } )
            $LocalPackage | Where-Object { $_ -notin $localIds } | ForEach-Object {
                Write-Log -Severity WARNING -Message "Local package '$( $_ )' was not found in '$( $libPathToCheck )'" -WriteToHostToo $writeToHost
            }
            $GlobalPackage | Where-Object { $_ -notin $globalIds } | ForEach-Object {
                Write-Log -Severity WARNING -Message "Global package '$( $_ )' was not found" -WriteToHostToo $writeToHost
            }

            Write-Log -Message "There are $( $packagesToLoad.Count ) packages to load"

            # Collapse multiple versions of the same package Id (e.g. an edition-split DuckDB.NET
            # pair) down to the single version compatible with this PS edition, so only one of them
            # ever gets loaded into the process -- see Select-CompatiblePackage for why that matters
            $packagesToLoad = [System.Collections.ArrayList]@( Select-CompatiblePackage -Package $packagesToLoad )

            Write-Log -Message "After de-duplicating by package Id, there are $( $packagesToLoad.Count ) packages to load"

            # Load through the packages objects instead of going through the folders
            $i = 0
            $packagesToLoad | ForEach-Object {

                $pkg = $_
                $package = Get-Item -Path $_.Path

                Write-Verbose "Loading '$( $pkg.Id )'"

                # Counters
                $packageLoaded = 0
                $loadError = 0

                # Managed assemblies come from lib/<tfm>, or from the platform-specific build in runtimes/<rid>/lib/<tfm>.
                # ref/ is never loaded: it only holds compile-time stubs without code.
                $dotnetFolder = Get-BestManagedPath -PackageRoot $package.FullName
                If ( $null -ne $dotnetFolder ) {
                    Get-ChildItem -Path $dotnetFolder -Filter "*.dll" -File | ForEach-Object {
                        $f = $_
                        try {
                            Write-Verbose -Message "  Loading package lib '$( $f.FullName )'"
                            If( $Script:isCore ) {
                                # For PowerShell Core use Add-Type first
                                Add-Type -Path $f.FullName -ErrorAction Stop | Out-Null
                            } else {
                                [void][Reflection.Assembly]::LoadFile($f.FullName)
                            }
                            $packageLoaded = 1
                        } catch {
                            # pwsh already ships many System.* assemblies, and a package may have been loaded before.
                            # An assembly of that name being in the process is what the caller needs.
                            $loadException = $_.Exception.Message
                            $assemblyName = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
                            If ( @( [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq $assemblyName } ).Count -gt 0 ) {
                                Write-Verbose -Message "  Already loaded: '$( $assemblyName )'"
                                $packageLoaded = 1
                            } else {
                                Write-Verbose -Message "  Failed! Loading package lib '$( $f.FullName )': $( $loadException )"
                                $loadError = 1
                            }
                        }
                    }
                } elseif ( @( Get-ChildItem -Path (Join-Path $package.FullName "lib") -Filter "*.dll" -Recurse -File -ErrorAction SilentlyContinue ).Count -gt 0 ) {
                    # lib/ has assemblies, but none for this framework. A lib/ with only NuGet's "_._" placeholders
                    # (a runtime-only package like SQLitePCLRaw.lib.e_sqlite3) has nothing to load and is no failure.
                    Write-Verbose -Message "  No compatible framework found in '$( $package.FullName )/lib' for reference $( $Script:frameworkPreference -join ',' )"
                    $loadError = 1
                }

                # Output the current status
                If ($packageLoaded -eq 1) {
                    $successCounter += 1
                } elseif ($loadError -eq 1) {
                    $failureCounter += 1
                    Write-Log -Severity WARNING -Message "Could not load the assemblies of package '$( $pkg.Id )'" -WriteToHostToo $writeToHost
                }


                # Native libraries from runtimes/<rid>/native
                $runtimeLoaded = 0
                $runtimeLoadError = 0
                if ( ( Test-Path -Path "$( $package.FullName )/runtimes" ) -eq $true ) {
                    $runtimeFolder = $null
                    # A package without a native library for this platform is normal (e.g. System.Threading 4.3.0
                    # only ships runtimes/aot): its lib/ part was handled above, so it is not counted as failed
                    try {
                        $runtimeFolder = Get-BestRuntimePath -PackageRoot $package.FullName -ErrorAction Stop
                        Write-Verbose -Message "  Found compatible runtime in '$( $runtimeFolder )'"
                    } catch {
                        Write-Verbose -Message "  $( $_.Exception.Message )"
                    }
                    If ( $null -ne $runtimeFolder ) {
                        Get-ChildItem -Path (Join-Path $runtimeFolder "*") -Include "*.so","*.dll","*.dylib" -File | ForEach-Object {
                            $f = $_
                            Write-Verbose -Message "  Loading package runtime '$( $f.FullName )'"
                            If ( $Script:isCore -eq $True ) {
                                try {
                                    [void][System.Runtime.InteropServices.NativeLibrary]::Load($f.FullName)
                                    $runtimeLoaded = 1
                                } catch {
                                    Write-Log -Severity "WARNING" -Message "Failed to load package runtime '$( $f.FullName )': $( $_.Exception.Message )" -WriteToHostToo $writeToHost
                                    $runtimeLoadError = 1
                                }
                            } elseif ( $kernel32Loaded -eq $true ) {
                                # Windows PowerShell cannot load native libraries itself, so use kernel32. Retry only while
                                # the file is locked, e.g. by a virus scanner still reading a freshly extracted DLL (seen in
                                # Windows Sandbox: the same call succeeded seconds later). A wrong architecture (193) or a
                                # missing dependency (126) never goes away, so those fail at once.
                                $handle = [IntPtr]::Zero
                                $nativeError = 0
                                $kernelAttempt = 0
                                $kernelDelayMs = 200
                                do {
                                    $kernelAttempt += 1
                                    $handle = [ImportDependency.NativeLoader]::Load($f.FullName, [ref]$nativeError)
                                    # 5 access denied, 32 sharing violation, 33 lock violation
                                    $retry = ( $handle -eq [IntPtr]::Zero ) -and ( $nativeError -in @(5, 32, 33) ) -and ( $kernelAttempt -lt 10 )
                                    If ( $retry ) {
                                        Start-Sleep -Milliseconds $kernelDelayMs
                                        # Exponential backoff, capped at 3s
                                        $kernelDelayMs = [Math]::Min($kernelDelayMs * 2, 3000)
                                    }
                                } while ( $retry )

                                If ( $handle -ne [IntPtr]::Zero ) {
                                    Write-Verbose -Message "  Loaded package runtime '$( $f.FullName )' via kernel32 LoadLibraryEx (attempt $( $kernelAttempt ))"
                                    $runtimeLoaded = 1
                                } else {
                                    Write-Log -Severity "WARNING" -Message "Failed to load package runtime '$( $f.FullName )' via kernel32 after $( $kernelAttempt ) attempt(s). Error code: $( $nativeError )" -WriteToHostToo $writeToHost # Error list: https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-
                                    $runtimeLoadError = 1
                                }
                            } else {
                                $runtimeLoadError = 1
                            }
                        }
                    }
                }

                # Log stats
                If ( $runtimeLoaded -eq 1 ) {
                    $runtimeSuccessCounter += 1
                } elseif ( $runtimeLoadError -eq 1 ) {
                    $runtimeFailureCounter += 1
                }

                # Write progress (count first, so the last package reaches 100%)
                $i += 1
                Write-Progress -Activity "Package load in progress" -Status "$( [math]::Round($i/$packagesToLoad.Count*100) )% Complete:" -PercentComplete ([math]::Round($i/$packagesToLoad.Count*100))

            }

            # Close the progress bar, otherwise it stays visible at the top/bottom of the console for the rest of the session
            Write-Progress -Activity "Package load in progress" -Completed

        }

    }

    end {

        #-----------------------------------------------
        # STATUS
        #-----------------------------------------------

        Write-Log -Message "Load status:"
        Write-Log -Message "  Modules loaded: $( $modCount )" #-Severity VERBOSE
        Write-Log -Message "  Lib loaded: $( $successCounter )"
        Write-Log -Message "  Lib failed: $( $failureCounter )"
        Write-Log -Message "  Runtime loaded: $( $runtimeSuccessCounter )"
        Write-Log -Message "  Runtime failed: $( $runtimeFailureCounter )"


        #-----------------------------------------------
        # FINISHING
        #-----------------------------------------------

        $processEnd = [datetime]::now
        $processDuration = New-TimeSpan -Start $processStart -End $processEnd
        Write-Log -Message "Done! Needed $( [int]$processDuration.TotalSeconds ) seconds in total" #-Severity INFO

        Write-Log -Message "Logfile override: $( Get-LogfileOverride )"

        If ( $switchedLogfile -eq $true -and -not [String]::IsNullOrEmpty($currentLogfile) ) {
            Write-Log -Message "Changing logfile back to '$( $currentLogfile )'"
            Set-Logfile -Path $currentLogfile -DisableOverride:( $currentLogfileOverride -ne $true )
        }

    }

}