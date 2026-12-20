# تصميم: مثبّت Flutter يعمل على أي جهاز Windows (v2)

- التاريخ: 2026-12-20
- الحالة: بانتظار موافقة المستخدم
- الطريقة المختارة: إعادة بناء منظمة بمكوّنات مستقلة، مع الاستفادة من السكربت القديم

## 1. الهدف ومعيار النجاح

**الهدف:** تشغيل `run.bat` على **أي جهاز Windows 10/11 (64-bit)** ينتهي ببيئة Flutter جاهزة، سواء كان الجهاز:
نظيفاً أو مثبتاً عليه جزء من الأدوات، متصلاً بالإنترنت أو لا، بصلاحيات مسؤول أو بدونها، واسم المستخدم فيه مسافات أو أحرف عربية.

**معيار النجاح:**
1. على جهاز نظيف (Windows Sandbox) بالملفات المحلية فقط: `flutter doctor` يُظهر ✓ لـ Flutter و Android toolchain.
2. على جهاز نظيف **بدون** ملفات محلية ومع إنترنت: نفس النتيجة (تنزيل تلقائي).
3. على جهاز مثبت عليه كل شيء (مثل جهاز المطوّر الحالي): السكربت **يتخطى** كل شيء وينتهي بنجاح خلال أقل من دقيقة، بدون لمس أي ملف.
4. بدون صلاحيات مسؤول: Flutter + Git + SDK + Gradle + VS Code تُثبَّت، و Android Studio يُطلب له UAC أو يُثبَّت كنسخة ZIP في مجلد المستخدم.
5. أي فشل يعطي رسالة واضحة بالعربي + سبب + حل، واللوج يبقى محفوظاً.

**خارج النطاق (YAGNI):** macOS/Linux، Visual Studio لتطبيقات Windows desktop، iOS، تحديث Flutter لإصدار أحدث من الموجود، واجهة رسومية.

## 2. القرارات المأخوذة من المستخدم

| السؤال | القرار |
|---|---|
| الملف غير موجود محلياً | استخدم المحلي أولاً، وإلا نزّل من الإنترنت إذا كان متصلاً |
| الصلاحيات | بدون مسؤول لما يمكن، UAC فقط لـ Android Studio (و Git كحل أخير، انظر جدول المكوّنات) |
| مكوّنات إضافية | Git، VS Code + إضافات Flutter/Dart، قبول تراخيص Android، إنشاء Emulator |
| الطريقة | إعادة بناء بمكوّنات مستقلة مع الاستفادة من القديم |

## 3. البنية

```
flutter_setup/
├─ run.bat                    # يشغّل setup.ps1 كمستخدم عادي، والنافذة لا تُغلق
├─ setup.ps1                  # نقطة الدخول: المعاملات + ترتيب المكوّنات + الملخص
├─ lib/
│  ├─ Common.ps1              # اللوج، رموز ASCII، تشغيل العمليات، فحص الصلاحيات
│  ├─ EnvVars.ps1             # PATH و المتغيرات عبر Registry مع الحفاظ على REG_EXPAND_SZ
│  ├─ Archive.ps1             # سلسلة أدوات الفك + الفك إلى مجلد مؤقت ثم النقل
│  ├─ Download.ps1            # فحص الاتصال، تنزيل مع إعادة محاولة، SHA256
│  ├─ Sources.ps1             # إيجاد الملف المحلي أو رابط التنزيل لكل مكوّن
│  └─ Preflight.ps1           # النظام، المعمارية، المساحة، أمان المسارات، العمليات المقفلة
├─ components/
│  ├─ Git.ps1  Flutter.ps1  AndroidStudio.ps1  AndroidSdk.ps1
│  ├─ Gradle.ps1  VSCode.ps1  Licenses.ps1  Emulator.ps1
├─ tests/                     # Pester (مدمج في Windows: Pester 3.4)
│  └─ *.Tests.ps1
├─ sandbox/
│  └─ clean-machine.wsb       # Windows Sandbox لاختبار جهاز نظيف
└─ (الملفات المضغوطة والمثبّتات بجانب setup.ps1 كما هو الآن، أو داخل packages\)
```

### عقد المكوّن (Component contract)

كل ملف في `components/` يعرّف كائناً بنفس الشكل:

