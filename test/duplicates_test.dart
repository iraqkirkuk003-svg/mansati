import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/image/duplicates.dart';
import 'package:nexa/features/image_tools/duplicates_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'screens_test.dart' show loadFonts;

/// «الصور المكررة» على صور حقيقية: ما يجب أن يُجمع وما يجب ألا يُجمع، والحذف والسلة والاسترجاع بالبايت.
class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.d);
  final String d;
  @override
  Future<String?> getApplicationSupportPath() async => d;
  @override
  Future<String?> getApplicationDocumentsPath() async => d;
  @override
  Future<String?> getTemporaryPath() async => d;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, pics;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('nexa_dup');
    PathProviderPlatform.instance = _Paths('${root.path}/app');
    pics = Directory('${root.path}/صور');
    for (final f in Directory('test/fixtures/photos').listSync(recursive: true).whereType<File>()) {
      final to = File('${pics.path}/${f.path.replaceAll('\\', '/').split('photos/').last}');
      to.parent.createSync(recursive: true);
      f.copySync(to.path);
    }
    File('${pics.path}/.thumbnails/x.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(File('${pics.path}/cat.jpg').readAsBytesSync());
    File('${pics.path}/ملاحظة.txt').writeAsStringSync('ليست صورة');
  });
  tearDown(() => root.delete(recursive: true));

  Set<Set<String>> names(DupResult r, bool exact) => {for (final g in r.groups) if (g.exact == exact) {for (final f in g.files) f.name}};

  testWidgets('يجمع المتطابق والمتشابه فقط، والصفحات المختلفة بنفس الترويسة لا تُجمع', timeout: const Timeout(Duration(minutes: 2)), (t) async {
    await t.runAsync(() async {
      final files = await listImages([pics.path]);
      expect(files.length, 16, reason: 'المخفي والنص لا يدخلان: ${[for (final f in files) f.name]}');
      final r = await findDuplicates(files);
      expect(names(r, true), {
        {'astronaut.jpg', 'IMG-20261231-WA0001.jpg'},
        {'cat.jpg', 'cat - نسخة.jpg', 'قطة.jpg'},
      });
      expect(names(r, false), {
        {'coffee.jpg', 'قهوة.jpg'},
        {'rocket.jpg', 'rocket مضيئة.png'},
      });
      expect(r.unread, 1, reason: 'التالفة تُعد ولا توقف البحث');
      final coffee = r.groups.firstWhere((g) => g.files.any((f) => f.name == 'coffee.jpg'));
      expect(coffee.files.first.name, 'coffee.jpg', reason: 'الأوضح أولاً');
      expect(coffee.files.first.width, 512);
      final only = await findDuplicates(await listImages([pics.path]), similar: false);
      expect(names(only, true).length, 2);
      expect(names(only, false), isEmpty);
      expect(only.groups.first.files.first.width, greaterThan(0));
    });
  });

  testWidgets('2000 صورة: التجميع سريع', timeout: const Timeout(Duration(minutes: 2)), (t) async {
    await t.runAsync(() async {
      final d = Directory('${root.path}/كثيرة')..createSync();
      final src = [for (final n in ['cat', 'coffee', 'camera', 'rocket', 'astronaut']) File('${pics.path}/$n.jpg').readAsBytesSync()];
      for (var i = 0; i < 2000; i++) {
        // نفس الصورة ببايتات مختلفة (بيانات بعد نهاية الصورة)
        File('${d.path}/$i.jpg').writeAsBytesSync([...src[i % 5], ...'$i'.codeUnits]);
      }
      final w = Stopwatch()..start();
      final r = await findDuplicates(await listImages([d.path]));
      debugPrint('2000 صورة: ${w.elapsedMilliseconds} مللي ثانية');
      expect(r.groups.length, 5);
      expect(r.groups.fold(0, (a, g) => a + g.files.length), 2000);
      expect(w.elapsed.inSeconds, lessThan(60));
    });
  });

  testWidgets('الشاشة: التحديد التلقائي للمتطابقة فقط، المقارنة، الحذف إلى السلة، التراجع، والحذف النهائي', timeout: const Timeout(Duration(minutes: 3)), (t) async {
    await t.runAsync(loadFonts);
    t.view
      ..physicalSize = const Size(824, 1830)
      ..devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final shot = GlobalKey();
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await t.pump(const Duration(milliseconds: 120));
      }
      expect(t.takeException(), isNull);
    }

    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 40 && !ok(); i++) {
        await settle();
      }
      expect(ok(), isTrue);
      await settle();
    }

    Future<void> save(String name) async {
      await t.runAsync(() async {
        final im = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        final b = await im.toByteData(format: ui.ImageByteFormat.png);
        File('build/test_out/responsive/dup_$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(b!.buffer.asUint8List());
      });
    }

    final files = (await t.runAsync(() => listImages([pics.path])))!;
    await t.pumpWidget(RepaintBoundary(
      key: shot,
      child: MaterialApp(
        theme: applyGlass(buildTheme(Brightness.dark, gold: true), 0.55, glassColors(dark: true, gold: true)),
        debugShowCheckedModeBanner: false, builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!), home: const DuplicatesScreen()),
    ));
    await settle();
    await save('start');
    final s = t.state<DuplicatesScreenState>(find.byType(DuplicatesScreen));
    s.scan(files);
    for (var i = 0; i < 60 && s.result == null; i++) {
      await settle();
    }
    await settle();
    expect(s.groups.length, 4);
    expect({for (final f in s.selected) f.name}.length, 3, reason: 'الزائد في المتطابقة فقط، والمتشابهة لا تُحدَّد وحدها');
    await save('groups');
    expect(find.textContaining('حذف المحدد (3)'), findsOneWidget);

    // لا يمكن تحديد كل نسخ المجموعة
    final g = s.groups.first, kept = g.files.firstWhere((f) => !s.selected.contains(f));
    s.toggle(g, kept);
    await t.pump();
    expect(s.selected.contains(kept), isFalse);

    // المقارنة بالحجم الكامل
    await t.tap(find.byKey(const Key('dup_open_0_0')));
    await settle();
    await t.tap(find.byKey(const Key('dup_next')));
    await settle();
    await save('view');
    await t.tap(find.byKey(const Key('dup_view_sel')));
    await t.pump();
    expect(s.selected.length, 2);
    await t.tap(find.byKey(const Key('dup_view_sel')));
    await t.tap(find.byKey(const Key('dup_close')));
    await settle();

    // الحذف إلى السلة
    final gone = [for (final f in s.selected) f.path], bytes = [for (final p in gone) File(p).readAsBytesSync()];
    await t.tap(find.byKey(const Key('dup_delete')));
    await settle();
    await save('confirm');
    await t.tap(find.byKey(const Key('dup_delete_ok')));
    await until(() => s.groups.length == 2);
    for (final p in gone) {
      expect(File(p).existsSync(), isFalse, reason: p);
    }
    expect(s.groups.length, 2, reason: 'بقيت المتشابهة');
    expect(find.byKey(const Key('dup_trash')), findsOneWidget);

    // التراجع يرجعها بمكانها وبايتاتها
    await t.tap(find.text('تراجع'));
    await until(() => find.byKey(const Key('dup_trash')).evaluate().isEmpty);
    for (var i = 0; i < gone.length; i++) {
      expect(File(gone[i]).readAsBytesSync(), bytes[i]);
    }
    expect(find.byKey(const Key('dup_trash')), findsNothing);

    // المتشابهة: تحديد الزائد ثم حذف نهائي
    await t.tap(find.byKey(const Key('dup_pick')));
    await settle();
    await t.tap(find.text('الزائد في كل المجموعات'));
    await settle();
    expect({for (final f in s.selected) f.name}, {'قهوة.jpg', 'rocket.jpg'}, reason: 'الأوضح أو الأكبر يبقى');
    final small = [for (final f in s.selected) f.path];
    await t.tap(find.byKey(const Key('dup_delete')));
    await settle();
    await t.tap(find.byKey(const Key('dup_forever')));
    await settle();
    await t.tap(find.byKey(const Key('dup_delete_ok')));
    await until(() => s.groups.isEmpty);
    expect([for (final p in small) File(p).existsSync()], [false, false]);
    expect(File('${pics.path}/coffee.jpg').existsSync(), isTrue);
    expect(find.byKey(const Key('dup_none')), findsOneWidget);
    expect(find.byKey(const Key('dup_trash')), findsNothing, reason: 'النهائي لا يدخل السلة');
  });

  test('السلة: إرجاع باسم جديد إذا وُجد ملف مكانه، والإفراغ بعد المدة', () async {
    final t = DupTrash(Directory('${root.path}/trash'));
    final p = '${pics.path}/cat.jpg', b = File(p).readAsBytesSync();
    await t.put(DupFile(p, b.length, DateTime.now()));
    File(p).writeAsStringSync('ملف جديد مكانه');
    final back = await t.restore((await t.items()).single);
    expect(back, '${pics.path}/cat (2).jpg');
    expect(File(back).readAsBytesSync(), b);
    expect(File(p).readAsStringSync(), 'ملف جديد مكانه');
    expect(await t.items(), isEmpty);
    await t.put(DupFile(back, b.length, DateTime.now()));
    expect(await t.empty(age: const Duration(days: 30)), 0);
    expect(await t.empty(), 1);
    expect(t.dir.listSync().whereType<File>().map((f) => f.path.split('/').last), ['index.json']);
  });
}
