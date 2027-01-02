import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'archive_stamp.dart';
import 'archive_text.dart';
import 'form_names.dart';
import 'zip_box.dart';
import '../ar_text.dart';
import '../long_dir.dart';

/// قسم الأرشفة والترحيل: سنة ← قسم ← اضبارة (اسم + رقم + معرّف ثابت) ← وثائق صادرة وواردة.
/// كل البيانات بملف واحد داخل مجلد الأرشيف الرئيسي (الي يختاره المستخدم: اللابتوب، هارد خارجي...)،
/// والوثائق بمجلدات: السنة / القسم / الاضبارة - رقمها / رقم الوثيقة / الصفحات.

String newId() {
  final r = Random.secure();
  return List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
}

/// حقول القراءة الي يتعلم من تصحيحها.
const aiFields = ['number', 'fileRef', 'inRef', 'date', 'subject', 'unit'];

/// تصحيح سابق: الي قراه الذكاء ← الي اعتمده المستخدم.
class AiFix {
  const AiFix(this.kind, this.field, this.read, this.value);
  final String kind, field, read, value;
  Map<String, String> toJson() => {'k': kind, 'f': field, 'r': read, 'v': value};
  static AiFix? fromJson(Object? j) {
    if (j is! Map) return null;
    final f = '${j['f'] ?? ''}';
    if (!aiFields.contains(f)) return null;
    return AiFix('${j['k'] ?? ''}', f, '${j['r'] ?? ''}', '${j['v'] ?? ''}');
  }
}

/// كم تصحيح ينحفظ (الأحدث يبقى).
const aiFixesKept = 60;

/// كم تصحيح يندز ويا كل قراءة.
const aiFixesSent = 30;

enum DocKind { outgoing, incoming }

extension DocKindName on DocKind {
  String get label => this == DocKind.outgoing ? 'صادرة' : 'واردة';
  String get key => this == DocKind.outgoing ? 'out' : 'in';
  static DocKind parse(String? s) => s == 'in' ? DocKind.incoming : DocKind.outgoing;
}

enum DocStatus { pending, approved }

class ArchiveYear {
  ArchiveYear({required this.id, required this.year});
  final String id;
  int year;
  Map<String, dynamic> toJson() => {'id': id, 'year': year};
  static ArchiveYear fromJson(Map<String, dynamic> j) => ArchiveYear(id: j['id'], year: j['year']);
}

class ArchiveSection {
  ArchiveSection({required this.id, required this.yearId, required this.name});
  final String id;
  final String yearId;
  String name;
  Map<String, dynamic> toJson() => {'id': id, 'yearId': yearId, 'name': name};
  static ArchiveSection fromJson(Map<String, dynamic> j) => ArchiveSection(id: j['id'], yearId: j['yearId'], name: j['name']);
}

/// ربط نموذج الإكسل: الورقة وصف العناوين، وكل حقل بأي عمود (-1 = ما موجود).
class TemplateMap {
  TemplateMap({this.file = '', this.sheet = 0, this.headerRow = 0, Map<String, int>? cols, this.lines, this.keep = ''}) : cols = cols ?? {};
  String file; // مسار النموذج نسبةً لمجلد الأرشيف
  int sheet;
  int headerRow;
  final Map<String, int> cols; // seq, unit, number, date, subject, kind, fileRef

  /// العمود ← حقوله بترتيبها (قد يختار المستخدم حقلين لعمود واحد: «اسم الإضبارة ورقمها»).
  Map<int, List<String>> get byColumn {
    final out = <int, List<String>>{};
    for (final f in {...templateFields.keys, ...cols.keys}) {
      final c = cols[f];
      if (c != null && c >= 0) (out[c] ??= []).add(f);
    }
    return out;
  }

  /// أعلى الورقة كما اختاره المستخدم: الحقل ← السطر («» = لا يُنقل). null = كما يعرفه البرنامج من النموذج.
  final Map<String, String>? lines;

  /// السجل القديم نفسه يُكتب فيه كما هو (عنوانه وتواقيعه): «رقم الإضبارة|اسمها|سنتها» وقت إضافته. فارغ = نموذج عادي.
  /// نموذج تختاره للسنة يغلبه ([templateFor]).
  String keep;
  Map<String, dynamic> toJson() =>
      {'file': file, 'sheet': sheet, 'headerRow': headerRow, 'cols': cols, if (lines != null) 'lines': lines, if (keep.isNotEmpty) 'keep': keep};
  static TemplateMap fromJson(Map<String, dynamic>? j) => j == null
      ? TemplateMap()
      : TemplateMap(
          file: j['file'] ?? '',
          sheet: j['sheet'] ?? 0,
          headerRow: j['headerRow'] ?? 0,
          cols: {for (final e in ((j['cols'] as Map?) ?? {}).entries) '${e.key}': (e.value as num).toInt()},
          keep: '${j['keep'] ?? ''}',
          lines: j['lines'] is Map ? {for (final e in (j['lines'] as Map).entries) '${e.key}': '${e.value}'} : null);
}

/// الحقول الي ممكن تنربط بأعمدة النموذج.
const templateFields = {
  'seq': 'التسلسل',
  'unit': 'اسم الوحدة (الدائرة التي أنشأت الوثيقة)',
  'number': 'رقم الوثيقة',
  'date': 'تاريخ الوثيقة',
  'subject': 'موضوع الوثيقة',
  'grade': 'الصنف',
  'folderName': 'اسم الإضبارة',
  'fileRef': 'رقم الإضبارة',
  'ownUnit': 'اسم الوحدة الكامل (من المرجع)',
  'year': 'السنة',
  'section': 'القسم',
  'inRef': 'رقم الوارد',
  'docKind': 'صادرة / واردة',
  'kind': 'الملاحظات (نوع الصادر إذا لم يكن عادياً)',
};

class ArchiveFolder {
  ArchiveFolder({required this.id, required this.sectionId, required this.name, required this.number, TemplateMap? template})
      : template = template ?? TemplateMap();
  final String id;
  String sectionId; // يتغير فقط من renameFolder (مجلدها ينتقل معها)
  String name;
  String number; // مثل «٤٥/٢» بترتيب الورقة
  TemplateMap template;
  Map<String, dynamic> toJson() => {'id': id, 'sectionId': sectionId, 'name': name, 'number': number, 'template': template.toJson()};
  static ArchiveFolder fromJson(Map<String, dynamic> j) => ArchiveFolder(
      id: j['id'], sectionId: j['sectionId'], name: j['name'], number: j['number'] ?? '', template: TemplateMap.fromJson(j['template']));
}

class ArchiveDoc {
  ArchiveDoc({
    required this.id,
    required this.folderId,
    required this.kind,
    this.number = '',
    this.fileRef = '',
    this.date = '',
    this.subject = '',
    this.unit = '',
    this.grade = '',
    this.gradeText = '',
    this.inRef = '',
    this.series = '',
    Set<String>? okDups,
    this.attachNames,
    Map<String, String>? readVals,
    List<String>? pages,
    this.status = DocStatus.pending,
    Set<String>? doubts,
    required this.createdAt,
    this.approvedAt,
    this.deletedAt,
    this.editedAt,
    this.returnedAt,
    Map<String, String>? cells,
    Map<String, String>? was,
    this.src = '',
  })  : pages = pages ?? [],
        was = was ?? {},
        cells = cells ?? {},
        okDups = okDups ?? {},
        readVals = readVals ?? {},
        doubts = doubts ?? {};
  final String id;
  String folderId;
  DocKind kind;
  String number, fileRef, date, subject, unit;

  /// درجة التصنيف (أ/ب/ج) للفهرس، و[gradeText] الكلمة الي انقرت من مكانها بالكتاب (للتعلم).
  String grade, gradeText;

  /// بالواردة: رقم الوارد المكتوب باليد جنب رقم الاضبارة (فوق الكتاب).
  String inRef;

  /// بالصادرة: سلسلة الترقيم ('' عادي، سري، سري للغاية، سري وشخصي). نفس الرقم بسلسلة ثانية مو تكرار.
  String series;

  /// وثائق أكّد المستخدم إنها مو مكررة ويا هذي (نفس الرقم بس كتابين مختلفين).
  final Set<String> okDups;

  /// المرفقات حسب ما مكتوب بالكتاب الأصلي («المرفقات: (١) براءة ذمة»)، null = ما انقرى.
  List<String>? attachNames;

  /// الي قراه البرنامج أول مرة (قبل تصحيحك): منه يتعلم وقت الاعتماد شنو صححت.
  Map<String, String> readVals;

  /// الصفحات (نسبةً لمجلد الأرشيف). الأولى = الأساسية، والباقي مرفقات.
  final List<String> pages;

  /// صور تبدّلت (تدوير أو تراجع): بصمة السابقة ← بصمة بديلها، وفارغ = أُزيلت. منها يعرف الجهاز الآخر أن ما عنده
  /// نسخة قديمة من الصفحة نفسها، لا مرفق إضافي.
  final Map<String, String> was;
  DocStatus status;

  /// الحقول المشكوك بيها (تحتاج مراجعة قبل الاعتماد).
  final Set<String> doubts;
  final DateTime createdAt;
  DateTime? approvedAt;
  DateTime? deletedAt;

  /// آخر تعديل لحقولها (رقم، موضوع، نوع، صنف، اضبارة، سلسلة، مرفق): المزامنة تعرف الأحدث بيه
  /// (قبل: التعديل بعد الاعتماد ما ينتقل للجهاز الثاني).
  DateTime? editedAt;

  /// آخر مرة أُرجعت فيها من الترحيل إلى المراجعة (حتى لا ترحّلها المزامنة من جديد من الجهاز الآخر).
  DateTime? returnedAt;

  /// خانات سجل قديم أو ممتلئ لا يعرفها البرنامج (عنوان العمود ← المكتوب): تُكتب في العمود نفسه من أي نموذج فيه هذا العنوان.
  Map<String, String> cells;

  /// الإضافة التي جاءت بها (سجل ممتلئ)، فارغ = أُدخلت مباشرة.
  String src;

  /// كل حقولها من [o] إلا الصور (التراجع عن تعديل).
  void take(ArchiveDoc o) {
    folderId = o.folderId;
    kind = o.kind;
    number = o.number;
    fileRef = o.fileRef;
    date = o.date;
    subject = o.subject;
    unit = o.unit;
    grade = o.grade;
    gradeText = o.gradeText;
    inRef = o.inRef;
    series = o.series;
    okDups
      ..clear()
      ..addAll(o.okDups);
    attachNames = o.attachNames;
    readVals = o.readVals;
    status = o.status;
    doubts
      ..clear()
      ..addAll(o.doubts);
    approvedAt = o.approvedAt;
    deletedAt = o.deletedAt;
    editedAt = o.editedAt;
    returnedAt = o.returnedAt;
    cells = o.cells;
    src = o.src;
  }

