import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';

/// محاكاة واسعة للمدقق (بيانات وهمية بأرقام عشوائية ثابتة): مرجع ٣٠٠ شخص، وملف بإكسل ووورد وCSV
/// بيه تغييرات معروفة. كل شخص لازم يطلع بحالته الصحيحة بالضبط، والتصحيح يغيّر الخلايا المقصودة بس،
/// وكل خلية ثانية تبقى نفسها حرفياً.
const _first = ['حمزة', 'أحمد', 'علي', 'عطية', 'أسامة', 'مصطفى', 'عبد الأمير', 'حسين', 'كاظم', 'فاطمة', 'زينب', 'مرتضى', 'سجاد', 'أمير', 'رقية'];
const _second = ['جاسم', 'محمد', 'خالد', 'عبد الله', 'كريم', 'ناصر', 'حمزة', 'هادي', 'صالح', 'أمين', 'عباس', 'طارق'];
const _third = ['العبيدي', 'الجبوري', 'التميمي', 'الساعدي', 'الربيعي', 'الزبيدي', 'الخفاجي', 'الدليمي', 'الكعبي', 'الموسوي', 'الأسدي'];
const _ranks = ['جندي', 'عريف', 'نائب عريف', 'رئيس عرفاء', 'ملازم', 'نقيب', 'رائد'];
const _govs = ['بغداد', 'البصرة', 'نينوى', 'كركوك', 'بابل', 'كربلاء', 'واسط', 'ديالى', 'الأنبار'];

/// تغيير إملائي بس (نفس الاسم): ة↔ه بآخر الكلمة، أ↔ا، «عبد ال» ↔ «عبدال».
String _spell(String name) {
  var s = name;
  if (s.contains('عبد ال')) return s.replaceFirst('عبد ال', 'عبدال');
  if (RegExp(r'ة(\s|$)').hasMatch(s)) return s.replaceFirst(RegExp(r'ة(?=\s|$)'), 'ه');
  if (s.contains('أ')) return s.replaceFirst('أ', 'ا');
  return s.replaceFirst(RegExp(r'ي(?=\s|$)'), 'ى');
}

String _indic(String s) => s.replaceAllMapped(RegExp('[0-9]'), (m) => String.fromCharCode(0x0660 + int.parse(m[0]!)));

