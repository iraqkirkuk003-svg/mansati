@Timeout(Duration(minutes: 15))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_cover.dart' show coverName, coverPrefix;
import 'package:nexa/core/archive/archive_excel.dart' show folderTitle, sectionBookPath;
import 'package:nexa/core/archive/archive_index.dart' show sectionIndexPath;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/archive_transfer.dart' show archiveFolderName;
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// يوم شغل حقيقي بالأرشفة، كله من الشاشات مثل الموظف (بيانات وهمية):
/// أول فتح ← سنة ← المرجع (وحدتي، جهة، مرجع أضابير من ملف إكسل، إضافة اضبارة للمرجع وتغيير اسم) ←
/// اضبارة بيدي ← كتب صادرة وواردة بصورها ومرفقاتها ← ملي الحقول والاعتماد ← تعديل الرقم ← نقل لاضبارة ثانية
/// برقمها ← حذف واسترجاع من السلة ← إرجاع للمراجعة واعتماد من جديد ← البحث بالرقم ← تغيير اسم ورقم اضبارة
/// (من القائمة ومن داخلها) ← تغيير اسم القسم. بعد كل خطوة: الصور بمكانها وبنفس محتواها، سجل الترحيل وسجل
/// أرقام الكتب يطابقون، ومجلد الاضبارة بيه بس النموذج والـ zip. وبالأخير يفتح الأرشيف من القرص من جديد ويتأكد من كلشي.
void main() {
  late Directory docs;
  final sep = Platform.pathSeparator;
  final picks = <List<String>>[];
  setUp(() {
    docs = Directory.systemTemp.createTempSync('real_work');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
    picks.clear();
    debugPickFiles = (title) async => picks.isEmpty ? null : picks.removeAt(0);
  });
  tearDown(() {
    debugPickFiles = null;
    ArchiveCtx.close();
  });

  String screen() => [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? ''].where((x) => x.isNotEmpty).join(' ‖ ');

  Future<void> frames(WidgetTester t, [int n = 3]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> until(WidgetTester t, bool Function() ok, String what, {int max = 900}) async {
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
      await frames(t, 1);
    }
    if (!ok()) fail('ما صار: $what\nالشاشة: ${screen()}');
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;
  Finder k(String key) => find.byKey(Key(key));
  bool idle() => !has(find.byType(LinearProgressIndicator));

  /// إلى أعلى القائمة: بطاقة «سنة جديدة» تختفي بعد إضافة السنة فيصعد ما تحتها.
  Future<void> toTop(WidgetTester t) async {
    for (final e in find.byType(Scrollable).evaluate().toList()) {
      final p = ((e as StatefulElement).state as ScrollableState).position;
      if (p.axis == Axis.vertical && p.hasContentDimensions) p.jumpTo(0);
    }
    await t.pump(const Duration(milliseconds: 100));
  }

  void noSnacks(WidgetTester t) {
    for (final e in find.byType(ScaffoldMessenger).evaluate()) {
      ((e as StatefulElement).state as ScaffoldMessengerState).clearSnackBars();
    }
  }

  /// القائمة الرئيسية بالشاشة (أطول قائمة عمودية ظاهرة)
  Finder? mainList() {
    Element? best;
    var h = 0.0;
    for (final e in find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).evaluate()) {
      final r = e.renderObject;
      if (r is RenderBox && r.hasSize && r.size.height > h) {
        h = r.size.height;
        best = e;
      }
    }
    final b = best;
    return b == null ? null : find.byElementPredicate((e) => e == b);
  }

  /// يلگى الزر: إذا مو مبني بعد (القائمة تنبني بالتدريج) ينزل بالشاشة، وبعدين يصعد، مثل المستخدم.
  Future<void> reveal(WidgetTester t, Finder f, String what) async {
    for (var i = 0; i < 12 && !has(f); i++) {
      await frames(t, 1);
    }
    for (final dy in [-250.0, 250.0]) {
      for (var i = 0; i < 30 && !has(f); i++) {
        final l = mainList();
        if (l == null) break;
        await t.drag(l, Offset(0, dy), warnIfMissed: false);
        await frames(t, 1);
      }
    }
    await until(t, () => has(f), what);
  }

  Future<void> tap(WidgetTester t, Finder f, String what) async {
    await reveal(t, f, what);
    await until(t, idle, 'ينتظر يخلص الحفظ قبل: $what');
    noSnacks(t);
    await frames(t, 2);
    await t.ensureVisible(f.first);
    await frames(t, 2);
    await t.tap(f.first);
    await frames(t, 2);
  }

  Future<void> tapKey(WidgetTester t, String key) => tap(t, k(key), key);

  Future<void> type(WidgetTester t, String key, String v) async {
    await reveal(t, k(key), key);
    await t.ensureVisible(k(key));
    await frames(t, 1);
    await t.enterText(k(key), v);
    await frames(t, 1);
  }

  Future<void> back(WidgetTester t) async {
    await until(t, idle, 'ينتظر قبل الرجوع');
    // الشاشة السابقة خلصت تسكيرها (زر رجوع واحد بالشاشة)
    await until(t, () => find.byType(BackButton).evaluate().length == 1, 'زر رجوع واحد');
    noSnacks(t);
    final n = find.byType(BackButton).evaluate().length;
    await t.pageBack();
    await frames(t, 4);
    await until(t, () => find.byType(BackButton).evaluate().length < n || n == 1, 'الرجوع');
    await frames(t, 6);
  }

  /// صورة كتاب وهمية (لون مختلف لكل وحدة حتى نعرف أي صورة وين)
  String page(String name, int c) {
    final im = img.Image(width: 240, height: 320);
    img.fill(im, color: img.ColorRgb8(c, 255 - c, (c * 7) % 255));
    img.fillRect(im, x1: 10, y1: 10, x2: 10 + c % 200, y2: 40, color: img.ColorRgb8(0, 0, 0));
    final f = File('${docs.path}$sep$name.png')..writeAsBytesSync(img.encodePng(im));
    return f.path;
  }

  ArchiveStore st() => ArchiveCtx.current!.store;

  /// كل صفوف سجلات الاضبارة على القرص (نص واحد لكل صف، أرقام إنجليزية)
  List<String> regRows(ArchiveStore s, ArchiveFolder f) {
    final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
    if (!dir.existsSync()) return const [];
    return [
      for (final file in dir.listSync().whereType<File>().where((x) => x.path.endsWith('.xlsx')))
        for (final sh in loadTableFile('r.xlsx', file.readAsBytesSync()).sheets)
          for (final r in sh.rows) westernDigits(plainNumber(r.join(' | '))),
    ];
  }

  List<String> bookRows(ArchiveStore s) => [
        for (final file in s.root.listSync(recursive: true).whereType<File>().where((x) => x.path.contains('سجل أرقام الكتب') && x.path.endsWith('.xlsx')))
          for (final sh in loadTableFile('r.xlsx', file.readAsBytesSync()).sheets)
            for (final r in sh.rows) westernDigits(plainNumber(r.join(' | '))),
      ];

  // id الكتاب ← محتوى صوره بالترتيب (الأصل ثم المرفقات)
  final want = <String, List<Uint8List>>{};
  const marker = 'كتابنا'; // كل مواضيع الكتب تبدي بهذي الكلمة (وما موجودة بأي اسم ثاني)

  /// الفحص الشامل بعد كل خطوة
  Future<void> checkAll(WidgetTester t, ArchiveStore s, String step) async {
    // كتابة النماذج بعد العملية (الفهرس آخرها) تخلص قبل الفحص
    await frames(t, 3);
    await until(t, () => !s.busy, '$step: كتابة النماذج خلصت', max: 3000);
    await t.runAsync(() async {
      for (final d in s.docs) {
        final exp = want[d.id];
        if (exp == null) continue;
        expect(d.pages.length, exp.length, reason: '$step: عدد صور ${d.number}');
        for (var i = 0; i < exp.length; i++) {
          expect(await s.pageBytes(d.pages[i]), exp[i], reason: '$step: صورة ${i + 1} للكتاب ${d.number} (${d.pages[i]})');
        }
        if (!d.isDeleted && d.status == DocStatus.approved) {
          final zip = s.photosDirOf(d);
          for (final p in d.pages) {
            expect(ArchiveStore.photoSlot(p)?.$1, zip, reason: '$step: صورة ${d.number} داخل مجلد نوعها وصنفها باضبارتها');
            expect(File('${s.root.path}$sep$p').existsSync(), isTrue, reason: '$step: صورة ${d.number} ملف عادي');
          }
          if (d.pages.length > 1) {
            final inner = [for (final p in d.pages) ArchiveStore.photoSlot(p)!.$2];
            expect(inner.every((e) => e.contains('/')), isTrue, reason: '$step: كتاب ويه مرفقات = مجلد برقمه داخل مجلد الكتب ($inner)');
            expect(inner.map((e) => e.split('/').first).toSet().length, 1, reason: '$step: الأصل والمرفقات بنفس المجلد');
            expect(inner.toSet().length, inner.length, reason: '$step: كل صورة باسم خاص');
          }
        } else {
          for (final p in d.pages) {
            expect(ArchiveStore.photoSlot(p), isNull, reason: '$step: ${d.number} مو مرحّل: مو بمجلد كتب الاضبارة');
          }
        }
      }
      final books = bookRows(s);
      expect(s.folders.map((f) => s.folderPath(f)).toSet().length, s.folders.length, reason: '$step: كل اضبارة إلها مجلد خاص');
      for (final f in s.folders) {
        // داخل مجلد الاضبارة: النموذج ومجلدات الكتب المصورة (وواجهتها) بس
        final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
        expect(dir.existsSync(), isTrue, reason: '$step: مجلد ${f.name}');
        // كل سنة بمجلدها، وكل قسم بمجلده داخلها: ماكو تداخل
        final yr = s.yearOf(s.sectionOf(f));
        expect(s.folderPath(f).split(RegExp(r'[\\/]')).first, '${yr.year}', reason: '$step: ${f.name} داخل مجلد سنته ${yr.year}');
        expect(s.folderPath(f).split(RegExp(r'[\\/]'))[1], safeName(s.sectionOf(f).name), reason: '$step: ${f.name} داخل مجلد قسمه');
        for (final e in dir.listSync()) {
          final name = e.path.split(sep).last;
          expect((e is File && (name.endsWith('.xlsx') || name.endsWith('.docx') || name.startsWith(coverPrefix))) || (e is Directory && ArchiveStore.photosDirPattern.hasMatch(name)), isTrue,
              reason: '$step: «$name» ما لازم يكون بمجلد الاضبارة ${f.name}');
        }
        for (final kind in DocKind.values) {
          expect(Directory('${dir.path}$sep${ArchiveStore.photosDirName(kind, 'ج')}').existsSync(), isTrue, reason: '$step: مجلد ${kind.label} صنف ج بـ ${f.name}');
        }
        // سجل الترحيل = الكتب المرحّلة بنفس الترتيب
        final rows = regRows(s, f).where((r) => r.contains(marker)).toList();
        final ok = s.approvedOf(f);
        expect(rows.length, ok.length, reason: '$step: سجل ${f.name}: ${rows.join(' // ')}');
        for (var i = 0; i < ok.length; i++) {
          expect(rows[i], contains(ok[i].subject), reason: '$step: سجل ${f.name} صف ${i + 1}');
          expect(rows[i], contains(westernDigits(ok[i].number)), reason: '$step: سجل ${f.name} صف ${i + 1} الرقم');
        }
      }
      // الشكل بالضبط (طلب عباس): السنة ← مجلدات الأقسام بس؛ القسم ← سجل أرقام الصادرة + الواردة + فهرس أضابير القسم
      // + مجلدات أضابيره؛ الاضبارة ← نموذج الترحيل + الواجهة (وورد) + مجلدات الكتب المصورة (مو zip)
      for (final y in s.years) {
        final yd = Directory('${s.root.path}$sep${y.year}');
        if (!yd.existsSync()) continue;
        final secNames = {for (final sec in s.sectionsOf(y.id)) safeName(sec.name)};
        for (final e in yd.listSync()) {
          final n = e.path.split(sep).last;
          expect(e is Directory && secNames.contains(n), isTrue, reason: '$step: «$n» ما لازم يكون بمجلد السنة ${y.year}');
        }
        for (final sec in s.sectionsOf(y.id)) {
          final sd = Directory('${yd.path}$sep${safeName(sec.name)}');
          if (!sd.existsSync()) continue;
          final files = {for (final e in sd.listSync().whereType<File>()) e.path.split(sep).last};
          final wantFiles = {
            for (final k in DocKind.values) sectionBookPath(s, sec, k).split(sep).last,
            sectionIndexPath(y, sec).split(sep).last,
          };
          expect(files, wantFiles, reason: '$step: ملفات قسم ${sec.name}');
          final dirs = {for (final e in sd.listSync().whereType<Directory>()) e.path.split(sep).last};
          expect(dirs, {for (final f in s.folders.where((f) => f.sectionId == sec.id)) s.folderPath(f).split(sep).last}, reason: '$step: أضابير قسم ${sec.name}');
          // فهرس القسم بيه أضابيره بس (منعزل عن القسم الثاني)
          final x = ZipDecoder().decodeBytes(File('${sd.path}$sep${sectionIndexPath(y, sec).split(sep).last}').readAsBytesSync());
          final words = RegExp(r'<w:t(?: [^>]*)?>([^<]*)</w:t>').allMatches(utf8.decode(x.findFile('word/document.xml')!.content as List<int>)).map((m) => m[1]!).join(' ');
          final mine = {for (final f in s.folders.where((f) => f.sectionId == sec.id)) folderTitle(f.name, f.number)};
          for (final f in s.foldersOfYear(y.id)) {
            final t = folderTitle(f.name, f.number);
            if (f.sectionId == sec.id) {
              expect(words, contains(t), reason: '$step: فهرس ${sec.name} بيه «$t»');
            } else if (!mine.any((m) => m.contains(t) || t.contains(m))) {
              expect(words, isNot(contains(t)), reason: '$step: فهرس ${sec.name} ما بيه «$t» (من قسم ثاني)');
            }
          }
        }
      }
      for (final f in s.folders) {
        final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
        final files = {for (final e in dir.listSync().whereType<File>()) e.path.split(sep).last};
        expect(files.where((n) => n.startsWith(coverPrefix)).toList(), [coverName(f)], reason: '$step: واجهة ${f.name} وورد بمجلدها');
        expect(files.where((n) => n.endsWith('.zip')), isEmpty, reason: '$step: ماكو zip بـ ${f.name}');
        expect(files.where((n) => n.startsWith('اضبارة ')).isNotEmpty, isTrue, reason: '$step: نموذج ترحيل ${f.name}');
        expect(files.every((n) => n.startsWith('اضبارة ') || n.startsWith(coverPrefix)), isTrue, reason: '$step: ملفات ${f.name}: $files');
      }
      // سجل أرقام الكتب: كل مرحّل مرة وحدة، والباقي ما موجود
      for (final d in s.docs) {
        final n = books.where((r) => r.contains(d.subject)).length;
        expect(n, !d.isDeleted && d.status == DocStatus.approved ? 1 : 0, reason: '$step: سجل أرقام الكتب: ${d.subject}');
      }
    });
  }

  /// يفتح الكتاب، يملي حقوله، ويعتمده (أو يحفظ التعديل)
  Future<void> fill(WidgetTester t, {String? number, String? date, String? subject, String? unit, String? fileRef}) async {
    await until(t, () => has(k('archive_field_number')), 'شاشة الكتاب');
    if (number != null) await type(t, 'archive_field_number', number);
    if (fileRef != null) await type(t, 'archive_field_fileRef', fileRef);
    if (date != null) await type(t, 'archive_field_date', date);
    if (subject != null) await type(t, 'archive_field_subject', subject);
    if (unit != null) await type(t, 'archive_field_unit', unit);
  }

  Future<void> approve(WidgetTester t, ArchiveDoc d) async {
    // الحقول الي القارئ شك بيها وما تغيّرت: «القيمة صحيحة» (مثل المستخدم: يراجعها ويأكدها)
    for (final f in d.doubts.toList()) {
      if (!d.doubts.contains(f)) continue; // تأكيد حقل قبله حفظ الحقول المعدّلة كلها
      final key = switch (f) { 'grade' => 'archive_grade_ok', 'folder' => 'archive_folder_keep', _ => 'archive_confirm_$f' };
      await reveal(t, k(key), 'تأكيد $f');
      await tapKey(t, key);
      await until(t, () => !d.doubts.contains(f) && idle(), 'تأكيد $f انحفظ');
    }
    await tapKey(t, 'archive_approve');
    var said = '';
    for (var i = 0; i < 900 && has(k('archive_doc_form')); i++) {
      for (final e in find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate()) {
        said = (e.widget as Text).data ?? said;
      }
      await frames(t, 1);
    }
    if (has(k('archive_doc_form'))) fail('الاعتماد ما صار: «$said» • شك: ${d.doubts} • ناقص: ${st().missingFields(d)}');
    await until(t, idle, 'الحفظ بعد الاعتماد');
  }

  Future<void> saveEdit(WidgetTester t) async {
    await tapKey(t, 'archive_approve');
    await until(t, () => has(find.textContaining('حُفظ التعديل')) || has(k('archive_move_yes')), 'حفظ التعديل');
  }

  /// يضيف كتب من «الملفات» ويرجع الجديدة
  Future<List<ArchiveDoc>> add(WidgetTester t, String btn, String src, List<String> files) async {
    final before = st().docs.map((d) => d.id).toSet();
    picks.add(files);
    await tapKey(t, btn);
    await tapKey(t, src);
    await until(t, () => has(find.textContaining('أُضيفت')), 'الإضافة (${files.length})');
    await until(t, idle, 'الحفظ بعد الإضافة');
    final added = st().docs.where((d) => !before.contains(d.id)).toList();
    expect(added.length, files.length, reason: 'كل ملف كتاب');
    for (var i = 0; i < added.length; i++) {
      want[added[i].id] = [File(files[i]).readAsBytesSync()];
      expect(added[i].status, DocStatus.pending, reason: 'الصورة فارغة: ينتظر المراجعة');
    }
    return added;
  }

  Future<void> openDoc(WidgetTester t, ArchiveDoc d) => tapKey(t, 'archive_doc_${d.id}');

  Future<void> attach(WidgetTester t, ArchiveDoc d, String file) async {
    final n = d.pages.length;
    picks.add([file]);
    await tapKey(t, 'archive_attach');
    await tapKey(t, 'archive_attach_files');
    await until(t, () => d.pages.length == n + 1 && idle(), 'المرفق ينضاف');
    want[d.id] = [...want[d.id]!, File(file).readAsBytesSync()];
  }

  testWidgets('يوم شغل كامل بالأرشفة من الشاشات: مرجع، أضابير، صادر ووارد بصور ومرفقات، تعديل، نقل، حذف واسترجاع، تغيير أسماء وأرقام', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final refsFile = '${docs.path}${sep}قائمة الأضابير.xlsx';
    File(refsFile).writeAsBytesSync(buildXlsx([
      ('الأضابير', [
        ['القسم', 'اسم الاضبارة', 'رقم الاضبارة'],
        ['الإدارة', 'التعاميم', '٤٥/٢'],
        ['', 'الإجازات', '٤٥/٣'],
        ['الأفراد', 'الذاتية', '٥٠/١'],
      ])
    ]));

    // ── ١) أول فتح: اختيار مكان الأرشيف ──
    await t.pumpWidget(const MaterialApp(home: ArchiveScreen()));
    await tapKey(t, 'archive_choose_root');
    await tapKey(t, 'archive_root_default');
    await until(t, () => has(k('archive_add_year')), 'الأرشيف انفتح');
    expect(st().root.path, '${docs.path}$sep$archiveFolderName');

    // ── ٢) سنة ──
    await tapKey(t, 'archive_add_year');
    await type(t, 'archive_ask_field', '2026');
    await tapKey(t, 'archive_ask_ok');
    await until(t, () => has(k('archive_year_2026')), 'السنة');

    // ── ٣) المرجع: وحدتي، جهة، مرجع الأضابير من ملف ──
    await tapKey(t, 'archive_reference');
    await tapKey(t, 'ref_part_mine');
    await type(t, 'archive_own_unit', 'الفوج التجريبي الأول');
    await tapKey(t, 'archive_own_save');
    await until(t, () => st().ownUnit == 'الفوج التجريبي الأول' && has(find.textContaining('حُفظ')), 'وحدتي');
    await back(t);
    await tapKey(t, 'ref_part_units');
    await tapKey(t, 'archive_add_unit');
    await type(t, 'archive_unit_name', 'اللواء التجريبي الثاني');
    await type(t, 'archive_unit_codes', 'ل ت ٢، اللواء الثاني');
    await tapKey(t, 'archive_unit_ok');
    await until(t, () => st().units.any((u) => u.name == 'اللواء التجريبي الثاني'), 'الجهة بالمرجع');
    await back(t);
    await tapKey(t, 'ref_part_folders');
    picks.add([refsFile]);
    await tapKey(t, 'refs_import');
    await tapKey(t, 'refs_save');
    await tapKey(t, 'refs_apply');
    await tapKey(t, 'refs_result_ok');
    await until(t, () => has(k('refs_import')), 'رجع للمرجع');
    var s = st();
    final y = s.years.single;
    ArchiveFolder fol(String n, [int year = 2026]) => st().folders.firstWhere(
        (f) => numberKey(f.number) == numberKey(n) && st().yearOf(st().sectionOf(f)).year == year,
        orElse: () => throw TestFailure('ماكو اضبارة $n بسنة $year'));
    expect(s.sectionsOf(y.id).map((x) => x.name).toSet(), {'الإدارة', 'الأفراد'});
    expect({fol('45/2').name, fol('45/3').name, fol('50/1').name}, {'التعاميم', 'الإجازات', 'الذاتية'});
    // تعديل مرجع القسم: اضبارة جديدة للمرجع، وتغيير اسم بالمرجع (الاضبارة الموجودة ما تتغير)
    await tapKey(t, 'refs_section_الإدارة');
    await tapKey(t, 'refs_add_row_0');
    await type(t, 'refs_name_0_2', 'الدورات');
    await type(t, 'refs_number_0_2', '45/7');
    await type(t, 'refs_name_0_1', 'الإجازات والعطل');
    await tapKey(t, 'refs_save');
    await tapKey(t, 'refs_apply');
    await tapKey(t, 'refs_result_ok');
    await until(t, () => has(k('refs_import')), 'رجع للمرجع بعد التعديل');
    expect(fol('45/7').name, 'الدورات', reason: 'الاضبارة الجديدة بالمرجع انضافت');
    expect(fol('45/3').name, 'الإجازات', reason: 'الموجودة ما تتغير');
    expect(folderRefsFor(st(), 'الإدارة').map((r) => r.name).toList(), ['التعاميم', 'الإجازات والعطل', 'الدورات']);
    await back(t);
    await back(t);

    // ── ٤) اضبارة بيدي ──
    await tapKey(t, 'archive_add_folder_الأفراد');
    await type(t, 'add_folder_key', '50');
    await type(t, 'add_folder_no', '2');
    await type(t, 'add_folder_name', 'السجلات');
    await tapKey(t, 'add_folder_ok');
    await until(t, () => st().folders.any((f) => f.name == 'السجلات') && idle(), 'الاضبارة اليدوية');
    expect(numberKey(fol('50/2').number), numberKey('50/2'));
    await until(t, () => st().folders.every((f) => Directory('${st().root.path}$sep${st().folderPath(f)}').existsSync()), 'مجلد كل اضبارة بالقرص');
    await until(t, () => Directory('${st().root.path}$sep${st().folderPath(fol('50/2'))}$sep${ArchiveStore.photosDirName(DocKind.incoming, 'ج')}').existsSync(),
        'مجلد كتب الاضبارة اليدوية');
    s = st();
    await checkAll(t, s, 'بعد الأضابير');

    // ── ٥) كتب باضبارة التعاميم ٤٥/٢ ──
    await tapKey(t, 'archive_folder_${fol('45/2').number}');
    await until(t, () => has(k('archive_add_out')), 'شاشة الاضبارة');
    // صادر بدون مرفقات
    final a = (await add(t, 'archive_add_out', 'archive_src_single', [page('a', 10)])).single;
    await openDoc(t, a);
    await fill(t, number: '812', date: '2026/12/01', subject: 'كتابنا تعميم أول', unit: 'الفوج التجريبي الأول');
    await approve(t, a);
    expect(a.status, DocStatus.approved);
    await checkAll(t, st(), 'صادر ٨١٢');
    // وارد ويه مرفق
    final b = (await add(t, 'archive_add_in', 'archive_src_single', [page('b', 40)])).single;
    await openDoc(t, b);
    await fill(t, number: '5', date: '2026/12/02', subject: 'كتابنا وارد ويه مرفق', unit: 'اللواء التجريبي الثاني');
    await attach(t, b, page('b_att', 70));
    await approve(t, b);
    await checkAll(t, st(), 'وارد ٥ ويه مرفق');
    // عدة كتب صادرة مرة وحدة: واحد رقمه صغير ويه مرفق (نفس حالة غلط v0.3.90)
    final many = await add(t, 'archive_add_out', 'archive_src_files', [page('c', 100), page('d', 130)]);
    await openDoc(t, many[0]);
    await fill(t, number: '813', date: '2026/12/03', subject: 'كتابنا تعميم ثاني', unit: 'الفوج التجريبي الأول');
    await approve(t, many[0]);
    await openDoc(t, many[1]);
    await fill(t, number: '1', date: '2026/12/04', subject: 'كتابنا صادر رقمه واحد', unit: 'الفوج التجريبي الأول');
    await attach(t, many[1], page('d_att1', 160));
    await attach(t, many[1], page('d_att2', 190));
    await approve(t, many[1]);
    final c = many[0], e = many[1];
    await checkAll(t, st(), 'عدة كتب');
    expect([for (final d in st().approvedOf(fol('45/2'))) d.number], ['812', '5', '813', '1']);

    // ── ٦) تعديل رقم كتاب مرحّل ──
    await openDoc(t, a);
    await fill(t, number: '820');
    await saveEdit(t);
    await back(t);
    expect(a.number, '820');
    await checkAll(t, st(), 'تعديل الرقم');
    expect(regRows(st(), fol('45/2')).any((r) => r.contains('812')), isFalse, reason: 'الرقم القديم راح من السجل');

    // ── ٧) نقل كتاب لاضبارة ثانية برقمها ──
    await openDoc(t, c);
    await fill(t, fileRef: '45/3');
    await saveEdit(t);
    await tapKey(t, 'archive_move_yes');
    await until(t, () => has(find.textContaining('نُقلت')), 'النقل');
    await back(t);
    expect(st().folderOf(c).number, fol('45/3').number);
    await checkAll(t, st(), 'النقل');

    // ── ٨) حذف كتاب (ويه مرفقين) ──
    await openDoc(t, e);
    await tapKey(t, 'archive_delete');
    await tapKey(t, 'archive_delete_ok');
    await until(t, () => e.isDeleted && !has(k('archive_doc_form')), 'الحذف');
    await until(t, idle, 'الحفظ بعد الحذف');
    await checkAll(t, st(), 'الحذف');

    // ── ٩) إرجاع للمراجعة واعتماد من جديد ──
    await openDoc(t, b);
    await tapKey(t, 'archive_unapprove');
    await tapKey(t, 'archive_unapprove_ok');
    await until(t, () => b.status == DocStatus.pending && idle(), 'الإرجاع');
    await checkAll(t, st(), 'الإرجاع للمراجعة');
    await approve(t, b);
    await checkAll(t, st(), 'الاعتماد من جديد');
    expect([for (final d in st().approvedOf(fol('45/2'))) d.number], ['820', '5']);
    await back(t);

    // ── ١٠) الاسترجاع من السلة ──
    await tapKey(t, 'archive_menu');
    await tap(t, find.text('سلة المحذوفات'), 'السلة');
    await tapKey(t, 'trash_restore_${e.id}');
    await until(t, () => !e.isDeleted && !has(k('trash_restore_${e.id}')) && idle(), 'الاسترجاع');
    await back(t);
    expect([for (final d in st().approvedOf(fol('45/2'))) d.number], ['820', '5', '1'], reason: 'رجع بآخر التسلسل');
    await checkAll(t, st(), 'الاسترجاع');

    // ── ١١) البحث برقم الكتاب ──
    await type(t, 'archive_search', '820');
    await until(t, () => has(k('archive_hit_${a.id}')), 'البحث بالرقم');
    await type(t, 'archive_search', '');

    // ── ١٢) تغيير اسم ورقم اضبارة من القائمة ──
    await tap(t, find.descendant(of: k('archive_folder_${fol('45/2').number}'), matching: find.byIcon(Icons.edit_rounded)), 'تعديل الاضبارة');
    await type(t, 'rename_name', 'التعاميم الإدارية');
    await type(t, 'rename_number', '45/9');
    await tapKey(t, 'rename_ok');
    await until(t, () => st().folders.any((f) => numberKey(f.number) == numberKey('45/9')) && idle(), 'تغيير الاضبارة');
    await until(t, () => has(k('archive_folder_${fol('45/9').number}')), 'الاضبارة بالقائمة برقمها الجديد');
    expect(fol('45/9').name, 'التعاميم الإدارية');
    expect(folderRefsFor(st(), 'الإدارة').any((r) => numberKey(r.number) == numberKey('45/9') && r.name == 'التعاميم الإدارية'), isTrue,
        reason: 'المرجع تعدّل وياها');
    expect(folderRefsFor(st(), 'الإدارة').any((r) => numberKey(r.number) == numberKey('45/2')), isFalse);
    for (final d in st().docs.where((d) => d.folderId == fol('45/9').id && d.fileRef.isNotEmpty)) {
      expect(numberKey(d.fileRef), numberKey('45/9'), reason: 'رقم الاضبارة بالكتاب ${d.number}');
    }
    await checkAll(t, st(), 'تغيير اسم ورقم الاضبارة');

    // ── ١٣) تغيير رقم اضبارة من داخلها ──
    await tapKey(t, 'archive_folder_${fol('45/3').number}');
    await tapKey(t, 'archive_folder_rename');
    await type(t, 'rename_number', '45/5');
    await tapKey(t, 'rename_ok');
    await until(t, () => has(find.textContaining('عُدّلت')) && idle(), 'تغيير الرقم من داخل الاضبارة');
    await back(t);
    expect(st().folderOf(c).number, fol('45/5').number);
    await checkAll(t, st(), 'تغيير الرقم من داخل الاضبارة');

    // ── ١٤) تغيير اسم القسم ──
    await tapKey(t, 'archive_reference');
    await tapKey(t, 'ref_part_tree');
    final sec = st().sections.firstWhere((x) => x.name == 'الإدارة');
    await tapKey(t, 'ref_section_${sec.id}');
    await type(t, 'section_edit_name', 'الشؤون الإدارية');
    await tapKey(t, 'section_edit_ok');
    await until(t, () => has(find.textContaining('عُدّل القسم')) && idle(), 'تغيير اسم القسم');
    await back(t);
    await back(t);
    expect(sec.name, 'الشؤون الإدارية');
    expect(folderRefsOf(st()).keys.toSet(), {'الشؤون الإدارية', 'الأفراد'}, reason: 'المرجع مشى ويه القسم');
    expect(Directory('${st().root.path}$sep${st().folderPath(fol('45/9'))}').path, contains('الشؤون الإدارية'));
    await checkAll(t, st(), 'تغيير اسم القسم');

    // ── ١٥) سنة جديدة: كلشي إلها لحالها، والمرجع يسوي أقسامها وأضابيرها ──
    await tapKey(t, 'archive_year_pick');
    await tapKey(t, 'archive_add_year');
    await type(t, 'archive_ask_field', '2027');
    await tapKey(t, 'archive_ask_ok');
    await tapKey(t, 'plan_go');
    // «السجلات» انكتبت باليد وانضافت للمرجع وحدها: السنة الجديدة تسويها بلا سؤال
    await until(t, () => st().years.any((y) => y.year == 2027) && idle(), 'سنة 2027');
    await toTop(t);
    await until(t, () => has(k('archive_year_2027')) && idle(), 'سنة 2027 هي المعروضة');
    final y27 = st().years.firstWhere((x) => x.year == 2027);
    expect(st().sectionsOf(y27.id).map((x) => x.name).toSet(), {'الشؤون الإدارية', 'الأفراد'}, reason: 'أقسام السنة الجديدة من المرجع');
    expect({for (final f in st().foldersOfYear(y27.id)) numberKey(f.number)}, {for (final n in ['45/9', '45/5', '45/7', '50/1', '50/2']) numberKey(n)},
        reason: 'كل أضابير المرجع، والي انكتبت باليد وياها');
    expect(st().foldersOfYear(y27.id).every((f) => st().docs.every((d) => d.folderId != f.id)), isTrue, reason: 'السنة الجديدة فارغة');
    await until(t, () => st().folders.every((f) => Directory('${st().root.path}$sep${st().folderPath(f)}').existsSync()), 'مجلدات السنة الجديدة');
    // كتاب بالسنة الجديدة بنفس رقم كتاب ٢٠٢٦ وبنفس رقم الاضبارة
    final f27 = fol('45/9', 2027);
    expect(st().folderPath(f27), isNot(st().folderPath(fol('45/9'))));
    await tapKey(t, 'archive_folder_${f27.number}');
    await until(t, () => has(k('archive_add_out')), 'اضبارة ٢٠٢٧');
    final n27 = (await add(t, 'archive_add_out', 'archive_src_single', [page('y27', 220)])).single;
    expect(n27.folderId, f27.id);
    await openDoc(t, n27);
    await fill(t, number: '820', date: '2027/01/05', subject: 'كتابنا سنة جديدة', unit: 'الفوج التجريبي الأول');
    await approve(t, n27);
    await back(t);
    expect(n27.pages.single, startsWith('2027'), reason: 'صورته بمجلد ٢٠٢٧');
    expect(st().approvedOf(fol('45/9')).map((d) => d.number).toList(), ['820', '5', '1'], reason: 'سجل ٢٠٢٦ ما تغيّر');
    expect(st().approvedOf(f27).map((d) => d.number).toList(), ['820']);
    await checkAll(t, st(), 'السنة الجديدة');
    // البحث بالرقم بالسنة المختارة بس
    await type(t, 'archive_search', '820');
    await until(t, () => has(k('archive_hit_${n27.id}')), 'البحث بـ ٢٠٢٧');
    expect(has(k('archive_hit_${a.id}')), isFalse, reason: 'كتاب ٢٠٢٦ ما يطلع ببحث ٢٠٢٧');
    await type(t, 'archive_search', '');
    // الرجوع لـ ٢٠٢٦: أضابيرها مثل ما هي
    await tapKey(t, 'archive_year_pick');
    await tapKey(t, 'archive_year_item_2026');
    await toTop(t);
    await until(t, () => has(k('archive_year_2026')), 'رجعت ٢٠٢٦');
    // ترتيب احترافي: الأقسام حسب أرقام أضابيرها (٤٥/… قبل ٥٠/…)، والأضابير بالقسم حسب رقمها
    double top(Finder f) => t.getTopLeft(f).dy;
    await reveal(t, k('archive_section_الشؤون الإدارية'), 'قسم الشؤون');
    await reveal(t, k('archive_section_الأفراد'), 'قسم الأفراد');
    await until(t, () => has(k('archive_section_الشؤون الإدارية')) && has(k('archive_section_الأفراد')), 'القسمين بالشاشة');
    expect(top(k('archive_section_الشؤون الإدارية')), lessThan(top(k('archive_section_الأفراد'))), reason: 'ترتيب الأقسام');
    final adm = [for (final n in ['45/5', '45/7', '45/9']) fol(n)];
    for (final f in adm) {
      await reveal(t, k('archive_folder_${f.number}'), 'اضبارة ${f.number}');
    }
    if (adm.every((f) => has(k('archive_folder_${f.number}')))) {
      for (var i = 1; i < adm.length; i++) {
        expect(top(k('archive_folder_${adm[i - 1].number}')), lessThan(top(k('archive_folder_${adm[i].number}'))), reason: 'ترتيب الأضابير بالرقم');
      }
    }
    expect(has(k('archive_year_summary')), isTrue, reason: 'ملخص السنة');
    await reveal(t, k('archive_folder_${fol('50/2').number}'), 'اضبارة ٢٠٢٦ ترجع تبين');
    // الفهرس: ملف لكل سنة
    final idx = st().root.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.docx')).map((f) => f.path.substring(st().root.path.length + 1)).toList();
    for (final yy in ['2026', '2027']) {
      expect(idx.any((p) => p.startsWith(yy)), isTrue, reason: 'فهرس $yy بمجلده: $idx');
    }

    // ── ١٦) الأرشيف من القرص من جديد (مثل ما تسكّر البرنامج وتفتحه) ──
    final again = (await t.runAsync(() => ArchiveStore.open(st().root)))!;
    expect(again.docs.length, st().docs.length);
    final byId = {for (final d in again.docs) d.id: d};
    for (final d in st().docs) {
      final o = byId[d.id]!;
      expect([o.number, o.subject, o.unit, o.status, o.folderId, o.pages], [d.number, d.subject, d.unit, d.status, d.folderId, d.pages]);
    }
    await checkAll(t, again, 'بعد الفتح من جديد');
    // ماكو صورة كتاب مرحّل باقية بمجلد نيكسا المؤقت
    final pend = Directory('${again.root.path}$sep${again.pendingDir}');
    if (pend.existsSync()) {
      final left = pend.listSync(recursive: true).whereType<File>().map((f) => f.path.split(sep).last).toList();
      for (final d in again.docs.where((d) => d.status == DocStatus.approved)) {
        expect(left.any((n) => n.startsWith('${d.id}-')), isFalse, reason: 'صورة ${d.number} باقية بالمؤقت: $left');
      }
    }
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
