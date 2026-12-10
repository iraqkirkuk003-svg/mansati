#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
echo "== LOCK"; python3 - <<'P'
import re
s=open('pubspec.lock').read()
for m in re.finditer(r'\n  ([a-z_0-9]+):\n(?:    .*\n)*?    version: "([^"]+)"', s):
  if m.group(1) in ('pdf','printing','image','receive_sharing_intent','image_picker','http','pdfrx','pdfrx_engine','bidi','archive'): print(m.group(1), m.group(2))
P
echo "== pdfrx pages"; sed -n '240,310p' $C/pdfrx_engine-*/lib/src/pdf_document.dart
grep -n "set pages\|List<PdfPage> get pages\|Future<void> dispose\|withRotation\|rotatedBy\|PdfPageRotation" $C/pdfrx_engine-*/lib/src/pdf_document.dart $C/pdfrx_engine-*/lib/src/pdf_page.dart | head -20
sed -n '1,40p' $C/pdfrx_engine-*/lib/src/pdf_image.dart | grep -v "^\s*//" 
echo "== archive encode"; grep -rn "class ZipEncoder" -A30 $C/archive-4*/lib/src/codecs/zip_encoder.dart | grep -E "encode|List<int>|Uint8List" | head; grep -n "ArchiveFile(\|ArchiveFile.bytes\|ArchiveFile.string\|factory ArchiveFile" $C/archive-4*/lib/src/archive/archive_file.dart | head; grep -n "void add\|addFile\|Iterable<ArchiveFile> get files\|List<ArchiveFile> get files\|get name\|bool get isFile\|compression" $C/archive-4*/lib/src/archive/archive.dart $C/archive-4*/lib/src/archive/archive_file.dart | head -20
echo "== image_picker"; grep -n "Future<XFile?> pickImage\|Future<List<XFile>> pickMultiImage" -A10 $C/image_picker-*/lib/image_picker.dart | head -30; grep -rn "enum ImageSource" -A6 $C/image_picker_platform_interface-*/lib | head -8; grep -n "supportsImageSource\|isCameraSupported" -r $C/image_picker-*/lib | head
cat $C/image_picker-*/pubspec.yaml | sed -n '/plugin:/,/dependencies/p'
echo "== printing pdfformat"; grep -rn "static const PdfPageFormat a4\|static const double mm\|static const double cm\|PdfPageFormat(" $C/pdf-*/lib/src/pdf/*.dart $C/pdf-*/lib/src/pdf/*/*.dart 2>/dev/null | head -6
grep -rn "class PdfPageFormat" $C/pdf-*/lib -r | head -2
echo "== pdf fonts arabic"; grep -rn "arabic\|Arabic" $C/pdf-*/lib/src/widgets/text.dart | head -5; grep -rn "fontFallback" $C/pdf-*/lib/src/widgets/text_style.dart | head -3
echo "== printing raster"; grep -n "static Stream<PdfRaster> raster" -A6 $C/printing-*/lib/src/printing.dart
echo "== http"; grep -n "Future<Response> post" -A3 $C/http-*/lib/http.dart | head -5
