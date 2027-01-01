import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/forms_delete_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// حذف وثيقة برقمها: تنمسح هي بس من كل النماذج (سجل الترحيل، سجل أرقام الكتب، الفهرس) والتسلسل يتعاد،
/// و«تراجع» يرجّعها بمكانها. وتفريغ النماذج (سنة/قسم/اضبارة، والي بالكتابة بس). كل البيانات وهمية.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('forms_del');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  /// كل النص بكل ملفات النماذج بمجلد الأرشيف (xlsx و docx)، بأرقام إنجليزية
  String allFormsText(Directory root) {
    final sb = StringBuffer();
    for (final f in root.listSync(recursive: true).whereType<File>()) {
      final n = f.path.toLowerCase();
      if (n.contains('.nexa_archive') || !(n.endsWith('.xlsx') || n.endsWith('.docx'))) continue;
      final z = ZipDecoder().decodeBytes(f.readAsBytesSync());
      for (final e in z.files) {
        if (e.isFile && e.name.endsWith('.xml')) sb.write(utf8.decode(e.content as List<int>, allowMalformed: true));
      }
    }
    return westernDigits(sb.toString());
  }

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 900}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  test('docsToClear: سنة/قسم/اضبارة، والي بالكتابة بس، والي بالسلة ما تنحسب', () async {
    final root = Directory.systemTemp.createTempSync('scope');
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final a = s.addSection(y.id, 'أ'), b = s.addSection(y.id, 'ب');
    final fa = s.addFolder(a.id, 'ف١', '1/1'), fb = s.addFolder(b.id, 'ف٢', '2/1');
    final page = File('${root.parent.path}/p_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3]);
    final m1 = (await addManualDoc(s, fa, DocKind.incoming, number: '10', date: '2026/12/01', subject: 'س', unit: 'و')).doc;
    final m2 = (await addManualDoc(s, fb, DocKind.incoming, number: '11', date: '2026/12/02', subject: 'س', unit: 'و')).doc;
    final img = await s.addDoc(fa, DocKind.incoming, [page], number: '12', date: '2026/12/03', subject: 'س', unit: 'و');
    expect(docsToClear(s, yearId: y.id).length, 3);
    expect(docsToClear(s, yearId: y.id, sectionId: a.id).toSet(), {m1, img});
    expect(docsToClear(s, yearId: y.id, folderId: fb.id), [m2]);
    expect(docsToClear(s, yearId: y.id, manualOnly: true).toSet(), {m1, m2});
    expect(clearDocs(s, [m1, m2]), {fa, fb});
    expect(docsToClear(s, yearId: y.id), [img], reason: 'الي بالسلة ما تنحسب');
  });

  testWidgets('حذف وثيقة برقمها ← تنمسح من كل النماذج والتسلسل يتعاد ← تراجع يرجعها بمكانها؛ وتفريغ الكل', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    late ArchiveFolder f;
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      s.ownUnit = 'الفوج التجريبي الأول';
      final y = s.addYear(2026);
      f = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
      for (final (n, subj) in [('7001', 'موضوع اول تجريبي'), ('7002', 'موضوع ثاني تجريبي'), ('7003', 'موضوع ثالث تجريبي')]) {
        await addManualDoc(s, f, DocKind.incoming, number: n, date: '2026/12/1${n.substring(3)}', subject: subj, unit: 'اللواء التجريبي');
      }
      await s.save();
      final c = await ArchiveCtx.open(root.path);
      await c.commit(registers: [c.store.folders.single]);
      return c;
    }))!;
    final s = ctx.store;
    f = s.folders.single;
    final root = s.root;
    expect(allFormsText(root), contains('موضوع ثاني تجريبي'));
    expect(s.approvedOf(f).map((d) => d.number), ['7001', '7002', '7003']);

    await t.pumpWidget(MaterialApp(home: FormsDeleteScreen(ctx: ctx, yearId: s.years.single.id)));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('forms_search')), '٧٠٠٢');
    await t.pump();
    final d2 = s.docs.firstWhere((d) => d.number == '7002');
    expect(find.byKey(Key('forms_hit_${d2.id}')), findsOneWidget);
    await t.tap(find.byKey(Key('forms_delete_${d2.id}')));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('ستُحذف من كل النماذج')), findsOneWidget);
    await t.tap(find.byKey(const Key('forms_delete_ok')));
    await until(t, () => find.textContaining('أُزيلت من النماذج').evaluate().isNotEmpty);
    expect(d2.isDeleted, isTrue);
    final after = (await t.runAsync(() async => allFormsText(root)))!;
    expect(after, isNot(contains('موضوع ثاني تجريبي')), reason: 'انمسحت من كل ملفات النماذج');
    expect(after, contains('موضوع اول تجريبي'));
    expect(after, contains('موضوع ثالث تجريبي'));
    expect(s.approvedOf(f).map((d) => d.number), ['7001', '7003']);
    expect(s.seqOf(s.docs.firstWhere((d) => d.number == '7003')), 2, reason: 'التسلسل يتعاد');

    // تراجع: ترجع بنفس مكانها بالتسلسل (مو بالآخر)
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(SnackBarAction, 'تراجع'));
    await until(t, () => !d2.isDeleted && allFormsText(root).contains('موضوع ثاني تجريبي'));
    expect(s.approvedOf(f).map((d) => d.number), ['7001', '7002', '7003']);
    await until(t, () => find.byKey(Key('forms_hit_${d2.id}')).evaluate().isNotEmpty);
    expect(find.byKey(Key('forms_hit_${d2.id}')), findsOneWidget, reason: 'الشاشة تتحدث بعد التراجع');

    // تفريغ السنة كلها
    await t.pump(const Duration(seconds: 9));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('forms_clear')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('forms_clear')));
    await t.pumpAndSettle();
    expect(find.textContaining('إفراغ النماذج: سنة 2026 كلها — 3 وثائق؟'), findsOneWidget);
    await t.tap(find.byKey(const Key('forms_delete_ok')));
    await until(t, () => s.approvedOf(f).isEmpty && !allFormsText(root).contains('موضوع اول تجريبي'));
    final empty = (await t.runAsync(() async => allFormsText(root)))!;
    for (final x in ['موضوع اول تجريبي', 'موضوع ثاني تجريبي', 'موضوع ثالث تجريبي']) {
      expect(empty, isNot(contains(x)));
    }
    expect(s.trashed.length, 3, reason: 'بالسلة (ترجع خلال 30 يوم)');
    // فهرس الأضابير: الاضبارة بعدها باسمها ورقمها (التفريغ يمسح الوثائق بس)
    final idx = (await t.runAsync(() async {
      final sb = StringBuffer();
      for (final f in root.listSync(recursive: true).whereType<File>().where((f) => f.path.contains('فهرس') && !f.path.contains('.nexa_archive'))) {
        for (final e in ZipDecoder().decodeBytes(f.readAsBytesSync()).files) {
          if (e.isFile && e.name.endsWith('.xml')) sb.write(utf8.decode(e.content as List<int>, allowMalformed: true));
        }
      }
      return sb.toString();
    }))!;
    expect(idx, contains('التعاميم'), reason: 'الفهرس بعده بيه الاضبارة');
    expect(s.folders.single.name, 'التعاميم');
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
