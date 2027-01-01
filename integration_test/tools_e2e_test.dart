import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/convert/fonts.dart';
import 'package:nexa/core/convert/pdf_tools.dart' show pdfToText;
import 'package:nexa/core/excel/excel_build.dart' as xb;
import 'package:nexa/core/excel/xlsx_pkg.dart' as xp;
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/image/image_tools.dart';
import 'package:nexa/core/media/media_commands.dart';
import 'package:nexa/core/media/media_runner.dart';
import 'package:nexa/core/pdf/pdf_crypt.dart';
import 'package:nexa/core/pdf/pdf_pages.dart';
import 'package:nexa/core/pptx/pptx_pkg.dart';
import 'package:nexa/core/pptx/slide_edit.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_tools.dart';
import 'package:nexa/features/common/task_hub.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/image_tools/watermark.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/pptx_editor/slide_show.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';

import 'photo_fixture.dart';

/// كل أداة في كل قسم كما يستعملها المستخدم: يفتح القسم، يضغط الأداة، يختار الملف من «ملفاتي في نيكسا»،
/// يضبط الخيارات، يضغط التنفيذ، ثم نفتح الملف الناتج ونفحص محتواه الفعلي.
/// الأداة الفاشلة لا توقف الباقي: كل الأخطاء تُجمع وتُطبع في النهاية.
void step(String s) => debugPrint('NEXA-STEP $s');

late WidgetTester t;
late FileStore store;
final fails = <String>[];
var passed = 0;

Finder k(String key) => find.byKey(Key(key));

Future<void> wait([int ms = 250]) => t.pump(Duration(milliseconds: ms));

/// ما يظهر على الشاشة الآن (لتشخيص أي فشل).
String screenText() {
  final s = <String>[];
  for (final e in find.byType(Text).hitTestable().evaluate()) {
    final d = (e.widget as Text).data;
    if (d != null && d.trim().isNotEmpty) s.add(d.trim());
  }
  return s.take(40).join(' | ');
}

Future<void> until(bool Function() ok, String what, {int seconds = 60}) async {
  final sw = Stopwatch()..start();
  while (!ok()) {
    if (find.text('حدث خطأ').evaluate().isNotEmpty) throw 'رسالة خطأ: ${screenText()}';
    if (sw.elapsed.inSeconds > seconds) throw 'لم يحدث «$what» خلال $seconds ثانية. الشاشة: ${screenText()}';
    await wait(150);
    final e = t.takeException();
    if (e != null) throw 'استثناء أثناء «$what»: $e';
  }
}

Future<void> see(Finder f, {int seconds = 30}) => until(() => f.evaluate().isNotEmpty, '$f', seconds: seconds);

/// يضغط بعد أن يجعل العنصر ظاهراً فعلاً (مثل السحب بالإصبع).
Future<void> tap(Finder f, {int seconds = 30}) async {
  // ما هو أسفل القائمة لا يُبنى حتى يصل إليه التمرير: ننزل كما يفعل المستخدم
  final sw = Stopwatch()..start();
  var swipes = 0;
  while (f.evaluate().isEmpty && sw.elapsed.inSeconds < seconds) {
    await wait(200);
    if (sw.elapsed.inMilliseconds < 2500 || swipes >= 25) continue;
    final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).hitTestable();
    if (list.evaluate().isEmpty) continue;
    await t.drag(list.last, const Offset(0, -260), warnIfMissed: false);
    swipes++;
  }
  await see(f, seconds: 2);
  await wait(300);
  if (f.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(f.first);
    await wait(350);
  }
  await until(() => f.hitTestable().evaluate().isNotEmpty, 'الوصول إلى $f', seconds: 10);
  await t.tap(f.hitTestable().first);
  await wait(300);
}

Future<void> tapText(String s) => tap(find.text(s));

/// يكتب في الخانة كما تصل الكتابة من لوحة المفاتيح (enterText لا يعمل في نسخة الإصدار).
Future<void> type(String key, String text) async {
  await see(k(key));
  final w = t.widget<TextField>(k(key));
  w.controller?.text = text;
  w.onChanged?.call(text);
  if (w.controller == null && w.onChanged == null) throw 'خانة $key لا تستقبل الكتابة';
  await wait(200);
}

/// اختيار ملفات من نافذة نيكسا بالترتيب المعطى.
Future<void> pick(List<StoredFile> files) async {
  await tap(k('pick_store'));
  await wait(400);
  for (final f in files) {
    final row = k('pick_${f.id}');
    if (row.evaluate().isEmpty) {
      final list = find.descendant(of: find.descendant(of: find.byType(AlertDialog), matching: find.byType(ListView)), matching: find.byType(Scrollable)).first;
      await t.scrollUntilVisible(row, 150, scrollable: list, maxScrolls: 60);
    }
    await tap(row);
  }
  await tap(k('pick_ok'));
  await wait(400);
}

Future<void> home() async {
  final nav = appNavigatorKey.currentState!;
  nav.popUntil((r) => r.isFirst);
  appMessengerKey.currentState?.clearSnackBars();
  await wait(500);
  t.takeException();
}

Future<void> openSection(String page) async {
  await home();
  appNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => pageFor(page)));
  await wait(700);
}

Set<String> ids() => {for (final f in store.files) f.id};

Future<Uint8List> bytesOf(StoredFile f) => File(f.path).readAsBytes();

/// ينتظر النواتج الجديدة ونافذة «تم»، ويعيدها بترتيب إنشائها.
Future<List<StoredFile>> outputs(Set<String> before, {int count = 1, int seconds = 120}) async {
  await until(() => k('undo_op').evaluate().isNotEmpty, 'نافذة النتيجة', seconds: seconds);
  await wait(400);
  final out = [for (final f in store.files) if (!before.contains(f.id)) f]..sort((a, b) => a.id.compareTo(b.id));
  final by = [...out]..sort((a, b) => a.added.compareTo(b.added));
  if (by.length != count) throw 'النواتج ${by.length} بدل $count: ${[for (final f in by) f.name]}';
  for (final f in by) {
    if (File(f.path).lengthSync() < 20) throw 'ملف فارغ: ${f.name}';
  }
  return by;
}

/// تشغيل أداة كاملة. [use] الملفات، [options] ضبط الخيارات والتنفيذ، [check] فحص النواتج.
Future<void> tool(
  String page,
  String key,
  String name, {
  List<StoredFile> use = const [],
  Future<void> Function()? options,
  int count = 1,
  int seconds = 120,
  Future<void> Function(List<StoredFile> out)? check,
}) async {
  final sw = Stopwatch()..start();
  try {
    await openSection(page);
    final before = ids();
    await tap(k(key));
    if (use.isNotEmpty) await pick(use);
    if (options != null) await options();
    if (check != null) {
      final out = await outputs(before, count: count, seconds: seconds);
      await check(out);
      for (final f in out) {
        await store.remove(f);
      }
    }
    final e = t.takeException();
    if (e != null) throw 'استثناء: $e';
    passed++;
    step('E2E OK $page / $name (${sw.elapsedMilliseconds} ms)');
  } catch (e, st) {
    final m = '$page / $name ← $e';
    fails.add(m);
    step('E2E FAIL $m');
    final where = '$st'.split('\n').where((l) => l.contains('tools_e2e')).take(3).join(' ');
    if (where.isNotEmpty) step('   $where');
    t.takeException();
  }
}

void must(bool ok, String why) {
  if (!ok) throw why;
}

Future<void> run(WidgetTester tester, String title, Future<void> Function() body) async {
  t = tester;
  fails.clear();
  passed = 0;
  SharedPreferences.setMockInitialValues({'onboarded': true});
  final prefs = await SharedPreferences.getInstance();
  store = await FileStore.instance();
  await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
  await wait(1200);
  await body();
  await home();
  step('E2E $title: نجح $passed، فشل ${fails.length}');
  for (final f in fails) {
    step('E2E ✗ $f');
  }
  expect(fails, isEmpty, reason: fails.join('\n'));
}

