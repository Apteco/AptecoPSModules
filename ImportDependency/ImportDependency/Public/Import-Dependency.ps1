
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
        [Switch]$KeepLogfile = $false           # Flag to log warnings, but not put redirect to the host

        ,[Parameter(Mandatory=$false)][ValidateNotNullOrEmpty()]
        [Switch]$RedirectAssemblies = $false    # Register an AssemblyResolve handler that tolerates differing assembly versions

    )

    Begin {

        # Set explicitely verbose output and remember it
        If ( $SuppressWarnings -ne $true -and $PSBoundParameters["Verbose"].IsPresent -eq $true -and $PSBoundParameters["Verbose"] -eq $True) {
            $originalVerbosity = $VerbosePreference
            $VerbosePreference = 'Continue'
        }

        Write-Verbose "Trying to update background job for modules"
        Update-BackgroundJob

        Write-Verbose "Proceeding with start settings"

        #-----------------------------------------------
        # START
        #-----------------------------------------------

        $processStart = [datetime]::now
        $getLogfile = Get-Logfile
        If ( $KeepLogfile -eq $false -and $null -ne $getLogfile ) {
            $currentLogfile = Get-Logfile
            $logfile = ".\dependencies_import.log"
            $logfileAbsolute = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($logfile)
            Set-Logfile -Path $logfileAbsolute
            Write-Log -message "----------------------------------------------------" -Severity VERBOSE
            Write-Log -Message "Changed logfile from '$( $currentLogfile )' to '$( $logfileAbsolute )'"
        } else {
            $logfile = ".\dependencies_import.log"
            Set-Logfile -Path $logfile
            Write-Log -message "----------------------------------------------------" -Severity VERBOSE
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

            Add-Type -Language CSharp -TypeDefinition @"
            using System;
            using System.Runtime.InteropServices;

            public static class Kernel32 {
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern IntPtr LoadLibrary(string lpFileName);
                public static string GetError() { return Marshal.GetLastWin32Error().ToString(); }
                public static bool GetEnv() { return Environment.Is64BitProcess; }
            }
"@

            $kernel32Loaded = $true

            # Log Kernel32 environment
            Write-Log -Message "[kernel32] is 64bit: $( [Kernel32]::GetEnv() )"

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
        $runtimePossibleSuccessCounter = 0
        $runtimeFailureCounter = 0

        If ( $LocalPackage.Count -gt 0 -or $GlobalPackage.Count -gt 0 -or $LoadWholePackageFolder -eq $true) {

            Write-Log -message "Loading libs..."
            Write-Log -message "Using libs in this order: $( $Script:frameworkPreference -join ", " )"

            # Load the packages we can find
            If ( $LocalPackage.Count -gt 0 -or $LoadWholePackageFolder -eq $true) {
                $libPathToCheck = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LocalPackageFolder)
                Write-Log "Checking path '$( $libPathToCheck )' for local packages"
                $localPackages =  Get-LocalPackage -NugetRoot $libPathToCheck
            }
            $globalPackages = $Script:installedGlobalPackages #PackageManagement\Get-Package -ProviderName NuGet # TODO This can be replaced with Get-PSEnvironment

            # Filter the packages
            $packagesToLoad = [System.Collections.ArrayList]@()
            $packagesToLoad.AddRange( @( $globalPackages | Where-Object { $_.Id -in $GlobalPackage } ))

            # Decide whether to load all local packages or just a selection
            If ( $LoadWholePackageFolder -eq $true ) {
                $packagesToLoad.AddRange( @( $localPackages ))
            } else {
                $packagesToLoad.AddRange( @($localPackages | Where-Object { $_.Id -in $LocalPackage } ))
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

                # This is the whole path to the nupkg, but we can use the parent directory
                $pkg = $_
                $package = Get-Item -Path $_.Path

                Write-Verbose "Loading '$( $pkg.Id )'"

                # Counters
                $packageLoaded = 0
                $loadError = 0

                # Check the package ref folder
                If ( ( Test-Path -Path "$( $package.FullName )/ref" ) -eq $true ) {
                    $dotnetFolder = $null
                    # Get-BestReferencePath throws (rather than writing a non-terminating error) when
                    # no folder matches, e.g. a package whose /ref only contains NuGet's "_._" empty-TFM
                    # placeholder convention (no actual managed assembly for any declared TFM) -- without
                    # the try/catch here, that throw would abort this whole foreach loop, silently
                    # leaving every later package (including this one's own /lib and /runtimes) unloaded
                    try {
                        $dotnetFolder = Get-BestReferencePath -PackageRoot $package.FullName -ErrorAction Stop
                    } catch {
                        $dotnetFolder = $null
                    }
                    If ( $null -ne $dotnetFolder ) {
                        If ( (Test-Path -Path $dotnetFolder)  -eq $true -and $packageLoaded -eq 0) {
                            Get-ChildItem -Path $dotnetFolder -Filter "*.dll" | ForEach-Object {
                                $f = $_
                                #"Loading $( $f.FullName )"
                                try {
                                    Write-Verbose -Message "  Loading package ref '$( $f.FullName )'"
                                    If( $Script:isCore ) {
                                        # For PowerShell Core use Add-Type first
                                        Add-Type -Path $f.FullName -ErrorAction Stop | Out-Null
                                    } else {
                                        [void][Reflection.Assembly]::LoadFile($f.FullName)
                                    }
                                    $packageLoaded = 1
                                    #"Loaded $( $dotnetFolder )"
                                } catch {
                                    Write-Verbose -Message "  Failed! Loading package ref '$( $f.FullName )'"
                                    $loadError = 1
                                }
                            }
                        }
                    } else {
                        Write-Verbose -Message "  No compatible framework found in '$( $package.FullName )/ref' for reference $( $Script:frameworkPreference -join ',' )"
                        $loadError = 1
                    }

                }


                # Check the package lib folder
                if ( ( Test-Path -Path "$( $package.FullName )/lib" ) -eq $true -and $packageLoaded -eq 0) {
                    $dotnetFolder = $null
                    # Same as Get-BestReferencePath above: Get-BestFrameworkPath throws when no /lib
                    # subfolder has an actual .dll (e.g. a runtime-only package like SQLitePCLRaw.lib.e_sqlite3,
                    # whose /lib TFM folders only contain NuGet's "_._" placeholder) -- catch it here so this
                    # one package's missing managed assembly doesn't abort loading every other package
                    try {
                        $dotnetFolder = Get-BestFrameworkPath -PackageRoot $package.FullName -ErrorAction Stop
                    } catch {
                        $dotnetFolder = $null
                    }
                    If ( $null -ne $dotnetFolder ) {
                        If ( (Test-Path -Path $dotnetFolder)  -eq $true -and $packageLoaded -eq 0) {
                            Get-ChildItem -Path $dotnetFolder -Filter "*.dll" | ForEach-Object {
                                $f = $_
                                #"Loading $( $f.FullName )"
                                try {
                                    Write-Verbose -Message "  Loading package lib '$( $f.FullName )'"
                                    If( $Script:isCore ) {
                                        # For PowerShell Core use Add-Type first
                                        Add-Type -Path $f.FullName -ErrorAction Stop | Out-Null
                                    } else {
                                        [void][Reflection.Assembly]::LoadFile($f.FullName)
                                    }
                                    $packageLoaded = 1
                                    #"Loaded $( $dotnetFolder )"
                                } catch {
                                    Write-Verbose -Message "  Failed! Loading package lib '$( $f.FullName )'"
                                    $loadError = 1
                                }
                            }
                        }
                    } else {
                        Write-Verbose -Message "  No compatible framework found in '$( $package.FullName )/lib' for reference $( $Script:frameworkPreference -join ',' )"
                        $loadError = 1
                    }

                }

                # Output the current status
                If ($packageLoaded -eq 1) {
                    $successCounter += 1
                    #"OK lib/ref $( $f.fullname )"
                } elseif ($loadError -eq 1) {
                    #"ERROR lib/ref $( $f.fullname )"
                    $failureCounter += 1
                } else {
                    #$notLoadedCounter += 1
                    #"Not loaded lib/ref $( $package.fullname )"
                }


                # Check the runtimes folder
                $runtimeLoaded = 0
                $runtimePossiblyLoaded = 0
                $runtimeLoadError = 0
                #$useKernel32 = 0
                if ( ( Test-Path -Path "$( $package.FullName )/runtimes" ) -eq $true -and $runtimeLoaded -eq 0) {
                    $runtimeFolder = $null
                    $noCompatibleRuntime = $false
                    # Get-BestRuntimePath throws when no runtimes/ subfolder matches this platform, and
                    # -ErrorAction SilentlyContinue does not stop a throw -- it aborted this whole loop,
                    # leaving every later package unloaded. A package without a runtime for this platform
                    # is normal (e.g. System.Threading 4.3.0 only ships runtimes/aot), and its lib/ part
                    # was already handled above, so skip only the runtime part and do not count it as failed.
                    try {
                        $runtimeFolder = Get-BestRuntimePath -PackageRoot $package.FullName -ErrorAction Stop
                    } catch {
                        $runtimeFolder = $null
                        $noCompatibleRuntime = $true
                        Write-Verbose -Message "  $( $_.Exception.Message )"
                    }
                    If ( $noCompatibleRuntime -eq $true ) {
                        # Nothing to load for this platform
                    } elseif ( $null -ne $runtimeFolder ) {
                        Write-Verbose -Message "  Found compatible runtime in '$( $package.FullName )/runtimes'"
                        If ( (Test-Path -Path $runtimeFolder) -eq $true -and $runtimeLoaded -eq 0) {                            
                            Get-ChildItem -Path $runtimeFolder -Include "*.so","*.dll","*.dylib" -Recurse | ForEach-Object {
                                $f = $_
                                #"Loading $( $f.FullName )"
                                try {
                                    Write-Verbose -Message "  Loading package runtime '$( $f.FullName )'"
                                    If( $Script:isCore -eq $True ) {
                                        # For PowerShell Core use NativeLibrary Load
                                        [void][System.Runtime.InteropServices.NativeLibrary]::Load($f.FullName)
                                    } else {
                                        # For Windows PowerShell use LoadFile
                                        [void][Reflection.Assembly]::LoadFile($f.FullName)
                                    }
                                    $runtimeLoaded = 1
                                    #"Loaded $( $dotnetFolder )"
                                } catch [System.BadImageFormatException] {
                                    # LoadFile only works for managed assemblies -- a native library (like
                                    # duckdb.dll) always lands here on Windows PowerShell/.NET Framework, so
                                    # fall back to the real Win32 LoadLibrary via kernel32, if it was defined.
                                    If ( $kernel32Loaded -eq $true ) {

                                        # The returned handle was previously discarded ([void]) and success was
                                        # assumed unconditionally ("possibly loaded") -- but LoadLibrary can fail
                                        # silently, e.g. a freshly-extracted DLL still momentarily locked by
                                        # Windows Defender's real-time scan (confirmed in a clean Windows Sandbox:
                                        # the very same file, same LoadLibrary call, succeeded a few seconds
                                        # later -- a first attempt at 3 retries / ~2s total was still too short
                                        # for a scan on a resource-constrained sandbox VM). Check the handle for
                                        # real, and retry with exponential backoff (same shape as Add-JobLog's
                                        # retry-on-locked-database logic) before giving up.
                                        $handle = [IntPtr]::Zero
                                        $kernelAttempt = 0
                                        $kernelMaxAttempts = 10
                                        $kernelDelayMs = 200
                                        do {
                                            $kernelAttempt += 1
                                            $handle = [Kernel32]::LoadLibrary($f.FullName)
                                            If ( $handle -eq [IntPtr]::Zero -and $kernelAttempt -lt $kernelMaxAttempts ) {
                                                Start-Sleep -Milliseconds $kernelDelayMs
                                                # Exponential backoff, capped at 3s
                                                $kernelDelayMs = [Math]::Min($kernelDelayMs * 2, 3000)
                                            }
                                        } while ( $handle -eq [IntPtr]::Zero -and $kernelAttempt -lt $kernelMaxAttempts )

                                        If ( $handle -ne [IntPtr]::Zero ) {
                                            Write-Verbose -Message "  Loaded package runtime '$( $f.FullName )' via kernel32 LoadLibrary (attempt $( $kernelAttempt ))"
                                            $runtimeLoaded = 1
                                        } else {
                                            Write-Log -Severity "WARNING" -Message "Failed to load package runtime '$( $f.FullName )' via kernel32 after $( $kernelAttempt ) attempt(s). Last kernel32 error: $( [Kernel32]::GetError() )" -WriteToHostToo $writeToHost # Error list: https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-
                                            $runtimeLoadError = 1
                                        }

                                    } else {
                                        $runtimeLoadError = 1
                                    }
                                }  catch {
                                    $runtimeLoadError = 1
                                }
                            }
                        }
                    } else {
                        Write-Verbose -Message "  No compatible runtime found in '$( $package.FullName )/runtimes' for runtime $( $Script:runtimePreference -join ',' )"
                        $runtimeLoadError = 1
                    }

                }

                # Log stats
                If ( $runtimeLoaded -eq 1 ) {
                    $runtimeSuccessCounter += 1
                } elseif ( $runtimePossiblyLoaded -eq 1 ) {
                    $runtimePossibleSuccessCounter += 1
                } elseif ( $runtimeLoadError -eq 1 ) {
                    $runtimeFailureCounter += 1
                } else {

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
        Write-Log -Message "  Lib/ref loaded: $( $successCounter )"
        Write-Log -Message "  Lib/ref failed: $( $failureCounter )"
        Write-Log -Message "  Runtime loaded: $( $runtimeSuccessCounter )"
        Write-Log -Message "  Runtime possibly loaded: $( $runtimePossibleSuccessCounter )"
        Write-Log -Message "  Runtime failed: $( $runtimeFailureCounter )"


        #-----------------------------------------------
        # FINISHING
        #-----------------------------------------------

        $processEnd = [datetime]::now
        $processDuration = New-TimeSpan -Start $processStart -End $processEnd
        Write-Log -Message "Done! Needed $( [int]$processDuration.TotalSeconds ) seconds in total" #-Severity INFO

        Write-Log -Message "Logfile override: $( Get-LogfileOverride )"

        If ( $KeepLogfile -eq $false -and $null -ne $getLogfile -and '' -ne $getLogfile) {
            Write-Log -Message "Changing logfile back to '$( $currentLogfile )'"
            Set-Logfile -Path $currentLogfile
        }

        # Set explicitely verbose output back
        If ( $SuppressWarnings -ne $true -and $PSBoundParameters["Verbose"].IsPresent -eq $true -and $PSBoundParameters["Verbose"] -eq $True) {
            $VerbosePreference = $VerbosePreference
        }

    }

}