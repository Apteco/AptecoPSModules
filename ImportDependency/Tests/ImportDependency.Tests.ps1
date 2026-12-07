BeforeAll {
    Import-Module "$PSScriptRoot/../ImportDependency" -Force
}

AfterAll {
    Remove-Module ImportDependency -Force -ErrorAction SilentlyContinue
    Remove-Module WriteLog -Force -ErrorAction SilentlyContinue
}


# ---------------------------------------------------------------------------
Describe "Get-TemporaryPath" {
# ---------------------------------------------------------------------------

    It "Returns a non-null string" {
        $result = Get-TemporaryPath
        $result | Should -Not -BeNullOrEmpty
    }

    It "Returns an existing path" {
        $result = Get-TemporaryPath
        Test-Path $result | Should -Be $true
    }

    It "Returns a string type" {
        $result = Get-TemporaryPath
        $result | Should -BeOfType [string]
    }

    It "Has no trailing separator, like `$Env:TMP" {
        Get-TemporaryPath | Should -Not -Match '[\\/]$'
    }

}


# ---------------------------------------------------------------------------
Describe "Get-PwshPath" {
# ---------------------------------------------------------------------------

    It "Returns the first pwsh on the PATH, on every OS" {
        $pwsh = Get-Command -CommandType Application -Name "pwsh" -ErrorAction SilentlyContinue | Select-Object -First 1
        If ( $null -eq $pwsh ) {
            Get-PwshPath | Should -BeNullOrEmpty
        } else {
            Get-PwshPath | Should -Be $pwsh.Source
        }
    }

}


