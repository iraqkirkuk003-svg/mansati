#!/usr/bin/env bash
# يعدّل ملفات المنصات الي يولدها `flutter create` حتى تناسب نيكسا.
set -euo pipefail

if [ -d android ]; then
  python3 - <<'PY'
import re, pathlib
p = pathlib.Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text(encoding='utf-8')
# اسم التطبيق بالعربي
s = re.sub(r'android:label="[^"]*"', 'android:label="نيكسا"', s, count=1)
# إنترنت (للذكاء الاصطناعي والنقل) + كاميرا
perms = '''    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.RECORD_AUDIO"/>
    <uses-permission android:name="android.permission.RUN_USER_INITIATED_JOBS"/>
'''
if 'android.permission.INTERNET' not in s:
    s = s.replace('<application', perms + '    <application', 1)
if 'xmlns:tools' not in s:
    s = s.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
# مجلد عمل الأرشفة بذاكرة الجهاز (المستندات ← اسم يختاره المستخدم) يبين بمدير الملفات
storage = '''    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE" tools:ignore="ScopedStorage"/>
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>
'''
if 'MANAGE_EXTERNAL_STORAGE' not in s:
    s = s.replace('<application', storage + '    <application', 1)
if 'requestLegacyExternalStorage' not in s:
    s = s.replace('<application', '<application android:requestLegacyExternalStorage="true"', 1)
# استقبال الملفات من التطبيقات الثانية (مشاركة ← منصتي، وفتح بواسطة)
filters = '''            <intent-filter>
                <action android:name="android.intent.action.SEND"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND_MULTIPLE"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="*/*"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:scheme="content" android:mimeType="*/*"/>
            </intent-filter>
'''
# تنزيل التحديث بالخلفية (يكمل لو طلعت من البرنامج): خدمة النظام بنوع "نقل بيانات"
if 'xmlns:tools' not in s:
    s = s.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
if 'SystemForegroundService' not in s:
    svc = '''        <service
            android:name="androidx.work.impl.foreground.SystemForegroundService"
            android:foregroundServiceType="dataSync"
            tools:node="merge" />
        <service
            android:name=".NexaWorkService"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
        <service
            android:name="com.bbflight.background_downloader.UIDTJobService"
            android:permission="android.permission.BIND_JOB_SERVICE"
            android:exported="true"
            android:foregroundServiceType="dataSync" />
'''
    s = s.replace('</application>', svc + '    </application>', 1)
# بيانات البرنامج (الحسابات والمفاتيح) لا تخرج مع نسخ النظام الاحتياطي؛ للنسخ خيارها الخاص داخل نيكسا
if 'allowBackup' not in s:
    s = s.replace('<application', '<application android:allowBackup="false" android:fullBackupContent="false" tools:replace="android:allowBackup,android:fullBackupContent"', 1)
# النقل بالواي فاي يستخدم http محلي داخل الشبكة
if 'usesCleartextTraffic' not in s:
    s = s.replace('<application', '<application android:usesCleartextTraffic="true"', 1)
if 'android.intent.action.SEND' not in s:
    i = s.index('</activity>')
    s = s[:i] + filters + '        ' + s[i:]
p.write_text(s, encoding='utf-8')
print('manifest patched')
# بعض الإضافات (استقبال المشاركة) تحتاج compileSdk 37
g = pathlib.Path('android/app/build.gradle.kts')
gs = g.read_text(encoding='utf-8')
gs = gs.replace('compileSdk = flutter.compileSdkVersion', 'compileSdk = maxOf(flutter.compileSdkVersion, 37)')
# أدوات الفيديو والصوت (FFmpeg) تحتاج أندرويد 7 (API 24) أو أحدث
gs = gs.replace('minSdk = flutter.minSdkVersion', 'minSdk = maxOf(flutter.minSdkVersion, 24)')
g.write_text(gs, encoding='utf-8')
print('compileSdk patched' if 'maxOf(' in gs else 'compileSdk NOT patched')
# قارئ العربي بدون إنترنت (قسم الأرشفة): Tesseract للأندرويد
if 'tesseract4android' not in gs:
    gs += '''

dependencies {
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.7.0")
}
'''
    g.write_text(gs, encoding='utf-8')
print('tesseract4android added')
# نسخة الإصدار للهواتف فقط (64 و32 بت): مكتبات x86 للمحاكيات وحدها وتزيد الحجم كثيراً. NEXA_PHONE_APK=1 بخطوة بناء الإصدار
import os
if os.environ.get('NEXA_PHONE_APK') and 'lib/x86_64' not in gs:
    gs += '''

android {
    packaging {
        jniLibs {
            excludes += setOf("lib/x86/**", "lib/x86_64/**")
        }
    }
}
'''
    g.write_text(gs, encoding='utf-8')
    print('phone abis only')
