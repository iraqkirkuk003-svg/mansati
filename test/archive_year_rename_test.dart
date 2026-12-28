import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// تعديل السنة من الشاشة: مجلدها وكل أقسامها وأضابيرها وصورها تنتقل، الفهرس القديم ينمسح والجديد ينكتب،
/// السجلات تنعاد، وتواريخ الكتب (إذا اختار) الي بالسنة القديمة بس تتبدّل. وسنة موجودة ترفض. بيانات وهمية.
void main() {
  late Directory docs;
  final sep = Platform.pathSeparator;
  setUp(() {
    docs = Directory.systemTemp.createTempSync('year_rename');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => docs.path);
    }
  });
  tearDown(ArchiveCtx.close);

  Future<void> frames(WidgetTester t, [int n = 3]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> until(WidgetTester t, bool Function() ok, String what) async {
    for (var i = 0; i < 900 && !ok(); i++) {
      await frames(t, 1);
    }
    expect(ok(), isTrue, reason: what);
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;

  testWidgets('تعديل سنة ٢٠٢٥ ← ٢٠٢٦ ويه التواريخ', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final root = '${docs.path}$sep${'الأرشفة والترحيل'}';
    SharedPreferences.setMockInitialValues({'archive_root': root});
    final ids = <String, String>{};
    await t.runAsync(() async {
      final c = await ArchiveCtx.open(root);
      final s = c.store;
      final y = s.addYear(2025);
      s.addYear(2027);
      final f = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
      Future<ArchiveDoc> add(String n, String date, int b, {bool ok = true}) async {
        final p = File('${docs.path}$sep$n.jpg')..writeAsBytesSync([b, b, b]);
        final a = File('${docs.path}$sep${n}a.jpg')..writeAsBytesSync([b, 9]);
        final d = await s.addDoc(f, DocKind.outgoing, [p, a], number: n, date: date, subject: 'كتابنا $n', unit: 'و');
        if (ok) s.approve(d);
        return d;
      }

      ids['a'] = (await add('7', '2025/03/04', 1)).id;
      ids['b'] = (await add('8', '2024/12/30', 2)).id; // تاريخه سنة ثانية: ما يتغير
      ids['p'] = (await add('9', '2025/05/06', 3, ok: false)).id; // ينتظر المراجعة
      await c.commit(registers: [f]);
      await writeIndex(s, y);
      ArchiveCtx.close();
    });
    expect(File('$root${sep}2025${sep}فهرس الأضابير 2025.docx').existsSync(), isTrue);
    await t.pumpWidget(const MaterialApp(home: ArchiveScreen()));
    await until(t, () => has(find.byKey(const Key('archive_year_pick'))), 'الأرشيف انفتح');
    // الأحدث تنفتح أول (٢٠٢٧): نختار ٢٠٢٥
    await t.tap(find.byKey(const Key('archive_year_pick')));
    await frames(t, 6);
    await t.tap(find.byKey(const Key('archive_year_item_2025')));
    await until(t, () => has(find.byKey(const Key('archive_year_2025'))), '٢٠٢٥ مختارة');
    // سنة موجودة: ترفض
    await t.tap(find.byKey(const Key('archive_year_pick')));
    await frames(t, 6);
    await t.tap(find.byKey(const Key('archive_year_edit')));
    await until(t, () => has(find.byKey(const Key('archive_year_edit_field'))), 'نافذة التعديل');
    await t.enterText(find.byKey(const Key('archive_year_edit_field')), '2027');
    await t.tap(find.byKey(const Key('archive_year_edit_ok')));
    await until(t, () => has(find.textContaining('سنة 2027 موجودة')), 'سنة موجودة ترفض');
    expect(Directory('$root${sep}2025').existsSync(), isTrue);
    // التعديل الصحيح ويه التواريخ
    ScaffoldMessenger.of(t.element(find.byType(Scaffold).first)).clearSnackBars();
    await t.tap(find.byKey(const Key('archive_year_pick')));
    await frames(t, 6);
    await t.tap(find.byKey(const Key('archive_year_edit')));
    await until(t, () => has(find.byKey(const Key('archive_year_edit_field'))), 'نافذة التعديل ٢');
    await t.enterText(find.byKey(const Key('archive_year_edit_field')), '٢٠٢٦');
    await t.tap(find.byKey(const Key('archive_year_edit_dates')));
    await frames(t, 2);
    await t.tap(find.byKey(const Key('archive_year_edit_ok')));
    await until(t, () => has(find.textContaining('صارت سنة 2025 ← 2026')), 'التعديل خلص');
    expect(find.textContaining('تبدّل 2 تاريخ'), findsOneWidget);
    final s = ArchiveCtx.current!.store;
    expect(s.years.map((y) => y.year).toSet(), {2026, 2027});
    expect(has(find.byKey(const Key('archive_year_2026'))), isTrue);
    await t.runAsync(() async {
      expect(Directory('$root${sep}2025').existsSync(), isFalse, reason: 'مجلد السنة القديم راح');
      expect(File('$root${sep}2026${sep}فهرس الأضابير 2026.docx').existsSync(), isTrue, reason: 'فهرس جديد');
      expect(File('$root${sep}2026${sep}فهرس الأضابير 2025.docx').existsSync(), isFalse, reason: 'الفهرس القديم انمسح');
      final byId = {for (final d in s.docs) d.id: d};
      expect(byId[ids['a']]!.date, '2026/03/04');
      expect(byId[ids['b']]!.date, '2024/12/30', reason: 'تاريخ سنة ثانية ما يتغير');
      expect(byId[ids['p']]!.date, '2026/05/06');
      final want = {'a': [1, 1, 1], 'b': [2, 2, 2], 'p': [3, 3, 3]};
      for (final e in want.entries) {
        final d = byId[ids[e.key]]!;
        expect(d.pages.every((p) => p.startsWith('2026$sep') || p.startsWith('.nexa_archive')), isTrue, reason: '${d.pages}');
        expect(await s.pageBytes(d.pages.first), e.value, reason: 'الأصل ${d.number}');
        expect(await s.pageBytes(d.pages.last), [e.value.first, 9], reason: 'المرفق ${d.number}');
      }
      // السجل بالمكان الجديد وبيه الكتابين المرحّلين والتاريخ الجديد
      final f = s.folders.single;
      final regs = Directory('$root$sep${s.folderPath(f)}').listSync().whereType<File>().where((x) => x.path.endsWith('.xlsx')).toList();
      expect(regs.length, 1);
      final rows = [for (final sh in loadTableFile('r.xlsx', regs.single.readAsBytesSync()).sheets) for (final r in sh.rows) r.join(' | ')]
          .where((r) => r.contains('كتابنا'))
          .toList();
      expect(rows.length, 2);
      // من جديد من القرص
      final again = await ArchiveStore.open(Directory(root));
      expect(again.years.map((y) => y.year).toSet(), {2026, 2027});
      for (final d in again.docs) {
        for (final p in d.pages) {
          expect(await again.pageBytes(p), isNotNull, reason: p);
        }
      }
    });
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
