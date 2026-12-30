import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/app_state.dart';
import 'package:nexa/core/account/avatar.dart';
import 'package:nexa/features/account/profile_screen.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/checker/preview_screen.dart';
import 'package:nexa/features/common/fill_layout.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:nexa/sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FakeAccounts;
import 'screens_test.dart' show loadFonts;

/// كل قسم وكل تبويب بخمس شاشات (هاتف صغير، هاتف، آيباد عمودي وبالعرض، لابتوب): صورة لكل وحدة حتى تنراجع بالعين،
/// وأي محتوى ينكص أو يطلع برة الشاشة (overflow) يفشّل الاختبار ويكول وين بالضبط.
const _sizes = [
  ('phone_tiny', Size(320, 640)), // أصغر هاتف، بأول تشغيل (بلا ملفات) ومع أشرطة النظام
  ('phone_small', Size(360, 740)),
  ('phone', Size(412, 915)),
  ('tablet', Size(820, 1180)), // آيباد / تابلت عمودي
  ('tablet_land', Size(1180, 820)), // آيباد / تابلت بالعرض
  ('laptop', Size(1366, 768)),
];

final _out = Directory('build/test_out/responsive');
final _key = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  final rb = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => rb.toImage(pixelRatio: 1.0));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  _out.createSync(recursive: true);
  File('${_out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>| ]'), '_');