# فحص lint الإجباري بالإصدار ينهار داخل إضافة image_picker (خلل بأداة lint نفسها)، فنوقفه
r = pathlib.Path('android/build.gradle.kts')
rs = r.read_text(encoding='utf-8')
# مكتبة قارئ العربي (tesseract4android) منشورة على JitPack
if 'jitpack.io' not in rs:
    rs = rs.replace('mavenCentral()', 'mavenCentral()\n        maven { url = uri("https://jitpack.io") }', 1)
    r.write_text(rs, encoding='utf-8')
print('jitpack added' if 'jitpack.io' in rs else 'jitpack NOT added')
if 'lintVital' not in rs:
    rs += '''

subprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) enabled = false
    }
}
'''
    r.write_text(rs, encoding='utf-8')
print('lintVital disabled')
PY

  # ماسح المستندات (ML Kit) بنسخة الإصدار: R8 كان يشيل مكونات ML Kit الي تنلكى بالانعكاس
  # فـ GmsDocumentScanning.getClient يطلع NullPointerException (MLTaskExecutor فارغ) — بالـ debug يشتغل.
  # (تأكدنا بفك التتبع من جهاز عباس + تجربة release/debug على المحاكي، 24 ديسمبر 2026)
  cat >> android/app/proguard-rules.pro <<'PRO'
-keep class ai.onnxruntime.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }
-keep class com.google.firebase.components.** { *; }
-dontwarn com.google.mlkit.**
PRO

  # local_auth يحتاج FlutterFragmentActivity
  main_kt=$(find android/app/src/main -name 'MainActivity.kt' | head -n1)
  if [ -n "$main_kt" ]; then
    pkg=$(grep -m1 '^package ' "$main_kt")
    cat > "$main_kt" <<KT
$pkg

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.googlecode.tesseract.android.TessBaseAPI
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    // قارئ العربي بدون إنترنت لقسم الأرشفة (القراءة بخيط ثاني حتى الواجهة ما تعلك)
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // مجلد عمل الأرشفة بذاكرة الجهاز: مكان «المستندات» وإذن الوصول للملفات
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexa/storage").setMethodCallHandler { call, result ->
            when (call.method) {
                // عرض الشرائح: الشاشة لا تنطفئ
                "keepOn" -> {
                    if (call.arguments == true) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(true)
                }
                // ارتفاع لوحة المفاتيح الآن من النظام نفسه (0 = مغلقة)
                "ime" -> {
                    val now = androidx.core.view.ViewCompat.getRootWindowInsets(window.decorView)
                    result.success(now?.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime())?.bottom ?: -1)
                }
                "info" -> {
                    val docs = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS).absolutePath
                    val ok = if (Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager()
                        else ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
                    result.success(mapOf("docs" to docs, "granted" to ok, "sdk" to Build.VERSION.SDK_INT, "model" to (Build.MANUFACTURER + " " + Build.MODEL), "release" to Build.VERSION.RELEASE))
                }
                "request" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= 30) {
                            try {
                                startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:" + packageName)))
                            } catch (e: Exception) {
                                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                            }
                        } else {
                            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE, Manifest.permission.READ_EXTERNAL_STORAGE), 4711)
                        }
                        result.success(true)
                    } catch (e: Throwable) {
                        result.error("perm", e.message, null)
                    }
                }
                // بعد حذف صورة أو إرجاعها: المعرض يحدّث نفسه فلا تبقى صورة فارغة
                "scan" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    if (paths.isNotEmpty()) android.media.MediaScannerConnection.scanFile(this, paths.toTypedArray(), null, null)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        // الشغل الطويل يكمل بالخلفية: خدمة أمامية بإشعار النسبة (NexaWorkService)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexa/work").setMethodCallHandler { call, result ->
            try {
                val i = Intent(this, NexaWorkService::class.java)
                    .setAction(call.method)
                    .putExtra("title", call.argument<String>("title") ?: "")
                    .putExtra("text", call.argument<String>("text") ?: "")
                    .putExtra("percent", call.argument<Int>("percent") ?: -1)
                when (call.method) {
                    "start" -> {
                        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4712)
                        }
                        ContextCompat.startForegroundService(this, i)
                    }
                    "update" -> if (NexaWorkService.running) startService(i)
                    "stop" -> if (NexaWorkService.running) startService(i)
                }
                result.success(true)
            } catch (e: Throwable) {
                result.error("work", e.message, null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexa/ocr").setMethodCallHandler { call, result ->
            if (call.method != "recognize") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path") ?: ""
            val dataPath = call.argument<String>("dataPath") ?: ""
            val lang = call.argument<String>("lang") ?: "ara"
            val psm = call.argument<Int>("psm") ?: 7
            Thread {
                val main = Handler(Looper.getMainLooper())
                try {
                    val api = TessBaseAPI()
                    if (!api.init(dataPath, lang)) {
                        main.post { result.error("init", "تعذّر تشغيل القارئ", null) }
                        return@Thread
                    }
                    api.pageSegMode = psm
                    val bmp = BitmapFactory.decodeFile(path)
                    api.setImage(bmp)
                    val text = api.utF8Text ?: ""
                    val conf = api.meanConfidence()
                    // الكلمات ويه مكانها بالصورة (حتى البرنامج يلكى «العدد/التاريخ/الموضوع» ويحدد المواضع وحده)
                    val words = ArrayList<Map<String, Any>>()
                    if (call.argument<Boolean>("words") == true) {
                        val it = api.resultIterator
                        if (it != null) {
                            it.begin()
                            val lvl = TessBaseAPI.PageIteratorLevel.RIL_WORD
                            do {
                                val w = it.getUTF8Text(lvl) ?: ""
                                val r = it.getBoundingRect(lvl)
                                if (w.isNotBlank() && r != null) {
                                    words.add(mapOf("t" to w, "l" to r.left, "tp" to r.top, "r" to r.right, "b" to r.bottom, "c" to it.confidence(lvl).toDouble()))
                                }
                            } while (it.next(lvl))
                            it.delete()
                        }
                    }
                    api.recycle()
                    bmp?.recycle()
                    main.post { result.success(mapOf("text" to text, "conf" to conf, "words" to words)) }
                } catch (e: Throwable) {
                    main.post { result.error("ocr", e.message, null) }
                }
            }.start()
        }
    }
}
KT
    cat > "$(dirname "$main_kt")/NexaWorkService.kt" <<KT
