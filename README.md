# Flutter Setup Script / سكربت إعداد Flutter

This README is aligned with the current behavior of [setup.ps1](setup.ps1) and [run.bat](run.bat).
هذا الملف محدث حسب السلوك الحالي في [setup.ps1](setup.ps1) و [run.bat](run.bat).

## Current Defaults / القيم الافتراضية الحالية

- Default mode: Offline
- Archive strategy: Alphabetical
- PATH scope: User
- Flutter root: `%USERPROFILE%\develop`
- Android SDK root: `%LOCALAPPDATA%\Android\Sdk`
- Archive extraction policy: WinRAR-only
- Extraction mode: Parallel
- Max parallel extractions: 3

`run.bat` currently runs:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" -Mode Offline -ExtractionMode Parallel -MaxParallelExtractions 3
```

## Prerequisites / المتطلبات الأساسية

- Windows 10/11
- PowerShell 5.0+
- Administrator privileges
- WinRAR installed, OR WinRAR installer available in project folder:
   - installer name pattern: `winrar*.exe` or `wrar*.exe`
   - if `rar.exe` is not found, script attempts silent WinRAR install automatically

## Required And Optional Files / الملفات المطلوبة والاختيارية

Place files in the same folder as [setup.ps1](setup.ps1).

| Component | Name pattern | Supported extensions | Required | Notes |
| --- | --- | --- | --- | --- |
| Flutter SDK | `flutter*` | `.zip`, `.rar`, `.7z`, `.tar.gz` | Yes | Script stops if not found |
| Android Studio | `android-studio*` | `.exe`, `.rar`, `.zip`, `.7z` | No | `.exe` installs silently, archives are extracted |
| Android SDK | `android*` or `sdk*` | `.rar`, `.zip`, `.7z` | No | Used only in `Offline` mode |
| Gradle cache | `.gradle*` | `.rar`, `.zip`, `.7z`, `.tar.gz` | No | Used only in `Offline` mode |
| WinRAR installer | `winrar*` or `wrar*` | `.exe` | Conditional | Needed only if WinRAR is not already installed |

## How File Selection Works / آلية اختيار الملفات عند تعدد النسخ

If multiple archives match the same component:

- `Alphabetical`: picks the first name after alphabetical sort (default)
- `Latest`: picks the newest file by modification time

The script logs all detected candidates and the selected file.

For WinRAR installer files, the script also picks one installer by the same deterministic strategy and runs it only when `rar.exe` is missing.

## Modes / أوضاع التشغيل

### Offline mode (default) / وضع Offline (الافتراضي)

- Extracts Flutter archive
- Installs or extracts Android Studio if provided
- Extracts Android SDK archive if provided
- Extracts Gradle cache archive if provided

### Official mode / وضع Official

- Extracts Flutter archive
- Installs or extracts Android Studio if provided
- Skips Android SDK archive extraction (use Android Studio SDK Manager)
- Ignores Gradle cache archive

## Installation Paths / مسارات التثبيت

Default destinations:

- Flutter: `%USERPROFILE%\develop`
  - expected binary path after extraction: `%USERPROFILE%\develop\flutter\bin`
- Android Studio: `C:\Program Files\Android`
- Android SDK: `%LOCALAPPDATA%\Android\Sdk`
- Gradle cache extraction target (Offline): `%USERPROFILE%`

Notes:

- Archives are not moved or deleted by the script.
- Flutter archive content usually contains a `flutter` folder, so final SDK path is typically `%USERPROFILE%\develop\flutter`.

## Environment Variables / متغيرات البيئة

The script updates PATH safely (deduplicated) and only adds directories that exist.

Depending on detected SDK content, PATH can include:

- `...\flutter\bin`
- `ANDROID_HOME\platform-tools`
- `ANDROID_HOME\cmdline-tools\latest\bin`
- `ANDROID_HOME\emulator`
- legacy paths when available: `ANDROID_HOME\tools`, `ANDROID_HOME\tools\bin`

`ANDROID_HOME` is set when SDK is detected.

Scope is controlled by `-PathScope`:

- `User` (default)
- `Machine`

## Script Parameters / بارامترات السكربت

| Parameter | Values | Default | Description |
| --- | --- | --- | --- |
| `-Mode` | `Official`, `Offline` | `Offline` | Android setup behavior |
| `-ExtractionMode` | `Parallel`, `Sequential` | `Parallel` | Runs Offline archive extraction concurrently when safe |
| `-MaxParallelExtractions` | `1..4` | `3` | Max concurrent archive extraction processes |
| `-ArchiveStrategy` | `Latest`, `Alphabetical` | `Alphabetical` | Archive selection strategy |
| `-PathScope` | `User`, `Machine` | `User` | Scope for PATH and ANDROID_HOME |
| `-FlutterRoot` | path | `%USERPROFILE%\develop` | Flutter extraction root |
| `-AndroidSdkRoot` | path | `%LOCALAPPDATA%\Android\Sdk` | Android SDK destination |
| `-KeepLog` | switch | Off | Keep `setup_log.txt` on success |
| `-NonInteractive` | switch | Off | Reserved for automation scenarios |

## Run Examples / أمثلة تشغيل

Default run via [run.bat](run.bat):

```bat
run.bat
```

Offline with latest archive selection and kept log:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -Mode Offline -ArchiveStrategy Latest -PathScope User -KeepLog
```

Offline with explicit sequential extraction mode:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -Mode Offline -ExtractionMode Sequential
```

Official mode with machine-level PATH:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -Mode Official -PathScope Machine
```

## Logging Behavior / سلوك اللوج

- Log file: `setup_log.txt`
- Success + no `-KeepLog`: log is deleted
- Success + `-KeepLog`: log is kept
- Any error: log is kept

## Verification After Run / التحقق بعد التشغيل

Run:

```cmd
flutter --version
dart --version
flutter doctor
flutter doctor --android-licenses
```

## Troubleshooting / استكشاف الأخطاء

1. If Flutter is not found:
   - Ensure archive name starts with `flutter`
   - Confirm extraction tool exists for the archive format

2. If Android SDK archive is detected but ignored:
   - You are likely in `Official` mode
   - Run with `-Mode Offline` if you want archive extraction

3. If PATH changes do not apply immediately:
   - Restart terminal/IDE (or restart Windows session)

4. If archive extraction fails:
   - Check `setup_log.txt`
   - Verify archive integrity and WinRAR installation/installer availability

5. If WinRAR installation is required but skipped:
   - Ensure a local installer exists next to `setup.ps1`
   - Supported names: `winrar*.exe` or `wrar*.exe`

## Important Notes / ملاحظات مهمة

- Script is Windows-only.
- Internet is not always required, but it may still be needed if optional archives are missing (for example first Gradle downloads).
- Flutter archive is mandatory; Android Studio/Android SDK/Gradle archives are optional.

---

If you need an end-user one-page quick guide, use [RM.md](RM.md).
إذا أردت نسخة مختصرة للمستخدم النهائي، استخدم [RM.md](RM.md).
