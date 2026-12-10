#!/usr/bin/env bash
# يعدّل ملفات المنصات الي يولدها `flutter create` حتى تناسب منصتي.
set -euo pipefail

# ---------- Android ----------
if [ -d android ]; then
  manifest=android/app/src/main/AndroidManifest.xml
  # اسم التطبيق بالعربي
  sed -i 's/android:label="[^"]*"/android:label="منصتي"/' "$manifest"

  # local_auth يحتاج FlutterFragmentActivity
  main_kt=$(find android/app/src/main -name 'MainActivity.kt' | head -n1)
  if [ -n "$main_kt" ]; then
    pkg=$(grep -m1 '^package ' "$main_kt")
    cat > "$main_kt" <<EOF
$pkg

import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity()
EOF
  fi
  echo "Android patched"
fi

# ---------- Windows ----------
if [ -d windows ]; then
  # عنوان النافذة: منصتي
  sed -i 's/window.Create(L"[^"]*"/window.Create(L"\\u0645\\u0646\\u0635\\u062a\\u064a"/' windows/runner/main.cpp
  # إصلاح توافق إضافة البصمة (local_auth_windows) مع Visual Studio الجديد
  if ! grep -q _SILENCE_EXPERIMENTAL_COROUTINE windows/CMakeLists.txt; then
    sed -i '0,/^project(/s//add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)\nproject(/' windows/CMakeLists.txt
  fi
  echo "Windows patched"
fi
