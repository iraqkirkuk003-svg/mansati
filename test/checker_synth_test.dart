import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

/// المدقق على مرجع وأهداف مصنوعة ببرامج خارجية (ci/make_checker_fixtures.py)
/// بكل صف فرق معروف مسبقاً: إملاء، همزات، مسافات، محافظة بالاسم القديم، صيغة رتبة،
/// أرقام هندية، "‎.0"، تواريخ بصيغ مختلفة، فرق حقيقي، رقم غلط، مكرر بالمرجع، ناقص.
/// نفحص التقرير خلية خلية، وبعدين نطبق التصحيح ونقرا الملف الناتج من جديد.
void main() {
  final exp = jsonDecode(File('test/fixtures/synth_expected.json').readAsStringSync()) as Map<String, dynamic>;
  final fields = (exp['fields'] as List).cast<String>();
  final rowsExp = (exp['rows'] as List).cast<Map<String, dynamic>>();
  final refRows = (exp['ref'] as List).map((r) => (r as List).cast<String>()).toList();
  TableFile load(String n) => loadTableFile(n, File('test/fixtures/$n').readAsBytesSync());
  final out = Directory('build/test_out/checker_synth')..createSync(recursive: true);

  test('التواريخ بصيغ مختلفة = نفس التاريخ', () {
    expect(sameValue('1990-05-03', '3/5/1990'), isTrue);
    expect(sameValue('1988-11-20', '20-11-1988'), isTrue);
    expect(sameValue('1995-07-30', '30.07.1995'), isTrue);
    expect(sameValue('1985-01-15', '1985/01/15'), isTrue);
    expect(sameValue('1985-01-15', '١٥/١/١٩٨٥'), isTrue);
    expect(sameValue('1992-02-29', '1/3/1992'), isFalse);
    expect(sameValue('2000-12-05', '12/5/2000'), isFalse, reason: 'يوم/شهر: 12 مايس مو 5 كانون الأول');
    expect(sameValue('2000-05-13', '5/13/2000'), isTrue, reason: 'شهر/يوم واضح لأن 13 مو شهر');
  });

  for (final tname in ['synth_target.xlsx', 'synth_target.docx', 'synth_target.csv']) {
    test('المدقق: $tname', () {
      final ref = load('synth_ref.xlsx');
      final target = load(tname);
      final report = runCheck([ref], [target]);
      final sheets = report.sheets.where((s) => s.rows.isNotEmpty).toList();
      expect(sheets.length, 1, reason: 'لازم جدول واحد ينفحص');
      final s = sheets.first;
      expect(s.keyField, 'stat');
      final rows = [...s.rows]..sort((a, b) => a.row.compareTo(b.row));
      expect(rows.length, rowsExp.length, reason: 'عدد الصفوف المفحوصة');

      for (var i = 0; i < rows.length; i++) {
        final r = rows[i];
        final e = rowsExp[i];
        final want = (e['diffs'] as Map).cast<String, String>();
        expect(r.status.name, e['status'], reason: 'الصف ${i + 1} (${r.key}): ${r.note}');
        final got = {for (final d in r.diffs) d.field: d.spellingOnly ? 'spell' : 'real'};
        expect(got, want, reason: 'الصف ${i + 1} (${r.key}) الفروق: ${r.diffs.map((d) => '${d.field}:${d.target}→${d.reference}').join(' | ')}');
        for (final d in r.diffs) {
          expect(d.doubtful, isFalse, reason: 'المرجع ملف مو صورة');
        }
      }
      expect(report.refNotFound.map((r) => r.values['stat']).toList(), (exp['refNotFound'] as List).cast<String>());

      // التصحيح وإعادة القراءة
      final edits = buildCorrections(report)[target]!;
      final bytes = applyEdits(target, edits);
      final outName = 'corrected_${tname.replaceAll('synth_target', 'synth')}';
      File('${out.path}/$outName').writeAsBytesSync(bytes);
      final fixed = loadTableFile(outName, bytes);
      final fs = [for (final sh in fixed.sheets) ...sheetBlocks(sh)].firstWhere((x) => x.frame.headerRow >= 0);
      final hr = fs.frame.headerRow;
      for (var i = 0; i < rowsExp.length; i++) {
        final e = rowsExp[i];
        final orig = (e['values'] as List).cast<String>();
        final want = (e['diffs'] as Map).cast<String, String>();
        final row = fs.rows[hr + 1 + i];
        final refRow = e['status'] == 'conflict' || e['status'] == 'missing'
            ? null
            : refRows.firstWhere((rr) => rr[0] == normalizeText(orig[0]).replaceAll(RegExp(r'\.0$'), ''));
        for (var c = 1; c < fields.length; c++) {
          final f = fields[c];
          final cell = row[c].trim();
          if (refRow != null && want.containsKey(f)) {
            expect(cell, refRow[c - 1], reason: 'الصف ${i + 1} $f لازم يتصحح للمرجع');
          } else {
            expect(sameValue(cell, orig[c - 1]) && cell.replaceAll(RegExp(r'\s+'), ' ') == orig[c - 1].replaceAll(RegExp(r'\s+'), ' '),
                isTrue,
                reason: 'الصف ${i + 1} $f ما لازم يتغير: "${orig[c - 1]}" صار "$cell"');
          }
        }
      }
    });
  }
}