| الحقل | الوظيفة |
|---|---|
| `Name`, `Required`, `DependsOn` | الاسم، هل هو إلزامي، ما يعتمد عليه |
| `Test()` | يرجع `Healthy` / `Missing` / `Broken` مع التفاصيل |
| `Resolve()` | يرجع المصدر: ملف محلي، أو رابط تنزيل، أو `Unavailable` مع السبب |
| `Install($source)` | يثبّت إلى مجلد مؤقت ثم ينقل (Atomic) |
| `Verify()` | تحقق حقيقي: تشغيل `git --version`، `flutter --version`... وليس "المجلد ليس فارغاً" |
| `EnvChanges` | ما يجب إضافته إلى PATH والمتغيرات |

**المنسّق** (`setup.ps1`) يمر على المكوّنات بالترتيب:
`Git → Flutter → AndroidStudio → AndroidSdk → Gradle → VSCode → Licenses → Emulator`

- `Healthy` ← تخطٍّ (إلا مع `-Force`).
- فشل مكوّن **إلزامي** (Git, Flutter) ← توقف برسالة واضحة.
- فشل مكوّن **اختياري** ← تحذير ويكمل، ويظهر في الملخص.
- المكوّن الذي فشل ما يعتمد عليه ← `Skipped` مع السبب.

## 4. تفاصيل كل مكوّن

| المكوّن | Healthy إذا | المصدر المحلي | التنزيل (إذا لم يوجد محلي) | بدون مسؤول |
|---|---|---|---|---|
| **Git** | `git --version` يعمل | `Git-*.exe` أو `MinGit-*.zip` | GitHub API ← آخر `MinGit-*-64-bit.zip` | MinGit في `%LOCALAPPDATA%\Programs\MinGit`. المثبّت الكامل `Git-*.exe` (يحتاج UAC) فقط كحل أخير: لا MinGit محلي ولا إنترنت |
| **Flutter** | `flutter\bin\flutter.bat` موجود و `flutter --version` يعمل | `flutter*.zip/.rar/.7z/.tar.gz` | `releases_windows.json` ← آخر stable + تحقق SHA256 | ✔ في مجلد المستخدم |
| **Android Studio** | `studio64.exe` موجود (Program Files أو مجلد المستخدم) | `android-studio*.exe` أو `.zip` | أفضل جهد: `updates.xml` من Google، وإلا رسالة مع الرابط | `.exe` ← UAC للمثبّت فقط. إذا رُفض ← نسخة ZIP في `%LOCALAPPDATA%\Programs\Android Studio` |
| **Android SDK** | `platform-tools\adb.exe` و `platforms\*` موجودة | `android*.rar`, `sdk*.zip` (يُبحث داخله عن `platform-tools` لتحديد الجذر الصحيح) | `cmdline-tools` من `repository2-3.xml` ثم `sdkmanager` (يحتاج Java ← JBR من Android Studio) | ✔ |
| **Gradle cache** | `.gradle\caches` موجود | `.gradle*.rar/.zip` | لا شيء (Gradle ينزل وحده عند أول build) | ✔ |
| **VS Code** | `code` موجود | `VSCodeUserSetup*.exe` | رابط Microsoft الثابت لنسخة user | ✔ (نسخة User لا تحتاج مسؤول) |
| **إضافات VS Code** | `Dart-Code.flutter` مثبتة | ملفات `*.vsix` | `code --install-extension Dart-Code.flutter` | ✔ |
| **التراخيص** | `flutter doctor` لا يشتكي من التراخيص | — | يحتاج SDK + Java | ✔ |
| **Emulator** | يوجد AVD | أعلى `system-images;*` موجود في SDK | لا ينزل image (حجمها كبير) — يتخطى مع رسالة | ✔ + تحذير إذا كانت الـ Virtualization معطّلة |

## 5. معالجة مشاكل "أي جهاز"

