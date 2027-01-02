import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_move.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/page_upright.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/fill/fill_screen.dart' show fillChunk;
import 'package:flutter/foundation.dart' show compute;
import 'package:nexa/core/convert/conversions.dart';
import 'package:nexa/core/work/background_work.dart';
import 'package:nexa/core/convert/fonts.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/core/media/media_commands.dart';
import 'package:nexa/core/media/media_runner.dart';
import 'package:nexa/features/image_tools/watermark.dart';
import 'package:nexa/features/video_tools/video_tools_screen.dart' show blankOverlay;
import 'package:nexa/core/pdf/pdf_crypt.dart';
import 'package:nexa/core/word/word_compare.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_tools.dart';
import 'package:nexa/core/print/print_layout.dart';
import 'package:nexa/core/word/docx_model.dart' as wm;
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/core/excel/xlsx_edit.dart' as xe;
import 'package:nexa/features/print/print_options_screen.dart';
import 'package:nexa/core/excel/excel_analyze.dart' as xa;
import 'package:nexa/core/excel/excel_build.dart' as xb;
import 'package:nexa/core/excel/excel_chart.dart' as xc;
import 'package:nexa/core/excel/excel_ops.dart' as xo;
import 'package:nexa/core/excel/xlsx_pkg.dart' as xp;
import 'package:nexa/core/pdf/pdf_edit.dart';
import 'package:nexa/core/pdf/pdf_pages.dart';
import 'package:nexa/core/pdf/pdf_stamp.dart';
import 'package:nexa/core/update/android_update.dart';
import 'package:nexa/core/update/installer.dart';
import 'package:nexa/core/update/update_check.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/device_folder.dart';
import 'package:nexa/features/pdf_edit/pdf_edit_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:nexa/sections.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image/image.dart' as img;

import 'fixtures.dart';