# ---------------------------------------------------------------------------
Describe "Get-LocalPackage" {
# ---------------------------------------------------------------------------

    BeforeAll {
        # Create a temp directory with a mock nuspec file
        $script:tempPkgDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_importdep_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:tempPkgDir | Out-Null

        @"
<?xml version="1.0" encoding="utf-8"?>
<package>
  <metadata>
    <id>TestPackage</id>
    <version>1.2.3</version>
    <description>A test package for Pester</description>
    <authors>Test Author</authors>
  </metadata>
</package>
"@ | Set-Content -Path (Join-Path $script:tempPkgDir "TestPackage.nuspec") -Encoding UTF8

        # Second package in a sub-directory
        $script:tempPkgSubDir = Join-Path $script:tempPkgDir "subpkg"
        New-Item -ItemType Directory -Path $script:tempPkgSubDir | Out-Null

        @"
<?xml version="1.0" encoding="utf-8"?>
<package>
  <metadata>
    <id>SubPackage</id>
    <version>0.5.0</version>
    <description>Sub package</description>
    <authors>Sub Author</authors>
  </metadata>
</package>
"@ | Set-Content -Path (Join-Path $script:tempPkgSubDir "SubPackage.nuspec") -Encoding UTF8
    }

    AfterAll {
        Remove-Item -Path $script:tempPkgDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It "Returns a package found via nuspec file" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        $result | Should -Not -BeNullOrEmpty
    }

    It "Returns the correct package Id" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        $result.Id | Should -Contain "TestPackage"
    }

    It "Returns the correct package version" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        ($result | Where-Object { $_.Id -eq "TestPackage" }).Version | Should -Be "1.2.3"
    }

    It "Returns the correct package authors" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        ($result | Where-Object { $_.Id -eq "TestPackage" }).Authors | Should -Be "Test Author"
    }

    It "Returns the correct package description" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        ($result | Where-Object { $_.Id -eq "TestPackage" }).Description | Should -Be "A test package for Pester"
    }

    It "Returns packages from sub-directories" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        $result.Id | Should -Contain "SubPackage"
    }

    It "Returns PSCustomObject with all expected properties" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        $pkg = $result | Select-Object -First 1
        $pkg.PSObject.Properties.Name | Should -Contain "Id"
        $pkg.PSObject.Properties.Name | Should -Contain "Version"
        $pkg.PSObject.Properties.Name | Should -Contain "Description"
        $pkg.PSObject.Properties.Name | Should -Contain "Authors"
        $pkg.PSObject.Properties.Name | Should -Contain "Path"
        $pkg.PSObject.Properties.Name | Should -Contain "SizeMB"
        $pkg.PSObject.Properties.Name | Should -Contain "Source"
    }

    It "Source property is 'nuspec' for nuspec-based packages" {
        $result = Get-LocalPackage -NugetRoot $script:tempPkgDir
        ($result | Where-Object { $_.Id -eq "TestPackage" }).Source | Should -Be "nuspec"
    }

    It "Returns empty result for non-existent path" {
        $nonExistent = Join-Path ([System.IO.Path]::GetTempPath()) "nonexistent_pkg_$(Get-Random)"
        $result = Get-LocalPackage -NugetRoot $nonExistent
        $result | Should -BeNullOrEmpty
    }

    It "Accepts multiple NugetRoot paths" {
        $anotherDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_importdep2_$(Get-Random)"
        New-Item -ItemType Directory -Path $anotherDir | Out-Null
        @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>AnotherPkg</id><version>2.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path (Join-Path $anotherDir "AnotherPkg.nuspec") -Encoding UTF8

        $result = Get-LocalPackage -NugetRoot @($script:tempPkgDir, $anotherDir)
        $result.Id | Should -Contain "AnotherPkg"

        Remove-Item -Path $anotherDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    Context "Packages found via a raw .nupkg file (Install-Package -Destination layout)" {

        BeforeAll {
            Add-Type -AssemblyName System.IO.Compression.FileSystem

            # Mimics what Install-Package -Destination produces: a package-root folder
            # containing the raw .nupkg file *and* the extracted lib/ref/runtimes folders
            # as siblings (not nested inside the nupkg).
            $script:nupkgPkgDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_importdep_nupkg_$(Get-Random)"
            New-Item -ItemType Directory -Path $script:nupkgPkgDir | Out-Null

            $libDir = Join-Path $script:nupkgPkgDir "lib/net48"
            New-Item -ItemType Directory -Path $libDir | Out-Null
            Set-Content -Path (Join-Path $libDir "ZippedPkg.dll") -Value "fake dll content"

            $nuspecSource = Join-Path $script:nupkgPkgDir "ZippedPkg.nuspec"
            @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>ZippedPkg</id><version>3.1.4</version><description>Zip test</description><authors>Zip Author</authors></metadata></package>
"@ | Set-Content -Path $nuspecSource -Encoding UTF8

            $script:nupkgPath = Join-Path $script:nupkgPkgDir "ZippedPkg.3.1.4.nupkg"
            $zip = [System.IO.Compression.ZipFile]::Open($script:nupkgPath, "Create")
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $nuspecSource, "ZippedPkg.nuspec") | Out-Null
            $zip.Dispose()

            # The loose nuspec file is only there to build the zip -- remove it so this
            # package is exclusively discoverable via the .nupkg (zip) branch
            Remove-Item -Path $nuspecSource -Force
        }

        AfterAll {
            Remove-Item -Path $script:nupkgPkgDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        It "Returns the correct package Id and version from inside the zip" {
            $result = Get-LocalPackage -NugetRoot $script:nupkgPkgDir
            $pkg = $result | Where-Object { $_.Id -eq "ZippedPkg" }
            $pkg | Should -Not -BeNullOrEmpty
            $pkg.Version | Should -Be "3.1.4"
        }

        It "Source property is 'zip'" {
            $result = Get-LocalPackage -NugetRoot $script:nupkgPkgDir
            ($result | Where-Object { $_.Id -eq "ZippedPkg" }).Source | Should -Be "zip"
        }

        It "Path points to the package folder, not the .nupkg file itself (regression: Import-Dependency does Get-Item -Path `$pkg.Path and then Test-Path '<Path>/lib', which is always false if Path is a file)" {
            $result = Get-LocalPackage -NugetRoot $script:nupkgPkgDir
            $pkg = $result | Where-Object { $_.Id -eq "ZippedPkg" }
            $pkg.Path | Should -Be $script:nupkgPkgDir
            (Get-Item -Path $pkg.Path).PSIsContainer | Should -Be $true
        }

        It "The returned Path resolves a sibling lib folder, matching what Import-Dependency's loader expects" {
            $result = Get-LocalPackage -NugetRoot $script:nupkgPkgDir
            $pkg = $result | Where-Object { $_.Id -eq "ZippedPkg" }
            Test-Path (Join-Path $pkg.Path "lib") | Should -Be $true
        }
    }

    Context "A NuGet cache folder with both a .nuspec and a .nupkg" {

        BeforeAll {
            Add-Type -AssemblyName System.IO.Compression.FileSystem

            $script:bothPkgDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_importdep_both_$(Get-Random)"
            New-Item -ItemType Directory -Path $script:bothPkgDir | Out-Null
            $nuspec = Join-Path $script:bothPkgDir "BothPkg.nuspec"
            @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>BothPkg</id><version>1.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path $nuspec -Encoding UTF8
            $zip = [System.IO.Compression.ZipFile]::Open((Join-Path $script:bothPkgDir "BothPkg.1.0.0.nupkg"), "Create")
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $nuspec, "BothPkg.nuspec") | Out-Null
            $zip.Dispose()

            # A .nupkg without a .nuspec inside must still be closed after reading
            $script:emptyZipDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_importdep_emptyzip_$(Get-Random)"
            New-Item -ItemType Directory -Path $script:emptyZipDir | Out-Null
            $script:emptyZip = Join-Path $script:emptyZipDir "Empty.1.0.0.nupkg"
            [System.IO.Compression.ZipFile]::Open($script:emptyZip, "Create").Dispose()
        }

        AfterAll {
            Remove-Item -Path $script:bothPkgDir, $script:emptyZipDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        It "Returns the package once, read from the .nuspec" {
            $result = @( Get-LocalPackage -NugetRoot $script:bothPkgDir )
            $result.Count | Should -Be 1
            $result[0].Source | Should -Be "nuspec"
        }

        It "Closes a .nupkg that has no .nuspec inside" {
            @( Get-LocalPackage -NugetRoot $script:emptyZipDir ).Count | Should -Be 0
            # Deleting fails while the zip is still open
            { Remove-Item -Path $script:emptyZip -ErrorAction Stop } | Should -Not -Throw
        }

    }

}


