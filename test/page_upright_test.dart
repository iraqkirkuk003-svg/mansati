import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_diff.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_undo.dart';
import 'package:nexa/core/archive/page_upright.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/common/keyboard_gap.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'screens_test.dart' show loadFonts;

/// كتاب الكاميرا المقلوب يُعدَّل وحده، والتدوير باليد في كل مكان، ومكان لوحة المفاتيح الفارغ (عباس، 2 يناير 2027).
/// الكتب تجريبية.
void main() {
  setUpAll(loadFonts);
  const letters = ['ai_letter_incoming', 'ai_letter_incoming_hard', 'ai_letter_margin', 'ai_letter_outgoing', 'ai_letter_outgoing_hard', 'ocr_grades_scan'];
  Uint8List turned(String name, int q) {
    final im = img.decodeJpg(File('test/fixtures/$name.jpg').readAsBytesSync())!;
    return img.encodeJpg(q == 0 ? im : img.copyRotate(im, angle: 90 * q), quality: 88);
  }

  /// أين الترويسة؟ أعلى الصورة مثل الأصل (مقارنة مصغّرة).
  double diff(Uint8List a, Uint8List b) {
    img.Image s(Uint8List x) => img.grayscale(img.copyResize(img.decodeImage(x)!, width: 60, height: 84, interpolation: img.Interpolation.average));
    final p = s(a), q = s(b);
    var t = 0.0;
    for (var y = 0; y < 84; y++) {
      for (var x = 0; x < 60; x++) {
        t += (p.getPixel(x, y).r - q.getPixel(x, y).r).abs();
      }
    }
    return t / (60 * 84);
  }

  test('تدوير الرمادي يطابق تدوير الصورة', () {
    final im = img.Image(width: 5, height: 3, numChannels: 1);
    for (var i = 0; i < 15; i++) {
      im.setPixelR(i % 5, i ~/ 5, i * 10);
    }
    final g = (Uint8List.fromList([for (var i = 0; i < 15; i++) i * 10]), 5, 3);
    for (var q = 0; q < 5; q++) {
      final r = img.copyRotate(im, angle: 90 * (q % 4));
      final (b, w, h) = turnGray(g, q);
      expect((w, h), (r.width, r.height));
      expect(b, [for (var y = 0; y < h; y++) for (var x = 0; x < w; x++) r.getPixel(x, y).r.toInt()], reason: '$q');
    }
  });

  testWidgets('كل كتاب بأربع جهات يُعرف أعلاه، وما لا كتابة فيه لا يُدار', (t) async {
    final e = (await t.runAsync(localOcr))!;
    for (final n in letters) {
      for (var q = 0; q < 4; q++) {
        final bytes = turned(n, q);
        final got = await t.runAsync(() => uprightTurns(e, bytes));
        expect(got, (4 - q) % 4, reason: '$n مدوّر $q');
      }
    }
    for (final f in Directory('test/fixtures/photos').listSync().whereType<File>()) {
      final got = await t.runAsync(() => uprightTurns(e, f.readAsBytesSync()));
      expect(got, 0, reason: f.path);
    }
    expect(await t.runAsync(() => uprightTurns(e, Uint8List.fromList([1, 2, 3]))), 0);
  }, skip: !_hasTesseract);

  testWidgets('التدوير باليد: أربع ضغطات ترجع الملف نفسه، والأصل لا يتغير، وPNG يبقى PNG', (t) async {
    await t.runAsync(() async {
      final d = Directory.systemTemp.createTempSync('turn');
      final src = File('${d.path}/a.jpg')..writeAsBytesSync(turned('ai_letter_incoming', 0));
      final was = src.readAsBytesSync();
      var f = src;
      for (var i = 1; i <= 4; i++) {
        f = await turnPage(f, 1);
        final im = img.decodeImage(f.readAsBytesSync())!;
        expect(im.width < im.height, i.isEven);
        expect(diff(f.readAsBytesSync(), turned('ai_letter_incoming', i % 4)) < 4, isTrue, reason: '$i');
      }
      expect(f.path, src.path);
      expect(src.readAsBytesSync(), was);
      expect((await turnPage(await turnPage(src, 1), 3)).path, src.path);
      final png = File('${d.path}/b.png')..writeAsBytesSync(img.encodePng(img.Image(width: 30, height: 20)));
      final p = await turnPage(png, 1);
      expect(p.path, endsWith('.png'));
      expect(img.decodePng(p.readAsBytesSync())!.width, 20);
      await expectLater(turnPage(File('${d.path}/x.jpg')..writeAsBytesSync([1, 2, 3]), 1), throwsA(anything));
    });
  });

  test('وثيقة محفوظة: التدوير يبقى بعد الفتح، ويتراجع، وينتقل للجهاز الآخر ولا يرجع', () async {
    final tmp = Directory.systemTemp.createTempSync('turn_store'), sp = Platform.pathSeparator;
    final a = await ArchiveStore.open(Directory('${tmp.path}${sp}a'));
    final sec = a.addSection(a.addYear(2027).id, 'الإدارة'), f = a.addFolder(sec.id, 'التعاميم', '1/1');
    await a.ensureFolders();
    File pic(String n, int q) => File('${tmp.path}$sp$n.jpg')..writeAsBytesSync(turned('ai_letter_outgoing_hard', q));
    final d = await a.addDoc(f, DocKind.incoming, [pic('p0', 2), pic('p1', 0)], number: '7', date: '2027/01/01', subject: 'موضوع', unit: 'جهة');
    a.approve(d);
    await a.save();
    final u = ArchiveUndo(a, Directory('${tmp.path}${sp}undo'));
    await u.start();
    // الجهاز الآخر أخذها مقلوبة
    final b = await ArchiveStore.open(Directory('${tmp.path}${sp}b'));
    await mergeArchiveZip(b, await exportArchiveZip(a));
    final was = [for (final p in d.pages) ArchiveStore.sumOf((await a.pageBytes(p))!)], paths = [...d.pages];
    Future<List<String>> sums(ArchiveStore s) async => [for (final p in s.docs.single.pages) ArchiveStore.sumOf((await s.pageBytes(p))!)];
    expect(await sums(b), was);

    final (out, ext) = await turnBytes((await a.pageBytes(d.pages[0]))!, 2);
    await a.replacePage(d, 0, out, ext);
    await a.save();
    await a.save();
    expect(await sums(a), [ArchiveStore.sumOf(out), was[1]]);
    expect(d.pages, paths, reason: 'المكان والاسم نفسهما');
    final again = await ArchiveStore.open(Directory('${tmp.path}${sp}a'));
    expect(await sums(again), [ArchiveStore.sumOf(out), was[1]]);
    expect(File('${a.root.path}$sp${paths[0]}').readAsBytesSync(), out);

    // المزامنة: تظهر في المقارنة، وتنتقل، ولا تعود القديمة
    final pkg = await exportArchiveZip(a);
    expect(planMerge(b, _db(a)).counts['doc']![DiffStatus.update], 1);
    await mergeArchiveZip(b, pkg);
    await b.save();
    expect(await sums(b), [ArchiveStore.sumOf(out), was[1]]);
    await mergeArchiveZip(a, await exportArchiveZip(b));
    await mergeArchiveZip(b, await exportArchiveZip(a));
    expect(await sums(a), await sums(b));
    expect(planMerge(b, _db(a)).counts['doc']![DiffStatus.same], 1);

    // التراجع يرجعها كما كانت
    await u.undo(u.steps.last);
    await a.save();
    await a.save();
    expect(await sums(a), was);
    tmp.deleteSync(recursive: true);
  });

  // ───── الشاشات ─────
  Widget look(Widget w, {bool dark = false}) => RepaintBoundary(
        key: uiKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: applyGlass(buildTheme(dark ? Brightness.dark : Brightness.light, gold: true), 0.55, glassColors(dark: dark, gold: true)),
          builder: (x, ch) => Directionality(textDirection: TextDirection.rtl, child: ch!),
          home: w,
        ),
      );
  File fileOf(WidgetTester t, Finder f) {
    ImageProvider p = t.widget<Image>(f).image;
    if (p is ResizeImage) p = p.imageProvider;
    return (p as FileImage).file;
  }

  File thumb(WidgetTester t, int i) => fileOf(t, find.descendant(of: k('page_$i'), matching: find.byType(Image)));

  testWidgets('إضافة وثيقة: المقلوبة تُعدَّل وحدها، والتدوير من الصورة ومن التكبير، وتُحفظ معدولة، ثم تدويرها من الوثيقة', (t) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(() {
      debugPickFiles = null;
      ArchiveCtx.close();
    });
    final c = (await t.runAsync(openCorner))!;
    final pics = (await t.runAsync(() async => [
          for (final (i, q) in const [2, 1].indexed) File('${docs.path}${sep}up_$i.jpg')..writeAsBytesSync(turned(letters[i], q)),
        ]))!;
    debugPickFiles = (_) async => [for (final f in pics) f.path];
    for (final (dark, s) in const [(false, Size(360, 740)), (true, Size(412, 915)), (false, Size(1366, 768))]) {
      final n = '${s.width.toInt()}_${dark ? 'd' : 'l'}';
      size(t, s);
      await t.pumpWidget(look(ManualDocScreen(key: UniqueKey(), ctx: c, yearId: c.store.years.single.id), dark: dark));
      await tap(t, 'add_images');
      await until(t, () => has(k('page_1')), 'الصور');
      if (_hasTesseract) {
        await until(t, () => diff(thumb(t, 0).readAsBytesSync(), turned(letters[0], 0)) < 4 && diff(thumb(t, 1).readAsBytesSync(), turned(letters[1], 0)) < 4, 'التعديل التلقائي $n');
      }
      final before = thumb(t, 0).path, was = thumb(t, 0).readAsBytesSync();
      await shot(t, 'turn_add_$n');
      await tap(t, 'page_turn_0');
      await until(t, () => thumb(t, 0).path != before, 'التدوير');
      if (_hasTesseract) expect(diff(thumb(t, 0).readAsBytesSync(), turned(letters[0], 1)) < 4, isTrue);
      // التكبير: لليسار ترجعها
      await tapF(t, find.descendant(of: k('page_0'), matching: find.byType(Image)), 'تكبير');
      await until(t, () => has(k('turn_left')), 'التكبير');
      expect(k('turn_right').hitTestable(), findsOneWidget);
      await t.tap(k('turn_left'));
      await until(t, () => diff(topFile(t).readAsBytesSync(), was) < 4, 'رجعت من التكبير', max: 100);
      await shot(t, 'turn_zoom_$n');
      await t.binding.handlePopRoute();
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(diff(thumb(t, 0).readAsBytesSync(), was) < 4, isTrue, reason: 'الصورة في الشاشة هي التي دُوّرت');
      expect(t.takeException(), isNull, reason: n);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    }

    // وثيقة محفوظة: زرا التدوير على صورتها
    final d = (await t.runAsync(() async {
      final d = await c.store.addDoc(c.store.folders.first, DocKind.incoming, [pics[0]], number: '900', date: '2027/01/01', subject: 'موضوع', unit: 'جهة');
      await c.commit();
      return d;
    }))!;
    for (final (dark, s) in const [(true, Size(360, 740)), (false, Size(1366, 768))]) {
      size(t, s);
      await t.pumpWidget(look(DocScreen(key: UniqueKey(), ctx: c, doc: d), dark: dark));
      await until(t, () => has(k('archive_turn_right')), 'الوثيقة');
      final was = (await t.runAsync(() => c.store.pageBytes(d.pages.single)))!;
      for (var i = 0; i < 2; i++) {
        final sum = c.store.sumAt(d.pages.single);
        expect(k('archive_turn_right').hitTestable(), findsOneWidget);
        await t.tap(k('archive_turn_right'));
        await until(t, () => c.store.sumAt(d.pages.single) != sum && t.widget<IconButton>(k('archive_turn_right')).onPressed != null, 'تدوير محفوظ');
      }
      final now = (await t.runAsync(() => c.store.pageBytes(d.pages.single)))!;
      final back = (await t.runAsync(() => turnBytes(was, 2)))!.$1;
      expect(diff(now, back) < 3, isTrue);
      expect(t.takeException(), isNull);
      for (var i = 0; i < 25; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 60));
      }
      // الصورة المعدّلة ظاهرة فعلاً (مفكوكة)، لا مكان فارغ ولا القديمة
      expect(t.widget<RawImage>(find.descendant(of: find.byType(ArchivePageImage), matching: find.byType(RawImage))).image, isNotNull);
      await shot(t, 'turn_doc_${s.width.toInt()}');
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('مكان لوحة المفاتيح: يبقى وهي مفتوحة، ويُلغى إذا كانت مغلقة ولم يُبلّغ النظام، ويعود بتبليغ جديد', (t) async {
    size(t, const Size(360, 700));
    var real = 294;
    addTearDown(t.view.resetViewInsets);
    await t.pumpWidget(MaterialApp(
      builder: (_, ch) => KeyboardGap(ask: () async => real, child: ch!),
      home: const Scaffold(body: SizedBox.expand(key: Key('body'))),
    ));
    double h() => t.getSize(k('body')).height;
    Future<void> wait(int n) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 600));
      }
      await t.pump();
    }

    expect(h(), 700);
    t.view.viewInsets = const FakeViewPadding(bottom: 294);
    await t.pump();
    expect(h(), 406);
    await wait(5);
    expect(h(), 406, reason: 'مفتوحة فعلاً');
    real = 0; // أُغلقت ولم يصل تبليغ
    await wait(1);
    expect(h(), 406, reason: 'لا حكم من مرة واحدة');
    await wait(2);
    expect(h(), 700, reason: 'الشاشة كاملة');
    real = 294; // فُتحت ثانية
    await wait(2);
    expect(h(), 406);
    t.view.viewInsets = const FakeViewPadding();
    await t.pump();
    expect(h(), 700);
    await t.pumpWidget(const SizedBox());
  });
}

/// الصورة الظاهرة في شاشة التكبير.
File topFile(WidgetTester t) => ((t.widget<Image>(find.descendant(of: k('page_zoom'), matching: find.byType(Image))).image) as FileImage).file;

final _hasTesseract = !Platform.isWindows && Process.runSync('which', ['tesseract']).exitCode == 0;
Future<OcrEngine?> localOcr() async => ProcessTesseract('${Process.runSync('which', ['tesseract']).stdout}'.trim(), 'assets/tessdata');
Map<String, dynamic> _db(ArchiveStore s) => s.toJson();
