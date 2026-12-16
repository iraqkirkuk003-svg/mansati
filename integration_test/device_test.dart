import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/convert/conversions.dart';
import 'package:nexa/core/convert/fonts.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/core/pdf/pdf_edit.dart';
import 'package:nexa/core/update/android_update.dart';
import 'package:nexa/core/update/installer.dart';
import 'package:nexa/core/update/update_check.dart';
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
        if (f.hitTestable().evaluate().isEmpty) {
          await tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).hitTestable().first);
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
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('ويندوز: سكربت التحديث الحقيقي — برنامج عالق بالإغلاق ينسكر بالقوة، والملفات تنسخ، ويرجع يفتح', (tester) async {
    if (!Platform.isWindows) return;
    final base = await Directory.systemTemp.createTemp('nexa_upd');
    final from = Directory('${base.path}\\new')..createSync();
    final to = Directory('${base.path}\\app')..createSync();
    File('${from.path}\\data.txt').writeAsStringSync('v2');
    File('${to.path}\\data.txt').writeAsStringSync('v1');
    File('${from.path}\\start.cmd').writeAsStringSync('@echo off\r\necho started> "${to.path}\\started.txt"\r\n');
    // برنامج "عالق" ما يتسكر بروحه
    final hung = await Process.start('powershell', ['-NoProfile', '-Command', 'Start-Sleep -Seconds 600']);
    final bat = File('${base.path}\\upd.bat')
      ..writeAsStringSync(windowsUpdaterScript(pid: hung.pid, from: from.path, to: to.path, exe: 'start.cmd', image: 'powershell.exe', waitSeconds: 4));
    final tl = await Process.run('tasklist', ['/FI', 'PID eq ${hung.pid}', '/NH']);
    step('TASKLIST> ${tl.stdout.toString().trim()} | err ${tl.stderr}');
    final dbg = File('${base.path}\\dbg.bat')
      ..writeAsStringSync(bat.readAsStringSync().replaceFirst('@echo off', '@echo on').replaceAll(' >nul', '').replaceAll('(goto) 2>nul & del "%~f0"', 'echo END'));
    final pr = await Process.start('cmd', ['/c', dbg.path]);
    final outBuf = StringBuffer();
    pr.stdout.transform(const SystemEncoding().decoder).listen(outBuf.write);
    pr.stderr.transform(const SystemEncoding().decoder).listen(outBuf.write);
    await pr.exitCode.timeout(const Duration(seconds: 30), onTimeout: () {
      pr.kill();
      return -1;
    });
    for (final line in outBuf.toString().split('\n').take(80)) {
      if (line.trim().isNotEmpty) step('BAT1> ${line.trimRight()}');
    }
    // الحقيقي (مثل البرنامج): برنامج عالق جديد، والسكربت يشتغل منفصل بدون نافذة
    // ننتظر start.cmd مال التشخيص يخلص (يشتغل منفصل) قبل ما نمسح علامته
    await Future<void>.delayed(const Duration(seconds: 3));
    final st1 = File('${to.path}\\started.txt');
    if (st1.existsSync()) st1.deleteSync();
    File('${to.path}\\data.txt').writeAsStringSync('v1');
    final hung2 = await Process.start('powershell', ['-NoProfile', '-Command', 'Start-Sleep -Seconds 600']);
    bat.writeAsStringSync(windowsUpdaterScript(pid: hung2.pid, from: from.path, to: to.path, exe: 'start.cmd', image: 'powershell.exe', waitSeconds: 4)
        .replaceFirst('@echo off', '@echo on'));
    final log = File('${base.path}\\detached.log');
    final sw = Stopwatch()..start();
    // نفس طريقة البرنامج (منفصل)، والمخرجات تنكتب بملف حتى نشوفها
    await Process.start('cmd', ['/c', '${bat.path} > ${log.path} 2>&1'], mode: ProcessStartMode.detached);
    var ok = false;
    while (sw.elapsed < const Duration(seconds: 60)) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (File('${to.path}\\started.txt').existsSync()) {
        ok = true;
        break;
      }
    }
    step('updater script ${sw.elapsed.inSeconds}s ok=$ok hung2=${hung2.pid}');
    await Future<void>.delayed(const Duration(seconds: 2));
    if (log.existsSync()) {
      for (final line in log.readAsStringSync().split('\n').take(60)) {
        if (line.trim().isNotEmpty) step('DET> ${line.trimRight()}');
      }
    }
    expect(ok, isTrue, reason: 'التحديث ما كمل (بقى ينتظر البرنامج)');
    expect(sw.elapsed.inSeconds, greaterThanOrEqualTo(3), reason: 'لازم ينتظر البرنامج العالق شوية قبل ما يسكره');
    expect(File('${to.path}\\data.txt').readAsStringSync(), 'v2', reason: 'الملفات الجديدة انسخت');
    expect(await hung2.exitCode.timeout(const Duration(seconds: 10)), isNot(0), reason: 'البرنامج العالق انسكر');
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('ويندوز: السكربت ما ينتظر برنامج ثاني أخذ نفس الرقم', (tester) async {
    if (!Platform.isWindows) return;
    final base = await Directory.systemTemp.createTemp('nexa_upd2');
    final from = Directory('${base.path}\\new')..createSync();
    final to = Directory('${base.path}\\app')..createSync();
    File('${from.path}\\start.cmd').writeAsStringSync('@echo off\r\necho started> "${to.path}\\started.txt"\r\n');
    // رقم برنامج شغال بس اسمه مو نيكسا (مثل لما ويندوز يعيد استخدام الرقم)
    final other = await Process.start('powershell', ['-NoProfile', '-Command', 'Start-Sleep -Seconds 120']);
    final bat = File('${base.path}\\upd.bat')
      ..writeAsStringSync(windowsUpdaterScript(pid: other.pid, from: from.path, to: to.path, exe: 'start.cmd'));
    // تشخيص: نفس السكربت بس يطبع كل خطوة
    final dbg = File('${base.path}\\dbg.bat')
      ..writeAsStringSync(bat.readAsStringSync().replaceFirst('@echo off', '@echo on').replaceAll(' >nul', '').replaceAll('(goto) 2>nul & del "%~f0"', 'echo END'));
    final pr = await Process.start('cmd', ['/c', dbg.path]);
    final outBuf = StringBuffer();
    pr.stdout.transform(const SystemEncoding().decoder).listen(outBuf.write);
    pr.stderr.transform(const SystemEncoding().decoder).listen(outBuf.write);
    await pr.exitCode.timeout(const Duration(seconds: 25), onTimeout: () {
      pr.kill();
      return -1;
    });
    for (final line in outBuf.toString().split('\n').take(60)) {
      step('BAT> ${line.trimRight()}');
    }
    final st = File('${to.path}\\started.txt');
    if (st.existsSync()) st.deleteSync();
    final sw = Stopwatch()..start();
    await Process.start('cmd', ['/c', bat.path], mode: ProcessStartMode.detached);
    var ok = false;
    while (sw.elapsed < const Duration(seconds: 30)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (File('${to.path}\\started.txt').existsSync()) {
        ok = true;
        break;
      }
    }
    step('updater reused pid ${sw.elapsed.inSeconds}s ok=$ok');
    expect(ok, isTrue);
    expect(sw.elapsed.inSeconds, lessThan(10), reason: 'ما ينتظر البرنامج الثاني');
    other.kill();
  });
}
