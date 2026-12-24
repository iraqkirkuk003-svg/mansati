#!/bin/bash
for v in release debug; do
  adb install -r out/$v.apk >/dev/null
  adb logcat -c
  adb shell am start -n com.nexa.nexa/.MainActivity >/dev/null
  sleep 25
  echo "===== $v"
  adb logcat -d | grep -A12 NEXA_PROBE | head -30
  adb uninstall com.nexa.nexa >/dev/null
done
