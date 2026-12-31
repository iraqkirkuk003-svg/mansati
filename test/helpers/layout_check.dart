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

/// فحص شكل مجلدات الأرشيف بالضبط (طلب عباس 28 ديسمبر 2026)، مشترك بين اختبارات الأرشفة:
/// السنة ← الأقسام بس؛ القسم ← سجل أرقام الصادرة + الواردة + فهرس أضابيره + أضابيره؛
/// الاضبارة ← نموذج الترحيل + الواجهة (وورد) + مجلدات الكتب المصورة. ولا كتاب بغير مكانه.
final _sep = Platform.pathSeparator;
String _name(FileSystemEntity e) => e.path.split(_sep).last;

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

Future<void> checkLayout(ArchiveStore s, String step) async {
    final root = s.root.path;
    for (final e in s.root.listSync()) {
      final nm = _name(e);
      expect(nm == '.nexa_archive' || nm == 'نماذج' || s.years.any((y) => '${y.year}' == nm), isTrue, reason: '$step: «$nm» بمجلد الأرشيف');
    }
    for (final y in s.years) {
      final yd = Directory('$root$_sep${y.year}');
      expect({for (final e in yd.listSync()) _name(e)}, {for (final sec in s.sectionsOf(y.id)) safeName(sec.name)}, reason: '$step: مجلد ${y.year} = أقسامه بس');
      expect(yd.listSync().whereType<File>(), isEmpty, reason: '$step: ماكو ملفات بمجلد السنة');
      for (final sec in s.sectionsOf(y.id)) {
        final sd = Directory('${yd.path}$_sep${safeName(sec.name)}');
        final mineF = s.folders.where((f) => f.sectionId == sec.id).toList();
        expect({for (final e in sd.listSync().whereType<File>()) _name(e)},
            {for (final k in DocKind.values) _name(File(sectionBookPath(s, sec, k))), _name(File(sectionIndexPath(y, sec)))}, reason: '$step: ملفات قسم ${sec.name}');
        expect({for (final e in sd.listSync().whereType<Directory>()) _name(e)}, {for (final f in mineF) _name(Directory(s.folderPath(f)))}, reason: '$step: أضابير ${sec.name}');
        // فهرس القسم: أضابيره بس
        final idx = docxText(File('$root$_sep${sectionIndexPath(y, sec)}'));
        for (final f in s.foldersOfYear(y.id)) {
          expect(idx.contains(f.name), f.sectionId == sec.id, reason: '$step: فهرس ${sec.name} و«${f.name}»');
        }
        // سجل أرقام الكتب: كتب القسم من نوعه بس
        for (final k in DocKind.values) {
          final rows = xlsxRows(File('$root$_sep${sectionBookPath(s, sec, k)}'));
          for (final d in s.docs.where((d) => !d.isDeleted && d.status == DocStatus.approved)) {
            final hit = rows.where((r) => r.contains(d.subject)).length;
            expect(hit, s.sectionOf(s.folderOf(d)).id == sec.id && d.kind == k ? 1 : 0, reason: '$step: سجل ${k.label} ${sec.name} و«${d.subject}»');
          }
        }
        for (final f in mineF) {
          final fd = Directory('$root$_sep${s.folderPath(f)}');
          final files = {for (final e in fd.listSync().whereType<File>()) _name(e)};
          // نموذج الترحيل (واحد، أو لكل صنف إله نموذج خاص) + الواجهة إذا إلها نموذج
          final prefix = _name(File(registerPath(s, f))).replaceAll(RegExp(r'\.(xlsx|docx)$'), '');
          final regs = {for (final n in files) if (n.startsWith('اضبارة ')) n};
          expect(regs, isNotEmpty, reason: '$step: نموذج ترحيل ${f.name}');
          expect(regs.every((n) => n.startsWith(prefix)), isTrue, reason: '$step: سجلات ${f.name}: $regs');
          expect(files.difference(regs), {if (coverTemplate(s) != null) coverName(f)}, reason: '$step: ملفات اضبارة ${f.name}');
          expect({for (final e in fd.listSync().whereType<Directory>()) _name(e)}, s.photoDirsOf(f).map((z) => _name(Directory(z))).toSet(), reason: '$step: مجلدات صور ${f.name}');
          if (coverTemplate(s) != null) {
            final cover = docxText(File('$root$_sep${coverPath(s, f)}'));
            expect(cover, contains(rtlNumber(plainNumber(f.number))), reason: '$step: واجهة ${f.name} برقمها');
            final nC = s.approvedOf(f).where((d) => (d.grade.isEmpty ? 'ج' : d.grade) == 'ج').length;
            if (nC > 0) expect(cover, contains('($nC)'), reason: '$step: واجهة ${f.name}: عدد صنف ج');
            expect(cover, contains(' ${s.approvedOf(f).length}'), reason: '$step: واجهة ${f.name}: عدد الوثائق');
          }
          final reg = [for (final n in regs) if (n.endsWith('.xlsx')) ...xlsxRows(File('${fd.path}$_sep$n'))];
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
              for (final e in Directory('$root$_sep$z').listSync(recursive: true).whereType<File>()) e.path.substring(root.length + 1),
          };
          expect(have, want, reason: '$step: صور ${f.name}');
        }
      }
    }
  }

