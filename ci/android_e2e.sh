#!/usr/bin/env bash
# كل أداة من الشاشة على محاكي أندرويد، بنسخة مثل الإصدار (AOT profile).
set -uo pipefail
adb logcat -c || true
adb logcat -v time > build/logcat.txt 2>&1 &
LOGPID=$!
flutter drive --driver=test_driver/integration_test.dart --target=integration_test/tools_e2e_test.dart -d emulator-5554 --profile \
  --dart-define=GROQ_API_KEY="$GROQ_API_KEY" --dart-define=GEMINI_API_KEY="$GEMINI_API_KEY" > build/e2e.txt 2>&1
RC=$?
sleep 2
kill $LOGPID 2>/dev/null || true
grep -a "NEXA-STEP" build/logcat.txt | sed 's/.*NEXA-STEP/NEXA-STEP/'
tail -40 build/e2e.txt
grep -a -E "FATAL|SIGSEGV|SIGABRT|Abort message|AndroidRuntime" -A25 build/logcat.txt | head -150
exit $RC
