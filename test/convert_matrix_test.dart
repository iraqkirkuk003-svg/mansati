import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/convert/conversions.dart';
import 'package:nexa/core/file_kind.dart';

/// كل تحويل بالمحوّل (نفس الكود الي تشغّله الشاشة) على ملفات مصنوعة ببرامج خارجية
/// (openpyxl / python-docx / python-pptx). النواتج تنكتب بـ build/test_out/matrix
/// وتنفحص بعدين ببرامج خارجية (ci/verify_outputs.py): تنفتح، والمحتوى كامل، والاتجاه صح.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // بعض تحويلات الـPDF تشتغل بمجلد مؤقت
  final tmp = Directory.systemTemp.createTempSync('matrix_tmp');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp.path);
  final out = Directory('build/test_out/matrix')..createSync(recursive: true);
  final manifest = <String, Map<String, Object>>{};

  Future<void> runAll(String src, FileKind kind, List<ConvInput> files) async {
    final convs = conversionsFor({kind}).where((c) => !c.ai).toList();
    expect(convs, isNotEmpty, reason: 'ماكو تحويلات لـ $src');
    for (final c in convs) {
      final res = await c.run(files);
      expect(res, isNotEmpty, reason: '${c.id} ما طلّع شي');
      for (var i = 0; i < res.length; i++) {
        final (name, bytes) = res[i];
        expect(bytes.length, greaterThan(50), reason: '${c.id}: $name فارغ');
        final ext = name.substring(name.lastIndexOf('.') + 1);
        expect(ext, c.id.split('_')[1] == 'txt' ? 'txt' : c.id.split('_')[1], reason: '${c.id}: الامتداد $name');
        final file = '${src.replaceAll('.', '_')}__${c.id}__$i.$ext';
        File('${out.path}/$file').writeAsBytesSync(bytes);
        manifest[file] = {'source': src, 'conversion': c.id, 'label': c.label, 'name': name};
      }
    }
  }

  ConvInput fx(String name) => (name: name, path: 'test/fixtures/$name');

  test('إكسل (xlsx) ← كل الصيغ', () => runAll('matrix_source.xlsx', FileKind.excel, [fx('matrix_source.xlsx')]));
  test('إكسل قديم (xls) ← كل الصيغ', () => runAll('formatted.xls', FileKind.excel, [fx('formatted.xls')]));
  test('وورد ← كل الصيغ', () => runAll('matrix_source.docx', FileKind.word, [fx('matrix_source.docx')]));
  test('وورد إنكليزي ← كل الصيغ', () => runAll('en_report.docx', FileKind.word, [fx('en_report.docx')]));
  test('بوربوينت ← كل الصيغ', () => runAll('matrix_source.pptx', FileKind.powerpoint, [fx('matrix_source.pptx')]));
  test('CSV ← كل الصيغ', () => runAll('matrix_source.csv', FileKind.csv, [fx('matrix_source.csv')]));
  test('نص ← كل الصيغ', () => runAll('matrix_source.txt', FileKind.text, [fx('matrix_source.txt')]));
  // PDF حقيقي من برنامج ثاني (LibreOffice حوّل matrix_source.docx): عربي وإنجليزي وجدول
  test('PDF ← كل الصيغ', () => runAll('matrix_source.pdf', FileKind.pdf, [fx('matrix_source.pdf')]));
  test('صور ← PDF (ثلاث طرق)', () async {
    final dir = Directory.systemTemp.createTempSync('imgs');
    final files = <ConvInput>[];
    for (final (w, h) in [(1200, 1600), (1600, 900)]) {
      final im = img.Image(width: w, height: h);
      img.fill(im, color: img.ColorRgb8(240, 240, 250));
      img.fillRect(im, x1: 100, y1: 100, x2: w - 100, y2: 300, color: img.ColorRgb8(30, 60, 200));
      final p = '${dir.path}/صورة_${w}x$h.png';
      File(p).writeAsBytesSync(img.encodePng(im));
      files.add((name: 'صورة_${w}x$h.png', path: p));
    }
    await runAll('images.png', FileKind.image, files);
  });

  tearDownAll(() {
    File('${out.path}/manifest.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(manifest));
  });
}
