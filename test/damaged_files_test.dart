import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/draw/pdf_text.dart';
import 'package:nexa/core/errors.dart';
import 'package:nexa/core/excel/sheet_pdf.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/pptx/slide_pdf.dart';
import 'package:nexa/core/tables/table_source.dart' show loadTableFile;
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/word_pdf.dart';
import 'package:xml/xml.dart';

/// ملفات أوفيس معطوبة عطباً صغيراً (قيمة غريبة، عنصر ناقص أو مكرر، جزء محذوف، بايتات تالفة) كما تأتي من برامج أخرى
/// أو من نقل مقطوع: تُفتح أو تُرفض برسالة مفهومة، ولا تعلق أبداً ولا تملأ الذاكرة.
typedef _Job = ({String kind, Uint8List bytes, PdfFontBytes fonts, SendPort to});

Future<void> _run(_Job j) async {
  try {
    switch (j.kind) {
      case 'docx':
        parseDocx(j.bytes);
        final d = WordDoc.parse(j.bytes)..markers();
        d.save();
        await wordToPdf((bytes: j.bytes, fonts: j.fonts, arabicDigits: true));
      case 'xlsx':
        loadTableFile('a.xlsx', j.bytes);
        await sheetsToPdf((bytes: j.bytes, fonts: j.fonts, sheets: null, range: null, arabicDigits: true));
      case 'pptx':
        await slidesToPdf((bytes: j.bytes, fonts: j.fonts, arabicDigits: true, only: null, perPage: 1, notes: false, hidden: true));
    }
    j.to.send('سليم');
  } catch (e, s) {
    final at = '$s'.split('\n').firstWhere((l) => l.contains('package:nexa'), orElse: () => '');
    j.to.send('${e.runtimeType}|${friendlyError(e)}|$at');
  }
}

/// العطب ووصفه.
(Uint8List, String) _damage(Uint8List src, math.Random r) {
  final log = <String>[];
  final files = {for (final f in ZipDecoder().decodeBytes(src).files) if (f.isFile) f.name: f.readBytes()!};
  final xmls = [for (final n in files.keys) if (n.endsWith('.xml') && !n.contains('docProps')) n];
  final kind = r.nextInt(12);
  if (kind == 0) return (Uint8List.sublistView(src, 0, src.length * (1 + r.nextInt(9)) ~/ 10), 'مقطوع');
  if (kind == 1) {
    final b = Uint8List.fromList(src);
    for (var i = 0; i < 20; i++) {
      b[r.nextInt(b.length)] = r.nextInt(256);
    }
    return (b, 'بايتات تالفة');
  }
  if (kind == 2) {
    final gone = files.keys.elementAt(r.nextInt(files.length));
    files.remove(gone);
    log.add('بلا $gone');
  } else {
    for (var k = 0; k < 1 + r.nextInt(4); k++) {
      final n = xmls[r.nextInt(xmls.length)], d = XmlDocument.parse(utf8.decode(files[n]!));
      final els = d.descendantElements.toList(), e = els[r.nextInt(els.length)];
      if (kind < 5 && e.parent is XmlElement) {
        log.add('$n: حُذف ${e.name}');
        e.remove();
      } else if (kind < 7 && e.parent is XmlElement) {
        log.add('$n: تكرر ${e.name}');
        e.parent!.children.insert(0, e.copy());
      } else {
        final with0 = [for (final x in els) if (x.attributes.isNotEmpty) x];
        if (with0.isEmpty) continue;
        final x = with0[r.nextInt(with0.length)], a = x.attributes[r.nextInt(x.attributes.length)];
        if (!a.name.toString().startsWith('xmlns')) {
          a.value = const ['', '-1', '0', '999999999', '-2147483648', 'abc', 'NaN', '1e30', '100000'][r.nextInt(9)];
          log.add('$n: ${x.name}@${a.name}=${a.value}');
        }
      }
      files[n] = utf8.encode(d.toXmlString());
    }
  }
  final a = Archive();
  files.forEach((n, b) => a.add(ArchiveFile.bytes(n, b)));
  return (ZipEncoder().encodeBytes(a), log.join(' + '));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (kind, files) in [('docx', ['word_look.docx', 'word_real.docx']), ('xlsx', ['sheet_look.xlsx', 'excel_rich.xlsx']), ('pptx', ['slides_look.pptx'])]) {
    test('$kind: 90 عطباً مختلفاً، ولا واحد يعلق', () async {
      final fonts = (
        regular: await rootBundle.load('assets/fonts/NexaSheet-Regular.ttf'),
        bold: await rootBundle.load('assets/fonts/NexaSheet-Bold.ttf'),
        fallback: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
        fallbackBold: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
      );
      final seen = <String, int>{}, bad = <String>[], odd = <String>[];
      Future<void> one(int seed) async {
        final src = File('test/fixtures/${files[seed % files.length]}').readAsBytesSync();
        final (bytes, what) = _damage(src, math.Random(seed));
        final port = ReceivePort(), dead = ReceivePort();
        final iso = await Isolate.spawn(_run, (kind: kind, bytes: bytes, fonts: fonts, to: port.sendPort), onError: dead.sendPort);
        final res = await Future.any<Object?>([port.first, dead.first.then((x) => 'سقوط|${(x as List).first}|')]).timeout(const Duration(seconds: 25), onTimeout: () => 'تعليق||');
        iso.kill(priority: Isolate.immediate);
        port.close();
        dead.close();
        final s = '$res', p = s.split('|');
        seen[p.first == 'سليم' ? 'سليم' : '${p[0]} ${p.length > 2 ? p[2] : ''}'] = (seen[p.first == 'سليم' ? 'سليم' : '${p[0]} ${p.length > 2 ? p[2] : ''}'] ?? 0) + 1;
        if (p.first == 'تعليق' || p.first == 'سقوط' || p.first == 'StackOverflowError' || p.first == 'OutOfMemoryError') bad.add('بذرة $seed ($what): $s');
        if (p.first != 'سليم' && !const {'FormatException', 'XmlParserException'}.contains(p.first)) odd.add('$what ⇐ ${p[0]} ${p.length > 2 ? p[2] : ''}');
      }

      for (var i = 0; i < 90; i += 3) {
        await Future.wait([one(i), one(i + 1), one(i + 2)]);
      }
      (seen.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).forEach((e) => printOnFailure('${e.value} × ${e.key}'));
      // ignore: avoid_print
      print('$kind: ${(seen.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map((e) => '${e.value} × ${e.key}').join('\n      ')}');
      for (final x in odd) {
        // ignore: avoid_print
        print('  $x');
      }
      expect(bad, isEmpty, reason: bad.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 15)));
  }
}
