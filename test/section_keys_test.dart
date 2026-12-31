import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/section_keys.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/archive/new_folder_fields.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مفتاح القسم (أول رقم من يمين رقم الإضبارة)، والإضبارة والقسم غير الموجودين يُنشآن بكل متطلباتهما. بيانات وهمية.
void main() {
  late ArchiveStore s;
  setUp(() async => s = await ArchiveStore.open(Directory.systemTemp.createTempSync('keys')));

  test('قائمة الأقسام المعروفة من أول يوم: كل رقم إلى قسمه (الأيمن بالورقة أول جزء)', () {
    s.addYear(2027);
    final k = SectionKeys.of(s);
    for (final (n, sec) in [
      ('1/1', 'الإدارة'), ('1/2/1', 'الإدارة'), ('1/2/2', 'الإدارة'), ('2/1', 'الاستخبارات'), ('2/2/1', 'الاستخبارات'), ('3/2', 'الحركات'), //
      ('4/1', 'الميرة'), ('4/3', 'الميرة'), ('5/2', 'التدريب'), ('6/3', 'الاتصالات'), ('7/1', 'القانونية'), ('8/2', 'المالية'), ('١٢/٢', 'الإعلام'),
    ]) {
      expect(k.sectionFor(n), sec, reason: n);
    }
    expect(k.sectionFor('9/1'), isNull, reason: 'مفتاح غير معروف: لا تخمين');
    expect(k.sectionFor('4'), isNull);
  });

  test('يتعلم مفتاح قسم جديد من أضابيره ومرجعه، ومفتاح قسم غيّر رقمه، وما يكتبه المستخدم يغلب', () {
    final y = s.addYear(2026), eng = s.addSection(y.id, 'الهندسة');
    s.addFolder(eng.id, 'الأبنية', '9/1');
    s.addFolder(eng.id, 'الطرق', '9/2');
    setFolderRefs(s, 'الطبابة', [FolderRef('الإجازات المرضية', '11/1'), FolderRef('الأدوية', '11/2')]);
    var k = SectionKeys.of(s);
    expect((k.sectionFor('9/7'), k.sectionFor('11/5')), ('الهندسة', 'الطبابة'));
    // الميرة عنده 14: لا يبقى مفتاحها المعروف 4
    final sup = s.addSection(y.id, 'قسم الميرة');
    s.addFolder(sup.id, 'الأرزاق', '14/1');
    k = SectionKeys.of(s);
    expect((k.sectionFor('14/3'), k.sectionFor('4/3')), ('قسم الميرة', null));
    setSectionKey(s, 'الهندسة', '٢٠');
    k = SectionKeys.of(s);
    expect((k.sectionFor('20/1'), k.keyOf('الهندسة'), k.isOwn('الهندسة')), ('الهندسة', '20', true));
    setSectionKey(s, 'الهندسة', '');
    expect(SectionKeys.of(s).keyOf('الهندسة'), '9', reason: 'رجع إلى التعلم');
  });

  test('أرشيف أرقامه مكتوبة بالعكس (المفتاح آخر رقم): يُعرف من أضابيره', () {
    final y = s.addYear(2026), a = s.addSection(y.id, 'الإدارة'), t = s.addSection(y.id, 'التدريب');
    for (final (i, n) in ['1/2/1', '2/2/1', '2/19/1', '2/21/1'].indexed) {
      s.addFolder(a.id, 'إ$i', n);
    }
    s.addFolder(t.id, 'الدورات', '1/5');
    s.addFolder(t.id, 'التمارين', '2/5');
    final k = SectionKeys.of(s);
    expect(k.fromRight, isFalse);
    expect((k.sectionFor('7/5'), k.sectionFor('3/30/1'), k.sectionFor('2/4')), ('التدريب', 'الإدارة', 'الميرة'));
  });

  test('«1/2» و«2/1» إضبارتان لقسمين: لا تختلطان، و«2/45» المقلوبة هي «45/2»', () {
    final y = s.addYear(2027), intel = s.addSection(y.id, 'الاستخبارات');
    final f21 = s.addFolder(intel.id, 'التقارير', '2/1');
    expect(folderTargetFor(s, y.id, '2/1').folder, f21);
    expect(folderTargetFor(s, y.id, '1/2').folder, isNull);
    final f12 = ensureFolder(s, y.id, '1/2', section: 'الإدارة', name: 'الإجازات');
    expect(folderTargetFor(s, y.id, '١/٢').folder, f12);
    expect(folderTargetFor(s, y.id, '٢/١').folder, f21);
    final f45 = s.addFolder(intel.id, 'العامة', '45/2');
    expect(folderTargetFor(s, y.id, '2/45').folder, f45);
  });

  test('إضبارة ليست في هذه السنة: اسمها وقسمها من مرجع أي قسم، ثم من سنة سابقة', () {
    final old = s.addYear(2026), y = s.addYear(2027);
    s.addFolder(s.addSection(old.id, 'الميرة').id, 'الأرزاق', '4/1');
    setFolderRefs(s, 'المالية', [FolderRef('الرواتب', '8/1')]);
    final a = folderTargetFor(s, y.id, '4/1'), b = folderTargetFor(s, y.id, '8/1');
    expect((a.folder, a.refSection, a.refName), (null, 'الميرة', 'الأرزاق'));
    expect((b.folder, b.refSection, b.refName), (null, 'المالية', 'الرواتب'));
  });

  test('رقم الإضبارة أثناء الكتابة يظهر كما سيُحفظ: أول رقم تكتبه هو الأيمن', () {
    final f = FolderNumberFormatter();
    var v = TextEditingValue.empty;
    for (final c in ['٤', '٤/', '٤\u200F/\u200F١']) {
      v = f.formatEditUpdate(v, TextEditingValue(text: c, selection: TextSelection.collapsed(offset: c.length)));
    }
    expect(plainNumber(v.text), '٤/١');
    expect(v.text, '٤\u200F/\u200F١');
    expect(v.selection.end, v.text.length);
    expect(f.formatEditUpdate(v, const TextEditingValue(text: 'التعاميم')).text, 'التعاميم');
  });

  testWidgets('وثيقة لقسم وإضبارة غير موجودين: القسم من المفتاح، ويُنشآن بنموذج الترحيل والواجهة والسجلات والفهرس والمجلدات', (t) async {
    t.view.physicalSize = const Size(412, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final docs = Directory.systemTemp.createTempSync('keys_ui');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
    addTearDown(ArchiveCtx.close);
    final c = (await t.runAsync(() async {
      final c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل');
      c.store
        ..ownUnit = 'الفوج التجريبي'
        ..addYear(2027);
      await c.commit();
      return c;
    }))!;
    final st = c.store;
    Finder k(String x) => find.byKey(Key(x));
    await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ManualDocScreen(ctx: c, yearId: st.years.single.id, kind: DocKind.outgoing))));
    await t.pump();
    Future<void> save(String number, String ref, {String? section, String? name}) async {
      await t.enterText(k('manual_number'), number);
      await t.enterText(k('manual_date'), '2027/1/2');
      await t.enterText(k('manual_subject'), 'كتاب $number');
      await t.enterText(k('manual_fileref'), ref);
      await t.pump(const Duration(milliseconds: 200));
      if (section != null) await t.enterText(k('manual_section'), section);
      if (name != null) await t.enterText(k('manual_folder_name'), name);
      await t.pump(const Duration(milliseconds: 200));
      final n = st.docs.length;
      await t.tap(k('manual_save'));
      for (var i = 0; i < 200 && (st.docs.length == n || !k('manual_result').evaluate().isNotEmpty || t.widget<FilledButton>(k('manual_save')).onPressed == null); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 60));
      }
      expect(st.docs.length, n + 1);
    }

    await save('10', '٤/١'); // الميرة من المفتاح، بلا اسم
    await save('11', '٩/١', section: 'الهندسة', name: 'الأبنية'); // قسم جديد يكتبه
    await save('12', '٩/٢', name: 'الطرق'); // تعلّم مفتاح الهندسة
    final where = {for (final d in st.docs) d.number: (st.sectionOf(st.folderOf(d)).name, st.folderOf(d).name, numberKey(st.folderOf(d).number))};
    expect(where, {'10': ('الميرة', unnamedFolder, '4/1'), '11': ('الهندسة', 'الأبنية', '9/1'), '12': ('الهندسة', 'الطرق', '9/2')});
    expect(st.docs.every((d) => d.status == DocStatus.approved), isTrue);
    expect(c.unwritten, isEmpty);
    final sep = Platform.pathSeparator;
    for (final f in st.folders) {
      final d = Directory('${st.root.path}$sep${st.folderPath(f)}'), sec = d.parent;
      expect(d.listSync().whereType<File>().length, 2, reason: '${f.number}: نموذج الترحيل والواجهة');
      expect(d.listSync().whereType<Directory>().length, 2, reason: '${f.number}: مجلدا الصادرة والواردة المصورة');
      expect(sec.listSync().whereType<File>().length, 3, reason: 'سجل الصادر وسجل الوارد والفهرس');
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