| المشكلة | الحل |
|---|---|
| مسار المستخدم فيه مسافات أو عربي (`C:\Users\أحمد علي`) | يُكتشف تلقائياً ← Flutter و SDK و Gradle تذهب إلى `C:\src\...` و يُضبط `GRADLE_USER_HOME` |
| لا يوجد WinRAR ولا 7-Zip | سلسلة: WinRAR ← 7-Zip ← `tar.exe` المدمج في Windows (zip, tar.gz, rar) ← `Expand-Archive` (zip فقط) |
| ملفات مقفلة (adb, dart, gradle, Android Studio, VS Code) | فحص قبل التثبيت: `adb kill-server`، `gradle --stop`، وطلب إغلاق البرامج المفتوحة |
| PowerShell 5.1 | كل الملفات ASCII فقط أو UTF-8 مع BOM، بدون `` `u{} ``، تفعيل TLS 1.2 للتنزيل |
| إنترنت بطيء أو بروكسي | `Start-BitsTransfer` (يكمل التنزيل المنقطع) مع رجوع إلى `Invoke-WebRequest`، 3 محاولات، استخدام بروكسي النظام |
| الملف المنزّل تالف | SHA256 من المصدر الرسمي (Flutter) وفحص الأرشيف قبل الفك |
| انقطاع التثبيت في المنتصف | الفك إلى `<dest>.staging` ثم إعادة تسمية. النسخة القديمة تبقى سليمة إذا فشل الفك |
| تشغيل كمسؤول بحساب مختلف | السكربت يعمل كمستخدم عادي، فالمتغيرات تُكتب للمستخدم الصحيح |
| ARM64 | تحذير واضح ثم يكمل بنسخ x64 (تعمل بالمحاكاة) |
| مساحة القرص | فحص **كل قرص** وجهة على حدة، وتقدير حسب حجم الأرشيف ×2.5 |
| PATH | يُقرأ ويُكتب من Registry مع الحفاظ على `%VAR%` ونوع `REG_EXPAND_SZ`، ثم إشعار النظام (`WM_SETTINGCHANGE`) |

## 6. ما نأخذه من السكربت القديم

- **نحتفظ:** المعاملات (`-FlutterRoot`, `-AndroidSdkRoot`, `-ArchiveStrategy`, `-NonInteractive`, `-PathScope`)، طريقة البحث عن الأرشيفات بالأنماط، إضافة PATH بدون تكرار، Rollback للمجلدات المنشأة فقط، وضع `Official` (لا SDK من الأرشيف).
- **نصلح:** كل الأخطاء الموثقة في تقرير التحليل (الرموز، `/D`، الكتابة فوق Flutter، التحقق الضعيف، اكتشاف SDK، REG_SZ، المسارات بمسافات، النافذة التي تُغلق).
- **نحذف:** الفك المتوازي (القرص هو عنق الزجاجة، وسبّب تعقيداً وفشلاً مربكاً)، فحوص ExecutionPolicy وإصدار PS المكررة، الرفع الإجباري للصلاحيات.
- معاملات جديدة: `-Force` (إعادة تثبيت)، `-DryRun` (يعرض الخطة بدون تغيير)، `-Offline` (يمنع التنزيل)، `-Skip <components>`.

## 7. تجربة المستخدم

- النافذة تبقى مفتوحة حتى يضغط Enter (إلا مع `-NonInteractive`).
- مراحل مرقّمة، ورسائل بالعربي والإنجليزي، ورموز ASCII: `[OK]` `[SKIP]` `[WARN]` `[FAIL]`.
- ملخص نهائي بجدول: المكوّن / الحالة / المسار / المصدر (محلي، تنزيل، موجود مسبقاً).
- اللوج دائماً في `%LOCALAPPDATA%\FlutterSetup\logs\setup-<التاريخ>.log` ويُذكر مساره في النهاية، مع سجل أخطاء WinRAR (`-ilog`).
- في النهاية يشغّل `flutter doctor` ويعرض نتيجته.

## 8. الاختبار

1. **Pester (وحدات):** اختيار الأرشيف، اكتشاف المسار غير الآمن، دمج PATH، اختيار أداة الفك، تحديد جذر SDK داخل الأرشيف، Resolve (محلي/تنزيل/غير متاح) مع Mock.
2. **`-DryRun` على جهاز المطوّر:** يجب أن يقول إن كل شيء `Healthy` وأنه لن يغيّر شيئاً.
3. **Windows Sandbox** (جهاز نظيف في كل مرة) بثلاث حالات: ملفات محلية بدون إنترنت / بدون ملفات مع إنترنت / مستخدم اسمه فيه مسافة.
4. التحقق النهائي في كل حالة: `git --version`، `flutter --version`، `flutter doctor`.

> ملاحظة: Windows Sandbox يحتاج Windows Pro/Enterprise مع تفعيل الـ Virtualization. إذا لم يكن متاحاً نستخدم حساب Windows جديد للاختبار.

## 9. المخاطر

| الخطر | التخفيف |
|---|---|
| تنزيل Android Studio تلقائياً غير موثوق (لا يوجد API رسمي ثابت) | أفضل جهد، وإلا رسالة واضحة مع الرابط. باقي البيئة تعمل بدونه |
| `sdkmanager` يحتاج Java | استخدام JBR من Android Studio. إذا لم يوجد ← تخطٍّ مع رسالة |
| `tar.exe` قد لا يدعم RAR في إصدارات Windows القديمة | يُفحص الدعم فعلياً، ورسالة تطلب WinRAR أو 7-Zip |
| حجم العمل كبير | التنفيذ على مراحل، كل مكوّن يُختبر وحده قبل الانتقال للتالي |