Future<StoredFile> seed(String name, Uint8List b) async {
  await Future<void>.delayed(const Duration(milliseconds: 5));
  return store.add(name, b);
}

Future<Uint8List> samplePdf(List<String> pages, {PdfPageFormat format = PdfPageFormat.a4, Uint8List? logo}) async {
  final fonts = await loadPdfFonts();
  final d = pw.Document();
  for (final p in pages) {
    d.addPage(pw.Page(
      pageFormat: format,
      theme: fonts.theme,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(p, textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 26)),
        pw.Text('Report ${p.length}'),
        if (logo != null) pw.Image(pw.MemoryImage(logo), width: 120),
      ]),
    ));
  }
  return d.save();
}

Future<List<String>> pdfTexts(StoredFile f) => pdfToText(f.path);

String cell(Uint8List b, int sheet, int r, int c) => xp.XlsxPkg(b).sheet(sheet).text(r, c);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('السلاسة: تمرير وتنقل بالشكل الزجاجي، وزمن الإطارات', (tester) async {
    await run(tester, 'السلاسة', () async {
      final times = <FrameTiming>[];
      void collect(List<FrameTiming> l) => times.addAll(l);
      Future<void> measure(String name, Future<void> Function() body) async {
        times.clear();
        WidgetsBinding.instance.addTimingsCallback(collect);
        await body();
        await wait(1200); // التوقيتات تصل على دفعات كل ثانية
        WidgetsBinding.instance.removeTimingsCallback(collect);
        if (times.isEmpty) {
          fails.add('$name: لم تصل توقيتات الإطارات');
          return;
        }
        final build = [for (final f in times) f.buildDuration.inMicroseconds / 1000]..sort();
        final raster = [for (final f in times) f.rasterDuration.inMicroseconds / 1000]..sort();
        String p(List<double> v, double q) => v[((v.length - 1) * q).round()].toStringAsFixed(1);
        step('PERF $name: إطارات ${times.length} | بناء وسط ${p(build, 0.5)} و90٪ ${p(build, 0.9)} ms | رسم وسط ${p(raster, 0.5)} و90٪ ${p(raster, 0.9)} ms');
        if (build[((build.length - 1) * 0.5).round()] > 60) fails.add('$name: بناء الإطار بطيء ${p(build, 0.5)} ms');
      }

      for (final page in const ['أدوات PDF', 'إكسل']) {
        await openSection(page);
        // الصفحة تُفتح بحركة: ننتظر حتى تستقر ثم نحفظ مكان السحب مرة واحدة
        final lists = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).hitTestable();
        await until(() => lists.evaluate().isNotEmpty, 'ظهور قائمة $page', seconds: 20);
        await tester.pump(const Duration(milliseconds: 400));
        final center = tester.getCenter(lists.last);
        await measure('تمرير $page', () async {
          for (var i = 0; i < 4; i++) {
            await tester.flingFrom(center, Offset(0, i.isEven ? -260 : 260), 2500);
            for (var k = 0; k < 40; k++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
          }
        });
      }
      await home();
      await until(() => k('sheet_1').hitTestable().evaluate().isNotEmpty, 'ظهور التبويب الجانبي', seconds: 20);
      await measure('التنقل بين الأوراق', () async {
        for (final i in const [1, 2, 0, 1, 0]) {
          await tester.tapAt(tester.getCenter(k('sheet_$i')));
          for (var j = 0; j < 25; j++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        }
      });
      await measure('فتح وإغلاق 8 أقسام متتالية', () async {
        for (final s in const ['أدوات الصور', 'الفيديو', 'الصوت', 'وورد', 'المحوّل', 'القارئ', 'الطباعة', 'المدقق الذكي']) {
          appNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => pageFor(s)));
          for (var j = 0; j < 35; j++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          appNavigatorKey.currentState!.pop();
          for (var j = 0; j < 20; j++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        }
      });
      final mem = ProcessInfo.currentRss / 1048576;
      step('PERF الذاكرة ${mem.toStringAsFixed(0)} ميغابايت');
      passed++;
    });
  });

  testWidgets('الصور: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'الصور', () async {
      const page = 'أدوات الصور';
      final red = img.Image(width: 400, height: 300)..clear(img.ColorRgb8(255, 255, 255));
      img.fillRect(red, x1: 120, y1: 80, x2: 280, y2: 220, color: img.ColorRgb8(200, 20, 20));
      final a = await seed('صورة حمراء.png', img.encodePng(red));
      final blue = await seed('صورة زرقاء.jpg', img.encodeJpg(img.Image(width: 300, height: 300)..clear(img.ColorRgb8(20, 40, 200))));
      final green = await seed('صورة خضراء.png', img.encodePng(img.Image(width: 300, height: 300)..clear(img.ColorRgb8(20, 180, 40))));
      Future<img.Image> im(StoredFile f) async => img.decodeImage(await bytesOf(f))!;

      for (final f in ImgFormat.values) {
        await tool(page, 'imgtool_convert', 'تحويل ${f.ext}', use: [a, blue], count: 2, options: () async {
          await tap(k('imgfmt_${f.ext}'));
          await tap(k('imgtool_go'));
        }, check: (o) async {
          for (final x in o) {
            must(x.name.endsWith('.${f.ext}'), 'الامتداد ${x.name}');
          }
          must((await im(o[0])).width == 400, 'الأبعاد تغيّرت');
        });
      }
      await tool(page, 'imgtool_resize', 'تغيير الحجم بالنسبة', use: [a], options: () => tap(k('imgtool_go')), check: (o) async {
        final x = await im(o[0]);
        must(x.width == 200 && x.height == 150, '${x.width}×${x.height}');
      });
      await tool(page, 'imgtool_resize', 'تغيير الحجم بالبكسل', use: [a], options: () async {
        await tapText('بالبكسل');
        await type('img_w', '100');
        await tap(k('imgtool_go'));
      }, check: (o) async {
        final x = await im(o[0]);
        must(x.width == 100 && x.height == 75, '${x.width}×${x.height}');
      });
      await tool(page, 'imgtool_compress', 'ضغط', use: [a, blue], count: 2, options: () => tap(k('imgtool_go')), check: (o) async => must((await im(o[0])).width == 400, 'الأبعاد'));
      await tool(page, 'imgtool_transform', 'تدوير', use: [a], options: () => tap(k('imgtool_go')), check: (o) async {
        final x = await im(o[0]);
        must(x.width == 300 && x.height == 400, '${x.width}×${x.height}');
      });
      await tool(page, 'imgtool_adjust', 'الألوان', use: [a], options: () async {
        await wait(1500);
        await tap(k('imgtool_go'));
      }, check: (o) async => must((await im(o[0])).width == 400, 'الأبعاد'));
      // النموذج الحقيقي على الجهاز نفسه: صورة شخص، والخلفية تصير شفافة والشخص يبقى
      final person = await seed('شخص.jpg', personPhoto);
      void cut(img.Image x, String why) {
        num at(double fx, double fy) => x.getPixel((x.width * fx).round(), (x.height * fy).round()).a;
        must(at(0.05, 0.05) < 20 && at(0.9, 0.3) < 20, '$why: الخلفية لم تُحذف (${at(0.05, 0.05)}، ${at(0.9, 0.3)})');
        must(at(0.45, 0.25) > 230 && at(0.45, 0.75) > 230, '$why: الشخص تأثر (${at(0.45, 0.25)}، ${at(0.45, 0.75)})');
      }

      await tool(page, 'imgtool_background', 'إزالة الخلفية بالنموذج', use: [person], options: () async {
        final sw = Stopwatch()..start();
        await see(k('cutout_view'), seconds: 90);
        step('PERF إزالة الخلفية: ${sw.elapsedMilliseconds} ms');
        await tap(k('cutout_save'));
      }, check: (o) async => cut(await im(o[0]), 'واحدة'));
      await tool(page, 'imgtool_background', 'إزالة الخلفية لعدة صور', use: [person, a], count: 2, options: () async {
        await wait(1500);
        await tap(k('imgtool_go'));
      }, check: (o) async => cut(await im(o.firstWhere((x) => x.name.contains('شخص'))), 'عدة'));
      await tool(page, 'imgtool_merge', 'دمج بترتيب الاختيار', use: [green, blue], options: () => tap(k('imgtool_go')), check: (o) async {
        final x = await im(o[0]);
        must(x.width == 600 && x.height == 300, '${x.width}×${x.height}');
        final p = x.getPixel(20, 150), q = x.getPixel(580, 150);
        must(p.g > 120 && q.b > 120, 'الترتيب ليس ترتيب الاختيار');
      });
      await tool(page, 'imgtool_mark', 'علامة مائية بنص عربي', use: [a], options: () async {
        await type('img_mark_text', 'نسخة نيكسا');
        await tap(find.widgetWithText(ChoiceChip, 'أسود'));
        await tap(k('imgtool_go'));
      }, check: (o) async {
        final x = await im(o[0]);
        var dark = 0;
        for (final p in x) {
          if (p.r < 150 && p.g < 150 && p.b < 150) dark++;
        }
        must(dark > 30, 'النص لم يظهر ($dark)');
      });
      await tool(page, 'imgtool_enhance', 'تحسين', use: [a], options: () => tap(k('imgtool_go')), check: (o) async => must((await im(o[0])).width == 800, 'التكبير'));
      await tool(page, 'imgtool_info', 'معلومات', use: [a], options: () async {
        await see(k('imginfo_الأبعاد'));
        final s = t.widget<SelectableText>(k('imginfo_الأبعاد')).data!;
        must(s.contains('400') && s.contains('300'), s);
      });
      await tool(page, 'imgtool_pdf', 'الصور إلى PDF', options: () async {
        await tapText('اختر ملفات');
        await pick([green, a]);
        await tapText('صور ← PDF (بحجمها الأصلي)');
      }, check: (o) async {
        final sz = await pdfPageSizes(await bytesOf(o[0]));
        must(sz.length == 2 && (sz[0].$1 - 225).abs() < 1 && (sz[1].$1 - 300).abs() < 1, '$sz');
      });
      for (final id in ['edit', 'erase']) {
        await tool(page, 'imgtool_$id', 'محرر الصورة ($id)', options: () async {
          await tapText('اختر صورة');
          await pick([a]);
          await see(k('erase_canvas'), seconds: 40);
          await tap(find.byTooltip('حفظ'));
        }, check: (o) async => must((await im(o[0])).width == 400, 'الأبعاد'));
      }
      await tool(page, 'imgtool_ocr', 'الصورة إلى نص: تنفتح', options: () => see(k('ai_tool_ocr')));
    });
  });

  testWidgets('الفيديو: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'الفيديو', () async {
      const page = 'الفيديو';
      final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_e2e_v')..createSync(recursive: true);
      String p(String n) => '${dir.path}${Platform.pathSeparator}$n';
      await runFfmpeg(testClip(p('a.mp4'), seconds: 4));
      await runFfmpeg(testClip(p('b.mp4'), seconds: 2, withAudio: false));
      // مقطع هاتف عمودي: مخزّن بالعرض ومعه تدوير 90
      await runFfmpeg(['-y', '-display_rotation', '90', '-i', p('a.mp4'), '-c', 'copy', p('phone.mp4')]);
      // تسجيل شاشة بأبعاد فردية
      await runFfmpeg(['-y', '-f', 'lavfi', '-i', 'testsrc=size=321x241:rate=25:duration=2', '-c:v', 'mpeg4', '-q:v', '5', p('odd.avi')]);
      await runFfmpeg(testTone(p('tone.mp3'), seconds: 3));
      final a = await store.addFile('مقطع 100% تجريبي.mp4', p('a.mp4'));
      final b = await store.addFile('بلا صوت.mp4', p('b.mp4'));
      final phone = await store.addFile('مقطع الهاتف.mp4', p('phone.mp4'));
      final odd = await store.addFile('تسجيل شاشة.avi', p('odd.avi'));
      final tone = await store.addFile('نغمة.mp3', p('tone.mp3'));
      final srt = await seed('ترجمة.srt', Uint8List.fromList(utf8.encode('1\n00:00:00,000 --> 00:00:02,000\nمرحباً\n')));
      Future<void> go() => tap(k('vidtool_go'));
      Future<MediaInfo> info(StoredFile f) => probeMedia(f.path);

      final pi = await probeMedia(phone.path);
      step('E2E phone clip ${pi.width}x${pi.height}');
      for (final f in VideoFormat.values) {
        await tool(page, 'vidtool_convert', 'تحويل ${f.ext}', use: [a], options: () async {
          await tap(k('vidfmt_${f.ext}'));
          await go();
        }, check: (o) async {
          final i = await info(o[0]);
          must(o[0].name.endsWith('.${f.ext}') && i.hasAudio && (i.duration - 4).abs() < 0.5, '${o[0].name} ${i.duration}');
        });
      }
      await tool(page, 'vidtool_convert', 'تحويل عدة مقاطع (أبعاد فردية ومقطع هاتف)', use: [odd, phone], count: 2, options: go, check: (o) async {
        must((await info(o[0])).hasVideo, 'فردي');
        final i = await info(o[1]);
        must(i.width == 240 && i.height == 320, 'مقطع الهاتف صار ${i.width}×${i.height}');
      });
      await tool(page, 'vidtool_trim', 'قص', use: [a], options: () async {
        await type('vid_start', '0:01');
        await type('vid_end', '0:03');
        await go();
      }, check: (o) async => must(((await info(o[0])).duration - 2).abs() < 0.4, 'المدة'));
      await tool(page, 'vidtool_split', 'تقسيم', use: [a], count: 2, options: () async {
        await type('vid_every', '2');
        await go();
      }, check: (o) async => must(((await info(o[0])).duration - 2).abs() < 0.4, 'المدة'));
      await tool(page, 'vidtool_merge', 'دمج: عمودي أولاً', use: [phone, b], options: go, check: (o) async {
        final i = await info(o[0]);
        must(i.width == 240 && i.height == 320, 'الأبعاد ${i.width}×${i.height}');
        must((i.duration - 6).abs() < 0.6, 'المدة ${i.duration}');
      });
      await tool(page, 'vidtool_compress', 'ضغط', use: [a, odd], count: 2, options: () async {
        await tapText('حتى 480');
        await go();
      }, check: (o) async => must((await info(o[1])).height == 240, 'الارتفاع ${(await info(o[1])).height}'));
      await tool(page, 'vidtool_resize', 'الدقة 360', use: [a], options: () async {
        await tapText('360p');
        await go();
      }, check: (o) async => must((await info(o[0])).height == 360, 'الارتفاع'));
      await tool(page, 'vidtool_audio', 'استخراج الصوت', use: [a], options: go, check: (o) async {
        final i = await info(o[0]);
        must(o[0].name.endsWith('.mp3') && i.hasAudio && !i.hasVideo, o[0].name);
      });
      await tool(page, 'vidtool_mute', 'كتم', use: [a], options: go, check: (o) async => must(!(await info(o[0])).hasAudio, 'بقي الصوت'));
      await tool(page, 'vidtool_mute', 'استبدال الصوت', use: [b], options: () async {
        await tap(k('vid_new_audio'));
        await pick([tone]);
        await go();
      }, check: (o) async => must((await info(o[0])).hasAudio, 'لا صوت'));
      await tool(page, 'vidtool_speed', 'تسريع ×2', use: [a], options: go, check: (o) async => must(((await info(o[0])).duration - 2).abs() < 0.4, 'المدة'));
      await tool(page, 'vidtool_rotate', 'تدوير', use: [a], options: go, check: (o) async => must((await info(o[0])).width == 240, 'الأبعاد'));
      await tool(page, 'vidtool_frames', 'صورة من آخر لحظة', use: [a], options: () async {
        await type('vid_at', '0:04');
        await go();
      }, check: (o) async => must(img.decodeImage(await bytesOf(o[0]))!.width == 320, 'الصورة'));
      await tool(page, 'vidtool_frames', 'صورة كل ثانية', use: [a], count: 4, options: () async {
        await tapText('صورة كل مدة');
        await type('vid_every', '1');
        await go();
      }, check: (o) async => must(img.decodeImage(await bytesOf(o[3]))!.width == 320, 'الصورة'));
      await tool(page, 'vidtool_mark', 'نص على مقطع عمودي', use: [phone], options: () async {
        await type('vid_mark_text', 'نيكسا');
        await go();
      }, check: (o) async {
        final i = await info(o[0]);
        must(i.width == 240 && i.height == 320, '${i.width}×${i.height}');
      });
      await tool(page, 'vidtool_mark', 'ترجمة SRT', use: [a], options: () async {
        await tapText('ملف ترجمة SRT');
        await tap(k('vid_srt'));
        await pick([srt]);
        await go();
      }, check: (o) async => must((await info(o[0])).hasVideo, 'الفيديو'));
      await tool(page, 'vidtool_gif', 'GIF', use: [a], options: () async {
        await type('vid_end', '0:01');
        await go();
      }, check: (o) async => must(img.decodeGif(await bytesOf(o[0]))!.numFrames > 5, 'الإطارات'));
      await tool(page, 'vidtool_color', 'الألوان', use: [a], options: go, check: (o) async => must((await info(o[0])).hasVideo, 'الفيديو'));
      dir.deleteSync(recursive: true);
    });
  });

  testWidgets('الصوت: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'الصوت', () async {
      const page = 'الصوت';
      final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_e2e_a')..createSync(recursive: true);
      String p(String n) => '${dir.path}${Platform.pathSeparator}$n';
      await runFfmpeg(testTone(p('a.wav'), seconds: 6));
      await runFfmpeg(testTone(p('b.mp3'), seconds: 3));
      await runFfmpeg(testTone(p('gap.wav'), seconds: 4, silenceGap: 3));
      await runFfmpeg(testClip(p('v.mp4'), seconds: 2));
      final a = await store.addFile('نغمة.wav', p('a.wav'));
      final b = await store.addFile('ثانية.mp3', p('b.mp3'));
      final gap = await store.addFile('بصمت.wav', p('gap.wav'));
      final v = await store.addFile('مقطع.mp4', p('v.mp4'));
      Future<void> go() => tap(k('audtool_go'));
      Future<double> dur(StoredFile f) async => (await probeMedia(f.path)).duration;
      Future<void> near(StoredFile f, double d, [double tol = 0.5]) async {
        final x = await dur(f);
        must((x - d).abs() < tol, 'المدة $x بدل $d (${f.name})');
      }

      for (final f in AudioFormat.values) {
        await tool(page, 'audtool_convert', 'تحويل ${f.ext}', use: [a], options: () async {
          await tap(k('audfmt_${f.ext}'));
          await go();
        }, check: (o) async {
          must(o[0].name.endsWith('.${f.ext}'), o[0].name);
          if (f != AudioFormat.aac) await near(o[0], 6);
        });
      }
      await tool(page, 'audtool_trim', 'قص', use: [a], options: () async {
        await type('aud_start', '1');
        await type('aud_end', '4');
        await go();
      }, check: (o) => near(o[0], 3));
      await tool(page, 'audtool_trim', 'تقسيم', use: [a], count: 3, options: () async {
        await tapText('تقسيم إلى أجزاء');
        await type('aud_every', '2');
        await go();
      }, check: (o) => near(o[0], 2));
      await tool(page, 'audtool_merge', 'دمج', use: [b, a], options: go, check: (o) => near(o[0], 9));
      await tool(page, 'audtool_compress', 'ضغط', use: [a], options: go, check: (o) => near(o[0], 6));
      await tool(page, 'audtool_extract', 'استخراج من فيديو', use: [v], options: go, check: (o) => near(o[0], 2));
      await tool(page, 'audtool_volume', 'رفع الصوت', use: [a], options: go, check: (o) => near(o[0], 6));
      await tool(page, 'audtool_denoise', 'إزالة الضوضاء', use: [a], options: go, check: (o) => near(o[0], 6));
      await tool(page, 'audtool_speed', 'السرعة ×1.5', use: [a], options: go, check: (o) => near(o[0], 4));
      await tool(page, 'audtool_pitch', 'النبرة', use: [a], options: go, check: (o) => near(o[0], 6));
      await tool(page, 'audtool_silence', 'إزالة الصمت', use: [gap], options: go, check: (o) async => must(await dur(o[0]) < 5.5, 'بقي الصمت'));
      await tool(page, 'audtool_vocals', 'فصل الصوت', use: [a], options: go, check: (o) => near(o[0], 6));
      await tool(page, 'audtool_record', 'التسجيل: تنفتح الشاشة', options: () => see(k('rec_main')));
      await tool(page, 'audtool_tts', 'النص إلى صوت: تنفتح الشاشة', options: () => see(k('tts_go')));
      dir.deleteSync(recursive: true);
    });
  });

  testWidgets('PDF: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'PDF', () async {
      const page = 'أدوات PDF';
      final noise = img.Image(width: 700, height: 500);
      var sd = 7;
      for (final px in noise) {
        sd = (sd * 1103515245 + 12345) & 0x7FFFFFFF;
        px.setRgb((sd >> 16) & 0xFF, (sd >> 12) & 0xFF, (sd >> 8) & 0xFF);
      }
      final logo = img.encodePng(noise);
      final stampPng = img.encodePng(img.Image(width: 120, height: 60)..clear(img.ColorRgb8(20, 60, 200)));
      final a = await seed('كشف المخازن.pdf', await samplePdf(['كشف المخازن الأول', 'كشف المخازن الثاني', 'كشف المخازن الثالث'], logo: logo));
      final b = await seed('ملحق.pdf', await samplePdf(['ملحق صغير', 'نهاية الملحق'], format: PdfPageFormat.a5));
      final stamp = await seed('ختم.png', stampPng);
      final word = await seed('كتاب.docx', buildComposedDocx(const WDocSpec(blocks: [WHeading('كتاب رسمي'), WPara('نص الكتاب للتحويل')])));
      Future<void> go() => tap(k('pdftool_go'));
      Future<int> pages(StoredFile f) async => (await pdfPageSizes(await bytesOf(f))).length;
      Future<void> has(StoredFile f, int p, String s) async {
        final x = (await pdfTexts(f))[p];
        must(x.contains(s), 'لا يوجد «$s» في الصفحة ${p + 1}: $x');
      }

      Future<void> convert(List<StoredFile> f, String label) async {
        await tapText('اختر ملفات');
        await pick(f);
        await tapText(label);
      }

      await tool(page, 'pdftool_to_pdf', 'وورد إلى PDF', options: () => convert([word], 'وورد ← PDF'), check: (o) => has(o[0], 0, 'نص الكتاب للتحويل'));
      await tool(page, 'pdftool_from_pdf', 'PDF إلى وورد', options: () => convert([a], 'PDF ← وورد (بنفس الشكل: فقرات وعناوين وصور)'),
          check: (o) async => must(docxParaTexts(await bytesOf(o[0])).join(' ').contains('كشف المخازن الثاني'), 'النص'));
      await tool(page, 'pdftool_from_pdf', 'PDF إلى إكسل', options: () => convert([a], 'PDF ← إكسل (الجداول بأعمدتها)'), check: (o) async => must(o[0].name.endsWith('.xlsx'), o[0].name));
      await tool(page, 'pdftool_text', 'استخراج النص', options: () => convert([a], 'PDF ← نص'),
          check: (o) async => must(utf8.decode(await bytesOf(o[0]), allowMalformed: true).contains('كشف المخازن الثالث'), 'النص'));
      await tool(page, 'pdftool_images', 'PDF إلى صور (صفحات بأرقام عربية)', use: [a], count: 2, options: () async {
        await type('img_range', '١، ٣');
        await go();
      }, check: (o) async => must(o[1].name.contains('صفحة 3') && img.decodeImage(await bytesOf(o[1]))!.height > 1500, o[1].name));
      await tool(page, 'pdftool_merge', 'دمج بترتيب الاختيار', options: () async {
        await tap(k('pdf_merge_add'));
        await pick([b, a]);
        await tap(k('pdf_merge_go'));
      }, check: (o) async {
        must(await pages(o[0]) == 5, 'الصفحات');
        await has(o[0], 0, 'ملحق صغير');
        await has(o[0], 4, 'كشف المخازن الثالث');
      });
      await tool(page, 'pdftool_split', 'تقسيم بنطاقات عربية', use: [a], count: 2, options: () async {
        await type('pdf_split_ranges', '١-٢، ٣');
        await tap(k('pdf_split_go'));
      }, check: (o) async {
        must(await pages(o[0]) == 2 && await pages(o[1]) == 1, 'الصفحات');
        await has(o[1], 0, 'كشف المخازن الثالث');
      });
      await tool(page, 'pdftool_pages', 'حذف وتدوير وتراجع', use: [a], options: () async {
        await tapText('صفحة 2');
        await tapText('حذف المحدد');
        await tap(k('danger_yes'));
        must(find.text('صفحة 2').evaluate().isEmpty, 'لم تُحذف');
        await tap(k('pages_undo'));
        must(find.text('صفحة 2').evaluate().isNotEmpty, 'التراجع لم يعدها');
        await tapText('تدوير المحدد');
        await tapText('حفظ نسخة معدلة');
      }, check: (o) async {
        final s = await pdfPageSizes(await bytesOf(o[0]));
        must(s.length == 3 && s[1].$1 > s[1].$2 && s[0].$1 < s[0].$2, '$s');
      });
      await tool(page, 'pdftool_print', 'الطباعة: صفحات مختارة ومعاينة', use: [a], options: () async {
        await tap(k('print_range'));
        await type('print_range_field', '1، 3');
        await tap(k('paper_a5'));
        await tap(k('print_preview'));
        await tap(find.byTooltip('حفظ في نيكسا'));
      }, check: (o) async {
        final s = await pdfPageSizes(await bytesOf(o[0]));
        must(s.length == 2 && (s[0].$1 - 419.5).abs() < 2, '$s');
      });
      await tool(page, 'pdftool_compress', 'ضغط يحافظ على قياس الصفحة', use: [a], options: () => tapText('قوي (أصغر حجم)'), check: (o) async {
        must(o[0].size < a.size, 'الحجم ${o[0].size} من ${a.size}');
        final s = await pdfPageSizes(await bytesOf(o[0]));
        must(s.length == 3 && (s[0].$1 - 595.3).abs() < 2, '$s');
      });
      await tool(page, 'pdftool_edit', 'المحرر ينفتح', use: [a], options: () => see(k('pdf_save'), seconds: 60));
      await tool(page, 'pdftool_watermark', 'علامة مائية', use: [a, b], count: 2, options: () async {
        await type('wm_text', 'سري جداً');
        await go();
      }, check: (o) async {
        await has(o[0], 1, 'كشف المخازن الثاني');
        must((await pdfTexts(o[1])).first.contains('سري'), 'العلامة: ${(await pdfTexts(o[1])).first}');
      });
      await tool(page, 'pdftool_numbers', 'ترقيم', use: [a], options: go, check: (o) => has(o[0], 1, 'صفحة 2 من 3'));
      await tool(page, 'pdftool_header', 'رأس وتذييل', use: [a], options: () async {
        await type('hf_hr', 'مديرية تجريبية');
        await go();
      }, check: (o) async {
        await has(o[0], 2, 'مديرية تجريبية');
        await has(o[0], 2, 'صفحة 3 من 3');
      });
      await tool(page, 'pdftool_sign', 'ختم من صورة', use: [a], options: () async {
        await tap(k('stamp_image'));
        await pick([stamp]);
        await see(k('stamp_preview'));
        await go();
      }, check: (o) async {
        final last = (await renderPdfPages(await bytesOf(o[0]), pages: [2], dpi: 60)).first;
        var blue = 0;
        for (final p in last) {
          if (p.b > 150 && p.r < 90 && p.g < 110) blue++;
        }
        must(blue > 200, 'الختم لم يظهر ($blue)');
      });
      await tool(page, 'pdftool_note', 'ملاحظة', use: [a], options: () async {
        await type('note_text', 'راجع هذا السطر');
        await go();
      }, check: (o) => has(o[0], 0, 'راجع هذا السطر'));
      StoredFile? locked;
      await tool(page, 'pdftool_protect', 'حماية', use: [a], options: () async {
        await type('pdf_pass', 'سر1234');
        await type('pdf_pass2', 'سر1234');
        await go();
      }, check: (o) async {
        final x = await bytesOf(o[0]);
        must(isPdfEncrypted(x), 'غير مشفّر');
        locked = await seed('محمي.pdf', x);
      });
      if (locked != null) {
        await tool(page, 'pdftool_unlock', 'إزالة الحماية', use: [locked!], options: () async {
          await type('pdf_unlock_pass', 'سر1234');
          await tap(k('pdf_unlock_go'));
        }, check: (o) async {
          must(!isPdfEncrypted(await bytesOf(o[0])), 'بقي مشفّراً');
          await has(o[0], 0, 'كشف المخازن الأول');
        });
      }
      await tool(page, 'pdftool_search', 'بحث ثم فتح الصفحة', use: [a], options: () async {
        await wait(1500);
        await type('pdf_search_field', 'الثاني');
        await tap(k('pdf_hit_0'));
        await wait(1500);
      });
      await tool(page, 'pdftool_extract_images', 'استخراج الصور', use: [a], options: () async {}, check: (o) async => must(img.decodeImage(await bytesOf(o[0]))!.width == 700, 'الدقة الأصلية'));
      await tool(page, 'pdftool_ocr', 'التعرف الضوئي', use: [b], count: 2, seconds: 240, options: () async {}, check: (o) async {
        final x = utf8.decode(await bytesOf(o[1]));
        step('E2E ocr: ${x.replaceAll('\n', ' / ')}');
        must(x.contains('ملحق') || x.contains('الملحق'), x);
      });
      await tool(page, 'pdftool_enhance', 'تحسين الممسوح', use: [b], seconds: 180, options: go, check: (o) async => must(await pages(o[0]) == 2, 'الصفحات'));
      await tool(page, 'pdftool_translate', 'الترجمة: تنفتح', options: () => see(k('ai_tool_translate')));
    });
  });

  testWidgets('وورد: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'وورد', () async {
      const page = 'وورد';
      final big = img.Image(width: 2200, height: 1500);
      var sd = 11;
      for (final px in big) {
        sd = (sd * 1103515245 + 12345) & 0x7FFFFFFF;
        final v = (sd >> 16) & 0xFF;
        px.setRgb(v, (v + px.x) & 0xFF, (v + px.y) & 0xFF);
      }
      final a = await seed(
          'تقرير.docx',
          buildComposedDocx(WDocSpec(blocks: [
            const WHeading('تقرير المخازن'),
            const WPara('الرقم 94512 في الصفحة الأولى'),
            // ignore: prefer_const_constructors
            WPageBreak(),
            const WPara('محتوى الصفحة الثانية'),
            const WTable([
              ['الاسم', 'العدد'],
              ['أحمد', '3'],
            ]),
            // ignore: prefer_const_constructors
            WPageBreak(),
            const WPara('محتوى الصفحة الثالثة'),
          ])));
      final b = await seed('ملحق.docx', buildComposedDocx(const WDocSpec(blocks: [WHeading('تقرير المخازن'), WPara('الرقم 777 في الصفحة الأولى'), WPara('فقرة مضافة')])));
      final c = await seed('بصورة.docx', buildComposedDocx(WDocSpec(blocks: [const WPara('صورة كبيرة'), WImage(img.encodeJpg(big, quality: 98))])));
      final textImg = await seed('كتابة.png', await addMark(img.encodePng(img.Image(width: 1400, height: 360)..clear(img.ColorRgb8(255, 255, 255))), text: 'كشف المخازن', place: MarkPlace.center, opacity: 1, sizePct: 14, color: 0xFF000000));
      Future<void> go() => tap(k('wordtool_go'));
      Future<List<String>> paras(StoredFile f) async => docxParaTexts(await bytesOf(f));

      await tool(page, 'wordtool_new', 'مستند جديد قطعة قطعة', options: () async {
        await tap(k('compose_add_heading'));
        await type('block_text', 'عنوان المستند');
        await tap(k('compose_ok'));
        await tap(k('compose_add_para'));
        await type('block_text', 'فقرة أولى');
        await tap(k('compose_ok'));
        await tap(k('compose_add_table'));
        await type('cell_0_0', 'المادة');
        await tap(k('compose_ok'));
        await tap(k('compose_save'));
      }, check: (o) async {
        final p = await paras(o[0]);
        must(p.contains('عنوان المستند') && p.contains('فقرة أولى') && p.contains('المادة'), '$p');
      });
      await tool(page, 'wordtool_from_pdf', 'المحوّل: وورد إلى نص', options: () async {
        await tapText('اختر ملفات');
        await pick([a]);
        await tapText('وورد ← نص');
      }, check: (o) async => must(utf8.decode(await bytesOf(o[0]), allowMalformed: true).contains('94512'), 'النص'));
      await tool(page, 'wordtool_convert', 'المحوّل: وورد إلى إكسل', options: () async {
        await tapText('اختر ملفات');
        await pick([a]);
        await tapText('وورد ← إكسل (ورقة لكل جدول + ورقة للنص)');
      }, check: (o) async => must(o[0].name.endsWith('.xlsx'), o[0].name));
      await tool(page, 'wordtool_ocr', 'الصور إلى وورد', use: [textImg], seconds: 180, options: () async {}, check: (o) async {
        final p = (await paras(o[0])).join(' ');
        step('E2E word ocr: $p');
        must(p.contains('المخازن'), p);
      });
      await tool(page, 'wordtool_edit', 'المحرر: فتح وتعديل', use: [a], options: () async {
        await see(find.byType(WordEditorScreen));
        await wait(800);
        await see(k('wed_bold'));
      });
      await tool(page, 'wordtool_blank', 'مستند فارغ بالمحرر', options: () => see(find.byType(WordEditorScreen)));
      await tool(page, 'wordtool_replace', 'بحث واستبدال', use: [a], options: () async {
        await type('rep_find', '94512');
        await type('rep_with', '11111');
        await go();
      }, check: (o) async => must((await paras(o[0])).contains('الرقم 11111 في الصفحة الأولى'), 'لم يُستبدل'));
      await tool(page, 'wordtool_format', 'تنسيق', use: [a, b], count: 2, options: () async {
        await tap(k('fmt_size_16'));
        await tap(k('fmt_font_Tahoma'));
        await go();
      }, check: (o) async => must((await paras(o[0])).length == (await paras(a)).length, 'الفقرات'));
      await tool(page, 'wordtool_page', 'الهوامش والاتجاه', use: [a], options: () async {
        await tap(k('page_orient_أفقي'));
        await go();
      }, check: (o) async => must((await paras(o[0])).isNotEmpty, 'النص'));
      await tool(page, 'wordtool_header', 'رأس وتذييل', use: [a], options: () async {
        await type('hf_header', 'مديرية تجريبية');
        await go();
      }, check: (o) async => must((await paras(o[0])).contains('محتوى الصفحة الثالثة'), 'النص'));
      await tool(page, 'wordtool_insert', 'إضافة إلى مستند', use: [b], options: () async {
        await tap(k('compose_add_box'));
        await type('block_text', 'ملاحظة مضافة');
        await tap(k('compose_ok'));
        await tap(k('compose_save'));
      }, check: (o) async {
        final p = await paras(o[0]);
        must(p.contains('فقرة مضافة') && p.contains('ملاحظة مضافة'), '$p');
      });
      await tool(page, 'wordtool_merge', 'دمج بترتيب الاختيار', use: [b, a], options: () => tap(k('merge_go')), check: (o) async {
        final p = await paras(o[0]);
        must(p.indexOf('فقرة مضافة') >= 0 && p.indexOf('فقرة مضافة') < p.indexOf('محتوى الصفحة الثالثة'), '$p');
      });
      await tool(page, 'wordtool_split', 'تقسيم', use: [a], count: 3, options: () => tap(k('split_go')),
          check: (o) async => must((await paras(o[2])).contains('محتوى الصفحة الثالثة'), 'الجزء الثالث'));
      await tool(page, 'wordtool_pages', 'استخراج صفحات', use: [a], options: () async {
        await type('pages_pick', '٢');
        await tap(k('pages_go'));
      }, check: (o) async {
        final p = await paras(o[0]);
        must(p.contains('محتوى الصفحة الثانية') && !p.contains('محتوى الصفحة الثالثة'), '$p');
      });
      await tool(page, 'wordtool_print', 'الطباعة', use: [a], options: () async {
        await tap(k('print_preview'), seconds: 60);
        await tap(find.byTooltip('حفظ في نيكسا'));
      }, check: (o) async => must((await pdfTexts(o[0])).join().contains('محتوى الصفحة الثالثة'), 'النص'));
      await tool(page, 'wordtool_compress', 'ضغط الصور', use: [c], options: () => tap(k('wc_3')), check: (o) async => must(o[0].size < c.size ~/ 2, '${o[0].size} من ${c.size}'));
      await tool(page, 'wordtool_compare', 'مقارنة', use: [a], options: () async {
        await pick([b]);
        await see(find.text('نتيجة المقارنة'));
        await tap(k('compare_save'));
      }, check: (o) async => must((await paras(o[0])).join(' ').contains('فقرة مضافة'), 'التقرير'));
    });
  });

  testWidgets('إكسل: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'إكسل', () async {
      const page = 'إكسل';
      final a = await seed(
          'رواتب.xlsx',
          xb.buildStyledXlsx([
            xb.XBuildSheet('الموظفين', const [
              ['الاسم الكامل', 'القسم', 'الراتب'],
              ['أحمد علي', 'المالية', '500'],
              ['سعد حسن', 'الإدارة', '700'],
              ['أحمد علي', 'المالية', '500'],
              ['', '', ''],
              ['زيد كريم', 'المالية', '300'],
            ]),
            xb.XBuildSheet('ثانية', const [
              ['الاسم الكامل', 'القسم', 'الراتب'],
              ['ليث نوري', 'الصيانة', '900'],
            ]),
          ]));
      final b = await seed(
          'رواتب محدثة.xlsx',
          xb.buildStyledXlsx([
            xb.XBuildSheet('الموظفين', const [
              ['الاسم الكامل', 'القسم', 'الراتب'],
              ['أحمد علي', 'المالية', '550'],
              ['سعد حسن', 'الإدارة', '700'],
              ['أحمد علي', 'المالية', '500'],
              ['', '', ''],
              ['زيد كريم', 'المالية', '300'],
            ]),
          ]));
      String c(Uint8List x, int r, int col, [int s = 0]) => cell(x, s, r, col);

      await tool(page, 'exceltool_new', 'جدول جديد بإجمالي', options: () async {
        await type('xcell_1_0', 'قلم');
        await type('xcell_1_1', '4');
        await type('xcell_1_2', '250');
        await type('xcell_1_3', '=B2*C2');
        await type('xcell_2_0', 'دفتر');
        await type('xcell_2_1', '2');
        await tap(k('xnew_total_sum'));
        await tap(k('xnew_save'));
      }, check: (o) async {
        final x = await bytesOf(o[0]);
        must(c(x, 1, 3) == '1000', 'المعادلة ${c(x, 1, 3)}');
        must(c(x, 3, 1) == '6', 'الإجمالي ${c(x, 3, 1)}');
      });
      await tool(page, 'exceltool_blank', 'جدول جديد: المحرر الكامل', options: () async {
        await see(find.byType(ExcelEditorScreen));
        await see(k('xed_formula'));
      });
      await tool(page, 'exceltool_convert', 'إكسل إلى PDF', options: () async {
        await tapText('اختر ملفات');
        await pick([a]);
        await tapText('إكسل ← PDF');
      }, check: (o) async => must((await pdfTexts(o[0])).join().contains('زيد كريم'), 'النص'));
      await tool(page, 'exceltool_images', 'جداول الصور: تنفتح', options: () => see(k('ai_tool_table')));
      await tool(page, 'exceltool_edit', 'المحرر ينفتح', use: [a], options: () async {
        await see(find.byType(ExcelEditorScreen));
        await see(k('xed_formula'));
      });
      await tool(page, 'exceltool_format', 'تنسيق', use: [a, b], count: 2, options: () async {}, check: (o) async => must(c(await bytesOf(o[0]), 1, 0) == 'أحمد علي', 'البيانات'));
      await tool(page, 'exceltool_totals', 'الإجمالي', use: [a], options: () => tap(k('totals_go')), check: (o) async {
        final s = xp.XlsxPkg(await bytesOf(o[0])).sheet(0);
        must(s.text(6, 2) == '2000', 'الإجمالي ${s.text(6, 2)}');
      });
      await tool(page, 'exceltool_chart', 'رسم بياني', use: [a], options: () async {
        await tap(k('col_0'));
        await tap(k('cols_go'));
        await wait(600);
        await tap(k('col_2'));
        await tap(k('cols_go'));
      }, check: (o) async => must(xp.XlsxPkg(await bytesOf(o[0])).parts.keys.any((p) => p.startsWith('xl/charts/')), 'الرسم'));
      await tool(page, 'exceltool_merge_cells', 'دمج نطاق', use: [a], options: () async {
        await tap(k('mc_range'));
        await type('mc_ref', 'a1:c1');
        await tap(k('mc_go'));
      }, check: (o) async => must(c(await bytesOf(o[0]), 0, 0) == 'الاسم الكامل', 'القيمة'));
      await tool(page, 'exceltool_text_cols', 'نص إلى أعمدة', use: [a], options: () async {
        await tap(k('col_0'));
        await tap(k('cols_go'));
      }, check: (o) async {
        final x = await bytesOf(o[0]);
        must(c(x, 1, 3) == 'أحمد' && c(x, 1, 4) == 'علي', '${c(x, 1, 3)} / ${c(x, 1, 4)}');
      });
      await tool(page, 'exceltool_empty', 'حذف الفارغ', use: [a], options: () async {}, check: (o) async => must(c(await bytesOf(o[0]), 4, 0) == 'زيد كريم', c(await bytesOf(o[0]), 4, 0)));
      await tool(page, 'exceltool_dupes', 'إزالة المكرر', use: [a], options: () => tap(k('cols_go')), check: (o) async {
        final x = await bytesOf(o[0]);
        must([for (var r = 1; r < 6; r++) c(x, r, 0)].where((v) => v == 'أحمد علي').length == 1, 'بقي مكرر');
      });
      await tool(page, 'exceltool_sort', 'فرز حسب الراتب', use: [a], options: () async {
        await tap(k('col_2'));
        await tap(k('cols_go'));
      }, check: (o) async => must(c(await bytesOf(o[0]), 1, 0) == 'زيد كريم', c(await bytesOf(o[0]), 1, 0)));
      await tool(page, 'exceltool_extract', 'تصفية بشرط', use: [a], options: () async {
        await tap(k('cond_add'));
        await type('cond_val_0', 'سعد');
        await tap(k('extract_go'));
      }, check: (o) async {
        final x = await bytesOf(o[0]);
        must(c(x, 1, 0) == 'سعد حسن' && c(x, 2, 0).isEmpty, c(x, 1, 0));
      });
      await tool(page, 'exceltool_search', 'بحث في عدة ملفات', use: [a, b], options: () async {
        await type('xsearch', 'زيد');
        await see(k('xsearch_count'));
        must(t.widget<Text>(k('xsearch_count')).data!.contains('صفان'), t.widget<Text>(k('xsearch_count')).data!);
      });
      await tool(page, 'exceltool_merge_files', 'دمج ملفات بترتيب الاختيار', use: [b, a], options: () => tap(k('mf_sheets')), check: (o) async {
        final x = xp.XlsxPkg(await bytesOf(o[0]));
        must(x.sheets.length == 3 && x.sheet(0).text(1, 2) == '550', '${x.sheets.length}');
      });
      await tool(page, 'exceltool_stack', 'دمج الأوراق', use: [a], options: () => tap(k('stack_go')), check: (o) async {
        final x = xp.XlsxPkg(await bytesOf(o[0]));
        final all = [for (var s = 0; s < x.sheets.length; s++) for (var r = 0; r < 8; r++) x.sheet(s).text(r, 0)];
        must(all.contains('ليث نوري') && all.contains('زيد كريم'), '$all');
      });
      await tool(page, 'exceltool_batch', 'معالجة دفعة واحدة', use: [a, b], count: 2, options: () => tap(k('bstep_go')), check: (o) async => must(c(await bytesOf(o[0]), 3, 0) == 'زيد كريم', c(await bytesOf(o[0]), 3, 0)));
      await tool(page, 'exceltool_print', 'الطباعة: نطاق خلايا', use: [a], options: () async {
        await see(k('print_cells'), seconds: 60);
        await type('print_cells', 'A1:B3');
        await tap(k('print_cells_apply'));
        await wait(1500);
        await tap(k('print_preview'), seconds: 60);
        await tap(find.byTooltip('حفظ في نيكسا'));
      }, check: (o) async {
        final x = (await pdfTexts(o[0])).join();
        must(x.contains('سعد حسن') && !x.contains('زيد كريم'), x);
      });
      await tool(page, 'exceltool_split', 'كل ورقة في ملف', use: [a], count: 2, options: () => tap(k('split_sheets')), check: (o) async => must(c(await bytesOf(o[1]), 1, 0) == 'ليث نوري', 'الورقة الثانية'));
      await tool(page, 'exceltool_split', 'ورقة لكل قسم', use: [a], options: () async {
        await tap(k('split_col'));
        await tap(k('col_1'));
        await tap(k('cols_go'));
      }, check: (o) async => must(xp.XlsxPkg(await bytesOf(o[0])).sheets.length >= 2, 'الأوراق'));
      await tool(page, 'exceltool_report', 'تقرير', use: [a], count: 2, options: () async {}, check: (o) async => must(o[1].name.endsWith('.docx'), o[1].name));
      await tool(page, 'exceltool_compare', 'مقارنة', use: [a], count: 2, options: () async {
        await pick([b]);
        await tap(k('cmp_cells'));
      }, check: (o) async => must(o[1].name.contains('مظللة'), o[1].name));
    });
  });

  testWidgets('بوربوينت: كل الأدوات من الشاشة', (tester) async {
    await run(tester, 'بوربوينت', () async {
      const page = 'بوربوينت';
      final a = await seed('عرض.pptx', deckFixture), b = await seed('ثانٍ.pptx', extractSlides(deckFixture, [1, 4]));
      Future<PptxPkg> deck(StoredFile f) async => PptxPkg(await bytesOf(f));

      await tool(page, 'pptxtool_edit', 'المحرر: فتح وكتابة وحفظ', use: [a], options: () async {
        await see(find.byType(PptxEditorScreen));
        await wait(1500);
        final s = t.state<PptxEditorScreenState>(find.byType(PptxEditorScreen));
        s.startEdit(s.shapes.first);
        await wait(500);
        s.selectText(0, s.ed.text.length);
        s.insertText('عنوان من الجهاز');
        await tap(k('ped_bold'));
        s.endEdit();
        await tap(k('ped_addslide'));
        await wait(600);
        must(s.count == 7, 'الشرائح ${s.count}');
        s.insertShape('star5');
        await wait(400);
        await tap(k('ped_undo'));
        await tap(k('ped_save'));
      }, check: (o) async {
        final p = await deck(o[0]);
        must(p.slides.length == 7, '${p.slides.length}');
        must(slidesOutline(p).contains('عنوان من الجهاز'), 'النص لم يُحفظ');
      });
      await tool(page, 'pptxtool_blank', 'عرض جديد', options: () async {
        await see(find.byType(PptxEditorScreen));
        await wait(800);
        must(t.state<PptxEditorScreenState>(find.byType(PptxEditorScreen)).count == 1, 'العدد');
      });
      await tool(page, 'pptxtool_show', 'عرض الشرائح ملء الشاشة', use: [a], options: () async {
        await see(find.byType(SlideShowScreen));
        await wait(1200);
        final s = t.state<SlideShowScreenState>(find.byType(SlideShowScreen));
        for (var i = 0; i < 3; i++) {
          s.next();
          await wait(1300);
        }
        must(s.slideIndex >= 1, 'لم يتقدم العرض');
        await tap(k('show_exit'));
        await wait(1200);
        must(find.byType(SlideShowScreen).evaluate().isEmpty, 'لم يُغلق العرض');
      });
      await tool(page, 'pptxtool_replace', 'بحث واستبدال', use: [a], options: () async {
        await type('pr_find', 'المحور');
        await type('pr_repl', 'البند');
        await tap(k('form_ok'));
      }, check: (o) async => must(slidesOutline(await deck(o[0])).contains('البند الأول'), 'لم يُستبدل'));
      await tool(page, 'pptxtool_merge', 'دمج', use: [a, b], options: () => tap(k('form_ok')), check: (o) async => must((await deck(o[0])).slides.length == 8, '${(await deck(o[0])).slides.length}'));
      await tool(page, 'pptxtool_split', 'تقسيم', use: [a], count: 3, options: () async {
        await type('ps_every', '2');
        await tap(k('form_ok'));
      }, check: (o) async {
        for (final x in o) {
          must((await deck(x)).slides.length == 2, x.name);
        }
      });
      await tool(page, 'pptxtool_extract', 'استخراج', use: [a], options: () async {
        await type('pe_pick', '2، 5');
        await tap(k('form_ok'));
      }, check: (o) async => must((await deck(o[0])).slides.length == 2, 'العدد'));
      await tool(page, 'pptxtool_compress', 'ضغط الصور', use: [a], options: () async {
        await tap(k('pc_3'));
        await wait(1500);
      });
      await tool(page, 'pptxtool_pdf', 'إلى PDF', use: [a, b], count: 2, check: (o) async {
        final x = await pdfTexts(o[0]);
        must(x.length == 5, 'الصفحات ${x.length} (المخفية لا تُطبع)');
      });
      await tool(page, 'pptxtool_images', 'إلى صور', use: [b], count: 2, check: (o) async {
        final x = img.decodeImage(await bytesOf(o[0]))!;
        must(x.width > 1500, '${x.width}×${x.height}');
      });
    });
  });

  testWidgets('أدوات الإنترنت من الشاشة (إذا توفرت المفاتيح)', (tester) async {
    if (!GroqClient().hasKey) {
      step('E2E online: لا مفاتيح في هذه النسخة');
      return;
    }
    await run(tester, 'الإنترنت', () async {
      final word = await seed('خطاب.docx', buildComposedDocx(const WDocSpec(blocks: [WHeading('كتاب شكر'), WPara('نشكركم على جهودكم الكبيره في انجاز العمل بالموعد المحدد'), WPara('هذا الاجتماع سوف يعقد يوم الاحد القادم')])));
      final xlsx = await seed(
          'مبيعات.xlsx',
          xb.buildStyledXlsx([
            xb.XBuildSheet('المبيعات', const [
              ['الشهر', 'المبلغ'],
              ['كانون الثاني', '1200'],
              ['شباط', '900'],
              ['آذار', '4000'],
            ]),
          ]));
      final pdf = await seed('نبذة.pdf', await samplePdf(['نيكسا برنامج لإدارة الملفات والأرشفة', 'يعمل على الهاتف والحاسبة بدون إنترنت']));
      final pic = await seed('كتابة.png', await addMark(img.encodePng(img.Image(width: 1400, height: 360)..clear(img.ColorRgb8(255, 255, 255))), text: 'كشف المخازن', place: MarkPlace.center, opacity: 1, sizePct: 14, color: 0xFF000000));

      await tool('وورد', 'wordtool_proof', 'تدقيق إملائي', use: [word], seconds: 180, options: () => tap(k('proof_apply'), seconds: 120), check: (o) async {
        final p = docxParaTexts(await bytesOf(o[0])).join(' ');
        must(p.contains('الكبيرة') || p.contains('إنجاز'), p);
      });
      await tool('وورد', 'wordtool_summary', 'تلخيص وورد', use: [word], count: 2, seconds: 180, options: () => tap(k('sum_medium')), check: (o) async => must(o[0].size > 500, 'الملخص'));
      await tool('إكسل', 'exceltool_ai', 'تحليل البيانات', use: [xlsx], count: 2, seconds: 180, options: () async {}, check: (o) async => must(utf8.decode(await bytesOf(o[1])).length > 80, 'التحليل'));
      await tool('أدوات PDF', 'pdftool_summary', 'تلخيص PDF', use: [pdf], count: 2, seconds: 180, options: () => tap(k('pdftool_go')), check: (o) async => must(utf8.decode(await bytesOf(o[1])).length > 20, 'الملخص'));
      await tool('أدوات PDF', 'pdftool_translate', 'ترجمة وورد', seconds: 180, options: () async {
        await tap(k('ai_tool_translate'));
        await tap(k('tr_files'));
        await pick([word]);
      }, check: (o) async {
        final p = docxParaTexts(await bytesOf(o[0])).join(' ');
        must(RegExp('[A-Za-z]{4,}').hasMatch(p), p);
      });
      await tool('أدوات الصور', 'imgtool_ocr', 'نص من صورة', count: 2, seconds: 260, options: () async {
        await tap(k('ai_tool_ocr'));
        await pick([pic]);
      }, check: (o) async => must(utf8.decode(await bytesOf(o[0])).contains('المخازن'), utf8.decode(await bytesOf(o[0]))));
      StoredFile? speech;
      await tool('الصوت', 'audtool_tts', 'النص إلى صوت', seconds: 240, options: () async {
        await type('tts_text', 'مرحباً بكم في برنامج نيكسا');
        await tap(k('tts_go'));
      }, check: (o) async {
        must((await probeMedia(o[0].path)).duration > 0.8, 'المدة');
        speech = await store.addFile('كلام.mp3', o[0].path);
      });
      if (speech != null) {
        await tool('الصوت', 'audtool_stt', 'الصوت إلى نص', use: [speech!], options: () async {
          await tap(k('stt_go'));
          await see(k('stt_text'), seconds: 120);
          final s = t.widget<SelectableText>(k('stt_text')).data!;
          must(s.contains('مرحب') || s.contains('برنامج'), s);
        });
      }
    });
  });
}
