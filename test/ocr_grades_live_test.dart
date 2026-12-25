import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/ai_features.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/tables/docx_builder.dart';

/// فحص حقيقي على Gemini: صفحة مصوّرة تجريبية (كلام وهمي) بجدول درجات، كلام البند على عدة أسطر
/// والدرجة بنص ارتفاع الخلية (مثل ملفات الأسس). نقيس كم بند ياخذ درجته الصحيحة بكل طريقة:
/// قراءة وحدة، + تدقيق كامل للصفحة، + قراءة مركّزة للبنود ودرجاتها.
void main() {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  final png = File('test/fixtures/ocr_grades_scan.jpg').readAsBytesSync();
  final expected = [for (final e in jsonDecode(File('test/fixtures/ocr_grades_expected.json').readAsStringSync()) as List) (e[0] as String, e[1] as String)];

  String digits(String s) => s.trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');

  /// كم بند درجته صحيحة (البنود بالترتيب حسب علامتها).
  (int, List<String>) score(List<DocxSection> secs) {
    final rows = [for (final s in secs) ...s.table];
    final grade = rows.isEmpty ? -1 : rows.first.indexWhere((c) => c.contains('درج'));
    var ok = 0;
    final got = <String>[];
    var from = 0;
    for (final (m, g) in expected) {
      final want = itemMarker('$m.') ?? m;
      var found = '';
      for (var i = from; i < rows.length; i++) {
        final textCell = rows[i].firstWhere((c) => itemMarker(c) == want || c.trim().startsWith(m), orElse: () => '');
        if (textCell.isNotEmpty) {
          found = grade >= 0 && grade < rows[i].length ? rows[i][grade] : '';
          from = i + 1;
          break;
        }
      }
      got.add('$m=$found');
      if (digits(found) == digits(g)) ok++;
    }
    return (ok, got);
  }

  test('درجات البنود بصفحة مصوّرة: كل طريقة وكم بند صحيح', () async {
    if (key.isEmpty) return;
    final ai = GroqClient(gemini: GeminiClient(apiKey: key));
    final results = <String, int>{};
    for (var run = 1; run <= 1; run++) {
      final first = await readTextFromImage(ai, png, maxSide: 2600);
      final a = aiTextToSections(first);
      final sa = score(a);
      results['قراءة وحدة #$run'] = sa.$1;
      // ignore: avoid_print
      print('A$run ${sa.$1}/${expected.length} ${sa.$2}');

      final checked = await verifyTextFromImage(ai, png, first, maxSide: 2600);
      final b = aiTextToSections(checked);
      final sb = score(b);
      results['+ تدقيق كامل #$run'] = sb.$1;
      // ignore: avoid_print
      print('B$run ${sb.$1}/${expected.length} ${sb.$2}');

      final items = await readItemGrades(ai, png);
      // ignore: avoid_print
      print('items$run $items');
      final c = aiTextToSections(first);
      applyItemGrades(c, items);
      final sc = score(c);
      results['+ قراءة البنود #$run'] = sc.$1;
      // ignore: avoid_print
      print('C$run ${sc.$1}/${expected.length} ${sc.$2}');

      final d = aiTextToSections(checked);
      applyItemGrades(d, items);
      final sd = score(d);
      results['+ الاثنين #$run'] = sd.$1;
      // ignore: avoid_print
      print('D$run ${sd.$1}/${expected.length} ${sd.$2}');
    }
    // ignore: avoid_print
    print('النتيجة من ${expected.length}: $results');
    // الطريقة الي يستعملها البرنامج (تدقيق + قراءة البنود) ما تخرّب قراءة صحيحة وتطلع كل البنود تقريباً صح
    expect(results['+ الاثنين #1']!, greaterThanOrEqualTo(expected.length - 1));
    expect(results['+ الاثنين #1']!, greaterThanOrEqualTo(results['قراءة وحدة #1']! - 1));
  }, timeout: const Timeout(Duration(minutes: 15)));

  test('علامات البنود تتعرف', () {
    expect(itemMarker('رابعا. سياق الحركة'), itemMarker('رابعاً . سياق'));
    expect(itemMarker('(٣) معاملات'), '(3)');
    expect(itemMarker('هـ. المساعد'), 'ه.');
    expect(itemMarker('احد عشر. مكتب الفوج'), isNotNull);
    expect(itemMarker('أولا . إيجاز'), itemMarker('اولا. ايجاز'));
    expect(itemMarker('الزيارات، المتابعة'), isNull);
    expect(itemMarker('مع وجود شفافات'), isNull);
  });
}
