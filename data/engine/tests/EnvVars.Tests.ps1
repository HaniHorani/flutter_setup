#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
$commonPath = Join-Path $repoRoot "lib\Common.ps1"
$envVarsPath = Join-Path $repoRoot "lib\EnvVars.ps1"
if (Test-Path $commonPath) { . $commonPath }
if (Test-Path $envVarsPath) { . $envVarsPath }

Describe "lib/EnvVars.ps1" {
    Context "Merge-PathEntries" {
        It "deduplicates case-insensitively and preserves unexpanded environment variables" {
            $raw = "%SystemRoot%\system32;C:\Tools\;c:\tools;C:\Users\H_H\develop\flutter\bin"
            $result = Merge-PathEntries -CurrentRawPath $raw -EntriesToAdd @("C:\Users\H_H\develop\flutter\bin\", "C:\src\Android\Sdk\platform-tools")
            $result.MergedPath | Should Be "%SystemRoot%\system32;C:\Tools;C:\Users\H_H\develop\flutter\bin;C:\src\Android\Sdk\platform-tools"
            $result.Added.Count | Should Be 1
            $result.Added[0] | Should Be "C:\src\Android\Sdk\platform-tools"
        }

        It "handles empty current PATH cleanly" {
            $result = Merge-PathEntries -CurrentRawPath "" -EntriesToAdd @("C:\src\flutter\bin")
            $result.MergedPath | Should Be "C:\src\flutter\bin"
            $result.Added.Count | Should Be 1
        }
    }

    Context "Remove-PathEntriesMatching" {
        It "removes only entries matching the wildcard pattern while keeping others intact" {
            $raw = "%SystemRoot%\system32;C:\old\flutter\bin;C:\Users\H_H\AppData\Local\Android\Sdk\platform-tools"
            $cleaned = Remove-PathEntriesMatching -CurrentRawPath $raw -Pattern "*\flutter\bin"
            $cleaned | Should Be "%SystemRoot%\system32;C:\Users\H_H\AppData\Local\Android\Sdk\platform-tools"
        }
    }

    Context "Registry REG_EXPAND_SZ preservation" {
        It "writes and reads PATH using REG_EXPAND_SZ without expanding %VAR%" {
            $testSubKey = "Software\FlutterSetupTest_" + ([guid]::NewGuid().ToString("N"))
            try {
                $val = "%USERPROFILE%\develop\flutter\bin;%SystemRoot%\system32"
                Set-RegistryPathValue -Hive "CurrentUser" -SubKey $testSubKey -ValueName "TestPath" -Value $val

                $readBack = Get-RegistryPathValue -Hive "CurrentUser" -SubKey $testSubKey -ValueName "TestPath"
                $readBack | Should Be $val

                $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($testSubKey, $false)
                try {
                    $rk.GetValueKind("TestPath") | Should Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
                } finally {
                    $rk.Close()
                }
            } finally {
                [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($testSubKey, $false)
            }
        }
    }
}
