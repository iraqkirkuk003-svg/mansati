import 'dart:io';
import 'dart:typed_data';

import '../tables/table_source.dart';
import 'archive_excel.dart';
import 'archive_index.dart';
import 'archive_learn.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'folder_refs.dart';

/// استيراد سنين قديمة مشتغلة بالحاسبة (قبل نيكسا): مجلد لكل سنة («ترحيل ٢٠١٦») بيه ملف إكسل
/// لكل اضبارة («اضبارة الاجازات للمراتب ١-١٩-٢.xlsx») وفهرس السنة (وورد).
/// كل اضبارة تنعمل برقمها بقسمها من مرجع الأضابير، وكل صف بالملف يصير كتاب مرحّل (بدون صورة)
/// بنفس الترتيب، وفهرس السنة يصير نموذج فهرس هاي السنة. الملفات الأصلية ما تتغير.

class OldRegisterFile {
  OldRegisterFile(this.file, this.name, this.number);
  final File file;
  final String name, number;
  int rows = 0;
  String? problem;
}

class OldYear {
  OldYear(this.year, this.dir);
  final int year;
  final Directory dir;
  final registers = <OldRegisterFile>[];
  File? index;
  final skipped = <String>[]; // ملفات ما انفهمت (اسمها مو «اضبارة … رقم»)
  int get rows => registers.fold(0, (a, r) => a + r.rows);
}

class ImportYearsReport {
  int years = 0, folders = 0, docs = 0, dupes = 0, indexes = 0;
  final notes = <String>[];
  @override
  String toString() => [
        '$years سنة',
        '$folders اضبارة جديدة',
        '$docs كتاب',
        if (dupes > 0) '$dupes موجود من قبل (ما تكرر)',
        if (indexes > 0) '$indexes فهرس صار نموذج سنته',
        ...notes,
      ].join(' • ');
}

final _yearRe = RegExp(r'(19|20)\d\d');

/// السنة من اسم مجلد («ترحيل ٢٠١٦»، «2016»).
int? yearOfName(String name) {
  final m = _yearRe.firstMatch(westernDigits(name));
  return m == null ? null : int.parse(m[0]!);
}

/// «اضبارة الاجازات للمراتب ١-١٩-٢» ← (الاسم، الرقم «1/19/2» بنفس ترتيب كتابته بالملف).
/// يرجع null إذا الاسم ما بيه رقم اضبارة.
(String, String)? parseRegisterName(String fileName) {
  var t = fileName.replaceAll(RegExp(r'\.(xlsx|xls|docx)$', caseSensitive: false), '').replaceAll(RegExp('[\u200E\u200F\u202A-\u202E]'), '').trim();
  t = t.replaceFirst(RegExp(r'^[^\u0600-\u06FF0-9]+'), ''); // «-اضبارة …»
  final m = RegExp(r'([0-9\u0660-\u0669\u06F0-\u06F9]+(?:\s*[-/_]\s*[0-9\u0660-\u0669\u06F0-\u06F9]+)+)\s*$').firstMatch(t);
  if (m == null) return null;
  final number = westernDigits(m[1]!).replaceAll(RegExp(r'\s'), '').replaceAll(RegExp(r'[-_]'), '/');
  var name = t.substring(0, m.start).trim();
  name = name.replaceFirst(RegExp(r'^اضبار[ةه]?\s*'), '').replaceAll(RegExp(r'[\s\-–]+$'), '').trim();
  if (name.isEmpty) return null;
  return (name.replaceAll(RegExp(r'\s+'), ' '), number);
}

/// يفحص المجلد المختار: إما مجلد سنة وحدة، أو مجلد بيه مجلدات السنين. ما يغيّر شي.
Future<List<OldYear>> scanOldYears(Directory root, ArchiveStore s) async {
  final dirs = <(int, Directory)>[];
  final own = yearOfName(root.uri.pathSegments.where((x) => x.isNotEmpty).last);
  final subs = [
    for (final e in await root.list().toList())
      if (e is Directory) e,
  ];
  for (final d in subs) {
    final y = yearOfName(d.uri.pathSegments.where((x) => x.isNotEmpty).last);
    if (y != null) dirs.add((y, d));
  }
  if (dirs.isEmpty && own != null) dirs.add((own, root));
  dirs.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <OldYear>[];
  for (final (y, d) in dirs) {
    final oy = OldYear(y, d);
    final files = [
      for (final e in await d.list().toList())
        if (e is File) e,
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      final low = name.toLowerCase();
      if (name.startsWith('~\$') || name.startsWith('.')) continue; // ملفات إكسل المؤقتة
      if (!(low.endsWith('.xlsx') || low.endsWith('.xls') || low.endsWith('.docx'))) continue;
      if (arabicKey(name).contains('فهرس')) {
        if (low.endsWith('.docx')) oy.index ??= f;
        continue;
      }
      final p = parseRegisterName(name);
      if (p == null) {
        oy.skipped.add(name);
        continue;
      }
      final r = OldRegisterFile(f, p.$1, p.$2);
      try {
        r.rows = registerRows(name, await f.readAsBytes(), s).length;
      } catch (e) {
        r.problem = '$e';
      }
      oy.registers.add(r);
    }
    out.add(oy);
  }
  return out;
}

class OldRow {
  OldRow(this.number, this.date, this.subject, this.unit, this.kind);
  final String number, date, subject, unit;
  final DocKind kind;
}