$pkg

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/// خدمة أمامية: الترجمة والتعبئة والتدقيق تكمل لو طلعت من البرنامج أو طفت الشاشة، وبالإشعار النسبة.
class NexaWorkService : Service() {
    companion object {
        @Volatile var running = false
        const val CH = "nexa_work"
        const val ID = 4713
    }
    private var lock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun build(title: String, text: String, percent: Int): Notification {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CH) == null) {
            nm.createNotificationChannel(NotificationChannel(CH, "شغل نيكسا", NotificationManager.IMPORTANCE_LOW))
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)
        val pi = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return NotificationCompat.Builder(this, CH)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(if (title.isEmpty()) "نيكسا يشتغل" else title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pi)
            .setProgress(100, if (percent < 0) 0 else percent, percent < 0)
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val title = intent?.getStringExtra("title") ?: ""
        val text = intent?.getStringExtra("text") ?: ""
        val percent = intent?.getIntExtra("percent", -1) ?: -1
        when (intent?.action) {
            "stop" -> {
                running = false
                try { lock?.let { if (it.isHeld) it.release() } } catch (e: Throwable) {}
                lock = null
                if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE) else @Suppress("DEPRECATION") stopForeground(true)
                stopSelf()
            }
            "update" -> {
                (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(ID, build(title, text, percent))
            }
            else -> {
                val n = build(title, text, percent)
                if (Build.VERSION.SDK_INT >= 29) startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(ID, n)
                running = true
                if (lock == null) {
                    lock = (getSystemService(POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "nexa:work").apply {
                        setReferenceCounted(false)
                        acquire(3 * 60 * 60 * 1000L)
                    }
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        try { lock?.let { if (it.isHeld) it.release() } } catch (e: Throwable) {}
        super.onDestroy()
    }
}
KT
  fi
  # أيقونة نيكسا (عادية + متكيفة)
  cp -r ci/brand/android/res/. android/app/src/main/res/
  if ! grep -q 'android:icon=' android/app/src/main/AndroidManifest.xml; then
    sed -i 's/<application/<application android:icon="@mipmap\/ic_launcher"/' android/app/src/main/AndroidManifest.xml
  fi
  echo "Android patched"
fi

if [ -d windows ]; then
  # عنوان النافذة: NEXA نيكسا
  sed -i 's/window.Create(L"[^"]*"/window.Create(L"NEXA \\u0646\\u064a\\u0643\\u0633\\u0627"/' windows/runner/main.cpp
  # أيقونة نيكسا واسم البرنامج NEXA.exe
  cp ci/brand/windows/app_icon.ico windows/runner/resources/app_icon.ico
  # البرنامج ينفتح مكبّر بكل الشاشة (حتى أوراق الأقسام الي جوه ما تنخفي ورا شريط المهام)
  sed -i 's/ShowWindow(window_handle_, SW_SHOWNORMAL)/ShowWindow(window_handle_, SW_SHOWMAXIMIZED)/' windows/runner/win32_window.cpp
  grep -q SW_SHOWMAXIMIZED windows/runner/win32_window.cpp || { echo "تعذّر تعديل فتح النافذة مكبّرة"; exit 1; }
  # خلفية النافذة قبل أول رسم فحمية بدل البيضاء
  sed -i 's/window_class.hbrBackground = 0;/window_class.hbrBackground = ::CreateSolidBrush(RGB(23, 25, 29));/' windows/runner/win32_window.cpp
  grep -q CreateSolidBrush windows/runner/win32_window.cpp || echo "::warning::خلفية النافذة لم تتغير"
  sed -i 's/set(BINARY_NAME "[^"]*")/set(BINARY_NAME "NEXA")/' windows/CMakeLists.txt
  # نسخة وحدة من البرنامج: فتحه مرة ثانية (ضغطتين) يجيب النافذة المفتوحة بدل نسخة ثانية تشتغل على نفس الأرشيف
  # (نسختين = الي تحفظ أخير تمسح شغل الثانية)
  python3 - <<'PY'
import pathlib, re
p = pathlib.Path('windows/runner/main.cpp')
s = p.read_text(encoding='utf-8')
if 'NEXA_single_instance' not in s:
    m = re.search(r'wWinMain\([^)]*\)\s*\{', s)
    assert m, 'ما لكيت wWinMain'
    helper = r'''
// نافذة نيكسا المفتوحة (نفس ملف البرنامج): كل برامج Flutter لها اسم الصنف نفسه، فلا يُكتفى به
struct NexaFind { std::wstring exe; HWND window; std::vector<DWORD> pids; };
static std::wstring NexaPath(DWORD pid) {
  std::wstring out;
  HANDLE p = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (p != nullptr) {
    wchar_t buf[1024];
    DWORD n = 1024;
    if (::QueryFullProcessImageNameW(p, 0, buf, &n)) out.assign(buf, n);
    ::CloseHandle(p);
  }
  return out;
}
static NexaFind NexaOther() {
  NexaFind f;
  f.exe = NexaPath(::GetCurrentProcessId());
  f.window = nullptr;
  HANDLE snap = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W e;
    e.dwSize = sizeof(e);
    for (BOOL ok = ::Process32FirstW(snap, &e); ok; ok = ::Process32NextW(snap, &e)) {
      if (e.th32ProcessID != ::GetCurrentProcessId() && _wcsicmp(NexaPath(e.th32ProcessID).c_str(), f.exe.c_str()) == 0) f.pids.push_back(e.th32ProcessID);
    }
    ::CloseHandle(snap);
  }
  ::EnumWindows([](HWND h, LPARAM l) -> BOOL {
    NexaFind* x = reinterpret_cast<NexaFind*>(l);
    wchar_t c[64];
    ::GetClassNameW(h, c, 64);
    DWORD pid = 0;
    ::GetWindowThreadProcessId(h, &pid);
    for (DWORD q : x->pids) {
      if (q == pid && wcscmp(c, L"FLUTTER_RUNNER_WIN32_WINDOW") == 0) { x->window = h; return FALSE; }
    }
    return TRUE;
  }, reinterpret_cast<LPARAM>(&f));
  return f;
}
// true = هذه النسخة تكمل الفتح. المفتوحة تُجلب للأمام بعد أن تُرسم (لا نافذة فارغة)، والمعلّقة تُغلق بموافقة المستخدم
static bool NexaSingle() {
  HANDLE single = ::CreateMutexW(nullptr, TRUE, L"Local\\NEXA_single_instance_com.nexa");
  if (single == nullptr || ::GetLastError() != ERROR_ALREADY_EXISTS) return true;
  // ضغطات كثيرة على الأيقونة: واحدة فقط تنتظر
  HANDLE waiter = ::CreateMutexW(nullptr, TRUE, L"Local\\NEXA_waiting_instance_com.nexa");
  if (waiter != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) return false;
  for (int i = 0; i < 125; i++) {
    // النسخة الأولى أُغلقت أثناء الانتظار (تحديث): نكمل نحن
    DWORD r = ::WaitForSingleObject(single, 200);
    if (r == WAIT_OBJECT_0 || r == WAIT_ABANDONED) { if (waiter) ::CloseHandle(waiter); return true; }
    NexaFind f = NexaOther();
    if (f.window != nullptr && ::IsWindowVisible(f.window) && !::IsHungAppWindow(f.window)) {
      if (::IsIconic(f.window)) ::ShowWindow(f.window, SW_RESTORE);
      ::SetForegroundWindow(f.window);
      return false;
    }
  }
  int a = ::MessageBoxW(nullptr,
      L"@ASK@",
      L"NEXA", MB_YESNO | MB_ICONWARNING | MB_SETFOREGROUND | MB_RTLREADING | MB_RIGHT);
  if (a != IDYES) return false;
  for (DWORD pid : NexaOther().pids) {
    HANDLE p = ::OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pid);
    if (p != nullptr) { ::TerminateProcess(p, 1); ::WaitForSingleObject(p, 5000); ::CloseHandle(p); }
  }
  ::WaitForSingleObject(single, 5000);
  if (waiter) ::CloseHandle(waiter);
  return true;
}

'''
    ask = 'نيكسا مفتوح في الخلفية لكنه لا يستجيب. هل تغلقه وتفتحه من جديد؟\nملفاتك المحفوظة لا تتأثر.'
    helper = helper.replace('@ASK@', ''.join(c if ord(c) < 128 and c != '\n' else ('\\n' if c == '\n' else '\\u%04x' % ord(c)) for c in ask))
    # التعليقات العربية لا تدخل ملف C++ (ترميز المترجم)
    helper = re.sub(r'//[^\n]*[^\x00-\x7f][^\n]*', '//', helper)
    guard = '''
  // NEXA_single_instance
  if (!NexaSingle()) return EXIT_SUCCESS;
'''
    start = s.rfind('int APIENTRY wWinMain')
    assert start > 0, 'wWinMain'
    end = s.rfind('return EXIT_SUCCESS;')
    # الخروج بلا تفريغ المكتبات: مكتبات الفيديو تتعطل أحياناً وقت الإغلاق فتبقى نسخة معلقة
    s = s[:end] + '::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);\n  ' + s[end:]
    s = s[:start] + '#include <tlhelp32.h>\n#include <string>\n#include <vector>\n#include <cwchar>\n' + helper + s[start:]
    m = re.search(r'wWinMain\([^)]*\)\s*\{', s)
    s = s[:m.end()] + guard + s[m.end():]
    p.write_text(s, encoding='utf-8')
print('single instance added')
PY
  # إغلاق النافذة = إنهاء فوري: تفريغ مكتبات الفيديو (libwinpthread) يتعطل أحياناً فتبقى نسخة قديمة معلقة في الخلفية
  # (تُستدعى أيضاً قبل إنشاء النافذة، وقتها لا متحكم بعد)
  grep -q TerminateProcess windows/runner/flutter_window.cpp || sed -i 's/^void FlutterWindow::OnDestroy() {/void FlutterWindow::OnDestroy() {\n  if (flutter_controller_) ::TerminateProcess(::GetCurrentProcess(), 0);/' windows/runner/flutter_window.cpp
  grep -q TerminateProcess windows/runner/flutter_window.cpp || { echo "تعذّر تعديل إغلاق النافذة"; exit 1; }
  grep -q NEXA_single_instance windows/runner/main.cpp || { echo "تعذّر إضافة النسخة الوحدة"; exit 1; }
  # خصائص الملف: حقوق المطور فقط.
  # تنبيه مهم: لا تغيّر CompanyName ولا ProductName — الويندوز يحفظ إعدادات نيكسا وملفاتها بمجلد
  # باسمهم (AppData\\Roaming\\com.nexa\\nexa)، وتغييرهم يخلي البرنامج يبدي كأنه جديد ويختفي كل شي محفوظ.
  sed -i 's/VALUE "LegalCopyright", "[^"]*"/VALUE "LegalCopyright", "Copyright (C) 2026 Abbas"/' windows/runner/Runner.rc
  grep -q '"CompanyName", "com.nexa"' windows/runner/Runner.rc || { echo "اسم الشركة بخصائص الملف تغيّر: مجلد الإعدادات راح يتغير"; exit 1; }
  # إصلاح توافق إضافة البصمة (local_auth_windows) مع Visual Studio الجديد
  if ! grep -q _SILENCE_EXPERIMENTAL_COROUTINE windows/CMakeLists.txt; then
    sed -i '0,/^project(/s//add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)\nproject(/' windows/CMakeLists.txt
  fi
  echo "Windows patched"
fi
