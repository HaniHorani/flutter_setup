# Universal Flutter Installer (v2) Implementation Plan

> **For agentic workers:** Implement task-by-task with TDD (Pester 3.4 tests first, verify fail, implement, verify pass, commit).

**Goal:** Rebuild `flutter_setup` into a modular, idempotent, PowerShell 5.1-compatible Windows installer that sets up Git, Flutter, Android Studio, Android SDK, Gradle cache, VS Code (+ Flutter/Dart extensions), Android licenses, and an Android Emulator on any Windows 10/11 machine (online or offline, admin or non-admin, safe or unsafe user paths).

**Architecture:** `setup.ps1` orchestrates 6 shared library modules in `lib/` and 8 independent component descriptors in `components/` using a two-stage flow: Stage 1 performs preflight, discovery, smart version comparison, 10-second timed prompts, and smart UAC; Stage 2 executes installations unattended, applies Registry-safe environment variables (`REG_EXPAND_SZ`), verifies each component, and runs `flutter doctor`.

**Architecture Diagram:**

```mermaid
graph TD
    BAT[run.bat] --> MAIN[setup.ps1 Orchestrator]
    subgraph "lib/ Shared Modules"
        COM[Common.ps1]
        ENV[EnvVars.ps1]
        ARC[Archive.ps1]
        DL[Download.ps1]
        SRC[Sources.ps1]
        PRE[Preflight.ps1]
    end
    subgraph "components/ Unified Contract"
        C1[Git.ps1]
        C2[Flutter.ps1]
        C3[AndroidStudio.ps1]
        C4[AndroidSdk.ps1]
        C5[Gradle.ps1]
        C6[VSCode.ps1]
        C7[Licenses.ps1]
        C8[Emulator.ps1]
    end
    MAIN --> COM & ENV & ARC & DL & SRC & PRE
    MAIN --> C1 & C2 & C3 & C4 & C5 & C6 & C7 & C8
```

**Tech Stack:** Windows PowerShell 5.1+, Pester 3.4.0 (built-in), WinRAR / 7-Zip / UnRAR, .NET Registry API, BITS / Invoke-WebRequest (TLS 1.2).

