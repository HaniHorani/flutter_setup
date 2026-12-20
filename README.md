# Universal Flutter Setup for Windows (v2) / مثبّت Flutter الشامل لويندوز

A modular, idempotent, PowerShell 5.1-compatible installer that sets up a complete Flutter development environment on **any Windows 10/11 (64-bit) machine** — online or offline, admin or non-admin, with clean or non-ASCII/spaced user paths.

سكربت معياري وموثوق يجهّز بيئة تطوير Flutter كاملة على **أي جهاز Windows 10/11 (64-bit)** — بإنترنت أو بدونه، بصلاحيات مسؤول أو بدونها، وحتى لو كان اسم المستخدم يحتوي مسافات أو أحرفاً عربية.

## What It Installs / ما الذي يثبته

1. **Git for Windows** (Required — prefers portable `MinGit` without admin; falls back to `Git-*.exe`)
2. **Flutter SDK** (Required — atomic extraction with backup/restore + SHA256 verification on download)
3. **Android Studio** (Optional — silent NSIS install with unquoted `/D=`, or portable ZIP fallback without admin)
4. **Android SDK** (Optional — local archive with automatic `platform-tools\adb.exe` root detection, or online `cmdline-tools` + `sdkmanager`)
5. **Gradle Cache** (Optional — Offline mode; verified via `.gradle\caches`)
6. **VS Code + Flutter/Dart Extensions** (Optional — User Setup without admin + offline `.vsix` or online extension install)
7. **Android SDK Licenses** (Optional — auto-accepted via `flutter doctor --android-licenses`)
8. **Android Emulator (AVD)** (Optional — creates an AVD if a local `system-image` exists in the SDK)

## Key Features / أبرز المزايا

- **Idempotent:** Automatically detects and skips already-installed healthy components.
- **Local-First + Smart Updates:** Uses local files first. When internet is available, checks latest official versions and asks with a **10-second countdown** (defaults safely to existing/local if unanswered). Downloaded packages are verified and cached back into the folder to keep your offline kit fresh.
- **Smart Upfront UAC:** All prompts and elevation happen in Stage 1 (first minute), then Stage 2 runs unattended to completion. Split-token admins elevate once; standard users never elevate the whole script so `PATH` and files always stay in the user's own profile.
- **Safe Path Redirection:** If `%USERPROFILE%` has spaces or Arabic/non-ASCII characters, automatically installs to `C:\src` and sets `GRADLE_USER_HOME`.
- **WinRAR-First Extraction:** Uses installed `WinRAR.exe` → local `winrar*.exe`/`wrar*.exe` `/S` → online `rarlab.com` download → `7-Zip` → portable `UnRAR.exe` (for `.rar`). Never uses slow `Expand-Archive` or `tar.exe`.
- **Registry-Safe PATH:** Updates `PATH` via Registry preserving `REG_EXPAND_SZ` without expanding `%SystemRoot%` or other variables.
- **Persistent Logs:** Always saved to `%LOCALAPPDATA%\FlutterSetup\logs\setup-<timestamp>.log`.

## Quick Start / التشغيل السريع

```bat
run.bat
```

Preview what will happen without making any changes:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -DryRun
```

## Parameters / المعاملات

| Parameter | Values / Type | Default | Description |
| --- | --- | --- | --- |
| `-Mode` | `Offline`, `Official` | `Offline` | `Official` lets Android Studio manage SDK & Gradle |
| `-ArchiveStrategy` | `Latest`, `Alphabetical` | `Latest` | How to pick when multiple archives exist (`Latest` sorts by semantic version then date) |
| `-PathScope` | `User`, `Machine` | `User` | Scope for `PATH` and environment variables |
| `-FlutterRoot` | path | `%USERPROFILE%\develop` (or `C:\src`) | Custom Flutter parent folder |
| `-AndroidSdkRoot` | path | `%LOCALAPPDATA%\Android\Sdk` (or `C:\src\Android\Sdk`) | Custom Android SDK root |
| `-Offline` | switch | Off | Skip all internet checks and downloads |
| `-DryRun` | switch | Off | Show plan without modifying anything |
| `-Update` | switch | Off | Auto-update outdated components without prompting |
| `-Force` | switch | Off | Reinstall even if already healthy |
| `-PromptTimeoutSeconds` | `0..120` | `10` | Countdown seconds before picking safe default |
| `-Skip` | `string[]` | `@()` | Component names to skip (e.g. `-Skip Emulator,VSCode`) |
| `-NonInteractive` | switch | Off | No prompts and no final pause (CI/automation) |

## Project Structure / هيكل المشروع

```text
flutter_setup/
├── run.bat                  # Quick launcher
├── setup.ps1                # Two-stage orchestrator
├── lib/                     # Shared modules (Common, EnvVars, Archive, Download, Sources, Preflight)
├── components/              # 8 independent component modules + Registry
├── tests/                   # Pester 3.4 unit & integration tests (Run-AllTests.ps1)
└── sandbox/                 # Windows Sandbox config (clean-machine.wsb)
```

## Running Unit Tests / تشغيل اختبارات الوحدة

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\tests\Run-AllTests.ps1"
```

---

For an Arabic quick-start guide, see [RM.md](RM.md).