# ---------------------------------------------------------------------------
Describe "Get-PSEnvironment" {
# ---------------------------------------------------------------------------

    It "Returns an ordered dictionary" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result | Should -BeOfType [System.Collections.Specialized.OrderedDictionary]
    }

    It "Contains all required top-level keys" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        foreach ($key in @("PSVersion","PSEdition","OS","IsCore","IsCoreInstalled","DefaultPSCore",
                           "Architecture","CurrentRuntime","Is64BitOS","Is64BitProcess",
                           "ExecutingUser","ExecutionPolicy","IsElevated",
                           "RuntimePreference","FrameworkPreference",
                           "PackageManagement","PowerShellGet","VcRedist",
                           "BackgroundCheckCompleted","InstalledModules","InstalledGlobalPackages",
                           "LocalPackageCheckCompleted","InstalledLocalPackages")) {
            $result.Keys | Should -Contain $key -Because "key '$key' must be present"
        }
    }

    It "PSVersion is a non-empty string" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.PSVersion | Should -Not -BeNullOrEmpty
        $result.PSVersion | Should -BeOfType [string]
    }

    It "OS is one of the recognised values" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.OS | Should -BeIn @("Windows", "Linux", "MacOS")
    }

    It "IsCore is a boolean" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.IsCore | Should -BeOfType [bool]
    }

    It "Is64BitOS is a boolean" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.Is64BitOS | Should -BeOfType [bool]
    }

    It "Is64BitProcess is a boolean" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.Is64BitProcess | Should -BeOfType [bool]
    }

    It "Architecture is a recognised value" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.Architecture | Should -BeIn @("x64", "x32", "ARM64", "ARM", "Unknown")
    }

    It "RuntimePreference is a non-empty string" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.RuntimePreference | Should -Not -BeNullOrEmpty
    }

    It "CurrentRuntime is net48 on Windows PowerShell and netX.Y on pwsh" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        If ( $PSVersionTable.PSEdition -eq "Desktop" ) {
            $result.CurrentRuntime | Should -Be "net48"
        } else {
            $result.CurrentRuntime | Should -Match '^net\d+\.\d+$'
        }
    }

    It "FrameworkPreference is a non-empty string" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.FrameworkPreference | Should -Not -BeNullOrEmpty
    }

    It "DefaultPSCore contains Version, Is64Bit, Path keys" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.DefaultPSCore.Keys | Should -Contain "Version"
        $result.DefaultPSCore.Keys | Should -Contain "Is64Bit"
        $result.DefaultPSCore.Keys | Should -Contain "Path"
    }

    It "BackgroundCheckCompleted is false when -SkipBackgroundCheck is set" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.BackgroundCheckCompleted | Should -Be $false
    }

    It "LocalPackageCheckCompleted is false when -SkipLocalPackageCheck is set" {
        $result = Get-PSEnvironment -SkipBackgroundCheck -SkipLocalPackageCheck
        $result.LocalPackageCheckCompleted | Should -Be $false
    }

    It "BackgroundCheckCompleted is true when background check runs" {
        $result = Get-PSEnvironment -SkipLocalPackageCheck
        $result.BackgroundCheckCompleted | Should -Be $true
    }

    It "LocalPackageCheckCompleted is true when local check runs against a missing folder" {
        # Folder does not exist - check still runs (and finds nothing)
        $result = Get-PSEnvironment -SkipBackgroundCheck -LocalPackageFolder (Join-Path ([System.IO.Path]::GetTempPath()) "no_pkg_$(Get-Random)")
        $result.LocalPackageCheckCompleted | Should -Be $true
    }

    It "InstalledLocalPackages is empty for a temp folder with no packages" {
        $emptyDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_empty_$(Get-Random)"
        New-Item -ItemType Directory -Path $emptyDir | Out-Null
        $result = Get-PSEnvironment -SkipBackgroundCheck -LocalPackageFolder $emptyDir
        $result.InstalledLocalPackages | Should -BeNullOrEmpty
        Remove-Item $emptyDir -Force
    }

    It "InstalledLocalPackages returns packages when a valid lib folder is supplied" {
        $libDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_lib_$(Get-Random)"
        New-Item -ItemType Directory -Path $libDir | Out-Null
        @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>LibPkg</id><version>3.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path (Join-Path $libDir "LibPkg.nuspec") -Encoding UTF8

        $result = Get-PSEnvironment -SkipBackgroundCheck -LocalPackageFolder $libDir
        $result.InstalledLocalPackages.Id | Should -Contain "LibPkg"

        Remove-Item $libDir -Recurse -Force
    }

}


