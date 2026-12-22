# Kernel Tech — Universal Flutter Environment Installer (Windows 10/11)

مثبّت شامل ومبسّط يجهّز بيئة تطوير **Flutter** كاملة على **أي جهاز Windows 10/11 (64-bit)** — بإنترنت أو **بدون إنترنت أو VPN**.

## التشغيل السريع (Quick Start)

1. انقر مرتين على **`Install-Flutter.bat`** لتفتح واجهة التثبيت الرسومية (تُغلق نافذة التيرمنال فوراً ولا تحتاج أي برامج إضافية).
2. اختر المكوّنات المطلوبة واضغط **"Preview Plan"** للمعاينة أو **"Start Installation"** للبدء فوراً.
3. يمكنك الضغط على **"Check App Update"** لسحب آخر تحديثات المحرّك بأمان عبر `git pull --ff-only` دون المساس بحزم `data\packages\`.
4. بعد الانتهاء، افتح نافذة Terminal جديدة وجرّب إنشاء وبناء أول تطبيق بدون إنترنت:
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

## التشغيل عبر سطر الأوامر (CLI)

- معاينة الخطة بدون تعديل الجهاز:
  ```bat
  Install-Flutter.bat -DryRun -Offline
  ```
- تثبيت كامل غير تفاعلي بدون محاكي:
  ```bat
  Install-Flutter.bat -Offline -NonInteractive -Skip Emulator
  ```
- تحديث الحزمة الـ Offline (على جهاز متصل بالإنترنت):
  ```bat
  Update-Kit.bat
  ```

> **ملاحظة للمطوّرين:** اختبارات الوحدة والتكامل والوثائق التصميمية موجودة في فرع التطوير (`test_upgrade`)، بينما يحتوي فرع `main` على ملفات التشغيل فقط.
