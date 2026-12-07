BeforeAll {
    Import-Module "$PSScriptRoot/../InstallDependency" -Force

    # Install-Dependency prefers the NuGet source named "NuGet v2" over any other one, and installs with
    # -Force, so an untrusted source does not prompt. So the tests only need that source to exist: they add
    # it when it is missing and remove it again in AfterAll. The machine's other sources (e.g. a private
    # feed, or an untrusted source a CI runner ships with) and the PSGallery trust setting are left alone.
    $script:addedNuGetSource = $false
    try {
        if ( -not ( Get-PackageSource -ProviderName NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "NuGet v2" } ) ) {
            Register-PackageSource -Name "NuGet v2" -Location "https://www.nuget.org/api/v2" -ProviderName NuGet -Trusted -ErrorAction Stop | Out-Null
            $script:addedNuGetSource = $true
        }
    } catch {
        Write-Warning "Could not register the 'NuGet v2' test source: $( $_.Exception.Message )"
    }

    # Builds a fake Get-PSEnvironment result. PackageManagement/PowerShellGet
    # are always set to "healthy" versions here: leaving them blank makes
    # Install-Dependency believe they're outdated and call the (unmocked,
    # real) Install-Package -Force to "fix" them, which we never want during
    # a test run.
    function New-FakePSEnvironment {
        param(
            [bool]$IsElevated = $false,
            [string]$ExecutingUser = "TestUser",
            [array]$InstalledModules = @(),
            [array]$InstalledLocalPackages = @(),
            [array]$InstalledGlobalPackages = @()
        )
        [PSCustomObject]@{
            IsCore                   = $false
            PSVersion                = "5.1.0"
            PSEdition                = "Desktop"
            OS                       = "Windows"
            Architecture             = "x64"
            ExecutingUser            = $ExecutingUser
            IsElevated               = $IsElevated
            ExecutionPolicy          = [PSCustomObject]@{ Process = "RemoteSigned" }
            PackageManagement        = "1.4.7"
            PowerShellGet            = "2.2.5"
            InstalledModules         = $InstalledModules
            InstalledLocalPackages   = $InstalledLocalPackages
            InstalledGlobalPackages  = $InstalledGlobalPackages
        }
    }
}