/// تاريخ من خلية: نص («٢٠١٦/٣/٥»، «5/3/2016») أو رقم تاريخ إكسل (42435).
String cellDate(String v) {
  final t = westernDigits(v.trim());
  final serial = RegExp(r'^\d{5}(\.\d+)?$').hasMatch(t) ? double.parse(t) : null;
  if (serial != null && serial > 20000 && serial < 80000) {
    final d = DateTime(1899, 12, 30).add(Duration(days: serial.floor()));
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }
  return normalizeDate(t);
}

/// صفوف الكتب بسجل معبّى (بالترتيب). الصادرة/الواردة من عمود الملاحظات/النوع،
/// وإذا ما مكتوبة: الجهة وحدتي = صادرة، غيرها = واردة.
List<OldRow> registerRows(String name, Uint8List bytes, ArchiveStore s) {
  final m = detectTemplate(name, bytes, learned: learnedHeaders(s));
  if (m == null) throw StateError('ما لكينا جدول بعناوين');
  final t = loadTableFile(name, bytes);
  final sh = t.sheets.firstWhere((x) => x.index == m.sheet, orElse: () => t.sheets.first);
  String cell(List<String> row, String f) {
    final c = m.cols[f];
    return c == null || c < 0 || c >= row.length ? '' : row[c].trim();
  }

  final own = {for (final n in s.ownNames) arabicKey(n)};
  final out = <OldRow>[];
  for (var i = m.headerRow + 1; i < sh.rows.length; i++) {
    final row = sh.rows[i];
    final number = plainNumber(cell(row, 'number')), subject = cell(row, 'subject').replaceAll(RegExp(r'\s+'), ' ');
    final unit = cell(row, 'unit').replaceAll(RegExp(r'\s+'), ' '), date = cellDate(cell(row, 'date'));
    if (number.isEmpty && subject.isEmpty && unit.isEmpty) continue;
    final k = arabicKey(cell(row, 'kind'));
    final kind = k.contains('صادر')
        ? DocKind.outgoing
        : k.contains('وارد')
            ? DocKind.incoming
            : own.contains(arabicKey(unit))
                ? DocKind.outgoing
                : DocKind.incoming;
    out.add(OldRow(number, date, subject, unit, kind));
  }
  return out;
}

/// قسم الاضبارة من مرجع الأضابير برقمها (والاسم من المرجع)؛ null = مو بالمرجع.
(String section, String name)? refFor(ArchiveStore s, String number) {
  for (final e in folderRefsOf(s).entries) {
    for (final r in e.value) {
      if (numberKey(r.number) == numberKey(number)) return (e.key, r.name);
    }
  }
  return null;
}

/// يضيف السنين المفحوصة للأرشيف. [otherSection]: قسم الأضابير الي مو بالمرجع.
/// يرجع الأضابير الي تغيّرت (حتى تنكتب سجلاتها) بالتقرير.
Future<(ImportYearsReport, Set<ArchiveFolder>)> importOldYears(ArchiveStore s, List<OldYear> plan, {String otherSection = 'أضابير أخرى'}) async {
  final rep = ImportYearsReport();
  final touched = <ArchiveFolder>{};
  for (final oy in plan) {
    if (oy.registers.isEmpty && oy.index == null) continue;
    rep.years++;
    final y = s.years.where((x) => x.year == oy.year).firstOrNull ?? s.addYear(oy.year);
    // أول شي: التعلم من السجلات (ربط الأعمدة، الجهات للمرجع، اسم وحدتي)
    for (final r in oy.registers) {
      if (r.problem != null) continue;
      try {
        learnFromFilledRegister(s, r.file.uri.pathSegments.last, await r.file.readAsBytes());
      } catch (_) {}
    }
    for (final r in oy.registers) {
      if (r.problem != null) {
        rep.notes.add('${r.file.uri.pathSegments.last}: ما انقرا');
        continue;
      }
      var f = s.foldersOfYear(y.id).where((x) => numberKey(x.number) == numberKey(r.number)).firstOrNull;
      if (f == null) {
        final ref = refFor(s, r.number);
        final secName = ref?.$1 ?? otherSection;
        final sec = s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(secName)).firstOrNull ?? s.addSection(y.id, secName);
        f = s.addFolder(sec.id, ref?.$2 ?? r.name, r.number);
        rep.folders++;
      }
      touched.add(f);
      final rows = registerRows(r.file.uri.pathSegments.last, await r.file.readAsBytes(), s);
      final have = {
        for (final d in s.docs.where((d) => d.folderId == f!.id && !d.isDeleted)) '${numberKey(d.number)}|${d.date}|${arabicKey(d.subject)}',
      };
      for (final row in rows) {
        final key = '${numberKey(row.number)}|${row.date}|${arabicKey(row.subject)}';
        if (!have.add(key)) {
          rep.dupes++;
          continue;
        }
        final d = await s.addDoc(f, row.kind, const [], number: row.number, date: row.date, subject: row.subject, unit: row.unit);
        s.approve(d);
        rep.docs++;
      }
    }
    // فهرس السنة: أضابيره الناقصة تنضاف، ويصير نموذج فهرس هاي السنة
    final idx = oy.index;
    if (idx != null) {
      try {
        final bytes = await idx.readAsBytes();
        final lr = learnFromFilledIndex(s, bytes, section: otherSection, year: oy.year);
        rep.folders += lr.newFolders;
        await attachIndexTemplate(s, 'y${oy.year}', idx.uri.pathSegments.last, bytes);
        rep.indexes++;
      } catch (_) {
        rep.notes.add('فهرس ${oy.year}: ما انقرا');
      }
    }
  }
  await s.ensureFolders();
  return (rep, touched);
}
