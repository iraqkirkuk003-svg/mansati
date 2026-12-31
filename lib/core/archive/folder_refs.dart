import 'dart:io';

import 'archive_store.dart';
import 'archive_text.dart';

/// اضبارة بمرجع القسم: اسمها ورقمها (مثل ما مكتوبة بالعدد).
class FolderRef {
  FolderRef(this.name, this.number);
  String name;
  String number;
  Map<String, dynamic> toJson() => {'name': name, 'number': number};
  static FolderRef fromJson(Map<String, dynamic> j) => FolderRef('${j['name'] ?? ''}', '${j['number'] ?? ''}');
}

/// اضبارة مقروءة من ملف: القسم (إذا الجدول بي عمود قسم) + ملاحظة إذا بيها شي يحتاج تشوفه.
class ParsedFolderRef {
  ParsedFolderRef(this.section, this.ref, {this.note = ''});
  final String section;
  final FolderRef ref;
  final String note;
}

final _numRe = RegExp(r'^[0-9\u0660-\u0669\u06F0-\u06F9]+(?:\s*/\s*[0-9\u0660-\u0669\u06F0-\u06F9]+)*$');
final _dateRe = RegExp(r'^\d{4}-\d{1,2}-\d{1,2}$|^\d{1,2}[-/.]\d{1,2}[-/.]\d{4}$');

bool _isNum(String s) => _numRe.hasMatch(plainNumber(s));

String _h(String s) => arabicKey(s).replaceAll(RegExp(r'[\s:\-_*]+'), '');

