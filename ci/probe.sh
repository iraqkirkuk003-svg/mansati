#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
echo "== saveFile"; sed -n '/static Future<Uri?> saveFile(/,/^  }/p' $C/file_picker-*/lib/src/file_picker.dart | grep -v "///" | head -40
echo "== image fromBytes"; grep -n "Image.fromBytes(" -A22 $C/image-*/lib/src/image/image.dart | head -30
echo "== ChannelOrder"; grep -rn "enum ChannelOrder" -A10 $C/image-*/lib/src | head -12
echo "== pdfrx text ext"; sed -n '295,335p' $C/pdfrx_engine-*/lib/src/pdf_page.dart
echo "== pdfrx init"; sed -n '20,45p' $C/pdfrx-*/lib/src/pdfrx_flutter.dart
echo "== PdfPage width"; grep -n "double get width\|double get height" $C/pdfrx_engine-*/lib/src/pdf_page.dart
echo "== receive intent class"; sed -n '1,35p' $C/receive_sharing_intent-*/lib/receive_sharing_intent.dart | grep -v "^\s*//"
grep -n "class ReceiveSharingIntent\|static.*instance" $C/receive_sharing_intent-*/lib/receive_sharing_intent.dart
echo "== image_picker Windows camera"; grep -rn "supportsImageSource" -A6 $C/image_picker_windows-*/lib/*.dart | head -10
echo "== flutter create manifest"; mkdir -p /tmp/x && cd /tmp/x && flutter create --org com.mansati --project-name mansati --platforms android . >/dev/null && cat android/app/src/main/AndroidManifest.xml && cat android/app/build.gradle.kts | head -60
