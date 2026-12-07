
# Apteco PS Modules - PowerShell dependency installation

`InstallDependency` is the module successor of the standalone [`Install-Dependencies`](../Install-Dependencies) script. It downloads and installs the latest versions of modules and NuGet packages from PowerShell Gallery and NuGet, and it can save NuGet packages locally instead of installing them into a global machine path.

Execute commands like

```PowerShell
Install-Dependency -Module "WriteLog" -LocalPackage "System.Data.SQLite", "Npgsql" -Verbose
```

Then the modules/packages will be installed on your machine:
- Modules will be installed with `AllUsers` scope when you run elevated, otherwise `CurrentUser`
- Global packages will be installed in `%LOCALAPPDATA%\PackageManagement\NuGet\Packages` (requires an elevated/administrator session)
- Local packages will be installed in the current folder. It will create a `.\lib` folder (configurable via `-LocalPackageFolder`) and puts all packages in there

Sources for the modules are PowerShellGallery and for packages it is NuGet. But you can also use other or local repositories. When more than one is registered, it uses `PSGallery` for modules and `NuGet v2` for packages if present, otherwise the first one. It never prompts, so it also works in unattended runs.

Before doing any of that, it calls `Get-PSEnvironment` (from the [`ImportDependency`](../ImportDependency) module) once to find out what's already installed. Anything already present at a current version is skipped; only what's missing or outdated is installed or updated.

Before installing modules/packages, it will automatically scan for dependencies and will install them too, unless `-ExcludeDependencies` is used.

When you don't have suitable repositories available, it registers the default `PSGallery` and the public NuGet v2 feed (`https://www.nuget.org/api/v2`) automatically.

A module or package that fails to install does not stop the others. When anything failed, `Install-Dependency` throws at the end with the list of failed names (and logs the reasons), so a setup script can tell.

It logs into `dependencies_install.log` in the current folder (via the [`WriteLog`](../WriteLog) module) and switches back to your own logfile at the end, also when it throws. Use `-KeepLogfile` to log into your own logfile instead.

If you want to see more output in your console, just add the `-Verbose` flag to your command.

# Requirements

This module depends on two other Apteco PS Modules, which are installed automatically as dependencies from PSGallery:

- [`WriteLog`](../WriteLog) — used for all logging output
- [`ImportDependency`](../ImportDependency) — used for `Get-PSEnvironment` (OS/elevation/architecture detection, and discovery of already-installed modules and local/global NuGet packages)

# Installation

You can just download the whole repository here and pick this module, or you can use PSGallery through PowerShell commands directly.

## PSGallery

### Installation via Install-Module

For installation execute this for all users scope

```PowerShell
Find-Module -Repository "PSGallery" -Name "InstallDependency" -IncludeDependencies | Install-Module -Verbose -Scope AllUsers
```

You can check the installed module with

```PowerShell
Get-InstalledModule InstallDependency
```

