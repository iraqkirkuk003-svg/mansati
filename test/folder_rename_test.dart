import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_rename_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// تعديل اسم ورقم الاضبارة بكل مكان: رقمها بوثائقها، سجل الترحيل، سجل أرقام الكتب، الفهرس، والمرجع.
/// والرقم المستخدم لاضبارة ثانية يرفض بدون ما يغيّر شي. بيانات وهمية.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('rename');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  String formsText(Directory root) {
    final sb = StringBuffer();
    for (final f in root.listSync(recursive: true).whereType<File>()) {
      final n = f.path.toLowerCase();
      if (n.contains('.nexa_archive') || !(n.endsWith('.xlsx') || n.endsWith('.docx'))) continue;
      sb.write('\n#${f.uri.pathSegments.last}\n');
      for (final e in ZipDecoder().decodeBytes(f.readAsBytesSync()).files) {
        if (e.isFile && e.name.endsWith('.xml')) sb.write(utf8.decode(e.content as List<int>, allowMalformed: true));
      }
    }
    // الأرقام إنجليزية وعلامات الاتجاه تنشال (المسافات تبقى)
    return westernDigits(sb.toString().replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), ''));
  }

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 900}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  test('رقم الاضبارة بكل وثائقها يتبدّل ويا الرقم الجديد، والمرجع هم', () async {
    final root = Directory.systemTemp.createTempSync('rn_core');
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الإدارة');
    final f = s.addFolder(sec.id, 'التعاميم', '45/2');
    setFolderRefs(s, 'الإدارة', [FolderRef('التعاميم', '45/2'), FolderRef('الإجازات', '45/3')]);
    final a = (await addManualDoc(s, f, DocKind.incoming, number: '1', date: '2026/12/01', subject: 'س', unit: 'و')).doc;
    final b = await s.addDoc(f, DocKind.incoming, const [], number: '2', fileRef: '', date: '2026/12/02', subject: 'س', unit: 'و');
    final other = await s.addDoc(f, DocKind.incoming, const [], number: '3', fileRef: '99/1', date: '2026/12/03', subject: 'س', unit: 'و');
    await s.renameFolder(f, 'التعاميم والأوامر', '٤٦/١');
    expect(renameFolderRef(s, 'الإدارة', '45/2', f.name, f.number), isTrue);
    expect([a.fileRef, b.fileRef].map((x) => westernDigits(x)), ['46/1', '46/1']);
    expect(other.fileRef, '99/1', reason: 'رقم اضبارة ثانية مكتوب بالكتاب ما يتغير');
    expect([for (final r in folderRefsFor(s, 'الإدارة')) (r.name, westernDigits(r.number))], [('التعاميم والأوامر', '46/1'), ('الإجازات', '45/3')]);
    expect(applyFolderRefs(s, sec).added, hasLength(1), reason: 'بس الإجازات (القديمة ما ترجع)');
  });

  testWidgets('من النافذة: يتعدّل بكل النماذج، والرقم المستخدم يرفض', (t) async {
    t.view.physicalSize = const Size(412, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      final y = s.addYear(2026);
      final sec = s.addSection(y.id, 'الإدارة');
      final f = s.addFolder(sec.id, 'التعاميم', '45/2');
      s.addFolder(sec.id, 'الإجازات', '45/3');
      await addManualDoc(s, f, DocKind.incoming, number: '8001', date: '2026/12/05', subject: 'موضوع تجريبي', unit: 'اللواء التجريبي');
      await s.save();
      final c = await ArchiveCtx.open(root.path);
      await c.commit(registers: c.store.folders);
      return c;
    }))!;
    final s = ctx.store;
    final f = s.folders.firstWhere((x) => x.name == 'التعاميم');
    final before = (await t.runAsync(() async => formsText(s.root)))!;
    expect(before, contains('التعاميم'));

    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: Center(child: FilledButton(key: const Key('go'), onPressed: () => renameFolderEverywhere(c, ctx, f), child: const Text('تعديل'))),
        ),
      ),
    ));
    // رقم مستخدم: يرفض وما يتغير شي
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    expect(find.textContaining('ورقم الإضبارة في وثيقة واحدة'), findsOneWidget);
    await t.enterText(find.byKey(const Key('rename_number')), '45/3');
    await t.tap(find.byKey(const Key('rename_ok')));
    await t.pumpAndSettle();
    expect(find.textContaining('مستخدم لـ «الإجازات»'), findsOneWidget);
    expect((f.name, f.number), ('التعاميم', '45/2'));

    // تعديل صحيح
    await t.pump(const Duration(seconds: 5));
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('rename_name')), 'التعاميم والأوامر');
    await t.enterText(find.byKey(const Key('rename_number')), '47/1');
    await t.tap(find.byKey(const Key('rename_ok')));
    await until(t, () => find.textContaining('عُدّلت:').evaluate().isNotEmpty);
    expect(find.textContaining('عُدّلت:'), findsOneWidget);
    expect((f.name, westernDigits(f.number)), ('التعاميم والأوامر', '47/1'));
    expect(westernDigits(s.docs.single.fileRef), '47/1');
    final after = (await t.runAsync(() async => formsText(s.root)))!;
    expect(after, contains('التعاميم والأوامر'), reason: 'الاسم الجديد بالنماذج والفهرس');
    expect(after, contains('47'), reason: 'الرقم الجديد');
    expect(RegExp(r'#[^\n]*45-2').hasMatch(after), isFalse, reason: 'سجل الاسم القديم انشال');
    expect(after.contains('التعاميم<') || RegExp(r'>التعاميم<').hasMatch(after), isFalse, reason: 'الاسم القديم ما بقى لحاله بأي نموذج');
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
