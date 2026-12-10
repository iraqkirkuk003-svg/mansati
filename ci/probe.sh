#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
echo "== LOCK"; grep -A3 -E "^  (file_picker|pdfrx|archive|xml|share_plus|path_provider|local_auth|shared_preferences|cross_file):" pubspec.lock | grep -E "^  [a-z]|version"
echo "== PlatformFile"; f=$(grep -rl "class PlatformFile" $C/file_picker-*/lib); echo $f; grep -nE "^\s+(final|const|factory|PlatformFile\(|String|int|Uint8List|Stream|bool)" $f | head -40
echo "== FileType"; grep -rn "enum FileType" -A15 $C/file_picker-*/lib | head -18
echo "== file_picker exports"; cat $C/file_picker-*/lib/file_picker.dart | grep -v "^//" | head -30
echo "== SharePlus head"; sed -n '1,80p' $C/share_plus-*/lib/share_plus.dart
echo "== ShareParams ctor"; grep -n "ShareParams({" -A25 $C/share_plus_platform_interface-*/lib/platform_interface/share_plus_platform.dart
echo "== ShareParams files"; grep -n "List<XFile>? files\|fileNameOverrides\|downloadFallback" $C/share_plus_platform_interface-*/lib/platform_interface/share_plus_platform.dart
echo "== pdfrx exports"; cat $C/pdfrx-*/lib/pdfrx.dart | head -40
echo "== PdfViewerParams fields"; grep -nE "^\s+(final|this\.)" $C/pdfrx-*/lib/src/widgets/pdf_viewer_params.dart | head -40
echo "== path_provider"; grep -n "^Future" $C/path_provider-*/lib/path_provider.dart
echo "== XmlElement api"; grep -n "getAttribute\|findAllElements\|findElements\|get innerText\|get localName" -r $C/xml-*/lib/src/xml/mixins $C/xml-*/lib/src/xml/extensions $C/xml-*/lib/src/xml/nodes 2>/dev/null | head -20
