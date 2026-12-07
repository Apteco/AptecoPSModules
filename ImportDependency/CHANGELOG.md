# Changelog

All notable changes to the `ImportDependency` module. The `.psd1`'s `ReleaseNotes` only keeps the
most recent entries (PowerShell Gallery caps that field at 10600 characters) — this file is the
full history.

## 0.4.23
Fixes from an audit of the whole module.

- **`-KeepLogfile`** did the opposite of its name: it replaced the caller's logfile with
  `.\dependencies_import.log` and never switched back. Now it keeps the caller's logfile. Without the
  switch, the function still logs into `dependencies_import.log` and restores the caller's logfile and
  its override flag afterwards.
- **Platform-specific managed builds** (`runtimes/<rid>/lib/<tfm>`) were never loaded on pwsh. The
  `lib/` copy was loaded instead, which for packages like Microsoft.Data.SqlClient or System.IO.Ports
  is only a stub that throws "not supported on this platform". The new `Get-BestManagedPath` picks the
  platform-specific build unless `lib/` has a better framework match. `Get-BestRuntimePath` now only
  returns native folders, and Linux/macOS also look in `runtimes/unix`.
- **`ref/` is no longer loaded.** It only holds compile-time stubs; `Get-BestReferencePath` was removed.
- **`Get-PwshPath`** returned nothing on Linux (typo `which pwse`) and macOS. It is now the first `pwsh`
  on the PATH on every OS, which also removes a `pwsh` process (with profile) started at every import.
- **Speed:** `Import-Dependency` only waits for the scan of installed modules and the NuGet cache when
  `-GlobalPackage` is used, and that scan no longer starts at import. Measured before: 3.1 s import and
  1.1-1.6 s per `Import-Dependency -Module` call on a dev machine. The unused import-time PackageManagement,
  PowerShellGet and VcRedist checks are gone (`Get-PSEnvironment` checks those live).
- **Native DLLs on Windows PowerShell** load with `LoadLibraryEx(LOAD_WITH_ALTERED_SEARCH_PATH)`, so a
  DLL's dependencies are found in its own folder, and the error code is read right after the call. The
  retry (from 0.4.18/0.4.19) now only happens for errors 5, 32 and 33 (file locked, e.g. by a virus
  scanner); a wrong architecture or a missing dependency used to cost ~18 s per file. The loader type is
  now `ImportDependency.NativeLoader`, compiled once per process.
- **Warnings** (respecting `-SuppressWarnings`) for requested local/global packages that are not found,
  packages whose assemblies cannot be loaded, and native libraries that fail on pwsh. An assembly that
  fails to load because one of the same name is already in the process (e.g. System.* in pwsh) now counts
  as loaded, and a `lib/` with only NuGet's `_._` placeholder is no longer counted as failed.
- **Version order** in `Select-CompatiblePackage` and the module scan: `1.0.0-beta.1` sorted above `1.0.0`,
  and tags like `8.0.0-preview.7.23375.6` threw. Now base version first, then release before pre-release.
- **`Get-LocalPackage`** read each package of the NuGet cache twice (`.nuspec` and `.nupkg`) and left a
  `.nupkg` open (locked) when it had no `.nuspec` inside.
- **Framework order:** added `net472`, `net46`, `net452`, `net451` (Windows PowerShell) and
  `netcoreapp3.1`, `netcoreapp3.0` (pwsh).
- `Get-TemporaryPath` uses `[System.IO.Path]::GetTempPath()` (it returned `$null` on macOS),
  `Get-PythonPath` no longer runs `Get-PSEnvironment` and also finds Python on macOS, and
  `CurrentRuntime` is `net48` instead of `net4.0` on Windows PowerShell.
- Removed dead code: the "Runtime possibly loaded" counter, the no-op verbose save/restore, unused
  module variables and commented-out code.