# ---------------------------------------------------------------------------
Describe "Import-Dependency" {
# ---------------------------------------------------------------------------

    It "Runs without errors when called with no arguments" {
        { Import-Dependency } | Should -Not -Throw
    }

    It "Runs without errors with SuppressWarnings when loading a non-existent module" {
        { Import-Dependency -Module "NonExistentModule_$(Get-Random)" -SuppressWarnings } | Should -Not -Throw
    }

    It "Runs without errors with LoadWholePackageFolder when the folder does not exist" {
        $missingLib = Join-Path ([System.IO.Path]::GetTempPath()) "no_lib_$(Get-Random)"
        { Import-Dependency -LoadWholePackageFolder -LocalPackageFolder $missingLib } | Should -Not -Throw
    }

    Context "Logfile handling" {

        BeforeAll {
            $script:originalLogfile = Get-Logfile -WarningAction SilentlyContinue
            $script:callerLogfile = Join-Path ([System.IO.Path]::GetTempPath()) "pester_caller_$(Get-Random).log"
        }

        AfterAll {
            If ( $script:originalLogfile ) { Set-Logfile -Path $script:originalLogfile }
            Remove-Item -Path $script:callerLogfile -Force -ErrorAction SilentlyContinue
        }

        It "Keeps the caller's logfile with -KeepLogfile (regression: it was replaced by dependencies_import.log for good)" {
            Set-Logfile -Path $script:callerLogfile
            Import-Dependency -KeepLogfile
            Get-Logfile | Should -Be $script:callerLogfile
        }

        It "Switches back to the caller's logfile without -KeepLogfile" {
            Set-Logfile -Path $script:callerLogfile
            Import-Dependency
            Get-Logfile | Should -Be $script:callerLogfile
        }

    }

    It "Warns about a requested local package that is not in the folder" {
        $emptyLib = Join-Path ([System.IO.Path]::GetTempPath()) "empty_lib_$(Get-Random)"
        New-Item -ItemType Directory -Path $emptyLib | Out-Null
        $missing = "MissingPkg_$(Get-Random)"
        $warnings = Import-Dependency -LocalPackage $missing -LocalPackageFolder $emptyLib 3>&1 | ForEach-Object { "$_" }
        $warnings | Where-Object { $_ -like "*'$missing'*not found*" } | Should -Not -BeNullOrEmpty
        Remove-Item $emptyLib -Recurse -Force
    }

    Context "Which managed assemblies get loaded" {

        BeforeAll {
            $script:pickLib = Join-Path ([System.IO.Path]::GetTempPath()) "pester_picklib_$(Get-Random)"
            $rid = InModuleScope ImportDependency { $Script:runtimePreference[0] }

            # Compiles a class into <PackageRoot>/<SubFolder>/<Name>.dll, in the running edition so it loads there
            function script:New-TestAssembly {
                param($PackageRoot, $SubFolder, $TypeName)
                $dir = Join-Path $PackageRoot $SubFolder
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                Add-Type -TypeDefinition "public static class $( $TypeName ) { public static int Answer() { return 42; } }" `
                         -OutputAssembly (Join-Path $dir "$( $TypeName ).dll") -OutputType Library
            }
            function script:New-TestNuspec {
                param($PackageRoot, $Id)
                @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>$( $Id )</id><version>1.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path (Join-Path $PackageRoot "$( $Id ).nuspec") -Encoding UTF8
            }

            # ref/ holds compile-time stubs, lib/ the code that runs
            $script:refType = "PesterRefOnly$(Get-Random)"
            $script:libType = "PesterLibReal$(Get-Random)"
            $refPkg = Join-Path $script:pickLib "RefAndLib.1.0.0"
            New-TestAssembly -PackageRoot $refPkg -SubFolder "ref/netstandard2.0" -TypeName $script:refType
            New-TestAssembly -PackageRoot $refPkg -SubFolder "lib/netstandard2.0" -TypeName $script:libType
            New-TestNuspec -PackageRoot $refPkg -Id "RefAndLib"

            # lib/ is only a "not supported on this platform" stub, the real code is in runtimes/<rid>/lib
            $script:stubType = "PesterPlatformStub$(Get-Random)"
            $script:ridType = "PesterPlatformReal$(Get-Random)"
            $ridPkg = Join-Path $script:pickLib "PlatformSpecific.1.0.0"
            New-TestAssembly -PackageRoot $ridPkg -SubFolder "lib/netstandard2.0" -TypeName $script:stubType
            New-TestAssembly -PackageRoot $ridPkg -SubFolder "runtimes/$( $rid )/lib/netstandard2.0" -TypeName $script:ridType
            New-TestNuspec -PackageRoot $ridPkg -Id "PlatformSpecific"

            Import-Dependency -LocalPackage "RefAndLib", "PlatformSpecific" -LocalPackageFolder $script:pickLib
        }

        AfterAll {
            # Loaded assemblies stay locked by the process, so the cleanup may not remove everything
            Remove-Item -Path $script:pickLib -Recurse -Force -ErrorAction SilentlyContinue
        }

        It "Loads lib/, not the compile-only ref/" {
            ( $script:libType -as [type] ) | Should -Not -BeNullOrEmpty
            ( $script:refType -as [type] ) | Should -BeNullOrEmpty
        }

        It "Loads the platform-specific build from runtimes/<rid>/lib instead of the lib/ stub" {
            ( $script:ridType -as [type] ) | Should -Not -BeNullOrEmpty
            ( Invoke-Expression "[$( $script:ridType )]::Answer()" ) | Should -Be 42
            ( $script:stubType -as [type] ) | Should -BeNullOrEmpty
        }

    }

    It "Does not load excluded modules (WriteLog and ImportDependency are skipped)" {
        # If WriteLog is already loaded, importing it via Import-Dependency is a no-op
        # The function itself must not throw
        { Import-Dependency -Module "WriteLog" } | Should -Not -Throw
    }

    It "Loads a local package folder that exists but is empty without throwing" {
        $emptyLib = Join-Path ([System.IO.Path]::GetTempPath()) "empty_lib_$(Get-Random)"
        New-Item -ItemType Directory -Path $emptyLib | Out-Null
        { Import-Dependency -LocalPackageFolder $emptyLib -LoadWholePackageFolder } | Should -Not -Throw
        Remove-Item $emptyLib -Recurse -Force
    }

    Context "A package whose runtimes folder has no folder for the current platform" {

        BeforeAll {
            # Mirrors System.Threading 4.3.0: its runtimes/ folder only contains "aot" (no win-*, linux-*
            # or osx-* subfolder), so Get-BestRuntimePath throws for every platform. That throw used to
            # abort the whole load loop, leaving every later package unloaded.
            $script:aotLib = Join-Path ([System.IO.Path]::GetTempPath()) "pester_aotlib_$(Get-Random)"

            $aotPkg = Join-Path $script:aotLib "AaaAotOnly.1.0.0"
            New-Item -ItemType Directory -Path (Join-Path $aotPkg "runtimes/aot/lib/netcore50") -Force | Out-Null
            Set-Content -Path (Join-Path $aotPkg "runtimes/aot/lib/netcore50/x.dll") -Value "not a real assembly"
            @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>AaaAotOnly</id><version>1.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path (Join-Path $aotPkg "AaaAotOnly.nuspec") -Encoding UTF8

            # A real, loadable assembly in a package that sorts after the aot-only one. It is compiled in
            # the running edition, so it loads in Windows PowerShell and pwsh alike.
            $script:afterTypeName = "PesterAfterAot$(Get-Random)"
            $afterPkg = Join-Path $script:aotLib "ZzzAfterAot.1.0.0"
            $afterLibDir = Join-Path $afterPkg "lib/netstandard2.0"
            New-Item -ItemType Directory -Path $afterLibDir -Force | Out-Null
            Add-Type -TypeDefinition "public static class $( $script:afterTypeName ) { public static int Answer() { return 42; } }" `
                     -OutputAssembly (Join-Path $afterLibDir "ZzzAfterAot.dll") -OutputType Library
            @"
<?xml version="1.0" encoding="utf-8"?>
<package><metadata><id>ZzzAfterAot</id><version>1.0.0</version><description>X</description><authors>Y</authors></metadata></package>
"@ | Set-Content -Path (Join-Path $afterPkg "ZzzAfterAot.nuspec") -Encoding UTF8
        }

        AfterAll {
            # The loaded assembly stays locked by the process, so the cleanup may not remove everything
            Remove-Item -Path $script:aotLib -Recurse -Force -ErrorAction SilentlyContinue
        }

        It "Does not throw and still loads the packages after it" {
            { Import-Dependency -LocalPackageFolder $script:aotLib -LoadWholePackageFolder } | Should -Not -Throw
            ( $script:afterTypeName -as [type] ) | Should -Not -BeNullOrEmpty
            ( Invoke-Expression "[$( $script:afterTypeName )]::Answer()" ) | Should -Be 42
        }

        It "Does not count the missing platform runtime as a runtime failure" {
            $out = Import-Dependency -LocalPackageFolder $script:aotLib -LoadWholePackageFolder -Verbose 4>&1 | ForEach-Object { "$_" }
            $out | Where-Object { $_ -match "Runtime failed: \d+" } | Should -Match "Runtime failed: 0$"
        }

    }

}


# ---------------------------------------------------------------------------
Describe "Select-CompatiblePackage" {
# ---------------------------------------------------------------------------

    BeforeAll {
        # Two versions of the same package Id, each only compatible with a different target
        # framework -- mirrors an edition-split package like DuckDB.NET.Bindings.Full where a
        # Desktop-compatible 1.4.4 sits next to a Core-only 1.5.0 in the same lib folder.
        $script:dualDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_selectpkg_$(Get-Random)"

        $script:oldVersionPath = Join-Path $script:dualDir "DualPkg.1.0.0"
        New-Item -ItemType Directory -Path (Join-Path $script:oldVersionPath "lib/net48") -Force | Out-Null
        Set-Content -Path (Join-Path $script:oldVersionPath "lib/net48/DualPkg.dll") -Value "old"

        $script:newVersionPath = Join-Path $script:dualDir "DualPkg.2.0.0"
        New-Item -ItemType Directory -Path (Join-Path $script:newVersionPath "lib/net8.0") -Force | Out-Null
        Set-Content -Path (Join-Path $script:newVersionPath "lib/net8.0/DualPkg.dll") -Value "new"

        function script:New-TestPackage {
            param($Id, $Version, $Path)
            [PSCustomObject]@{ Id = $Id; Version = $Version; Path = $Path; Description = ""; Authors = ""; Source = "nuspec"; SizeMB = 0 }
        }

        $script:oldPkg = New-TestPackage -Id "DualPkg" -Version "1.0.0" -Path $script:oldVersionPath
        $script:newPkg = New-TestPackage -Id "DualPkg" -Version "2.0.0" -Path $script:newVersionPath

        # Several tests below override this module-scoped variable to force a specific edition's
        # framework preference deterministically; restore it in AfterAll so later test runs against
        # this same imported module instance still see the real, edition-derived value
        $script:originalFrameworkPreference = InModuleScope ImportDependency { $Script:frameworkPreference }
    }

    AfterAll {
        Remove-Item -Path $script:dualDir -Recurse -Force -ErrorAction SilentlyContinue
        InModuleScope ImportDependency -Parameters @{ Original = $script:originalFrameworkPreference } {
            $Script:frameworkPreference = $Original
        }
    }

    It "Returns a single package unchanged when there is no duplicate Id" {
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg } {
            $result = @( Select-CompatiblePackage -Package @( $OldPkg ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "1.0.0"
        }
    }

    It "Picks the older version when only its framework is compatible" {
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg; NewPkg = $script:newPkg } {
            $Script:frameworkPreference = @("net48")
            $result = @( Select-CompatiblePackage -Package @( $OldPkg, $NewPkg ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "1.0.0"
        }
    }

    It "Picks the newer version when only its framework is compatible" {
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg; NewPkg = $script:newPkg } {
            $Script:frameworkPreference = @("net8.0")
            $result = @( Select-CompatiblePackage -Package @( $OldPkg, $NewPkg ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "2.0.0"
        }
    }

    It "Never returns both versions of the same Id, even when both are compatible" {
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg; NewPkg = $script:newPkg } {
            $Script:frameworkPreference = @("net48", "net8.0")
            $result = @( Select-CompatiblePackage -Package @( $OldPkg, $NewPkg ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "2.0.0"
        }
    }

    It "Falls back to the highest version when none are compatible" {
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg; NewPkg = $script:newPkg } {
            $Script:frameworkPreference = @("net481")
            $result = @( Select-CompatiblePackage -Package @( $OldPkg, $NewPkg ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "2.0.0"
        }
    }

    It "Treats a package with no lib folder as always compatible and picks the highest version" {
        $runtimeOnlyDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_selectpkg_rt_$(Get-Random)"
        $v1 = Join-Path $runtimeOnlyDir "RtPkg.1.0.0"
        $v2 = Join-Path $runtimeOnlyDir "RtPkg.2.0.0"
        New-Item -ItemType Directory -Path (Join-Path $v1 "runtimes/win-x64/native") -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $v2 "runtimes/win-x64/native") -Force | Out-Null

        $pkg1 = [PSCustomObject]@{ Id = "RtPkg"; Version = "1.0.0"; Path = $v1 }
        $pkg2 = [PSCustomObject]@{ Id = "RtPkg"; Version = "2.0.0"; Path = $v2 }

        InModuleScope ImportDependency -Parameters @{ Pkg1 = $pkg1; Pkg2 = $pkg2 } {
            $result = @( Select-CompatiblePackage -Package @( $Pkg1, $Pkg2 ) )
            $result.Count | Should -Be 1
            $result[0].Version | Should -Be "2.0.0"
        }

        Remove-Item -Path $runtimeOnlyDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It "Keeps unrelated package Ids independent" {
        $otherPkg = [PSCustomObject]@{ Id = "OtherPkg"; Version = "9.9.9"; Path = $script:newVersionPath }
        InModuleScope ImportDependency -Parameters @{ OldPkg = $script:oldPkg; NewPkg = $script:newPkg; OtherPkg = $otherPkg } {
            $Script:frameworkPreference = @("net48", "net8.0")
            $result = @( Select-CompatiblePackage -Package @( $OldPkg, $NewPkg, $OtherPkg ) )
            $result.Count | Should -Be 2
            ( $result.Id | Sort-Object -Unique ) | Should -Be @( "DualPkg", "OtherPkg" )
        }
    }

    It "Prefers a release over its pre-release, and does not choke on a long pre-release tag" {
        # Packages without a lib folder count as compatible, so only the version decides
        $packages = @( "1.0.0-beta.1", "1.0.0", "8.0.0-preview.7.23375.6", "0.9.0" ) | ForEach-Object {
            [PSCustomObject]@{ Id = "PrePkg"; Version = $_; Path = $script:dualDir }
        }
        InModuleScope ImportDependency -Parameters @{ Packages = $packages } {
            ( Select-CompatiblePackage -Package $Packages -ErrorAction Stop ).Version | Should -Be "8.0.0-preview.7.23375.6"
            ( Select-CompatiblePackage -Package @( $Packages | Where-Object { $_.Version -notlike "8*" } ) -ErrorAction Stop ).Version | Should -Be "1.0.0"
        }
    }

}


# ---------------------------------------------------------------------------
Describe "Get-BestManagedPath and Get-BestRuntimePath" {
# ---------------------------------------------------------------------------

    BeforeAll {
        $script:pathPkg = Join-Path ([System.IO.Path]::GetTempPath()) "pester_paths_$(Get-Random)"
        $script:rid = InModuleScope ImportDependency { $Script:runtimePreference[0] }
        $script:bestTfm = InModuleScope ImportDependency { $Script:frameworkPreference[0] }
        $script:worstTfm = InModuleScope ImportDependency { $Script:frameworkPreference[-1] }
        $script:nativeExt = InModuleScope ImportDependency { switch ( $Script:os ) { "Windows" { "dll" } "MacOS" { "dylib" } default { "so" } } }

        function script:New-TestFile {
            param($RelativePath)
            $path = Join-Path $script:pathPkg $RelativePath
            New-Item -ItemType Directory -Path ( Split-Path $path -Parent ) -Force | Out-Null
            Set-Content -Path $path -Value "x"
        }
    }

    AfterEach {
        Remove-Item -Path $script:pathPkg -Recurse -Force -ErrorAction SilentlyContinue
    }

    It "Takes runtimes/<rid>/lib over lib/ for the same framework" {
        New-TestFile "lib/netstandard2.0/A.dll"
        New-TestFile "runtimes/$( $script:rid )/lib/netstandard2.0/A.dll"
        InModuleScope ImportDependency -Parameters @{ Root = $script:pathPkg } {
            Get-BestManagedPath -PackageRoot $Root | Should -Match 'runtimes[\\/].+[\\/]lib[\\/]netstandard2\.0$'
        }
    }

    It "Keeps lib/ when it has the better framework match" {
        New-TestFile "lib/$( $script:bestTfm )/A.dll"
        New-TestFile "runtimes/$( $script:rid )/lib/$( $script:worstTfm )/A.dll"
        InModuleScope ImportDependency -Parameters @{ Root = $script:pathPkg } {
            Get-BestManagedPath -PackageRoot $Root | Should -Be ( Join-Path $Root "lib/$( $Script:frameworkPreference[0] )" | Get-Item ).FullName
        }
    }

    It "Returns nothing for a lib/ with only NuGet's _._ placeholder" {
        New-TestFile "lib/netstandard2.0/_._"
        InModuleScope ImportDependency -Parameters @{ Root = $script:pathPkg } {
            Get-BestManagedPath -PackageRoot $Root | Should -BeNullOrEmpty
        }
    }

    It "Returns the native folder, not a managed one under runtimes/<rid>/lib" {
        New-TestFile "runtimes/$( $script:rid )/lib/netstandard2.0/Managed.dll"
        New-TestFile "runtimes/$( $script:rid )/native/native.$( $script:nativeExt )"
        InModuleScope ImportDependency -Parameters @{ Root = $script:pathPkg } {
            Get-BestRuntimePath -PackageRoot $Root | Should -Match '[\\/]native$'
        }
    }

}


# ---------------------------------------------------------------------------
Describe "Register-AssemblyRedirect" {
# ---------------------------------------------------------------------------

    BeforeAll {
        Register-AssemblyRedirect

        # A tiny unsigned assembly in a flat folder, to test the folder lookup without loading it upfront
        $script:redirectDir = Join-Path ([System.IO.Path]::GetTempPath()) "pester_redirect_$(Get-Random)"
        New-Item -ItemType Directory -Path $script:redirectDir | Out-Null
        # pwsh's Add-Type gives the assembly a random identity regardless of the file name, so rename the file
        # to its real identity afterwards (that is what the folder lookup relies on)
        $compiled = Join-Path $script:redirectDir "PesterRedirect$(Get-Random).tmp"
        Add-Type -TypeDefinition "public class PesterRedirectMarker$(Get-Random) { }" -OutputAssembly $compiled -OutputType Library
        $script:redirectAsmName = [System.Reflection.AssemblyName]::GetAssemblyName($compiled).Name
        Move-Item -Path $compiled -Destination (Join-Path $script:redirectDir "$( $script:redirectAsmName ).dll")

        # Same assembly again under a wrong file name -- must not be returned for a request of that file name
        Copy-Item -Path (Join-Path $script:redirectDir "$( $script:redirectAsmName ).dll") -Destination (Join-Path $script:redirectDir "WrongFileName.dll")

        # A native-looking (non .NET) file that must be ignored, like duckdb.dll in a flat folder
        [System.IO.File]::WriteAllBytes((Join-Path $script:redirectDir "NotManaged.dll"), [byte[]](1..64))

        Register-AssemblyRedirect -Path $script:redirectDir

        $script:sma = [System.Management.Automation.PSObject].Assembly
        $script:smaToken = ( $script:sma.GetName().GetPublicKeyToken() | ForEach-Object { $_.ToString("x2") } ) -join ""
    }

    AfterAll {
        Remove-Item $script:redirectDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    It "Compiles the resolver type and registers it" {
        [ImportDependency.AssemblyRedirect]::IsRegistered | Should -Be $true
    }

    It "Can be called repeatedly without throwing and keeps folders unique" {
        { Register-AssemblyRedirect -Path $script:redirectDir; Register-AssemblyRedirect } | Should -Not -Throw
        @( [ImportDependency.AssemblyRedirect]::Folders | Where-Object { $_ -eq $script:redirectDir } ).Count | Should -Be 1
    }

    It "Warns and ignores a folder that does not exist" {
        $missing = Join-Path ([System.IO.Path]::GetTempPath()) "no_redirect_$(Get-Random)"
        Register-AssemblyRedirect -Path $missing -WarningVariable w -WarningAction SilentlyContinue
        $w.Count | Should -BeGreaterThan 0
        [ImportDependency.AssemblyRedirect]::Folders | Should -Not -Contain $missing
    }

    It "Redirects a request for a different version to the already loaded assembly" {
        $result = [ImportDependency.AssemblyRedirect]::Resolve("System.Management.Automation, Version=99.0.0.0, Culture=neutral, PublicKeyToken=$( $script:smaToken )")
        $result | Should -Be $script:sma
    }

    It "Does not redirect when the public key token differs" {
        $result = [ImportDependency.AssemblyRedirect]::Resolve("System.Management.Automation, Version=99.0.0.0, Culture=neutral, PublicKeyToken=0000000000000000")
        $result | Should -BeNullOrEmpty
    }

    It "Does not answer satellite resource requests" {
        $result = [ImportDependency.AssemblyRedirect]::Resolve("System.Management.Automation.resources, Version=3.0.0.0, Culture=de-DE, PublicKeyToken=$( $script:smaToken )")
        $result | Should -BeNullOrEmpty
    }

    It "Returns nothing for an unknown assembly" {
        [ImportDependency.AssemblyRedirect]::Resolve("Does.Not.Exist$(Get-Random), Version=1.0.0.0") | Should -BeNullOrEmpty
    }

    It "Loads a not yet loaded assembly from a registered folder" {
        $result = [ImportDependency.AssemblyRedirect]::Resolve("$( $script:redirectAsmName ), Version=9.9.9.9, Culture=neutral, PublicKeyToken=null")
        $result | Should -Not -BeNullOrEmpty
        $result.GetName().Name | Should -Be $script:redirectAsmName
    }

    It "Does not load a file whose assembly name differs from its file name" {
        [ImportDependency.AssemblyRedirect]::Resolve("WrongFileName, Version=1.0.0.0") | Should -BeNullOrEmpty
    }

    It "Ignores a non .NET dll in a registered folder" {
        [ImportDependency.AssemblyRedirect]::Resolve("NotManaged, Version=1.0.0.0") | Should -BeNullOrEmpty
    }

    It "Import-Dependency accepts -RedirectAssemblies without throwing" {
        { Import-Dependency -RedirectAssemblies } | Should -Not -Throw
    }

}
