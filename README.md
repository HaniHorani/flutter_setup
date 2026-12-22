# Universal Flutter Installer (Windows 10/11)

مثبّت شامل ومبسّط يجهّز بيئة تطوير **Flutter** كاملة على **أي جهاز Windows 10/11 (64-bit)** — بإنترنت أو **بدون إنترنت أو VPN**.

## التشغيل السريع (Quick Start)

1. انقر مرتين على **`Install-Flutter.bat`** لتفتح واجهة التثبيت الرسومية (لا تحتاج أي برامج إضافية).
2. اختر المكوّنات المطلوبة واضغط **"ابدأ التثبيت الآن"**.
3. بعد الانتهاء، افتح نافذة Terminal جديدة وجرّب إنشاء وبناء أول تطبيق بدون إنترنت:
   ```cmd
   flutter create --offline my_app
   cd my_app
   flutter build apk --debug --no-pub
   ```

## هيكل المجلد المبسّط

```text
flutter_setup/
├── Install-Flutter.bat      ← لتثبيت بيئة Flutter (واجهة رسومية + وضع سطر أوامر)
├── Update-Kit.bat           ← لتحديث الحزمة الـ Offline على جهاز متصل بالإنترنت
├── README.md                ← هذا الدليل
└── data/
    ├── packages/            ← جميع ملفات التثبيت والأرشيفات (Flutter, SDK, Gradle, Pub, MinGit, Studio, VS Code)
    └── engine/              ← محرك التثبيت (setup.ps1, gui.ps1, lib/, components/, tests/)
```

## التشغيل عبر سطر الأوامر (CLI) والاختبارات

- معاينة الخطة بدون تعديل الجهاز:
  ```bat
  Install-Flutter.bat -DryRun -Offline
  ```
- تشغيل اختبارات الوحدة والتكامل (54 اختباراً):
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File ".\data\engine\tests\Run-AllTests.ps1"
  ```