## 0.4.22
Fixed `Import-Dependency` aborting at a package whose `runtimes/` folder has no subfolder for the
current platform, e.g. `System.Threading` 4.3.0, which only ships `runtimes/aot`. `Get-BestRuntimePath`
throws in that case, and the call passed `-ErrorAction SilentlyContinue`, which does not stop a `throw`.
So the whole call failed with "No compatible assembly found in ...\System.Threading.4.3.0 for runtime
win-x64,win-x86,win", and every later package was left unloaded. The call is now wrapped in try/catch:
such a package only skips its runtime part (its `lib/` part is loaded as before), the reason is written
with `Write-Verbose`, and it is not counted as a runtime failure. `Get-BestRuntimePath` also no longer
lets its fallback for runtime ids other than `win*`/`linux*`/`osx*` throw or overwrite a runtime it
already found.

## 0.4.21
Added `Register-AssemblyRedirect` and `Import-Dependency -RedirectAssemblies`. Windows PowerShell
(.NET Framework) has no app.config for `<bindingRedirect>`s, so packages built against slightly
different versions of a shared assembly (e.g. Npgsql 8.0.9 references `System.Memory` 4.0.1.2,
`System.Text.Json` 8.0.0.0, while the packages ship 4.0.2.0 and 8.0.0.5) fail at first use with a
`FileNotFoundException`. The new function registers one compiled C# `AssemblyResolve` handler per
process that answers with the highest already loaded assembly of the same name and public key token,
or with `<Name>.dll` from optional flat folders. The previously documented PowerShell scriptblock
handler crashed `powershell.exe` with a `StackOverflowException` on the Npgsql dependency set and
cannot run on .NET thread-pool threads at all; the READMEs now use the new function instead.
The package load progress bar is now also closed after loading, and reaches 100% on the last package.

Fixed loading in Windows PowerShell when it inherited pwsh's module folders, e.g. when started from a
pwsh window whose `PSModulePath` had been rebuilt. Windows PowerShell then autoloaded pwsh's
`Microsoft.PowerShell.Security` 7.0.0.0, which fails with `TypeData "System.Security.AccessControl.ObjectSecurity":
The member AuditToString is already present`, so `Get-ExecutionPolicy` (called at import) was not found.
On Windows PowerShell the module now removes pwsh module folders from the process `PSModulePath`, and it
keeps the existing order of `PSModulePath` and `PATH` (only dropping duplicates) instead of sorting them
alphabetically. Reading the execution policy at import is wrapped in try/catch, so it can no longer stop
the module from loading.

## 0.4.20
Fixed ARM64 misdetection: when `RuntimeInformation.ProcessArchitecture` and the CIM fallback both
come back empty (seen in Windows Sandbox), the last-resort `Is64BitOperatingSystem` check only sees
32 vs 64-bit, not ARM64 vs x64, so ARM64 got misclassified as x64 and DuckDB loaded the wrong
runtime folder (`ERROR_BAD_EXE_FORMAT`). That fallback now checks `PROCESSOR_ARCHITECTURE` first.

## 0.4.19
Widened 0.4.18's kernel32 `LoadLibrary` retry from 3x500ms (~2s) to 10 attempts with backoff capped
at 3s (~18s worst case) — 3 retries was too short to ride out a transient lock on a freshly
extracted native DLL.

## 0.4.18
Fixed the kernel32 `LoadLibrary` fallback (for native runtime DLLs) discarding its return handle and
always logging "possibly loaded" even on failure. The handle is now actually checked, with retries
before giving up.

