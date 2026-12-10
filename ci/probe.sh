#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
grep -A3 "google_mlkit_document_scanner:" pubspec.lock | grep version
for f in $(ls $C/google_mlkit_document_scanner-*/lib/src/*.dart); do echo "== $f"; grep -v "^\s*///" $f | head -120; done
cat $C/google_mlkit_document_scanner-*/pubspec.yaml | sed -n '/environment/,$p' | head -30
grep -rn "minSdk" $C/google_mlkit_document_scanner-*/android/build.gradle* | head
