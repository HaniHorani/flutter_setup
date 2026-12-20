#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
. (Join-Path $repoRoot "lib\Archive.ps1")
. (Join-Path $repoRoot "lib\KitBuilder.ps1")
. (Join-Path $repoRoot "components\AndroidSdk.ps1")

Describe "End-to-End Real WinRAR Pack & Atomic Extract" {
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
}
