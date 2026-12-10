#!/usr/bin/env bash
C=~/.pub-cache/hosted/pub.dev
echo "== LOCK"; grep -B0 -A0 -E "^  (pdf|printing|image|receive_sharing_intent|pdfrx|pdfrx_engine|bidi):" -A6 pubspec.lock | grep -E "^  [a-z]|version"
echo "== pdfrx doc api"; grep -rnE "static Future<PdfDocument> (create|open)|createNew|assemble|encodePdf|PdfDocument\.create|setPages|pages =|Future<Uint8List> encode" $C/pdfrx_engine-*/lib/src/pdf_document.dart | head -30
grep -rn "class PdfPage " -A3 $C/pdfrx_engine-*/lib/src/*.dart | head; grep -rnE "Future<PdfImage\?> render\(" -A14 $C/pdfrx_engine-*/lib/src/pdf_page.dart | head -20
grep -rnE "createImage|createImageNF|toImage|pixels|Uint8List get pixels|format" $C/pdfrx_engine-*/lib/src/pdf_image.dart | head; grep -rn "pdfrxInitialize\|pdfrxFlutterInitialize" $C/pdfrx-*/lib/src/pdfrx_flutter.dart | head -3
grep -rnE "static Future<PdfDocument> openFile\(|openData\(" -A4 $C/pdfrx_engine-*/lib/src/pdf_document.dart | head -20
grep -rnE "Future<PdfPageText> loadText|loadStructuredText|get fullText|String get fullText" $C/pdfrx_engine-*/lib/src -r | head
echo "== pdf pkg"; ls $C/pdf-*/lib/; grep -rn "TextDirection\b" $C/pdf-*/lib/src/widgets/text.dart | head -3; grep -rn "class Font\b" -A3 $C/pdf-*/lib/src/widgets/font.dart | head; grep -rn "Font.ttf" $C/pdf-*/lib -r | head -3
grep -rn "class MemoryImage" -A6 $C/pdf-*/lib/src/widgets/image_provider.dart | head
grep -rn "class PdfPageFormat" -A3 $C/pdf-*/lib/src/pdf/format/page_format.dart | head -4; grep -rn "static const PdfPageFormat a4\|mm =\|static const double mm" $C/pdf-*/lib/src/pdf/format/page_format.dart | head
echo "== printing"; grep -rnE "static Future<bool> layoutPdf|static Future<bool> sharePdf|static Future<.*> info" -A12 $C/printing-*/lib/src/printing.dart | head -40
echo "== image"; grep -rn "Image copyRectify" -A8 $C/image-*/lib/src/transform/copy_rectify.dart | head -12; ls $C/image-*/lib/src/filter | head -60
grep -rn "^Image adjustColor\|^Image grayscale\|^Image contrast\|^Image gaussianBlur\|^Image luminanceThreshold" $C/image-*/lib/src/filter -r | head
grep -rn "^Image copyResize\|^Image copyCrop\|^Image copyRotate\|^Image bakeOrientation" $C/image-*/lib/src/transform -r | head
echo "== receive_sharing_intent"; ls $C/receive_sharing_intent-*/; cat $C/receive_sharing_intent-*/pubspec.yaml | sed -n '/flutter:/,$p' | head -20; sed -n '1,80p' $C/receive_sharing_intent-*/README.md | grep -vE "^\s*$" | head -60
grep -rn "getMediaStream\|getInitialMedia\|class SharedMediaFile" -A6 $C/receive_sharing_intent-*/lib -r | head -40
