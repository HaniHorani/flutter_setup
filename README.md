# Flutter Setup Script / سكريبت إعداد Flutter

## English Instructions / التعليمات باللغة الإنجليزية

### Overview / نظرة عامة

This repository contains a comprehensive automated Flutter development environment setup script for Windows. The script extracts Flutter SDK, Android Studio, Android SDK, and Gradle dependencies from compressed archives and fully configures your system for Flutter development with automatic environment variable setup.

هذا المستودع يحتوي على سكريبت شامل ومتقدم لإعداد بيئة تطوير Flutter لنظام Windows تلقائياً. يقوم السكريبت باستخراج Flutter SDK و Android Studio و Android SDK وتبعيات Gradle من الأرشيفات المضغوطة ويكوّن نظامك بالكامل لتطوير Flutter مع إعداد متغيرات البيئة تلقائياً.

### Prerequisites / المتطلبات الأساسية

#### Required Software / البرمجيات المطلوبة

- **Windows 10/11** / نظام Windows 10/11
- **PowerShell 5.0 or higher** / PowerShell 5.0 أو أحدث
- **Administrator privileges** / صلاحيات المدير
- **Archive extraction tool** (one of the following) / **أداة فك الضغط** (واحدة من التالي):
  - **WinRAR** (for .rar files) / WinRAR (للملفات .rar)
  - **7-Zip** (for .7z files) / 7-Zip (للملفات .7z)
  - **tar** (for .tar.gz files, usually pre-installed) / tar (للملفات .tar.gz، عادة مثبت مسبقاً)
  - **PowerShell** (built-in support for .zip files) / PowerShell (دعم مدمج للملفات .zip)

#### Required Files / الملفات المطلوبة

Make sure these files are present in the same directory as `run.bat`:
تأكد من وجود هذه الملفات في نفس مجلد `run.bat`:

- **Flutter archive** - Any file starting with "flutter" (supports .rar, .zip, .7z, .tar.gz) / **أرشيف Flutter** - أي ملف يبدأ بـ "flutter" (يدعم .rar, .zip, .7z, .tar.gz)
- **Android Studio** - Any file starting with "android-studio" (.exe, .rar, .zip, .7z) - **OPTIONAL** / **Android Studio** - أي ملف يبدأ بـ "android-studio" (.exe, .rar, .zip, .7z) - **اختياري**
- **Android SDK** - Any file starting with "android" or "sdk" (.rar, .zip, .7z) - **OPTIONAL** / **Android SDK** - أي ملف يبدأ بـ "android" أو "sdk" (.rar, .zip, .7z) - **اختياري**
- **Gradle archive** - Any file starting with ".gradle" (supports .rar, .zip, .7z, .tar.gz) - **OPTIONAL** / **أرشيف Gradle** - أي ملف يبدأ بـ ".gradle" (يدعم .rar, .zip, .7z, .tar.gz) - **اختياري**
- `setup.ps1` - PowerShell setup script / سكريبت إعداد PowerShell

**Supported archive formats / صيغ الأرشيف المدعومة:**

- `.rar` - Requires WinRAR / يتطلب WinRAR
- `.zip` - Uses PowerShell built-in extraction / يستخدم استخراج PowerShell المدمج
- `.7z` - Requires 7-Zip / يتطلب 7-Zip
- `.tar.gz` - Uses tar or 7-Zip / يستخدم tar أو 7-Zip

**Example file names / أمثلة على أسماء الملفات:**

**Flutter Archives:**
- `flutter.rar` ✅
- `flutter_windows_3.35.6-stable.zip` ✅
- `flutter-sdk.7z` ✅
- `flutter-latest.tar.gz` ✅

**Android Studio:**
- `android-studio-2025.2.1.7-windows.exe` ✅
- `android-studio.rar` ✅
- `android-studio-latest.zip` ✅

**Android SDK:**
- `android.rar` ✅
- `android-sdk.zip` ✅
- `sdk-tools.7z` ✅

**Gradle Archives:**
- `.gradle.rar` ✅
- `.gradle-cache.zip` ✅
- `.gradle-dependencies.7z` ✅

