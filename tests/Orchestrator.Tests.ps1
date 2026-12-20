#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
$setupScript = Join-Path $repoRoot "setup.ps1"

Describe "setup.ps1 Orchestrator" {
    Context "DryRun on host machine" {
        It "completes cleanly with exit code 0 and makes no changes in DryRun + Offline + NonInteractive mode" {
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive 2>&1
            $LASTEXITCODE | Should Be 0
            $joined = ($out | Out-String)
            $joined | Should Match 'DRY-RUN'
            $joined | Should Match 'Git'
            $joined | Should Match 'Flutter'
            $joined | Should Not Match 'u\{'
        }
    }

    Context "Skip parameter" {
        It "honors -Skip for optional components in DryRun" {
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -Skip @("Emulator", "VSCode") 2>&1
            $LASTEXITCODE | Should Be 0
            $joined = ($out | Out-String)
            $joined | Should Match 'Emulator.*Skip'
            $joined | Should Match 'VSCode.*Skip'
        }
    }
}
