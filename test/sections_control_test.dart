import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/license/backend.dart';
import 'package:nexa/core/license/license.dart';
import 'package:nexa/core/license/section_rule.dart';
import 'package:nexa/features/common/tools_page.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/screens/developer_panel.dart';
import 'package:nexa/screens/device_sections_screen.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:nexa/sections.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_license.dart';
import 'helpers/archive_ui.dart';
import 'screens_test.dart' show loadFonts;

/// المطور يفتح أقسام نيكسا ويغلقها لكل جهاز وحده (عباس، 1 يناير 2027). بيانات وخادم وهمية.
void main() {
  setUpAll(loadFonts);
  DeviceInfo info(String n) => DeviceInfo(name: n, platform: n.contains('حاسبة') ? 'windows' : 'android', model: 'نموذج', version: '0.3.109');

  Future<(FakeBackend, License)> server() async {
    final be = FakeBackend();
    final admin = License(be, MapStore(), info('جهاز المطور'));
    expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
    await admin.setPassword('كلمة الاختبار 1', hasher: (p) => 'h:$p');
    return (be, admin);
  }

  Future<License> device(FakeBackend be, String name, {MapStore? store, DateTime Function()? now}) async {
    final l = License(be, store ?? MapStore(), info(name), now: now);
    expect(await l.activate('كلمة الاختبار 1', verify: (p, h) async => h == 'h:$p'), isNull);
    return l;
  }

  test('أسماء الأقسام الثابتة فريدة، والقاعدة تُكتب وتُقرأ كما هي', () {
    expect(allSectionIds.toSet().length, allSectionIds.length);
    expect(allSectionIds, contains('archive'));
    for (final r in [const SectionRule.all(), SectionRule.only(['archive']), SectionRule.without(['archive', 'word'])]) {
      final b = SectionRule.parse(r.encode());
      for (final i in [...allSectionIds, 'قسم جديد']) {
        expect(b.shows(i), r.shows(i), reason: '${r.encode()} $i');
      }
    }
    for (final bad in [null, '', '-', '=', 'null', 'archive', '= , ']) {
      expect(SectionRule.parse(bad).isAll, isTrue, reason: '$bad');
    }
    // جهاز لقسم أو قسمين: لا يظهر عليه قسم يُضاف لاحقاً، وجهاز أُغلق منه قسم يظهر عليه الجديد
    expect(SectionRule.pick(allSectionIds, {'archive'}).shows('جديد'), isFalse);
    expect(SectionRule.pick(allSectionIds, {...allSectionIds}..remove('archive')).shows('جديد'), isTrue);
    for (var n = 1; n <= allSectionIds.length; n++) {
      final open = allSectionIds.take(n).toSet(), r = SectionRule.pick(allSectionIds, open);
      expect({for (final i in allSectionIds) if (r.shows(i)) i}, open);
    }
    for (final t in toolNeeds.values) {
      expect(allSectionIds, contains(t));
    }
  });

  test('كل جهاز وحده، ويعمل بلا إنترنت، والجهاز لا يقدر على تغييرها', () async {
    final (be, admin) = await server();
    final sa = MapStore();
    final a = await device(be, 'هاتف أ', store: sa), b = await device(be, 'هاتف ب'), d = await device(be, 'هاتف ج');
    await admin.setSections(a.deviceId!, SectionRule.only(['archive']));
    await admin.setSections(b.deviceId!, SectionRule.without(['archive']));
    for (final x in [a, b, d]) {
      expect(await x.check(), LicenseStatus.active);
    }
    expect([for (final x in [a, b, d]) x.sections.shows('archive')], [true, false, true]);
    expect([for (final x in [a, b, d]) x.sections.shows('word')], [false, true, true]);
    // فتح جديد بلا إنترنت: الأقسام نفسها من أول لحظة
    be.offline = true;
    final again = License(be, sa, info('هاتف أ'));
    expect(again.sections.shows('word'), isFalse);
    expect(await again.check(), LicenseStatus.active);
    expect(again.sections.shows('word'), isFalse);
    be.offline = false;
    // الجهاز نفسه يُرفض من الخادم
    final s = await be.refresh(sa.getString(License.kRefresh)!);
    await expectLater(be.update('devices/${a.deviceId}', {'sections': ''}, s.idToken), throwsA(isA<DeniedError>()));
    await expectLater(a.setSections(a.deviceId!, const SectionRule.all()), throwsA(isA<DeniedError>()));
    await expectLater(a.setNewDeviceSections(const SectionRule.all()), throwsA(isA<DeniedError>()));
    // تعديل ملف الإعدادات باليد: لا يُفتح شيء حتى يتأكد من الخادم، ثم يعود ما حدده المطور
    await sa.setString(License.kSections, '-word');
    expect(a.cached, LicenseStatus.needsInternet);
    expect(await a.check(), LicenseStatus.active);
    expect(a.sections.encode(), '=archive');
    // تسجيل الخروج ثم الدخول بالكلمة، وإيقاف ثم سماح: لا يعيد الأقسام المغلقة
    await admin.logoutDevice(a.deviceId!);
    expect(await a.check(), LicenseStatus.needsPassword);
    expect(await a.activate('كلمة الاختبار 1', verify: (p, h) async => true), isNull);
    expect(a.sections.encode(), '=archive');
    await admin.setBlocked(a.deviceId!, true);
    await a.check();
    await admin.setBlocked(a.deviceId!, false);
    expect(await a.check(), LicenseStatus.active);
    expect(a.sections.encode(), '=archive');
    // إعادة الكل
    await admin.setSections(a.deviceId!, const SectionRule.all());
    await a.check();
    expect(a.sections.isAll, isTrue);
  });

  test('الأجهزة الجديدة تبدأ بما حدده المطور، والموجودة وكلمة السر لا تتأثر', () async {
    final (be, admin) = await server();
    final old = await device(be, 'قديم');
    await admin.setNewDeviceSections(SectionRule.without(['archive']));
    expect((await admin.newDeviceSections()).shows('archive'), isFalse);
    final n = await device(be, 'جديد');
    expect(n.sections.shows('archive'), isFalse);
    await old.check();
    expect(old.sections.isAll, isTrue);
    await admin.setPassword('كلمة الاختبار 2', hasher: (p) => 'h:$p');
    expect((await admin.newDeviceSections()).shows('archive'), isFalse, reason: 'تغيير الكلمة لا يمسح الاختيار');
    await n.check();
    expect(n.sections.shows('archive'), isFalse);
  });

  // ───── الشاشات ─────
  Widget look(AppState st, Widget home, {bool dark = false}) => RepaintBoundary(
        key: uiKey,
        child: AppScope(
          state: st,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: applyGlass(buildTheme(dark ? Brightness.dark : Brightness.light, gold: true), 0.55, glassColors(dark: dark, gold: true)),
            builder: (x, ch) => Directionality(textDirection: TextDirection.rtl, child: ch!),
            home: home,
          ),
        ),
      );

  Future<AppState> state(WidgetTester t, FakeBackend be) async {
    SharedPreferences.setMockInitialValues({});
    final st = AppState(await SharedPreferences.getInstance())..initLicense(info('هاتف أ'), backend: be);
    expect(await t.runAsync(() => st.license!.activate('كلمة الاختبار 1', verify: (p, h) async => true)), isNull);
    return st;
  }

  testWidgets('الرئيسية: الأرشفة فقط، وبلا أرشفة، وقسم واحد من مجموعة، ويتغيّر والبرنامج مفتوح', (t) async {
    final (be, admin) = (await t.runAsync(server))!;
    final st = await state(t, be);
    Future<void> set(SectionRule r) async {
      await t.runAsync(() async {
        await admin.setSections(st.license!.deviceId!, r);
        await st.recheckLicense(force: true);
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    for (final dark in [true, false]) {
      for (final s in const [Size(360, 640), Size(412, 915), Size(900, 1200), Size(1366, 768)]) {
        size(t, s);
        final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}';
        await set(const SectionRule.all());
        await t.pumpWidget(look(st, HomeScreen(key: UniqueKey()), dark: dark));
        await t.pump(const Duration(milliseconds: 300));
        for (var i = 0; i < 4; i++) {
          expect(has(k('sheet_$i')), isTrue, reason: n);
        }
        await set(SectionRule.only(['archive']));
        expect([for (var i = 0; i < 4; i++) has(k('sheet_$i'))], [false, false, false, true], reason: n);
        expect(find.text('الأرشفة والترحيل').hitTestable(), findsOneWidget, reason: n);
        expect(has(k('hero_search')), isFalse);
        expect(find.text('البحث'), findsNothing);
        expect(find.text('البحث في الملفات'), findsNothing);
        expect(t.takeException(), isNull, reason: n);
        await shot(t, 'sec_only_$n');
        await set(SectionRule.without(['archive']));
        expect([for (var i = 0; i < 4; i++) has(k('sheet_$i'))], [true, true, true, false], reason: n);
        expect(t.takeException(), isNull, reason: n);
        await shot(t, 'sec_without_$n');
        await set(SectionRule.only(['word', 'archive', 'video']));
        await t.tap(k('sheet_0'));
        await t.pumpAndSettle();
        expect(find.text('وورد').hitTestable(), findsOneWidget, reason: n);
        for (final x in ['إكسل', 'ملفاتي', 'التحويل']) {
          expect(find.text(x), findsNothing, reason: '$n $x');
        }
        expect(t.takeException(), isNull, reason: n);
        await t.tap(k('sheet_1'));
        await t.pumpAndSettle();
        expect(find.text('الفيديو').hitTestable(), findsOneWidget, reason: n);
        expect(t.takeException(), isNull, reason: n);
      }
    }
  });

  testWidgets('قسم مفتوح على الشاشة يُغلق: يختفي محتواه، ويعود كما كان عند فتحه', (t) async {
    final (be, admin) = (await t.runAsync(server))!;
    final st = await state(t, be);
    size(t, const Size(412, 915));
    await t.pumpWidget(look(st, const SectionGate(id: 'word', child: Scaffold(body: TextField(key: Key('work'))))));
    await t.enterText(k('work'), 'عمل جارٍ');
    Future<void> set(SectionRule r) async {
      await t.runAsync(() async {
        await admin.setSections(st.license!.deviceId!, r);
        await st.recheckLicense(force: true);
      });
      await t.pump();
    }

    await set(SectionRule.only(['archive']));
    expect(has(k('section_closed')), isTrue);
    expect(k('work').hitTestable(), findsNothing);
    await shot(t, 'sec_closed');
    await set(const SectionRule.all());
    expect(has(k('section_closed')), isFalse);
    expect(find.text('عمل جارٍ').hitTestable(), findsOneWidget);
  });

  testWidgets('أدوات تفتح قسماً مغلقاً لا تظهر داخل الأقسام الأخرى', (t) async {
    final (be, admin) = (await t.runAsync(server))!;
    final st = await state(t, be);
    size(t, const Size(1366, 768));
    await t.runAsync(() async {
      await admin.setSections(st.license!.deviceId!, SectionRule.without(['convert', 'ai']));
      await st.recheckLicense(force: true);
    });
    for (final (page, gone, stays) in [
      ('أدوات PDF', ['pdftool_to_pdf', 'pdftool_translate'], 'pdftool_images'),
      ('وورد', ['wordtool_convert', 'wordtool_translate'], 'wordtool_blank'),
      ('إكسل', ['exceltool_convert', 'exceltool_images'], 'exceltool_blank'),
      ('بوربوينت', ['pptxtool_convert', 'pptxtool_translate'], 'pptxtool_merge'),
      ('أدوات الصور', ['imgtool_pdf', 'imgtool_ocr'], 'imgtool_convert'),
    ]) {
      await t.pumpWidget(look(st, KeyedSubtree(key: UniqueKey(), child: pageFor(page))));
      await t.pump(const Duration(milliseconds: 300));
      expect(has(k(stays)), isTrue, reason: page);
      for (final g in gone) {
        expect(has(k(g)), isFalse, reason: '$page $g');
      }
      expect(t.takeException(), isNull, reason: page);
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('لوحة المطور: يختار جهازاً ويحدد أقسامه ويحفظ، والباقي لا يتغيّر', (t) async {
    final (be, _) = (await t.runAsync(server))!;
    SharedPreferences.setMockInitialValues({});
    final st = AppState(await SharedPreferences.getInstance())..initLicense(info('جهاز المطور'), backend: be);
    late License a, b;
    await t.runAsync(() async {
      expect(await st.license!.adminLogin('dev@example.com', 'سر المطور'), isNull);
      a = await device(be, 'هاتف أ');
      b = await device(be, 'حاسبة ب');
    });
    for (final (dark, s) in const [(true, Size(360, 740)), (false, Size(412, 915)), (true, Size(1366, 768)), (false, Size(1366, 768))]) {
      final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}';
      size(t, s);
      await t.pumpWidget(look(st, DeveloperPanel(key: UniqueKey()), dark: dark));
      Future<void> tapRow(String key) async {
        await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty && find.byType(Card).evaluate().length > 1, 'الأجهزة');
        if (!has(k(key))) await t.scrollUntilVisible(k(key), 120, scrollable: find.byType(Scrollable).first);
        await t.ensureVisible(k(key));
        await t.pumpAndSettle();
        await t.tap(k(key));
        await t.pumpAndSettle();
      }

      await tapRow('dev_sections_${a.deviceId}');
      expect(find.byType(DeviceSectionsScreen), findsOneWidget);
      await shot(t, 'sec_pick_$n');
      for (final x in ['sections_all', 'sections_only_archive', 'sections_no_archive', 'sections_save']) {
        expect(k(x).hitTestable(), findsOneWidget, reason: '$n $x');
      }
      await t.tap(k('sections_only_archive'));
      await t.pumpAndSettle();
      expect(find.textContaining('الأرشفة فقط'), findsWidgets);
      // لا قسم مفتوح: لا يُحفظ
      await t.ensureVisible(k('section_archive'));
      await t.pumpAndSettle();
      await t.tap(k('section_archive'));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(k('sections_save')).onPressed, isNull);
      await t.tap(k('section_archive'));
      await t.pumpAndSettle();
      await t.tap(k('sections_save'));
      await t.pumpAndSettle();
      await until(t, () => be.docs['devices/${a.deviceId}']!['sections'] == '=archive', 'الحفظ');
      expect(be.docs['devices/${b.deviceId}']!['sections'], isNull);
      await until(t, () => find.textContaining('الأرشفة فقط').evaluate().isNotEmpty, 'ظهورها في القائمة');
      expect(t.takeException(), isNull, reason: n);
      await shot(t, 'sec_panel_$n');
      await t.runAsync(() => st.license!.setSections(a.deviceId!, const SectionRule.all()));
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    }
  });
}