**Spec:** [2026-12-20-universal-flutter-installer-design.md](file:///c:/Users/H_H/Desktop/flutter_setup/docs/superpowers/specs/2026-12-20-universal-flutter-installer-design.md)

## Global Constraints

- PowerShell 5.1 compatible: NO `` `u{...} `` escapes, NO `??` / `?:` operators, NO `pwsh`-only cmdlets.
- Pure ASCII log tags (`[OK]`, `[SKIP]`, `[WARN]`, `[FAIL]`, `[INFO]`); any script with Arabic text saved as UTF-8 with BOM.
- Extraction chain: Installed `WinRAR.exe` -> local `winrar*.exe`/`wrar*.exe` `/S` -> online `rarlab.com` `/S` -> installed `7z.exe` -> portable `UnRAR.exe` (for `.rar`). NEVER `Expand-Archive` or `tar.exe`.
- Registry PATH writes MUST preserve `REG_EXPAND_SZ` and never expand `%VAR%`.
- Timed prompts default to 10 seconds (`-PromptTimeoutSeconds 10`) and pick the safe existing/local option on timeout.
- All unit tests use Pester 3.4 syntax (`Should Be`, `Should Throw`, `Mock`, `Assert-MockCalled`) and run cleanly with zero side effects on the host machine.

---

### Task 1: Core Utilities (`lib/Common.ps1`)
- **Files:** Create `lib/Common.ps1`, `tests/Common.Tests.ps1`
- **Produces:** `Initialize-SetupLog`, `Write-SetupLog`, `Read-TimedChoice`, `Test-IsSafePath`, `Get-UserElevationType`, `Compare-SemanticVersion`, `Get-ParsedVersionFromName`, `Invoke-ExternalProcess`, `Register-CreatedPath`, `Invoke-SetupRollback`, `Reset-CreatedPaths`.
- **Tests:** Verify ASCII logging without `u{...}`, safe/unsafe path detection (spaces, Arabic, clean ASCII), semantic version comparison (`3.24.0 < 3.41.6`, `3.41.6 == 3.41.6`, pre-release), filename version extraction, timed choice default in `-NonInteractive`, rollback deletes only tracked dirs.

### Task 2: Registry-Safe Environment Variables (`lib/EnvVars.ps1`)
- **Files:** Create `lib/EnvVars.ps1`, `tests/EnvVars.Tests.ps1`
- **Produces:** `Get-RawPathString`, `Merge-PathEntries`, `Remove-PathEntriesMatching`, `Add-RegistryPathEntries`, `Remove-RegistryPathEntries`, `Set-SetupEnvVar`, `Send-EnvironmentChangeBroadcast`.
- **Tests:** Verify deduplication, case-insensitive matching, preservation of `%SystemRoot%` unexpanded strings, removal of old `flutter\bin` entries only when requested, and `REG_EXPAND_SZ` preservation using a temporary registry test key or mocked registry helper.

### Task 3: Archive Extraction (`lib/Archive.ps1`)
- **Files:** Create `lib/Archive.ps1`, `tests/Archive.Tests.ps1`
- **Produces:** `Get-ArchiveExtension`, `Find-ExtractorTool`, `Get-LocalWinRARInstaller`, `Install-WinRARSilent`, `Expand-ArchiveAtomic`, `Get-WinRARErrorLogSummary`.
- **Tests:** Verify extension detection (`.tar.gz`, `.rar`, `.zip`, `.7z`), WinRAR-first priority chain (WinRAR -> local installer -> 7-Zip -> UnRAR -> fail; never `Expand-Archive`/`tar.exe`), atomic staging & backup-restore on failure, verification via marker file (not "non-empty dir").

### Task 4: Downloads & Smart Source Resolution (`lib/Download.ps1`, `lib/Sources.ps1`)
- **Files:** Create `lib/Download.ps1`, `lib/Sources.ps1`, `tests/Sources.Tests.ps1`
- **Produces:** `Test-InternetConnection`, `Invoke-FileDownload`, `Test-FileSha256`, `Get-LocalPackageCandidates`, `Get-OnlineReleaseInfo`, `Resolve-ComponentSource`.
- **Tests:** Verify `Latest` (default) picks `3.41.6` over `3.24.0` while `Alphabetical` picks alphabetically, SHA256 pass/fail, `Resolve-ComponentSource` matrix (offline+local, offline+missing, online+missing, online+outdated local, online+up-to-date local), `.part` atomic caching into writable dir with `%TEMP%` fallback.

### Task 5: Preflight & Safe Paths (`lib/Preflight.ps1`)
- **Files:** Create `lib/Preflight.ps1`, `tests/Preflight.Tests.ps1`
- **Produces:** `Get-SafeInstallPaths`, `Test-DiskSpaceSufficient`, `Get-LockingProcesses`, `Stop-LockingServices`, `Invoke-PreflightChecks`.
- **Tests:** Verify unsafe user profile (`C:\Users\أحمد علي` or `C:\Users\John Doe`) redirects Flutter/SDK/Gradle to `C:\src\...` and sets `GRADLE_USER_HOME`; safe profile keeps defaults; per-drive disk space calculation (`archiveSize * 2.5`); locking process detection.

### Task 6: 8 Independent Components (`components/*.ps1`)
- **Files:** Create `components/Git.ps1`, `Flutter.ps1`, `AndroidStudio.ps1`, `AndroidSdk.ps1`, `Gradle.ps1`, `VSCode.ps1`, `Licenses.ps1`, `Emulator.ps1`, `tests/Components.Tests.ps1`
- **Produces:** `Get-AllSetupComponents` returning ordered component descriptors with `Name`, `DisplayName`, `Required`, `DependsOn`, `Test`, `Resolve`, `Install`, `Verify`, `ApplyEnv`.
- **Tests:** Verify contract compliance for all 8 components, Android SDK root detection (`platform-tools\adb.exe` inside nested `Sdk/`), Android Studio `/D=` unquoted argument & ZIP fallback, Git MinGit vs full installer fallback, Flutter version detection, VS Code `.vsix` vs online extension install, Emulator system-image selection.

### Task 7: Main Orchestrator, Launcher, Docs & Sandbox
- **Files:** Rewrite `setup.ps1`, update `run.bat`, `README.md`, `RM.md`, create `sandbox/clean-machine.wsb`, `tests/Orchestrator.Tests.ps1`, `tests/Run-AllTests.ps1`.
- **Tests:** Full Pester test suite (`.\tests\Run-AllTests.ps1`) + live `.\setup.ps1 -DryRun -NonInteractive` on the user's machine verifying zero modifications and accurate detection of installed tools.
