#Requires -Version 5.1
<#
.SYNOPSIS
    VS Code (User Setup - zero admin) + Flutter & Dart extensions.
#>

function Find-VSCodeCli {
    $cmd = Get-Command -Name "code.cmd" -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) { return $cmd.Source }
    $candidates = @(
        "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd",
        "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd"
    )
    foreach ($p in $candidates) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Test-VSCodeFlutterExtensionInstalled {
    param([string]$CodeCli)
    if (-not $CodeCli -or -not (Test-Path $CodeCli)) { return $false }
    $r = Invoke-BatchCommand -BatchPath $CodeCli -ArgumentList @("--list-extensions") -TimeoutSeconds 20
    if ($r.ExitCode -eq 0 -and $r.StdOut -match 'Dart-Code\.flutter') {
        return $true
    }
    return $false
}

function New-VSCodeComponent {
    return [PSCustomObject]@{
        Name        = "VSCode"
        DisplayName = "VS Code + Flutter Extension"
        Required    = $false
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $cli = Find-VSCodeCli
            if (-not $cli) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $null; Detail = "code.cmd not found" }
            }
            $hasExt = Test-VSCodeFlutterExtensionInstalled -CodeCli $cli
            if (-not $hasExt) {
                return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $cli; Detail = "VS Code installed, missing Dart-Code.flutter extension" }
            }
            return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $cli; Detail = "VS Code + Flutter extension ready" }
        }
        Resolve     = {
            param($Ctx)
            $existingCli = Find-VSCodeCli
            if ($existingCli -and -not $Ctx.Force) {
                $vsixCands = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("*dart*.vsix", "*flutter*.vsix") -Strategy "Latest")
                if ($vsixCands.Count -gt 0 -or (-not $Ctx.Offline -and $Ctx.OnlineAvailable)) {
                    return [PSCustomObject]@{
                        SourceType = "Action"; LocalPath = $null; LocalFileName = $null;
                        LocalVersion = $null; DownloadUrl = $null; OnlineVersion = $null; UpdateAvailable = $false;
                        NeedsElevation = $false; ExtensionsOnly = $true; Reason = ""
                    }
                }
            }
            $src = Resolve-ComponentSource -ComponentName "VSCode" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("VSCodeUserSetup*.exe", "VSCodeSetup*.exe") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $Ctx.OnlineAvailable -Offline:$Ctx.Offline
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
            $src | Add-Member -NotePropertyName "ExtensionsOnly" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            $cli = Find-VSCodeCli
            $needAppInstall = (-not $cli) -or $Ctx.Force
            if ($needAppInstall -and -not $Source.ExtensionsOnly) {
                $filePath = $Source.LocalPath
                if ($Source.SourceType -eq "Download") {
                    $dl = Invoke-FileDownload -Url $Source.DownloadUrl -FileName $Source.OnlineFileName -CacheDirectory $Ctx.ScriptPath
                    if (-not $dl.Success) { return [PSCustomObject]@{ Success = $false; Path = $null; Error = $dl.Error } }
                    $filePath = $dl.FilePath
                }
                if (-not $filePath) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No VS Code installer available." }
                }

                # /SUPPRESSMSGBOXES prevents Inno Setup User Installer warning when running under an elevated Admin token
                $rawArgs = "/VERYSILENT /SUPPRESSMSGBOXES /CLOSEAPPLICATIONS /NORESTART /MERGETASKS=!runcode,addcontextmenufiles,addcontextmenufolders,addtopath"
                $r = Invoke-ExternalProcess -FilePath $filePath -RawArguments $rawArgs -Hidden
                if ($r.ExitCode -ne 0) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "VS Code installer exited with code $($r.ExitCode)." }
                }
                $cli = Find-VSCodeCli
                if (-not $cli) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "VS Code installed but code.cmd not found." }
                }
            }

            # Install Flutter & Dart extensions (local .vsix first: Dart BEFORE Flutter!)
            if (-not (Test-VSCodeFlutterExtensionInstalled -CodeCli $cli)) {
                $dartVsix = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("*dart*.vsix") -Strategy "Latest")
                $flutterVsix = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("*flutter*.vsix") -Strategy "Latest")
                $orderedVsix = @()
                if ($dartVsix.Count -gt 0) { $orderedVsix += $dartVsix[0] }
                if ($flutterVsix.Count -gt 0) { $orderedVsix += $flutterVsix[0] }

                if ($orderedVsix.Count -gt 0) {
                    foreach ($v in $orderedVsix) {
                        $extRes = Invoke-BatchCommand -BatchPath $cli -ArgumentList @("--install-extension", $v.FullName, "--force") -TimeoutSeconds 120
                        if ($extRes.ExitCode -ne 0) {
                            Write-SetupLog -Message "VS Code extension install warning for $($v.Name) (exit $($extRes.ExitCode))." -Level WARN
                        }
                    }
                } elseif (-not $Ctx.Offline -and $Ctx.OnlineAvailable) {
                    $extRes = Invoke-BatchCommand -BatchPath $cli -ArgumentList @("--install-extension", "Dart-Code.flutter", "--force") -TimeoutSeconds 180
                    if ($extRes.ExitCode -ne 0) {
                        Write-SetupLog -Message "VS Code online Flutter extension install warning (exit $($extRes.ExitCode))." -Level WARN
                    }
                } else {
                    Write-SetupLog -Message "VS Code installed, but Dart-Code.flutter extension skipped (offline & no .vsix)." -Level WARN
                }
            }

            $extNowInstalled = Test-VSCodeFlutterExtensionInstalled -CodeCli $cli
            if ($Source.ExtensionsOnly -and -not $extNowInstalled) {
                return [PSCustomObject]@{ Success = $false; Path = $cli; Error = "Failed to install VS Code Dart-Code.flutter extension." }
            }

            return [PSCustomObject]@{ Success = $true; Path = $cli; Error = "" }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            if ($InstallPath -and (Test-Path $InstallPath)) {
                $binDir = Split-Path -Parent $InstallPath
                Add-RegistryPathEntries -Entries @($binDir) -Scope $Ctx.PathScope -RequireExisting | Out-Null
            }
        }
        Verify      = {
            param($Ctx)
            $cli = Find-VSCodeCli
            if (-not $cli) {
                return [PSCustomObject]@{ Success = $false; Version = $null; Path = $null }
            }
            $hasLocalVsix = $Ctx -and $Ctx.ScriptPath -and (@(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("*flutter*.vsix") -Strategy "Latest").Count -gt 0)
            if ($hasLocalVsix -or ($Ctx -and -not $Ctx.Offline -and $Ctx.OnlineAvailable)) {
                $extOk = Test-VSCodeFlutterExtensionInstalled -CodeCli $cli
                return [PSCustomObject]@{ Success = $extOk; Version = $null; Path = $cli }
            }
            return [PSCustomObject]@{ Success = $true; Version = $null; Path = $cli }
        }
    }
}