/// يطلّع أضابير من جدول (وورد، إكسل، أو صفحة مقروءة بالذكاء):
/// - العناوين: «اسم الاضبارة/الاضبارة/اسم الملف/الموضوع» و«رقم الاضبارة/رقم الملف/الرقم»، و«القسم/الشعبة» إذا موجود.
/// - بلا عناوين: عمود الأرقام (بي «/» أو مو تسلسل ١،٢،٣) وعمود الاسم (أطول كلام).
/// صف المجموع والفارغ ينشالون، والرقم المكرر ياخذ أول مرة. رقم شكله تاريخ (إكسل غيّره) ينعلّم.
List<ParsedFolderRef> folderRefsFromRows(List<List<String>> rows) {
  final clean = [for (final r in rows) [for (final c in r) c.replaceAll('\n', ' ').replaceAll(RegExp(r'\s+'), ' ').trim()]];
  if (clean.isEmpty) return [];
  final width = clean.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  String cell(List<String> r, int c) => c >= 0 && c < r.length ? r[c] : '';

  int? nameCol, numCol, secCol;
  var start = 0;
  // العناوين بأول ٨ صفوف (ممكن صفين مدموجين)
  for (var i = 0; i < clean.length && i < 8; i++) {
    int? n, m, s;
    for (var c = 0; c < clean[i].length; c++) {
      final h = _h(clean[i][c]);
      if (h.isEmpty) continue;
      if (h.contains('تاريخ') || h.contains('عدد')) continue;
      if (h.contains('رقم') && (h.contains('اضبار') || h.contains('ملف'))) {
        m = c;
      } else if (h.contains('اضبار') || h.contains('اسمالملف') || h == 'الملف' || h.contains('الموضوع') || h.contains('العنوان')) {
        n ??= c;
      } else if (h == 'الرقم' || h == 'رقم') {
        m ??= c;
      } else if (h.contains('القسم') || h.contains('الشعبة') || h == 'قسم') {
        s = c;
      }
    }
    if (n != null && m != null) {
      nameCol = n;
      numCol = m;
      secCol = s;
      start = i + 1;
      break;
    }
  }
  if (nameCol == null || numCol == null) {
    // بلا عناوين: نحزر من المحتوى
    double score(int c, bool Function(String) f) {
      var hit = 0, all = 0;
      for (final r in clean) {
        final v = cell(r, c);
        if (v.isEmpty) continue;
        all++;
        if (f(v)) hit++;
      }
      return all == 0 ? 0 : hit / all;
    }

    bool sequence(int c) {
      final vs = [for (final r in clean) int.tryParse(westernDigits(cell(r, c)))].whereType<int>().toList();
      if (vs.length < 3) return false;
      var inc = 0;
      for (var i = 1; i < vs.length; i++) {
        if (vs[i] == vs[i - 1] + 1) inc++;
      }
      return inc >= (vs.length - 1) * 0.8;
    }

    int? bestNum;
    var bestScore = 0.0;
    for (var c = 0; c < width; c++) {
      final sc = score(c, _isNum);
      if (sc < 0.6 || sequence(c)) continue;
      final slash = score(c, (v) => v.contains('/'));
      final total = sc + slash;
      if (total > bestScore) {
        bestScore = total;
        bestNum = c;
      }
    }
    int? bestName;
    var bestLen = 0.0;
    for (var c = 0; c < width; c++) {
      if (c == bestNum) continue;
      var sum = 0, n = 0;
      for (final r in clean) {
        final v = cell(r, c);
        if (v.isEmpty || _isNum(v)) continue;
        sum += v.length;
        n++;
      }
      final avg = n == 0 ? 0.0 : sum / n;
      if (n > 0 && avg > bestLen) {
        bestLen = avg;
        bestName = c;
      }
    }
    if (bestNum == null || bestName == null) return [];
    nameCol = bestName;
    numCol = bestNum;
    start = 0;
  }

  final out = <ParsedFolderRef>[];
  final seen = <String>{};
  var section = '';
  for (var i = start; i < clean.length; i++) {
    final r = clean[i];
    if (secCol != null && cell(r, secCol).isNotEmpty) section = cell(r, secCol);
    var name = cell(r, nameCol);
    final rawNum = cell(r, numCol);
    if (name.isEmpty && rawNum.isEmpty) continue;
    if (RegExp(r'^(ال)?مجموع|الكلي').hasMatch(name) || RegExp(r'^(ال)?مجموع').hasMatch(rawNum)) continue;
    // صف عناوين ثاني (مدموج) أو عنوان مكرر بصفحة ثانية
    if (_h(rawNum).contains('رقم') || _h(name).contains('اسمالاضبار')) continue;
    var note = '';
    var number = folderNumberOnly(plainNumber(rawNum));
    if (_dateRe.hasMatch(rawNum)) {
      note = 'الرقم «$rawNum» شكله تاريخ (الإكسل ممكن غيّره): صحّحه';
      number = '';
    } else if (number.isEmpty) {
      // الرقم ممكن مكتوب ويا الاسم («الإدارة ٤٥/٢»)
      final fromName = folderNumberOnly(plainNumber(name));
      if (_isNum(fromName)) number = fromName;
    }
    name = stripNumberFromName(name, number);
    if (name.isEmpty && number.isEmpty) continue;
    if (number.isEmpty && note.isEmpty) note = 'لا يوجد رقم: اكتبه';
    if (name.isEmpty) note = 'لا يوجد اسم: اكتبه';
    final k = numberKey(number);
    if (k.isNotEmpty && !seen.add(k)) continue;
    out.add(ParsedFolderRef(section, FolderRef(name, number), note: note));
  }
  return out;
}

/// مراجع الأضابير المحفوظة: اسم القسم ← أضابيره. ثابتة لكل السنين.
Map<String, List<FolderRef>> folderRefsOf(ArchiveStore s) {
  final raw = s.extra['folderRefs'];
  if (raw is! Map) return {};
  return {
    for (final e in raw.entries)
      if (e.value is List) '${e.key}': [for (final x in e.value as List) if (x is Map) FolderRef.fromJson(Map<String, dynamic>.from(x))],
  };
}

/// مرجع قسم (بالاسم، يطابق حتى لو اختلف الهمز أو التاء المربوطة).
List<FolderRef> folderRefsFor(ArchiveStore s, String section) {
  final k = arabicKey(section.trim());
  for (final e in folderRefsOf(s).entries) {
    if (arabicKey(e.key) == k) return e.value;
  }
  return [];
}