## 0.4.17
Fixed `Import-Dependency` aborting its entire load loop (silently leaving every later package
unloaded) when a single-version package's `/ref` or `/lib` only contains NuGet's `_._` empty-TFM
placeholder convention (a runtime-only package with no managed assembly for any TFM, e.g.
`SQLitePCLRaw.lib.e_sqlite3`). `Get-BestReferencePath`/`Get-BestFrameworkPath` throw in that case,
and `-ErrorAction SilentlyContinue` does not suppress a throw — only `Select-CompatiblePackage`'s
own call was try/catch-protected, so this only showed up for packages with exactly one installed
version, which skip `Select-CompatiblePackage`'s multi-version filtering entirely. Both call sites
in `Import-Dependency` are now wrapped in try/catch, same as `Select-CompatiblePackage` already was.

## 0.4.16
Added a new function `Select-CompatiblePackage` to select the best matching version of a package
for the current runtime and framework, and updated `Import-Dependency` to use it. This allows
`Import-Dependency` to load the correct DuckDB.NET build for Windows PowerShell 5.1 (netstandard2.0)
vs PowerShell Core (Windows and Linux).

## 0.4.15
Fixed `Get-LocalPackage` returning the `.nupkg` FILE itself as `Path` for packages found via the zip
branch (`Source="zip"`), instead of the folder containing it. `Install-Package -Destination` extracts
`lib`/`ref`/`runtimes` as siblings of the `.nupkg` it keeps, but `Import-Dependency`'s loader does
`Get-Item -Path $pkg.Path` and then `Test-Path "<Path>/lib"` — which is always false (silently, no
error) when `Path` is a file. This caused `Import-Dependency` to report 0 for every load/fail counter
even though packages were found and their files were completely valid, e.g. Npgsql/DuckDB.NET.

## 0.4.14
Fixed `InstalledModules`/`InstalledGlobalPackages` only ever being scanned once, at module import
time. `Update-BackgroundJob` only received results from jobs already in flight and never started
new ones, so every `Get-PSEnvironment` call after the first silently returned the same stale
snapshot — newly installed modules/packages only showed up after `Import-Module -Force`. The job
start logic is now in `Start-EnvironmentBackgroundJob`, which `Update-BackgroundJob` calls again
whenever no jobs are currently running, so it genuinely re-scans on every non-skipped call.

## 0.4.13
Fixed the same staleness problem for PackageManagement/PowerShellGet: `Get-PSEnvironment` was
returning the version cached from module import time instead of the current one, causing repeated
unnecessary "outdated, updating now" attempts even after PackageManagement/PowerShellGet had already
been updated mid-session. New `Get-LatestModuleVersion` is now checked live on every
`Get-PSEnvironment` call.

## 0.4.12
Fixed `Get-PSEnvironment` returning a stale VcRedist status cached from module import time. It is
now always re-checked live, so installs/removals done after import (e.g. via `InstallDependency`'s
`Install-VcRedist`) show up immediately on the next `Get-PSEnvironment` call.

## 0.4.11
- Adding some more verbose output to help with debugging.
- Fixed module import failing with "Access is denied" in locked-down environments like Windows
  Sandbox, where the `Get-CimInstance` fallback for architecture detection is blocked. Now falls
  back further to `Is64BitOperatingSystem`, which does not need WMI/CIM access.

## 0.4.10
- Fixed a problem when getting the python path on Windows.
- Fixed a problem with PowerShell Core where a path was tried to be loaded, even when pwsh is not
  installed.

## 0.4.9
Added a check to remove inaccessible paths from `PSModulePath` to avoid errors when loading modules.

## 0.4.8
- Added all execution policies to `Get-PSEnvironment`.
- Fixed a problem with checking elevation on Linux and MacOS.

## 0.4.7
Suppressing runtime loading message.

## 0.4.6
Added pwsh/Linux compatibility to load native Linux/macOS assemblies from the runtimes folder.

## 0.4.5
Fixed a problem with loading native assemblies from runtimes folders.

## 0.4.4
- Added an internal switch for `-verbose` output.
- Fixed a problem with loading local packages when using the wrong path.

## 0.4.3
- Fixed a problem with loading local packages when using Id rather than Name.
- Changed the way how to load the frameworks preferences in packages.

