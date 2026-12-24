#!/usr/bin/env bash
# يشغّل اختبارات الجهاز على محاكي أندرويد، ويطلّع البرنامج للخلفية وقت تنزيل التحديث
# (مثل ما المستخدم يطلع من البرنامج) وبعدين يرجعه، ويحفظ سجل الجهاز كامل.
set -uo pipefail
adb logcat -c || true
adb logcat -v time > build/logcat.txt 2>&1 &
LOGPID=$!
(
  # لما يبدأ الاستئناف: نطلع للشاشة الرئيسية 40 ثانية ونرجع
  for i in $(seq 1 900); do
    if grep -q "NEXA-STEP update resume" build/logcat.txt 2>/dev/null; then
      sleep 3
      echo "== HOME (app to background) =="; adb shell input keyevent 3
      sleep 40
      echo "== back to app =="; adb shell monkey -p com.nexa.nexa -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
      break
    fi
    sleep 1
  done
) &
(
  # إذن «إدارة كل الملفات» للمحاكي (مثل ما المستخدم يفعّله): كل ما ينصب البرنامج
  for i in $(seq 1 900); do
    if adb shell pm list packages 2>/dev/null | grep -q com.nexa.nexa; then
      adb shell appops set --uid com.nexa.nexa MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
    fi
    sleep 2
  done
) &
PERMPID=$!
flutter test integration_test/device_test.dart -d emulator-5554 --reporter expanded
RC=$?
echo "===== نسخة مثل الإصدار (AOT profile) ====="
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/device_test.dart -d emulator-5554 --profile
RC2=$?
[ $RC -eq 0 ] && RC=$RC2
sleep 2
kill $LOGPID 2>/dev/null || true
kill $PERMPID 2>/dev/null || true
echo "===== NEXA steps ====="
grep -a "NEXA-STEP" build/logcat.txt | tail -80
echo "===== downloader ====="
grep -a -i -E "bbflight|BackgroundDownloader|TaskWorker|WM-|WorkManager|UIDT" build/logcat.txt | tail -60
echo "===== crashes ====="
grep -a -E "FATAL|SIGSEGV|SIGABRT|Abort message|backtrace|AndroidRuntime" -A25 build/logcat.txt | head -200
exit $RC
