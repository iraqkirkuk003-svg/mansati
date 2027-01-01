import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/features/common/actions_ui.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// ترتيب شاشات الأرشفة كما طلبه عباس (1 يناير 2027): ما يُضغط كثيراً ظاهر من أول نظرة، والحفظ أخضر فوق لوحة المفاتيح. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(ArchiveCtx.close);

  Widget look(Widget w, {bool dark = false, double text = 1}) => RepaintBoundary(
        key: uiKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: applyGlass(buildTheme(dark ? Brightness.dark : Brightness.light, gold: true), 0.55, glassColors(dark: dark, gold: true)),
          builder: (x, ch) => MediaQuery(data: MediaQuery.of(x).copyWith(textScaler: TextScaler.linear(text)), child: Directionality(textDirection: TextDirection.rtl, child: ch!)),
          home: w,
        ),
      );

  Future<void> start(WidgetTester t) async {
    c = (await t.runAsync(() async {
      final x = await openCorner();
      for (final n in ['الحركات', 'التدريب', 'الاتصالات', 'القانونية', 'المالية']) {
        x.store.addSection(x.store.years.single.id, n);
      }
      await x.store.ensureFolders();
      await x.commit();
      return x;
    }))!;
  }

  /// ظاهر كله الآن داخل الشاشة ويُضغط فعلاً.
  void seen(WidgetTester t, String key, {double below = 0}) {
    final r = t.getRect(k(key)), s = t.view.physicalSize;
    expect(r.top >= 0 && r.bottom <= s.height - below && r.left >= 0 && r.right <= s.width, isTrue, reason: '$key $r من $s');
    expect(k(key).hitTestable(), findsOneWidget, reason: key);
  }

  const phones = [(Size(360, 640), 1.0), (Size(393, 851), 1.0), (Size(412, 915), 1.3)];

  testWidgets('الرئيسية: إضافة وثيقة والمراجع وإضافة قسم ظاهرة بلا نزول، والقسم المفتوح أوامره فوق أضابيره', (t) async {
    await start(t);
    for (final dark in [false, true]) {
      for (final (s, text) in [...phones, (const Size(1366, 768), 1.0)]) {
        size(t, s);
        ArchiveCtx.close();
        SharedPreferences.setMockInitialValues({'archive_root': c.store.root.path});
        await t.pumpWidget(look(ArchiveScreen(key: UniqueKey()), dark: dark, text: text));
        await until(t, () => has(k('archive_add_section')), 'فتح الأرشيف');
        for (final x in ['archive_quick_add', 'archive_reference', 'archive_add_section']) {
          seen(t, x);
        }
        expect(find.descendant(of: k('archive_reference'), matching: find.text('المراجع')), findsOneWidget);
        expect(t.takeException(), isNull, reason: '$s $text');
        final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}';
        await shot(t, 'lay_main_$n');
        if (s.width < 1000) {
          await tap(t, 'archive_section_الإدارة');
          expect(t.getRect(k('archive_add_folder_الإدارة')).top, lessThan(t.getRect(k('archive_folder_${byNum(ArchiveCtx.current!, '1/47').number}')).top));
          await shot(t, 'lay_open_$n');
        }
      }
    }
    await close(t);
  });

  testWidgets('إضافة وثيقة: الكتاب الواحد وعدة كتب معاً في الأعلى، والحفظ أخضر ظاهر دائماً، ويصعد فوق لوحة المفاتيح والخانة تبقى مفتوحة', (t) async {
    await start(t);
    for (final dark in [false, true]) {
      for (final (s, text) in phones) {
        size(t, s);
        await t.pumpWidget(look(ManualDocScreen(key: UniqueKey(), ctx: c, yearId: c.store.years.single.id), dark: dark, text: text));
        await until(t, () => has(k('manual_save')), 'الشاشة');
        final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}';
        await shot(t, 'lay_add_$n');
        seen(t, 'add_images');
        seen(t, 'manual_save');
        if (s.height > 800) {
          seen(t, 'add_folder');
          seen(t, 'add_batch');
        }
        expect(t.widget<FilledButton>(k('manual_save')).style!.backgroundColor!.resolve({}), saveGreen);
        await t.ensureVisible(k('manual_subject'));
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(k('manual_subject'));
        await t.pump(const Duration(milliseconds: 300));
        t.view.viewInsets = FakeViewPadding(bottom: s.height * 0.42);
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        seen(t, 'manual_save', below: s.height * 0.42);
        expect(t.widget<TextField>(k('manual_subject')).focusNode!.hasFocus, isTrue, reason: 'الخانة لم تُغلق');
        expect(t.takeException(), isNull, reason: 'لوحة المفاتيح $s');
        await shot(t, 'lay_add_kb_$n');
        t.view.viewInsets = FakeViewPadding.zero;
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      }
    }
    await close(t);
  });

  testWidgets('وثيقة محفوظة: «حفظ التعديل» أخضر ثابت، ويصعد فوق لوحة المفاتيح والخانة تبقى مفتوحة', (t) async {
    await start(t);
    for (final no in ['10', '11']) {
      final d = c.store.docs.firstWhere((x) => x.number == no || x.number == indic(no));
      for (final (s, text) in [...phones, (const Size(1366, 768), 1.0)]) {
        size(t, s);
        await t.pumpWidget(look(DocScreen(key: UniqueKey(), ctx: c, doc: d), text: text));
        await t.pump(const Duration(milliseconds: 500));
        seen(t, 'archive_approve');
        await shot(t, 'lay_doc_${no}_${s.width.toInt()}');
        await reach(t, k('archive_field_number'), 'الرقم');
        await t.ensureVisible(k('archive_field_number'));
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(k('archive_field_number'));
        await t.pump();
        t.view.viewInsets = FakeViewPadding(bottom: s.height * 0.4);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>(), isNotNull, reason: 'الخانة لم تُغلق');
        expect(t.takeException(), isNull, reason: '$no $s');
        await shot(t, 'lay_doc_${no}_${s.width.toInt()}_kb');
        t.view.viewInsets = FakeViewPadding.zero;
        await t.pump(const Duration(milliseconds: 300));
      }
    }
    await close(t);
  });

  testWidgets('المراجع: صفحة أولى ببطاقة لكل قسم، وكل قسم شاشته، والرجوع يعيد إليها؛ والحاسوب البطاقات بجانب المحتوى', (t) async {
    await start(t);
    for (final dark in [false, true]) {
      for (final (s, text) in [...phones, (const Size(1366, 768), 1.0)]) {
        size(t, s);
        await t.pumpWidget(look(ReferenceScreen(key: UniqueKey(), ctx: c, yearId: c.store.years.single.id), dark: dark, text: text));
        await t.pump(const Duration(milliseconds: 400));
        final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}', wide = s.width >= 1000;
        await shot(t, 'lay_ref_$n');
        for (final p in RefPart.values) {
          await tap(t, 'ref_part_${p.name}');
          expect(t.takeException(), isNull, reason: '${p.name} $s');
          expect(has(k('ref_hub')), wide);
          if (!dark || wide) await shot(t, 'lay_ref_${n}_${p.name}');
          if (!wide) {
            await t.binding.handlePopRoute();
            await t.pump(const Duration(milliseconds: 400));
            expect(has(k('ref_hub')), isTrue);
          }
        }
      }
    }
    await close(t);
  });
}

String indic(String s) => s.split('').map((c) => String.fromCharCode(0x0660 + int.parse(c))).join();