void main() {
  late Directory tmp;

  // بلا فراغات: توزيع البطاقات على الأسطر يبقى ممتلئاً مع أي عدد (إضافة أداة أو قسم جديد)
  test('توزيع البطاقات: كل الأسطر ممتلئة ومتقاربة لأي عدد', () {
    expect(balancedRows(9, 2), [2, 2, 2, 2, 1]);
    expect(balancedRows(7, 4), [4, 3]);
    expect(balancedRows(5, 4), [3, 2]);
    expect(balancedRows(0, 3), isEmpty);
    for (var n = 1; n <= 40; n++) {
      for (var c = 1; c <= 6; c++) {
        final r = balancedRows(n, c);
        expect(r.fold<int>(0, (a, b) => a + b), n);
        expect(r.every((x) => x >= 1 && x <= c), isTrue);
        expect(r.first - r.last <= 1, isTrue, reason: '$n على $c');
      }
    }
  });

  setUpAll(() async {
    await loadFonts();
    tmp = Directory.systemTemp.createTempSync('nexa_resp');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    await FileStore.instance(); // يُفتح هنا بوقت حقيقي قبل اختبارات الشاشات
  });

  Future<void> seedFiles() async {
    // ملفات تجريبية حتى تظهر لوحات «آخر الملفات» كما يراها المستخدم
    final store = await FileStore.instance();
    if (store.files.isNotEmpty) return;
    final empty = Uint8List.fromList([1, 2, 3]);
    for (final n in const [
      'كشف المخازن.xlsx', 'كتاب رسمي.docx', 'تقرير الجرد.pdf', 'صورة الوصل.jpg', 'مقطع الاجتماع.mp4', 'تسجيل المحاضرة.mp3', //
      'جدول المناوبات.xlsx', 'عقد الصيانة.pdf', 'سيرة ذاتية.docx', 'شعار.png',
    ]) {
      await store.add(n, empty);
    }
  }

  for (final (tag, size) in _sizes) {
    testWidgets('كل الأقسام والتبويبات تناسب الشاشة ($tag)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (tag == 'phone_tiny') {
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      } else {
        await tester.runAsync(seedFiles);
      }

      final overflows = <String>[];
      final old = FlutterError.onError;
      var where = '';
      FlutterError.onError = (d) {
        final m = d.exceptionAsString();
        if (m.contains('overflowed') || m.contains('OVERFLOWING')) {
          overflows.add('$where: ${m.split('\n').first}');
        }
      };
      addTearDown(() => FlutterError.onError = old);

      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': ThemeMode.dark.index});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(prefs))));
      await _settle(tester);

      for (var gi = 0; gi < sectionGroups.length; gi++) {
        final g = sectionGroups[gi];
        where = 'الرئيسية ${g.title}';
        final sheet = find.byKey(Key('sheet_$gi'));
        if (sheet.evaluate().isNotEmpty) {
          await tester.tap(sheet.first, warnIfMissed: false);
          await _settle(tester);
        }
        await _shot(tester, '${tag}_home_${gi}_${_safe(g.title)}');
        tester.takeException();

        for (final s in g.sections) {
          for (final tab in s.tabs.isEmpty ? [s.title] : s.tabs) {
            where = '${s.title} / $tab';
            final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
            nav.push(MaterialPageRoute<void>(builder: (_) => pageFor(tab)));
            await _settle(tester);
            await _shot(tester, '${tag}_${_safe(s.title)}_${_safe(tab)}');
            tester.takeException(); // أخطاء الإضافات (مو موجودة بالاختبار) ما تهمنا هنا
            nav.pop();
            await _settle(tester);
            tester.takeException();
          }
        }
      }

      // الأشكال الفاتحة والذهبية لنفس الشاشات (للمراجعة بالعين)
      if (tag == 'phone' || tag == 'laptop') {
        // الشكل الزجاجي بأدنى وأعلى شفافية، ومطفأ
        for (final (name, on, level) in const [('glass0', true, 0.0), ('glass100', true, 1.0), ('noglass', false, 0.5)]) {
          final st = AppScope.read(tester.element(find.byType(HomeScreen)));
          await st.setGlass(on);
          await st.setGlassLevel(level);
          await _settle(tester);
          await tester.tap(find.byKey(const Key('sheet_0')).first, warnIfMissed: false);
          await _settle(tester);
          await _shot(tester, '${tag}_x${name}_home');
          await st.setGlass(true);
          await st.setGlassLevel(0.55);
          await _settle(tester);
        }
        {
          final st = AppScope.read(tester.element(find.byType(HomeScreen)));
          final be = FakeAccounts();
          await tester.runAsync(() async {
            st.initAccounts(backend: be);
            final a = await st.accounts!.register('saad@example.com', 'pass12345', name: 'سعد حسن');
            final im = img.Image(width: 128, height: 128)..clear(img.ColorRgb8(70, 130, 180));
            img.fillCircle(im, x: 64, y: 50, radius: 24, color: img.ColorRgb8(245, 222, 200));
            img.fillCircle(im, x: 64, y: 128, radius: 46, color: img.ColorRgb8(240, 240, 250));
            await AvatarStore.save(a.uid, img.encodeJpg(im));
          });
          st.accountChanged();
          await _settle(tester);
          final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
          nav.push(MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));
          await _settle(tester);
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
          await _settle(tester);
          await _shot(tester, '${tag}_xprofile');
          await tester.runAsync(() => st.accounts!.signOut(st.accounts!.active!.uid));
          st.applyAccount();
          st.accountChanged();
          await _settle(tester);
          await _shot(tester, '${tag}_xprofile_guest');
          nav.pop();
          await _settle(tester);
          nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
          await _settle(tester);
          await tester.scrollUntilVisible(find.byKey(const Key('glass_level')), 200, scrollable: find.byType(Scrollable).last, maxScrolls: 60);
          await _settle(tester);
          final before = tester.widget<Text>(find.byKey(const Key('glass_value'))).data;
          await tester.drag(find.byKey(const Key('glass_level')), const Offset(-90, 0));
          await _settle(tester);
          expect(tester.widget<Text>(find.byKey(const Key('glass_value'))).data, isNot(before), reason: 'السحب يغيّر الدرجة مباشرة');
          await _shot(tester, '${tag}_xsettings');
          nav.pop();
          await AppScope.read(tester.element(find.byType(HomeScreen, skipOffstage: false))).setGlassLevel(0.55);
          await _settle(tester);
          tester.takeException();
        }
        for (final name in const ['light', 'gold', 'goldLight', 'khaki']) {
          final st = AppScope.read(tester.element(find.byType(HomeScreen)));
          await st.setAppearance(name);
          await _settle(tester);
          await tester.tap(find.byKey(const Key('sheet_0')).first, warnIfMissed: false);
          await _settle(tester);
          await _shot(tester, '${tag}_${name}_home');
          final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
          nav.push(MaterialPageRoute<void>(builder: (_) => pageFor('وورد')));
          await _settle(tester);
          await _shot(tester, '${tag}_${name}_word');
          nav.pop();
          await _settle(tester);
          tester.takeException();
        }
      }

      // المدقق: النتائج والمعاينة (إكسل ووورد)
      final ref = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync());
      final target = loadTableFile('target.xlsx', File('test/fixtures/target.xlsx').readAsBytesSync());
      final rep = runCheck([ref], [target]);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      where = 'نتائج التدقيق';
      nav.push(MaterialPageRoute<void>(builder: (_) => CheckResultsScreen(report: rep, refs: [ref])));
      await _settle(tester);
      await _shot(tester, '${tag}_checker_results');
      tester.takeException();
      nav.pop();
      await _settle(tester);
      final excluded = <String>{}, forced = <String>{};
      Set<String> applied() => {for (final (s, r, d) in selectCorrections(rep, excluded: excluded, forced: forced)) cellId(s, r, d)};
      where = 'معاينة الملف';
      nav.push(MaterialPageRoute<void>(
        builder: (_) => CheckPreviewScreen(
          report: rep,
          applied: applied,
          excluded: excluded,
          forced: forced,
          onChanged: () {},
          onApply: () async {},
        ),
      ));
      await _settle(tester);
      await _shot(tester, '${tag}_checker_preview');
      final diffs = find.byKey(const Key('preview_filter_diffs'));
      if (diffs.evaluate().isNotEmpty) {
        await tester.tap(diffs, warnIfMissed: false);
        await _settle(tester);
        await _shot(tester, '${tag}_checker_preview_diffs');
      }
      tester.takeException();
      nav.pop();
      await _settle(tester);

      FlutterError.onError = old;
      expect(overflows, isEmpty, reason: 'محتوى ينكص على شاشة $tag:\n${overflows.toSet().join('\n')}');
    });
  }
}