**Multiple versions handling / التعامل مع عدة إصدارات:**

If you have multiple archives of the same type, the script will:
إذا كان لديك عدة أرشيفات من نفس النوع، السكريبت سيقوم بـ:

- ⚠️ **Show all found files** / **عرض جميع الملفات الموجودة**
- ⚠️ **Use the first one alphabetically** / **استخدام الأول أبجدياً**
- ⚠️ **Display warning message** / **عرض رسالة تحذير**
- 💡 **To use a different version**: Rename or move other archives / **لاستخدام إصدار مختلف**: أعد تسمية أو انقل الأرشيفات الأخرى

### How to Run / كيفية التشغيل

1. **Right-click** on `run.bat` / انقر بالزر الأيمن على `run.bat`
2. **Select "Run as administrator"** / اختر **"تشغيل كمسؤول"**
3. **Allow** the UAC prompt if it appears / اسمح بظهور مطالبة UAC إذا ظهرت
4. **Wait** for the script to complete / انتظر حتى يكتمل السكريبت
5. **Restart** your computer or PowerShell to apply environment changes / **أعد تشغيل** جهازك أو PowerShell لتطبيق تغييرات البيئة
6. **Verify installation** by running `flutter doctor` / **تحقق من التثبيت** بتشغيل `flutter doctor`

### What the Script Does / ما يفعله السكريبت

#### Installation Process / عملية التثبيت