Describe "Install-Dependency" {

    BeforeEach {

        # Isolate the module from the real machine state without mocking
        # network-facing/installing cmdlets that Pester cannot mock reliably:
        #
        # - WriteLog's functions (Get-Logfile/Set-Logfile/Write-Log/...) are
        #   NOT mocked: Write-Log's -Severity parameter is typed as the
        #   [LogSeverity] enum, which lives inside the WriteLog module and is
        #   not resolvable from a Pester-generated mock proxy, so mocking it
        #   blows up parameter binding. Running WriteLog for real is cheap
        #   and side effects are contained by running from a temp folder.
        #
        # - Get-PackageSource/Get-Package/Find-Package/Install-Package (all
        #   from PackageManagement) declare provider-dependent DYNAMIC
        #   parameter sets ("NuGet" vs "PowerShellGet"). Pester's mock proxy
        #   flattens those into a single static parameter set, which makes
        #   ordinary calls like `Get-PackageSource -ProviderName ...` fail
        #   with "Parameter set cannot be resolved" even though the real
        #   cmdlet handles it fine. So these run for real too: they're
        #   read-only/safe (Get-PackageSource), or a no-op for the nonsense
        #   package names used below (Find-Package finds nothing, so
        #   Install-Package is never actually reached), or short-circuited
        #   before Install-Package is reached by the "already installed"
        #   skip logic (see the package skip-logic tests below).

        $script:testWorkDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "InstallDependencyTests_$( [guid]::NewGuid() )"
        New-Item -Path $script:testWorkDir -ItemType Directory -Force | Out-Null
        Push-Location $script:testWorkDir

        $script:testLocalFolder = Join-Path -Path $script:testWorkDir -ChildPath "lib"

        Mock -ModuleName InstallDependency Get-PSEnvironment { New-FakePSEnvironment }

        Mock -ModuleName InstallDependency Find-Module    { @() }
        Mock -ModuleName InstallDependency Install-Module { }
        Mock -ModuleName InstallDependency Update-Module  { }

    }

    AfterEach {
        Pop-Location
        if (Test-Path $script:testWorkDir) {
            Remove-Item $script:testWorkDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Context "Elevation checks" {

        It "Throws when GlobalPackage is requested without elevation" {
            { Install-Dependency -GlobalPackage "SomePackage" -LocalPackageFolder $script:testLocalFolder } | Should -Throw
        }

        It "Does not require elevation for Module or LocalPackage" {
            { Install-Dependency -Module "SomeModule" -LocalPackage "definitely-nonexistent-package-installdependency-tests" -LocalPackageFolder $script:testLocalFolder } | Should -Not -Throw
        }

    }

    Context "Nothing to install" {

        It "Completes without throwing when no parameters are specified" {
            { Install-Dependency } | Should -Not -Throw
        }

        It "Logs that there is nothing to install for each category" {
            Install-Dependency
            $logContent = Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw
            $logContent | Should -Match "There is no module to install"
            $logContent | Should -Match "There is no package to install"
        }

    }

    Context "Module installation" {

        It "Installs a module that is not yet present" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Install-Module -Times 1 -ParameterFilter { $Name -eq "DemoModule" -and $Scope -eq "CurrentUser" }
        }

        It "Updates a module when Get-PSEnvironment reports an older installed version" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledModules @( [PSCustomObject]@{ Name = "DemoModule"; Version = "1.0.0" } )
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Update-Module -Times 1 -ParameterFilter { $Name -eq "DemoModule" }
            Should -Invoke -ModuleName InstallDependency Install-Module -Times 0
        }

        It "Does nothing when Get-PSEnvironment reports the current version already installed" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"1.0.0" }
            }
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledModules @( [PSCustomObject]@{ Name = "DemoModule"; Version = "1.0.0" } )
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Install-Module -Times 0
            Should -Invoke -ModuleName InstallDependency Update-Module -Times 0
        }

        It "Uses AllUsers scope when the session is elevated" {
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -IsElevated $true -ExecutingUser "Admin"
            }
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Install-Module -Times 1 -ParameterFilter { $Scope -eq "AllUsers" }
        }

        It "Resolves dependencies via Find-Module unless -ExcludeDependencies is set" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Find-Module -ParameterFilter { $IncludeDependencies -eq $true }
        }

        It "Updates a module whose installed version is a pre-release of the available version (regression: 2.0.0-preview3 compared as 2.0.3, newer than 2.0.0)" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = "2.0.0" }
            }
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledModules @( [PSCustomObject]@{ Name = "DemoModule"; Version = "2.0.0-preview3" } )
            }

            Install-Dependency -Module "DemoModule"

            Should -Invoke -ModuleName InstallDependency Update-Module -Times 1 -ParameterFilter { $Name -eq "DemoModule" }
        }

        It "Still installs the other modules when one fails, then throws with the failed name (regression: failures were only logged, counted as installed, and one failure skipped all later modules)" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }
            Mock -ModuleName InstallDependency Install-Module {
                if ( $Name -eq "BrokenModule" ) { throw "boom" }
            }

            { Install-Dependency -Module "BrokenModule", "GoodModule" } | Should -Throw "*BrokenModule*"

            Should -Invoke -ModuleName InstallDependency Install-Module -Times 1 -ParameterFilter { $Name -eq "GoodModule" }
        }

        It "Skips dependency resolution when -ExcludeDependencies is set" {
            Mock -ModuleName InstallDependency Find-Module {
                param($Name)
                [PSCustomObject]@{ Name = $Name; Version = [Version]"2.0.0" }
            }

            Install-Dependency -Module "DemoModule" -ExcludeDependencies

            Should -Invoke -ModuleName InstallDependency Find-Module -ParameterFilter { -not $IncludeDependencies }
        }

    }

    Context "Local package installation" {

        It "Does not throw when no matching package is found, and still creates the local package folder" {
            { Install-Dependency -LocalPackage "definitely-nonexistent-package-installdependency-tests" -LocalPackageFolder $script:testLocalFolder } | Should -Not -Throw
            Test-Path $script:testLocalFolder | Should -BeTrue
        }

        It "Keeps a PSCustomObject package entry intact instead of stringifying it (regression: -LocalPackage was typed [String[]], which coerced PSCustomObjects to strings before the function body ever ran)" {
            $verboseOutput = Install-Dependency `
                -LocalPackage ( [PSCustomObject]@{ name = "definitely-nonexistent-package-installdependency-tests"; version = "1.2.3" } ) `
                -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies -Verbose 4>&1 | Out-String

            $verboseOutput | Should -Match "Looking for definitely-nonexistent-package-installdependency-tests with version 1\.2\.3"
            $verboseOutput | Should -Not -Match "without specific version"
        }

        It "Skips a package that Get-PSEnvironment reports as already installed at a newer version" {
            # Newtonsoft.Json is a small, stable, dependency-free NuGet package - real Find-Package
            # lookup, but pinning a version far beyond anything real guarantees the skip triggers
            # regardless of whatever the actual latest version happens to be.
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledLocalPackages @( [PSCustomObject]@{ Id = "Newtonsoft.Json"; Version = "999.999.999" } )
            }

            # -ExcludeDependencies keeps this a single-package NuGet v2 lookup instead of a
            # full dependency-graph resolution, which can otherwise take a long time for a
            # popular package like Newtonsoft.Json.
            Install-Dependency -LocalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $logContent = Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw
            $logContent | Should -Match "Newtonsoft\.Json is already installed with version 999\.999\.999 \(local\), skipping"
            $logContent | Should -Not -Match "Installing Newtonsoft\.Json"
        }

        It "Installs a pinned version even when a newer version of the same Id already exists locally (regression: dual-version installs for edition-split packages like DuckDB.NET were silently skipped because any newer sibling version was treated as already covering the pin)" {
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledLocalPackages @( [PSCustomObject]@{ Id = "Newtonsoft.Json"; Version = "999.999.999" } )
            }

            Install-Dependency -LocalPackage ( [PSCustomObject]@{ name = "Newtonsoft.Json"; version = "12.0.1" } ) -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $logContent = Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw
            $logContent | Should -Match "Newtonsoft\.Json 12\.0\.1 is pinned but not yet installed"
            $logContent | Should -Not -Match "skipping"

            $found = Get-LocalPackage -NugetRoot $script:testLocalFolder
            ( $found | Where-Object { $_.Id -eq "Newtonsoft.Json" -and $_.Version -eq "12.0.1" } ) | Should -Not -BeNullOrEmpty
        }

        It "Skips a pinned version only when that exact version is already installed, not just any version of the same Id" {
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -InstalledLocalPackages @(
                    [PSCustomObject]@{ Id = "Newtonsoft.Json"; Version = "12.0.1" }
                    [PSCustomObject]@{ Id = "Newtonsoft.Json"; Version = "999.999.999" }
                )
            }

            Install-Dependency -LocalPackage ( [PSCustomObject]@{ name = "Newtonsoft.Json"; version = "12.0.1" } ) -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $logContent = Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw
            $logContent | Should -Match "Newtonsoft\.Json 12\.0\.1 is already installed \(local\), skipping"
        }

    }

    Context "Global package installation" {

        BeforeEach {
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -IsElevated $true -ExecutingUser "Admin"
            }
        }

        It "Does not throw for an elevated session with no matching package" {
            { Install-Dependency -GlobalPackage "definitely-nonexistent-package-installdependency-tests" -LocalPackageFolder $script:testLocalFolder } | Should -Not -Throw
        }

        It "Neither creates the local package folder nor returns output for a global-only install (regression: it created .\lib, e.g. in C:\Windows\System32, and returned the folder object)" {
            $output = Install-Dependency -GlobalPackage "definitely-nonexistent-package-installdependency-tests" -LocalPackageFolder $script:testLocalFolder

            $output | Should -BeNullOrEmpty
            Test-Path $script:testLocalFolder | Should -BeFalse
        }

        It "Keeps a PSCustomObject package entry intact instead of stringifying it (regression: -GlobalPackage was typed [String[]])" {
            $verboseOutput = Install-Dependency `
                -GlobalPackage ( [PSCustomObject]@{ name = "definitely-nonexistent-package-installdependency-tests"; version = "1.2.3" } ) `
                -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies -Verbose 4>&1 | Out-String

            $verboseOutput | Should -Match "Looking for definitely-nonexistent-package-installdependency-tests with version 1\.2\.3"
            $verboseOutput | Should -Not -Match "without specific version"
        }

        It "Skips a package that Get-PSEnvironment reports as already installed globally at a newer version" {
            Mock -ModuleName InstallDependency Get-PSEnvironment {
                New-FakePSEnvironment -IsElevated $true -ExecutingUser "Admin" -InstalledGlobalPackages @( [PSCustomObject]@{ Id = "Newtonsoft.Json"; Version = "999.999.999" } )
            }

            Install-Dependency -GlobalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $logContent = Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw
            $logContent | Should -Match "Newtonsoft\.Json is already installed with version 999\.999\.999 \(global\), skipping"
            $logContent | Should -Not -Match "Installing Newtonsoft\.Json"
        }

    }

    Context "Switch parameters" {

        It "Accepts -SuppressWarnings without throwing" {
            { Install-Dependency -SuppressWarnings } | Should -Not -Throw
        }

        It "Accepts -KeepLogfile without throwing" {
            { Install-Dependency -KeepLogfile } | Should -Not -Throw
        }

        It "Accepts -KeepPackage without throwing" {
            { Install-Dependency -KeepPackage } | Should -Not -Throw
        }

    }

    Context "Logfile (regression: -KeepLogfile replaced the caller's logfile and never switched back, and a throw skipped switching back)" {

        BeforeEach {
            $script:callerLogfile = Join-Path $script:testWorkDir "caller.log"
            Set-Logfile -Path $script:callerLogfile
        }

        It "Keeps logging into the caller's logfile with -KeepLogfile" {
            Install-Dependency -KeepLogfile

            Get-Logfile | Should -Be $script:callerLogfile
            Get-Content -Path $script:callerLogfile -Raw | Should -Match "There is no module to install"
            Test-Path (Join-Path $script:testWorkDir "dependencies_install.log") | Should -BeFalse
        }

        It "Logs into dependencies_install.log and switches back to the caller's logfile without -KeepLogfile" {
            Install-Dependency

            Get-Logfile | Should -Be $script:callerLogfile
            Get-Content -Path (Join-Path $script:testWorkDir "dependencies_install.log") -Raw | Should -Match "There is no module to install"
        }

        It "Switches back to the caller's logfile when it throws" {
            Mock -ModuleName InstallDependency Get-PreferredPackageSource { }    # no usable package source

            { Install-Dependency -LocalPackage "SomePackage" -LocalPackageFolder $script:testLocalFolder } | Should -Throw "*No usable*"

            Get-Logfile | Should -Be $script:callerLogfile
        }

    }

    Context "KeepPackage switch (regression: Install-Package -Destination leaves the raw .nupkg as a sibling of the extracted lib/ref/runtimes folders, which broke Import-Dependency's loader)" {

        It "Removes the .nupkg file from LocalPackageFolder after a real install by default" {
            # Newtonsoft.Json is small, stable, dependency-free -- -ExcludeDependencies keeps this a
            # single real download instead of a full dependency-graph resolution.
            Install-Dependency -LocalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $nupkgFiles = @( Get-ChildItem -Path $script:testLocalFolder -Filter "*.nupkg" -Recurse -File -ErrorAction SilentlyContinue )
            $nupkgFiles.Count | Should -Be 0
        }

        It "Keeps the .nupkg file in LocalPackageFolder when -KeepPackage is specified" {
            Install-Dependency -LocalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies -KeepPackage

            $nupkgFiles = @( Get-ChildItem -Path $script:testLocalFolder -Filter "*.nupkg" -Recurse -File -ErrorAction SilentlyContinue )
            $nupkgFiles.Count | Should -BeGreaterThan 0
        }

        It "Does not remove unrelated files in LocalPackageFolder when no package was actually installed" {
            New-Item -Path $script:testLocalFolder -ItemType Directory -Force | Out-Null
            $preExistingNupkg = Join-Path $script:testLocalFolder "SomeOther.1.0.0.nupkg"
            Set-Content -Path $preExistingNupkg -Value "placeholder"

            Install-Dependency -LocalPackage "definitely-nonexistent-package-installdependency-tests" -LocalPackageFolder $script:testLocalFolder

            Test-Path $preExistingNupkg | Should -BeTrue
        }

        It "Keeps .nupkg files that were already in LocalPackageFolder when it installs another package (regression: the clean-up removed every .nupkg, also ones kept by an earlier -KeepPackage run)" {
            New-Item -Path $script:testLocalFolder -ItemType Directory -Force | Out-Null
            $keptNupkg = Join-Path $script:testLocalFolder "SomeOther.1.0.0.nupkg"
            Set-Content -Path $keptNupkg -Value "placeholder"

            Install-Dependency -LocalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            Test-Path $keptNupkg | Should -BeTrue
            @( Get-ChildItem -Path $script:testLocalFolder -Filter "*.nupkg" -Recurse -File ).Count | Should -Be 1
        }

        It "Leaves a .nuspec behind when removing the .nupkg, so the package stays discoverable by Get-LocalPackage (regression: deleting the .nupkg outright removed the package's only metadata source, so Import-Dependency stopped finding it entirely)" {
            Install-Dependency -LocalPackage "Newtonsoft.Json" -LocalPackageFolder $script:testLocalFolder -ExcludeDependencies

            $nuspecFiles = @( Get-ChildItem -Path $script:testLocalFolder -Filter "*.nuspec" -Recurse -File -ErrorAction SilentlyContinue )
            $nuspecFiles.Count | Should -BeGreaterThan 0

            $found = Get-LocalPackage -NugetRoot $script:testLocalFolder
            ($found | Where-Object { $_.Id -eq "Newtonsoft.Json" }) | Should -Not -BeNullOrEmpty
        }

    }

}

