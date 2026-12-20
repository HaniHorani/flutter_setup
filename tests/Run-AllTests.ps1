#Requires -Version 5.1
<#
.SYNOPSIS
    Runs the complete Pester unit & integration test suite for Universal Flutter Installer.
#>
[CmdletBinding()]
param()

$testDir = $PSScriptRoot
Write-Host "Running Universal Flutter Installer test suite from: $testDir" -ForegroundColor Cyan

$result = Invoke-Pester -Path $testDir -PassThru
Write-Host ""
Write-Host ("Test Summary: Total={0}, Passed={1}, Failed={2}, Skipped={3}" -f $result.TotalCount, $result.PassedCount, $result.FailedCount, $result.SkippedCount) -ForegroundColor $(if ($result.FailedCount -eq 0) { "Green" } else { "Red" })

if ($result.FailedCount -gt 0) {
    exit 1
}
exit 0
