# RM - دليل الدخل والخرج لمشروع Flutter Setup

هذا الملف يشرح بشكل عملي:
- ما هي الملفات المطلوبة (مع اللواحق)
- أين سيتم التثبيت أو فك الضغط
- كيف يمشي التدفق من الدخل للخرج

## 1) ملفات الدخل المطلوبة (بنفس مجلد السكربت)

| المكون | نمط الاسم | اللواحق المدعومة | إلزامي | ملاحظات |
| --- | --- | --- | --- | --- |
| Flutter SDK | flutter* | .zip, .rar, .7z, .tar.gz | نعم | لا يعمل السكربت بدون Flutter archive |
| Android Studio | android-studio* | .exe, .rar, .zip, .7z | اختياري | إذا كان .exe يتم تثبيته بصمت، غير ذلك يتم فك الضغط |
| Android SDK | android* أو sdk* | .rar, .zip, .7z | اختياري | يستخدم في وضع Offline فقط |
| Gradle cache | .gradle* | .rar, .zip, .7z, .tar.gz | اختياري | يستخدم في وضع Offline فقط |
| WinRAR installer | winrar* أو wrar* | .exe | مشروط | مطلوب فقط إذا WinRAR غير مثبت مسبقا |
| السكربت | setup.ps1 | .ps1 | نعم | ملف التنفيذ الرئيسي |
| المشغل | run.bat | .bat | نعم | تشغيل سريع بالقيم الافتراضية |

مهم:
- عند وجود أكثر من ملف لنفس المكون، يتم الاختيار حسب `ArchiveStrategy`.
- القيم المتاحة: `Alphabetical` أو `Latest`.

## 2) بارامترات الدخل (Parameters)

السكريبت يدعم هذه البارامترات:

| البارامتر | القيم | الافتراضي | الوظيفة |
| --- | --- | --- | --- |
| `-Mode` | `Official` أو `Offline` | `Offline` | يحدد أسلوب إعداد Android SDK |
| `-ExtractionMode` | `Parallel` أو `Sequential` | `Parallel` | تشغيل فك الأرشيفات (في Offline) بالتوازي أو بالتتابع |
| `-MaxParallelExtractions` | رقم من 1 إلى 4 | `3` | العدد الأقصى لعمليات فك الأرشيف المتزامنة |
| `-ArchiveStrategy` | `Latest` أو `Alphabetical` | `Alphabetical` | يحدد آلية اختيار الملف عند تعدد النسخ |
| `-PathScope` | `User` أو `Machine` | `User` | نطاق تعديل PATH و ANDROID_HOME |
| `-FlutterRoot` | مسار | `%USERPROFILE%\develop` | جذر فك ضغط Flutter |
| `-AndroidSdkRoot` | مسار | `%LOCALAPPDATA%\Android\Sdk` | مسار Android SDK المستهدف |
| `-NonInteractive` | Switch | غير مفعلة | مخصص للأتمتة (جاهز للتوسعة) |
| `-KeepLog` | Switch | غير مفعلة | الاحتفاظ باللوج حتى عند النجاح |

## 3) مسارات الخرج (Where files end up)

المسارات الافتراضية الحالية:

- Flutter extraction root: `%USERPROFILE%\develop`
- Flutter binary المتوقع: `%USERPROFILE%\develop\flutter\bin`
- Android Studio: `C:\Program Files\Android`
- Android SDK: `%LOCALAPPDATA%\Android\Sdk`
- Gradle extraction root (Offline): `%USERPROFILE%`

ملاحظة عن Flutter:
- الأرشيف الرسمي غالبا يحتوي مجلد `flutter` داخله، لذلك الناتج العملي يكون غالبا:
  `%USERPROFILE%\develop\flutter`

## 4) تدفق التشغيل (دخل -> معالجة -> خرج)

