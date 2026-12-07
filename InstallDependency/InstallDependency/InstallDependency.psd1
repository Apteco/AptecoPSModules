
@{

# Script module or binary module file associated with this manifest.
RootModule = 'InstallDependency.psm1'

# Version number of this module.
ModuleVersion = '0.4.0'

# Supported PSEditions
# CompatiblePSEditions = @()

# ID used to uniquely identify this module
GUID = '0e50fec8-0b5d-4cca-88c0-20d7de4d4242'

# Author of this module
Author = 'florian.von.bracht@apteco.de'

# Company or vendor of this module
CompanyName = 'Apteco GmbH'

# Copyright statement for this module
Copyright = '(c) 2026 Apteco GmbH. All rights reserved.'

# Description of the functionality provided by this module
Description = 'Apteco PS Modules - PowerShell install dependencies

Module to install dependencies from PowerShell Gallery and NuGet.

Downloads and installs the latest versions of some modules and packages (saved in current folder or machine folder) from the PowerShell Gallery and NuGet.
'

# Minimum version of the PowerShell engine required by this module
PowerShellVersion = '5.1'

# Name of the PowerShell host required by this module
# PowerShellHostName = ''

# Minimum version of the PowerShell host required by this module
# PowerShellHostVersion = ''

# Minimum version of Microsoft .NET Framework required by this module. This prerequisite is valid for the PowerShell Desktop edition only.
# DotNetFrameworkVersion = ''

# Minimum version of the common language runtime (CLR) required by this module. This prerequisite is valid for the PowerShell Desktop edition only.
# ClrVersion = ''

# Processor architecture (None, X86, Amd64) required by this module
# ProcessorArchitecture = ''

# Modules that must be imported into the global environment prior to importing this module
RequiredModules = @(
    "WriteLog"
    @{ ModuleName = "ImportDependency"; ModuleVersion = "0.4.12" }   # 0.4.12: Get-PSEnvironment returns VcRedist live
)

# Assemblies that must be loaded prior to importing this module
# RequiredAssemblies = @()

# Script files (.ps1) that are run in the caller's environment prior to importing this module.
# ScriptsToProcess = @()

# Type files (.ps1xml) to be loaded when importing this module
# TypesToProcess = @()

# Format files (.ps1xml) to be loaded when importing this module
# FormatsToProcess = @()

# Modules to import as nested modules of the module specified in RootModule/ModuleToProcess
# NestedModules = @()

# Functions to export from this module, for best performance, do not use wildcards and do not delete the entry, use an empty array if there are no functions to export.
FunctionsToExport = @(
    "Install-Dependency"
    "Install-NuGetPackage"
    "Install-VcRedist"
    "Grant-LogonAsBatchRight"
)

# Cmdlets to export from this module, for best performance, do not use wildcards and do not delete the entry, use an empty array if there are no cmdlets to export.
CmdletsToExport = @() #'*'

# Variables to export from this module
VariablesToExport = @() #'*'

# Aliases to export from this module, for best performance, do not use wildcards and do not delete the entry, use an empty array if there are no aliases to export.
AliasesToExport = @() #'*'

# DSC resources to export from this module
# DscResourcesToExport = @()

# List of all modules packaged with this module
# ModuleList = @()

# List of all files packaged with this module
# FileList = @()

# Private data to pass to the module specified in RootModule/ModuleToProcess. This may also contain a PSData hashtable with additional module metadata used by PowerShell.
PrivateData = @{

    PSData = @{

        # Tags applied to this module. These help with module discovery in online galleries.
        Tags = @('powershell', "PSEdition_Desktop", "PSEdition_Core", "Windows", 'Linux', "Apteco")

        # A URL to the license for this module.
        LicenseUri = 'https://gist.github.com/gitfvb/58930387ee8677b5ccef93ffc115d836'

        # A URL to the main website for this project.
        ProjectUri = 'https://github.com/Apteco/AptecoPSModules/tree/main/InstallDependency'

        # A URL to an icon representing this module.
        IconUri = 'https://www.apteco.de/sites/default/files/favicon_3.ico'

        # ReleaseNotes of this module
        ReleaseNotes = '
0.4.0  Fixes from an audit of the whole module.
       BREAKING: Install-Dependency now throws at the end when a module or package could not be installed,
       with the list of names. Before, failures were only logged and still counted as installed, and one
       failed module skipped all the modules after it. Now every item is tried, and the caller can tell.
       -KeepLogfile did the opposite of its name: it replaced the caller''s logfile and never switched back.
       Now it keeps the caller''s logfile; without it, the caller''s logfile and override flag are restored at
       the end, also when the function throws (same rule as Import-Dependency).
       Pre-release versions were compared as newer than their release (8.0.0-rc.2 > 8.0.0), so a release was
       never installed over its preview, and some pre-release versions threw and aborted all package installs.
       Versions are now compared like ImportDependency does.
       Install-NuGetPackage works on Windows PowerShell 5.1 (Expand-Archive only accepts .zip there), creates
       the output folder, and resolves "latest" to the newest stable version instead of a pre-release.
       Grant-LogonAsBatchRight works on pwsh (removed -Language CSharpVersion3), reads the Win32 error
       reliably, uses 32-bit types for 32-bit Windows values and frees its memory correctly.
       Install-VcRedist downloads with Invoke-WebRequest instead of BITS, which fails in remote sessions and
       scheduled tasks, and gets the vcredist status from ImportDependency (requires ImportDependency 0.4.12).
       The module no longer repeats ImportDependency''s import work: no PSModulePath/PATH rewrite, no
       background jobs and no pwsh process at every import (about 500 lines less).
       A global-only install no longer creates a lib folder in the current folder. The .nupkg clean-up only
       removes files of the current call, not ones kept by an earlier -KeepPackage run.
       The tests no longer unregister the machine''s NuGet sources or change the PSGallery trust setting.
0.3.14 Hardened dependency installation for pwsh on hosts where the only PackageManagement/PowerShellGet
       reachable on PSModulePath is the Windows PowerShell inbox 1.0.0.1 build. Loading that .NET Framework
       build in pwsh throws a TypeInitializationException in
       Microsoft.PackageManagement.Internal.Utility.Plugin.DynamicType the moment a *-Package* cmdlet
       touches it, which then cascades into "NuGet provider not found" and a PSGallery re-register prompt.
       Install-Dependency now force-loads a modern build (PackageManagement >= 1.4.7 / PowerShellGet >= 2.0)
       before the first package call and logs an actionable warning if none is available. Added -Scope
       (CurrentUser when not elevated) to the PackageManagement/PowerShellGet self-update so it no longer
       silently no-ops against the read-only C:\Program Files\WindowsApps\...\Modules, and the in-session
       re-import now pins a minimum version so it cannot rebind to the 1.0.0.1 inbox build. Replaced the
       blocking $Host.UI.PromptForChoice / Request-Choice / "exit 0" repository prompts with automatic
       registration of the default PSGallery / public NuGet v2 feed and automatic source selection
       (prefer PSGallery, else the first), so a non-interactive/service/CI run no longer hangs or kills
       the host; module installs/updates now pass -Force so an untrusted repository does not prompt either.
       The PackageManagement/PowerShellGet re-imports now use -Global -- imported from inside the module
       function they were only visible to InstallDependency, so the internal
       "PackageManagement\Get-Package" calls of PowerShellGet failed with "The module PackageManagement could not be
       loaded". A Store/MSIX pwsh now always installs with -Scope CurrentUser (its AllUsers folder is
       read-only even for admins). On Windows PowerShell the module no longer sorts PSModulePath and PATH
       alphabetically (it keeps their order and only drops duplicates) and removes pwsh module folders
       inherited from a pwsh parent process, which made Windows PowerShell load the pwsh
       Microsoft.PowerShell.Security and fail with "TypeData ... is already present". Reading the
       execution policy at import can no longer stop the module from loading.
0.3.13 Added Grant-LogonAsBatchRight to grant an account the "Log on as a batch job" right, needed to run a
       scheduled task under a service account. Rescued from an old local-only script, previously duplicated
       across a couple of one-off deployment scripts
0.3.12 Re-import PackageManagement/PowerShellGet in-session right after updating them, since Import-Module -Force
       merely stacks the new version alongside the old one still loaded in-process and cmdlets kept resolving
       to the stale binaries until the whole PowerShell session was restarted.
       Fix with -AllowClobber when installing local packages
0.3.11 Added a pinned version support to keep the same version of a package installed for all environments.
       This is needed for DuckDB.NET to keep the same version for Windows PowerShell 5.1 (netstandard2.0)
       and PowerShell Core (Windows and Linux)
0.3.10 Found the real cause behind the 0.3.9 "Cannot install local packages!" abort: $pack (the list of
       packages to install) was not forced into an array, so a single match collapsed to a scalar
       object. Windows PowerShell 5.1 (Desktop) has no .Count on scalars (unlike PS 6+), so
       $pack.Count was $null, and Write-Progress''s $i/$pack.Count division threw "Attempted to divide
       by zero", aborting the whole install loop before the .nupkg cleanup was ever reached. $pack is
       now always wrapped in @() so .Count is well-defined regardless of match count or PS edition
0.3.9 Fixed the 0.3.8 .nupkg cleanup being able to abort the entire local/global package install loop:
      Install-Package -Destination can still hold a lock on the freshly written .nupkg for a moment
      (observed on Windows PowerShell 5.1''s legacy PackageManagement NuGet provider), so an immediate
      open/delete could fail with a sharing violation, which was unhandled and aborted the rest of the
      run with an unhelpful "Cannot install local packages!" warning. The cleanup now retries a few
      times with a short delay and never lets a single package''s cleanup failure abort the others, and
      the outer warning now includes the actual exception message
0.3.8 Initial release of the InstallDependency modul to replace Install-Dependencies script
      Fixed the 0.4.6 cleanup deleting the .nupkg outright, which removed the package''s only remaining
      metadata source (no .nuspec, no .nupkg left) -- Get-LocalPackage could no longer discover it at
      all, so Import-Dependency silently stopped finding/loading it. Now extracts just the tiny .nuspec
      out of the .nupkg before removing it, so the package stays discoverable via Get-LocalPackage''s
      fast nuspec path without needing to keep the full .nupkg around
0.3.7 Added -KeepPackage switch (default: off, matching Install-NuGetPackage) that removes the raw .nupkg
      files Install-Package -Destination leaves behind as siblings of the extracted lib/ref/runtimes
      folders in LocalPackageFolder after a successful install. Only ever touches LocalPackageFolder,
      never the global/machine package cache
0.3.6 Fixed -LocalPackage/-GlobalPackage being typed [String[]], which silently coerced any
      PSCustomObject (e.g. @{name="Npgsql"; version="8.0.7"}) passed for version pinning into its
      string representation before the function body ever ran -- so version pinning never actually
      worked, for any version. Changed to [Object[]] so PSCustomObject entries pass through intact.
      This bug predates the module (inherited from the original Install-Dependencies script)
0.3.5 Fixed Install-Package failing with "multiple packages matched ''PackageManagement''" (NuGet.org
      coincidentally hosts a same-named package) by specifying -ProviderName when updating PackageManagement/
      PowerShellGet, and wrapped both updates in try/catch so a failure there cannot abort the whole run
0.3.4 Suppressed the return values of Install-Package/Install-Module/Update-Module/Register-PSRepository/
      Set-PSRepository/Register-PackageSource/Set-PackageSource, which were being written to the pipeline
      unsuppressed and dumped as full PackageManagement/PowerShellGet objects to the console/caller
0.3.3 Fixed module import failing with "Cannot index into a null array" when pwsh (PowerShell Core) is not
      installed (e.g. Windows Sandbox) -> the pwsh version was read before checking whether pwsh was found at all
0.3.2 Fixed module import failing with "Access is denied" in locked-down environments like Windows Sandbox,
      where the Get-CimInstance fallback for architecture detection is blocked. Now falls back further to
      Is64BitOperatingSystem, which does not need WMI/CIM access
0.3.1 Added Install-VcRedist to check for and install the Visual C++ Redistributable (x64), moved here from
      AptecoPSFramework''s own installation script so any consumer can reuse it
0.3.0 Removed -Script support (PowerShellGet scripts are deprecated in favor of modules). Install-Dependency now
      reuses Get-PSEnvironment (from ImportDependency) for already-installed modules and local/global NuGet
      packages instead of querying Get-InstalledModule/Get-Package itself, and local/global packages are now
      skipped when already installed at a current version, matching how modules already behaved
0.2.0 Migration of Install-Dependencies script to Install-Dependency module
'
        # Prerelease string of this module
        # Prerelease = ''

        # Flag to indicate whether the module requires explicit user acceptance for install/update/save
        # RequireLicenseAcceptance = $false

        # External dependent modules of this module
        # ExternalModuleDependencies = @()

    } # End of PSData hashtable

} # End of PrivateData hashtable

# HelpInfo URI of this module
# HelpInfoURI = ''

# Default prefix for commands exported from this module. Override the default prefix using Import-Module -Prefix.
# DefaultCommandPrefix = ''

}

