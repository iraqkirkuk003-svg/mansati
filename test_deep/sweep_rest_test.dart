import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/history/op_log.dart';
import 'package:nexa/core/archive/other/other_analyze.dart';
import 'package:nexa/core/archive/other/other_forms.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/image/duplicates.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/account/profile_screen.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/forms_delete_screen.dart';
import 'package:nexa/features/archive/other/other_forms_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/features/archive/scanner_inbox_screen.dart';
import 'package:nexa/features/archive/zone_editor.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/checker/preview_screen.dart';
import 'package:nexa/features/history/history_screen.dart';
import 'package:nexa/features/ids/scan_editor.dart';
import 'package:nexa/features/ids/scanner_screen.dart';
import 'package:nexa/features/image_tools/cutout_screen.dart';
import 'package:nexa/features/image_tools/duplicates_screen.dart';
import 'package:nexa/features/pdf_tools/signature_pad.dart';
import 'package:nexa/features/persons/persons_screen.dart';
import 'package:nexa/features/transfer/transfer_screen.dart';
import 'package:nexa/features/trash/app_trash_screen.dart';
import 'package:nexa/screens/settings_screen.dart';

import '../test/accounts_test.dart' show FakeAccounts;
import '../test/helpers/crawl.dart';

/// شاشات لا تظهر إلا بعد عمل سابق (نتيجة تدقيق، سجل فيه عمليات، حساب مسجّل، ماسح ضوئي، سنوات قديمة…):
/// كل زر فيها بنفس الزاحف. البيانات وهمية.
void main() {
  Crawler.setUp(files: const {'review_ref.xlsx': 'المرجع.xlsx', 'review_target.xlsx': 'القائمة.xlsx', 'template.docx': 'نموذج.docx', 'photos/cat.jpg': 'قطة.jpg'});
  final sep = Platform.pathSeparator, cat = File('test/fixtures/photos/cat.jpg'), page = File('test/fixtures/photos/صفحة 1.jpg');
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.accountUid = null;
    ArchiveCtx.accountEmail = '';
    NoPicker.pickDir = null;
  });

  void sweep(String name, Widget Function() build, {Future<void> Function()? before, bool account = false, List<String>? pick, int limit = 900, bool laptop = false}) {
    testWidgets(name, timeout: const Timeout(Duration(minutes: 10)), (t) async {
      final c = Crawler(t, laptop ? 'لابتوب' : 'هاتف')..pickOrder = pick;
      await c.start(laptop ? const Size(1366, 768) : const Size(412, 915),
          before: before,
          account: account
              ? (state) async {
                  state.initAccounts(backend: FakeAccounts());
                  await state.accounts!.register('saad@example.com', 'pass12345', name: 'سعد حسن');
                  state.applyAccount();
                }
              : null);
      await c.page(name, build, limit: limit);
      c.report();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
      await c.drain();
    });
  }

  sweep('التدقيق كاملاً', () => const CheckerScreen(), pick: ['المرجع', 'القائمة']);
  sweep('التدقيق كاملاً (لابتوب)', () => const CheckerScreen(), pick: ['المرجع', 'القائمة'], laptop: true);

  TableFile table(String name, List<List<String>> rows) => TableFile(name: name, kind: SourceKind.csv, bytes: Uint8List(0), sheets: [TableSheet(name: name, index: 0, rows: rows)]);
  const head = ['الرقم الإحصائي', 'الاسم', 'المحافظة'];
  sweep('معاينة التصحيح', () {
    final rep = runCheck([
      table('مرجع', [head, ['1001', 'علي حسين', 'بغداد'], ['1002', 'حسن كاظم', 'البصرة'], ['1003', 'زيد عادل', 'النجف'], ['1004', 'كرار سعد', 'كركوك']])
    ], [
      table('ملف', [head, ['1001', 'علي حسن', 'بغداد'], ['1002', 'حسن كاظم', 'ميسان'], ['1003', 'زيد عادل', 'النجف'], ['1004', 'كرار سعد', ''], ['1009', 'غير موجود', 'واسط']])
    ]);
    final ex = <String>{}, fo = <String>{};
    return CheckPreviewScreen(
      report: rep,
      applied: () => {for (final (s, r, d) in selectCorrections(rep, excluded: ex, forced: fo)) cellId(s, r, d)},
      excluded: ex,
      forced: fo,
      onChanged: () {},
      onApply: () async {},
    );
  });

  sweep('السجل بعمليات', () => const HistoryScreen(), before: () async {
    final log = await OpLog.instance();
    for (var i = 1; i <= 4; i++) {
      final f = await Crawler.store.add('ناتج $i.txt', Uint8List.fromList([65, 66, 10]));
      await log.add('عملية $i', [(f.id, f.name)], changes: ['ب$i: قديم ← جديد', 'سطر ثانٍ']);
    }
  });
  sweep('الملف الشخصي بحساب', () => const ProfileScreen(), account: true);
  sweep('الإعدادات بحساب', () => const SettingsScreen(), account: true);

  sweep('تعليم المواضع', () => ZoneEditor(image: page, kind: DocKind.outgoing, preview: (_) async => '٨١٢/٤٥', autoDetect: () async => null));
  sweep('أوراق الماسح', () => ScannerInboxScreen(dir: '${Crawler.tmp.path}${sep}scan', kind: DocKind.incoming, folderName: 'التعاميم', onAdd: (g, _) async => {for (var i = 0; i < g.length; i++) i}, onChangeDir: () async => null, interval: const Duration(milliseconds: 60)),
      before: () async {
    final d = Directory('${Crawler.tmp.path}${sep}scan')..createSync();
    for (var i = 0; i < 4; i++) {
      page.copySync('${d.path}${sep}scan_$i.jpg');
    }
  });
  sweep('الماسح بصفحات', () => ScannerScreen(initialPages: [page.readAsBytesSync(), cat.readAsBytesSync()]));
  sweep('ضبط الإطار', () => ScanEditor(bytes: page.readAsBytesSync(), cropModes: true));
  sweep('التوقيع', () => const SignaturePadScreen());
  sweep('عزل الخلفية', () => CutoutScreen(bytes: cat.readAsBytesSync(), name: 'قطة.jpg'));
  sweep('المكررة بنتائج', () => DuplicatesScreen(files: [for (final f in Directory('${Crawler.tmp.path}${sep}dups').listSync().whereType<File>()) DupFile(f.path, f.lengthSync(), f.lastModifiedSync())]), before: () async {
    final d = Directory('${Crawler.tmp.path}${sep}dups')..createSync();
    for (final n in ['أ', 'ب', 'ج']) {
      cat.copySync('${d.path}$sep$n.jpg');
    }
    page.copySync('${d.path}${sep}ص1.jpg');
    page.copySync('${d.path}${sep}ص2.jpg');
  });
  sweep('إرسال ملف جاهز', () => TransferScreen(initialFiles: [cat]));

  Future<void> archive() async {
    final s = (await ArchiveCtx.open([Directory.systemTemp.createTempSync('rest').path, 'الأرشفة والترحيل'].join(sep))).store;
    final y = s.addYear(2026), a = s.addSection(y.id, 'الإدارة');
    final f = s.addFolder(a.id, 'التعاميم التجريبية', '45/2');
    for (var i = 1; i <= 3; i++) {
      final d = await s.addDoc(f, i.isOdd ? DocKind.outgoing : DocKind.incoming, const [], number: '$i', date: '2026/12/0$i', subject: 'كتاب $i', unit: 'وحدة $i');
      s.approve(d);
    }
    await s.save();
  }

  sweep('إفراغ النماذج لسنة', () => FormsDeleteScreen(ctx: ArchiveCtx.current!, yearId: ArchiveCtx.current!.store.years.first.id), before: archive);
  sweep('المرجع والنماذج', () => ReferenceScreen(ctx: ArchiveCtx.current!), before: archive);
  // «نماذج أخرى»: كل زر في إدخالات جدول واستمارة، وفي مراجعة الخانات والإملاء والسلة
  Future<void> others() async {
    await archive();
    final s = await OtherStore.of(ArchiveCtx.current!.store.root);
    final (f, _) = await s.add(analyzeOther('سجل تجريبي.xlsx', buildXlsx([
      ('سجل', [
        ['سجل المواد', '', '', '', ''],
        ['المخزن: .........', '', '', '', ''],
        ['ت', 'المادة', 'العدد', 'التاريخ', 'الملاحظات'],
        for (var i = 1; i <= 4; i++) ['$i', '', '', '', ''],
      ])
    ])));
    String id(String t) => f.fields.firstWhere((x) => x.title == t).id;
    for (var i = 1; i <= 7; i++) {
      await s.putEntry(f, {id('المادة'): 'مادة $i', id('الملاحظات'): 'ملاحظة $i'});
    }
    await s.deleteEntries(f, [f.live.last]);
  }

  for (final laptop in [false, true]) {
    sweep('نماذج أخرى${laptop ? ' لابتوب' : ''}', () => OtherFormsScreen(ctx: ArchiveCtx.current!), before: others, laptop: laptop);
  }
  sweep('سلة المهملات', () => const AppTrashScreen(), before: () async {
    final s = await FileStore.instance();
    await s.removeAll([for (var i = 0; i < 4; i++) await s.add('محذوف $i.txt', Uint8List.fromList([65 + i]))]);
    await personsToTrash([Person(id: '1', name: 'شخص تجريبي')]);
  });
  sweep('سنوات قديمة ونقل', () => const ArchiveScreen(), limit: 1200, before: () async {
    await archive();
    // مجلد سنوات قديمة يختاره المستخدم
    final src = Directory('${Crawler.tmp.path}${sep}قديم')..createSync(), y15 = Directory('${src.path}${sep}ترحيل 2015')..createSync();
    const h = ['ت', 'الدائرة الصادر منها الكتاب', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'الملاحظات'];
    File('${y15.path}${sep}اضبارة الإجازات ١-١٩-٢.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        h,
        ['١', 'الفوج الأول', '٩', '٢٠١٥/١/٢', 'كتاب قديم', 'صادرة'],
        ['٢', 'مقر اللواء', '٣٠١', '٢٠١٥/٣/٥', 'كتاب وارد قديم', 'واردة'],
      ])
    ]));
    NoPicker.pickDir = src.path;
  });
}
