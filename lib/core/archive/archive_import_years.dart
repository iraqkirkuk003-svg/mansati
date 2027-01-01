import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../errors.dart';
import '../tables/table_source.dart';
import 'archive_excel.dart';
import 'archive_index.dart';
import 'archive_learn.dart';
import 'archive_store.dart';
import 'form_file.dart';
import 'archive_text.dart';
import 'folder_refs.dart';
import 'template_transfer.dart';
import 'zip_box.dart';
import '../ar_text.dart';
import '../long_dir.dart';
import '../zip_stream.dart';

/// استيراد سنين قديمة مشتغلة بالحاسبة (قبل نيكسا): مجلد لكل سنة («ترحيل ٢٠١٦») بيه ملف إكسل
/// لكل اضبارة («اضبارة الاجازات للمراتب ١-١٩-٢.xlsx») وفهرس السنة (وورد).
/// كل اضبارة تنعمل برقمها بقسمها من مرجع الأضابير، وكل صف بالملف يصير كتاب مرحّل (بدون صورة)
/// بنفس الترتيب، وفهرس السنة يصير نموذج فهرس هاي السنة. الملفات الأصلية ما تتغير.

class OldRegisterFile {
  OldRegisterFile(this.file, this.name, this.number, [this.section, this.year = 0]);
  final File file;

  /// يعدّلها المستخدم في المعاينة قبل الإضافة.
  String name, number;
  /// القسم من مجلده داخل مجلد السنة («ترحيل ٢٠١٦/الادارة/…») أو كما اختاره المستخدم؛ null = حسب المرجع.
  String? section;
  int year;
  bool on = true;

  /// يُكتب السجل في ملفه القديم نفسه (شكله وعنوانه وتواقيعه). إكسل xlsx ووورد docx فقط.
  bool keepForm = true;
  int rows = 0;
  final units = <String, int>{};
  int otherYearRows = 0;
  String? problem;
  String get fileName => cleanName(file.uri.pathSegments.last);
  bool get canKeep => RegExp(r'\.(xlsx|docx)$', caseSensitive: false).hasMatch(fileName);
}

class OldYear {
  OldYear(this.year, this.dir);
  int year;
  final Directory dir;
  final registers = <OldRegisterFile>[];
  File? index;
  String? legacyIndex; // فهرس وورد قديم (.doc): لازم ينحفظ .docx
  final skipped = <String>[]; // ملفات ما انفهمت (اسمها مو «اضبارة … رقم»)
  Iterable<OldRegisterFile> get _on => registers.where((r) => r.on);

  /// الجهات المكتوبة بالسجلات ← عدد الكتب
  Map<String, int> get units {
    final out = <String, int>{};
    for (final r in _on) {
      r.units.forEach((u, n) => out[u] = (out[u] ?? 0) + n);
    }
    return out;
  }

  /// كتب تاريخها سنة ثانية (مثل سجل منسوخ من السنة الي قبلها)
  int get otherYearRows => _on.fold(0, (a, r) => a + r.otherYearRows);
  int get rows => _on.fold(0, (a, r) => a + r.rows);
}