Describe "Install-NuGetPackage" {

    BeforeEach {
        $script:testOutputDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "InstallDependencyTests_$( [guid]::NewGuid() )"
        New-Item -Path $script:testOutputDir -ItemType Directory -Force | Out-Null

        Mock -ModuleName InstallDependency Invoke-RestMethod {
            [PSCustomObject]@{ versions = @("1.0.0", "1.1.0", "2.0.0") }
        }
        Mock -ModuleName InstallDependency Invoke-WebRequest { }
        Mock -ModuleName InstallDependency Expand-Archive    { }
        Mock -ModuleName InstallDependency Remove-Item       { }
        Mock -ModuleName InstallDependency Move-Item         { }
    }

    AfterEach {
        if (Test-Path $script:testOutputDir) {
            Remove-Item $script:testOutputDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It "Resolves the latest version when -Version is not specified" {
        Install-NuGetPackage -PackageId "DemoPackage" -OutputDir $script:testOutputDir

        Should -Invoke -ModuleName InstallDependency Invoke-RestMethod -Times 1
        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -ParameterFilter { $Uri -like "*demopackage.2.0.0.nupkg" }
    }

    It "Resolves the latest stable version, not a newer pre-release (regression: the last index entry can be e.g. 2.0.0-rc.1)" {
        Mock -ModuleName InstallDependency Invoke-RestMethod {
            [PSCustomObject]@{ versions = @("1.0.0", "1.1.0", "2.0.0-rc.1") }
        }

        Install-NuGetPackage -PackageId "DemoPackage" -OutputDir $script:testOutputDir

        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -ParameterFilter { $Uri -like "*demopackage.1.1.0.nupkg" }
    }

    It "Uses the specified version when provided and skips version lookup" {
        Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testOutputDir

        Should -Invoke -ModuleName InstallDependency Invoke-RestMethod -Times 0
        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -ParameterFilter { $Uri -like "*demopackage.1.5.0.nupkg" }
    }

    It "Removes the downloaded nupkg by default" {
        Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testOutputDir

        Should -Invoke -ModuleName InstallDependency Remove-Item -Times 1
    }

    It "Keeps the downloaded nupkg when -KeepPackage is specified" {
        Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testOutputDir -KeepPackage

        Should -Invoke -ModuleName InstallDependency Remove-Item -Times 0
        Should -Invoke -ModuleName InstallDependency Move-Item -Times 1 -ParameterFilter { $Destination -like "*demopackage.1.5.0.nupkg" }
    }

    It "Returns the path to the extracted package" {
        $result = Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testOutputDir
        $result | Should -Be (Join-Path $script:testOutputDir "demopackage.1.5.0")
    }

    It "Extracts into a folder named after the lowercased package id and version" {
        Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testOutputDir

        Should -Invoke -ModuleName InstallDependency Expand-Archive -ParameterFilter {
            $DestinationPath -eq (Join-Path $script:testOutputDir "demopackage.1.5.0")
        }
    }

}

Describe "Install-NuGetPackage without mocked extraction" {
    # Regression: Expand-Archive on Windows PowerShell 5.1 only accepts the .zip extension, so every .nupkg
    # failed there -- the mocked tests above could not see that. Only the download is mocked here: it copies
    # a small local zip, so this runs offline.

    BeforeEach {
        $script:testOutputDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "InstallDependencyTests_$( [guid]::NewGuid() )"
        $source = Join-Path -Path $script:testOutputDir -ChildPath "source"
        New-Item -Path $source -ItemType Directory -Force | Out-Null
        Set-Content -Path (Join-Path $source "demopackage.nuspec") -Value "<package />"
        $script:testPackageZip = Join-Path -Path $script:testOutputDir -ChildPath "source.zip"
        Compress-Archive -Path (Join-Path $source "*") -DestinationPath $script:testPackageZip

        # Not created here: Install-NuGetPackage has to create it
        $script:testLibDir = Join-Path -Path $script:testOutputDir -ChildPath "lib"

        Mock -ModuleName InstallDependency Invoke-WebRequest { Copy-Item -Path $script:testPackageZip -Destination $OutFile }
    }

    AfterEach {
        if (Test-Path $script:testOutputDir) {
            Remove-Item $script:testOutputDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It "Extracts the package into an output folder that did not exist yet and removes the download" {
        $result = Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testLibDir

        Test-Path (Join-Path $result "demopackage.nuspec") | Should -BeTrue
        @( Get-ChildItem -Path $script:testLibDir -File ).Count | Should -Be 0
    }

    It "Keeps the download as .nupkg with -KeepPackage" {
        Install-NuGetPackage -PackageId "DemoPackage" -Version "1.5.0" -OutputDir $script:testLibDir -KeepPackage

        Test-Path (Join-Path $script:testLibDir "demopackage.1.5.0.nupkg") | Should -BeTrue
    }

}

Describe "Install-VcRedist" -Skip:([System.Environment]::OSVersion.Platform -ne 'Win32NT') {
    # Install-VcRedist itself short-circuits to "return $true" on non-Windows before ever touching
    # Get-PSEnvironment/Request-Choice/Invoke-WebRequest/Start-Process (vcredist is a Windows-only
    # concept), so none of the mocked behaviour below is reachable off Windows. [System.Environment]::
    # OSVersion.Platform is used over $IsWindows because $IsWindows does not exist in Windows
    # PowerShell 5.1 (Desktop edition only defines it from PS 6+).

    BeforeAll {
        # The vcredist status comes from ImportDependency's Get-PSEnvironment, which reads it live
        function New-FakeVcRedistEnvironment {
            param([bool]$Installed)
            [PSCustomObject]@{ VcRedist = [PSCustomObject]@{ Installed = $Installed; Is64Bit = $Installed; Versions = $null } }
        }
    }

    BeforeEach {
        Mock -ModuleName InstallDependency Invoke-WebRequest { }
        Mock -ModuleName InstallDependency Start-Process     { }
    }

    It "Returns true without installing when already installed" {
        Mock -ModuleName InstallDependency Get-PSEnvironment { New-FakeVcRedistEnvironment -Installed $true }

        Install-VcRedist -Force | Should -BeTrue

        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -Times 0
        Should -Invoke -ModuleName InstallDependency Start-Process -Times 0
    }

    It "Installs when missing and -Force is used, skipping the prompt" {
        $script:vcRedistCheckCount = 0
        Mock -ModuleName InstallDependency Get-PSEnvironment {
            $script:vcRedistCheckCount++
            New-FakeVcRedistEnvironment -Installed ( $script:vcRedistCheckCount -gt 1 )
        }

        Install-VcRedist -Force | Should -BeTrue

        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -Times 1
        Should -Invoke -ModuleName InstallDependency Start-Process -Times 1 -ParameterFilter { $ArgumentList -eq "/install /q /norestart" }
    }

    It "Prompts and skips the install when the user declines" {
        Mock -ModuleName InstallDependency Get-PSEnvironment { New-FakeVcRedistEnvironment -Installed $false }
        Mock -ModuleName InstallDependency Request-Choice { 2 } # "No"

        Install-VcRedist | Should -BeFalse

        Should -Invoke -ModuleName InstallDependency Request-Choice -Times 1
        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -Times 0
    }

    It "Prompts and installs when the user accepts" {
        $script:vcRedistCheckCount = 0
        Mock -ModuleName InstallDependency Get-PSEnvironment {
            $script:vcRedistCheckCount++
            New-FakeVcRedistEnvironment -Installed ( $script:vcRedistCheckCount -gt 1 )
        }
        Mock -ModuleName InstallDependency Request-Choice { 1 } # "Yes"

        Install-VcRedist | Should -BeTrue

        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -Times 1
    }

    It "Returns false when the re-check after installing still shows it missing" {
        Mock -ModuleName InstallDependency Get-PSEnvironment { New-FakeVcRedistEnvironment -Installed $false }

        Install-VcRedist -Force | Should -BeFalse
    }

    It "Downloads from the provided -DownloadUri without BITS (regression: BITS fails in remote sessions and scheduled tasks)" {
        $script:vcRedistCheckCount = 0
        Mock -ModuleName InstallDependency Get-PSEnvironment {
            $script:vcRedistCheckCount++
            New-FakeVcRedistEnvironment -Installed ( $script:vcRedistCheckCount -gt 1 )
        }

        Install-VcRedist -Force -DownloadUri "https://example.com/vc_redist.x64.exe"

        Should -Invoke -ModuleName InstallDependency Invoke-WebRequest -ParameterFilter { $Uri -eq "https://example.com/vc_redist.x64.exe" }
    }

}

Describe "Grant-LogonAsBatchRight" -Skip:([System.Environment]::OSVersion.Platform -ne 'Win32NT') {

    It "Compiles its native helper and reports the lookup error for an unknown account (regression: -Language CSharpVersion3 failed on pwsh, and kernel32 GetLastError could report 0, which means granted)" {
        # An account that does not exist fails in LookupAccountName, before any policy is opened or changed,
        # so this is safe to run, elevated or not
        Grant-LogonAsBatchRight -UserName "definitely-nonexistent-user-installdependency-tests" -ErrorVariable grantErrors -ErrorAction SilentlyContinue

        $grantErrors.Count | Should -Be 1
        "$( $grantErrors[0] )" | Should -Match "Win32 error code 1332"    # ERROR_NONE_MAPPED
    }

}

Describe "Compare-PackageVersion" {
    # Regression: versions were compared as [version]($v -replace '[^0-9.]', '0'), which made 8.0.0-rc.2
    # newer than 8.0.0 and threw for 1.0.0-alpha.1.2

    It "<Version> compared to <Other> is <Expected>" -ForEach @(
        @{ Version = "8.0.0-rc.2";      Other = "8.0.0";       Expected = -1 }
        @{ Version = "8.0.0";           Other = "8.0.0-rc.2";  Expected = 1 }
        @{ Version = "2.0.0-preview3";  Other = "2.0.0";       Expected = -1 }
        @{ Version = "1.0.0-alpha.1.2"; Other = "1.0.0";       Expected = -1 }
        @{ Version = "1.0.0-rc.2";      Other = "1.0.0-rc.1";  Expected = 1 }
        @{ Version = "1.0";             Other = "1.0.0";       Expected = 0 }
        @{ Version = "13.0.3";          Other = "13.0.10";     Expected = -1 }
        @{ Version = "999.999.999";     Other = "13.0.3";      Expected = 1 }
        @{ Version = "1.2.3+build5";    Other = "1.2.3";       Expected = 0 }
    ) {
        InModuleScope InstallDependency -Parameters $_ {
            param($Version, $Other, $Expected)
            Compare-PackageVersion -Version $Version -Other $Other | Should -Be $Expected
        }
    }

}

AfterAll {
    if ( $script:addedNuGetSource ) {
        Unregister-PackageSource -Name "NuGet v2" -ProviderName NuGet -ErrorAction SilentlyContinue
    }
    Remove-Module "InstallDependency" -Force -ErrorAction SilentlyContinue
}