## 0.4.2
Changed the way on how to load modules.

## 0.4.1
Fixed a typo in `Import-Dependency` after tests with Ubuntu.

## 0.4.0
- Adding verbose output when import-module.
- Changing the way how we load module and package metadata for better performance.
- Cosmetic changes on code.
- Determination if pwsh is 64 bit is now a background job.
- Added a new function to load packages from specific folders without `Get-Package`.

## 0.3.15
- Fixed a problem with PowerShell Core and indefinite running of `Get-Package`.
- Added execution policy for machine to `Get-PSEnvironment`.
- Added net471 and netcoreapp2.0 to framework preferences.
- Added `win` to runtime preferences with loading logic.
- Removed old comments and code.

## 0.3.14
Fixing a missing return value from 0.3.13.

## 0.3.13
Using `Get-Module -ListAvailable` rather than `Get-InstalledModule` to avoid problems with
PowerShellGet and PSCore.

## 0.3.12
Fixed a bug with choosing the wrong runtime folder when loading packages with native DLLs.

## 0.3.11
Fixed a problem with the `$psedition` variable that is already existing and read-only.

## 0.3.10
- Added a hint when PowerShellGet is not installed in PowerShell Core.
- Fixed a problem with `$null` logfiles in `Import-Dependency`.

## 0.3.9
Fix for vcredist, when there is only one version installed.

## 0.3.8
- Added more default information about PSCore, if installed (but also when not currently used).
- Fixed getting pwsh path on Windows and Linux.
- Fixed loading of module and script path.

## 0.3.7
Returning absolute logfile path rather than a relative one.

## 0.3.6
- Adding a function `Get-TemporaryPath` to get a temporary path on Windows and Linux.
- Adding two functions to get pwsh and python path.

## 0.3.5
Adding Linux functionality for current executing user and if it is sudo/elevated.

## 0.3.4
- Added more switches to get faster execution of `Get-PSEnvironment`.
- Added a synopsis to `Get-PSEnvironment`.
- Changed the approach to load the versions of PowerShellGet and PackageManagement.
- Loading the OS directly at the start of module import to determine if PATH needs to be extended.

## 0.3.3
Fixed a problem when VCRedist is not installed at all.

## 0.3.2
Added functionality to load global and local packages into `Get-PSEnvironment`.

## 0.3.1
Added check of vcredist, PowerShellGet and PackageManagement version.

## 0.3.0
- Re-publication as module rather than a script.
- Support for PowerShell Core for Windows and Linux, possibly MacOS.
- Support for Windows ARM64 architecture.
- Added function `Get-PSEnvironment` to get information about the current PowerShell environment.

## 0.2.0
Added support for loading runtimes with Windows ARM64 architecture.

## 0.1.4
- Removed to not load WriteLog module as it is already required here.
- Changed `Get-LogfileOverride` to new parameter `KeepLogfile` as WriteLog is loaded in this script
  and `Get-LogfileOverride` will always be the default value.

## 0.1.3
Change the last message to VERBOSE instead of INFO.

## 0.1.2
Fixed temporary module and script path loading.

## 0.1.1
Improved the missing module load.

## 0.1.0
Improving documentation, adding PATH variables, missing modules will not throw an error anymore.

## 0.0.8
Added a parameter switch to suppress warnings to host.

## 0.0.7
Added a note in the log that a runtime was only possibly loaded.

## 0.0.6
- Checking 64bit of OS and process.
- Output last error when using Kernel32.
- Adding runtime errors to log instead of console.

## 0.0.5
Make sure `Get-Package` is from PackageManagement and NOT VS.

## 0.0.4
Make sure to reuse a log, if already set.

## 0.0.3
- Minor improvements.
- Status information at the end.
- Differentiation between .NET Core and Windows/Desktop priorities.

## 0.0.2
Fixed a problem with out-commented input parameters.

## 0.0.1
Initial release of this script.
