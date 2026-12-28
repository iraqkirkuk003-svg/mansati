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
  OldRegisterFile(this.file, this.name, this.number, [this.section]);
  final File file;
  final String name, number;
  /// القسم من مجلده داخل مجلد السنة («ترحيل ٢٠١٦/الادارة/…»)؛ null = الملف بمجلد السنة نفسه.
  final String? section;
  int rows = 0;
  String? problem;
}

class OldYear {
  OldYear(this.year, this.dir);
  final int year;
  final Directory dir;
  final registers = <OldRegisterFile>[];
  File? index;
  String? legacyIndex; // فهرس وورد قديم (.doc): لازم ينحفظ .docx
  final skipped = <String>[]; // ملفات ما انفهمت (اسمها مو «اضبارة … رقم»)
  final units = <String, int>{}; // الجهات المكتوبة بالسجلات ← عدد الكتب
  int otherYearRows = 0; // كتب تاريخها سنة ثانية (مثل سجل منسوخ من السنة الي قبلها)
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

/// يشيل علامات الاتجاه المخفية (الويندوز يحطها بأسماء المجلدات والملفات العربية).
String cleanName(String n) => n.replaceAll(RegExp('[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// «اضبارة الاجازات للمراتب ١-١٩-٢» ← (الاسم، الرقم «1/19/2» بنفس ترتيب كتابته بالملف).
/// يقبل أشكال الكتابة اليدوية: «1-12-2-»، «1-26- -2»، «1 - 27 - 2»، «1-15  -1»، «للمراتب1-29-2 -»،
/// «… 1-27-2 (2)» (نسخة)، «اضبارةالاجازات». يرجع null إذا الاسم ما بيه رقم اضبارة.
(String, String)? parseRegisterName(String fileName) {
  var t = cleanName(fileName.replaceAll(RegExp(r'\.(xlsx|xls|docx|doc)$', caseSensitive: false), ''));
  t = t.replaceFirst(RegExp(r'^[^\u0600-\u06FF0-9]+'), ''); // «-اضبارة …»
  t = t.replaceFirst(RegExp(r'\s*\([0-9\u0660-\u0669]+\)\s*$'), ''); // «(2)» نسخة ثانية من الملف
  t = t.replaceFirst(RegExp(r'[\s\-–_/]+$'), ''); // شرطة زايدة بالأخير
  const dg = r'[0-9\u0660-\u0669\u06F0-\u06F9]+';
  final m = RegExp('($dg(?:[\\s\\-–_/]*[\\-–_/][\\s\\-–_/]*$dg)+)\$').firstMatch(t);
  if (m == null) return null;
  final number = westernDigits(m[1]!).replaceAll(RegExp(r'\s'), '').replaceAll(RegExp(r'[\-–_/]+'), '/');
  var name = t.substring(0, m.start).trim();
  name = name.replaceFirst(RegExp(r'^اضبار[ةه]?\s*'), '').replaceAll(RegExp(r'[\s\-–_]+$'), '').trim();
  if (name.isEmpty) return null;
  return (name.replaceAll(RegExp(r'\s+'), ' '), number);
}

/// يفحص المجلد المختار: إما مجلد سنة وحدة، أو مجلد بيه مجلدات السنين. ما يغيّر شي.
/// داخل مجلد السنة: الملفات نفسها، وكل مجلد قسم («الادارة») ملفاته لقسمه.
Future<List<OldYear>> scanOldYears(Directory root, ArchiveStore s) async {
  final dirs = <(int, Directory)>[];
  final own = yearOfName(cleanName(root.uri.pathSegments.where((x) => x.isNotEmpty).last));
  final subs = [
    for (final e in await root.list().toList())
      if (e is Directory) e,
  ];
  for (final d in subs) {
    final y = yearOfName(cleanName(d.uri.pathSegments.where((x) => x.isNotEmpty).last));
    if (y != null) dirs.add((y, d));
  }
  if (dirs.isEmpty && own != null) dirs.add((own, root));
  dirs.sort((a, b) => a.$1.compareTo(b.$1));
  final out = <OldYear>[];
  for (final (y, d) in dirs) {
    final oy = OldYear(y, d);
    final files = <(File, String?)>[];
    for (final e in await d.list().toList()) {
      if (e is File) {
        files.add((e, null));
      } else if (e is Directory) {
        // مجلد قسم داخل السنة (مو مجلد سنة ثانية)
        final sec = cleanName(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
        if (sec.isEmpty || sec.startsWith('.') || yearOfName(sec) != null) continue;
        for (final x in await e.list().toList()) {
          if (x is File) files.add((x, sec));
        }
      }
    }
    files.sort((a, b) => a.$1.path.compareTo(b.$1.path));
    for (final (f, sec) in files) {
      final name = cleanName(f.uri.pathSegments.last);
      final low = name.toLowerCase();
      if (name.startsWith('~\$') || name.startsWith('.')) continue; // ملفات إكسل المؤقتة
      if (!(low.endsWith('.xlsx') || low.endsWith('.xls') || low.endsWith('.docx') || low.endsWith('.doc'))) continue;
      if (low.endsWith('.doc')) {
        // وورد قديم: نيكسا يقرا .docx بس (بالوورد: حفظ باسم ← Word Document)
        if (arabicKey(name).contains('فهرس')) {
          oy.legacyIndex ??= name;
        } else {
          final p = parseRegisterName(name);
          if (p == null) {
            oy.skipped.add(name);
          } else {
            oy.registers.add(OldRegisterFile(f, p.$1, p.$2, sec)..problem = 'وورد قديم (.doc): احفظه .docx');
          }
        }
        continue;
      }
      if (arabicKey(name).contains('فهرس')) {
        if (low.endsWith('.docx')) oy.index ??= f;
        continue;
      }
      final p = parseRegisterName(name);
      if (p == null) {
        oy.skipped.add(name);
        continue;
      }
      final r = OldRegisterFile(f, p.$1, p.$2, sec);
      try {
        final rows = registerRows(name, await f.readAsBytes(), s);
        r.rows = rows.length;
        oy.otherYearRows += rows.where((x) => _otherYear(x.date, y)).length;
        for (final x in rows) {
          if (x.unit.isNotEmpty) oy.units[x.unit] = (oy.units[x.unit] ?? 0) + 1;
        }
      } catch (e) {
        r.problem = '$e';
      }
      oy.registers.add(r);
    }
    out.add(oy);
  }
  return out;
}

/// تاريخ الكتاب بسنة غير سنة مجلده (التاريخ الفارغ أو الغير مفهوم ما يُحسب).
bool _otherYear(String date, int year) {
  final m = RegExp(r'^(\d{4})/').firstMatch(westernDigits(date));
  return m != null && int.parse(m[1]!) != year;
}

/// ترتيب أرقام الأضابير (1/2/1 قبل 1/12/1 قبل 1/47).
int compareFolderNumbers(String a, String b) {
  List<int> p(String x) => [for (final t in numberKey(x).split('/')) int.tryParse(t) ?? 0];
  final x = p(a), y = p(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return x.length.compareTo(y.length);
}

/// الجهات المكتوبة بكل السنين المفحوصة (الأكثر أول).
List<MapEntry<String, int>> unitsOf(List<OldYear> plan) {
  final all = <String, int>{};
  for (final y in plan) {
    for (final e in y.units.entries) {
      all[e.key] = (all[e.key] ?? 0) + e.value;
    }
  }
  return all.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
}

/// أي جهات هي وحدتي (مقترح): الي تطابق اسم وحدتي ورموزها بالمرجع؛ وإذا ماكو وحدة بالمرجع، الأكثر تكرار
/// وكل الي تبدي بنفس أول ٣ كلمات منها (نفس الوحدة مكتوبة بأكثر من شكل).
Set<String> suggestOwn(ArchiveStore s, List<MapEntry<String, int>> units) {
  String head(String u) => arabicKey(u).split(' ').where((w) => w.isNotEmpty).take(3).join(' ');
  final own = {for (final n in s.ownNames) arabicKey(n)};
  final ownHeads = {for (final n in s.ownNames) head(n)};
  final out = <String>{
    for (final e in units)
      if (own.contains(arabicKey(e.key)) || (ownHeads.contains(head(e.key)) && head(e.key).split(' ').length >= 3)) e.key,
  };
  // ما طابق اسم وحدتي الحالي (مثل السنين القديمة باسم وحدة ذاك الوقت): الأكثر تكرار وأشكاله
  if (out.isEmpty && units.isNotEmpty) {
    final h = head(units.first.key);
    out.addAll([
      for (final e in units)
        if (head(e.key) == h) e.key,
    ]);
  }
  return out;
}

class OldRow {
  OldRow(this.number, this.date, this.subject, this.unit, this.kind, [this.series = '']);
  final String number, date, subject, unit;
  /// نوع الصادر من الملاحظات (سري، سري للغاية، سري وشخصي، رسالة)؛ فارغ = عادي.
  final String series;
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
/// [fallback]: نوع الكتاب إذا ما مكتوب بالملاحظات (مثلاً كل السجلات القديمة صادرة)؛ null = من اسم الجهة.
/// نوع الصادر المكتوب بالملاحظات.
String seriesOfNote(String note) {
  final t = arabicKey(note);
  if (t.isEmpty) return '';
  if (t.contains(arabicKey('سري وشخصي')) || t.contains(arabicKey('سري و شخصي'))) return 'سري وشخصي';
  if (t.contains(arabicKey('سري للغايه'))) return 'سري للغاية';
  if (t.contains(arabicKey('سري'))) return 'سري';
  if (t.contains(arabicKey('رساله'))) return 'رسالة';
  return '';
}

List<OldRow> registerRows(String name, Uint8List bytes, ArchiveStore s, {Set<String>? own, DocKind? fallback}) {
  final m = detectTemplate(name, bytes, learned: learnedHeaders(s));
  if (m == null) throw StateError('ما لكينا جدول بعناوين');
  final t = loadTableFile(name, bytes);
  final sh = t.sheets.firstWhere((x) => x.index == m.sheet, orElse: () => t.sheets.first);
  String cell(List<String> row, String f) {
    final c = m.cols[f];
    return c == null || c < 0 || c >= row.length ? '' : row[c].trim();
  }

  final mine = own ?? {for (final n in s.ownNames) arabicKey(n)};
  final out = <OldRow>[];
  for (var i = m.headerRow + 1; i < sh.rows.length; i++) {
    final row = sh.rows[i];
    final number = plainNumber(cell(row, 'number')), subject = cell(row, 'subject').replaceAll(RegExp(r'\s+'), ' ');
    final unit = cell(row, 'unit').replaceAll(RegExp(r'\s+'), ' '), date = cellDate(cell(row, 'date'));
    // صف كتاب: بيه رقم أو تاريخ، وموضوع أو جهة (أسطر التواقيع والمجموع مو كتب)
    if ((number.isEmpty && date.isEmpty) || (subject.isEmpty && unit.isEmpty)) continue;
    final k = arabicKey(cell(row, 'kind'));
    final kind = k.contains('صادر')
        ? DocKind.outgoing
        : k.contains('وارد')
            ? DocKind.incoming
            : fallback ??
                (mine.contains(arabicKey(unit))
                    ? DocKind.outgoing
                    : DocKind.incoming);
    out.add(OldRow(number, date, subject, unit, kind, kind == DocKind.outgoing ? seriesOfNote(cell(row, 'kind')) : ''));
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
/// [ownUnits]: الجهات الي هي وحدتي (كتبها = صادرة، وتتعلّم كأشكال لاسم وحدتي)؛ null = المقترح.
/// [kind]: نوع الكتب الي ما مكتوب نوعها بالملاحظات (null = من اسم الجهة: وحدتي صادرة، غيرها واردة).
/// اسم الجهة ينحفظ بكل كتاب مثل ما مكتوب بالسجل.
/// [onlyOwnYear]: الكتاب الي تاريخه سنة ثانية ما ينضاف (سجل منسوخ من سنة قبلها).
/// [firstFolderOnly]: نفس الكتاب (رقم، تاريخ، موضوع، جهة) مكرر بأكثر من اضبارة بنفس السنة ينضاف بأول اضبارة بس
/// (بترتيب أرقام الأضابير).
Future<(ImportYearsReport, Set<ArchiveFolder>)> importOldYears(ArchiveStore s, List<OldYear> plan,
    {String otherSection = 'أضابير أخرى', Set<String>? ownUnits, DocKind? kind, bool onlyOwnYear = false, bool firstFolderOnly = false}) async {
  final rep = ImportYearsReport();
  final touched = <ArchiveFolder>{};
  final imported = <ArchiveDoc>[];
  final units = unitsOf(plan);
  final mineNames = kind != null ? <String>{} : (ownUnits ?? suggestOwn(s, units));
  // التعلم (بس إذا النوع من اسم الجهة): وحدتي (إذا ماكو) = الأكثر من المختارة، والأشكال الثانية رموز إلها؛
  // والجهات الثانية للمرجع
  // وحدتي إذا ماكو اسم بعد؛ وإذا اسم وحدتي الحالي ما بينها (اسم ذاك الوقت) ما يتغيّر ولا تصير رموز إله:
  // كل سنة إلها اسمها (تحت)
  final mineIsCurrent = mineNames.any((n) => s.ownNames.any((o) => arabicKey(o) == arabicKey(n)));
  if (kind == null && mineNames.isNotEmpty) {
    if (s.ownUnit.trim().isEmpty) s.ownUnit = units.firstWhere((e) => mineNames.contains(e.key)).key;
    if (mineIsCurrent || mineNames.any((n) => arabicKey(n) == arabicKey(s.ownUnit))) {
      for (final n in mineNames) {
        if (arabicKey(n) != arabicKey(s.ownUnit)) s.learnOwnCode(n);
      }
    }
  }
  for (final e in kind != null ? const <MapEntry<String, int>>[] : units) {
    if (mineNames.contains(e.key)) continue;
    if (s.matchUnit(e.key).exact == null && !s.units.any((u) => arabicKey(u.name) == arabicKey(e.key))) s.addUnit(e.key);
  }
  final own = {for (final n in [...s.ownNames, ...mineNames]) arabicKey(n)};
  for (final oy in plan) {
    if (oy.registers.isEmpty && oy.index == null) continue;
    rep.years++;
    final y = s.years.where((x) => x.year == oy.year).firstOrNull ?? s.addYear(oy.year);
    // اسم وحدتي لهالسنة = الاسم المكتوب بسجلاتها (الأكثر من وحدتي)، ثابت والصادر الجديد بهالسنة يمشي عليه.
    // كلها صادرة: الأكثر من كل الجهات؛ حسب الدائرة: الأكثر من المأشّرة وحدتي (إذا مو اسمي الحالي)
    final mineHere = {
      for (final e in oy.units.entries)
        if (kind == DocKind.outgoing || (kind == null && !mineIsCurrent && mineNames.contains(e.key))) e.key: e.value,
    };
    if (mineHere.isNotEmpty && !s.yearUnits.containsKey('${oy.year}')) {
      final top = (mineHere.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
      s.extra['yearUnits'] = {...((s.extra['yearUnits'] as Map?) ?? const {}), '${oy.year}': top};
      rep.notes.add('اسم الوحدة لسنة ${oy.year}: $top');
    }
    final seenInYear = <String>{};
    var otherYear = 0, inOtherFolder = 0;
    final regs = [...oy.registers];
    if (firstFolderOnly) regs.sort((a, b) => compareFolderNumbers(a.number, b.number));
    for (final r in regs) {
      if (r.problem != null) {
        rep.notes.add('${r.file.uri.pathSegments.last}: ${r.problem!.startsWith('وورد قديم') ? r.problem : 'ما انقرا'}');
        continue;
      }
      ArchiveFolder? f;
      if (r.section != null) {
        // القسم من مجلده: الاضبارة برقمها بهذا القسم بس (الأقسام الثانية لكل وحدة أضابيرها)
        final sec = s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(r.section!)).firstOrNull ?? s.addSection(y.id, r.section!);
        f = s.folders.where((x) => x.sectionId == sec.id && numberKey(x.number) == numberKey(r.number)).firstOrNull;
        if (f == null) {
          final ref = refFor(s, r.number);
          f = s.addFolder(sec.id, ref != null && arabicKey(ref.$1) == arabicKey(sec.name) ? ref.$2 : r.name, r.number);
          rep.folders++;
        }
      } else {
        f = s.foldersOfYear(y.id).where((x) => numberKey(x.number) == numberKey(r.number)).firstOrNull;
        if (f == null) {
          final ref = refFor(s, r.number);
          final secName = ref?.$1 ?? otherSection;
          final sec = s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(secName)).firstOrNull ?? s.addSection(y.id, secName);
          f = s.addFolder(sec.id, ref?.$2 ?? r.name, r.number);
          rep.folders++;
        }
      }
      touched.add(f);
      final bytes = await r.file.readAsBytes();
      final rows = registerRows(r.file.uri.pathSegments.last, bytes, s, own: own, fallback: kind);
      // ربط الأعمدة يتعلّم (النماذج الجاية بنفس العناوين تنفهم مباشرة)
      final m = detectTemplate(r.file.uri.pathSegments.last, bytes, learned: learnedHeaders(s));
      if (m != null) learnHeaders(s, templateHeaders(r.file.uri.pathSegments.last, bytes, m), m);
      final have = {
        for (final d in s.docs.where((d) => d.folderId == f!.id && !d.isDeleted)) '${numberKey(d.number)}|${d.date}|${arabicKey(d.subject)}',
      };
      for (final row in rows) {
        final key = '${numberKey(row.number)}|${row.date}|${arabicKey(row.subject)}';
        if (onlyOwnYear && _otherYear(row.date, oy.year)) {
          otherYear++;
          continue;
        }
        // قبل فحص الموجود: بالإعادة الكتاب الي انضاف بأول اضبارة يبقى محسوب إلها، فما ينضاف بالثانية
        if (firstFolderOnly && !seenInYear.add('$key|${arabicKey(row.unit)}|${row.kind.name}')) {
          inOtherFolder++;
          continue;
        }
        if (!have.add(key)) {
          rep.dupes++;
          continue;
        }
        final d = await s.addDoc(f, row.kind, const [], number: row.number, date: row.date, subject: row.subject, unit: row.unit);
        if (row.series.isNotEmpty) d.series = row.series;
        s.approve(d);
        imported.add(d);
        rep.docs++;
      }
    }
    if (otherYear > 0) rep.notes.add('سنة ${oy.year}: $otherYear كتاب تاريخه سنة ثانية ما انضاف');
    if (inOtherFolder > 0) rep.notes.add('سنة ${oy.year}: $inOtherFolder كتاب مكرر باضبارة ثانية انضاف بأول اضبارة بس');
    // الكتب القديمة بنفس الرقم (سجلات معتمدة من قبل): مو تكرار بينها، فما تطلع تنبيهات عليها
    final byNum = <String, List<ArchiveDoc>>{};
    for (final d in imported) {
      if (d.number.isNotEmpty) byNum.putIfAbsent('${d.kind.name}|${numberKey(d.number)}', () => []).add(d);
    }
    for (final g in byNum.values) {
      for (var i = 0; i < g.length; i++) {
        for (var j = i + 1; j < g.length; j++) {
          s.markNotDuplicate(g[i], g[j]);
        }
      }
    }
    imported.clear();
    // فهرس السنة: أضابيره الناقصة تنضاف، ويصير نموذج فهرس هاي السنة
    final idx = oy.index;
    if (idx == null && oy.legacyIndex != null) rep.notes.add('فهرس ${oy.year} بصيغة .doc قديمة: احفظه .docx بالوورد وأعد الإضافة حتى يصير نموذج سنته');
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