void main() {
  final rnd = Random(20261224);
  final header = ['ت', 'الاسم الثلاثي', 'الرقم الاحصائي', 'الرتبة', 'المحافظة'];
  final people = <List<String>>[];
  final used = <String>{};
  while (people.length < 300) {
    final n = '${_first[rnd.nextInt(_first.length)]} ${_second[rnd.nextInt(_second.length)]} ${_third[rnd.nextInt(_third.length)]}';
    // الأسماء لازم تختلف حتى بعد التوحيد الإملائي (حتى المطابقة بالاسم ما تتلخبط)
    final k = compareKeyForTest(n);
    if (!used.add(k)) continue;
    final i = people.length;
    people.add(['${i + 1}', n, '${198500000000 + i * 7919}', _ranks[rnd.nextInt(_ranks.length)], _govs[rnd.nextInt(_govs.length)]]);
  }
  final refRows = [header, ...people];

  // الملف: نوع التغيير لكل شخص (0 مطابق، 1 إملاء الاسم، 2 الرقم بالهندي، 3 الرتبة، 4 المحافظة، 5 ما موجود بالملف)
  final kinds = [for (var i = 0; i < people.length; i++) rnd.nextInt(6)];
  final tgtRows = <List<String>>[
    ['التسلسل', 'الاسم', 'رقم احصائي', 'الرتبه', 'المحافظه'],
  ];
  final expected = <String, RowStatus>{}; // الرقم الإحصائي بالملف ← الحالة
  final fixes = <String, (int col, String value)>{}; // الرقم ← العمود والقيمة الصحيحة
  for (var i = 0; i < people.length; i++) {
    final p = people[i];
    final row = [p[0], p[1], p[2], p[3], p[4]];
    switch (kinds[i]) {
      case 1:
        row[1] = _spell(p[1]);
      case 2:
        row[2] = _indic(p[2]);
      case 3:
        row[3] = _ranks[(_ranks.indexOf(p[3]) + 1 + rnd.nextInt(_ranks.length - 1)) % _ranks.length];
        fixes[p[2]] = (3, p[3]);
      case 4:
        row[4] = _govs[(_govs.indexOf(p[4]) + 1 + rnd.nextInt(_govs.length - 1)) % _govs.length];
        fixes[p[2]] = (4, p[4]);
      case 5:
        continue;
    }
    expected[p[2]] = kinds[i] == 3 || kinds[i] == 4 ? RowStatus.diff : RowStatus.match;
    row[0] = '${tgtRows.length}';
    tgtRows.add(row);
  }
  // ٢٠ شخص ما موجودين بالمرجع
  for (var j = 0; j < 20; j++) {
    final stat = '${197700000000 + j * 104729}';
    expected[stat] = RowStatus.missing;
    tgtRows.add(['${tgtRows.length}', 'شخص خارجي رقم $j التجريبي', stat, 'جندي', 'بغداد']);
  }
  // الترتيب بالملف مخلوط
  final body = tgtRows.sublist(1)..shuffle(rnd);
  final shuffled = [tgtRows.first, ...body];
  final refOnly = [for (var i = 0; i < people.length; i++) if (kinds[i] == 5) people[i][2]];

  final ref = loadTableFile('مرجع.xlsx', buildXlsx([('المرجع', refRows)]));
  final targets = {
    'xlsx': loadTableFile('ملف.xlsx', buildXlsx([('الملف', shuffled)])),
    'docx': loadTableFile('ملف.docx', buildDocx(title: 'كشف تجريبي', table: shuffled)),
    'csv': loadTableFile('ملف.csv', encodeCsv(shuffled)),
  };

  for (final e in targets.entries) {
    test('محاكاة المدقق (${e.key}): ${people.length} شخص — كل حالة صحيحة، والتصحيح بالخلايا المقصودة بس', () {
      final tgt = e.value;
      // القراءة: كل خلية مثل ما انكتبت
      final sheet = tgt.sheets.first;
      final fr = sheet.frame;
      final read = sheet.rows.sublist(fr.headerRow);
      expect(read.length, shuffled.length, reason: 'عدد الصفوف');
      for (var r = 0; r < shuffled.length; r++) {
        for (var c = 0; c < 5; c++) {
          expect(read[r][c].trim(), shuffled[r][c], reason: 'خلية ${r + 1},${c + 1}');
        }
      }
      expect(fr.col('name'), isNot(-1));
      expect(fr.col('stat'), isNot(-1));
      expect(fr.col('rank'), isNot(-1));

      final rep = runCheck([ref], [tgt]);
      final s = rep.sheets.single;
      final statCol = fr.col('stat');
      final got = <String, RowStatus>{};
      for (final r in s.rows) {
        final stat = sheet.rows[r.row][statCol].trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');
        got[stat] = r.status;
      }
      expect(got.length, expected.length);
      final wrong = [for (final k in expected.keys) if (got[k] != expected[k]) '$k: متوقع ${expected[k]!.name} طلع ${got[k]?.name}'];
      expect(wrong, isEmpty, reason: wrong.take(10).join('\n'));
      expect(rep.refNotFound.map((r) => r.values['stat']).toSet(), refOnly.toSet(), reason: 'الموجودون بالمرجع بس');

      // التصحيح: بس الرتبة والمحافظة المختلفة (الإملاء لا)
      final edits = buildCorrections(rep, includeSpelling: false)[tgt] ?? const <CellEdit>[];
      expect(edits.length, fixes.length);
      final out = loadTableFile('مصحح.${e.key}', applyEdits(tgt, edits));
      final after = out.sheets.first.rows;
      final f2 = out.sheets.first.frame;
      expect(after.length - f2.headerRow, shuffled.length);
      var changed = 0;
      for (var r = 1; r < shuffled.length; r++) {
        final orig = shuffled[r];
        final now = after[f2.headerRow + r];
        final fix = fixes[orig[2].replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}')];
        for (var c = 0; c < 5; c++) {
          final want = fix != null && fix.$1 == c ? fix.$2 : orig[c];
          if (want != orig[c]) changed++;
          expect(now[c].trim(), want, reason: 'صف ${r + 1} عمود ${c + 1}');
        }
      }
      expect(changed, fixes.length);
      // بعد التصحيح: ماكو اختلاف حقيقي
      final again = runCheck([ref], [out]);
      expect(again.sheets.single.count(RowStatus.diff), 0);
    });
  }
}

/// توحيد بسيط للأسماء (للتأكد إن الأسماء الوهمية تختلف بعد التوحيد).
String compareKeyForTest(String s) => s
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(' ', '');