1. **Self-elevation**: Requests administrator privileges / **الارتقاء الذاتي**: يطلب صلاحيات المدير
2. **System checks**: Verifies PowerShell version and execution policy / **فحص النظام**: يتحقق من إصدار PowerShell وسياسة التنفيذ
3. **File validation**: Detects all available archives (Flutter, Android Studio, Android SDK, Gradle) / **التحقق من الملفات**: يكتشف جميع الأرشيفات المتاحة (Flutter, Android Studio, Android SDK, Gradle)
4. **Extraction tool detection**: Locates appropriate extraction tools (WinRAR, 7-Zip, tar, PowerShell) / **كشف أدوات الاستخراج**: يحدد أدوات الاستخراج المناسبة
5. **Directory creation**: Creates all necessary directories with proper permissions / **إنشاء المجلدات**: ينشئ جميع المجلدات الضرورية بالصلاحيات المناسبة
6. **Archive extraction**:
   - Extracts Flutter to `C:\dev\flutter\`
   - Installs/Extracts Android Studio to `C:\Program Files\Android\`
   - Extracts Android SDK to `C:\Users\[Username]\AppData\Android\`
   - Extracts Gradle to `C:\Users\[Username]\`
7. **Environment configuration**:
   - Adds Flutter to system PATH / يضيف Flutter إلى مسار النظام
   - Sets ANDROID_HOME environment variable / يضبط متغير البيئة ANDROID_HOME
   - Adds Android SDK tools to PATH / يضيف أدوات Android SDK إلى PATH
8. **Logging**: Creates detailed log file with comprehensive status reporting / **التسجيل**: ينشئ ملف سجل مفصل مع تقارير حالة شاملة

#### After Installation / بعد التثبيت

- **Restart** your computer or PowerShell session / **أعد تشغيل** جهاز الكمبيوتر أو جلسة PowerShell
- **Verify** installation by running: / **تحقق** من التثبيت بتشغيل:
  ```cmd
  flutter --version
  flutter doctor
  ```
- **Check environment variables**: / **تحقق من متغيرات البيئة**:
  ```cmd
  echo %ANDROID_HOME%
  ```

#### What Gets Installed Automatically / ما يتم تثبيته تلقائياً

The script now provides **complete automated setup**:
السكريبت الآن يوفر **إعداد تلقائي كامل**:

✅ **Flutter SDK** - Fully configured and added to PATH / مكوّن بالكامل ومضاف للـ PATH
✅ **Android Studio** - Automatically installed (if .exe provided) or extracted / يتم تثبيته تلقائياً (إذا تم توفير .exe) أو استخراجه
✅ **Android SDK** - Extracted and ANDROID_HOME configured / يتم استخراجه وتكوين ANDROID_HOME
✅ **Environment Variables** - All PATH and ANDROID_HOME variables set automatically / جميع متغيرات PATH و ANDROID_HOME يتم ضبطها تلقائياً
✅ **Gradle Dependencies** - Pre-extracted for faster builds (optional) / تبعيات Gradle مستخرجة مسبقاً لبناء أسرع (اختياري)

#### Optional Manual Steps / الخطوات اليدوية الاختيارية

1. **Launch Android Studio** / **تشغيل Android Studio**:
   - If installed via .exe: Launch from Start Menu / إذا تم التثبيت عبر .exe: شغل من قائمة ابدأ
   - If extracted: Navigate to `C:\Program Files\Android\` and run the executable / إذا تم الاستخراج: انتقل إلى `C:\Program Files\Android\` وشغل الملف التنفيذي

2. **Complete Android Studio Setup Wizard** / **إكمال معالج إعداد Android Studio**:
   - Follow the initial setup wizard / اتبع معالج الإعداد الأولي
   - Install additional SDK components if prompted / ثبت مكونات SDK إضافية إذا طُلب منك

3. **Install Flutter Plugin** / **تثبيت إضافة Flutter**:
   - Go to **File → Settings → Plugins** / اذهب إلى **File → Settings → Plugins**
   - Search for **"Flutter"** / ابحث عن **"Flutter"**
   - Install the **Flutter plugin** / ثبت إضافة **Flutter**
   - Restart Android Studio / أعد تشغيل Android Studio

4. **Verify Flutter SDK Path** / **التحقق من مسار Flutter SDK**:
   - Go to **File → Settings → Languages & Frameworks → Flutter** / اذهب إلى **File → Settings → Languages & Frameworks → Flutter**
   - Ensure Flutter SDK path is set to: `C:\dev\flutter` / تأكد من أن مسار Flutter SDK مضبوط على: `C:\dev\flutter`
   - If not set automatically, browse and select the path / إذا لم يتم ضبطه تلقائياً، تصفح واختر المسار

5. **Create Your First Flutter Project** / **إنشاء أول مشروع Flutter**:
   - Click **"New Flutter Project"** / انقر **"New Flutter Project"**
   - Choose **Flutter Application** / اختر **Flutter Application**
   - Set project location and name / اضبط موقع واسم المشروع
   - Click **Finish** / انقر **Finish**

#### Quick Setup Checklist / قائمة الإعداد السريع

**Step 1: Prepare Files** / **الخطوة 1: تحضير الملفات**

- [ ] Place Flutter archive (flutter*.rar/zip/7z) in script directory / ضع أرشيف Flutter في مجلد السكريبت
- [ ] Place Android Studio file (android-studio*.exe/rar/zip) - Optional / ضع ملف Android Studio - اختياري
- [ ] Place Android SDK archive (android*.rar/zip/7z) - Optional / ضع أرشيف Android SDK - اختياري

**Step 2: Run Script** / **الخطوة 2: تشغيل السكريبت**

- [ ] Right-click `run.bat` and select "Run as administrator" / انقر بالزر الأيمن على `run.bat` واختر "تشغيل كمسؤول"
- [ ] Wait for completion / انتظر حتى يكتمل
- [ ] Restart computer or PowerShell / أعد تشغيل الكمبيوتر أو PowerShell

**Step 3: Verify Installation** / **الخطوة 3: التحقق من التثبيت**

- [ ] Run `flutter doctor` / شغل `flutter doctor`
- [ ] Check `echo %ANDROID_HOME%` (if Android SDK was provided) / تحقق من `echo %ANDROID_HOME%` (إذا تم توفير Android SDK)

**Step 4: Complete Android Studio Setup (if needed)** / **الخطوة 4: إكمال إعداد Android Studio (إذا لزم الأمر)**

- [ ] Launch Android Studio / شغل Android Studio
- [ ] Install Flutter plugin / ثبت إضافة Flutter
- [ ] Verify Flutter SDK path is `C:\dev\flutter` / تحقق من أن مسار Flutter SDK هو `C:\dev\flutter`
- [ ] Create test Flutter project / أنشئ مشروع Flutter تجريبي

### Troubleshooting / استكشاف الأخطاء وإصلاحها

#### Common Issues / المشاكل الشائعة

| Issue / المشكلة                                                                                | Solution / الحل                                                                                                                                                 |
| ---------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **"Script execution is restricted"** / **"تنفيذ السكريبت مقيد"**                               | Run PowerShell as Administrator and execute: `Set-ExecutionPolicy RemoteSigned` / شغل PowerShell كمدير ونفذ: `Set-ExecutionPolicy RemoteSigned`                 |
| **"No Flutter archive found"** / **"لم يتم العثور على أرشيف Flutter"**                         | Ensure a file starting with "flutter" exists (flutter.rar, flutter.zip, flutter_windows_3.35.6-stable.zip, etc.) / تأكد من وجود ملف يبدأ بـ "flutter"           |
| **"No suitable extraction tool found"** / **"لم يتم العثور على أداة فك ضغط مناسبة"**           | Install WinRAR, 7-Zip, or ensure tar is available based on your archive format / ثبت WinRAR أو 7-Zip أو تأكد من توفر tar حسب صيغة الأرشيف                       |
| **"Cannot create directory"** / **"لا يمكن إنشاء المجلد"**                                     | Run as Administrator and check disk space / شغل كمدير وتحقق من مساحة القرص                                                                                      |
| **Flutter command not found** / **لم يتم العثور على أمر Flutter**                              | Restart your computer or PowerShell session / أعد تشغيل جهاز الكمبيوتر أو جلسة PowerShell                                                                       |
| **ANDROID_HOME not set** / **ANDROID_HOME غير مضبوط**                                         | Provide Android SDK archive or set manually: `ANDROID_HOME=C:\Users\%USERNAME%\AppData\Android\Sdk` / وفر أرشيف Android SDK أو اضبطه يدوياً                    |
| **Android Studio installation failed** / **فشل تثبيت Android Studio**                         | Check if .exe file is valid or extract manually from archive / تحقق من صحة ملف .exe أو استخرج يدوياً من الأرشيف                                                |
| **First Flutter build is slow** / **أول بناء Flutter بطيء**                                    | This is normal - Gradle dependencies are being downloaded automatically / هذا طبيعي - تبعيات Gradle يتم تحميلها تلقائياً                                        |
| **Multiple versions found** / **تم العثور على عدة إصدارات**                                     | The script uses the first one alphabetically. Rename files to choose a different version / السكريبت يستخدم الأول أبجدياً. أعد تسمية الملفات لاختيار إصدار مختلف |
| **Android Studio Flutter SDK not found** / **لم يتم العثور على Flutter SDK في Android Studio** | Verify Flutter SDK path is `C:\dev\flutter` in Android Studio settings / تحقق من أن مسار Flutter SDK هو `C:\dev\flutter` في إعدادات Android Studio            |
| **Flutter plugin not available** / **إضافة Flutter غير متاحة**                                 | Install Flutter plugin from Android Studio Plugins marketplace / ثبت إضافة Flutter من متجر إضافات Android Studio                                                |
| **Flutter doctor shows errors** / **Flutter doctor يظهر أخطاء**                                | Follow the specific instructions shown by `flutter doctor` command / اتبع التعليمات المحددة التي يظهرها أمر `flutter doctor`                                    |

#### Log Files / ملفات السجل

- **Success**: Log file is automatically deleted / **نجح**: يتم حذف ملف السجل تلقائياً
- **Error**: Log file is kept at `setup_log.txt` / **خطأ**: يتم الاحتفاظ بملف السجل في `setup_log.txt`

### File Structure / هيكل الملفات

```
Flutter Setup/
├── run.bat                                   # Batch file to run setup / ملف الدفعة لتشغيل الإعداد
├── setup.ps1                                 # PowerShell setup script / سكريبت إعداد PowerShell
├── flutter*.rar/zip/7z/tar.gz                # Flutter SDK archive (any name starting with "flutter") / أرشيف Flutter SDK (أي اسم يبدأ بـ "flutter")
├── android-studio*.exe/rar/zip/7z            # Android Studio (any name starting with "android-studio") - OPTIONAL / Android Studio - اختياري
├── android*.rar/zip/7z OR sdk*.rar/zip/7z    # Android SDK archive - OPTIONAL / أرشيف Android SDK - اختياري
├── .gradle*.rar/zip/7z/tar.gz                # Gradle dependencies (any name starting with ".gradle") - OPTIONAL / تبعيات Gradle - اختياري
├── Git-*.exe                                 # Git installer - OPTIONAL / مثبت Git - اختياري
└── README.md                                 # This file / هذا الملف
```

### Installation Paths / مسارات التثبيت

After running the script, files will be installed to:
بعد تشغيل السكريبت، سيتم تثبيت الملفات في:

```
C:\dev\flutter\                              # Flutter SDK / Flutter SDK
C:\Program Files\Android\                    # Android Studio / Android Studio
C:\Users\[Username]\AppData\Android\         # Android SDK / Android SDK
C:\Users\[Username]\.gradle\                 # Gradle dependencies / تبعيات Gradle
```

### Environment Variables / متغيرات البيئة

The script automatically sets:
السكريبت يضبط تلقائياً:

```
PATH += C:\dev\flutter\bin                   # Flutter commands / أوامر Flutter
PATH += C:\Users\[Username]\AppData\Android\Sdk\tools          # Android SDK tools / أدوات Android SDK
PATH += C:\Users\[Username]\AppData\Android\Sdk\platform-tools # Android platform tools / أدوات منصة Android
ANDROID_HOME = C:\Users\[Username]\AppData\Android\Sdk         # Android SDK location / موقع Android SDK
```

### Support / الدعم

If you encounter any issues:
إذا واجهت أي مشاكل:

1. **Check the log file** (`setup_log.txt`) for detailed error information / **تحقق من ملف السجل** (`setup_log.txt`) للحصول على معلومات خطأ مفصلة
2. **Ensure all prerequisites** are met / **تأكد من استيفاء جميع المتطلبات الأساسية**
3. **Run as Administrator** / **شغل كمدير**
4. **Check available disk space** (at least 2GB free) / **تحقق من مساحة القرص المتاحة** (2 جيجابايت على الأقل)

### Notes / ملاحظات

- This script is designed for **Windows systems only** / هذا السكريبت مصمم **لأنظمة Windows فقط**
- The script provides **comprehensive automated setup** with minimal manual intervention / السكريبت يوفر **إعداد تلقائي شامل** مع تدخل يدوي أدنى
- **Internet connection** is not required for this setup (all components are offline) / **اتصال الإنترنت** غير مطلوب لهذا الإعداد (جميع المكونات غير متصلة)
- **All archives are optional except Flutter** - The script will work with any combination of available files / **جميع الأرشيفات اختيارية عدا Flutter** - السكريبت سيعمل مع أي مجموعة من الملفات المتاحة
- **Environment variables are set automatically** - No manual PATH configuration needed / **متغيرات البيئة تُضبط تلقائياً** - لا حاجة لتكوين PATH يدوياً
- **Professional error handling** - Script continues even if some components fail / **معالجة أخطاء احترافية** - السكريبت يستمر حتى لو فشلت بعض المكونات
- **Supports multiple archive formats** - .rar, .zip, .7z, .tar.gz, .exe / **يدعم صيغ أرشيف متعددة** - .rar, .zip, .7z, .tar.gz, .exe
- After running the script, you have a **complete Flutter development environment** ready to use! / بعد تشغيل السكريبت، لديك **بيئة تطوير Flutter كاملة** جاهزة للاستخدام!

---

**Happy Flutter Development! / تطوير Flutter سعيد!** 🚀

**Your complete Flutter development environment is now ready!** / **بيئة تطوير Flutter الكاملة جاهزة الآن!** ✨

**Start building amazing mobile apps with Flutter!** / **ابدأ في بناء تطبيقات موبايل رائعة مع Flutter!** 📱
