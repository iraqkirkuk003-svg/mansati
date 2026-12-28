import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/tables/table_source.dart';

/// شكل مجلدات الأرشيف بالضبط (طلب عباس 28 ديسمبر 2026)، بعد كل عملية (تغيير اسم قسم/اضبارة،
/// نقل كتاب بين أضابير وأقسام، تغيير نوعه وصنفه، حذف):
/// السنة ← الأقسام بس؛ القسم ← سجل أرقام الصادرة + الواردة + فهرس أضابيره + أضابيره؛
/// الاضبارة ← نموذج الترحيل + الواجهة (وورد) + مجلدات الكتب المصورة. ولا كتاب بغير مكانه. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('layout'));

  var n = 0;
  File pic(List<int> b) => File('${tmp.path}${sep}p${n++}.jpg')..writeAsBytesSync(b);
  String name(FileSystemEntity e) => e.path.split(sep).last;

  String docxText(File f) {
    final x = ZipDecoder().decodeBytes(f.readAsBytesSync()).findFile('word/document.xml')!;
    return RegExp(r'<w:t(?: [^>]*)?>([^<]*)</w:t>').allMatches(utf8.decode(x.content as List<int>)).map((m) => m[1]!).join(' ');
  }

  List<String> xlsxRows(File f) => [
        for (final sh in loadTableFile('r.xlsx', f.readAsBytesSync()).sheets)
          for (final r in sh.rows) westernDigits(plainNumber(r.join(' | '))),
      ];

  Future<void> writeAll(ArchiveStore s) async {
    await s.save();
    for (final f in s.folders) {
      await writeRegisters(s, f);
    }
    for (final sec in s.sections) {
      await writeSectionBooks(s, sec);
    }
    for (final y in s.years) {
      await writeIndex(s, y);
    }
  }

  Future<void> check(ArchiveStore s, String step) async {
    final root = s.root.path;
    for (final e in s.root.listSync()) {
      final nm = name(e);
      expect(nm == '.nexa_archive' || nm == 'نماذج' || s.years.any((y) => '${y.year}' == nm), isTrue, reason: '$step: «$nm» بمجلد الأرشيف');
    }
    for (final y in s.years) {
      final yd = Directory('$root$sep${y.year}');
      expect({for (final e in yd.listSync()) name(e)}, {for (final sec in s.sectionsOf(y.id)) safeName(sec.name)}, reason: '$step: مجلد ${y.year} = أقسامه بس');
      expect(yd.listSync().whereType<File>(), isEmpty, reason: '$step: ماكو ملفات بمجلد السنة');
      for (final sec in s.sectionsOf(y.id)) {
        final sd = Directory('${yd.path}$sep${safeName(sec.name)}');
        final mineF = s.folders.where((f) => f.sectionId == sec.id).toList();
        expect({for (final e in sd.listSync().whereType<File>()) name(e)},
            {for (final k in DocKind.values) name(File(sectionBookPath(s, sec, k))), name(File(sectionIndexPath(y, sec)))}, reason: '$step: ملفات قسم ${sec.name}');
        expect({for (final e in sd.listSync().whereType<Directory>()) name(e)}, {for (final f in mineF) name(Directory(s.folderPath(f)))}, reason: '$step: أضابير ${sec.name}');
        // فهرس القسم: أضابيره بس
        final idx = docxText(File('$root$sep${sectionIndexPath(y, sec)}'));
        for (final f in s.foldersOfYear(y.id)) {
          expect(idx.contains(f.name), f.sectionId == sec.id, reason: '$step: فهرس ${sec.name} و«${f.name}»');
        }
        // سجل أرقام الكتب: كتب القسم من نوعه بس
        for (final k in DocKind.values) {
          final rows = xlsxRows(File('$root$sep${sectionBookPath(s, sec, k)}'));
          for (final d in s.docs.where((d) => !d.isDeleted && d.status == DocStatus.approved)) {
            final hit = rows.where((r) => r.contains(d.subject)).length;
            expect(hit, s.sectionOf(s.folderOf(d)).id == sec.id && d.kind == k ? 1 : 0, reason: '$step: سجل ${k.label} ${sec.name} و«${d.subject}»');
          }
        }
        for (final f in mineF) {
          final fd = Directory('$root$sep${s.folderPath(f)}');
          final files = {for (final e in fd.listSync().whereType<File>()) name(e)};
          expect(files, {name(File(registerPath(s, f))), coverName(f)}, reason: '$step: ملفات اضبارة ${f.name}');
          expect({for (final e in fd.listSync().whereType<Directory>()) name(e)}, s.photoDirsOf(f).map((z) => name(Directory(z))).toSet(), reason: '$step: مجلدات صور ${f.name}');
          final cover = docxText(File('$root$sep${coverPath(s, f)}'));
          expect(cover, contains(plainNumber(f.number)), reason: '$step: واجهة ${f.name} برقمها');
          final reg = xlsxRows(File('$root$sep${registerPath(s, f)}'));
          for (final d in s.docs.where((d) => !d.isDeleted && d.status == DocStatus.approved)) {
            expect(reg.where((r) => r.contains(d.subject)).length, s.folderOf(d).id == f.id ? 1 : 0, reason: '$step: سجل ${f.name} و«${d.subject}»');
          }
          // كل صورة بمجلد نوعها وصنفها باضبارتها، وماكو صورة زايدة
          final want = <String>{};
          for (final d in s.approvedOf(f)) {
            for (final p in d.pages) {
              expect(ArchiveStore.photoSlot(p)?.$1, s.photosDirOf(d), reason: '$step: صورة ${d.subject}');
              want.add(p);
            }
          }
          final have = <String>{
            for (final z in s.photoDirsOf(f))
              for (final e in Directory('$root$sep$z').listSync(recursive: true).whereType<File>()) e.path.substring(root.length + 1),
          };
          expect(have, want, reason: '$step: صور ${f.name}');
        }
      }
    }
  }

  test('شكل المجلدات بالضبط بعد كل عملية: ولا تداخل بين الأقسام والأضابير والصادرة والواردة', () async {
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}root'));
    s.ownUnit = 'الفوج التجريبي الثاني لواء التجربة الأول قيادة فرقة التجربة';
    await attachCoverTemplate(s, 'واجهة.docx', File('assets/templates/cover.docx').readAsBytesSync());
    final y = s.addYear(2026);
    final adm = s.addSection(y.id, 'الإدارة'), acc = s.addSection(y.id, 'الحسابات'), empty = s.addSection(y.id, 'قسم فارغ');
    final officers = s.addFolder(adm.id, 'نقل الضباط', '1/2/1');
    final ranks = s.addFolder(adm.id, 'نقل المراتب', '1/2/2');
    final pay = s.addFolder(acc.id, 'الرواتب', '3/1');
    Future<ArchiveDoc> doc(ArchiveFolder f, DocKind k, String num, String subj, {int att = 0}) async {
      final d = await s.addDoc(f, k, [pic([num.length, 1]), for (var i = 0; i < att; i++) pic([i, 9])],
          number: num, date: '2026/12/01', subject: subj, unit: k == DocKind.incoming ? 'جهة واردة' : '');
      s.approve(d);
      return d;
    }

    final o1 = await doc(officers, DocKind.outgoing, '812', 'كتابنا صادر ضباط', att: 2);
    final i1 = await doc(officers, DocKind.incoming, '812', 'كتابنا وارد ضباط بنفس الرقم');
    final i2 = await doc(ranks, DocKind.incoming, '40', 'كتابنا وارد مراتب', att: 1);
    final o2 = await doc(pay, DocKind.outgoing, '7', 'كتابنا صادر رواتب');
    await writeAll(s);
    await check(s, 'البداية');
    expect(o1.pages.first, contains('كتب مصورة صادرة صنف ج'));
    expect(i1.pages.first, contains('كتب مصورة واردة صنف ج'));

    // تغيير اسم القسم: مجلده وسجلاته وفهرسه بالاسم الجديد، والقديم ما يبقى
    await s.renameSection(acc, 'المالية');
    await writeAll(s);
    await check(s, 'اسم القسم');
    // نقل كتاب لاضبارة بقسم ثاني، وتغيير نوع وصنف
    await s.updateDoc(i2, folder: pay);
    await s.updateDoc(o2, kind: DocKind.incoming, unit: 'جهة واردة');
    s.setGrade(i1, 'ب');
    await writeAll(s);
    await check(s, 'نقل ونوع وصنف');
    expect(i2.pages.every((p) => p.contains('المالية')), isTrue);
    // تغيير اسم ورقم الاضبارة
    await s.renameFolder(officers, 'نقل وتعيين الضباط', '1/2/5');
    await writeAll(s);
    await check(s, 'اسم الاضبارة');
    // حذف كتاب (للسلة): يطلع من المجلدات والسجلات
    s.trash(o1);
    await writeAll(s);
    await check(s, 'حذف');
    // فتح من جديد: نفس الشكل، والصور سليمة
    final again = await ArchiveStore.open(s.root);
    await check(again, 'إعادة الفتح');
    for (final d in again.docs.where((d) => !d.isDeleted)) {
      for (final p in d.pages) {
        expect(await again.pageBytes(p), isNotNull);
      }
    }
    expect(empty.name, 'قسم فارغ');
  });
}