/// يحفظ مرجع قسم (يبدّل القديم). قائمة فارغة = يشيل مرجع القسم.
void setFolderRefs(ArchiveStore s, String section, List<FolderRef> refs) {
  final all = folderRefsOf(s);
  all.removeWhere((key, _) => arabicKey(key) == arabicKey(section.trim()));
  final good = [
    for (final r in refs)
      if (r.name.trim().isNotEmpty && numberKey(r.number).isNotEmpty) FolderRef(r.name.trim(), folderNumberOnly(plainNumber(r.number))),
  ];
  if (good.isNotEmpty) all[section.trim()] = good;
  s.extra['folderRefs'] = {for (final e in all.entries) e.key: [for (final r in e.value) r.toJson()]};
}

/// القسم تغيّر اسمه: مرجع أضابيره يمشي وياه. إذا لساته أكو قسم بالاسم القديم (بسنة ثانية) المرجع يبقى إله هم.
/// ما يكتب فوق مرجع موجود للاسم الجديد. يرجع true إذا انتقل/انسخ.
bool renameSectionRefs(ArchiveStore s, String oldName, String newName) {
  final refs = folderRefsFor(s, oldName);
  if (refs.isEmpty || arabicKey(oldName) == arabicKey(newName) || folderRefsFor(s, newName).isNotEmpty) return false;
  final stillUsed = s.sections.any((x) => arabicKey(x.name) == arabicKey(oldName));
  if (!stillUsed) setFolderRefs(s, oldName, const []);
  setFolderRefs(s, newName, refs);
  return true;
}

/// نتيجة تطبيق المرجع: الأضابير الي انضافت، والي ما انضافت وليش.
class RefApplyResult {
  final added = <ArchiveFolder>[];
  final addedSections = <ArchiveSection>[];
  final skipped = <String>[];
  int existing = 0;
}

/// يضيف أضابير المرجع الناقصة بالقسم (الموجودة برقمها ما تتغير، حتى لو اسمها مختلف).
/// رقم مستخدم بقسم ثاني بنفس السنة ما ينضاف، وينذكر بالنتيجة.
RefApplyResult applyFolderRefs(ArchiveStore s, ArchiveSection sec, [RefApplyResult? into]) {
  final res = into ?? RefApplyResult();
  for (final r in folderRefsFor(s, sec.name)) {
    final have = s.folderByNumber(sec.yearId, r.number);
    if (have != null) {
      if (have.sectionId == sec.id) {
        res.existing++;
      } else {
        res.skipped.add('«${r.name}» ${showNumber(r.number)}: الرقم مستخدم لـ «${have.name}» بقسم «${s.sectionOf(have).name}»');
      }
      continue;
    }
    try {
      res.added.add(s.addFolder(sec.id, r.name, indicDigits(r.number)));
    } on StateError catch (e) {
      res.skipped.add('«${r.name}» ${showNumber(r.number)}: ${e.message}');
    }
  }
  return res;
}

/// سنة جديدة: كل قسم بالمرجع ينضاف (إذا ما موجود) ويه أضابيره.
RefApplyResult applyFolderRefsToYear(ArchiveStore s, String yearId) {
  final res = RefApplyResult();
  for (final name in folderRefsOf(s).keys) {
    var sec = s.sectionsOf(yearId).where((x) => arabicKey(x.name) == arabicKey(name)).firstOrNull;
    if (sec == null) {
      sec = s.addSection(yearId, name);
      res.addedSections.add(sec);
    }
    applyFolderRefs(s, sec, res);
  }
  return res;
}

/// إضبارة ماكو رقمها بالمرجع (بأي قسم): تنضاف لمرجع قسمها بالاسم والرقم. الي بلا اسم ما تنضاف، والموجودة باسمها ما تتغير.
bool learnFolderRef(ArchiveStore s, String section, String name, String number) {
  final n = name.trim(), k = numberKey(number);
  if (n.isEmpty || n == unnamedFolder || k.isEmpty || section.trim().isEmpty) return false;
  if (folderRefsOf(s).values.any((l) => l.any((r) => numberKey(r.number) == k))) return false;
  setFolderRefs(s, section, [...folderRefsFor(s, section), FolderRef(n, indicDigits(number))]);
  return true;
}