1. تشغيل السكربت عبر `run.bat` أو مباشرة عبر PowerShell.
  - `run.bat` الحالي يمرر `-Mode Offline -ExtractionMode Parallel -MaxParallelExtractions 3` بشكل صريح.
2. فحص الصلاحيات ورفع التنفيذ كمسؤول عند الحاجة.
3. اكتشاف الملفات المرشحة لكل مكون حسب الأنماط.
4. ترتيب الملفات حسب `ArchiveStrategy` واختيار ملف واحد لكل مكون.
5. التحقق من وجود WinRAR. إذا لم يكن مثبتا، يحاول تثبيته تلقائيا من `winrar*.exe` أو `wrar*.exe` داخل مجلد المشروع.
6. فك ضغط Flutter (إلزامي).
7. في `Offline`: تجهيز مهام فك Android SDK و Gradle.
8. إذا `ExtractionMode=Parallel`: تشغيل مهام فك الأرشيف المتوافقة بالتوازي مع عرض تقدم.
9. إذا `ExtractionMode=Sequential`: يتم فكها بالتتابع.
10. معالجة Android Studio إذا وجد.
11. في `Official`: تخطي فك Android SDK من الأرشيف والاعتماد على Android Studio SDK Manager.
12. تحديث PATH بشكل آمن مع إزالة التكرار.
13. ضبط `ANDROID_HOME` عند اكتشاف SDK.
14. طباعة ملخص نهائي + تعليمات التحقق.

مهم:
- سياسة فك الضغط الحالية: WinRAR فقط.
- السكربت لا يعتمد على PowerShell/tar/7-Zip لفك الأرشيفات.

## 5) خرج البيئة (Environment Output)

يتم تحديث:

- `PATH` (حسب `PathScope`)
  - `...\flutter\bin`
  - `ANDROID_HOME\platform-tools` (إن وجد)
  - `ANDROID_HOME\cmdline-tools\latest\bin` (إن وجد)
  - `ANDROID_HOME\emulator` (إن وجد)
  - ومسارات legacy إن وجدت (`tools`, `tools\bin`)

- `ANDROID_HOME` (حسب `PathScope`) إذا تم اكتشاف SDK فعليا.

## 6) اللوج والنتيجة النهائية

- ملف اللوج: `setup_log.txt`
- في النجاح:
  - إذا `-KeepLog` غير مفعلة: يتم حذف اللوج.
  - إذا `-KeepLog` مفعلة: يبقى اللوج.
- في الفشل: يبقى اللوج تلقائيا.

## 7) أمثلة تشغيل

تشغيل افتراضي عبر `run.bat` (Offline + User + Alphabetical):

```bat
run.bat
```

تشغيل Offline مع اختيار أحدث ملف والاحتفاظ باللوج:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -Mode Offline -ArchiveStrategy Latest -PathScope User -KeepLog
```

تشغيل Official مع نطاق Machine:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\setup.ps1" -Mode Official -PathScope Machine
```

## 8) ملخص دخل/خرج سريع

| الدخل | المعالجة | الخرج |
| --- | --- | --- |
| `flutter*.zip` (أو لواحق أخرى مدعومة) | فك ضغط إلى `FlutterRoot` | Flutter جاهز + إضافة `flutter\bin` إلى PATH |
| `android-studio*.exe` | تثبيت صامت | Android Studio في `C:\Program Files\Android` |
| `android*.zip` أو `sdk*.zip` + `Mode Offline` | فك ضغط SDK | ضبط `ANDROID_HOME` + إضافة أدوات Android إلى PATH |
| `.gradle*.zip` + `Mode Offline` | فك ضغط كاش Gradle | تسريع أول build |
| عدم وجود Android SDK في `Mode Official` | تخطي فك SDK | رسالة توجيه لاستخدام SDK Manager |

---

إذا أردت، أقدر أعمل لك نسخة RM ثانية مختصرة جدا (صفحة واحدة) مخصصة للمستخدم النهائي فقط.
