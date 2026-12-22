#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
. (Join-Path $repoRoot "lib\Archive.ps1")
. (Join-Path $repoRoot "lib\Sources.ps1")
. (Join-Path $repoRoot "lib\KitBuilder.ps1")
. (Join-Path $repoRoot "components\AndroidSdk.ps1")

$packagesDir = Resolve-PackagesDirectory -EngineRoot $repoRoot

Describe "End-to-End Real WinRAR Pack, Atomic Extract & Isolated Component Tests" {
    It "packs with WinRAR (respecting exclusions), atomically replaces destination, and detects SDK root" {
        $winrar = Get-WinRARExecutable
        if (-not $winrar) {
            Write-Warning "WinRAR not installed on this machine; skipping real WinRAR E2E test."
            return
        }

        $root = Join-Path $TestDrive "e2e_winrar"
        $srcSdk = Join-Path $root "src_sdk"
        New-Item -ItemType Directory -Path (Join-Path $srcSdk "platform-tools"), (Join-Path $srcSdk ".temp") -Force | Out-Null
        Set-Content -Path (Join-Path $srcSdk "platform-tools\adb.exe") -Value "FAKE_ADB_V2"
        Set-Content -Path (Join-Path $srcSdk ".temp\junk.tmp") -Value "JUNK"

        $rarFile = Join-Path $root "Android.rar"
        $packRes = Invoke-WinRARRepackAtomic -SourcePath $srcSdk -DestinationArchive $rarFile -Exclusions (Get-ArchiveRepackExclusions -Target "AndroidSdk")
        $packRes.Success | Should Be $true
        Test-Path $rarFile | Should Be $true

        $destSdk = Join-Path $root "dest_sdk"
        New-Item -ItemType Directory -Path $destSdk -Force | Out-Null
        Set-Content -Path (Join-Path $destSdk "stale_old.txt") -Value "STALE"

        $ext = Find-ExtractorTool -ArchiveExtension ".rar"
        $exRes = Expand-ArchiveAtomic -ArchivePath $rarFile -DestinationPath $destSdk -Extractor $ext -ExpectedMarkerRelativePath "platform-tools\adb.exe" -ReplaceTarget
        $exRes.Success | Should Be $true

        $foundRoot = Find-AndroidSdkRoot -BaseSdkPath $destSdk
        $foundRoot | Should Be $destSdk
        Test-Path (Join-Path $destSdk "platform-tools\adb.exe") | Should Be $true
        Test-Path (Join-Path $destSdk "stale_old.txt") | Should Be $false
        Test-Path (Join-Path $destSdk ".temp\junk.tmp") | Should Be $false
    }

    It "Invoke-BatchCommand succeeds when BOTH batch path and arguments contain spaces" {
        $spDir = Join-Path $TestDrive "Microsoft VS Code"
        New-Item -ItemType Directory -Path $spDir -Force | Out-Null
        $bat = Join-Path $spDir "code.cmd"
        Set-Content -Path $bat -Value "@echo OFF`r`necho ARGS:%~1|%~2"

        $r = Invoke-BatchCommand -BatchPath $bat -ArgumentList @("--install-extension", "C:\Path With Spaces\Dart-Code.vsix") -TimeoutSeconds 15
        $r.ExitCode | Should Be 0
        $r.StdOut.Trim() | Should Be "ARGS:--install-extension|C:\Path With Spaces\Dart-Code.vsix"
    }

    It "extracts real MinGit archive into isolated folder and runs git --version successfully" {
        $minGit = Get-ChildItem -Path $packagesDir -Filter "MinGit*.zip" -ErrorAction SilentlyContinue | Select-Object -First 1
        $ext = Find-ExtractorTool -ArchiveExtension ".zip"
        if (-not $minGit -or -not $ext) { return }

        $dest = Join-Path $TestDrive "isolated_mingit"
        $exRes = Expand-ArchiveAtomic -ArchivePath $minGit.FullName -DestinationPath $dest -Extractor $ext -ExpectedMarkerRelativePath "cmd\git.exe" -ReplaceTarget
        $exRes.Success | Should Be $true

        $gitExe = Join-Path $dest "cmd\git.exe"
        $r = Invoke-ExternalProcess -FilePath $gitExe -ArgumentList @("--version") -TimeoutSeconds 15
        $r.ExitCode | Should Be 0
        $r.StdOut | Should Match 'git version 2\.'
    }

    It "merges real android-studio-plugins.rar non-destructively without deleting pre-existing user plugins" {
        $plugArc = Get-ChildItem -Path $packagesDir -Filter "android-studio-plugins*.rar" -ErrorAction SilentlyContinue | Select-Object -First 1
        $ext = Find-ExtractorTool -ArchiveExtension ".rar"
        if (-not $plugArc -or -not $ext) { return }

        $destPlugins = Join-Path $TestDrive "isolated_as_plugins"
        $customPlugin = Join-Path $destPlugins "my-custom-plugin"
        New-Item -ItemType Directory -Path $customPlugin -Force | Out-Null
        Set-Content -Path (Join-Path $customPlugin "keep.txt") -Value "user_plugin"

        $exRes = Expand-ArchiveAtomic -ArchivePath $plugArc.FullName -DestinationPath $destPlugins -Extractor $ext -ExpectedMarkerRelativePath "Dart" -MergeIntoDestination
        $exRes.Success | Should Be $true
        Test-Path (Join-Path $destPlugins "Dart") | Should Be $true
        Test-Path (Join-Path $destPlugins "flutter-intellij") | Should Be $true
        Test-Path (Join-Path $customPlugin "keep.txt") | Should Be $true
    }
}