class ImportYearsReport {
  int years = 0, folders = 0, docs = 0, dupes = 0, indexes = 0;
  /// كتب ناقصة في السجل القديم نفسه (بلا رقم أو تاريخ…): أُضيفت كما كُتبت.
  int incomplete = 0;
  final notes = <String>[];
  @override
  String toString() => [
        '${counted(years, 'سنة')}',
        '${counted(folders, 'إضبارة', adj: 'جديد')}',
        '${counted(docs, 'كتاب')}',
        if (dupes > 0) '$dupes موجود مسبقاً (لم يتكرر)',
        if (incomplete > 0) '${counted(incomplete, 'كتاب')} بلا رقم أو تاريخ أو موضوع في السجل نفسه، أُضيف كما كُتب',
        if (indexes > 0) '$indexes فهرس أصبح نموذج سنته',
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

/// يفحص المجلد المختار مهما كان ترتيبه (ما يغيّر شي): مجلد سنة، أو مجلد فيه سنوات، أو أقسام داخلها سنوات، أو سنوات
/// داخلها أقسام ومجلدات أضابير. القسم = أول مجلد ليس سنة ولا إضبارة. وما لا تُعرف سنته من مجلده تُقرأ من عنوانه وتواريخه.
/// [left]: يُملأ بكل ملف لم يُؤخذ وسببه، فلا يُترك شيء بصمت.
Future<List<OldYear>> scanOldYears(Directory root, ArchiveStore s, {List<String>? left}) async {
  String nameOf(FileSystemEntity e) => cleanName(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
  final files = <(File, int?, String?, Directory)>[];
  Future<void> walk(Directory d, int? year, String? section, Directory home, int depth) async {
    if (depth > 8) {
      left?.add('${d.path}: مجلد داخل مجلدات كثيرة');
      return;
    }
    for (final e in await d.entries(followLinks: true).toList()) {
      if (e is File) {
        files.add((e, year, section, home));
        continue;
      }
      if (e is! Directory) continue;
      final n = nameOf(e), y = yearOfName(n);
      if (n.isEmpty || n.startsWith('.')) continue;
      if (parseRegisterName(n) != null) {
        await walk(e, year, section, home, depth + 1); // مجلد إضبارة
      } else if (y != null) {
        if (year != null && y != year) {
          // سنة أخرى داخل سنة: نسخة قديمة غالباً، فلا تُضاف وحدها
          left?.add('$n داخل مجلد سنة $year: اختر المجلد وحده إذا أردته');
          continue;
        }
        await walk(e, y, section, year == null ? e : home, depth + 1);
      } else {
        await walk(e, year, section ?? n, home, depth + 1);
      }
    }
  }

  await walk(root, null, null, root, 0);
  final own = yearOfName(nameOf(root));
  // «ترحيل وثائق من 2015-2019»: سنواتها مجلدات داخلها، واسمها هي ليس سنة. والملفات التي بجانب السنوات ليست منها
  final inYears = files.any((f) => f.$2 != null);
  if (inYears) {
    for (final f in files) {
      if (f.$2 == null && _form.hasMatch(f.$1.path) && !_temp(nameOf(f.$1))) left?.add('${nameOf(f.$1)}: خارج مجلدات السنوات. أضفه من «ملفات محددة»');
    }
  }
  return _plan([
    for (final f in files)
      if (f.$2 != null) f else if (!inYears) (f.$1, own, f.$3, f.$4),
  ], s, root, left: left);
}

/// نماذج ممتلئة جاهزة اختارها المستخدم (ملفات): السنة والإضبارة من اسم الملف وعنوانه وتواريخه.
/// [into]: أُضيفت من داخل إضبارة، فكلها لها.
Future<List<OldYear>> scanFilledForms(List<File> files, ArchiveStore s, {ArchiveFolder? into}) async {
  final sec = into == null ? null : s.sectionOf(into);
  final plan = await _plan([for (final f in files) (f, sec == null ? null : s.yearOf(sec).year, sec?.name, f.parent)], s, null, into: into);
  for (final y in plan) {
    for (final r in y.registers) {
      if (into == null) continue;
      r
        ..name = into.name
        ..number = into.number
        ..section = sec!.name;
    }
  }
  return plan;
}

final _form = RegExp(r'\.(xlsx|xls|docx|doc)$', caseSensitive: false);
bool _temp(String n) => n.startsWith('~\$') || n.startsWith('.') || const {'desktop.ini', 'thumbs.db'}.contains(n.toLowerCase());

Future<List<OldYear>> _plan(List<(File, int?, String?, Directory)> files, ArchiveStore s, Directory? root, {ArchiveFolder? into, List<String>? left}) async {
  final out = <int, OldYear>{};
  files.sort((a, b) => a.$1.path.compareTo(b.$1.path));
  for (final (f, year, sec, home) in files) {
    final name = cleanName(f.uri.pathSegments.last), low = name.toLowerCase();
    if (_temp(name)) continue; // ملفات إكسل المؤقتة
    if (!_form.hasMatch(name)) {
      left?.add('$name: ليس إكسل ولا وورد');
      continue;
    }
    OldYear at(int y) => out[y] ??= OldYear(y, year == null ? (root ?? home) : home);
    if (arabicKey(name).contains('فهرس')) {
      final y = year ?? yearOfName(name);
      if (y == null) {
        left?.add('$name: فهرس لا تُعرف سنته');
        continue;
      }
      if (low.endsWith('.docx')) at(y).index ??= f;
      if (low.endsWith('.doc')) at(y).legacyIndex ??= name; // وورد قديم: نيكسا يقرا .docx بس (بالوورد: حفظ باسم ← Word Document)
      continue;
    }
    // ملفات كتبها نيكسا نفسه وليست سجل إضبارة
    if (RegExp('واجه|سجل ارقام الكتب').hasMatch(arabicKey(name))) continue;
    final p = parseRegisterName(name);
    if (low.endsWith('.doc')) {
      final y = year ?? yearOfName(name) ?? s.years.firstOrNull?.year ?? DateTime.now().year;
      if (p == null && into == null) {
        at(y).skipped.add(name);
      } else {
        at(y).registers.add(OldRegisterFile(f, p?.$1 ?? '', p?.$2 ?? '', sec, y)..problem = 'بصيغة وورد قديمة (.doc): احفظه بصيغة .docx');
      }
      continue;
    }
    (String, String, int?)? head;
    List<OldRow>? rows;
    String? problem;
    try {
      final bytes = await f.readAsBytes();
      // ملف لم يُعرف من اسمه أو سنته: عنوانه المكتوب داخله
      if (p == null || year == null) head = formHead(name, bytes);
      rows = registerRows(name, bytes, s);
    } catch (e) {
      problem = friendlyError(e);
    }
    final who = p ?? (head == null ? null : (head.$1, head.$2));
    final y = year ?? head?.$3 ?? _yearOfRows(rows ?? const []) ?? yearOfName(name) ?? s.years.firstOrNull?.year ?? DateTime.now().year;
    if (who == null && into == null && (rows == null || rows.isEmpty || year != null)) {
      at(y).skipped.add(name);
      continue;
    }
    final r = OldRegisterFile(f, who?.$1 ?? '', who?.$2 ?? '', sec, y)..problem = problem;
    if (rows != null) countRows(r, rows);
    r.keepForm = r.canKeep;
    at(y).registers.add(r);
  }
  return out.values.toList()..sort((a, b) => a.year.compareTo(b.year));
}

void countRows(OldRegisterFile r, List<OldRow> rows) {
  r.rows = rows.length;
  r.otherYearRows = rows.where((x) => _otherYear(x.date, r.year)).length;
  r.units.clear();
  for (final x in rows) {
    if (x.unit.isNotEmpty) r.units[x.unit] = (r.units[x.unit] ?? 0) + 1;
  }
}

/// أكثر سنة في تواريخ الصفوف.
int? _yearOfRows(List<OldRow> rows) {
  final n = <int, int>{};
  for (final r in rows) {
    final m = RegExp(r'^(\d{4})/').firstMatch(westernDigits(r.date));
    if (m != null) n.update(int.parse(m[1]!), (x) => x + 1, ifAbsent: () => 1);
  }
  return n.isEmpty ? null : (n.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
}

/// «اسم ورقم الاضبارة التعاميم (١/٤٧) لسنة ٢٠١٨» من داخل النموذج: الاسم والرقم والسنة.
(String, String, int?)? formHead(String name, Uint8List bytes) {
  final m = detectTemplate(name, bytes, any: true);
  Iterable<String> lines;
  try {
    lines = [for (final l in templateLines(name, bytes, sheet: m?.sheet, headerRow: m?.headerRow ?? 12)) l.text];
  } catch (_) {
    lines = [for (final sh in loadTableFile(name, bytes).sheets.take(1)) for (final r in sh.rows.take(m?.headerRow ?? 12)) ...{for (final c in r) if (c.trim().isNotEmpty) c}];
  }
  for (final l in lines) {
    final t = cleanName(l), h = folderLineRe.firstMatch(t);
    if (h == null) continue;
    final y = folderYearRe.firstMatch(westernDigits(t)), year = y == null ? null : yearOfName(y[0]!);
    var rest = westernDigits(t.substring(h.end));
    if (y != null) rest = rest.replaceFirst(folderYearRe, '');
    final n = RegExp(r'\(?\s*(\d+(?:\s*[/\-]\s*\d+)+)\s*\)?').firstMatch(rest);
    if (n == null) continue;
    final who = rest.replaceRange(n.start, n.end, ' ').replaceAll(RegExp(r'[()\s:：\-]+'), ' ').trim();
    if (who.isEmpty) continue;
    return (who, n[1]!.replaceAll(RegExp(r'\s'), '').replaceAll('-', '/'), year);
  }
  return null;
}

/// تاريخ الكتاب بسنة غير سنة مجلده (التاريخ الفارغ أو الغير مفهوم ما يُحسب).
bool _otherYear(String date, int year) {
  final m = RegExp(r'^(\d{4})/').firstMatch(westernDigits(date));
  return m != null && int.parse(m[1]!) != year;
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
  OldRow(this.number, this.date, this.subject, this.unit, this.kind, [this.series = '', this.cells = const {}]);

  /// ما كُتب في أعمدة لا يعرفها البرنامج، وفي الملاحظات غير نوع الصادر.
  final Map<String, String> cells;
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
  if (m == null) throw StateError('لم يُعثر على جدول بعناوين');
  final t = loadTableFile(name, bytes);
  final sh = t.sheets.firstWhere((x) => x.index == m.sheet, orElse: () => t.sheets.first);
  String cell(List<String> row, String f) {
    final c = m.cols[f];
    return c == null || c < 0 || c >= row.length ? '' : row[c].trim();
  }

  final mine = own ?? {for (final n in s.ownNames) arabicKey(n)};
  final out = <OldRow>[], heads = m.headerRow < sh.rows.length ? sh.rows[m.headerRow] : const <String>[], known = m.byColumn.keys.toSet();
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
    final series = kind == DocKind.outgoing ? seriesOfNote(cell(row, 'kind')) : '', note = cell(row, 'kind'), nk = arabicKey(note);
    out.add(OldRow(number, date, subject, unit, kind, series, {
      for (var c = 0; c < row.length && c < heads.length; c++)
        if (!known.contains(c) && heads[c].trim().isNotEmpty && row[c].trim().isNotEmpty) cellKey(heads, c): row[c].trim(),
      // «صادرة/واردة» وحدها ونوع الصادر محفوظان في الكتاب؛ وأي ملاحظة أخرى تبقى كما كُتبت
      if (note.isNotEmpty && note != series && !RegExp(r'^(ال)?(صادر|وارد)[هة]?$').hasMatch(nk)) cellKey(heads, m.cols['kind'] ?? 0): note,
    }));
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
    {String otherSection = 'أضابير أخرى', Set<String>? ownUnits, DocKind? kind, bool onlyOwnYear = false, bool firstFolderOnly = false, bool oldYears = false}) async {
  final rep = ImportYearsReport(), batch = newId();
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
    if (!oy.registers.any((r) => r.on) && oy.index == null) continue;
    rep.years++;
    final y = s.years.where((x) => x.year == oy.year).firstOrNull ?? s.addYear(oy.year);
    if (oldYears) setOldYear(s, y, true);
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
    final seenInYear = <String, String>{};
    var otherYear = 0, inOtherFolder = 0;
    final regs = [for (final r in oy.registers) if (r.on) r];
    if (firstFolderOnly) regs.sort((a, b) => compareFolderNumbers(a.number, b.number));
    for (final r in regs) {
      if (r.problem != null) {
        rep.notes.add('${r.fileName}: ${r.problem!.contains('.doc') ? r.problem : 'لم يُقرأ'}');
        continue;
      }
      if (r.name.trim().isEmpty || numberKey(r.number).isEmpty) {
        rep.notes.add('${r.fileName}: بلا اسم أو رقم إضبارة');
        continue;
      }
      // ملف يتعذّر (فُقد، أو مفتوح، أو اسمه لا يُقبل) لا يوقف البقية، ويُذكر بسببه
      try {
        // القراءة أولاً: لا تُنشأ إضبارة لملف لا يُقرأ
        final bytes = await r.file.readAsBytes();
        final rows = registerRows(r.file.uri.pathSegments.last, bytes, s, own: own, fallback: kind);
        final ref = refFor(s, r.number), secName = r.section ?? ref?.$1 ?? otherSection;
        ArchiveSection? sec() => s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(secName)).firstOrNull;
        // القسم من مجلده: الإضبارة برقمها في هذا القسم وحده (لكل قسم أضابيره)؛ وإلا برقمها في السنة كلها
        final there = s.folderByNumber(y.id, r.number);
        if (there != null && r.section != null && arabicKey(s.sectionOf(there).name) != arabicKey(r.section!)) {
          rep.notes.add('${r.fileName}: لم تُضف، الرقم ${showNumber(r.number)} مستخدم في قسم «${s.sectionOf(there).name}»');
          continue;
        }
        final ArchiveFolder f;
        if (there == null) {
          f = s.addFolder((sec() ?? s.addSection(y.id, secName)).id, ref != null && arabicKey(ref.$1) == arabicKey(secName) ? ref.$2 : r.name, indicDigits(r.number));
          rep.folders++;
        } else {
          f = there;
        }
        touched.add(f);
        final empty = !s.docs.any((d) => d.folderId == f.id);
        // ربط الأعمدة يتعلّم (النماذج الجاية بنفس العناوين تنفهم مباشرة)
        final m = detectTemplate(r.file.uri.pathSegments.last, bytes, learned: learnedHeaders(s));
        if (m != null) learnHeaders(s, templateHeaders(r.file.uri.pathSegments.last, bytes, m), m);
        // السجل القديم نفسه: يُحفظ كما هو، ويُكتب فيه بشكله (إذا كانت الإضبارة بلا وثائق ولا نموذج خاص)
        final kept = await keepOriginal(s, f, r.fileName, bytes);
        if (m != null && r.keepForm && r.canKeep && empty && f.template.file.isEmpty) {
          f.template = TemplateMap(file: kept, sheet: m.sheet, headerRow: m.headerRow, cols: {...m.cols}, keep: keepMark(s, f));
        }
        // الموجود قبل هذا الملف: إعادة الإضافة لا تكرر، وصفّان متطابقان في السجل نفسه يبقيان صفّين
        String keyOf(String number, String date, String subject, String unit) => '${numberKey(number)}|$date|${arabicKey(subject)}|${arabicKey(unit)}';
        final have = <String, int>{}, here = <String, int>{};
        for (final d in s.docs) {
          if (d.folderId == f.id && !d.isDeleted) have.update(keyOf(d.number, d.date, d.subject, d.unit), (n) => n + 1, ifAbsent: () => 1);
        }
        for (final row in rows) {
          // صادر بلا جهة: باسم وحدتي في تلك السنة (كما يحفظه addDoc)
          final unit = row.unit.isEmpty && row.kind == DocKind.outgoing ? s.ownUnitFor(f) : row.unit, key = keyOf(row.number, row.date, row.subject, unit);
          if (onlyOwnYear && _otherYear(row.date, oy.year)) {
            otherYear++;
            continue;
          }
          // قبل فحص الموجود: بالإعادة الكتاب الي انضاف بأول اضبارة يبقى محسوب إلها، فما ينضاف بالثانية
          if (firstFolderOnly && seenInYear.putIfAbsent('$key|${row.kind.name}', () => f.id) != f.id) {
            inOtherFolder++;
            continue;
          }
          final nth = here.update(key, (n) => n + 1, ifAbsent: () => 1);
          if (nth <= (have[key] ?? 0)) {
            rep.dupes++;
            continue;
          }
          final d = await s.addDoc(f, row.kind, const [], number: row.number, date: row.date, subject: row.subject, unit: unit, quiet: true);
          if (row.series.isNotEmpty) d.series = row.series;
          d
            ..src = batch
            ..cells = {...row.cells};
          if (s.missingFields(d).isNotEmpty) rep.incomplete++;
          s.approve(d, asWritten: true);
          imported.add(d);
          rep.docs++;
        }
      } catch (e) {
        rep.notes.add('${r.fileName}: لم تُضف، ${e is StateError ? e.message : friendlyError(e)}');
      }
    }
    if (otherYear > 0) rep.notes.add('سنة ${oy.year}: ${counted(otherYear, 'كتاب')} تاريخه في سنة أخرى لم يُضف');
    if (inOtherFolder > 0) rep.notes.add('سنة ${oy.year}: ${counted(inOtherFolder, 'كتاب', adj: 'مكرر')} في إضبارة أخرى أُضيف إلى أول إضبارة فقط');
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
    if (idx == null && oy.legacyIndex != null) rep.notes.add('فهرس ${oy.year} بصيغة .doc قديمة: احفظه بصيغة .docx في وورد وأعد الإضافة ليصبح نموذج سنته');
    if (idx != null) {
      try {
        final bytes = await idx.readAsBytes();
        final lr = learnFromFilledIndex(s, bytes, section: otherSection, year: oy.year);
        rep.folders += lr.newFolders;
        await attachIndexTemplate(s, 'y${oy.year}', idx.uri.pathSegments.last, bytes);
        rep.indexes++;
      } catch (_) {
        rep.notes.add('فهرس ${oy.year}: لم يُقرأ');
      }
    }
  }
  s.note(oldYears ? 'إضافة سنوات قديمة' : 'إضافة نماذج ممتلئة', '$rep');
  await s.ensureFolders();
  return (rep, touched);
}

// ───── قسم «السنوات القديمة» ─────

/// تُحفظ بأرقامها («2015»): السنة نفسها في كل أجهزة المزامنة.
Set<String> oldYearIds(ArchiveStore s) {
  final m = s.extra['oldYears'];
  return {for (final y in s.years) if (m is Map && m['${y.year}'] == true) y.id};
}

bool isOldYear(ArchiveStore s, ArchiveYear y) => oldYearIds(s).contains(y.id);
void setOldYear(ArchiveStore s, ArchiveYear y, bool on) {
  final m = {...s.extra['oldYears'] as Map? ?? const {}};
  on ? m['${y.year}'] = true : m.remove('${y.year}');
  m.isEmpty ? s.extra.remove('oldYears') : s.extra['oldYears'] = m;
}

/// نسخة من الملف الأصلي مع الإضبارة (بلا أي تغيير)، وإذا كان الاسم مستخدماً لملف آخر يأخذ رقماً. يرجع مسارها.
Future<String> keepOriginal(ArchiveStore s, ArchiveFolder f, String name, Uint8List bytes) async {
  final sep = Platform.pathSeparator, dir = s.folderTemplatesDir(f), base = safeName(name.replaceFirst(RegExp(r'\.[^.]+$'), '')), ext = name.substring(name.lastIndexOf('.'));
  for (var i = 1;; i++) {
    final rel = '$dir$sep$base${i == 1 ? '' : ' ($i)'}$ext', file = File('${s.root.path}$sep$rel');
    if (await file.exists()) {
      if (ArchiveStore.sumOf(await file.readAsBytes()) == ArchiveStore.sumOf(bytes)) return _noteOriginal(s, f, rel);
      continue;
    }
    await file.parent.create(recursive: true);
    await writeFileAtomic(file, bytes);
    return _noteOriginal(s, f, rel);
  }
}

String _noteOriginal(ArchiveStore s, ArchiveFolder f, String rel) {
  final m = Map<String, dynamic>.from(s.extra['originals'] as Map? ?? const {}), slash = rel.replaceAll(r'\', '/');
  m[f.id] = {...[for (final x in m[f.id] as List? ?? const []) '$x'], slash}.toList();
  s.extra['originals'] = m;
  return rel;
}

/// الملفات الأصلية التي جاءت منها وثائق الإضبارة (كما كانت).
List<File> originalsOf(ArchiveStore s, ArchiveFolder f) => [
      for (final x in (s.extra['originals'] as Map? ?? const {})[f.id] as List? ?? const [])
        if (File('${s.root.path}${Platform.pathSeparator}${'$x'.replaceAll('/', Platform.pathSeparator)}') case final file when file.existsSync()) file,
    ];

/// مشروع جديد يأخذ من مشروع آخر ما تعلّمه وما ضبطه المستخدم: المرجع، والوحدات، ومفاتيح الأقسام، والنماذج العامة.
/// السنوات والوثائق لا تُنقل.
/// [missing]: إلى مشروع فيه عمل: يُضاف الناقص فقط، وما فيه لا يتغير.
Future<void> carrySettings(ArchiveStore from, ArchiveStore to, {bool missing = false}) => carryFrom(from.toJson(docsToo: false), (rel) async {
      final f = File('${from.root.path}${Platform.pathSeparator}$rel');
      return await f.exists() ? f.readAsBytes() : null;
    }, to, missing: missing);

/// مثلها من بيانات أرشيف ([j] = archive.json) وملفاته [entry] (مشروع على الجهاز، أو حزمة من جهاز آخر).
/// [only]: هذه الإعدادات وحدها.
Future<void> carryFrom(Map<String, dynamic> j, Future<Uint8List?> Function(String rel) entry, ArchiveStore to, {bool missing = false, Set<String>? only}) async {
  final sep = Platform.pathSeparator, extra = (j['extra'] as Map?) ?? const {};
  if (only == null) {
    if ('${j['ownUnit'] ?? ''}'.trim().isNotEmpty && (!missing || to.ownUnit.trim().isEmpty)) to.ownUnit = '${j['ownUnit']}';
    if (!missing) to.fileRefParts = (j['fileRefParts'] as num?)?.toInt() ?? to.fileRefParts;
    for (final u in j['units'] as List? ?? const []) {
      final r = RefUnit.fromJson(Map<String, dynamic>.from(u as Map));
      if (!to.units.any((x) => x.id == r.id || arabicKey(x.name) == arabicKey(r.name))) to.units.add(r);
    }
  }
  // مسارات النماذج بفاصل هذا الجهاز، وملفاتها معها
  Future<Object?> local(Object? v) async {
    if (v is Map) return <String, dynamic>{for (final e in v.entries) '${e.key}': await local(e.value)};
    if (v is! String || !RegExp(r'^نماذج[\\/]').hasMatch(v)) return v;
    final rel = v.replaceAll(RegExp(r'[\\/]+'), sep), b = await entry(rel);
    if (b == null) return v;
    if (missing) return keepForm(to, rel, b);
    final dst = File('${to.root.path}$sep$rel');
    await dst.parent.create(recursive: true);
    await writeFileAtomic(dst, b);
    return rel;
  }

  for (final k in const ['folderRefs', 'sectionKeys', 'learnedHeaders', 'formation', 'ownCodes', 'wordFix', 'vocab', 'aiFixes', 'numerals', 'gradeTemplates', 'bookTemplates', 'coverTemplate', 'coverLines']) {
    final v = extra[k];
    if (v == null || (only != null && !only.contains(k))) continue;
    final have = to.extra[k];
    if (missing && k == 'folderRefs') {
      for (final e in (v as Map).entries) {
        for (final r in e.value as List? ?? const []) {
          if (r is Map) learnFolderRef(to, '${e.key}', '${r['name'] ?? ''}', '${r['number'] ?? ''}');
        }
      }
      continue;
    }
    if (missing && v is Map && have is Map) {
      // الناقص وحده: ملفات النماذج الموجودة هنا لا تُلمس
      final less = {for (final e in v.entries) if (!have.containsKey(e.key)) '${e.key}': e.value};
      to.extra[k] = {...await local(jsonDecode(jsonEncode(less))) as Map<String, dynamic>, ...have};
      continue;
    }
    if (missing && have != null) continue;
    // الأقسام بلا أضابير في المرجع لا تضيع: أسماؤها في مفاتيحها
    to.extra[k] = await local(jsonDecode(jsonEncode(v)));
  }
  // كل أضابير آخر سنة هناك: حتى التي لم تكن في المرجع
  if (only != null) return;
  final years = [...j['years'] as List? ?? const []]..sort((a, b) => ((b as Map)['year'] as int).compareTo((a as Map)['year'] as int));
  if (years.isEmpty) return;
  final secs = {for (final x in j['sections'] as List? ?? const []) if ((x as Map)['yearId'] == (years.first as Map)['id']) '${x['id']}': '${x['name']}'};
  for (final f in j['folders'] as List? ?? const []) {
    final sec = secs['${(f as Map)['sectionId']}'];
    if (sec != null) learnFolderRef(to, sec, '${f['name']}', '${f['number']}');
  }
}

/// مثلها من حزمة نيكسا (ملف نقل أو نسخة من جهاز آخر).
Future<void> carryFromPackage(File zip, ArchiveStore to, {bool missing = false}) async {
  final z = ZipFileReader.open(zip);
  try {
    final db = z.read('.nexa_archive/archive.json');
    if (db == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
    await carryFrom(readArchiveJson(utf8.decode(db)), (rel) async => z.read(rel.replaceAll(r'\', '/')), to, missing: missing);
  } finally {
    z.close();
  }
}