/// أضابير الأرشيف الي مو بالمرجع تنضاف إله (الأحدث سنة أول). يرجع كم وحدة انضافت.
int learnAllFolderRefs(ArchiveStore s) {
  final all = [...s.folders]..sort((a, b) => s.yearOf(s.sectionOf(b)).year.compareTo(s.yearOf(s.sectionOf(a)).year));
  return all.where((f) => learnFolderRef(s, s.sectionOf(f).name, f.name, f.number)).length;
}

/// الاضبارة انعدل اسمها/رقمها: نفس الشي بمرجع قسمها (حتى «الناقصة» ما ترجّع القديمة).
/// يرجع true إذا المرجع تغيّر.
bool renameFolderRef(ArchiveStore s, String section, String oldNumber, String name, String number) {
  final refs = [for (final r in folderRefsFor(s, section)) FolderRef(r.name, r.number)];
  final i = refs.indexWhere((r) => numberKey(r.number) == numberKey(oldNumber));
  if (i < 0) return false;
  refs[i]
    ..name = name
    ..number = number;
  setFolderRefs(s, section, refs);
  return true;
}

/// آخر سنة قبل [year] فيها أضابير (لنسخ هيكلها إلى السنة الجديدة).
ArchiveYear? yearToCopy(ArchiveStore s, int year) {
  for (final y in s.years.toList()..sort((a, b) => b.year.compareTo(a.year))) {
    if (y.year < year && s.foldersOfYear(y.id).isNotEmpty) return y;
  }
  return null;
}

/// أضابير [from] التي ليس لها رقم مماثل في السنة [toId].
int missingFromYear(ArchiveStore s, String fromId, String toId) => s.foldersOfYear(fromId).where((f) => s.folderByNumber(toId, f.number) == null).length;

/// ينسخ أقسام سنة وأضابيرها (الاسم والرقم والنموذج الخاص) إلى سنة أخرى، بلا كتبها.
/// الموجود برقمه يبقى كما هو، والسنة الأصلية لا تتغير.
Future<RefApplyResult> copyYearFolders(ArchiveStore s, String fromId, String toId) async {
  final res = RefApplyResult(), custom = <(ArchiveFolder, ArchiveFolder)>[];
  for (final sec in s.sectionsOf(fromId).toList()) {
    var to = s.sectionsOf(toId).where((x) => arabicKey(x.name) == arabicKey(sec.name)).firstOrNull;
    if (to == null) {
      try {
        to = s.addSection(toId, sec.name);
      } on StateError catch (e) {
        res.skipped.add('قسم «${sec.name}»: ${e.message}');
        continue;
      }
      res.addedSections.add(to);
    }
    for (final f in s.foldersOf(sec.id).toList()) {
      if (s.folderByNumber(toId, f.number) != null) {
        res.existing++;
        continue;
      }
      try {
        final n = s.addFolder(to.id, f.name, f.number);
        res.added.add(n);
        if (f.template.file.isNotEmpty) custom.add((f, n));
      } on StateError catch (e) {
        res.skipped.add('«${f.name}» ${showNumber(f.number)}: ${e.message}');
      }
    }
  }
  // النموذج الخاص بإضبارة: نسخة مستقلة لإضبارة السنة الجديدة
  final sep = Platform.pathSeparator;
  for (final (f, n) in custom) {
    final src = File('${s.root.path}$sep${f.template.file}');
    if (!await src.exists()) continue;
    final rel = '${s.folderTemplatesDir(n)}$sep${src.uri.pathSegments.last}';
    final dst = File('${s.root.path}$sep$rel');
    await dst.parent.create(recursive: true);
    await src.copy(dst.path);
    n.template = TemplateMap.fromJson(f.template.toJson())..file = rel;
  }
  return res;
}

/// سنة التاريخ إذا كانت بعد سنة الإضبارة (كتاب 2027 في إضبارة 2026: غالباً نسيَ تبديل السنة)، وإلا null.
int? laterYear(ArchiveStore s, ArchiveFolder f, String date) {
  final y = int.tryParse(normalizeDate(date).split('/').first);
  return y != null && y > s.yearOf(s.sectionOf(f)).year ? y : null;
}