/// اختبار على جهاز حقيقي (محاكي أندرويد، وويندوز): نفس خطوات المستخدم بالضبط.
/// كل خطوة تطبع NEXA-STEP حتى إذا انهار البرنامج نعرف وين بالضبط من السجل.
void step(String s) => debugPrint('NEXA-STEP $s');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<Uint8List> samplePdf() async {
    final fonts = await loadPdfFonts();
    final d = pw.Document();
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      theme: fonts.theme,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text('تقرير الجرد الشهري', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 20)),
        pw.Text('Monthly Report 2026'),
      ]),
    ));
    return d.save();
  }

  testWidgets('كل الأقسام وكل التبويبات تنفتح بدون خطأ', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 10));
    for (var gi = 0; gi < sectionGroups.length; gi++) {
      await tester.tap(find.byKey(Key('sheet_$gi')));
      await tester.pump(const Duration(milliseconds: 600));
      for (final s in sectionGroups[gi].sections) {
        step('section ${s.title}');
        final f = find.descendant(of: find.byType(Card), matching: find.text(s.title));
        // القائمة العمودية للورقة (مو الصفحات الأفقية): ننزل لحد ما البطاقة تصير قابلة للضغط
        // (ممكن تكون مبنية بس تحت شريط التبويبات، فـ scrollUntilVisible وحده ما يكفي)
        final down = find
            .descendant(
              of: find.byType(PageView),
              matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
            )
            .hitTestable()
            .first; // داخل الورقة نفسها، لا التبويب الجانبي
        for (var k = 0; k < 40 && f.hitTestable().evaluate().isEmpty; k++) {
          await tester.drag(down, const Offset(0, -150));
          await tester.pump(const Duration(milliseconds: 150));
        }
        await tester.tap(f.hitTestable().first);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(tester.takeException(), isNull, reason: s.title);
        for (var j = 0; j < s.tabs.length; j++) {
          step('tab ${s.title} / ${s.tabs[j]}');
          final tab = find.byKey(Key('hub_tab_$j'));
          final center = tester.getCenter(tab);
          final hit = tester.hitTestOnBinding(center);
          final owners = [
            for (final e in hit.path)
              if (e.target is RenderObject) '${(e.target as RenderObject).debugCreator}'.split('←').first.trim(),
          ];
          final reachable = hit.path.any((e) => e.target == tester.renderObject(tab));
          if (!reachable) {
            step('BLOCKED tab $j at $center by: ${owners.take(12).join(' | ')}');
            for (final t in [BottomSheet, AlertDialog, Dialog, SimpleDialog, SnackBar]) {
              final f = find.byType(t);
              if (f.evaluate().isNotEmpty) {
                final texts = find.descendant(of: f.first, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList();
                step('OPEN $t: $texts');
              }
            }
          }
          expect(reachable, isTrue, reason: 'زر التبويب ${s.tabs[j]} مغطّى بشي ثاني: ${owners.take(6).join(' | ')}');
          await tester.tap(tab);
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
          expect(tester.takeException(), isNull, reason: '${s.title} / ${s.tabs[j]}');
          expect(find.byType(pageFor(s.tabs[j]).runtimeType), findsWidgets);
        }
        for (final t in [BottomSheet, AlertDialog, Dialog, SimpleDialog]) {
          final f = find.byType(t);
          if (f.evaluate().isNotEmpty) {
            final texts = find.descendant(of: f.first, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).toList();
            step('OPEN after ${s.title}: $t $texts');
          }
        }
        expect(find.byType(BottomSheet), findsNothing, reason: 'نافذة مفتوحة بروحها بقسم ${s.title}');
        expect(find.byType(AlertDialog), findsNothing, reason: 'نافذة مفتوحة بروحها بقسم ${s.title}');
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
    }
    step('sections done');
  });

  testWidgets('محرر PDF: قراءة وتعديل وحفظ وشاشة المحرر', (tester) async {
    step('pdf init');
    await pdfrxFlutterInitialize();
    final bytes = await samplePdf();
    step('pdf open');
    final doc = await PdfDocument.openData(bytes, sourceName: 'a');
    step('pdf blocks');
    final r = await loadTextBlocks(doc, 0);
    step('pdf blocks ${r.blocks.map((b) => b.text).toList()}');
    expect(r.blocks.map((b) => b.text), containsAll(['تقرير الجرد الشهري', 'Monthly Report 2026']));
    await doc.dispose();
    step('pdf apply');
    final title = r.blocks.firstWhere((b) => b.text == 'تقرير الجرد الشهري');
    final res = await applyPdfEdits(
        bytes, [ReplaceTextEdit(title, 'تقرير الجرد السنوي'), const AddTextEdit(0, 100, 400, 'Device note')], await loadPdfFonts());
    final d2 = await PdfDocument.openData(res.bytes, sourceName: 'b');
    final after = (await loadTextBlocks(d2, 0)).blocks.map((b) => b.text).toList();
    step('pdf after $after');
    expect(after, containsAll(['تقرير الجرد السنوي', 'Device note', 'Monthly Report 2026']));
    expect(after, isNot(contains('تقرير الجرد الشهري')));
    await d2.dispose();
    final one = await singlePage(res.bytes, 0);
    expect(one.length, greaterThan(100));
    step('pdf screen');
    await tester.pumpWidget(MaterialApp(home: PdfEditScreen(name: 'a.pdf', bytes: bytes)));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('pdf_mode')), findsOneWidget);
    step('pdf done');
  });


  testWidgets('محرر PDF بملفات حقيقية: ليبر أوفيس، نموذج بحقول، صفحة مدوّرة، صورة كبيرة ممسوحة', (tester) async {
    await pdfrxFlutterInitialize();
    // ملف ممسوح (صورة كبيرة بدون نص) مثل ورقة مصوّرة
    final big = img.Image(width: 2480, height: 3508);
    img.fill(big, color: img.ColorRgb8(250, 250, 245));
    img.fillRect(big, x1: 200, y1: 300, x2: 2200, y2: 500, color: img.ColorRgb8(20, 20, 20));
    final scanned = pw.Document()
      ..addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(img.encodeJpg(big, quality: 85)), fit: pw.BoxFit.fill)));
    // صفحة ضخمة مثل ملفات الماسحات (مقاسها بالبكسل: 2480×3508 نقطة)
    final huge = pw.Document()
      ..addPage(pw.Page(
          pageFormat: const PdfPageFormat(2480, 3508),
          build: (_) => pw.Center(child: pw.Text('Huge scanned page', style: const pw.TextStyle(fontSize: 90)))));
    final files = <String, Uint8List>{
      'huge': await huge.save(),
      'libreoffice': libreLetter,
      'form': formPdf,
      'rotated': rotatedLetter,
      'scanned': await scanned.save(),
    };
    for (final e in files.entries) {
      step('real ${e.key} blocks');
      final d = await PdfDocument.openData(e.value, sourceName: e.key);
      final r = await loadTextBlocks(d, 0);
      step('real ${e.key}: ${r.blocks.map((b) => b.text).take(8).toList()} rot=${r.geom.rotation}');
      await d.dispose();
      if (r.blocks.isNotEmpty) {
        final res = await applyPdfEdits(e.value, [ReplaceTextEdit(r.blocks.first, 'تم التعديل')], await loadPdfFonts());
        final d2 = await PdfDocument.openData(res.bytes, sourceName: '${e.key}-2');
        final after = (await loadTextBlocks(d2, 0)).blocks.map((b) => b.text).toList();
        await d2.dispose();
        step('real ${e.key} after: ${after.take(8).toList()}');
        expect(after, contains('تم التعديل'), reason: e.key);
      }
      step('real ${e.key} screen');
      await tester.pumpWidget(MaterialApp(home: PdfEditScreen(name: '${e.key}.pdf', bytes: e.value)));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.takeException(), isNull, reason: e.key);
      expect(find.byKey(const Key('pdf_mode')), findsOneWidget);
      // ضغطة على نص (مثل المستخدم) تفتح نافذة التعديل
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
    step('real done');
  });

  testWidgets('المحوّل على الجهاز: كل التحويلات بدون ذكاء اصطناعي', (tester) async {
    final tmp = await getTemporaryDirectory();
    final pdf = File('${tmp.path}/s.pdf')..writeAsBytesSync(await samplePdf());
    final txt = File('${tmp.path}/s.txt')..writeAsStringSync('سطر عربي\nSecond line 123\n');
    for (final (kind, f) in [(FileKind.text, txt), (FileKind.pdf, pdf)]) {
      for (final c in conversionsFor({kind}).where((c) => !c.ai)) {
        step('convert ${c.id}');
        final out = await c.run([(name: f.uri.pathSegments.last, path: f.path)]);
        expect(out, isNotEmpty, reason: c.id);
        expect(out.every((o) => o.$2.length > 50), isTrue, reason: c.id);
      }
    }
    step('convert done');
  });

  testWidgets('المدقق والتعبئة على الجهاز: آلاف الصفوف بخيط منفصل، الشاشة تبقى تتحرك، والنتيجة صحيحة', (tester) async {
    step('bg start');
    const n = 3000;
    List<String> p(int i) => ['${60000000 + i}', 'منتسب تجريبي رقم $i', i % 3 == 0 ? 'عريف' : 'جندي'];
    final header = ['الرقم الإحصائي', 'الاسم', 'الرتبة'];
    final ref = loadTableFile('مرجع.xlsx', buildXlsx([('المرجع', [header, for (var i = 0; i < n; i++) p(i)])]));
    final tgt = loadTableFile('ملف.xlsx',
        buildXlsx([('الملف', [header, for (var i = 0; i < n; i++) if (i % 50 == 0) [p(i)[0], p(i)[1], 'رائد'] else p(i)])]));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: CircularProgressIndicator()))));
    // الشاشة ترسم إطارات وهي تدقق (ما توكف)
    var frames = 0;
    final job = checkInBackground([ref], [tgt], const CheckOptions());
    var done = false;
    job.whenComplete(() => done = true);
    final sw = Stopwatch()..start();
    while (!done && sw.elapsed.inSeconds < 120) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final rep = await job;
    step('bg check ${sw.elapsedMilliseconds} ms, frames=$frames');
    expect(rep.sheets.single.count(RowStatus.diff), n ~/ 50);
    expect(rep.sheets.single.count(RowStatus.match), n - n ~/ 50);
    final e = buildCorrections(rep).entries.single;
    final fixed = loadTableFile('مصحح.xlsx', await applyInBackground(e.key, e.value, true));
    expect(runCheck([ref], [fixed]).sheets.single.count(RowStatus.diff), 0);
    step('bg apply ok');
    // شاشة النتائج: دائرة «مختلف» تطلع أسماءهم
    await tester.pumpWidget(MaterialApp(
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      home: CheckResultsScreen(report: rep, refs: [ref]),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checker_status_diff')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('checker_names_list')), findsOneWidget);
    expect(find.text('منتسب تجريبي رقم 0'), findsWidgets);
    step('bg names ok');
    // التعبئة: ٤٥ سجل بدفعات (وورد + PDF) على الجهاز
    final fonts = await loadDrawFonts();
    final tpl = buildDocx(paragraphs: ['الاسم: {{الاسم}}', 'الرقم: {{الرقم}}']);
    final vals = [for (var i = 0; i < 45; i++) {'الاسم': 'منتسب $i', 'الرقم': '${100 + i}'}];
    final filled = <(Uint8List, Uint8List?)>[];
    for (var s = 0; s < vals.length; s += 20) {
      filled.addAll(await compute(fillChunk, (tpl, vals.sublist(s, s + 20 > vals.length ? vals.length : s + 20), fonts, false)));
    }
    expect(filled.length, 45);
    for (var i = 0; i < 45; i++) {
      expect(parseDocx(filled[i].$1).plainText, contains('منتسب $i'));
      expect(filled[i].$2, isNotNull);
    }
    step('bg fill ok');
    // الخدمة الأمامية (الشغل يكمل بالخلفية): تشتغل وتتحدث وتوكف بدون خطأ
    expect(await BackgroundWork.start('اختبار الخلفية'), isTrue);
    BackgroundWork.update(0.5, 'نص الشغل');
    await Future<void>.delayed(const Duration(seconds: 2));
    BackgroundWork.update(1, 'خلص');
    await BackgroundWork.stop();
    step('bg service ok');
  });

  testWidgets('تحديث من داخل البرنامج: تنزيل، إيقاف، استئناف بدون إعادة، ونفس الحجم', (tester) async {
    if (!Platform.isAndroid) return;
    final u = await checkForUpdate('0.0.1');
    expect(u, isNotNull);
    expect(u!.apk, isNotNull);
    step('update url ${u.apk}');
    var lastGot = 0;
    var total = 0;
    var stop = false;
    var shown = 0;
    final first = await fetchAndroidUpdate(u.version, u.apk!, cancelled: () => stop, onProgress: (g, t) {
      if (g * 20 ~/ t > shown) {
        shown = g * 20 ~/ t;
        step('update progress $g / $t');
      }
      lastGot = g;
      total = t;
      if (g > t * 0.15) stop = true; // نوقف بعد 15% مثل ضغط "إيقاف"
    });
    step('update paused at $lastGot / $total');
    expect(first, isNull, reason: 'الإيقاف يرجع بدون ملف');
    expect(lastGot, greaterThan(0));
    var firstAfterResume = -1;
    final resumedAt = DateTime.now();
    step('update resume');
    final file = await fetchAndroidUpdate(u.version, u.apk!, onProgress: (g, t) {
      if (firstAfterResume < 0) firstAfterResume = g;
    });
    step('update done ${file?.path} first-after-resume $firstAfterResume');
    expect(file, isNotNull);
    expect(firstAfterResume, greaterThanOrEqualTo((lastGot * 0.8).round()), reason: 'يكمل من حيث وقف، مو من الصفر');
    final len = await file!.length();
    expect(len, total, reason: 'الحجم يطابق ملف الإصدار');
    final head = await file.openRead(0, 2).first;
    expect(head, [0x50, 0x4B], reason: 'ملف APK صحيح (ZIP)');
    // مرة ثانية: ما يعيد التنزيل
    final sw = Stopwatch()..start();
    final again = await fetchAndroidUpdate(u.version, u.apk!);
    expect(again?.path, file.path);
    expect(sw.elapsedMilliseconds, lessThan(3000), reason: 'ما ينزل مرة ثانية');
    step('update all ok');
    // سكربت المحاكي يطلّع البرنامج للخلفية ٤٠ ثانية بعد «update resume»: ننتظر يرجع قبل اختبارات الشاشات
    // (بالخلفية ما ترتسم الشاشة، فالتنقل بين الصفحات ما يكمل)
    if (Platform.isAndroid) {
      while (DateTime.now().difference(resumedAt) < const Duration(seconds: 50)) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      for (var i = 0; i < 90 && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      step('update: back to app ${WidgetsBinding.instance.lifecycleState}');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  Future<(bool, Duration)> waitStarted(File marker, Duration limit) async {
    final sw = Stopwatch()..start();
    while (sw.elapsed < limit) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (marker.existsSync()) return (true, sw.elapsed);
    }
    return (false, sw.elapsed);
  }

  testWidgets('ويندوز: سكربت التحديث الحقيقي (منفصل مثل البرنامج) — برنامج عالق ينسكر بالقوة، الملفات تنسخ، ويرجع يفتح', (tester) async {
    if (!Platform.isWindows) return;
    final base = await Directory.systemTemp.createTemp('nexa_upd');
    final from = Directory('${base.path}\\جديد new')..createSync();
    final to = Directory('${base.path}\\البرنامج app')..createSync();
    File('${from.path}\\data.txt').writeAsStringSync('v2');
    File('${to.path}\\data.txt').writeAsStringSync('v1');
    File('${from.path}\\start.cmd').writeAsStringSync('@echo off\r\necho started> "%~dp0started.txt"\r\n');
    final hung = await Process.start('powershell', ['-NoProfile', '-Command', 'Start-Sleep -Seconds 600']);
    final script = File('${base.path}\\upd.ps1');
    await startWindowsUpdater(
        script, windowsUpdaterScript(pid: hung.pid, from: from.path, to: to.path, exe: 'start.cmd', image: 'powershell.exe', waitSeconds: 4));
    final (ok, took) = await waitStarted(File('${to.path}\\started.txt'), const Duration(seconds: 60));
    step('updater hung ${took.inSeconds}s ok=$ok');
    expect(ok, isTrue, reason: 'التحديث ما كمل');
    expect(took.inSeconds, greaterThanOrEqualTo(3), reason: 'ينتظر البرنامج شوية قبل ما يسكّره');
    expect(File('${to.path}\\data.txt').readAsStringSync(), 'v2');
    expect(await hung.exitCode.timeout(const Duration(seconds: 10)), isNot(0), reason: 'البرنامج العالق انسكر');
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(script.existsSync(), isFalse, reason: 'السكربت يمسح نفسه');
    // نافذة start.cmd تأخذ التركيز من البرنامج: نطبّق تغيير التركيز داخل الاختبار نفسه،
    // وإلا ينطبق بعد ما ينتهي الاختبار على FocusManager منتهي (A FocusManager was used after being disposed)
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('ويندوز: السكربت ما ينتظر برنامج ثاني أخذ نفس الرقم، ويكمل فوراً إذا البرنامج مسكّر', (tester) async {
    if (!Platform.isWindows) return;
    final base = await Directory.systemTemp.createTemp('nexa_upd2');
    final from = Directory('${base.path}\\new')..createSync();
    final to = Directory('${base.path}\\app')..createSync();
    File('${from.path}\\start.cmd').writeAsStringSync('@echo off\r\necho started> "%~dp0started.txt"\r\n');
    final other = await Process.start('powershell', ['-NoProfile', '-Command', 'Start-Sleep -Seconds 120']);
    // تشخيص: نفس السكربت بس متزامن، ونطبع أي خطأ يطلعه
    final diag = File('${base.path}\\diag.ps1');
    final body = windowsUpdaterScript(pid: other.pid, from: from.path, to: to.path, exe: 'start.cmd')
        .replaceFirst(r"$ErrorActionPreference = 'SilentlyContinue'", r"$ErrorActionPreference = 'Continue'")
        .replaceAll('| Out-Null', '');
    await diag.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(body)]);
    final r = await Process.run('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', diag.path])
        .timeout(const Duration(seconds: 40));
    for (final l in '${r.stdout}\n${r.stderr}'.split('\n').take(40)) {
      if (l.trim().isNotEmpty) step('PS> ${l.trimRight()}');
    }
    step('PS exit ${r.exitCode}; marker=${File('${to.path}\\started.txt').existsSync()}');
    final mk = File('${to.path}\\started.txt');
    if (mk.existsSync()) mk.deleteSync();
    await startWindowsUpdater(File('${base.path}\\a.ps1'), windowsUpdaterScript(pid: other.pid, from: from.path, to: to.path, exe: 'start.cmd'));
    final (ok, took) = await waitStarted(File('${to.path}\\started.txt'), const Duration(seconds: 30));
    step('updater reused pid ${took.inSeconds}s ok=$ok');
    expect(ok, isTrue);
    expect(took.inSeconds, lessThan(10), reason: 'ما ينتظر البرنامج الثاني');
    other.kill();
    // نافذة start.cmd تأخذ التركيز من البرنامج: نطبّق تغيير التركيز داخل الاختبار نفسه،
    // وإلا ينطبق بعد ما ينتهي الاختبار على FocusManager منتهي (A FocusManager was used after being disposed)
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  });

  testWidgets('الأرشفة على الجهاز: قارئ العربي بدون إنترنت + شاشات القسم (اضبارة، وثيقة، تعليم المواضع)', (tester) async {
    step('archive: open store');
    final root = Directory('${(await getTemporaryDirectory()).path}/archive_it_${DateTime.now().millisecondsSinceEpoch}');
    final ctx = await ArchiveCtx.open(root.path);
    final s = ctx.store;
    // كتاب اختبار (بيانات وهمية) يتصنع على الجهاز نفسه
    final fonts = await loadPdfFonts();
    final d = pw.Document();
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        pw.Positioned(
            left: 150,
            top: 250,
            child: pw.Text('الموضوع / تعميم اداري', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: fonts.bold, fontSize: 18))),
        pw.Positioned(
            left: 60,
            top: 150,
            child: pw.Text('٨١٢/٢/٤٥', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(font: fonts.bold, fontSize: 16))),
      ]),
    ));
    final pdf = await PdfDocument.openData(await d.save(), sourceName: 'it_letter');
    final p = pdf.pages.first;
    final w = (p.width * 2.5).round(), h = (p.height * 2.5).round();
    final r = (await p.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF))!;
    final page = img.Image.fromBytes(width: r.width, height: r.height, bytes: Uint8List.fromList(r.pixels).buffer, order: img.ChannelOrder.bgra, numChannels: 4)
        .convert(numChannels: 3);
    r.dispose();
    await pdf.dispose();
    final pageFile = File('${root.path}/letter.png')..writeAsBytesSync(img.encodePng(page));

    step('archive: offline arabic OCR on device');
    final engine = await ctx.engine();
    expect(engine, isNotNull, reason: 'قارئ العربي لازم يكون موجود على الجهاز');
    final crop = Zone('subject', 120 / 595, 244 / 842, 440 / 595, 282 / 842).crop(page);
    final o = await engine!.recognize(Uint8List.fromList(img.encodePng(crop)), psm: 6);
    step('archive: ocr="${o.text}" conf=${o.confidence}');
    expect(cleanSubject(o.text), contains('تعميم'));
    expect(o.confidence, greaterThan(50));

    step('archive: screens');
    s.ownUnit = 'وحدة الاختبار';
    final y = s.addYear(2026);
    final f = s.addFolder(s.addSection(y.id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final doc = await s.addDoc(f, DocKind.incoming, [pageFile], doubts: {'number', 'date', 'subject', 'unit'});
    await ctx.commit();
    await tester.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ArchiveScreen())));
    await tester.pumpAndSettle();
    // بطاقة «سنة جديدة» قد تنزل بالإضبارة تحت الشاشة الصغيرة: ننزل إليها مثل المستخدم
    if (find.byKey(const Key('archive_folder_٤٥/٢')).evaluate().isEmpty) {
      await tester.scrollUntilVisible(find.byKey(const Key('archive_folder_٤٥/٢')), 150, scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first);
    }
    expect(find.text('تعاميم'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('archive_folder_٤٥/٢')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_folder_٤٥/٢')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_add_out')), findsOneWidget);
    expect(find.byKey(const Key('archive_add_in')), findsOneWidget);
    await tester.tap(find.byKey(Key('archive_doc_${doc.id}')));
    await tester.pumpAndSettle();
    // بالهاتف الأزرار تحت القائمة: ننزل مثل المستخدم
    final list = find.descendant(of: find.byKey(const Key('archive_doc_form')), matching: find.byType(Scrollable)).first;
    expect(find.byKey(const Key('archive_approve')).hitTestable(), findsOneWidget, reason: 'الاعتماد ظاهر دائماً بلا نزول');
    await tester.scrollUntilVisible(find.byKey(const Key('archive_attach')), 250, scrollable: list);
    expect(find.byKey(const Key('archive_attach')), findsOneWidget, reason: 'زر إضافة مرفق للكتاب');
    // تعليم المواضع ينفتح على صورة الوثيقة
    await tester.ensureVisible(find.byKey(const Key('archive_teach')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_teach')));
    // قبل ما تنفتح يفحص الصفحة (وين «العدد/التاريخ/الموضوع») بالقارئ: ننتظره مثل المستخدم
    for (var i = 0; i < 120 && find.byKey(const Key('archive_zone_canvas')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_zone_canvas')), findsOneWidget);
    expect(find.byKey(const Key('archive_zone_mode')), findsOneWidget, reason: 'رسم/تكبير');
    expect(find.byKey(const Key('archive_zone_undo')), findsOneWidget, reason: 'تراجع خطوة');
    for (final k in ['archive_zone_zoom_in', 'archive_zone_zoom_out', 'archive_zone_fit']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('archive_zone_zoom_in')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_zone_fit')));
    await tester.pumpAndSettle();
    // مربع رقم الاضبارة بخط اليد موجود للواردة بس
    expect(find.textContaining('بخط اليد'), doc.kind == DocKind.incoming ? findsWidgets : findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final list2 = find.descendant(of: find.byKey(const Key('archive_doc_form')), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const Key('archive_grade')), -250, scrollable: list2);
    expect(find.byKey(const Key('archive_grade')), findsOneWidget);
    await tester.tap(find.text('ب').first);
    await tester.pumpAndSettle();
    expect(ArchiveCtx.current!.store.docs.firstWhere((x) => x.id == doc.id).grade, 'ب', reason: 'اختيار الصنف من الشاشة');
    step('archive: grade ok');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    // فهرس الأضابير بالقائمة، والمرجع بيه النماذج حسب الصنف والتعلم من ملف معبّى
    await tester.tap(find.byKey(const Key('archive_menu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('فهرس الأضابير'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    // الشاشة قد تكون نازلة إلى الأضابير: نصعد إلى زر المراجع مثل المستخدم
    if (find.byKey(const Key('archive_reference')).evaluate().isEmpty) {
      await tester.scrollUntilVisible(find.byKey(const Key('archive_reference')), -150, scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first);
    }
    await tester.ensureVisible(find.byKey(const Key('archive_reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ref_part_templates')));
    await tester.pumpAndSettle();
    final refList = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('learn_index')), 250, scrollable: refList);
    expect(find.byKey(const Key('tpl_reg_ج')), findsOneWidget);
    expect(find.byKey(const Key('learn_register')), findsOneWidget);
    final c = ArchiveCtx.current!;
    final files = await writeIndex(c.store, c.store.years.first);
    expect(files.first.existsSync(), isTrue);
    step('archive: index + templates ok');
    // المزامنة على الجهاز نفسه: حزمة كاملة وتندمج بدون تكرار
    final zip = await exportArchiveZip(c.store);
    final again = await mergeArchiveZip(c.store, zip);
    expect(again.docs, 0);
    expect(again.folders, 0);
    // من النماذج إلى صفحة المراجع ثم الأرشفة
    await tester.pageBack();
    await tester.pumpAndSettle();
    if (find.byKey(const Key('ref_hub')).evaluate().isNotEmpty) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('archive_sync')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('copies_mirror_state')), findsOneWidget);
    await tester.tap(find.byKey(const Key('copies_refresh')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('sync_lan_send')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('sync_file_merge')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    step('archive: sync ok (${zip.length} bytes)');
    // خيارات الإضافة: كتاب واحد، كتاب ويه مرفقاته، عدة كتب ويه مرفقاتها، عدة كتب بدون مرفقات
    // بطاقة «سنة جديدة» قد تنزل بالإضبارة تحت الشاشة الصغيرة: ننزل إليها مثل المستخدم
    if (find.byKey(const Key('archive_folder_٤٥/٢')).evaluate().isEmpty) {
      await tester.scrollUntilVisible(find.byKey(const Key('archive_folder_٤٥/٢')), 150, scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical).first);
    }
    await tester.ensureVisible(find.byKey(const Key('archive_folder_٤٥/٢')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_folder_٤٥/٢')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_add_in')));
    await tester.pumpAndSettle();
    for (final k in ['archive_src_single', 'archive_src_with_att', 'archive_src_many_att', 'archive_src_files']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    if (Platform.isAndroid) expect(find.byKey(const Key('archive_src_scan')), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    step('archive: add options ok');
    // جهاز الأرشيف (السكنر): مجلد يحفظ بيه السكنر كل ورقة صورة ← نيكسا يسحبها ويضيفها، والأوراق تنتقل لـ«تم نقلها لنيكسا»
    final scanDir = Directory('${root.parent.path}/scanner_it_${DateTime.now().millisecondsSinceEpoch}')..createSync(recursive: true);
    await (await SharedPreferences.getInstance()).setString('archive_scanner_dir', scanDir.path);
    final docsBefore = ArchiveCtx.current!.store.docs.where((x) => !x.isDeleted).length;
    await tester.tap(find.byKey(const Key('archive_add_in')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('archive_src_scanner')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_src_scanner')));
    // شاشة السكنر بيها مؤشر انتظار يدور دايماً: ننتظر بالوقت مو pumpAndSettle
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('scanner_waiting')), findsOneWidget);
    pageFile.copySync('${scanDir.path}/scan_0001.png');
    // الورقة الثانية مختلفة (علامة بالزاوية) حتى نتأكد أي وحدة صارت الأصل
    final page2 = img.Image.from(page);
    img.fillRect(page2, x1: 0, y1: 0, x2: 40, y2: 40, color: img.ColorRgb8(0, 0, 0));
    File('${scanDir.path}/scan_0002.png').writeAsBytesSync(img.encodePng(page2));
    for (var i = 0; i < 60 && find.textContaining('(ورقتان)').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.textContaining('(ورقتان)'), findsOneWidget, reason: 'الورقتين وصلن من مجلد السكنر');
    // المستخدم يعلّم الورقة الثانية هي الأصل
    await tester.tap(find.byKey(const Key('scanner_original_1')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('scanner_original_1')), findsOneWidget, reason: 'الأولى صارت مرفق');
    await tester.tap(find.byKey(const Key('scanner_one_doc')));
    for (var i = 0; i < 240 && find.byKey(const Key('scanner_added')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byKey(const Key('scanner_added')), findsOneWidget, reason: 'الكتاب انضاف');
    final store2 = ArchiveCtx.current!.store;
    expect(store2.docs.where((x) => !x.isDeleted).length, docsBefore + 1);
    final scanned = store2.docs.where((x) => !x.isDeleted).last;
    expect(scanned.pages.length, 2, reason: 'كتاب ويه مرفق');
    for (final p in scanned.pages) {
      expect(await store2.pageExists(p), isTrue, reason: p);
    }
    final origBytes = File('${scanDir.path}/تم نقلها لنيكسا/scan_0002.png').readAsBytesSync();
    expect(await store2.pageBytes(scanned.pages.first), origBytes, reason: 'الأصل هو الي علّمت عليه');
    // بعد الاعتماد: داخل مجلد الكتب المصورة لنوعه وصنفه بالاضبارة، بمجلد برقم الأصل، والمرفق باسم رقمه
    await store2.updateDoc(scanned, number: '٧٧٧', date: '2026/12/01', subject: 'كتاب السكنر', unit: 'جهة تجريبية');
    scanned.doubts.clear();
    store2.approve(scanned);
    await ArchiveCtx.current!.commit(registers: [store2.folderOf(scanned)]);
    final psep = Platform.pathSeparator;
    expect(scanned.pages.first, endsWith('صنف ج$psep٧٧٧$psep٧٧٧.png'), reason: 'بمجلد الكتب المصورة (مو zip)');
    expect(scanned.pages[1], endsWith('صنف ج$psep٧٧٧$psep١.png'), reason: 'المرفق باسم رقمه');
    expect(File("${store2.root.path}$psep${scanned.pages.first}").existsSync(), isTrue);
    expect(await store2.pageBytes(scanned.pages.first), origBytes);
    step('archive: photos folder ok');
    expect(File('${scanDir.path}/scan_0001.png').existsSync(), isFalse, reason: 'انتقلت من مجلد السكنر');
    expect(File('${scanDir.path}/تم نقلها لنيكسا/scan_0001.png').existsSync(), isTrue, reason: 'ما انمسحت');
    expect(find.byKey(const Key('scanner_waiting')), findsOneWidget, reason: 'يكمل يستقبل الكتاب الجاي');
    // تحديد عدة كتب: أصل ← مرفقه، أصل جديد (كتاب ثاني بدون مرفق)
    for (var k = 3; k <= 5; k++) {
      final pk = img.Image.from(page);
      img.fillRect(pk, x1: 60 * k, y1: 0, x2: 60 * k + 40, y2: 40, color: img.ColorRgb8(0, 0, 0));
      File('${scanDir.path}/scan_000$k.png').writeAsBytesSync(img.encodePng(pk));
    }
    for (var i = 0; i < 60 && find.byKey(const Key('scanner_page_2')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // رسالة «انضافت…» تغطي أسفل الشاشة: نشيلها، وكل ورقة ننزل لها قبل الضغط (مثل المستخدم)
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first).clearSnackBars();
    await tester.pump(const Duration(milliseconds: 500));
    Future<void> tapKey(String k) async {
      // القائمة تبني الظاهر بس: إذا الورقة مو مبنية بعد ننزل لها (مثل المستخدم)
      if (find.byKey(Key(k)).evaluate().isEmpty) {
        await tester.scrollUntilVisible(find.byKey(Key(k)), 120,
            scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last);
      }
      await tester.ensureVisible(find.byKey(Key(k)));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(Key(k)));
      await tester.pump(const Duration(milliseconds: 200));
    }

    await tapKey('scanner_page_0');
    await tapKey('scanner_page_1');
    expect((tester.widget(find.byKey(const Key('scanner_label_1'))) as Text).data, 'مرفق 1');
    await tester.tap(find.text('أصل جديد'));
    await tester.pump(const Duration(milliseconds: 200));
    await tapKey('scanner_page_2');
    expect((tester.widget(find.byKey(const Key('scanner_label_2'))) as Text).data, 'كتاب 2 • الأصل');
    final before2 = ArchiveCtx.current!.store.docs.where((x) => !x.isDeleted).length;
    await tapKey('scanner_add_marked');
    for (var i = 0; i < 240 && ArchiveCtx.current!.store.docs.where((x) => !x.isDeleted).length < before2 + 2; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // الكتب تبين بالأرشيف قبل ما تخلص الإضافة؛ أوراق السكنر تنشال بعدها (بالويندوز أبطأ): ننتظر الإضافة تخلص
    for (var i = 0; i < 120 && File('${scanDir.path}/scan_0003.png').existsSync(); i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pump(const Duration(seconds: 1));
    final news = ArchiveCtx.current!.store.docs.where((x) => !x.isDeleted).toList().sublist(before2);
    expect(news.map((x) => x.pages.length).toList(), [2, 1], reason: 'كتاب ويه مرفقه + كتاب لحاله');
    expect(File('${scanDir.path}/scan_0003.png').existsSync(), isFalse);
    expect(File('${scanDir.path}/scan_0005.png').existsSync(), isFalse);
    for (final x in news) {
      ArchiveCtx.current!.store.trash(x);
    }
    step('archive: scanner multi-mark ok');
    await tester.pageBack();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    store2.trash(scanned);
    await ArchiveCtx.current!.commit();
    await tester.pumpAndSettle();
    step('archive: scanner inbox ok');
    // التحديد المتعدد: ضغط مطوّل ← حذف/نقل/تحديد الكل
    await tester.longPress(find.byKey(Key('archive_doc_${doc.id}')));
    await tester.pumpAndSettle();
    expect(find.text('محدد 1'), findsOneWidget);
    for (final k in ['archive_sel_delete', 'archive_sel_move', 'archive_sel_all']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('archive_sel_delete')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('archive_sel_delete_ok')), findsOneWidget);
    await tester.tap(find.text('إلغاء').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('archive_sel_cancel')));
    await tester.pumpAndSettle();
    expect(find.text('محدد 1'), findsNothing);
    step('archive: multi-select ok');
    // مجلد عمل ظاهر بذاكرة الجهاز (المستندات ← اسم يختاره المستخدم): نقل الأرشيف كامل وفتحه
    if (Platform.isAndroid) {
      var info = await DeviceFolder.info();
      expect(info, isNotNull, reason: 'قناة nexa/storage');
      step('archive: device docs ${info!.docs} granted=${info.granted}');
      // لوحة المفاتيح: النظام يجيب عن ارتفاعها الآن
      expect(await const MethodChannel('nexa/storage').invokeMethod<int>('ime'), 0, reason: 'لوحة المفاتيح مغلقة');
      // كتاب مقلوب من الكاميرا: القارئ المدمج في الهاتف يعرف أعلاه ويعدّله
      final clock = Stopwatch()..start(), rec = ui.PictureRecorder(), cv = ui.Canvas(rec);
      cv.drawRect(const Rect.fromLTWH(0, 0, 1240, 1754), Paint()..color = const Color(0xFFFFFFFF));
      (TextPainter(
        textDirection: TextDirection.rtl,
        text: const TextSpan(
          style: TextStyle(color: Color(0xFF000000), fontSize: 38, height: 1.9, fontFamily: 'NotoNaskh'),
          text: 'وزارة التجربة\nمديرية الاختبار العامة\nالعدد: ١٢٣\nالتاريخ: ٢٠٢٧/١/٢\nإلى/ قسم التدقيق\nالموضوع/ كتاب تجريبي\n'
              'نرسل إليكم القوائم المرفقة مع هذا الكتاب للتفضل بالاطلاع واتخاذ الإجراءات اللازمة وإعلامنا النتائج خلال المدة المحددة في التعليمات النافذة مع التقدير والاحترام.',
        ),
      )..layout(maxWidth: 1040))
          .paint(cv, const Offset(100, 120));
      final pic = await rec.endRecording().toImage(1240, 1754);
      final letter = (await pic.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final flat = File('${(await getTemporaryDirectory()).path}/letter_ok.png')..writeAsBytesSync(letter);
      expect((await ArchiveCtx.current!.upright(flat)).path, flat.path, reason: 'المعدول لا يُدار');
      step('archive: upright check ${clock.elapsedMilliseconds}ms');
      for (final q in const [1, 2, 3]) {
        final f = File('${(await getTemporaryDirectory()).path}/letter_$q.jpg')..writeAsBytesSync((await turnBytes(letter, q)).$1);
        clock.reset();
        final back = await ArchiveCtx.current!.upright(f);
        expect(back.path, isNot(f.path), reason: 'المدوّر $q يُعدَّل');
        final im = await decodeImageFromList(await back.readAsBytes());
        expect((im.width, im.height), (1240, 1754));
        step('archive: turned $q fixed in ${clock.elapsedMilliseconds}ms');
      }
      for (var i = 0; i < 60 && !info!.granted; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        info = await DeviceFolder.info();
      }
      expect(info!.granted, isTrue, reason: 'إذن الوصول للملفات (من appops بالمحاكي)');
      final work = Directory('${info.docs}/${safeFolderName('أرشيف اختبار ${DateTime.now().millisecondsSinceEpoch}')}');
      final before = ArchiveCtx.current!.store.docs.length;
      await ArchiveCtx.current!.store.save();
      final n = await moveArchiveTree(ArchiveCtx.current!.store.root, work);
      expect(n, greaterThan(0));
      final moved = await ArchiveCtx.open(work.path);
      expect(moved.store.docs.length, before);
      for (final d in moved.store.docs) {
        for (final p in d.pages) {
          expect(await moved.store.pageExists(p), isTrue, reason: p);
        }
      }
      step('archive: device folder ok ($n files)');
      await work.delete(recursive: true);
    }
    // تشخيص الماسح (Google ML Kit): نسجل الخطأ كامل إذا صار
    if (Platform.isAndroid) {
      final sc = DocumentScanner(options: DocumentScannerOptions(documentFormats: const {DocumentFormat.jpeg}, pageLimit: 30, mode: ScannerMode.full, isGalleryImport: true));
      try {
        final r = await sc.scanDocument().timeout(const Duration(seconds: 20));
        step('archive: scanner result ${r.images?.length}');
      } on PlatformException catch (e) {
        step('archive: scanner error code=${e.code} msg=${e.message} details=${'${e.details}'.replaceAll('\n', ' | ')}');
      } catch (e) {
        step('archive: scanner other ${'$e'.replaceAll('\n', ' | ')}');
      } finally {
        await sc.close();
      }
      // الماسح يفتح شاشة فوق البرنامج: نرجع
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    step('archive: done');
    ArchiveCtx.close();
  });

  testWidgets('الأرشفة على الجهاز: أسماء غريبة ومسارات طويلة، الـ zip والإضافة بنهايته والفتح من جديد', (tester) async {
    final base = await getTemporaryDirectory();
    final root = Directory('${base.path}${Platform.pathSeparator}أرشيف الأسماء ${DateTime.now().microsecondsSinceEpoch}');
    final sep = Platform.pathSeparator;
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    var n = 0;
    final want = <String, List<int>>{};
    for (final secName in ['الإدارة.', 'con', 'أ/ب\\ج', 'قسم ${'طويل ' * 30}', 'رموز :*?"<>|']) {
      final sec = s.addSection(y.id, secName);
      for (final fn in ['اضبارة.', 'NUL', 'تعاميم ${'ـ' * 90}']) {
        n++;
        final f = s.addFolder(sec.id, fn, '$n/1');
        final p = File('${base.path}${sep}wn_$n.jpg')..writeAsBytesSync([n, 1, 2, 3]);
        final d = await s.addDoc(f, DocKind.outgoing, [p, p], number: '$n.', date: '2026/12/01', subject: 'م', unit: 'و');
        s.approve(d);
        want[d.id] = [n, 1, 2, 3];
      }
    }
    await s.save();
    // إضافة ثانية لنفس الـ zip (بنهايته)
    final f0 = s.folders.first;
    final p2 = File('${base.path}${sep}wn_x.jpg')..writeAsBytesSync([9, 9]);
    final d2 = await s.addDoc(f0, DocKind.outgoing, [p2], number: '99', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d2);
    await s.save();
    want[d2.id] = [9, 9];
    final again = await ArchiveStore.open(root);
    for (final d in again.docs) {
      for (final p in d.pages) {
        expect(await again.pageBytes(p), want[d.id], reason: p);
      }
      expect((await again.pageFile(d.pages.first)).existsSync(), isTrue);
    }
    for (final f in again.folders) {
      expect(Directory('${root.path}$sep${again.folderPath(f)}').existsSync(), isTrue, reason: again.folderPath(f));
    }
    expect({for (final f in again.folders) again.folderPath(f).toLowerCase()}.length, again.folders.length);
    step('archive: weird names ok on ${Platform.operatingSystem}');
    await root.delete(recursive: true);
  });

  testWidgets('أدوات الفيديو على الجهاز: FFmpeg حقيقي لكل أداة، والنتيجة تنفحص بالمدة والأبعاد', (tester) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/nexa_video_it')..createSync(recursive: true);
    var lastMid = 0;
    String p(String n) => '${dir.path}${Platform.pathSeparator}$n';
    Future<MediaInfo> make(String name, List<String> args, {double total = 0}) async {
      step('video: $name');
      var last = 0.0, mid = 0;
      await runFfmpeg(args, total: total, onProgress: (v) {
        last = v;
        if (v > 0 && v < 1) mid++;
      }, output: p(name));
      lastMid = mid;
      expect(File(p(name)).existsSync(), isTrue, reason: name);
      expect(File(p(name)).lengthSync(), greaterThan(100), reason: name);
      if (total > 0) expect(last, 1.0, reason: 'الشريط يكتمل: $name');
      return probeMedia(p(name));
    }

    // مقطع اختبار عربي الاسم: 4 ثوانٍ 320×240 مع صوت
    final src = await make('مقطع تجريبي.mp4', testClip(p('مقطع تجريبي.mp4'), seconds: 4));
    expect(src.hasVideo && src.hasAudio, isTrue);
    expect((src.width, src.height), (320, 240));
    expect(src.duration, closeTo(4, 0.3));
    final noAudio = await make('بلا صوت.mp4', testClip(p('بلا صوت.mp4'), seconds: 2, withAudio: false));
    expect(noAudio.hasAudio, isFalse);
    final s = p('مقطع تجريبي.mp4');

    for (final f in VideoFormat.values) {
      final i = await make('تحويل.${f.ext}', convertVideo(s, p('تحويل.${f.ext}'), f), total: 4);
      expect(i.duration, closeTo(4, 0.4), reason: f.label);
      expect(i.hasAudio, isTrue, reason: f.label);
    }
    final cut = await make('قص.mp4', trimVideo(s, p('قص.mp4'), 1, 3, VideoFormat.mp4), total: 2);
    expect(cut.duration, closeTo(2, 0.3));
    step('video: split');
    final parts = Directory(p('أجزاء'))..createSync();
    await runFfmpeg(splitVideo(s, '${parts.path}${Platform.pathSeparator}جزء %03d.mp4', 1.5, VideoFormat.mp4), total: 4);
    expect(parts.listSync().whereType<File>().length, 3, reason: '4 ثوانٍ ÷ 1.5 = 3 أجزاء');
    final merged = await make('دمج.mp4', mergeVideos([s, p('بلا صوت.mp4')], [true, false], [src.duration, noAudio.duration], p('دمج.mp4'), 320, 240, VideoFormat.mp4), total: 6);
    expect(merged.duration, closeTo(6, 0.5), reason: 'مقطع بصوت + مقطع بلا صوت');
    expect(merged.hasAudio, isTrue);
    final small = await make('ضغط.mp4', compressVideo(s, p('ضغط.mp4'), 3, maxHeight: 120), total: 4);
    expect(small.height, 120);
    final r = await make('دقة.mp4', resizeVideo(s, p('دقة.mp4'), 480), total: 4);
    expect(r.height, 480);
    expect(r.width, 640);
    for (final a in AudioFormat.values) {
      final i = await make('صوت.${a.ext}', extractAudio(s, p('صوت.${a.ext}'), a), total: 4);
      expect(i.hasAudio && !i.hasVideo, isTrue, reason: a.label);
      expect(i.duration, closeTo(4, 0.4), reason: a.label);
    }
    final muted = await make('كتم.mp4', muteVideo(s, p('كتم.mp4')));
    expect(muted.hasAudio, isFalse);
    final rep = await make('صوت جديد.mp4', replaceAudio(p('بلا صوت.mp4'), p('صوت.mp3'), p('صوت جديد.mp4')));
    expect(rep.hasAudio, isTrue);
    expect(rep.duration, closeTo(2, 0.4), reason: 'الأقصر يحدد الطول');
    final fast = await make('سرعة.mp4', speedVideo(s, p('سرعة.mp4'), 2), total: 2);
    expect(fast.duration, closeTo(2, 0.4));
    final slow = await make('بطء.mp4', speedVideo(s, p('بطء.mp4'), 0.25), total: 16);
    expect(slow.duration, closeTo(16, 1));
    expect(lastMid, greaterThan(0), reason: 'عملية 16 ثانية يظهر تقدّمها أثناء التنفيذ');
    final rot = await make('تدوير.mp4', rotateVideo(s, p('تدوير.mp4'), 1, flipH: true), total: 4);
    expect((rot.width, rot.height), (240, 320));
    step('video: frames');
    await runFfmpeg(frameAt(s, p('صورة.jpg'), 1.5), output: p('صورة.jpg'));
    expect(img.decodeImage(File(p('صورة.jpg')).readAsBytesSync())!.width, 320);
    final frames = Directory(p('صور'))..createSync();
    await runFfmpeg(extractFrames(s, '${frames.path}${Platform.pathSeparator}صورة %03d.jpg', 1), total: 4);
    expect(frames.listSync().whereType<File>().length, inInclusiveRange(4, 5));
    final png = await addMark(blankOverlay(320, 240), text: 'نيكسا', place: MarkPlace.bottomRight, opacity: 0.8, sizePct: 8);
    await File(p('علامة.png')).writeAsBytes(png);
    final marked = await make('علامة.mp4', overlayVideo(s, p('علامة.png'), p('علامة.mp4')), total: 4);
    expect((marked.width, marked.height), (320, 240));
    await File(p('ترجمة.srt')).writeAsString('1\n00:00:00,000 --> 00:00:02,000\nمرحباً\n\n2\n00:00:02,000 --> 00:00:04,000\nنيكسا\n');
    await make('مترجم.mp4', addSubtitles(s, p('ترجمة.srt'), p('مترجم.mp4')));
    await make('مترجم.mkv', addSubtitles(s, p('ترجمة.srt'), p('مترجم.mkv')));
    step('video: gif');
    await runFfmpeg(videoToGif(s, p('متحركة.gif'), start: 1, duration: 2, width: 160), total: 2, output: p('متحركة.gif'));
    final gif = img.decodeGif(File(p('متحركة.gif')).readAsBytesSync())!;
    expect(gif.width, 160);
    expect(gif.numFrames, greaterThan(10));
    final col = await make('ألوان.mp4', colorVideo(s, p('ألوان.mp4'), brightness: 0.1, contrast: 1.2, saturation: 0.5), total: 4);
    expect(col.duration, closeTo(4, 0.4));
    // ملف تالف: رسالة مفهومة
    await File(p('تالف.mp4')).writeAsString('ليس فيديو');
    await expectLater(runFfmpeg(convertVideo(p('تالف.mp4'), p('ناتج.mp4'), VideoFormat.mp4), output: p('ناتج.mp4')), throwsA(isA<MediaError>()));
    expect(File(p('ناتج.mp4')).existsSync(), isFalse, reason: 'الناتج الناقص ينحذف');
    step('video: all tools ok on ${Platform.operatingSystem}');
    await dir.delete(recursive: true);
  });

  testWidgets('أدوات الصوت على الجهاز: FFmpeg حقيقي لكل أداة، والنتيجة تنفحص بالمدة', (tester) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/nexa_audio_it')..createSync(recursive: true);
    String p(String n) => '${dir.path}${Platform.pathSeparator}$n';
    Future<MediaInfo> make(String name, List<String> args, {double total = 0}) async {
      step('audio: $name');
      await runFfmpeg(args, total: total, output: p(name));
      expect(File(p(name)).existsSync(), isTrue, reason: name);
      expect(File(p(name)).lengthSync(), greaterThan(100), reason: name);
      return probeMedia(p(name));
    }

    final src = await make('نغمة.wav', testTone(p('نغمة.wav'), seconds: 6));
    expect(src.hasAudio && !src.hasVideo, isTrue);
    expect(src.duration, closeTo(6, 0.2));
    final s = p('نغمة.wav');
    for (final f in AudioFormat.values) {
      final i = await make('تحويل.${f.ext}', convertAudio(s, p('تحويل.${f.ext}'), f), total: 6);
      expect(i.hasAudio, isTrue, reason: f.label);
      if (f != AudioFormat.aac) expect(i.duration, closeTo(6, 0.4), reason: f.label);
    }
    final cut = await make('قص.mp3', trimAudio(s, p('قص.mp3'), 1, 4, AudioFormat.mp3), total: 3);
    expect(cut.duration, closeTo(3, 0.3));
    step('audio: split');
    final parts = Directory(p('أجزاء'))..createSync();
    await runFfmpeg(splitAudio(s, '${parts.path}${Platform.pathSeparator}جزء %03d.wav', 2, AudioFormat.wav), total: 6);
    expect(parts.listSync().whereType<File>().length, 3, reason: '6 ثوانٍ ÷ 2 = 3 أجزاء');
    final merged = await make('دمج.mp3', mergeAudio([s, p('قص.mp3')], p('دمج.mp3'), AudioFormat.mp3), total: 9);
    expect(merged.duration, closeTo(9, 0.5));
    final small = await make('ضغط.mp3', compressAudio(s, p('ضغط.mp3'), 32, mono: true), total: 6);
    expect(File(p('ضغط.mp3')).lengthSync(), lessThan(File(p('تحويل.mp3')).lengthSync()));
    expect(small.duration, closeTo(6, 0.4));
    for (final n in [true, false]) {
      final v = await make('علو $n.mp3', volumeAudio(s, p('علو $n.mp3'), AudioFormat.mp3, db: -6, normalize: n), total: 6);
      expect(v.duration, closeTo(6, 0.5));
    }
    for (final l in [1, 2, 3]) {
      await make('ضوضاء $l.wav', denoiseAudio(s, p('ضوضاء $l.wav'), AudioFormat.wav, l), total: 6);
    }
    final fast = await make('سرعة.mp3', speedAudio(s, p('سرعة.mp3'), 1.5, AudioFormat.mp3), total: 4);
    expect(fast.duration, closeTo(4, 0.4));
    final slow = await make('بطء.mp3', speedAudio(s, p('بطء.mp3'), 0.5, AudioFormat.mp3), total: 12);
    expect(slow.duration, closeTo(12, 0.6));
    for (final st in [-5.0, 7.0]) {
      final i = await make('نبرة $st.wav', pitchAudio(s, p('نبرة $st.wav'), st, AudioFormat.wav), total: 6);
      expect(i.duration, closeTo(6, 0.4), reason: 'النبرة لا تغيّر المدة');
    }
    final gap = await make('بصمت.wav', testTone(p('بصمت.wav'), seconds: 4, silenceGap: 3));
    expect(gap.duration, closeTo(7, 0.3));
    final ns = await make('بدون صمت.wav', removeSilence(p('بصمت.wav'), p('بدون صمت.wav'), AudioFormat.wav), total: 7);
    expect(ns.duration, lessThan(5.5), reason: 'الصمت 3 ثوانٍ انحذف');
    for (final v in [true, false]) {
      final i = await make('فصل $v.wav', separateVocals(s, p('فصل $v.wav'), AudioFormat.wav, vocals: v), total: 6);
      expect(i.duration, closeTo(6, 0.4));
    }
    await File(p('تالف.mp3')).writeAsString('ليس صوتاً');
    await expectLater(runFfmpeg(convertAudio(p('تالف.mp3'), p('ناتج.wav'), AudioFormat.wav), output: p('ناتج.wav')), throwsA(isA<MediaError>()));
    expect(File(p('ناتج.wav')).existsSync(), isFalse);
    step('audio: all tools ok on ${Platform.operatingSystem}');
    await dir.delete(recursive: true);
  });

  testWidgets('أدوات PDF على الجهاز: حماية وإزالتها، ترقيم، علامة، توقيع، ملاحظة، صور، بحث، وتحسين الممسوح', (tester) async {
    final fonts = await loadPdfFonts();
    final logo = img.encodePng(img.Image(width: 80, height: 50)..clear(img.ColorRgb8(20, 120, 200)));
    final d = pw.Document();
    for (var i = 0; i < 3; i++) {
      d.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        theme: fonts.theme,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text('كشف المخازن ${i + 1}', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 20)),
          pw.Image(pw.MemoryImage(logo), width: 100),
        ]),
      ));
    }
    final src = await d.save();
    Future<List<String>> texts(Uint8List b, [String? pwd]) async {
      var n = 0;
      final doc = await PdfDocument.openData(b, sourceName: 't', firstAttemptByEmptyPassword: pwd == null, passwordProvider: pwd == null ? null : () => n++ == 0 ? pwd : null);
      try {
        return [for (var i = 0; i < doc.pages.length; i++) (await loadTextBlocks(doc, i)).blocks.map((x) => x.text).join('\n')];
      } finally {
        await doc.dispose();
      }
    }

    step('pdf: encrypt');
    final enc = encryptPdf(src, 'سر ٢٠٢٦');
    expect(isPdfEncrypted(enc), isTrue);
    expect(await texts(enc, 'سر ٢٠٢٦'), await texts(src));
    await expectLater(texts(enc, 'غلط'), throwsA(anything));
    final un = await decryptPdf(enc, 'سر ٢٠٢٦');
    expect(isPdfEncrypted(un), isFalse);
    step('pdf: numbers + header + watermark + stamp');
    var r = await addPageNumbers(src, const PageNumberSpec(), fonts);
    r = await addHeaderFooter(r, const HeaderFooterSpec(headerRight: 'رأس تجريبي'), fonts);
    r = await addWatermark(r, const WatermarkSpec(text: 'نسخة'), fonts);
    r = await addStamp(r, StampSpec(image: logo), fonts);
    final t = await texts(r);
    expect(t[1], contains('صفحة 2 من 3'));
    expect(t[1], contains('رأس تجريبي'));
    expect(t[1], contains('كشف المخازن 2'));
    step('pdf: notes');
    final noted = await addPdfNotes(r, [const PdfNote(0, 40, 40, 'ملاحظة')]);
    expect(String.fromCharCodes(noted).contains('/Annots'), isTrue);
    step('pdf: images');
    final raws = uniqueImages(await pdfEmbeddedImages(src));
    expect(raws.length, 1);
    final im = rawToImage(raws.first);
    expect((im.width, im.height), (80, 50));
    expect(im.getPixel(5, 5).b, 200);
    step('pdf: search');
    expect(searchPages(await texts(src), 'المخازن 3').single.page, 2);
    step('pdf: enhance');
    final page = (await renderPdfPages(src, pages: [0], dpi: 100)).first;
    final (bytes, _) = await enhanceScanPage(page, look: ScanLook.bw);
    final built = await pagesFromImages([bytes], [(PdfPageFormat.a4.width, PdfPageFormat.a4.height)]);
    expect((await pdfPageSizes(built)).length, 1);
    step('pdf: all tools ok on ${Platform.operatingSystem}');
  });

  testWidgets('أدوات وورد على الجهاز: إنشاء، استبدال، تنسيق، رأس وتذييل، ضغط، دمج، صفحات، مقارنة', (tester) async {
    // صورة كبيرة بتفاصيل (لون واحد ينضغط بـ PNG لحجم صغير أصلاً)
    final big = img.Image(width: 1800, height: 1200);
    var seed = 7;
    for (final px in big) {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      final v = 90 + (seed >> 16) % 80;
      px.setRgb(v, (v + px.y ~/ 10) % 256, (v + px.x ~/ 12) % 256);
    }
    final logo = img.encodePng(big);
    final doc = buildComposedDocx(WDocSpec(blocks: [
      const WHeading('تقرير المخازن'),
      const WPara('الرقم 94512 في الصفحة الأولى'),
      // ignore: prefer_const_constructors
      WPageBreak(),
      const WPara('الصفحة الثانية'),
      WImage(logo),
      const WTable([
        ['الاسم', 'العدد'],
        ['أحمد', '3'],
      ]),
    ]));
    step('word: replace');
    final (rep, n) = docxFindReplace(doc, '94512', '77');
    expect(n, 1);
    expect(docxParaTexts(rep), contains('الرقم 77 في الصفحة الأولى'));
    step('word: format + page + header');
    var r = docxApplyFormat(rep, const DocxFormat(font: 'Arial', sizePt: 14));
    r = docxPageSetup(r, landscape: true);
    r = docxHeaderFooter(r, const DocxHeaderFooter(footer: 'صفحة {n} من {total}'));
    step('word: compress');
    final c = docxCompressImages(r, maxSide: 800);
    expect(c.images, 1);
    expect(c.bytes.length, lessThan(r.length));
    step('word: merge + pages');
    final m = docxMerge([c.bytes, doc]);
    expect(docxPageCount(m, PageMode.manual), 4);
    final p = docxPickPages(m, [1], PageMode.manual);
    expect(docxParaTexts(p), contains('الصفحة الثانية'));
    step('word: compare');
    final cmp = compareParagraphs(docxParaTexts(doc), docxParaTexts(rep));
    expect(cmp.count(DiffKind.changed), 1);
    step('word: all tools ok on ${Platform.operatingSystem}');
  });

  testWidgets('أدوات إكسل على الجهاز: تنظيف، فرز، إجمالي، استخراج، تقسيم، دمج، رسم، تحليل، مقارنة', (tester) async {
    final rows = <List<String>>[
      ['الاسم', 'القسم', 'الراتب', 'المخصصات'],
      for (var i = 0; i < 300; i++) ['موظف ${i % 250}', ['المالية', 'الإدارة', 'الصيانة'][i % 250 % 3], '${500 + (i % 250 * 37) % 900}', '${(i % 250 * 13) % 200}'],
    ];
    final src = xb.buildStyledXlsx([xb.XBuildSheet('الموظفين', rows), xb.XBuildSheet('ثانية', rows.take(11).toList())]);
    step('excel: dedupe + sort');
    final (d, dn) = xo.onSheets(src, const [0], xo.removeDuplicates);
    expect(dn, 50);
    final (sorted, _) = xo.onSheets(d, const [0], (s) => xo.sortRows(s, const [(2, false)]));
    final s0 = xp.XlsxPkg(sorted).sheet(0);
    expect(double.parse(s0.text(1, 2)) >= double.parse(s0.text(2, 2)), isTrue);
    step('excel: totals');
    final (tot, _) = xo.onSheets(sorted, const [0], (s) => xo.addTotals(s, xo.AggFn.sum));
    expect(xp.XlsxPkg(tot).sheet(0).cell(251, 2)!.formula, 'SUM(C2:C251)');
    step('excel: extract + split + stack');
    final (ex, en) = xo.extractRows(src, 0, const [xo.RowCond(1, xo.CondOp.equals, 'المالية')]);
    expect(en, 101);
    expect(xp.XlsxPkg(xo.splitByColumn(src, 0, 1)).sheets.length, 3);
    final (_, sn) = xo.stackSheets(src, const [0, 1]);
    expect(sn, 310);
    expect(xo.splitSheets(ex).length, 1);
    step('excel: chart');
    final ch = xc.addChart(src, 1, xc.ChartKind.column, 0, const [2, 3]);
    expect(xp.XlsxPkg(ch).parts.keys.where((p) => p.startsWith('xl/charts/')).length, 1);
    step('excel: stats + compare');
    final st = xa.tableStats(src);
    expect(st.first.columns.firstWhere((c) => c.name == 'الراتب').numbers, 300);
    final cmp = xa.compareWorkbooks(src, d);
    expect(cmp.diffs, isNotEmpty);
    step('excel: all tools ok on ${Platform.operatingSystem}');
  });

  testWidgets('الطباعة على الجهاز: صفحات مختارة على A4 بهوامش ونسختين، أبيض وأسود، وشاشة الخيارات', (tester) async {
    final d = pw.Document();
    for (final f in [PdfPageFormat.a4, PdfPageFormat.a4.landscape, PdfPageFormat.a5]) {
      d.addPage(pw.Page(pageFormat: f, build: (_) => pw.Center(child: pw.Text('PRINT TEST', style: const pw.TextStyle(fontSize: 28)))));
    }
    final src = await d.save();
    step('print: impose');
    final a4 = await layoutForPrint(src, const PrintSpec(pages: [0, 2], paper: PaperSize.a4, margin: PrintMargin.normal, copies: 2));
    final doc = await PdfDocument.openData(a4, sourceName: 'print-chk');
    expect(doc.pages.length, 4);
    expect(doc.pages.every((p) => (p.width - 595.3).abs() < 1 && (p.height - 841.9).abs() < 1), isTrue);
    expect((await loadTextBlocks(doc, 1)).blocks.map((b) => b.text).join(' '), contains('PRINT TEST'));
    await doc.dispose();
    step('print: gray');
    final g = await layoutForPrint(src, const PrintSpec(pages: [1], gray: true), grayDpi: 72);
    final gd = await PdfDocument.openData(g, sourceName: 'print-gray');
    expect(gd.pages.length, 1);
    expect(gd.pages.first.width > gd.pages.first.height, isTrue);
    await gd.dispose();
    step('print: options screen');
    await tester.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: PrintOptionsScreen(bytes: src, kind: FileKind.pdf, name: 'اختبار.pdf', current: 1))));
    for (var i = 0; i < 60 && find.byKey(const Key('print_all')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('print_current')), findsOneWidget);
    expect(find.byKey(const Key('print_pick')), findsOneWidget);
    expect(find.byKey(const Key('print_range')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('print_pick')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('print_pick')));
    await tester.pump(const Duration(milliseconds: 500));
    for (final k in const ['print_thumb_0', 'print_thumb_2']) {
      await tester.ensureVisible(find.byKey(Key(k)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(Key(k)));
      await tester.pump();
    }
    expect(find.text('المختار: ٢ من ٣').evaluate().isNotEmpty || find.text('المختار: 2 من 3').evaluate().isNotEmpty, isTrue);
    expect(tester.takeException(), isNull);
    step('print: all ok on ${Platform.operatingSystem}');
  });

  testWidgets('محررا وورد وإكسل على الجهاز: تنسيق وجدول وحدود وحفظ، وخلايا وتظليل وتمييز المكرر', (tester) async {
    step('editor: word');
    final docBytes = buildComposedDocx(const WDocSpec(blocks: [WPara('فقرة أولى للتجربة'), WPara('فقرة ثانية')]));
    await tester.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: WordEditorScreen(bytes: docBytes, name: 'تجربة.docx'))));
    await tester.pump();
    final ws = tester.state<WordEditorScreenState>(find.byType(WordEditorScreen));
    final p = ws.blocks.whereType<wm.EPara>().first;
    final c = ws.ctrl(p);
    await tester.tap(find.byWidgetPredicate((w) => w is TextField && w.controller == c));
    await tester.pump();
    c.selectRange(0, 4);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('wed_bold')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('wed_bold')));
    await tester.pump();
    expect(p.segs.first.style.bold, isTrue);
    await tester.ensureVisible(find.text('إدراج'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('إدراج'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('wed_ins_table')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('wed_ins_table')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tbl_ok')));
    await tester.pumpAndSettle();
    final saved = ws.buildBytes();
    final again = wm.WordDoc.parse(saved);
    expect(again.blocks.whereType<wm.ETable>().length, 1);
    expect(again.blocks.whereType<wm.EPara>().first.segs.first.style.bold, isTrue);
    expect(tester.takeException(), isNull);
    step('editor: excel');
    final xb = xb0();
    await tester.pumpWidget(MaterialApp(home: ExcelEditorScreen(bytes: xb, name: 'كشف.xlsx')));
    await tester.pump();
    final es = tester.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen));
    await tester.tapAt(es.grid.cellCenter(1, 1));
    await tester.pump();
    expect(es.selRef, 'B2', reason: 'اللمسة تحدد الخلية فوراً');
    // enterText يعمل بوضع debug فقط (فلتر يقبل إدخال الاختبار داخل assert)، والنسخة المفحوصة هنا مثل الإصدار
    tester.widget<TextField>(find.byKey(const Key('xed_formula'))).controller!.text = '700';
    await tester.pump();
    await tester.tap(find.byKey(const Key('xed_enter')));
    await tester.pump();
    expect(es.sheet.cell(3, 1)!.text, '1300', reason: 'المجموع يتحدث');
    // شريط الأدوات يُسحب أفقياً على الهاتف
    await tester.ensureVisible(find.byKey(const Key('xed_bold')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('xed_bold')));
    await tester.pump();
    expect(es.look(es.sheet.cell(1, 1)!.style).bold, isTrue);
    await tester.tapAt(es.grid.cellCenter(1, 0));
    await tester.pump();
    es.markDuplicates();
    await tester.pump();
    expect(xe.duplicateCells(es.sheet), isNotEmpty);
    expect(tester.takeException(), isNull);
    step('editor: all ok on ${Platform.operatingSystem}');
  });
}

Uint8List xb0() => xb.buildStyledXlsx([
      xb.XBuildSheet('أ', const [
        ['الاسم', 'الراتب'],
        ['أحمد', '500'],
        ['أحمد', '600'],
        ['المجموع', '=SUM(B2:B3)'],
      ]),
    ]);
