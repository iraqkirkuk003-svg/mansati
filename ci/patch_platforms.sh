#!/usr/bin/env bash
# يعدّل ملفات المنصات الي يولدها `flutter create` حتى تناسب منصتي.
set -euo pipefail

if [ -d android ]; then
  python3 - <<'PY'
import re, pathlib
p = pathlib.Path('android/app/src/main/AndroidManifest.xml')
s = p.read_text(encoding='utf-8')
# اسم التطبيق بالعربي
s = re.sub(r'android:label="[^"]*"', 'android:label="منصتي"', s, count=1)
# إنترنت (للذكاء الاصطناعي والنقل) + كاميرا
perms = '''    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>
'''
if 'android.permission.INTERNET' not in s:
    s = s.replace('<application', perms + '    <application', 1)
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
g.write_text(gs, encoding='utf-8')
print('compileSdk patched' if 'maxOf(' in gs else 'compileSdk NOT patched')
# فحص lint الإجباري بالإصدار ينهار داخل إضافة image_picker (خلل بأداة lint نفسها)، فنوقفه
r = pathlib.Path('android/build.gradle.kts')
rs = r.read_text(encoding='utf-8')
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

  # local_auth يحتاج FlutterFragmentActivity
  main_kt=$(find android/app/src/main -name 'MainActivity.kt' | head -n1)
  if [ -n "$main_kt" ]; then
    pkg=$(grep -m1 '^package ' "$main_kt")
    cat > "$main_kt" <<KT
$pkg

import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity()
KT
  fi
  echo "Android patched"
fi

if [ -d windows ]; then
  # عنوان النافذة: منصتي
  sed -i 's/window.Create(L"[^"]*"/window.Create(L"\\u0645\\u0646\\u0635\\u062a\\u064a"/' windows/runner/main.cpp
  # إصلاح توافق إضافة البصمة (local_auth_windows) مع Visual Studio الجديد
  if ! grep -q _SILENCE_EXPERIMENTAL_COROUTINE windows/CMakeLists.txt; then
    sed -i '0,/^project(/s//add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)\nproject(/' windows/CMakeLists.txt
  fi
  echo "Windows patched"
fi