  bool get isDeleted => deletedAt != null;
  Map<String, dynamic> toJson() => {
        'id': id,
        'folderId': folderId,
        'kind': kind.key,
        'number': number,
        'fileRef': fileRef,
        'date': date,
        'subject': subject,
        'unit': unit,
        'grade': grade,
        'gradeText': gradeText,
        'inRef': inRef,
        if (series.isNotEmpty) 'series': series,
        if (okDups.isNotEmpty) 'okDups': okDups.toList(),
        'attachNames': attachNames,
        'readVals': readVals,
        'pages': pages,
        'status': status.name,
        'doubts': doubts.toList(),
        'createdAt': createdAt.toIso8601String(),
        'approvedAt': approvedAt?.toIso8601String(),
        'deletedAt': deletedAt?.toIso8601String(),
        if (editedAt != null) 'editedAt': editedAt!.toIso8601String(),
        if (returnedAt != null) 'returnedAt': returnedAt!.toIso8601String(),
        if (cells.isNotEmpty) 'cells': cells,
        if (src.isNotEmpty) 'src': src,
        if (was.isNotEmpty) 'was': was,
      };
  static ArchiveDoc fromJson(Map<String, dynamic> j) => ArchiveDoc(
        id: j['id'],
        folderId: j['folderId'],
        kind: DocKindName.parse(j['kind']),
        number: j['number'] ?? '',
        fileRef: j['fileRef'] ?? '',
        date: j['date'] ?? '',
        subject: j['subject'] ?? '',
        unit: j['unit'] ?? '',
        grade: j['grade'] ?? '',
        gradeText: j['gradeText'] ?? '',
        inRef: j['inRef'] ?? '',
        series: j['series'] ?? '',
        okDups: {for (final x in (j['okDups'] as List? ?? const [])) '$x'},
        attachNames: j['attachNames'] == null ? null : [for (final x in j['attachNames'] as List) '$x'],
        readVals: {for (final e in ((j['readVals'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'},
        pages: [for (final p in (j['pages'] as List? ?? [])) '$p'],
        status: j['status'] == 'approved' ? DocStatus.approved : DocStatus.pending,
        doubts: {for (final d in (j['doubts'] as List? ?? [])) '$d'},
        createdAt: DateTime.parse(j['createdAt']),
        approvedAt: j['approvedAt'] == null ? null : DateTime.parse(j['approvedAt']),
        deletedAt: j['deletedAt'] == null ? null : DateTime.parse(j['deletedAt']),
        editedAt: j['editedAt'] == null ? null : DateTime.tryParse('${j['editedAt']}'),
        returnedAt: j['returnedAt'] == null ? null : DateTime.tryParse('${j['returnedAt']}'),
        cells: {for (final e in ((j['cells'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
        src: '${j['src'] ?? ''}',
        was: {for (final e in ((j['was'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
      );
}

/// وحدة بالمرجع: الاسم الرسمي ورموزه واختصاراته.
class RefUnit {
  RefUnit({required this.id, required this.name, List<String>? codes}) : codes = codes ?? [];
  final String id;
  String name;
  final List<String> codes;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'codes': codes};
  static RefUnit fromJson(Map<String, dynamic> j) => RefUnit(id: j['id'], name: j['name'], codes: [for (final c in (j['codes'] as List? ?? [])) '$c']);
}

class LogEntry {
  LogEntry(this.at, this.action, this.details);
  final DateTime at;
  final String action, details;
  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 'action': action, 'details': details};
  static LogEntry fromJson(Map<String, dynamic> j) => LogEntry(DateTime.parse(j['at']), j['action'], j['details'] ?? '');
}

/// تشابه مع وثيقة سابقة.
class DuplicateHit {
  DuplicateHit(this.doc, this.reason);
  final ArchiveDoc doc;
  final String reason;
}

class ArchiveStore {
  ArchiveStore(this.root);

  /// مجلد الأرشيف الرئيسي.
  final Directory root;
  final years = <ArchiveYear>[];
  final sections = <ArchiveSection>[];
  final folders = <ArchiveFolder>[];
  final docs = <ArchiveDoc>[];
  final units = <RefUnit>[];
  final log = <LogEntry>[];

  /// اسم وحدة المستخدم (الجهة الصادرة) — يتغير من الإعدادات.
  String ownUnit = '';

  /// اسم وحدتي لسنة معيّنة (مثل السنين القديمة ٢٠١٥-٢٠١٩: الاسم المكتوب بسجلاتها، ثابت ما يتغير).
  /// السنة الي ما إلها اسم خاص: [ownUnit].
  Map<String, String> get yearUnits =>
      {for (final e in ((extra['yearUnits'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'}..removeWhere((_, v) => v.trim().isEmpty);

  String ownUnitOfYear(int year) => yearUnits['$year'] ?? ownUnit;
  String ownUnitFor(ArchiveFolder f) => ownUnitOfYear(yearOf(sectionOf(f)).year);

  /// يثبّت اسم وحدتي لسنة (فارغ = يرجع للاسم العام). الصادرة بهالسنة الي بيها الاسم القديم تتحدّث. يرجع عددها.
  int setYearUnit(int year, String name) {
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    final old = ownUnitOfYear(year).trim();
    final m = Map<String, dynamic>.from((extra['yearUnits'] as Map?) ?? const {});
    if (name.isEmpty) {
      m.remove('$year');
    } else {
      m['$year'] = name;
    }
    extra['yearUnits'] = m;
    final now = ownUnitOfYear(year).trim();
    if (old.isEmpty || arabicKey(old) == arabicKey(now)) return 0;
    var n = 0;
    final ids = {for (final f in folders) if (sections.any((x) => x.id == f.sectionId) && yearOf(sectionOf(f)).year == year) f.id};
    for (final d in docs) {
      if (d.kind == DocKind.outgoing && arabicKey(d.unit) == arabicKey(old) && ids.contains(d.folderId)) {
        d.unit = now;
        n++;
      }
    }
    _log('اسم الوحدة لسنة $year', now);
    return n;
  }

  /// كم جزء برقم الاضبارة بالعدد (مثل «٤٥/٢» = 2).
  int fileRefParts = 2;

  /// معلومات إضافية تحفظها الأجزاء الثانية (مواضع القراءة، أشكال الأرقام المتعلمة...).
  final extra = <String, dynamic>{};

  static const trashDays = 30;

  File get _dbFile => File('${root.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json');

  static Future<ArchiveStore> open(Directory root) async {
    final s = ArchiveStore(root);
    await root.create(recursive: true);
    final f = s._dbFile;
    if (await f.exists()) {
      // الملف تلف (مثلاً القرص امتلى وقت الحفظ): نفتح النسخة السابقة بدل ما ينقفل الأرشيف
      Map<String, dynamic> j;
      try {
        j = readArchiveJson(await f.readAsString());
      } catch (e) {
        final bak = File('${f.path}.bak');
        if (!await bak.exists()) rethrow;
        j = readArchiveJson(await bak.readAsString());
        s.recovered = true;
        await f.copy('${f.path}.broken_${DateTime.now().millisecondsSinceEpoch}');
      }
      s.years.addAll([for (final x in j['years'] ?? []) ArchiveYear.fromJson(x)]);
      s.sections.addAll([for (final x in j['sections'] ?? []) ArchiveSection.fromJson(x)]);
      s.folders.addAll([for (final x in j['folders'] ?? []) ArchiveFolder.fromJson(x)]);
      s.docs.addAll([for (final x in j['docs'] ?? []) ArchiveDoc.fromJson(x)]);
      s.units.addAll([for (final x in j['units'] ?? []) RefUnit.fromJson(x)]);
      s.log.addAll([for (final x in j['log'] ?? []) LogEntry.fromJson(x)]);
      s.ownUnit = j['ownUnit'] ?? '';
      s.fileRefParts = j['fileRefParts'] ?? 2;
      s.extra.addAll((j['extra'] as Map<String, dynamic>?) ?? {});
      for (final e in ((j['sums'] as Map?) ?? const {}).entries) {
        s.sums[_sumKey('${e.key}')] = '${e.value}';
      }
      s._localizePaths();
      await s._recoverRename();
      // أرشيف من إصدار سابق: ما فيه الآن هو الأصل، والتغيير من الآن يُختم بوقته
      if (s.extra['at'] is! Map) stampChanges(s);
    } else {
      s.extra['at'] = <String, dynamic>{};
    }
    return s;
  }

  /// الأرشيف انسخ من جهاز ثاني (كيبل/هارد) بنظام ثاني: مسارات الصفحات والنماذج تتحول لفاصل هذا الجهاز
  /// (الهاتف «/» والويندوز «\»)، حتى الصور والنماذج تنفتح وترتيب الملفات ما يتلخبط.
  void _localizePaths() {
    final sep = Platform.pathSeparator;
    String fix(String p) => p.replaceAll(RegExp(r'[\\/]+'), sep);
    // صورة داخل zip: مسار الـ zip بفاصل الجهاز، واسمها داخله دائماً «/»
    String fixPage(String p) {
      if (!isZipRef(p)) return fix(p);
      final (z, e) = splitZipRef(p);
      return '${fix(z)}$zipMark${e.replaceAll(RegExp(r'[\\/]+'), '/')}';
    }

    for (final d in docs) {
      for (var i = 0; i < d.pages.length; i++) {
        d.pages[i] = fixPage(d.pages[i]);
      }
    }
    for (final f in folders) {
      if (f.template.file.isNotEmpty) f.template.file = fix(f.template.file);
    }
    for (final k in ['gradeTemplates', 'bookTemplates']) {
      final m = extra[k];
      if (m is! Map) continue;
      for (final v in m.values) {
        if (v is Map && v['file'] is String) v['file'] = fix(v['file'] as String);
      }
    }
    for (final y in extra['yearGradeTemplates'] is Map ? (extra['yearGradeTemplates'] as Map).values : const []) {
      for (final v in y is Map ? y.values : const []) {
        if (v is Map && v['file'] is String) v['file'] = fix(v['file'] as String);
      }
    }
    if (extra['coverTemplate'] is String) extra['coverTemplate'] = fix(extra['coverTemplate'] as String);
    final it = extra['indexTemplates'];
    if (it is Map) {
      for (final k in it.keys.toList()) {
        if (it[k] is String) it[k] = fix(it[k] as String);
      }
    }
  }

  /// يحفظ بأمان: ملف مؤقت ثم استبدال، ونسخة من السابق (حتى انقطاع الكهرباء ما يتلف الأرشيف).
  /// بيانات الأرشيف انفتحت من النسخة السابقة (الأساسي تالف): ما ننظّف أي ملف «زايد» هالمرة.
  bool recovered = false;

  /// بصمة كل صورة بالأرشيف (الحجم:crc32) بمسارها: الصور صارت ملفات عادية (مو zip بيه فحص)، فصورة تلفت
  /// بمكانها (بايت تغيّر، انقصت، صارت أصفار) تنعرف وترجع سليمة من نسخة نيكسا، والنسخة ما ينكتب فوقها التالف.
  final Map<String, String> sums = {};
  static String _sumKey(String ref) => ref.replaceAll(RegExp(r'[\\/]+'), '/');
  static String sumOf(List<int> b) => '${b.length}:${ZipBox.crc32(b).toRadixString(16)}';

  /// صورة الأرشيف [ref] مطابقة لبصمتها؟ null = ما إلها بصمة (صورة من إصدار قديم).
  bool? pageOk(String ref, List<int> b) {
    final w = sums[_sumKey(ref)];
    return w == null ? null : w == sumOf(b);
  }

  void _setSum(String ref, List<int> b) => sums[_sumKey(ref)] = sumOf(b);

  /// ينادى بعد كل حفظ ناجح (النسخة المتزامنة داخل نيكسا تتحدث).
  void Function()? onSaved;

  /// التراجع: ينادى داخل قفل الحفظ بعد كل حفظ، و[onGone] قبل أن تُمسح صورة لم تعد لأي كتاب (مسارها ومحتواها).
  Future<void> Function()? afterSave;
  Future<void> Function(String ref, Uint8List bytes)? onGone;
  final _gone = <String>{};

  /// الحفظ القادم جاء من دمج جهاز آخر أو استعادة: ليس عملاً للمستخدم يُتراجع عنه.
  bool mergedNow = false;

  /// بصمة صورة في مكانها (null: من إصدار قديم بلا بصمة).
  String? sumAt(String ref) => sums[_sumKey(ref)];

  /// يحفظ: أول شي الصور تنتقل لمكانها (الكتب المعتمدة لـ zip صنفها ونوعها)، بعدين البيانات،
  /// وآخر شي ينشال الأصل القديم. إذا انطفى الجهاز بأي خطوة: يا القديم يا الجديد سليم، وما يضيع شي.
  Future<void> save() => exclusive(() async {
        // نقل الصور فشل (zip مقفول، قرص ممتلي…): البيانات تنحفظ والصور تبقى بمكانها القديم سليمة،
        // والسبب يبين ([placeIssue]) ويتعاد وحده بكل حفظ جاي. الحفظ نفسه ما يفشل بسببه.
        // صورة مكانها الجديد لساته مأخوذ بصورة ثانية من نفس الكتاب (تبديل/تزحيف أسماء): تمر بمكان وسطي،
        // وبعد ما تنحفظ البيانات ويطلع الي جان بمكانها، دورة ثانية توصلها (ولا صورة تنكتب فوق صورة بأي لحظة)
        for (var round = 0; round < 3; round++) {
          _again = false;
          try {
            await _relocate(docs);
            placeIssue = null;
          } catch (e) {
            if (e is ArchiveCrash) rethrow;
            placeIssue = e is FileSystemException ? 'ملف مقفول أو القرص ممتلي (${e.path ?? ''})' : '$e';
          }
          debugCrash?.call('relocated');
          await _writeDb();
          debugCrash?.call('saved');
          await _flushDrops();
          if (!_again) break;
        }
        // التراجع: ما تغيّر بهذا الحفظ يُسجَّل (لا يوقف الحفظ أبداً)
        try {
          await afterSave?.call();
        } catch (e) {
          if (e is ArchiveCrash) rethrow;
        }
        // التزامن بالخلفية يبدي برّه القفل (لو بدى من داخله، يعبر القفل ويتداخل ويه الحفظ الجاي)
        final cb = onSaved;
        if (cb != null) Zone.root.run(cb);
      });

  bool _again = false;
  String get movingDir => _sep('.nexa_archive', 'moving');

  /// للاختبار بس: انقطاع (إطفاء) بنقطة من الحفظ. null بالبرنامج.
  static void Function(String stage)? debugCrash;

  /// آخر سبب ما انتقلت بيه صور لـ zip الاضبارة (null = كلشي بمكانه).
  String? placeIssue;

  /// كتابة وحدة بالأرشيف بنفس الوقت (الحفظ، كتابة النماذج، والنسخة المتزامنة ما يتداخلون)،
  /// حتى لو المجلد نفسه مفتوح مرتين بالبرنامج. داخلها تكدر تنادي نفسها (ما تعلك)،
  /// والي ينادى بعد ما تخلص (من مؤقت أو رد متأخر) ياخذ دوره مثل غيره.
  Future<T> exclusive<T>(Future<T> Function() f) {
    final key = root.absolute.path, held = Zone.current[_lockKey];
    if (held is _Held && held.on && held.root == key) return f();
    final prev = _tails[key] ?? Future<void>.value(), done = Completer<void>(), mine = _Held(key);
    _tails[key] = done.future;
    _queued++;
    return prev.then((_) => runZoned(f, zoneValues: {_lockKey: mine})).whenComplete(() {
      mine.on = false;
      _queued--;
      if (_tails[key] == done.future) _tails.remove(key);
      done.complete();
    });
  }

  int _queued = 0;

  /// أكو كتابة بالأرشيف شغالة أو بالدور (الحفظ، النماذج، التزامن).
  bool get busy => _queued > 0;

  static final _tails = <String, Future<void>>{};
  static final _lockKey = Object();

  /// بصمات الصور المستخدمة بس (الي انشالت أو تغيّر مكانها ما تبقى).
  Map<String, String> _liveSums() {
    final live = {for (final d in docs) for (final p in d.pages) _sumKey(p)};
    sums.removeWhere((k, _) => !live.contains(k));
    return sums;
  }

  Future<void> _writeDb() async {
    final f = _dbFile;
    await f.parent.create(recursive: true);
    stampChanges(this);
    // أرشيف كبير (سنوات كثيرة): الترميز بخيط منفصل حتى لا تتوقف الشاشة
    final json = toJson();
    final (data, crc) = docs.length < 4000 ? archiveJsonBytes(json) : await _encodeApart(json);
    final last = _lastDb;
    // لم يتغير شيء منذ آخر كتابة، والملف كما تركناه: لا يُكتب مرة أخرى (الحفظ الواحد يمر من هنا مرتين)
    if (last != null && last.$1 == crc && last.$2 == data.length) {
      final st = await f.stat();
      if (st.type == FileSystemEntityType.file && st.size == data.length && st.modified == last.$3) {
        // النسخة السابقة تصير مثل الحالية: لو تلف الملف لا يضيع حتى آخر تغيير
        if (!_bakSame) {
          await f.copy('${f.path}.bak');
          _bakSame = true;
        }
        return;
      }
    }
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(data, flush: true);
    if (await f.exists()) await f.copy('${f.path}.bak');
    await ZipBox.replace(tmp, f.path);
    _lastDb = (crc, data.length, (await f.stat()).modified);
    _bakSame = false;
  }

  static Future<(Uint8List, int)> _encodeApart(Map<String, dynamic> json) => Isolate.run(() => archiveJsonBytes(json));

  /// ما كُتب آخر مرة: بصمته وحجمه ووقت ملفه.
  (int, int, DateTime)? _lastDb;
  bool _bakSame = false;

  /// بيانات الأرشيف كما تُكتب. [docsToo] = false: الأسماء والنماذج والإعدادات فقط (بلا الوثائق والسجل).
  Map<String, dynamic> toJson({bool docsToo = true}) => {
      'version': 1,
      'years': [for (final x in years) x.toJson()],
      'sections': [for (final x in sections) x.toJson()],
      'folders': [for (final x in folders) x.toJson()],
      'docs': [if (docsToo) for (final x in docs) x.toJson()],
      'units': [for (final x in units) x.toJson()],
      'log': [if (docsToo) for (final x in log) x.toJson()],
      'ownUnit': ownUnit,
      'fileRefParts': fileRefParts,
      'extra': extra,
      'sums': docsToo ? _liveSums() : const <String, String>{},
    };

  /// سجل العمليات: آخر ٢٠٠٠٠ عملية (سنين من الشغل) حتى الحفظ يبقى سريع.
  static const logKept = 20000;
  void _log(String action, String details) {
    log.add(LogEntry(DateTime.now(), action, details));
    if (log.length > logKept + 500) log.removeRange(0, log.length - logKept);
  }

  // ───────── السنوات والأقسام والاضبارات ─────────

  ArchiveYear addYear(int year) {
    if (years.any((y) => y.year == year)) throw StateError('السنة $year موجودة');
    final y = ArchiveYear(id: newId(), year: year);
    years.add(y);
    years.sort((a, b) => b.year.compareTo(a.year));
    _log('إضافة سنة', '$year');
    return y;
  }

  ArchiveSection addSection(String yearId, String name) {
    name = name.trim();
    if (name.isEmpty) throw StateError('اكتب اسم القسم');
    if (sections.any((s) => s.yearId == yearId && arabicKey(s.name) == arabicKey(name))) throw StateError('القسم «$name» موجود في هذه السنة');
    // اسمين مختلفين بس مجلدهم نفس الاسم بالقرص (مثل نقطة بالآخر): ما يختلطون
    final same = sections.where((s) => s.yearId == yearId && safeName(s.name).toLowerCase() == safeName(name).toLowerCase()).firstOrNull;
    if (same != null) throw StateError('القسم «$name» يتطابق مع «${same.name}» في السنة نفسها: غيّر الاسم قليلاً');
    final s = ArchiveSection(id: newId(), yearId: yearId, name: name);
    sections.add(s);
    _log('إضافة قسم', '$name (${yearOf(s).year})');
    return s;
  }

  ArchiveFolder addFolder(String sectionId, String name, String number) {
    // الرقم بس (إذا انكتب ويا الاسم)، والاسم بدون الرقم
    number = folderNumberOnly(plainNumber(number));
    name = stripNumberFromName(name.trim(), number);
    if (name.isEmpty || number.isEmpty) throw StateError('اكتب اسم الإضبارة ورقمها');
    final sec = sections.firstWhere((s) => s.id == sectionId);
    // رقم الاضبارة ما يتكرر بنفس السنة (حتى المطابقة بالرقم ما تلتبس)
    final clash = foldersOfYear(sec.yearId).where((f) => numberKey(f.number) == numberKey(number));
    if (clash.isNotEmpty) throw StateError('رقم الإضبارة ${showNumber(number)} مستخدم لـ «${clash.first.name}» في السنة نفسها');
    final dirName = safeName('$name - $number').toLowerCase();
    final twin = foldersOf(sectionId).where((o) => safeName('${o.name} - ${o.number}').toLowerCase() == dirName).firstOrNull;
    if (twin != null) throw StateError('الإضبارة «$name» ${showNumber(number)} يتطابق مجلدها مع «${twin.name}» ${showNumber(twin.number)}: غيّر الاسم أو الرقم');
    final f = ArchiveFolder(id: newId(), sectionId: sectionId, name: name, number: number);
    folders.add(f);
    _log('إضافة اضبارة', '$name - $number (${sec.name}، ${yearOf(sec).year})');
    return f;
  }

  ArchiveYear yearOf(ArchiveSection s) => years.firstWhere((y) => y.id == s.yearId);
  ArchiveSection sectionOf(ArchiveFolder f) => sections.firstWhere((s) => s.id == f.sectionId);
  ArchiveFolder folderOf(ArchiveDoc d) => folders.firstWhere((f) => f.id == d.folderId);
  Iterable<ArchiveSection> sectionsOf(String yearId) => sections.where((s) => s.yearId == yearId);
  Iterable<ArchiveFolder> foldersOf(String sectionId) => folders.where((f) => f.sectionId == sectionId);
  Iterable<ArchiveFolder> foldersOfYear(String yearId) {
    final ids = {for (final s in sectionsOf(yearId)) s.id};
    return folders.where((f) => ids.contains(f.sectionId));
  }

  /// اضبارة برقمها بسنة معينة (بالرقم بالضبط، مو بالتشابه).
  ArchiveFolder? folderByNumber(String yearId, String number) {
    final k = numberKey(number);
    if (k.isEmpty) return null;
    for (final f in foldersOfYear(yearId)) {
      if (numberKey(f.number) == k) return f;
    }
    return null;
  }

  /// وصف كامل للاضبارة (يمنع الالتباس بين المتشابهة).
  String describe(ArchiveFolder f) {
    final s = sectionOf(f);
    return '${f.name} — ${showNumber(f.number)} — ${s.name} — ${yearOf(s).year}';
  }

  // ───────── المجلدات ─────────

  String _sep(String a, String b) => '$a${Platform.pathSeparator}$b';

  /// مسار الاضبارة نسبةً للأرشيف: السنة / القسم / الاسم - الرقم
  String folderPath(ArchiveFolder f) {
    final s = sectionOf(f);
    return _sep(_sep('${yearOf(s).year}', safeName(s.name)), safeName('${f.name} - ${f.number}'));
  }

  /// اسم الوثيقة بالاضبارة: رقمها والنوع (وإذا ما عندها رقم بعد: «بدون رقم» + معرّفها).
  /// كتاب بدون مرفقات = ملف بهذا الاسم مباشرة بالاضبارة؛ ويه مرفقات = مجلد بهذا الاسم بيه الأصل والمرفقات.
  String docPath(ArchiveDoc d) {
    // أرقام عربية مثل الوورد (٨١٢) حتى لو انقرى أو انكتب بأرقام إنكليزية
    final base = d.number.trim().isEmpty ? 'بدون رقم ${d.id.substring(0, 6)}' : safeName(indicDigits(d.number));
    // اسم الملف/المجلد = رقم الكتاب بس (إذا تكرر نفس الرقم يصير «(2)»)
    return _sep(folderPath(folderOf(d)), base);
  }

  Directory dir(String rel) => Directory(_sep(root.path, rel));

  Future<void> ensureFolders() async {
    for (final f in folders.toList()) {
      await dir(folderPath(f)).create(recursive: true);
    }
  }

  // ───────── الوثائق ─────────

  /// وثيقة جديدة داخل اضبارة: الصفحات تنسخ لمجلدها (الأصل ما يتغير). تبقى «جديدة» لحد الاعتماد.
  Future<ArchiveDoc> addDoc(ArchiveFolder folder, DocKind kind, List<File> pages,
      {String number = '', String fileRef = '', String date = '', String subject = '', String unit = '', Set<String>? doubts, bool quiet = false}) async {
    final d = ArchiveDoc(
      id: newId(),
      folderId: folder.id,
      kind: kind,
      number: plainNumber(number),
      fileRef: plainNumber(fileRef),
      date: date,
      subject: subject,
      unit: unit.isEmpty && kind == DocKind.outgoing ? ownUnitFor(folder) : unit,
      grade: defaultGrade(folder, kind),
      doubts: doubts,
      createdAt: DateTime.now(),
    );
    docs.add(d);
    if (pages.isNotEmpty) await _storePages(d, pages);
    if (!quiet) _log('إضافة وثيقة ${kind.label}', '${describe(folder)} — ${d.number.isEmpty ? 'بدون رقم' : showNumber(d.number)}');
    return d;
  }

  Future<void> _storePages(ArchiveDoc d, List<File> pages) => exclusive(() async {
        await _stage(d, pages);
        await _relocate([d]);
      });

  /// يضيف صفحات لوثيقة (للدمج من جهاز ثاني) ويرتبها بمكانها.
  Future<void> putPages(ArchiveDoc d, List<File> files) => exclusive(() async {
        await _stage(d, files);
        await _relocate([d]);
      });

  /// صورة بمحتواها في مكان مؤقت داخل الأرشيف (تنتقل إلى مكانها مع الحفظ). يرجع مسارها.
  Future<String> stageBytes(List<int> bytes, String ext) async {
    final rel = _sep(_sep('.nexa_archive', 'staging'), '${newId()}$ext'), f = File(_sep(root.path, rel));
    await f.parent.create(recursive: true);
    await writeFileAtomic(f, bytes);
    return rel;
  }

  /// صور لم تعد لأي كتاب: تُمسح بعد الحفظ.
  void dropPages(List<String> refs) {
    _drops.addAll(refs);
    _gone.addAll(refs);
  }

  /// وثائق تُزال من البيانات (التراجع عن إضافتها).
  void removeDocs(List<ArchiveDoc> gone) {
    noteGoneDocs(this, gone);
    for (final d in gone) {
      dropPages(d.pages);
    }
    final ids = {for (final d in gone) d.id};
    docs.removeWhere((d) => ids.contains(d.id));
    _log('تراجع عن إضافة وثائق', '${gone.length}');
  }

  void note(String action, String details) => _log(action, details);

  /// نسخ الملفات لمكان مؤقت داخل الأرشيف (الأصل ما يتغير)، والترتيب النهائي يسويه [place].
  Future<void> _stage(ArchiveDoc d, List<File> files) async {
    final tmp = dir(_sep('.nexa_archive', 'staging'));
    await tmp.create(recursive: true);
    for (final src in files) {
      final name = '${newId()}${_ext(src.path)}';
      await src.copy(_sep(tmp.path, name));
      d.pages.add(_sep(_sep('.nexa_archive', 'staging'), name));
    }
  }

  static String _ext(String path) {
    final base = path.split(RegExp(r'[\\/]')).last;
    final i = base.lastIndexOf('.');
    return i > 0 ? base.substring(i) : '.jpg';
  }

  // ───────── الكتب المصورة ─────────
  // الكتاب المعتمد: صورته بمجلد باضبارته حسب نوعه وصنفه («كتب مصورة صادرة صنف ج/»، مجلد عادي مو zip:
  // طلب عباس 28 ديسمبر 2026)، بدون مرفقات = «٨١٢.jpg»، ويه مرفقات = مجلد «٨١٢/» بيه «٨١٢.jpg» (الأصل)
  // و«١.jpg»، «٢.jpg»… الجديدة (لحد الاعتماد) والمحذوفة (السلة) بمجلد نيكسا المخفي بالأرشيف.
  // ملفات zip الإصدارات القبلها (v0.3.9x) تنتقل وحدها لمجلدات بأول حفظ (نفس نقل الصور، آمن من الانطفاء).

  static const zipMark = '::';
  static bool isZipRef(String p) => p.contains(zipMark);
  static (String, String) splitZipRef(String p) {
    final i = p.indexOf(zipMark);
    return (p.substring(0, i), p.substring(i + zipMark.length));
  }

  /// مجلد الكتب المصورة بالاضبارة لكل نوع وصنف.
  static String photosDirName(DocKind k, String grade) =>
      'كتب مصورة ${k == DocKind.outgoing ? 'صادرة' : 'واردة'} صنف ${grade.trim().isEmpty ? 'ج' : grade.trim()}';
  static final photosDirPattern = RegExp(r'^كتب مصورة (صادرة|واردة) صنف .+$');

  /// zip الكتب المصورة بالإصدارات القديمة (يتحول لمجلد).
  static String photosZipName(DocKind k, String grade) => '${photosDirName(k, grade)}.zip';
  static final photosZipPattern = RegExp(r'^كتب مصورة (صادرة|واردة) صنف .+\.zip$');

  /// مكان صورة الكتاب المعتمد: (المجلد أو zip القديم، اسمها جوّاه بـ «/») — null للجديدة والسلة.
  static (String, String)? photoSlot(String p) {
    if (isZipRef(p)) return splitZipRef(p);
    if (!p.contains('كتب مصورة ') || p.startsWith('.nexa_archive')) return null; // سريع: الجديدة والسلة
    final parts = p.split(RegExp(r'[\\/]+'));
    for (var i = 1; i < parts.length - 1; i++) {
      if (parts[0] == '.nexa_archive') return null;
      if (photosDirPattern.hasMatch(parts[i]) && !parts[i].endsWith('.zip')) {
        return (parts.sublist(0, i + 1).join(Platform.pathSeparator), parts.sublist(i + 1).join('/'));
      }
    }
    return null;
  }

  String get pendingDir => _sep('.nexa_archive', 'pending');
  String get trashDir => _sep('.nexa_archive', 'trash');
  String get orphansDir => _sep('.nexa_archive', 'orphans');

  /// مجلد الكتب المصورة للكتاب المعتمد (نسبةً للأرشيف).
  String photosDirOf(ArchiveDoc d) => _sep(folderPath(folderOf(d)), photosDirName(d.kind, d.grade));

  /// أصناف الاضبارة الي إلها zip ونموذج: صنف ج دائماً + كل صنف إله نموذج ترحيل + أصناف كتبها.
  Set<String> gradesOf(ArchiveFolder f) {
    // نماذج خاصة بسنة الاضبارة: صنف انضاف إلها بس، أو صنف جديد «للسنين الجاية» (مو إلها: noGradeMark)
    final mine = (((extra['yearGradeTemplates'] as Map?) ?? const {})['${yearOf(sectionOf(f)).year}'] as Map?) ?? const {};
    bool off(String g) => mine[g] is Map && (mine[g] as Map)['file'] == noGradeMark;
    return {
      'ج',
      for (final k in ((extra['gradeTemplates'] as Map?) ?? const {}).keys)
        if (!off('$k')) '$k',
      for (final k in mine.keys)
        if (!off('$k')) '$k',
      for (final d in approvedOf(f)) d.grade.isEmpty ? 'ج' : d.grade,
    };
  }

  /// علامة بنماذج السنة: هذا الصنف مو لهاي السنة (انضاف للسنين الجاية بس).
  static const noGradeMark = '__none__';

  /// مجلدات الكتب المصورة المطلوبة بالاضبارة (تنسوي فارغة إذا ماكو، حتى تبين للمستخدم من أول يوم).
  Set<String> photoDirsOf(ArchiveFolder f) => {
        for (final g in gradesOf(f))
          for (final k in DocKind.values) _sep(folderPath(f), photosDirName(k, g)),
      };

  Future<void> ensurePhotoDirs(ArchiveFolder f) async {
    final want = photoDirsOf(f);
    for (final z in want) {
      final d = dir(z);
      if (!await d.exists()) await d.create(recursive: true);
    }
    // مجلد كتب صنف/نوع ما بقى إله كتاب ولا نموذج (الكتاب انتقل، تغيّر صنفه، أو انحذف) وهو فارغ: ينشال
    try {
      final fd = dir(folderPath(f));
      final keep = {for (final z in want) dir(z).path};
      await for (final e in fd.entries()) {
        if (e is! Directory || keep.contains(e.path)) continue;
        if (!photosDirPattern.hasMatch(e.uri.pathSegments.where((x) => x.isNotEmpty).last)) continue;
        if (await e.entries(recursive: true).any((x) => x is File)) continue;
        await e.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// ملف الصورة للعرض والقراءة: الصورة المفتوحة مباشرة، والي داخل zip تنفتح بنسخة مؤقتة.
  /// غير موجودة = ملف مو موجود (الي يناديها يتأكد بـ exists).
  Future<File> pageFile(String ref) async {
    if (!isZipRef(ref)) {
      final f = File(_sep(root.path, ref));
      if (recover == null) return f;
      if (await f.exists()) {
        final st = await f.stat();
        final key = '$ref|${st.size}|${st.modified.microsecondsSinceEpoch}';
        if (st.size > 0 && _okFiles.contains(key)) return f;
        final b = await f.readAsBytes();
        if (b.isNotEmpty && pageOk(ref, b) != false) {
          if (_okFiles.length > 5000) _okFiles.clear();
          _okFiles.add(key);
          return f;
        }
      }
      // ضايعة أو تالفة: ترجع من نسخة نيكسا لمكانها قبل العرض
      final got = await pageBytes(ref, heal: false);
      if (got != null) await _healPage(ref, got);
      return f;
    }
    final (z, e) = splitZipRef(ref);
    final zip = File(_sep(root.path, z));
    final ext = _ext(e);
    final cache = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}nexa_pages');
    final missing = File('${cache.path}${Platform.pathSeparator}missing$ext');
    if (await zip.exists()) {
      final st = await zip.stat();
      final key = ZipBox.crc32(utf8.encode('${zip.absolute.path}|$e|${st.size}|${st.modified.microsecondsSinceEpoch}')).toRadixString(16);
      final out = File('${cache.path}${Platform.pathSeparator}$key-${e.length}$ext');
      if (await out.exists()) return out;
      final data = await pageBytes(ref);
      if (data == null) return missing;
      await cache.create(recursive: true);
      final tmp = File('${out.path}.nexa_tmp');
      await tmp.writeAsBytes(data, flush: true);
      await tmp.rename(out.path);
      return out;
    }
    final data = await pageBytes(ref);
    if (data == null) return missing;
    await cache.create(recursive: true);
    final out = File('${cache.path}${Platform.pathSeparator}r${ZipBox.crc32(utf8.encode(ref)).toRadixString(16)}$ext');
    await out.writeAsBytes(data, flush: true);
    return out;
  }

  /// صور اتأكدنا منها (المسار|الحجم|وقت التعديل) حتى العرض ما يعيد الفحص كل مرة.
  final _okFiles = <String>{};

  /// صورة ما تنقرا من الجهاز (انمسحت أو تلفت): تنجاب من نسخة نيكسا (يحددها البرنامج).
  Future<List<int>?> Function(String ref)? recover;

  /// [heal]: الصورة الي انجابت من نسخة نيكسا ترجع لمكانها بالجهاز (النقل نفسه ما يحتاجها).
  Future<Uint8List?> pageBytes(String ref, {bool heal = true}) async {
    Uint8List? data, damaged;
    try {
      if (!isZipRef(ref)) {
        final f = File(_sep(root.path, ref));
        if (await f.exists()) data = await f.readAsBytes();
        // صورة صفر بايت (نقل انقطع بالنص، أو كارت خربان): مثل الضايعة، ترجع من نسخة نيكسا
        if (data != null && data.isEmpty) data = null;
        if (data != null) {
          final ok = pageOk(ref, data);
          if (ok == null) {
            _setSum(ref, data); // صورة إصدار قديم: بصمتها من أول قراءة
          } else if (!ok) {
            damaged = data; // تلفت بمكانها: السليمة من نسخة نيكسا
            data = null;
          }
        }
      } else {
        final (z, e) = splitZipRef(ref);
        final zip = File(_sep(root.path, z));
        if (await zip.exists()) data = await ZipBox.read(zip, e);
      }
    } on FormatException {
      data = null; // تالفة: تنجاب من النسخة
    } on FileSystemException {
      data = null;
    }
    if (data != null) return data;
    final got = recover == null ? null : await recover!(ref);
    // النسخة هم ما بيها السليمة: التالفة أحسن من ولا شي (تبين وتنطبع)
    if (got == null || (!isZipRef(ref) && pageOk(ref, got) == false)) return damaged;
    final bytes = Uint8List.fromList(got);
    // ترجع لمكانها بالجهاز (بالقفل، حتى ما تتداخل ويه حفظ)
    // برّه القفل حتى ينتظر دوره (لو انطلب من داخل عملية مقفولة)
    if (heal) Zone.root.run(() => unawaited(_healPage(ref, bytes)));
    return bytes;
  }

  Future<void> _healPage(String ref, Uint8List bytes) => exclusive(() async {
        try {
          if (!isZipRef(ref)) {
            final f = File(_sep(root.path, ref));
            if (await f.exists() && await f.length() > 0 && pageOk(ref, await f.readAsBytes()) != false) return;
            await f.parent.create(recursive: true);
            await writeFileAtomic(f, bytes);
            return;
          }
          final (z, e) = splitZipRef(ref);
          final zip = File(_sep(root.path, z));
          if (await zip.exists()) {
            try {
              final ok = await ZipBox.read(zip, e);
              if (ok != null) return; // انصلحت بغير طريق
            } catch (_) {}
            await ZipBox.update(zip, add: {e: bytes});
          }
        } catch (_) {
          // الـ zip كله تالف: إصلاحه الكامل وقت الفتح من نسخة نيكسا
        }
      });

  Future<bool> pageExists(String ref) async {
    if (!isZipRef(ref)) return File(_sep(root.path, ref)).exists();
    final (z, e) = splitZipRef(ref);
    final zip = File(_sep(root.path, z));
    if (!await zip.exists()) return false;
    try {
      return (await ZipBox.list(zip)).any((x) => x.name == e);
    } catch (_) {
      return false;
    }
  }

  /// الأسماء المستخدمة داخل كل مجلد كتب مصورة: المجلد ← الاسم ← معرّف الكتاب.
  Map<String, Map<String, String>> _zipUse() {
    final use = <String, Map<String, String>>{};
    for (final d in docs) {
      for (final p in d.pages) {
        final slot = photoSlot(p);
        if (slot == null) continue;
        use.putIfAbsent(slot.$1, () => {})[slot.$2] = d.id;
      }
    }
    // اسم قديم بانتظار الشيل محجوز: البيانات على القرص لساتها تأشر عليه لحد ما ينحفظ الجديد،
    // فإذا كتاب ثاني أخذه وانطفى الجهاز قبل الحفظ، الكتاب القديم يطلع بصورة غيره
    for (final p in _drops) {
      final slot = photoSlot(p);
      if (slot == null) continue;
      use.putIfAbsent(slot.$1, () => {}).putIfAbsent(slot.$2, () => '');
    }
    return use;
  }

  /// المكان المطلوب لصفحات الوثيقة. [use] الأسماء المأخوذة بكل zip (من غير هذي الوثيقة).
  List<String> layoutFor(ArchiveDoc d, [Map<String, Map<String, String>>? use]) {
    use ??= _zipUse();
    if (d.isDeleted || d.status != DocStatus.approved) {
      final dirRel = d.isDeleted ? trashDir : pendingDir;
      return [
        for (var i = 0; i < d.pages.length; i++)
          !isZipRef(d.pages[i]) && d.pages[i].startsWith('$dirRel${Platform.pathSeparator}')
              ? d.pages[i]
              : _sep(dirRel, '${d.id}-$i-${newId().substring(0, 6)}${_ext(d.pages[i])}'),
      ];
    }
    final z = photosDirOf(d);
    // أسماء كتب ثانية (بالبادئة: «٨١٢» محجوز إذا أكو «٨١٢.jpg» أو «٨١٢/…»)، وأسماء قديمة بانتظار الشيل (بالضبط)
    final taken = <String>{
      for (final e in (use[z] ?? const <String, String>{}).entries)
        if (e.value != d.id && e.value != '') e.key,
    };
    final dropped = <String>{
      for (final e in (use[z] ?? const <String, String>{}).entries)
        if (e.value == '') e.key,
    };
    final num = d.number.trim().isEmpty ? 'الكتاب' : safeName(indicDigits(d.number));
    bool free(String base) => !taken.any((k) => k.startsWith('$base.') || k.startsWith('$base/') || k == base);
    // المرفق الي رقمه نفس رقم الكتاب (كتاب ٢ ومرفقه الثاني) ما ياخذ نفس الاسم: يصير «مرفق ٢»
    String att(int i) => indicDigits('$i') == num ? 'مرفق ${indicDigits('$i')}' : indicDigits('$i');
    List<String> namesFor(String base) => d.pages.length <= 1
        ? [for (final p in d.pages) '$base${_ext(_entryOf(p))}']
        : [for (var i = 0; i < d.pages.length; i++) '$base/${i == 0 ? num : att(i)}${_ext(_entryOf(d.pages[i]))}'];
    var base = num;
    var n = 2;
    while (!free(base) || namesFor(base).any(dropped.contains)) {
      base = '$num ($n)';
      n++;
    }
    return [for (final e in namesFor(base)) _sep(z, e.replaceAll('/', Platform.pathSeparator))];
  }

  static String _entryOf(String p) => isZipRef(p) ? splitZipRef(p).$2 : p;

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// إصلاح خطأ v0.3.90: كتاب رقمه صغير (١، ٢…) ويه مرفقات بقدر رقمه، صورة الأصل والمرفق اخذن نفس الاسم
  /// داخل الـ zip ووحدة مسحت الثانية. [lost] يدوّر على الصورة الضايعة (الوثيقة، رقم الصفحة) ← بايتاتها.
  /// الي يلگاها ترجع بمكانها؛ الي ما يلگاها: الصفحة المكررة تنشال (الصورة الباقية تبقى) والكتاب يرجع بالقائمة.
  Future<List<ArchiveDoc>> repairDuplicatePages(Future<List<int>?> Function(ArchiveDoc d, int page) lost) => exclusive(() => _repairDuplicatePages(lost));

  Future<List<ArchiveDoc>> _repairDuplicatePages(Future<List<int>?> Function(ArchiveDoc d, int page) lost) async {
    final hurt = <ArchiveDoc>[];
    for (final d in docs.toList()) {
      if (d.pages.toSet().length == d.pages.length) continue;
      // الصورة الباقية بالـ zip هي آخر صفحة انكتبت بالاسم؛ الي قبلها ضاعت
      final lastAt = <String, int>{};
      for (var i = 0; i < d.pages.length; i++) {
        lastAt[d.pages[i]] = i;
      }
      final fixed = <String>[];
      var missing = false;
      for (var i = 0; i < d.pages.length; i++) {
        final p = d.pages[i];
        if (lastAt[p] == i) {
          fixed.add(p);
          continue;
        }
        final data = await lost(d, i);
        if (data == null) {
          missing = true;
          continue;
        }
        final tmp = dir(_sep('.nexa_archive', 'staging'));
        await tmp.create(recursive: true);
        final name = 'fix_${d.id}_${i}_${newId().substring(0, 6)}${_ext(_entryOf(p))}';
        await writeFileAtomic(File(_sep(tmp.path, name)), data);
        fixed.add(_sep(_sep('.nexa_archive', 'staging'), name));
      }
      d.pages
        ..clear()
        ..addAll(fixed);
      if (missing) hurt.add(d);
      _log('إصلاح صور كتاب', '${showNumber(d.number)}: ${missing ? 'صورة ما انلگت' : 'رجعت الصورة'}');
    }
    return hurt;
  }

  /// يرتب ملفات الوثيقة بمكانها (بعد الإضافة، إضافة مرفق، تغيير الرقم/النوع/الصنف/الاضبارة، الاعتماد).
  Future<void> place(ArchiveDoc d) => exclusive(() => _relocate([d]));

  /// الأصل القديم بعد ما انسخ لمكانه الجديد: ينشال بعد حفظ البيانات (مو قبل).
  final _drops = <String>{};

  /// ينقل صفحات الوثائق الي بغير مكانها: النسخ للمكان الجديد أول (كل zip مرة وحدة)، والمسارات تتحدث،
  /// والأصل يبقى لحد ما تنحفظ البيانات ([_flushDrops]).
  Future<void> _relocate(Iterable<ArchiveDoc> list) async {
    final use = _zipUse();
    final plan = <(ArchiveDoc, int, String, String)>[]; // الوثيقة، الصفحة، من، إلى
    for (final d in list) {
      if (d.pages.isEmpty) continue;
      // صفحتين بنفس المكان (خطأ v0.3.90): ما تنتقل لحد ما يصلحها [repairDuplicatePages] (حتى ما تنسخ صورة وحدة مرتين)
      if (d.pages.toSet().length != d.pages.length) continue;
      // الأسماء القديمة لهذي الوثيقة تبقى محجوزة لحد ما تنشال (حتى ما ياخذها كتاب ثاني وتنمسح بعدين)
      final List<String> want;
      try {
        want = layoutFor(d, use);
      } catch (_) {
        continue; // وثيقة بيانات اضبارتها ناقصة (ملف تالف): تبقى صورها بمكانها، والباقي يكمل
      }
      for (final w in want) {
        final slot = photoSlot(w);
        if (slot != null) use.putIfAbsent(slot.$1, () => {})[slot.$2] = d.id;
      }
      if (_sameList(want, d.pages)) continue;
      // أمان: صورتين بنفس الاسم = وحدة تمسح الثانية. ما ينقل الوثيقة أبداً بهالحالة
      if (want.toSet().length != want.length) continue;
      for (var i = 0; i < d.pages.length; i++) {
        if (d.pages[i] != want[i]) plan.add((d, i, d.pages[i], want[i]));
      }
    }
    if (plan.isEmpty) return;
    // المكان الجديد لساته عليه صورة (بالبيانات المحفوظة): ما ينكتب فوقها، تروح لمكان وسطي هالدورة
    Set<String>? busy; // يتحسب بس إذا أكو نقل لمجلد الكتب (الجديدة والسلة أسماءها جديدة دائماً)
    for (var k = plan.length - 1; k >= 0; k--) {
      final (d, i, from, to) = plan[k];
      if (to == from || photoSlot(to) == null) continue;
      busy ??= {for (final d in docs) ...d.pages, ..._drops};
      if (!busy.contains(to)) continue;
      if (from.startsWith('$movingDir${Platform.pathSeparator}')) {
        plan.removeAt(k); // بالمكان الوسطي من قبل: تبقى لحد ما يفرغ مكانها (الحفظ الجاي)
        continue;
      }
      plan[k] = (d, i, from, _sep(movingDir, '${d.id}-$i-${newId().substring(0, 6)}${_ext(to)}'));
      _again = true;
    }
    if (plan.isEmpty) return;
    Object? err;
    StackTrace? st;
    final done = <(ArchiveDoc, int, String, String)>[];
    // zip: كل الإضافات لنفس الـ zip بمرة وحدة
    final byZip = <String, List<(ArchiveDoc, int, String, String)>>{};
    for (final m in plan) {
      if (isZipRef(m.$4)) {
        byZip.putIfAbsent(splitZipRef(m.$4).$1, () => []).add(m);
      } else {
        try {
          final data = await pageBytes(m.$3, heal: false);
          if (data == null) continue; // الأصل مو موجود: يبقى مثل ما هو
          final dst = File(_sep(root.path, m.$4));
          await dst.parent.create(recursive: true);
          // ملف بهذا الاسم وضعه المستخدم بنفسه في مجلد الكتب: يُحفظ جانباً ولا يُكتب فوقه
          if (photoSlot(m.$4) != null && await dst.exists() && !_sameBytes(await dst.readAsBytes(), data)) {
            await _keepStray(dst, safeName('${folderOf(m.$1).name} - ${folderOf(m.$1).number}'));
          }
          await writeFileAtomic(dst, data);
          _setSum(m.$4, data);
          done.add(m);
        } catch (e, s) {
          err ??= e;
          st ??= s;
        }
      }
    }
    for (final e in byZip.entries) {
      try {
        final add = <String, Object>{};
        final ok = <(ArchiveDoc, int, String, String)>[];
        for (final m in e.value) {
          final data = await pageBytes(m.$3, heal: false);
          if (data == null) continue;
          add[splitZipRef(m.$4).$2] = data;
          ok.add(m);
        }
        if (add.isEmpty) continue;
        await ZipBox.update(File(_sep(root.path, e.key)), add: add);
        done.addAll(ok);
      } catch (x, s) {
        err ??= x;
        st ??= s;
      }
      debugCrash?.call('placed');
    }
    for (final (d, i, from, to) in done) {
      d.pages[i] = to;
      _drops.add(from);
    }
    if (err != null) Error.throwWithStackTrace(err, st!);
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  File get _renameJournal => File(_sep(_sep(root.path, '.nexa_archive'), 'rename.json'));

  /// تغيير اسم مجلد (اضبارة/قسم) بالقرص: قبلها ينكتب «سجل الحركة»، وبعد ما تنحفظ البيانات بالمسار الجديد ينشال.
  /// إذا انطفى الجهاز بالنص: وقت الفتح [_recoverRename] يرجّع المجلد للمكان الي تعرفه البيانات.
  Future<void> _journaledRename(String from, String to) async {
    await _renameJournal.parent.create(recursive: true);
    await writeFileAtomic(_renameJournal, utf8.encode(jsonEncode({'from': from, 'to': to})));
    // ويندوز: مضاد الفيروسات أو نسخ ملف قد يمسك المجلد لحظة، فيُعاد قليلاً قبل الحكم بأنه مفتوح
    for (var i = 0;; i++) {
      try {
        await dir(from).rename(dir(to).path);
        return;
      } on FileSystemException {
        if (i < 6 && await dir(from).exists()) {
          await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
          continue;
        }
        try {
          await _renameJournal.delete();
        } catch (_) {}
        rethrow;
      }
    }
  }

  Future<void> _commitRename() async {
    await _writeDb();
    try {
      if (await _renameJournal.exists()) await _renameJournal.delete();
    } catch (_) {}
  }

  /// وقت الفتح: حركة مجلد ما كملت (انطفاء بين تغيير الاسم وحفظ البيانات) ترجع للمكان الي بالبيانات.
  Future<void> _recoverRename() async {
    final j = _renameJournal;
    if (!await j.exists()) return;
    try {
      final m = jsonDecode(await j.readAsString()) as Map;
      final from = '${m['from']}', to = '${m['to']}';
      final paths = <String>{};
      for (final f in folders) {
        try {
          paths.add(folderPath(f));
        } catch (_) {}
      }
      final sep = Platform.pathSeparator;
      final dbUsesTo = paths.any((p) => p == to || p.startsWith('$to$sep'));
      if (!dbUsesTo && !await dir(from).exists() && await dir(to).exists()) {
        await dir(from).parent.create(recursive: true);
        await dir(to).rename(dir(from).path);
      }
      await j.delete();
    } catch (_) {}
  }

  /// المجلد انتقل بإعادة تسمية: الأصول الي تنتظر تنشال صارت بالمكان الجديد.
  void _retargetDrops(String oldPath, String newPath) {
    // بصمات الصور تمشي ويه المجلد
    final o = '${_sumKey(oldPath)}/', n = _sumKey(newPath);
    for (final k in [for (final k in sums.keys) if (k.startsWith(o)) k]) {
      sums['$n${k.substring(o.length - 1)}'] = sums.remove(k)!;
    }
    final moved = [for (final p in _drops) if (p.startsWith('$oldPath${Platform.pathSeparator}')) p];
    for (final p in moved) {
      _drops
        ..remove(p)
        ..add(newPath + p.substring(oldPath.length));
    }
  }

  /// يشيل الأصول القديمة (بعد ما انحفظت البيانات بمكانها الجديد): أي شي لساته مستخدم ما ينمس.
  Future<void> _flushDrops() async {
    if (_drops.isEmpty) return;
    final used = {for (final d in docs) ...d.pages};
    final drops = _drops.where((p) => !used.contains(p)).toList();
    _drops.clear();
    try {
      await _dropFiles(drops);
    } finally {
      _gone.clear();
    }
  }

  Future<void> _dropFiles(List<String> drops) async {
    final byZip = <String, Set<String>>{};
    final dirs = <String>{};
    for (final p in drops) {
      if (isZipRef(p)) {
        final (z, e) = splitZipRef(p);
        byZip.putIfAbsent(z, () => {}).add(e);
      } else {
        final f = File(_sep(root.path, p));
        try {
          if (await f.exists()) {
            if (onGone != null && _gone.contains(p)) {
              try {
                await onGone!(p, await f.readAsBytes());
              } catch (_) {}
            }
            await f.delete();
          }
          dirs.add(f.parent.path);
        } catch (_) {}
      }
    }
    // zip الإصدارات القديمة ما مطلوب: يفرغ (صوره انتقلت لمجلدات) وينشال
    const wanted = <String>{};
    for (final e in byZip.entries) {
      final file = File(_sep(root.path, e.key));
      try {
        if (!await file.exists()) continue;
        await ZipBox.update(file, remove: e.value);
        // zip صنف ما بقى إله كتب ولا نموذج: ينشال
        if (!wanted.contains(e.key) && (await ZipBox.list(file)).isEmpty) {
          await file.delete();
          dirs.add(file.parent.path);
        }
      } catch (_) {
        // ما انشال هسه: التنظيف وقت الفتح يكمله
      }
      debugCrash?.call('drop');
    }
    // مجلدات فرغت (كتاب انتقل)؛ مجلدات الاضابير ومجلدات نيكسا تبقى
    final keep = <String>{root.path};
    for (final f in folders) {
      try {
        keep.add(dir(folderPath(f)).path);
        // مجلدات الكتب المصورة المطلوبة تبقى حتى لو فرغت (مثل الـ zip الفارغ قبل)
        for (final z in photoDirsOf(f)) {
          keep.add(dir(z).path);
        }
      } catch (_) {}
    }
    for (var p in dirs) {
      while (p.startsWith(root.path) && p.length > root.path.length && !keep.contains(p)) {
        final dd = Directory(p);
        try {
          if (!await dd.exists() || !(await dd.entries(followLinks: true).isEmpty)) break;
          final base = p.substring(root.path.length).replaceFirst(RegExp(r'^[\\/]+'), '');
          if (base == pendingDir || base == trashDir || base == '.nexa_archive') break;
          await dd.delete();
        } catch (_) {
          break;
        }
        p = dd.parent.path;
      }
    }
  }

  /// صور لقاها نيكسا بمجلدات الكتب المصورة وما هي لأي كتاب: وضعها المستخدم بنفسه. تنتقل لمجلد ظاهر بالأرشيف
  /// ([strayDir]) وما تنمسح، ويضيفها منه متى شاء. (بهذا الفتح)
  final strays = <String>[];
  static const strayDir = 'صور بلا وثيقة';

  Future<void> _keepStray(File x, String folder) async {
    final name = x.uri.pathSegments.last, dot = name.lastIndexOf('.');
    final stem = dot <= 0 ? name : name.substring(0, dot), ext = dot <= 0 ? '' : name.substring(dot);
    final d = dir(_sep(strayDir, folder));
    await d.create(recursive: true);
    var to = File(_sep(d.path, name));
    for (var i = 2; await to.exists(); i++) {
      to = File(_sep(d.path, '$stem ($i)$ext'));
    }
    await x.rename(to.path);
    strays.add(to.path.substring(root.path.length + 1));
  }

  /// وقت الفتح: أي صورة بمكان نيكسا (zip الكتب، الجديدة، السلة) ما إلها كتاب بالبيانات
  /// (بقايا انطفاء بالنص) تنتقل لـ «.nexa_archive/orphans/التاريخ» وتبقى 30 يوم (ما تنمسح مباشرة).
  /// يرجع عددها.
  Future<int> cleanOrphans({DateTime? now}) => exclusive(() => _cleanOrphans(now: now));

  Future<int> _cleanOrphans({DateTime? now}) async {
    if (recovered) return 0;
    final t = now ?? DateTime.now();
    final day = t.toIso8601String().substring(0, 10);
    final used = {for (final d in docs) ...d.pages};
    var n = 0;
    Future<void> keepOrphan(String name, List<int> data) async {
      final dst = File(_sep(root.path, _sep(_sep(orphansDir, day), name)));
      var f = dst;
      var i = 2;
      while (await f.exists()) {
        f = File('${dst.path} ($i)');
        i++;
      }
      await f.parent.create(recursive: true);
      await writeFileAtomic(f, data);
      n++;
    }

    // صورة بنفس محتوى صورة كتاب محفوظ؟
    Map<int, List<String>>? bySize;
    Future<bool> samePage(List<int> data) async {
      if (bySize == null) {
        final m = <int, List<String>>{};
        for (final p in used) {
          if (isZipRef(p)) continue;
          try {
            (m[await File(_sep(root.path, p)).length()] ??= []).add(p);
          } catch (_) {}
        }
        bySize = m;
      }
      for (final p in bySize![data.length] ?? const <String>[]) {
        if (_sameBytes(await File(_sep(root.path, p)).readAsBytes(), data)) return true;
      }
      return false;
    }

    for (final fo in folders.toList()) {
      final Directory fd;
      try {
        fd = dir(folderPath(fo));
      } catch (_) {
        continue;
      }
      if (!await fd.exists()) continue;
      await for (final e in fd.entries()) {
        final name = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
        // مجلد الكتب المصورة: صورة ما إلها كتاب تنحفظ جانباً
        if (e is Directory && photosDirPattern.hasMatch(name)) {
          final rel = _sep(folderPath(fo), name);
          try {
            await for (final x in e.entries(recursive: true)) {
              if (x is! File) continue;
              final inner = x.path.substring(e.path.length).replaceFirst(RegExp(r'^[\\/]+'), '');
              if (inner.endsWith('.nexa_tmp')) {
                try {
                  await x.delete();
                } catch (_) {}
                continue;
              }
              if (used.contains(_sep(rel, inner))) continue;
              final data = await x.readAsBytes();
              if (await samePage(data)) {
                // نسخة زايدة من صورة كتاب محفوظ (بقايا انطفاء)
                await keepOrphan(_sep(safeName(name), inner), data);
                await x.delete();
              } else {
                // صورة وضعها المستخدم بنفسه في المجلد (أو كتاب انطفى الجهاز قبل حفظه): تبقى ظاهرة ولا تنمسح أبداً
                await _keepStray(x, safeName('${fo.name} - ${fo.number}'));
              }
            }
          } catch (_) {}
          continue;
        }
        if (e is! File) continue;
        if (name.endsWith('.nexa_tmp')) {
          try {
            await e.delete();
          } catch (_) {}
          continue;
        }
        // zip الإصدارات القديمة: الي بقى بيه بدون كتاب يتحفظ جانباً، والـ zip الفارغ ينشال
        if (!photosZipPattern.hasMatch(name)) continue;
        final rel = _sep(folderPath(fo), name);
        try {
          final all = await ZipBox.list(e);
          final extraEntries = [for (final x in all) if (!used.contains('$rel$zipMark${x.name}')) x.name];
          for (final x in extraEntries) {
            final data = await ZipBox.read(e, x);
            if (data != null) await keepOrphan(_sep(safeName(name), x.replaceAll('/', Platform.pathSeparator)), data);
          }
          if (extraEntries.length == all.length) {
            await e.delete();
          } else if (extraEntries.isNotEmpty) {
            await ZipBox.update(e, remove: extraEntries.toSet());
          }
        } catch (_) {}
      }
    }
    for (final sub in [pendingDir, trashDir, _sep('.nexa_archive', 'staging'), movingDir]) {
      final d = dir(sub);
      if (!await d.exists()) continue;
      await for (final e in d.entries(recursive: true)) {
        if (e is! File) continue;
        final rel = e.path.substring(root.path.length).replaceFirst(RegExp(r'^[\\/]+'), '');
        if (used.contains(rel)) continue;
        try {
          if (!rel.endsWith('.nexa_tmp')) await keepOrphan(e.uri.pathSegments.last, await e.readAsBytes());
          await e.delete();
        } catch (_) {}
      }
    }
    // الأقدم من 30 يوم ينمسح
    final od = dir(orphansDir);
    if (await od.exists()) {
      final cut = t.subtract(const Duration(days: trashDays));
      await for (final e in od.entries()) {
        final dd = DateTime.tryParse(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
        if (e is Directory && dd != null && dd.isBefore(DateTime(cut.year, cut.month, cut.day))) {
          try {
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
    return n;
  }

  /// تعديل اسم الاضبارة ورقمها: مجلدها ينتقل ويا الوثائق والنموذج الخاص بيها.
  /// الرقم ينكتب أرقام بس (إذا انكتب ويا الاسم)، والاسم بدون الرقم.
  /// [section]: تنتقل الإضبارة بمجلدها ووثائقها إلى قسم آخر في السنة نفسها.
  Future<void> renameFolder(ArchiveFolder f, String name, String number, {ArchiveSection? section}) => exclusive(() => _renameFolder(f, name, number, section ?? sectionOf(f)));

  /// يُخرج أضابير وأقساماً وسنة من البيانات مع وثائقها (صورها تُمسح بعد [save]). يرجع عدد الوثائق.
  int dropFolders(Set<ArchiveFolder> gone, Set<ArchiveSection> secs, ArchiveYear? year) {
    final ids = {for (final f in gone) f.id}, mine = docs.where((d) => ids.contains(d.folderId)).toList();
    for (final f in gone) {
      _log('حذف إضبارة', describe(f));
    }
    for (final x in secs) {
      _log('حذف قسم', '${x.name} (${yearOf(x).year})');
    }
    for (final d in mine) {
      _drops.addAll(d.pages);
      _gone.addAll(d.pages);
      _log('حذف نهائي', d.number.isEmpty ? d.id : showNumber(d.number));
    }
    noteGoneDocs(this, mine);
    docs.removeWhere((d) => ids.contains(d.folderId));
    folders.removeWhere((f) => ids.contains(f.id));
    sections.removeWhere(secs.contains);
    if (year != null) {
      years.removeWhere((y) => y.id == year.id);
      _log('حذف سنة', '${year.year}');
    }
    return mine.length;
  }

  /// مجلد إضبارة انتقلت وثائقها منه: نماذج نيكسا والمجلدات الفارغة تُشال، وأي ملف وضعه المستخدم يبقى مكانه.
  Future<void> _sweepFolder(ArchiveFolder f, Directory old) async {
    try {
      if (!await old.exists()) return;
      await dropForms(old, notedForms(this, f.id));
      await dropEmptyDirs(old);
    } catch (_) {}
  }

  Future<void> _sweepSection(ArchiveSection sec, Directory old, {Iterable<ArchiveFolder> folders = const []}) async {
    for (final f in folders) {
      await _sweepFolder(f, Directory(_sep(old.path, safeName('${f.name} - ${f.number}'))));
    }
    try {
      if (!await old.exists()) return;
      await dropForms(old, notedForms(this, sec.id));
      await dropEmptyDirs(old);
    } catch (_) {}
  }

  Future<void> _renameFolder(ArchiveFolder f, String name, String number, ArchiveSection sec) async {
    number = folderNumberOnly(plainNumber(number));
    name = stripNumberFromName(name.trim(), number);
    if (name.isEmpty || number.isEmpty) throw StateError('اكتب اسم الإضبارة ورقمها');
    final clash = foldersOfYear(sectionOf(f).yearId).where((o) => o.id != f.id && numberKey(o.number) == numberKey(number));
    if (clash.isNotEmpty) throw StateError('الرقم مستخدم لـ «${clash.first.name}»');
    final dirName = safeName('$name - $number').toLowerCase();
    if (sec.yearId != sectionOf(f).yearId) throw StateError('القسم في سنة أخرى');
    final twin = foldersOf(sec.id).where((o) => o.id != f.id && safeName('${o.name} - ${o.number}').toLowerCase() == dirName).firstOrNull;
    if (twin != null) throw StateError('يتطابق مجلدها مع «${twin.name}» ${showNumber(twin.number)}: غيّر الاسم أو الرقم');
    final oldPath = folderPath(f);
    final oldDir = dir(oldPath);
    final oldNumber = f.number, oldName = f.name, oldSection = f.sectionId;
    final refs = {for (final d in docs) if (d.folderId == f.id) d: d.fileRef};
    noteForms(this, f.id, folderForms(f));
    f
      ..sectionId = sec.id
      ..name = name
      ..number = number;
    // رقم الاضبارة المحفوظ بكل وثيقة (ينطبع بعمود «رقم الاضبارة» بالنماذج) يتبدّل ويا الرقم الجديد
    if (numberKey(oldNumber) != numberKey(number)) {
      for (final d in docs.where((d) => d.folderId == f.id)) {
        if (d.fileRef.isEmpty || matchFolderNumber(d.fileRef, [oldNumber]) != null) d.fileRef = number;
      }
    }
    final newPath = folderPath(f);
    if (oldPath == newPath || !await oldDir.exists()) return;
    final target = dir(newPath);
    if (await target.exists()) {
      // مجلد بنفس الاسم موجود: الوثائق تنتقل وحدة وحدة
      await _relocate(docs.where((d) => d.folderId == f.id).toList());
      await _sweepFolder(f, oldDir);
    } else {
      try {
        await target.parent.create(recursive: true);
        await _journaledRename(oldPath, newPath);
      } catch (_) {
        // مجلدها مفتوح في برنامج آخر: كل شيء يبقى كما كان (لا اسم جديد بمجلد قديم)
        f
          ..sectionId = oldSection
          ..name = oldName
          ..number = oldNumber;
        refs.forEach((d, r) => d.fileRef = r);
        rethrow;
      }
      for (final d in docs.where((d) => d.folderId == f.id)) {
        for (var i = 0; i < d.pages.length; i++) {
          if (d.pages[i].startsWith('$oldPath${Platform.pathSeparator}')) d.pages[i] = newPath + d.pages[i].substring(oldPath.length);
        }
      }
      _retargetDrops(oldPath, newPath);
      if (f.template.file.startsWith('$oldPath${Platform.pathSeparator}')) f.template.file = newPath + f.template.file.substring(oldPath.length);
      await _commitRename();
    }
    _log('تعديل اضبارة', '$name - $number');
  }

  /// تعديل السنة (مثلاً انكتبت غلط): مجلدها ينتقل ويا كل أقسامها وأضابيرها وصورها ونماذجها.
  /// تواريخ الكتب ثابتة ما تتغير (تاريخ الوثيقة هو المكتوب بيها). الفهرس والسجلات ينعادون كتابتهم
  /// بعدها (من الشاشة) حتى ينكتب بيهم الرقم الجديد.
  Future<void> renameYear(ArchiveYear y, int year) => exclusive(() => _renameYear(y, year));

  Future<void> _renameYear(ArchiveYear y, int year) async {
    if (year < 1900 || year > 2200) throw StateError('اكتب السنة صحيحة (مثل ${DateTime.now().year})');
    if (year == y.year) return;
    if (years.any((o) => o.id != y.id && o.year == year)) throw StateError('سنة $year موجودة');
    final oldPath = '${y.year}', newPath = '$year';
    final mine = folders.where((f) => sectionOf(f).yearId == y.id).toList();
    final ids = {for (final f in mine) f.id};
    final mineDocs = docs.where((d) => ids.contains(d.folderId)).toList();
    final oldYear = y.year;
    final mySecs = sections.where((x) => x.yearId == y.id).toList();
    for (final x in mySecs) {
      noteForms(this, x.id, sectionForms(this, x));
    }
    for (final f in mine) {
      noteForms(this, f.id, folderForms(f));
    }
    y.year = year;
    final oldDir = dir(oldPath);
    try {
      if (await oldDir.exists()) {
        final target = dir(newPath);
        if (await target.exists() && !(await target.entries(followLinks: true).isEmpty)) {
          // مجلد بنفس الرقم موجود (مو سنة بالأرشيف): كل كتاب ينتقل لحاله
          await _relocate(mineDocs);
          for (final x in mySecs) {
            await _sweepSection(x, Directory(_sep(oldDir.path, safeName(x.name))), folders: mine.where((f) => f.sectionId == x.id));
          }
          await dropEmptyDirs(oldDir);
        } else {
          if (await target.exists()) await target.delete();
          await _journaledRename(oldPath, newPath);
          for (final d in mineDocs) {
            for (var i = 0; i < d.pages.length; i++) {
              if (d.pages[i].startsWith('$oldPath${Platform.pathSeparator}')) d.pages[i] = newPath + d.pages[i].substring(oldPath.length);
            }
          }
          _retargetDrops(oldPath, newPath);
          for (final f in mine) {
            if (f.template.file.startsWith('$oldPath${Platform.pathSeparator}')) f.template.file = newPath + f.template.file.substring(oldPath.length);
          }
          await _commitRename();
        }
      }
    } catch (_) {
      // ما كمل النقل (ملف مفتوح، المكان ما يسمح…): السنة ترجع مثل ما جانت
      y.year = oldYear;
      rethrow;
    }
    // نموذج فهرس السنة الخاص (إذا إلها) يمشي ويه رقمها
    final it = extra['indexTemplates'];
    if (it is Map && it.containsKey('y$oldPath')) {
      extra['indexTemplates'] = {...it}
        ..['y$newPath'] = it['y$oldPath']
        ..remove('y$oldPath');
    }
    final yt = extra['yearGradeTemplates'];
    if (yt is Map && yt.containsKey(oldPath)) {
      extra['yearGradeTemplates'] = {...yt}
        ..[newPath] = yt[oldPath]
        ..remove(oldPath);
    }
    final oy = extra['oldYears'];
    if (oy is Map && oy.containsKey(oldPath)) {
      extra['oldYears'] = {...oy}
        ..[newPath] = oy[oldPath]
        ..remove(oldPath);
    }
    final yu = extra['yearUnits'];
    if (yu is Map && yu.containsKey(oldPath)) {
      extra['yearUnits'] = {...yu}
        ..[newPath] = yu[oldPath]
        ..remove(oldPath);
    }
    _log('تعديل سنة', '$oldPath ← $newPath');
  }

  /// تغيير اسم القسم: مجلده ينتقل ويا كل الاضابير والوثائق والنماذج الخاصة. يرجع اضابيره (لإعادة كتابة سجلاتها).
  Future<List<ArchiveFolder>> renameSection(ArchiveSection sec, String name) => exclusive(() => _renameSection(sec, name));

  Future<List<ArchiveFolder>> _renameSection(ArchiveSection sec, String name) async {
    name = name.trim();
    if (name.isEmpty) throw StateError('اكتب اسم القسم');
    if (sections.any((s) => s.id != sec.id && s.yearId == sec.yearId && (arabicKey(s.name) == arabicKey(name) || safeName(s.name).toLowerCase() == safeName(name).toLowerCase()))) {
      throw StateError('القسم «$name» موجود في هذه السنة');
    }
    final y = '${yearOf(sec).year}';
    final oldPath = _sep(y, safeName(sec.name));
    noteForms(this, sec.id, sectionForms(this, sec));
    final oldName = sec.name;
    sec.name = name;
    final newPath = _sep(y, safeName(name));
    final mine = folders.where((f) => f.sectionId == sec.id).toList();
    if (oldPath != newPath) {
      final oldDir = dir(oldPath);
      if (await oldDir.exists()) {
        final target = dir(newPath);
        if (await target.exists()) {
          // مجلد بنفس الاسم موجود: كل وثيقة تنتقل لحالها
          for (final f in mine) {
            noteForms(this, f.id, folderForms(f));
          }
          await _relocate(docs.where((d) => mine.any((f) => f.id == d.folderId)).toList());
          await _sweepSection(sec, oldDir, folders: mine);
        } else {
          try {
            await _journaledRename(oldPath, newPath);
          } catch (_) {
            sec.name = oldName;
            rethrow;
          }
          for (final d in docs.where((d) => mine.any((f) => f.id == d.folderId))) {
            for (var i = 0; i < d.pages.length; i++) {
              if (d.pages[i].startsWith('$oldPath${Platform.pathSeparator}')) d.pages[i] = newPath + d.pages[i].substring(oldPath.length);
            }
          }
          _retargetDrops(oldPath, newPath);
          for (final f in mine) {
            if (f.template.file.startsWith('$oldPath${Platform.pathSeparator}')) f.template.file = newPath + f.template.file.substring(oldPath.length);
          }
          await _commitRename();
        }
      }
    }
    _log('تعديل قسم', name);
    return mine;
  }

  /// تغيير اسم وحدتي: الصادرة الي انكتب بيها الاسم القديم تتحدّث للاسم الجديد. يرجع عددها.
  int changeOwnUnit(String name) {
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim(); // الخانة بعدة أسطر: الاسم سطر واحد
    final old = ownUnit.trim();
    ownUnit = name;
    if (old.isEmpty || arabicKey(old) == arabicKey(name)) return 0;
    var n = 0;
    for (final d in docs) {
      if (d.kind == DocKind.outgoing && arabicKey(d.unit) == arabicKey(old)) {
        d.unit = name;
        n++;
      }
    }
    // الاسم القديم ما ينحفظ كشكل لوحدتي (ممكن كان غلط، مثل اسم اللواء بدل الفوج)
    _log('تغيير اسم وحدتي', '«$old» ← «$name» (${counted(n, 'وثيقة', adj: 'صادر')})');
    return n;
  }

  /// اضابير قديمة انكتب رقمها ويا الاسم (مثل «نقل وتعيين الضباط ١/٢/١»): يتصلّح لرقم بس.
  /// يرجع الاضابير الي تصلّحت (حتى تنكتب سجلاتها من جديد).
  Future<List<ArchiveFolder>> fixFolderNumbers() async {
    final fixed = <ArchiveFolder>[];
    // أضابيري بأرقام عربية «عام - ١-٤٧»: الي انكتب رقمها إنكليزي (شاشة الإضافة 0.3.104) مجلدها يرجع لنفس الشكل
    final arabic = folders.any((f) => RegExp('[\u0660-\u0669]').hasMatch(f.number));
    for (final f in folders.toList()) {
      final n = folderNumberOnly(plainNumber(f.number)), num = arabic ? indicDigits(n) : n;
      final name = stripNumberFromName(f.name, num);
      if (num == f.number && name == f.name) continue;
      try {
        await renameFolder(f, name, num);
        fixed.add(f);
      } catch (_) {}
    }
    return fixed;
  }

  /// ترتيب كل الوثائق على القاعدة الحالية (مرة وحدة بعد التحديث):
  /// 5 = الكتب المعتمدة داخل zip صنفها ونوعها، والجديدة والمحذوفة بمجلد نيكسا المخفي،
  /// ونموذج الاضبارة الخاص ينتقل من مجلد «نماذج» داخلها لمجلد نيكسا (داخل الاضبارة: النماذج والـ zip بس).
  /// الصور المفتوحة القديمة ما تنمسح إلا بعد ما تنحفظ داخل الـ zip ويتأكد منها.
  /// 6 = الكتب المصورة بمجلد عادي لكل نوع وصنف (مو zip): صور zip القديم تطلع لمجلدها، والـ zip ينشال بعد الحفظ.
  Future<void> relayoutAll() async {
    if (extra['layoutV'] != 6) {
      for (final f in folders.toList()) {
        try {
          await _moveFolderTemplates(f);
        } catch (_) {}
      }
      await save(); // كل كتاب ينتقل لمكانه (مجلد لكل نوع وصنف؛ صور zip القديمة تطلع لمجلداتها)
      extra['layoutV'] = 6;
      await save();
      // zip قديم ما بقى بيه شي ولا إله كتاب (الفارغ الي انسوى من أول يوم): ينشال
      final usedZips = {for (final d in docs) for (final p in d.pages) if (isZipRef(p)) splitZipRef(p).$1};
      for (final f in folders.toList()) {
        try {
          final fd = dir(folderPath(f));
          if (!await fd.exists()) continue;
          await for (final e in fd.entries()) {
            if (e is! File) continue;
            final name = e.uri.pathSegments.last;
            if (!photosZipPattern.hasMatch(name) || usedZips.contains(_sep(folderPath(f), name))) continue;
            if ((await ZipBox.list(e)).isEmpty) await e.delete();
          }
        } catch (_) {}
      }
    }
    await removeEmptyDocDirs();
  }

  /// مكان نماذج الاضبارة الخاصة (مخفي، مو داخل مجلد الاضبارة).
  String folderTemplatesDir(ArchiveFolder f) => _sep(_sep('.nexa_archive', 'folder_templates'), f.id);

  Future<void> _moveFolderTemplates(ArchiveFolder f) async {
    final old = dir(_sep(folderPath(f), 'نماذج'));
    if (!await old.exists()) return;
    final to = dir(folderTemplatesDir(f));
    await to.create(recursive: true);
    await for (final e in old.entries()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      var dst = File(_sep(to.path, name));
      var n = 2;
      while (await dst.exists()) {
        dst = File(_sep(to.path, '($n) $name'));
        n++;
      }
      await e.copy(dst.path);
      if ((await dst.length()) != (await e.length())) throw StateError('فشل نقل النموذج $name');
      final rel = _sep(_sep(folderPath(f), 'نماذج'), name);
      if (f.template.file == rel) f.template.file = _sep(folderTemplatesDir(f), dst.uri.pathSegments.last);
    }
    await _writeDb(); // المسار الجديد انحفظ قبل ما ينشال القديم
    await old.delete(recursive: true);
  }

  /// مجلدات فارغة داخل الاضابير (بقايا كتاب انتقل أو انحذف) تنشال. مجلدات الاضابير نفسها تبقى.
  Future<int> removeEmptyDocDirs() async {
    var n = 0;
    for (final f in folders.toList()) {
      final fd = dir(folderPath(f));
      if (!await fd.exists()) continue;
      try {
        await for (final e in fd.entries()) {
          if (e is! Directory) continue;
          // مجلدات الكتب المصورة تبقى؛ بس مجلدات المرفقات الفارغة داخلها تنشال
          if (photosDirPattern.hasMatch(e.uri.pathSegments.where((x) => x.isNotEmpty).last)) {
            await for (final x in e.entries()) {
              if (x is Directory && await x.entries(followLinks: true).isEmpty) {
                await x.delete();
                n++;
              }
            }
            continue;
          }
          if (await e.entries(followLinks: true).isEmpty) {
            await e.delete();
            n++;
          }
        }
      } catch (_) {}
    }
    return n;
  }

  /// يضيف مرفقات لوثيقة موجودة (كتاب مرفق، صورة كتاب…): تنحفظ ويه الأصل بنفس مجلد الوثيقة
  /// «١، ٢…» بالتسلسل بعد آخر مرفق.
  Future<int> addAttachments(ArchiveDoc d, List<File> files) async {
    if (files.isEmpty) return 0;
    await putPages(d, files);
    _touch(d);
    _log('إضافة مرفق', '${d.number.isEmpty ? d.id : showNumber(d.number)}: ${files.length}');
    return files.length;
  }

  /// صورة الصفحة [i] تُستبدل (تدويرها مثلاً): السابقة تبقى محفوظة للتراجع، والوثيقة تصير الأحدث فتنتقل للأجهزة.
  Future<void> replacePage(ArchiveDoc d, int i, List<int> bytes, String ext) => exclusive(() async {
        final old = d.pages[i], rel = await stageBytes(bytes, ext);
        final was = sumAt(old) ?? (await pageBytes(old, heal: false).then((b) => b == null ? null : sumOf(b)));
        d.pages[i] = rel;
        if (was != null) d.was[was] = sumOf(bytes);
        d.was.remove(sumOf(bytes));
        dropPages([old]);
        await _relocate([d]);
        _touch(d);
        _log('تدوير صورة', d.number.isEmpty ? d.id : showNumber(d.number));
      });

  /// تعديل حقول وثيقة. إذا تغير رقمها أو اضبارتها أو نوعها، مجلدها ينتقل معها.
  Future<void> updateDoc(ArchiveDoc d,
      {String? number, String? fileRef, String? date, String? subject, String? unit, DocKind? kind, ArchiveFolder? folder}) async {
    final changes = <String>[];
    void ch(String field, String old, String now) {
      if (old != now) changes.add('$field: «$old» ← «$now»');
    }

    if (number != null) {
      ch('الرقم', d.number, plainNumber(number));
      d.number = plainNumber(number);
      d.doubts.remove('number');
    }
    if (fileRef != null) {
      ch('رقم الإضبارة', d.fileRef, plainNumber(fileRef));
      d.fileRef = plainNumber(fileRef);
      d.doubts.remove('fileRef');
    }
    if (date != null) {
      ch('التاريخ', d.date, date);
      d.date = date;
      d.doubts.remove('date');
    }
    if (subject != null) {
      ch('الموضوع', d.subject, subject);
      d.subject = subject;
      d.doubts.remove('subject');
    }
    if (unit != null) {
      ch('الوحدة', d.unit, unit);
      d.unit = unit;
      d.doubts.remove('unit');
    }
    if (kind != null && kind != d.kind) {
      ch('النوع', d.kind.label, kind.label);
      d.kind = kind;
    }
    if (folder != null && folder.id != d.folderId) {
      ch('الإضبارة', describe(folderOf(d)), describe(folder));
      d.folderId = folder.id;
      d.doubts.remove('folder');
      // رقم الإضبارة بالوثيقة ينطبع بالنموذج: لازم يصير رقم إضبارتها الجديدة (جان يبقى القديم بعد «نقل»)
      if (fileRef == null) d.fileRef = plainNumber(folder.number);
    }
    await place(d);
    if (changes.isNotEmpty) {
      _touch(d);
      _log('تعديل وثيقة', changes.join('، '));
    }
  }

  /// الحقول الي لازم تكتمل قبل الاعتماد.
  List<String> missingFields(ArchiveDoc d) => [
        if (d.number.trim().isEmpty) 'رقم الوثيقة',
        if (d.date.trim().isEmpty) 'التاريخ',
        if (d.subject.trim().isEmpty) 'الموضوع',
        if (d.unit.trim().isEmpty) 'القسم/الوحدة',
      ];

  /// اعتماد صريح من المستخدم: ما ينفع والحقول ناقصة أو بيها شك.
  DateTime? _lastApprovedAt;

  /// وقت اعتماد جديد: بعد كل وقت اعتماد سابق دائماً، حتى لو ساعة الجهاز رجعت لورا (غلط بالساعة،
  /// تغيير المنطقة الزمنية، أرشيف جاي من جهاز ساعته متقدمة): الكتاب الجديد يبقى آخر التسلسل.
  DateTime _nextApprovedAt() {
    var last = _lastApprovedAt;
    if (last == null) {
      for (final x in docs) {
        final a = x.approvedAt;
        if (a != null && (last == null || a.isAfter(last))) last = a;
      }
    }
    var at = DateTime.now();
    if (last != null && !at.isAfter(last)) at = last.add(const Duration(microseconds: 1));
    return _lastApprovedAt = at;
  }

  /// وقت تعديل الوثيقة (للمزامنة): يتصاعد دائماً حتى لو ساعة الجهاز رجعت.
  void _touch(ArchiveDoc d) {
    var t = DateTime.now();
    final last = [d.editedAt, d.approvedAt, d.createdAt].whereType<DateTime>().fold<DateTime>(d.createdAt, (a, b) => b.isAfter(a) ? b : a);
    if (!t.isAfter(last)) t = last.add(const Duration(milliseconds: 1));
    d.editedAt = t;
  }

  /// [asWritten]: من سجل قديم مرحّل أصلاً: يُقبل كما كُتب فيه ولو نقصه رقم أو تاريخ.
  void approve(ArchiveDoc d, {bool asWritten = false}) {
    // معتمدة من قبل (ضغطة ثانية): ما يتغير تسلسلها ولا تتكرر
    if (d.status == DocStatus.approved && d.approvedAt != null) return;
    final miss = asWritten ? const <String>[] : missingFields(d);
    if (miss.isNotEmpty) throw StateError('أكمل قبل الاعتماد: ${miss.join('، ')}');
    if (d.doubts.isNotEmpty) throw StateError('صحّح الحقول المشكوك فيها أو أكّدها أولاً');
    if (d.grade.isEmpty) d.grade = defaultGrade(folderOf(d), d.kind);
    learnGrade(d.gradeText, d.grade);
    learnFromCorrections(d);
    learnAiFixes(d);
    d.status = DocStatus.approved;
    // وقت الاعتماد يتصاعد دائماً (دفعة كتب تنعتمد بنفس اللحظة على ويندوز): تسلسل السجل يبقى بنفس ترتيب الإضافة
    d.approvedAt = _nextApprovedAt();
    _log('اعتماد وثيقة', '${describe(folderOf(d))} — ${showNumber(d.number)}');
  }

  /// يأكد حقل مشكوك بيه بدون تغيير قيمته.
  void confirmField(ArchiveDoc d, String field) {
    if (d.doubts.remove(field)) _log('تأكيد حقل', '${showNumber(d.number)}: $field');
  }

  // ───────── أسماء وحدتي (لمعرفة الكتاب الأصلي من «إلى/» و«نسخة إلى») ─────────

  /// اسم وحدتي + اختصاراتها كما تنكتب بالكتب (مثل «ف مش٢ ل مش٣٧»).
  List<String> get ownCodes => [for (final c in (extra['ownCodes'] as List? ?? const [])) '$c'];
  set ownCodes(List<String> v) => extra['ownCodes'] = [for (final c in v) if (c.trim().isNotEmpty) c.trim()];
  List<String> get ownNames => [if (ownUnit.trim().isNotEmpty) ownUnit, ...ownCodes];

  /// النص المقروء (من الترويسة) هو اسم وحدتي أو شكل متعلّم منه (يتحمل أخطاء قراءة بسيطة).
  bool isOwnUnitText(String text) {
    final t = arabicKey(text).replaceAll('ـ', '');
    if (t.isEmpty) return false;
    // أسماء وحدتي: الحالي ورموزه، وأسماء السنين القديمة (كتاب ٢٠١٦ بترويسة اسم ذاك الوقت)
    for (final n in [...ownNames, ...yearUnits.values]) {
      final k = arabicKey(n);
      if (k.isEmpty) continue;
      if (t == k || t.contains(k) || _charSimilar(t, k) >= 0.75) return true;
    }
    return false;
  }

  /// يتعلم شكل كتابة وحدتي من «إلى/» بكتاب أكّد المستخدم إنه الأصل.
  void learnOwnCode(String addressee) {
    final a = addressee.trim();
    if (compactKey(a).length < 3 || compactKey(a).length > 60) return;
    if (ownNames.any((n) => compactKey(n) == compactKey(a))) return;
    ownCodes = [...ownCodes, a];
  }

  // ───────── التعلم من التصحيح (وقت الاعتماد) ─────────

  /// تصحيحات كلمات القراءة: كلمة انقرت غلط ← الصحيحة (مثل «ضيفيسة» ← «ضيفية»).
  Map<String, String> get wordFixes => {for (final e in ((extra['wordFix'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};

  /// كلمات المواضيع المعتمدة: موضوع كل كلماته معروفة = قراءة موثوقة.
  Set<String> get vocab => {for (final w in (extra['vocab'] as List? ?? const [])) '$w'};

  /// يطبّق التصحيحات المتعلّمة على نص مقروء.
  String applyWordFixes(String s) {
    final fx = wordFixes;
    if (fx.isEmpty) return s;
    return s.split(' ').map((w) => fx[arabicKey(w)] ?? w).join(' ');
  }

  /// قيمة حقل قرأه الذكاء بنفس الغلط الذي صححته سابقاً، أو null.
  String? correctedRead(DocKind kind, String field, String read) {
    final num = field != 'subject' && field != 'unit';
    String key(String v) => num ? numberKey(v) : arabicKey(v);
    final k = key(read);
    if (k.isEmpty) return null;
    return aiFixes.reversed.where((x) => x.kind == kind.name && x.field == field && key(x.read) == k).firstOrNull?.value;
  }

  /// موضوع قرأه الذكاء ← بتصحيحاتك السابقة: الموضوع كله إذا انقرأ بنفس الغلط، والا كلمة كلمة.
  /// كلمة موجودة بمواضيعك المعتمدة صحيحة وما تتبدل، وموضوع معتمد مثله يبقى مثل ما هو.
  String correctSubject(DocKind kind, String read) {
    final k = arabicKey(read);
    if (k.isEmpty || docs.any((d) => !d.isDeleted && d.status == DocStatus.approved && arabicKey(d.subject) == k)) return read;
    final whole = correctedRead(kind, 'subject', read);
    if (whole != null) return whole;
    final fx = wordFixes;
    if (fx.isEmpty) return read;
    final known = vocab;
    return read.split(' ').map((w) => known.contains(arabicKey(w)) ? w : fx[arabicKey(w)] ?? w).join(' ');
  }

  /// كل كلمات النص معروفة من مواضيع سابقة معتمدة.
  bool allKnown(String s) {
    final v = vocab;
    final ws = arabicKey(s).split(' ').where((w) => w.length > 1);
    return ws.isNotEmpty && ws.every(v.contains);
  }

  /// وقت الاعتماد: يقارن الي قراه ويه الي اعتمدته ويتعلم:
  /// كلمات الموضوع المصححة، كلمات المواضيع، الجهة (الشكل المقروء يصير رمز إلها بالمرجع)، واسم وحدتي.
  void learnFromCorrections(ArchiveDoc d) {
    // كلمات الموضوع
    final v = vocab..addAll(arabicKey(d.subject).split(' ').where((w) => w.length > 1));
    extra['vocab'] = (v.toList()..sort()).take(5000).toList();
    final read = d.readVals['subject'] ?? '';
    if (read.isNotEmpty && arabicKey(read) != arabicKey(d.subject)) {
      final a = arabicKey(read).split(' ').where((w) => w.isNotEmpty).toList();
      final b = arabicKey(d.subject).split(' ').where((w) => w.isNotEmpty).toList();
      // الكلمة الصحيحة تنحفظ مثل ما كتبتها (بالتاء المربوطة والهمزة…)
      final orig = d.subject.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      if (a.length == b.length && orig.length == b.length) {
        final fx = wordFixes;
        for (var i = 0; i < a.length; i++) {
          if (a[i] != b[i] && _charSimilar(a[i], b[i]) >= 0.6) fx[a[i]] = orig[i];
        }
        extra['wordFix'] = fx;
      }
    }
    // الجهة
    final unit = d.unit.trim();
    if (unit.isEmpty) return;
    final readUnit = (d.readVals['unit'] ?? '').trim();
    if (d.kind == DocKind.incoming) {
      final u = matchUnit(unit).exact ?? addUnit(unit);
      if (readUnit.isNotEmpty && arabicKey(readUnit) != arabicKey(u.name) && !u.codes.any((c) => arabicKey(c) == arabicKey(readUnit))) {
        u.codes.add(readUnit); // المرة الجاية نفس القراءة تنعرف مباشرة
      }
    } else {
      // اسم وحدتي ما يتثبّت وحده: عباس يثبّته يدوياً من المرجع (24 ديسمبر 2026)
      // شكل اسم وحدتي مثل ما انقرى بالترويسة: يتعلمه بس إذا يشبه الاسم (مو سطر ثاني من الترويسة)
      if (readUnit.isNotEmpty && arabicKey(readUnit) != arabicKey(ownUnit) && arabicKey(unit) == arabicKey(ownUnit) && _charSimilar(arabicKey(readUnit), arabicKey(ownUnit)) >= 0.5) {
        learnOwnCode(readUnit);
      }
    }
  }

  // ───────── التعلم من تصحيح قراءة Gemini ─────────

  List<AiFix> get aiFixes => [for (final j in (extra['aiFixes'] as List? ?? const [])) AiFix.fromJson(j)].whereType<AiFix>().toList();

  /// وقت الاعتماد: كل حقل قراه الذكاء وصحّحه المستخدم ينحفظ مثال (يتكرر نفس الغلط = يتحدّث، ما يتكرر).
  /// يرجع عدد التصحيحات الجديدة.
  int learnAiFixes(ArchiveDoc d) {
    final list = aiFixes;
    var n = 0;
    for (final f in aiFields) {
      final read = d.readVals['ai.$f'];
      // ما قراه أصلاً: ماكو شكل غلط يتعلمه
      if (read == null || read.trim().isEmpty) continue;
      final String value;
      switch (f) {
        case 'number':
          value = d.number.trim();
        case 'fileRef':
          value = d.fileRef.trim();
        case 'inRef':
          value = d.inRef.trim();
        case 'date':
          value = d.date.trim();
        case 'subject':
          value = d.subject.trim();
        default:
          value = d.unit.trim();
      }
      if (value.isEmpty) continue;
      final same = f == 'date'
          ? (normalizeDate(read).isNotEmpty ? normalizeDate(read) : read) == (normalizeDate(value).isNotEmpty ? normalizeDate(value) : value)
          : f == 'number' || f == 'fileRef' || f == 'inRef'
              ? numberKey(read) == numberKey(value)
              : arabicKey(read) == arabicKey(value);
      if (same) continue;
      list.removeWhere((x) => x.kind == d.kind.name && x.field == f && arabicKey(x.read) == arabicKey(read));
      list.add(AiFix(d.kind.name, f, read, value));
      n++;
    }
    if (n > 0) {
      final keep = list.length > aiFixesKept ? list.sublist(list.length - aiFixesKept) : list;
      extra['aiFixes'] = [for (final x in keep) x.toJson()];
    }
    return n;
  }

  // ───────── درجة التصنيف (أ/ب/ج) ─────────

  static const grades = ['أ', 'ب', 'ج'];

  /// الصنف المتوقع لوثيقة جديدة: أكثر صنف بنفس الاضبارة ونفس النوع، ثم الاضبارة كلها،
  /// ثم السنة، ثم آخر صنف اعتمدته، والا ج.
  String defaultGrade(ArchiveFolder f, [DocKind? kind]) {
    String? most(Iterable<ArchiveDoc> ds) {
      final n = <String, int>{};
      for (final d in ds) {
        if (d.grade.isNotEmpty && !d.isDeleted && d.status == DocStatus.approved) n[d.grade] = (n[d.grade] ?? 0) + 1;
      }
      if (n.isEmpty) return null;
      return (n.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    }

    final inFolder = docs.where((d) => d.folderId == f.id);
    final year = yearOf(sectionOf(f)).id;
    final yearIds = {for (final x in foldersOfYear(year)) x.id};
    return (kind == null ? null : most(inFolder.where((d) => d.kind == kind))) ??
        most(inFolder) ??
        most(docs.where((d) => yearIds.contains(d.folderId))) ??
        (extra['lastGrade'] as String?) ??
        'ج';
  }

  /// كلمات التصنيف المتعلّمة (مثل الكلمة المختومة فوق الكتاب) ← الصنف.
  Map<String, String> get gradeWords =>
      {for (final e in ((extra['gradeWords'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};

  /// يعرف الصنف من الكلمة المقروءة إذا سبق وتعلّمها (الأطول تطابقاً أول)، والا null.
  String? gradeFromText(String text) {
    final k = arabicKey(text);
    if (k.isEmpty) return null;
    final words = gradeWords.entries.toList()..sort((a, b) => b.key.length.compareTo(a.key.length));
    for (final e in words) {
      if (k == e.key || k.contains(e.key) || (k.length >= 3 && e.key.contains(k))) return e.value;
    }
    return null;
  }

  /// يتعلم: هذي الكلمة = هذا الصنف (آخر اختيار يغلب لو تغير).
  void learnGrade(String text, String grade) {
    if (!grades.contains(grade)) return;
    extra['lastGrade'] = grade;
    final k = arabicKey(text);
    if (k.length < 2 || k.length > 40) return;
    extra['gradeWords'] = {...gradeWords, k: grade};
  }

  /// يغيّر صنف وثيقة (مع سجل).
  void setGrade(ArchiveDoc d, String grade) {
    if (!grades.contains(grade)) return;
    // حتى لو نفس الصنف: اختياره = تأكيد (يرفع الشك)
    d.doubts.remove('grade');
    if (d.grade == grade) return;
    _log('تغيير الصنف', '${showNumber(d.number)}: «${d.grade}» ← «$grade»');
    d.grade = grade;
    _touch(d);
  }

  /// الوثائق المعتمدة لاضبارة بالتسلسل (1 لآخر وحدة)، صادرة وواردة بنفس الجدول.
  List<ArchiveDoc> approvedOf(ArchiveFolder f) {
    final list = docs.where((d) => d.folderId == f.id && !d.isDeleted && d.status == DocStatus.approved).toList()
      ..sort((a, b) {
        // بيانات قديمة/تالفة بدون وقت اعتماد ما توقع الشاشة
        final c = (a.approvedAt ?? a.createdAt).compareTo(b.approvedAt ?? b.createdAt);
        return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
      });
    return list;
  }

  /// تسلسل الوثيقة باضبارتها (0 = مو معتمدة). يتحدث تلقائياً بعد الحذف.
  int seqOf(ArchiveDoc d) => approvedOf(folderOf(d)).indexOf(d) + 1;

  List<ArchiveDoc> pendingOf(ArchiveFolder f) =>
      docs.where((d) => d.folderId == f.id && !d.isDeleted && d.status == DocStatus.pending).toList();

  // ───────── الحذف وسلة المحذوفات ─────────

  /// حذف = نقل لسلة المحذوفات 30 يوم (التسلسل يتعاد تلقائياً).
  void trash(ArchiveDoc d) {
    if (d.isDeleted) return; // محذوفة من قبل: وقت حذفها (عدّاد الـ 30 يوم) ما يتغير
    d.deletedAt = DateTime.now();
    _log('حذف وثيقة (للسلة)', '${describe(folderOf(d))} — ${showNumber(d.number)}');
  }

  /// تراجع عن الاعتماد: ترجع «جديدة» للمراجعة وتطلع من سجل الترحيل (التسلسل يتعاد).
  void unapprove(ArchiveDoc d) {
    if (d.status != DocStatus.approved) return;
    d.status = DocStatus.pending;
    d.approvedAt = null;
    d.returnedAt = DateTime.now();
    _log('إرجاع للمراجعة', '${describe(folderOf(d))} — ${showNumber(d.number)}');
  }

  /// [at]: «تراجع» مباشر عن الحذف: ترجع لنفس تسلسلها.
  void restore(ArchiveDoc d, {DateTime? at}) {
    // مسترجعة من قبل (ضغطة «تراجع» ثانية): ما يتغير تسلسلها
    if (!d.isDeleted) return;
    d.deletedAt = null;
    d.editedAt = DateTime.now(); // أحدث من الحذف: لا يعيد الجهاز الآخر حذفها عند المزامنة
    // ترجع بآخر التسلسل (وقت الاسترجاع)
    if (d.status == DocStatus.approved) d.approvedAt = at ?? _nextApprovedAt();
    _log('استرجاع وثيقة', '${describe(folderOf(d))} — ${showNumber(d.number)}');
  }

  List<ArchiveDoc> get trashed => docs.where((d) => d.isDeleted).toList();

  /// الحذف النهائي للي مرت عليهن 30 يوم (أو وثيقة وحدة بطلب صريح).
  Future<int> purge({DateTime? now, ArchiveDoc? only}) async {
    final t = now ?? DateTime.now();
    final gone = only != null
        ? [only]
        : [for (final d in trashed) if (t.difference(d.deletedAt!).inDays >= trashDays) d];
    noteGoneDocs(this, gone);
    for (final d in gone) {
      // الصور تنشال بعد ما تنحفظ البيانات بدونها
      _drops.addAll(d.pages);
      _gone.addAll(d.pages);
      docs.remove(d);
      _log('حذف نهائي', d.number.isEmpty ? d.id : showNumber(d.number));
    }
    if (gone.isNotEmpty) await save();
    return gone.length;
  }

  // ───────── كشف التكرار ─────────

  /// وثائق سابقة بنفس السنة تشبه هذي (نفس الرقم، أو نفس التاريخ والموضوع).
  /// اختلاف السنة وحده ما يخليها مكررة.
  /// سلاسل ترقيم الصادرة ('' = عادي).
  static const outgoingSeries = ['', 'سري', 'سري للغاية', 'سري وشخصي', 'رسالة'];
  static String seriesLabel(String s) => s.isEmpty ? 'عادي' : s;

  /// نفس الجهة بالمرجع (أو نفس الكتابة).
  bool sameUnit(String a, String b) {
    if (a.trim().isEmpty || b.trim().isEmpty) return false;
    if (arabicKey(a) == arabicKey(b)) return true;
    final ua = matchUnit(a).exact, ub = matchUnit(b).exact;
    return ua != null && ub != null && ua.id == ub.id;
  }

  /// التكرار بالسنة كلها (كل الأقسام): الصادرة ترقيمها واحد للسنة، فنفس الرقم بنفس السلسلة (عادي/سري…)
  /// = تكرار؛ والواردة نفس الرقم من نفس الجهة. الصادرة والواردة ترقيمهم مستقل. الي أكّد المستخدم إنها
  /// مو مكررة ([ArchiveDoc.okDups]) ما تنعاد تطلع.
  List<DuplicateHit> duplicatesOf(ArchiveDoc d) {
    final year = yearOf(sectionOf(folderOf(d))).id;
    final out = <DuplicateHit>[];
    for (final o in docs) {
      if (o.id == d.id || o.isDeleted) continue;
      if (d.okDups.contains(o.id) || o.okDups.contains(d.id)) continue;
      if (yearOf(sectionOf(folderOf(o))).id != year) continue;
      final sameNum = d.number.isNotEmpty && numberKey(o.number) == numberKey(d.number);
      final sameSubj = d.subject.isNotEmpty && arabicKey(o.subject) == arabicKey(d.subject);
      final sameDate = d.date.isNotEmpty && o.date == d.date;
      final where = o.folderId == d.folderId ? 'في الإضبارة نفسها' : 'في إضبارة أخرى (${sectionOf(folderOf(o)).name} ← ${folderOf(o).name})';
      if (sameNum && o.kind == d.kind && d.kind == DocKind.outgoing && o.series == d.series) {
        out.add(DuplicateHit(o, 'رقم الصادر نفسه (${seriesLabel(d.series)}) في هذه السنة، $where'));
      } else if (sameNum && o.kind == d.kind && d.kind == DocKind.incoming && sameUnit(o.unit, d.unit)) {
        // الوارد: بس نفس الرقم من نفس الجهة (جهة ثانية ترقيمها إلها، ما يحتاج تنبيه)
        out.add(DuplicateHit(o, 'رقم الوارد نفسه من الجهة نفسها، $where'));
      } else if (sameSubj &&
          sameDate &&
          o.kind == d.kind &&
          !(d.kind == DocKind.incoming && o.unit.trim().isNotEmpty && d.unit.trim().isNotEmpty && !sameUnit(o.unit, d.unit))) {
        out.add(DuplicateHit(o, 'الموضوع والتاريخ أنفسهما، $where'));
      }
    }
    return out;
  }

  /// المستخدم أكّد: [d] و[o] كتابين مختلفين (نفس الرقم). ما يرجع ينبّه عليهم.
  void markNotDuplicate(ArchiveDoc d, ArchiveDoc o) {
    d.okDups.add(o.id);
    o.okDups.add(d.id);
  }

  /// السلسلة المقترحة لصادرة: من كلمة الصنف المقروءة (تعلّم من اختيارات سابقة)، أو من الموضوع، أو آخر اختيار.
  String suggestSeries(ArchiveDoc d) {
    final learned = {for (final e in ((extra['seriesWords'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
    final k = arabicKey(d.gradeText);
    if (k.isNotEmpty && learned.containsKey(k)) return learned[k]!;
    final t = arabicKey('${d.gradeText} ${d.subject}');
    if (t.contains(arabicKey('سري وشخصي')) || t.contains(arabicKey('سري و شخصي'))) return 'سري وشخصي';
    if (t.contains(arabicKey('سري للغايه'))) return 'سري للغاية';
    if (t.contains(arabicKey('سري'))) return 'سري';
    if (arabicKey(d.gradeText).contains(arabicKey('رساله'))) return 'رسالة';
    return '${extra['lastSeries'] ?? ''}';
  }

  /// يحفظ سلسلة الصادرة ويتعلّم منها (كلمة الصنف ← السلسلة، وآخر اختيار).
  void setSeries(ArchiveDoc d, String series) {
    if (!outgoingSeries.contains(series)) return;
    if (d.series != series) _touch(d);
    d.series = series;
    extra['lastSeries'] = series;
    final k = arabicKey(d.gradeText);
    if (k.length >= 2 && k.length <= 40) {
      extra['seriesWords'] = {...((extra['seriesWords'] as Map?) ?? const {}), k: series};
    }
  }

  /// تكرار أكيد يوقف الترحيل التلقائي: نفس الرقم ونفس النوع بنفس السنة، وبالواردة لازم نفس الجهة
  /// (الجهات المختلفة ترقيمها مستقل: كتاب ٥ من سرية وكتاب ٥ من سرية ثانية مو مكررين).
  /// نفس الرقم بنوع ثاني، أو نفس الموضوع والتاريخ برقم ثاني، ما يوقفه (يبقى تنبيه بشاشة الوثيقة).
  List<DuplicateHit> blockingDuplicatesOf(ArchiveDoc d, {Set<String> ignore = const {}}) => [
        for (final h in duplicatesOf(d))
          if (!ignore.contains(h.doc.id) && h.doc.kind == d.kind && numberKey(h.doc.number) == numberKey(d.number))
            h,
      ];

  // ───────── المرجع ─────────

  RefUnit addUnit(String name, [List<String> codes = const []]) {
    // نفس الاسم موجود: ما يتكرر (الرموز الجديدة تنضاف له)
    final same = units.where((u) => arabicKey(u.name) == arabicKey(name)).firstOrNull;
    if (same != null) {
      for (final c in codes) {
        if (c.trim().isNotEmpty && !same.codes.any((x) => arabicKey(x) == arabicKey(c))) same.codes.add(c.trim());
      }
      return same;
    }
    final u = RefUnit(id: newId(), name: name.trim(), codes: [for (final c in codes) if (c.trim().isNotEmpty) c.trim()]);
    units.add(u);
    _log('إضافة وحدة للمرجع', u.name);
    return u;
  }

  /// يطابق اسم أو رمز مكتوب بالوثيقة مع المرجع: الاسم الرسمي إذا تطابق، وإلا اقتراحات.
  ({RefUnit? exact, List<RefUnit> suggestions}) matchUnit(String text) {
    final k = arabicKey(text);
    if (k.isEmpty) return (exact: null, suggestions: const []);
    for (final u in units) {
      if (arabicKey(u.name) == k || u.codes.any((c) => arabicKey(c) == k)) return (exact: u, suggestions: const []);
    }
    final scored = <(RefUnit, double)>[];
    for (final u in units) {
      final s = [arabicKey(u.name), ...u.codes.map(arabicKey)].map((x) => _similar(x, k)).reduce(max);
      if (s >= 0.5) scored.add((u, s));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return (exact: null, suggestions: [for (final s in scored.take(5)) s.$1]);
  }

  /// إحصاءات المرجع: كل اضبارة وعدد وثائقها المعتمدة.
  Map<ArchiveFolder, int> counts(String yearId) => {for (final f in foldersOfYear(yearId)) f: approvedOf(f).length};
}

/// تشابه بالكلمات المشتركة (0..1)، والاسم الناقص (كلماته كلها داخل الاسم الكامل) يعتبر مشابه.
double _similar(String a, String b) {
  final wa = a.split(' ').where((w) => w.isNotEmpty).toSet(), wb = b.split(' ').where((w) => w.isNotEmpty).toSet();
  if (wa.isEmpty || wb.isEmpty) return 0;
  final common = wa.intersection(wb).length;
  if (common == min(wa.length, wb.length)) return 0.6 + 0.4 * common / max(wa.length, wb.length);
  return common / max(wa.length, wb.length);
}

/// تشابه حروف بين كلمتين (0..1) — مسافة التحرير.
double _charSimilar(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    var diag = prev[0];
    prev[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final tmp = prev[j];
      prev[j] = min(min(prev[j] + 1, prev[j - 1] + 1), diag + (a[i - 1] == b[j - 1] ? 0 : 1));
      diag = tmp;
    }
  }
  return 1 - prev[b.length] / max(a.length, b.length);
}

/// للاختبار: انقطاع مقصود (مثل إطفاء الجهاز) بنص الحفظ.
class ArchiveCrash implements Exception {}

/// يكتب ملف (نموذج/سجل/فهرس) بأمان: بملف مؤقت جنبه وبعدين يبدّله مرة وحدة، حتى الملف
/// ما يبقى نص مكتوب إذا البرنامج انسكر أو الجهاز طفى بنص الكتابة، ولا أحد يقراه نص.
Future<void> writeFileAtomic(File f, List<int> bytes) async {
  final tmp = File('${f.path}.nexa_tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  try {
    await ZipBox.replace(tmp, f.path);
  } catch (_) {
    try {
      await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}

/// قفل مجلد أرشيف ما دامت الكتابة شغالة.
class _Held {
  _Held(this.root);
  final String root;
  bool on = true;
}
