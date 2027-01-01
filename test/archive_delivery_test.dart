@Timeout(Duration(minutes: 8))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_excel.dart' show attachGradeTemplate, detectTemplate;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/year_plan.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// أرشيف كامل كما يستلمه المستخدم: ثلاثة أقسام وثماني أضابير بكتبها وصورها ومرفقاتها، ثم سنة جديدة بالأضابير نفسها.
/// يُكتب في build/test_out/archive_full مع الحقيقة (truth.json)، ويفحصه ci/verify_archive.py ببرامج مستقلة عن نيكسا:
/// مكان كل مجلد ونموذج، وكل صف في سجل الترحيل وسجلي الصادر والوارد والفهرس والواجهة، وكل صورة. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('أرشيف سنتين كامل للفحص المستقل', () async {
    final out = Directory('build/test_out/archive_full');
    if (out.existsSync()) out.deleteSync(recursive: true);
    out.createSync(recursive: true);
    final tmp = Directory.systemTemp.createTempSync('delivery');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => tmp.path);
    }
    SharedPreferences.setMockInitialValues({});
    final sep = Platform.pathSeparator;
    var shade = 0;
    File photo(String what) {
      final im = img.Image(width: 300, height: 420)..clear(img.ColorRgb8(250, 250, 245 - shade % 40));
      img.drawString(im, 'N$shade $what', font: img.arial24, x: 20, y: 60, color: img.ColorRgb8(20, 20, 20));
      final f = File('${tmp.path}$sep${shade++}.jpg')..writeAsBytesSync(img.encodeJpg(im));
      return f;
    }

    final c = await ArchiveCtx.open('${out.path}$sep${'الأرشفة والترحيل'}'), s = c.store;
    s.ownUnit = 'الفوج التجريبي الأول';
    final y = s.addYear(2026);
    final plan = {
      'الإدارة': [('التعاميم', '45/2'), ('الإجازات', '46/1'), ('نقل وتعيين المراتب', '1/2/2')],
      'التدريب': [('الدورات', '47/1'), ('التمارين السنوية', '48/3')],
      'التجهيز': [('المخازن', '50/1'), ('الجرد السنوي', '51/7'), ('التقارير', '52/4')],
    };
    final folders = <ArchiveFolder>[];
    for (final e in plan.entries) {
      final sec = s.addSection(y.id, e.key);
      for (final (n, x) in e.value) {
        folders.add(s.addFolder(sec.id, n, x));
      }
    }
    await s.ensureFolders();
    await c.commit(registers: folders);

    // صور كل كتاب كما أُضيفت (بالترتيب): الحقيقة التي يقارن بها الفاحص
    final pages = <String, List<List<int>>>{};
    var out_ = 0, in_ = 700;
    Future<ArchiveDoc> add(ArchiveFolder f, DocKind k, String date, String subject, {int images = 1, String unit = 'اللواء التجريبي الثاني', String grade = 'ج', bool approve = true}) async {
      final files = [for (var i = 0; i < images; i++) photo(i == 0 ? 'book' : 'att$i')];
      final d = await s.addDoc(f, k, files, number: '${k == DocKind.outgoing ? ++out_ : ++in_}', date: date, subject: subject, unit: k == DocKind.outgoing ? s.ownUnit : unit, fileRef: f.number);
      d
        ..grade = grade
        ..doubts.clear();
      pages[d.id] = [for (final x in files) x.readAsBytesSync()];
      if (approve) s.approve(d);
      return d;
    }

    // صنف أ له نموذجه الخاص: كل إضبارة يصير لها سجل ومجلدا صور لهذا الصنف
    final reg = File('assets/templates/register_c.xlsx').readAsBytesSync();
    await attachGradeTemplate(s, 'أ', 'نموذج ترحيل صنف أ.xlsx', reg, detectTemplate('نموذج ترحيل صنف أ.xlsx', reg)!);

    final docs = <ArchiveDoc>[];
    for (var i = 0; i < 40; i++) {
      final f = folders[i % folders.length];
      docs.add(await add(f, i % 3 == 0 ? DocKind.outgoing : DocKind.incoming, '2026/${(1 + i % 12).toString().padLeft(2, '0')}/${(1 + i * 2 % 27).toString().padLeft(2, '0')}', 'موضوع تجريبي رقم ${i + 1} يخص ${f.name}',
          images: 1 + i % 3, grade: i % 7 == 0 ? 'أ' : 'ج', unit: ['اللواء التجريبي الثاني', 'مديرية التجهيز التجريبية', 'مقر الفرقة التجريبية'][i % 3]));
    }
    await c.commit(registers: folders);
    // شغل يومي: حذف، واسترجاع، ونقل لإضبارة في قسم آخر، وتعديل رقم وموضوع، وكتاب ينتظر المراجعة، وتغيير اسم إضبارة
    s.trash(docs[3]);
    s.trash(docs[5]);
    s.restore(docs[5]);
    final from = s.folderOf(docs[8]);
    await s.updateDoc(docs[8], folder: folders[6], fileRef: folders[6].number);
    await s.updateDoc(docs[10], number: '9010', subject: 'موضوع معدّل بعد الاعتماد');
    await add(folders[1], DocKind.incoming, '2026/12/20', 'كتاب ينتظر المراجعة', approve: false);
    await s.renameFolder(folders[4], 'التمارين والممارسات', '48/3');
    await c.commit(registers: {...folders, from});

    // ١/١/٢٠٢٧: السنة الجديدة بالأقسام والأضابير نفسها، والترقيم يبدأ من جديد
    final res = await applyYearPlan(s, buildYearPlan(s, 2027, from: y));
    final y27 = s.years.firstWhere((x) => x.year == 2027);
    expect((res.addedSections.length, res.added.length, res.skipped.length), (3, 8, 0));
    await s.ensureFolders();
    await c.commit(registers: res.added);
    expect(s.foldersOfYear(y27.id).every((f) => s.docs.every((d) => d.folderId != f.id)), isTrue, reason: 'بلا كتب');
    out_ = 0;
    in_ = 0;
    for (var i = 0; i < 16; i++) {
      final f = res.added[i % res.added.length];
      docs.add(await add(f, i.isEven ? DocKind.outgoing : DocKind.incoming, '2027/01/${(1 + i ~/ 4).toString().padLeft(2, '0')}', 'كتاب السنة الجديدة ${i + 1}', images: 1 + i % 2));
      expect(s.blockingDuplicatesOf(docs.last), isEmpty, reason: 'رقم 1 في 2027 ليس تكراراً لرقم 1 في 2026');
    }
    // كتاب بتاريخ 2027 أُدخل خطأً في إضبارة 2026 ثم نُقل إلى سنته
    final wrong = await add(folders[0], DocKind.incoming, '2027/01/05', 'كتاب نُقل إلى سنته', images: 2);
    expect(laterYear(s, folders[0], wrong.date), 2027);
    expect(laterYear(s, folders[0], '2026/12/31'), isNull);
    expect(laterYear(s, res.added[0], '2026/12/31'), isNull, reason: 'كتاب من آخر السنة الماضية يصل في الجديدة: طبيعي');
    await s.updateDoc(wrong, folder: s.folderByNumber(y27.id, '45/2'));
    await c.commit(registers: {...folders, ...res.added});
    expect(c.unwritten, isEmpty);
    // إعادة النسخ لا تكرر شيئاً
    final again = await applyYearPlan(s, buildYearPlan(s, 2027, from: y));
    expect((again.added.length, again.addedSections.length, again.existing), (0, 0, 8));

    // الفتح من القرص من جديد يطابق
    ArchiveCtx.close();
    final s2 = await ArchiveStore.open(s.root);
    expect(jsonEncode(s2.docs.map((d) => d.toJson()).toList()), jsonEncode(s.docs.map((d) => d.toJson()).toList()));

    File('${out.path}${sep}truth.json').writeAsStringSync(jsonEncode({
      'root': 'الأرشفة والترحيل',
      'own': s.ownUnit,
      'folders': [
        for (final f in s.folders)
          {
            'year': s.yearOf(s.sectionOf(f)).year,
            'section': s.sectionOf(f).name,
            'name': f.name,
            'number': f.number,
            'path': s.folderPath(f).replaceAll(r'\', '/'),
            'docs': [
              for (final d in s.approvedOf(f))
                {'number': westernDigits(d.number), 'date': d.date, 'subject': d.subject, 'unit': d.unit, 'kind': d.kind.name, 'grade': d.grade, 'pages': d.pages.map((p) => p.replaceAll(r'\', '/')).toList(), 'images': [for (final b in pages[d.id]!) base64Encode(b)]},
            ],
          },
      ],
      'gone': [for (final d in s.docs) if (d.isDeleted || d.status != DocStatus.approved) d.subject],
    }));
  });
}
