#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
grep -B1 -A3 -E "^  (google_sign_in|google_sign_in_android|google_sign_in_platform_interface|url_launcher):" pubspec.lock | grep -E "^  [a-z]|version"
for f in $C/google_sign_in-*/lib/google_sign_in.dart $C/google_sign_in-*/lib/src/*.dart; do echo "== $f"; grep -v "^\s*///" $f | grep -v "^\s*//" | head -400; done
echo "== README android"; sed -n '1,200p' $C/google_sign_in_android-*/README.md
echo "== README main"; grep -n -i -A6 "serverClientId\|android\|windows\|platform support" $C/google_sign_in-*/README.md | head -120
grep -rn "minSdk\|compileSdk" $C/google_sign_in_android-*/android/build.gradle* | head
grep -n "Future<bool> launchUrl\|LaunchMode" $C/url_launcher-*/lib/src/*.dart | head