If you want to find more [Apteco scripts in PSGallery](https://www.powershellgallery.com/packages?q=Tags%3A%22Apteco%22), please search with

```PowerShell
Find-Module -Repository "PSGallery" -Tag "Apteco"
```

### Installation via local Repository

If your machine does not have an online connection you can use another machine to save the module from the PSGallery website as a local file via your browser. You should download a file with an `.nupkg` extension. Please don't forget to download all dependencies too. You could simply unzip the file(s) and put the module somewhere you need it OR do it in an updatable manner and create a local repository if you don't have it already with

```PowerShell
Set-Location "$( $env:USERPROFILE )\Downloads"
New-Item -Name "PSRepo" -ItemType Directory
Register-PSRepository -Name "LocalRepo" -SourceLocation "$( $env:USERPROFILE )\Downloads\PSRepo"
Get-PSRepository
```

On Linux you would use `Set-Location "$( $env:Home )/Downloads"` or create the `.\Downloads` directory.

To trust a local repository, use

```PowerShell
Set-PSRepository -Name LocalRepo -InstallationPolicy Trusted
```

To remove the trust, just put it back to `Untrusted`

```PowerShell
Set-PSRepository -Name LocalRepo -InstallationPolicy Untrusted
```

Then put your downloaded `.nupkg` file into the newly created `PSRepo` folder and you should see the module via

```PowerShell
Find-Module -Repository LocalRepo
```

Then install the module like

```PowerShell
Find-Module -Repository LocalRepo -Name InstallDependency -IncludeDependencies | Install-Module -Scope CurrentUser -Verbose
```

That way you can exchange the `.nupkg` files and update them manually from time to time.

### Uninstall

If you don't want to use the module anymore, just remove it with

```PowerShell
Uninstall-Module -Name InstallDependency
```

## Github

Download the whole repository and to load the module, just execute

```PowerShell
Set-Location InstallDependency
Import-Module .\InstallDependency
```

# Functions

## Install-Dependency

The main function. Installs modules and NuGet packages.

```PowerShell
Install-Dependency -Module "WriteLog" -LocalPackage "SQLitePCLRaw.core", "Npgsql" -Verbose
```

Packages can be defined either as a raw string array, or as a `pscustomobject` with a specific version number

```PowerShell
$packages = [Array]@(
    [PSCustomObject]@{
        name = "Npgsql"
        version = "4.1.12"
    }
)
Install-Dependency -Module "WriteLog" -LocalPackage $packages -Verbose
```

### Parameters

Parameter|Explanation
-|-
`Module`|Array of modules to install on the local machine via PowerShellGallery
`GlobalPackage`|Array of NuGet packages to install globally on the local machine (needs elevated/administrator rights)
`LocalPackage`|Array of NuGet packages to install in a subfolder of the current folder. Can be changed with `LocalPackageFolder`
`LocalPackageFolder`|Folder name of the local package folder. Default is `lib`
`ExcludeDependencies`|By default, dependencies are installed for every module/package. This can be deactivated with this switch
`KeepPackage`|Keep the `.nupkg` files of this call in `LocalPackageFolder`. By default they are removed after install (their `.nuspec` stays). `.nupkg` files that were there before the call are never removed
`SuppressWarnings`|Log warnings, but don't write them to the host
`KeepLogfile`|Keep logging into your own logfile rather than switching to `.\dependencies_install.log` for the duration of this call

> PowerShellGet *scripts* (`Install-Script`/`Find-Script`) are intentionally not supported — use modules instead.

### Example: DuckDB.NET across Windows PowerShell and pwsh, in one shared lib folder

`DuckDB.NET.Bindings.Full`/`DuckDB.NET.Data.Full` dropped their `netstandard2.0` build after version `1.4.4` — later versions only ship `net8.0`/`net10.0` builds, which Windows PowerShell 5.1 (running on .NET Framework) cannot load at all. So if a script needs to run under both Windows PowerShell and pwsh, `1.4.4` is the newest version Windows PowerShell can use, while pwsh can take the newest version available.

You do not need two separate `lib` folders for this. Install both into the same one — `Install-Dependency` (with the fix described in this module's changelog) keeps distinct pinned versions of the same package Id side by side rather than treating a newer version as already covering an older pinned request, and [`ImportDependency`](../ImportDependency)'s loader (`Select-CompatiblePackage`) picks the one whose target-framework folder matches whichever PowerShell edition is actually running, so only one of them is ever loaded into the process:

```PowerShell
$packages = [Array]@(
    # Windows PowerShell 5.1 pin: the last version with a netstandard2.0 build, plus the two BCL
    # polyfills its netstandard2.0 dependency group declares
    [PSCustomObject]@{ name = "DuckDB.NET.Bindings.Full"; version = "1.4.4" }
    [PSCustomObject]@{ name = "DuckDB.NET.Data.Full";     version = "1.4.4" }
    [PSCustomObject]@{ name = "System.Memory";            version = "4.6.0" }
    [PSCustomObject]@{ name = "System.Runtime.CompilerServices.Unsafe"; version = "6.0.0" }

    # pwsh: no pin needed, always take the newest build directly
    "DuckDB.NET.Bindings.Full"
    "DuckDB.NET.Data.Full"
)

Install-Dependency -LocalPackage $packages -ExcludeDependencies -Verbose
```

> Pin `System.Runtime.CompilerServices.Unsafe` to exactly `6.0.0`, not a later one. Its NuGet package version and the `AssemblyVersion` embedded in its DLL drift apart across releases: `6.1.0`'s `net462` build embeds `AssemblyVersion 6.0.1.0`, while its `netstandard2.0` build embeds `6.0.0.0`. Windows PowerShell's target-framework preference tries `net462` before `netstandard2.0`, so `6.1.0` loads the wrong identity there and `DuckDB.NET.Bindings 1.4.4` (built against `6.0.0.0`) fails at first use with a `FileNotFoundException`. `6.0.0` has no `net462` build at all, so every build it does ship reports `6.0.0.0` consistently, regardless of which one gets picked.

Run this same command from either Windows PowerShell or pwsh — it installs the same six packages either way, since installing has nothing to do with which one actually gets loaded later. Then, from **Windows PowerShell 5.1**:

```PowerShell
Import-Module ImportDependency
Import-Dependency -LoadWholePackageFolder
# DuckDB.NET.Bindings/Data 1.4.4 (netstandard2.0) get loaded; 1.5.x+ is skipped as incompatible
[DuckDB.NET.Data.DuckDBConnection]::new("Data Source=:memory:")
```

And from **pwsh**:

```PowerShell
Import-Module ImportDependency
Import-Dependency -LoadWholePackageFolder
# The newest DuckDB.NET.Bindings/Data (net8.0/net10.0) get loaded; 1.4.4 is skipped in favour of it
[DuckDB.NET.Data.DuckDBConnection]::new("Data Source=:memory:")
```

## Install-NuGetPackage

Downloads and extracts a single NuGet package directly from `nuget.org` without going through `Install-Package`/`Find-Package`. Useful when you just need the raw package contents (e.g. `lib/` DLLs) without registering a NuGet repository.

```PowerShell
Install-NuGetPackage -PackageId "Npgsql" -Version "4.1.12" -OutputDir "./lib"
```

If `-Version` is omitted, the latest stable version is resolved automatically (pre-releases are skipped; pass `-Version` to install one). The output folder is created when missing. By default the downloaded `.nupkg` file is removed after extraction; use `-KeepPackage` to keep it. Dependencies are not resolved, use `Install-Dependency` for that.

## Install-VcRedist

Checks whether the Visual C++ Redistributable (x64) is installed (needed by DuckDB and other native NuGet packages) and installs it if missing. Downloads the newest x64 `vc_redist.exe` from Microsoft's official permalink and installs it quietly.

```PowerShell
Install-VcRedist -Verbose
```

By default this asks for confirmation before installing. For unattended/automated installs (scheduled tasks, remote sessions), skip the prompt with `-Force`. The download uses `Invoke-WebRequest`, not BITS, so it also works without an interactive logon:

```PowerShell
Install-VcRedist -Force
```

Returns `$true` if vcredist x64 is installed by the end of the call (whether it already was, or was just installed), `$false` otherwise. Does nothing (and returns `$true`) on non-Windows.

# How could this module be wrapped into other modules

This is dependent on the module [`ImportDependency`](../ImportDependency) and a `./bin/dependencies.ps1` file which contains multiple arrays. This file looks like this

```PowerShell
$psModules = @(
    "WriteLog"
    "EncryptCredential"
    "ConvertUnixTimestamp"
    "ConvertStrings"
)

# Define either a simple string or provide a pscustomobject with a specific version number
$psPackages = @(
    <#
    [PSCustomObject]@{
        name = "Npgsql"
        version = "4.1.12"
    }
    #>
)
```

To wrap these arrays into an installation function, you could do it like this, but please rename the function. Please be aware that the module root is saved into a variable `$Script:moduleRoot` in the main module's `.psm1` file like `$Script:moduleRoot = $PSScriptRoot.ToString()`

```PowerShell
function Install-xyz {
    [CmdletBinding()]
    param (

    )

    process {

        # Check if InstallDependency is present
        If ( @( Get-InstalledModule | Where-Object { $_.Name -eq "InstallDependency" } ).Count -lt 1 ) {
            throw "Missing dependency, execute: 'Install-Module InstallDependency'"
        }

        # Load dependencies as variables
        . ( Join-Path -Path $Script:moduleRoot -ChildPath "/bin/dependencies.ps1" )

        # Call the function to install dependencies
        Install-Dependency -Module $psModules -LocalPackage $psPackages

    }

}
```

# Migrating from the Install-Dependencies script

The previous [`Install-Dependencies`](../Install-Dependencies) script is superseded by this module. The main differences:

- `Install-Dependencies` (script, `Install-Script`) → `Install-Dependency` (module function, `Install-Module`)
- The `-Script` parameter has been removed entirely — PowerShellGet scripts are deprecated in favor of modules, which are better integrated with the rest of this ecosystem
- The install scope (`AllUsers`/`CurrentUser`) is now derived automatically from whether the current session is elevated, instead of the `-InstallScriptAndModuleForCurrentUser` switch
- Logging, OS/elevation detection, and already-installed modules/local/global packages are now discovered via a single upfront `Get-PSEnvironment` call (from the shared [`ImportDependency`](../ImportDependency) module) instead of being re-queried separately throughout the function via `Get-InstalledModule`/`Get-Package`
- Local/global NuGet packages that are already installed at a current version are now skipped, matching how modules already behaved (previously packages were always re-searched and reinstalled)

# FAQ

The examples below were all verified end-to-end (install, load, query) on both Windows PowerShell 5.1 and pwsh, including native ARM64 pwsh. They follow the same pattern as the [DuckDB.NET example](#example-duckdbnet-across-windows-powershell-and-pwsh-in-one-shared-lib-folder) above: a native/DB package that dropped its `netstandard2.0` build at some version gets pinned to its last `netstandard2.0`-capable version for Windows PowerShell, plus an unpinned entry for pwsh to always get the newest build.

## How do I install just DuckDB?

Covered in detail [above](#example-duckdbnet-across-windows-powershell-and-pwsh-in-one-shared-lib-folder). Short version:

```PowerShell
$packages = [Array]@(
    [PSCustomObject]@{ name = "DuckDB.NET.Bindings.Full"; version = "1.4.4" }
    [PSCustomObject]@{ name = "DuckDB.NET.Data.Full";     version = "1.4.4" }
    [PSCustomObject]@{ name = "System.Memory";            version = "4.6.0" }
    [PSCustomObject]@{ name = "System.Runtime.CompilerServices.Unsafe"; version = "6.0.0" }

    "DuckDB.NET.Bindings.Full"   # pwsh: newest build, no pin needed
    "DuckDB.NET.Data.Full"
)
Install-Dependency -LocalPackage $packages -LocalPackageFolder ".\lib" -ExcludeDependencies
```

Fire up a query with `ImportDependency`:

```PowerShell
Import-Module ImportDependency
Import-Dependency -LoadWholePackageFolder -LocalPackageFolder ".\lib"

$conn = [DuckDB.NET.Data.DuckDBConnection]::new("Data Source=:memory:")
$conn.Open()
$cmd = $conn.CreateCommand()
$cmd.CommandText = "SELECT 41 + 1 AS answer"
$reader = $cmd.ExecuteReader()
[void]$reader.Read()
$reader["answer"]   # 42
$conn.Close()
```

DuckDB also needs the Visual C++ Redistributable — run `Install-VcRedist` once beforehand (see above).

## How do I install just SQLite (`Microsoft.Data.Sqlite`)?

Prefer `Microsoft.Data.Sqlite` (via `SQLitePCLRaw`) over `System.Data.SQLite`-based options (`PSSQLite`, `System.Data.SQLite.Core`) — those only ship native binaries for win-x86/win-x64/linux-x64/osx-x64, with no ARM64 build at all, so they fail outright on native ARM64 pwsh. `SQLitePCLRaw.lib.e_sqlite3` does ship `win-arm64`.

`Microsoft.Data.Sqlite.Core` dropped its `netstandard2.0` build with 11.0.0 (11.x only ships `net10.0`), the same situation as DuckDB.NET after 1.4.4, so it gets the same dual-pin treatment: a pinned 10.x for Windows PowerShell plus an unpinned "latest" for pwsh, both in the same `lib` folder. `Import-Dependency` loads only the one matching the running PowerShell; pwsh on .NET 8/9 (7.4/7.5) can't load `net10.0` either and automatically falls back to the 10.x pin. `10.0.10` is the same pin AptecoPSFramework uses, so both can share a `lib` folder. The `SQLitePCLRaw` packages still ship `net471`/`netstandard2.0` builds next to `net8.0`, so they need no pin:

```PowerShell
$packages = [Array]@(
    [PSCustomObject]@{ name = "Microsoft.Data.Sqlite.Core"; version = "10.0.10" }   # Windows PowerShell: 10.x is the last major with a netstandard2.0 build
    "Microsoft.Data.Sqlite.Core"   # pwsh: newest build, no pin needed
    "SQLitePCLRaw.core"
    "SQLitePCLRaw.provider.e_sqlite3"
    "SQLitePCLRaw.lib.e_sqlite3"
    "SQLitePCLRaw.config.e_sqlite3"
    "System.Memory"
    "System.Buffers"
    "System.Numerics.Vectors"
    "System.Runtime.CompilerServices.Unsafe"
)
Install-Dependency -LocalPackage $packages -LocalPackageFolder ".\lib" -ExcludeDependencies
```

Fire up a query:

```PowerShell
Import-Module ImportDependency   # >= 0.4.21 for -RedirectAssemblies
Import-Dependency -LocalPackage ( $packages | ForEach-Object { if ( $_ -is [String] ) { $_ } else { $_.name } } | Select-Object -Unique ) -LocalPackageFolder ".\lib" -RedirectAssemblies

[SQLitePCL.Batteries_V2]::Init()   # registers the native provider, once per process

$conn = New-Object Microsoft.Data.Sqlite.SqliteConnection("Data Source=:memory:")
$conn.Open()
$cmd = $conn.CreateCommand()
$cmd.CommandText = "SELECT 41 + 1 AS answer"
$reader = $cmd.ExecuteReader()
[void]$reader.Read()
$reader["answer"]   # 42
$conn.Close()
```

> `-RedirectAssemblies` is needed whenever a Windows PowerShell process ends up with two packages that were each built against a slightly different exact version of the same shared assembly (here, `SQLitePCLRaw.provider.e_sqlite3` and `Microsoft.Data.Sqlite` reference different exact `System.Memory` identities). A .NET Framework application would solve this with `<bindingRedirect>`s in its `app.config`, but Windows PowerShell has none, so the first use fails with a `FileNotFoundException`. The switch calls `Register-AssemblyRedirect`, which registers one compiled `AssemblyResolve` handler per process that answers with the already loaded copy (same name and public key token, any version). It is harmless on pwsh.
>
> Don't use a PowerShell scriptblock (`[AppDomain]::CurrentDomain.add_AssemblyResolve({ ... })`) for this, as earlier versions of this README did: with the Npgsql dependency set it crashed `powershell.exe` with a `StackOverflowException`, and it cannot run on the .NET thread-pool threads that libraries like Npgsql use for async I/O and connection pooling.

## How do I install just Npgsql (PostgreSQL)?

Npgsql dropped its `netstandard2.0` build after `8.0.9` — the same situation as DuckDB.NET, so it needs the same dual-pin treatment. Its own dependencies (`Microsoft.Extensions.Logging.Abstractions`, `System.Text.Json`, etc.) are Microsoft's own Extensions/BCL packages, which — unlike Npgsql/DuckDB.NET themselves — keep shipping `net462`/`netstandard2.0` builds alongside the newest ones for many major versions, so those only need one unpinned "latest" install each, no dual-pin:

```PowerShell
$packages = [Array]@(
    [PSCustomObject]@{ name = "Npgsql"; version = "8.0.9" }   # last version with a netstandard2.0 build
    "Npgsql"   # pwsh: newest build, no pin needed

    # Npgsql's dependencies -- one unpinned "latest" install covers both editions
    "Microsoft.Bcl.HashCode"
    "Microsoft.Bcl.AsyncInterfaces"
    "Microsoft.Extensions.Logging.Abstractions"
    "System.Collections.Immutable"
    "System.Diagnostics.DiagnosticSource"
    "System.Runtime.CompilerServices.Unsafe"
    "System.Text.Json"
    "System.Text.Encodings.Web"                                # needed by System.Text.Json
    "System.IO.Pipelines"                                      # needed by System.Text.Json >= 9
    "Microsoft.Extensions.DependencyInjection.Abstractions"    # needed by Microsoft.Extensions.Logging.Abstractions
    "System.Threading.Channels"
    "System.Threading.Tasks.Extensions"
    "System.Buffers"
    "System.Memory"
    "System.Numerics.Vectors"
)
Install-Dependency -LocalPackage $packages -LocalPackageFolder ".\lib" -ExcludeDependencies
```

Fire up a query (needs a reachable PostgreSQL server — this just shows the pattern):

```PowerShell
Import-Module ImportDependency   # >= 0.4.21 for -RedirectAssemblies

# -RedirectAssemblies is required on Windows PowerShell here: Npgsql 8.0.9 references e.g. System.Memory
# 4.0.1.2 and System.Text.Json 8.0.0.0, the installed packages ship newer assembly versions (see the
# SQLite section above for why). Harmless on pwsh.
Import-Dependency -LocalPackage ( $packages | ForEach-Object { if ( $_ -is [String] ) { $_ } else { $_.name } } | Select-Object -Unique ) -LocalPackageFolder ".\lib" -RedirectAssemblies

$conn = New-Object Npgsql.NpgsqlConnection("Host=localhost;Port=5432;Database=mydb;Username=myuser;Password=mypassword")
$conn.Open()
$cmd = $conn.CreateCommand()
$cmd.CommandText = "SELECT 41 + 1 AS answer"
$reader = $cmd.ExecuteReader()
[void]$reader.Read()
$reader["answer"]   # 42
$conn.Close()
```

`-ExcludeDependencies` means only packages you list by name are installed — the exact set above (Npgsql's `.NETStandard2.0` dependency group plus its own transitive `netstandard2.0` needs) was found by trial and error via its `.nuspec`; a future Npgsql version could add or drop one.

## How do I install more than one of these together?

Just combine the package lists into one `Install-Dependency`/`Import-Dependency` call sharing one `lib` folder — but de-duplicate the polyfills they have in common instead of listing them once per package, pinned to the same version everywhere:

Package|Needed by|Pinned version
-|-|-
`System.Memory`|DuckDB, SQLite, Npgsql|`4.6.0`
`System.Runtime.CompilerServices.Unsafe`|DuckDB, SQLite, Npgsql|`6.0.0`
`System.Buffers`|SQLite, Npgsql|`4.6.1`
`System.Numerics.Vectors`|SQLite, Npgsql|`4.6.1`

This matters, not just tidiness: `Import-Dependency`'s loader (`Select-CompatiblePackage`) picks exactly one installed version per package Id for the whole process. If DuckDB's `lib` folder pins `System.Memory` to `4.6.0` while an Npgsql install elsewhere in the same folder pins a different exact version, only one of them actually loads — and whichever DuckDB/Npgsql/SQLite build was compiled against the *other* one fails with a `FileNotFoundException` on Windows PowerShell (unless `-RedirectAssemblies` is used, see the note in the SQLite section above; pwsh isn't affected). Reusing one pin for a shared polyfill removes that conflict at the source instead of relying on `-RedirectAssemblies` alone to paper over it.

```PowerShell
$packages = [Array]@(
    # Shared polyfills -- one pin covers DuckDB + SQLite + Npgsql on Windows PowerShell
    [PSCustomObject]@{ name = "System.Memory";            version = "4.6.0" }
    [PSCustomObject]@{ name = "System.Runtime.CompilerServices.Unsafe"; version = "6.0.0" }
    [PSCustomObject]@{ name = "System.Buffers";           version = "4.6.1" }
    [PSCustomObject]@{ name = "System.Numerics.Vectors";  version = "4.6.1" }

    # DuckDB.NET
    [PSCustomObject]@{ name = "DuckDB.NET.Bindings.Full"; version = "1.4.4" }
    [PSCustomObject]@{ name = "DuckDB.NET.Data.Full";     version = "1.4.4" }
    "DuckDB.NET.Bindings.Full"
    "DuckDB.NET.Data.Full"

    # Microsoft.Data.Sqlite
    [PSCustomObject]@{ name = "Microsoft.Data.Sqlite.Core"; version = "10.0.10" }
    "Microsoft.Data.Sqlite.Core"
    "SQLitePCLRaw.core"
    "SQLitePCLRaw.provider.e_sqlite3"
    "SQLitePCLRaw.lib.e_sqlite3"
    "SQLitePCLRaw.config.e_sqlite3"

    # Npgsql
    [PSCustomObject]@{ name = "Npgsql"; version = "8.0.9" }
    "Npgsql"
    "Microsoft.Bcl.HashCode"
    "Microsoft.Bcl.AsyncInterfaces"
    "Microsoft.Extensions.Logging.Abstractions"
    "System.Collections.Immutable"
    "System.Diagnostics.DiagnosticSource"
    "System.Text.Json"
    "System.Text.Encodings.Web"
    "System.IO.Pipelines"
    "Microsoft.Extensions.DependencyInjection.Abstractions"
    "System.Threading.Channels"
    "System.Threading.Tasks.Extensions"
)
Install-Dependency -LocalPackage $packages -LocalPackageFolder ".\lib" -ExcludeDependencies
```

Load them with `Import-Dependency -LoadWholePackageFolder -LocalPackageFolder ".\lib" -RedirectAssemblies` (ImportDependency >= 0.4.21).

Only installing two of the three (e.g. just DuckDB + SQLite, skipping Npgsql) works the same way — just drop the block you don't need and keep the shared-polyfill block, since whichever of DuckDB/SQLite/Npgsql you do keep still needs it.

# Contribution

You are free to use this code, put in some changes and use a pull request to feedback improvements :-)
