import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'archive_text.dart';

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
  TemplateMap({this.file = '', this.sheet = 0, this.headerRow = 0, Map<String, int>? cols}) : cols = cols ?? {};
  String file; // مسار النموذج نسبةً لمجلد الأرشيف
  int sheet;
  int headerRow;
  final Map<String, int> cols; // seq, unit, number, date, subject, kind, fileRef
  Map<String, dynamic> toJson() => {'file': file, 'sheet': sheet, 'headerRow': headerRow, 'cols': cols};
  static TemplateMap fromJson(Map<String, dynamic>? j) => j == null
      ? TemplateMap()
      : TemplateMap(
          file: j['file'] ?? '',
          sheet: j['sheet'] ?? 0,
          headerRow: j['headerRow'] ?? 0,
          cols: {for (final e in ((j['cols'] as Map?) ?? {}).entries) '${e.key}': (e.value as num).toInt()});
}

/// الحقول الي ممكن تنربط بأعمدة النموذج.
const templateFields = {
  'seq': 'التسلسل',
  'unit': 'القسم/الوحدة',
  'number': 'رقم الوثيقة',
  'date': 'تاريخ الوثيقة',
  'subject': 'موضوع الوثيقة',
  'kind': 'النوع (صادرة/واردة)',
  'folderName': 'اسم الاضبارة',
  'fileRef': 'رقم الاضبارة',
};

class ArchiveFolder {
  ArchiveFolder({required this.id, required this.sectionId, required this.name, required this.number, TemplateMap? template})
      : template = template ?? TemplateMap();
  final String id;
  final String sectionId;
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
    this.attachNames,
    Map<String, String>? readVals,
    List<String>? pages,
    this.status = DocStatus.pending,
    Set<String>? doubts,
    required this.createdAt,
    this.approvedAt,
    this.deletedAt,
  })  : pages = pages ?? [],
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

  /// المرفقات حسب ما مكتوب بالكتاب الأصلي («المرفقات: (١) براءة ذمة»)، null = ما انقرى.
  List<String>? attachNames;

  /// الي قراه البرنامج أول مرة (قبل تصحيحك): منه يتعلم وقت الاعتماد شنو صححت.
  Map<String, String> readVals;

  /// الصفحات (نسبةً لمجلد الأرشيف). الأولى = الأساسية، والباقي مرفقات.
  final List<String> pages;
  DocStatus status;

  /// الحقول المشكوك بيها (تحتاج مراجعة قبل الاعتماد).
  final Set<String> doubts;
  final DateTime createdAt;
  DateTime? approvedAt;
  DateTime? deletedAt;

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
        'attachNames': attachNames,
        'readVals': readVals,
        'pages': pages,
        'status': status.name,
        'doubts': doubts.toList(),
        'createdAt': createdAt.toIso8601String(),
        'approvedAt': approvedAt?.toIso8601String(),
        'deletedAt': deletedAt?.toIso8601String(),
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
        attachNames: j['attachNames'] == null ? null : [for (final x in j['attachNames'] as List) '$x'],
        readVals: {for (final e in ((j['readVals'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'},
        pages: [for (final p in (j['pages'] as List? ?? [])) '$p'],
        status: j['status'] == 'approved' ? DocStatus.approved : DocStatus.pending,
        doubts: {for (final d in (j['doubts'] as List? ?? [])) '$d'},
        createdAt: DateTime.parse(j['createdAt']),
        approvedAt: j['approvedAt'] == null ? null : DateTime.parse(j['approvedAt']),
        deletedAt: j['deletedAt'] == null ? null : DateTime.parse(j['deletedAt']),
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
        j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      } catch (e) {
        final bak = File('${f.path}.bak');
        if (!await bak.exists()) rethrow;
        j = jsonDecode(await bak.readAsString()) as Map<String, dynamic>;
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
      s._localizePaths();
    }
    return s;
  }

  /// الأرشيف انسخ من جهاز ثاني (كيبل/هارد) بنظام ثاني: مسارات الصفحات والنماذج تتحول لفاصل هذا الجهاز
  /// (الهاتف «/» والويندوز «\»)، حتى الصور والنماذج تنفتح وترتيب الملفات ما يتلخبط.
  void _localizePaths() {
    final sep = Platform.pathSeparator;
    String fix(String p) => p.replaceAll(RegExp(r'[\\/]+'), sep);
    for (final d in docs) {
      for (var i = 0; i < d.pages.length; i++) {
        d.pages[i] = fix(d.pages[i]);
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
    final it = extra['indexTemplates'];
    if (it is Map) {
      for (final k in it.keys.toList()) {
        if (it[k] is String) it[k] = fix(it[k] as String);
      }
    }
  }

  /// يحفظ بأمان: ملف مؤقت ثم استبدال، ونسخة من السابق (حتى انقطاع الكهرباء ما يتلف الأرشيف).
  Future<void> save() async {
    final f = _dbFile;
    await f.parent.create(recursive: true);
    final data = const JsonEncoder.withIndent(' ').convert({
      'version': 1,
      'years': [for (final x in years) x.toJson()],
      'sections': [for (final x in sections) x.toJson()],
      'folders': [for (final x in folders) x.toJson()],
      'docs': [for (final x in docs) x.toJson()],
      'units': [for (final x in units) x.toJson()],
      'log': [for (final x in log) x.toJson()],
      'ownUnit': ownUnit,
      'fileRefParts': fileRefParts,
      'extra': extra,
    });
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(data, flush: true);
    if (await f.exists()) await f.copy('${f.path}.bak');
    await tmp.rename(f.path);
  }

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
    if (sections.any((s) => s.yearId == yearId && arabicKey(s.name) == arabicKey(name))) throw StateError('القسم «$name» موجود بهذي السنة');
    final s = ArchiveSection(id: newId(), yearId: yearId, name: name);
    sections.add(s);
    _log('إضافة قسم', '$name (${yearOf(s).year})');
    return s;
  }

  ArchiveFolder addFolder(String sectionId, String name, String number) {
    // الرقم بس (إذا انكتب ويا الاسم)، والاسم بدون الرقم
    number = folderNumberOnly(plainNumber(number));
    name = stripNumberFromName(name.trim(), number);
    if (name.isEmpty || number.isEmpty) throw StateError('اكتب اسم الاضبارة ورقمها');
    final sec = sections.firstWhere((s) => s.id == sectionId);
    // رقم الاضبارة ما يتكرر بنفس السنة (حتى المطابقة بالرقم ما تلتبس)
    final clash = foldersOfYear(sec.yearId).where((f) => numberKey(f.number) == numberKey(number));
    if (clash.isNotEmpty) throw StateError('رقم الاضبارة ${rtlNumber(number)} مستخدم لـ «${clash.first.name}» بنفس السنة');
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
    return '${f.name} — ${rtlNumber(f.number)} — ${s.name} — ${yearOf(s).year}';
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
    for (final f in folders) {
      await dir(folderPath(f)).create(recursive: true);
    }
  }

  // ───────── الوثائق ─────────

  /// وثيقة جديدة داخل اضبارة: الصفحات تنسخ لمجلدها (الأصل ما يتغير). تبقى «جديدة» لحد الاعتماد.
  Future<ArchiveDoc> addDoc(ArchiveFolder folder, DocKind kind, List<File> pages,
      {String number = '', String fileRef = '', String date = '', String subject = '', String unit = '', Set<String>? doubts}) async {
    final d = ArchiveDoc(
      id: newId(),
      folderId: folder.id,
      kind: kind,
      number: plainNumber(number),
      fileRef: plainNumber(fileRef),
      date: date,
      subject: subject,
      unit: unit.isEmpty && kind == DocKind.outgoing ? ownUnit : unit,
      grade: defaultGrade(folder, kind),
      doubts: doubts,
      createdAt: DateTime.now(),
    );
    docs.add(d);
    await _storePages(d, pages);
    _log('إضافة وثيقة ${kind.label}', '${describe(folder)} — ${d.number.isEmpty ? 'بدون رقم' : rtlNumber(d.number)}');
    return d;
  }

  Future<void> _storePages(ArchiveDoc d, List<File> pages) async {
    await _stage(d, pages);
    await place(d);
  }

  /// يضيف صفحات لوثيقة (للدمج من جهاز ثاني) ويرتبها بمكانها.
  Future<void> putPages(ArchiveDoc d, List<File> files) async {
    await _stage(d, files);
    await place(d);
  }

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

  /// المسارات المطلوبة لصفحات الوثيقة حسب القاعدة: بدون مرفقات ← «812.jpg» بالاضبارة؛
  /// ويه مرفقات ← مجلد «٨١٢» بيه «٨١٢.jpg» (الأصل) والمرفقات «١.jpg»، «٢.jpg»… (طلب عباس 24 ديسمبر 2026)
  List<String> layoutFor(ArchiveDoc d) {
    final base = docPath(d);
    if (d.pages.length <= 1) return [for (final p in d.pages) '$base${_ext(p)}'];
    final name = d.number.trim().isEmpty ? 'الكتاب' : safeName(indicDigits(d.number));
    return [for (var i = 0; i < d.pages.length; i++) _sep(base, '${i == 0 ? name : indicDigits('$i')}${_ext(d.pages[i])}')];
  }

  /// يرتب ملفات الوثيقة بمكانها حسب القاعدة (بعد الإضافة، إضافة مرفق، تغيير الرقم/النوع/الاضبارة).
  /// ما يكتب فوق ملف ثاني: إذا الاسم مأخوذ يصير «(2)».
  Future<void> place(ArchiveDoc d) async {
    final want = layoutFor(d);
    final oldDirs = <String>{for (final p in d.pages) File(p).parent.path};
    final moving = <int, File>{};
    for (var i = 0; i < d.pages.length; i++) {
      if (d.pages[i] == want[i]) continue;
      final src = File(_sep(root.path, d.pages[i]));
      if (!await src.exists()) continue;
      // مرحلتين حتى ما يتصادم اسم جديد ويه اسم قديم بنفس الوثيقة
      final tmp = dir(_sep('.nexa_archive', 'staging'));
      await tmp.create(recursive: true);
      moving[i] = await src.rename(_sep(tmp.path, 'mv_${newId()}${_ext(src.path)}'));
    }
    for (final e in moving.entries) {
      var rel = want[e.key];
      var dst = File(_sep(root.path, rel));
      var n = 2;
      while (await dst.exists()) {
        final ext = _ext(want[e.key]);
        rel = '${want[e.key].substring(0, want[e.key].length - ext.length)} ($n)$ext';
        dst = File(_sep(root.path, rel));
        n++;
      }
      await dst.parent.create(recursive: true);
      await e.value.rename(dst.path);
      d.pages[e.key] = rel;
    }
    // مجلد قديم صار فارغ (مثلاً الوثيقة انتقلت، أو ما بقى بيها مرفقات) ينشال
    final keep = {for (final f in folders) folderPath(f)};
    for (final o in oldDirs) {
      if (keep.contains(o) || o.startsWith('.nexa_archive')) continue;
      final dd = dir(o);
      try {
        if (await dd.exists() && await dd.list().isEmpty) await dd.delete();
      } catch (_) {}
    }
  }

  /// تعديل اسم الاضبارة ورقمها: مجلدها ينتقل ويا الوثائق والنموذج الخاص بيها.
  /// الرقم ينكتب أرقام بس (إذا انكتب ويا الاسم)، والاسم بدون الرقم.
  Future<void> renameFolder(ArchiveFolder f, String name, String number) async {
    number = folderNumberOnly(plainNumber(number));
    name = stripNumberFromName(name.trim(), number);
    if (name.isEmpty || number.isEmpty) throw StateError('اكتب اسم الاضبارة ورقمها');
    final clash = foldersOfYear(sectionOf(f).yearId).where((o) => o.id != f.id && numberKey(o.number) == numberKey(number));
    if (clash.isNotEmpty) throw StateError('الرقم مستخدم لـ «${clash.first.name}»');
    final oldPath = folderPath(f);
    final oldDir = dir(oldPath);
    final oldNumber = f.number;
    f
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
      for (final d in docs.where((d) => d.folderId == f.id)) {
        await place(d);
      }
      try {
        await for (final e in oldDir.list()) {
          if (e is File && RegExp(r'^اضبارة .*\.(xlsx|docx)$').hasMatch(e.uri.pathSegments.last)) await e.delete();
        }
        if (await oldDir.list().isEmpty) await oldDir.delete();
      } catch (_) {}
    } else {
      await target.parent.create(recursive: true);
      await oldDir.rename(target.path);
      for (final d in docs.where((d) => d.folderId == f.id)) {
        for (var i = 0; i < d.pages.length; i++) {
          if (d.pages[i].startsWith(oldPath)) d.pages[i] = newPath + d.pages[i].substring(oldPath.length);
        }
      }
    }
    if (f.template.file.startsWith(oldPath)) f.template.file = newPath + f.template.file.substring(oldPath.length);
    _log('تعديل اضبارة', '$name - $number');
  }

  /// تغيير اسم القسم: مجلده ينتقل ويا كل الاضابير والوثائق والنماذج الخاصة. يرجع اضابيره (لإعادة كتابة سجلاتها).
  Future<List<ArchiveFolder>> renameSection(ArchiveSection sec, String name) async {
    name = name.trim();
    if (name.isEmpty) throw StateError('اكتب اسم القسم');
    if (sections.any((s) => s.id != sec.id && s.yearId == sec.yearId && arabicKey(s.name) == arabicKey(name))) {
      throw StateError('القسم «$name» موجود بهذي السنة');
    }
    final y = '${yearOf(sec).year}';
    final oldPath = _sep(y, safeName(sec.name));
    sec.name = name;
    final newPath = _sep(y, safeName(name));
    final mine = folders.where((f) => f.sectionId == sec.id).toList();
    if (oldPath != newPath) {
      final oldDir = dir(oldPath);
      if (await oldDir.exists()) {
        final target = dir(newPath);
        if (await target.exists()) {
          // مجلد بنفس الاسم موجود: كل وثيقة تنتقل لحالها
          for (final d in docs.where((d) => mine.any((f) => f.id == d.folderId))) {
            await place(d);
          }
        } else {
          await oldDir.rename(target.path);
          for (final d in docs.where((d) => mine.any((f) => f.id == d.folderId))) {
            for (var i = 0; i < d.pages.length; i++) {
              if (d.pages[i].startsWith(oldPath)) d.pages[i] = newPath + d.pages[i].substring(oldPath.length);
            }
          }
        }
      }
      for (final f in mine) {
        if (f.template.file.startsWith(oldPath)) f.template.file = newPath + f.template.file.substring(oldPath.length);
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
    _log('تغيير اسم وحدتي', '«$old» ← «$name» ($n وثيقة صادرة)');
    return n;
  }

  /// اضابير قديمة انكتب رقمها ويا الاسم (مثل «نقل وتعيين الضباط ١/٢/١»): يتصلّح لرقم بس.
  /// يرجع الاضابير الي تصلّحت (حتى تنكتب سجلاتها من جديد).
  Future<List<ArchiveFolder>> fixFolderNumbers() async {
    final fixed = <ArchiveFolder>[];
    for (final f in folders.toList()) {
      final num = folderNumberOnly(plainNumber(f.number));
      final name = stripNumberFromName(f.name, num);
      if (num == f.number && name == f.name) continue;
      try {
        await renameFolder(f, name, num);
        fixed.add(f);
      } catch (_) {}
    }
    return fixed;
  }

  /// ترتيب كل الوثائق على القاعدة الحالية (مرة وحدة بعد التحديث).
  Future<void> relayoutAll() async {
    if (extra['layoutV'] != 4) {
      for (final d in docs) {
        try {
          await place(d);
        } catch (_) {}
      }
      extra['layoutV'] = 4; // 3 = اسم الملف رقم الكتاب بس، 4 = أرقام عربية والمرفقات «١، ٢»
      await save();
    }
    await removeEmptyDocDirs();
  }

  /// مجلدات فارغة داخل الاضابير (بقايا كتاب انتقل أو انحذف) تنشال. مجلدات الاضابير نفسها تبقى.
  Future<int> removeEmptyDocDirs() async {
    var n = 0;
    for (final f in folders) {
      final fd = dir(folderPath(f));
      if (!await fd.exists()) continue;
      try {
        await for (final e in fd.list(followLinks: false)) {
          if (e is Directory && await e.list().isEmpty) {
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
    await _stage(d, files);
    await place(d);
    _log('إضافة مرفق', '${d.number.isEmpty ? d.id : rtlNumber(d.number)}: ${files.length}');
    return files.length;
  }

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
      ch('رقم الاضبارة', d.fileRef, plainNumber(fileRef));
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
      ch('الاضبارة', describe(folderOf(d)), describe(folder));
      d.folderId = folder.id;
      d.doubts.remove('folder');
    }
    await place(d);
    if (changes.isNotEmpty) _log('تعديل وثيقة', changes.join('، '));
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

  void approve(ArchiveDoc d) {
    final miss = missingFields(d);
    if (miss.isNotEmpty) throw StateError('أكمل قبل الاعتماد: ${miss.join('، ')}');
    if (d.doubts.isNotEmpty) throw StateError('صحّح أو أكّد الحقول المشكوك بيها أولاً');
    if (d.grade.isEmpty) d.grade = defaultGrade(folderOf(d), d.kind);
    learnGrade(d.gradeText, d.grade);
    learnFromCorrections(d);
    learnAiFixes(d);
    d.status = DocStatus.approved;
    // وقت الاعتماد يتصاعد دائماً (دفعة كتب تنعتمد بنفس اللحظة على ويندوز): تسلسل السجل يبقى بنفس ترتيب الإضافة
    var at = DateTime.now();
    final last = _lastApprovedAt;
    if (last != null && !at.isAfter(last)) at = last.add(const Duration(microseconds: 1));
    d.approvedAt = _lastApprovedAt = at;
    _log('اعتماد وثيقة', '${describe(folderOf(d))} — ${rtlNumber(d.number)}');
  }

  /// يأكد حقل مشكوك بيه بدون تغيير قيمته.
  void confirmField(ArchiveDoc d, String field) {
    if (d.doubts.remove(field)) _log('تأكيد حقل', '${rtlNumber(d.number)}: $field');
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
    for (final n in ownNames) {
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
    _log('تغيير الصنف', '${rtlNumber(d.number)}: «${d.grade}» ← «$grade»');
    d.grade = grade;
  }

  /// الوثائق المعتمدة لاضبارة بالتسلسل (1 لآخر وحدة)، صادرة وواردة بنفس الجدول.
  List<ArchiveDoc> approvedOf(ArchiveFolder f) {
    final list = docs.where((d) => d.folderId == f.id && !d.isDeleted && d.status == DocStatus.approved).toList()
      ..sort((a, b) {
        final c = a.approvedAt!.compareTo(b.approvedAt!);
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
    d.deletedAt = DateTime.now();
    _log('حذف وثيقة (للسلة)', '${describe(folderOf(d))} — ${rtlNumber(d.number)}');
  }

  /// تراجع عن الاعتماد: ترجع «جديدة» للمراجعة وتطلع من سجل الترحيل (التسلسل يتعاد).
  void unapprove(ArchiveDoc d) {
    if (d.status != DocStatus.approved) return;
    d.status = DocStatus.pending;
    d.approvedAt = null;
    _log('إرجاع للمراجعة', '${describe(folderOf(d))} — ${rtlNumber(d.number)}');
  }

  void restore(ArchiveDoc d) {
    d.deletedAt = null;
    // ترجع بآخر التسلسل (وقت الاسترجاع)
    if (d.status == DocStatus.approved) d.approvedAt = DateTime.now();
    _log('استرجاع وثيقة', '${describe(folderOf(d))} — ${rtlNumber(d.number)}');
  }

  List<ArchiveDoc> get trashed => docs.where((d) => d.isDeleted).toList();

  /// الحذف النهائي للي مرت عليهن 30 يوم (أو وثيقة وحدة بطلب صريح).
  Future<int> purge({DateTime? now, ArchiveDoc? only}) async {
    final t = now ?? DateTime.now();
    final gone = only != null
        ? [only]
        : [for (final d in trashed) if (t.difference(d.deletedAt!).inDays >= trashDays) d];
    for (final d in gone) {
      for (final p in d.pages) {
        final f = File(_sep(root.path, p));
        if (await f.exists()) await f.delete();
      }
      final folder = dir(docPath(d));
      if (await folder.exists() && await folder.list().isEmpty) await folder.delete();
      docs.remove(d);
      _log('حذف نهائي', d.number.isEmpty ? d.id : rtlNumber(d.number));
    }
    return gone.length;
  }

  // ───────── كشف التكرار ─────────

  /// وثائق سابقة بنفس السنة تشبه هذي (نفس الرقم، أو نفس التاريخ والموضوع).
  /// اختلاف السنة وحده ما يخليها مكررة.
  List<DuplicateHit> duplicatesOf(ArchiveDoc d) {
    final year = yearOf(sectionOf(folderOf(d))).id;
    final out = <DuplicateHit>[];
    for (final o in docs) {
      if (o.id == d.id || o.isDeleted) continue;
      if (yearOf(sectionOf(folderOf(o))).id != year) continue;
      final sameNum = d.number.isNotEmpty && numberKey(o.number) == numberKey(d.number);
      final sameSubj = d.subject.isNotEmpty && arabicKey(o.subject) == arabicKey(d.subject);
      final sameDate = d.date.isNotEmpty && o.date == d.date;
      final where = o.folderId == d.folderId ? 'بنفس الاضبارة' : 'باضبارة ثانية (${folderOf(o).name})';
      if (sameNum && o.kind == d.kind && sameDate) {
        out.add(DuplicateHit(o, 'نفس الرقم والتاريخ والنوع $where'));
      } else if (sameNum && o.kind == d.kind) {
        out.add(DuplicateHit(o, 'نفس الرقم ونفس النوع (${o.kind.label}) $where'));
      } else if (sameNum) {
        out.add(DuplicateHit(o, 'نفس الرقم بس النوع مختلف (${o.kind.label}) $where'));
      } else if (sameSubj && sameDate) {
        out.add(DuplicateHit(o, 'نفس الموضوع والتاريخ $where'));
      }
    }
    return out;
  }

  /// تكرار أكيد يوقف الترحيل التلقائي: نفس الرقم ونفس النوع بنفس السنة، وبالواردة لازم نفس الجهة
  /// أو نفس التاريخ (الجهات المختلفة ترقيمها مستقل: كتاب ٥ من سرية وكتاب ٥ من سرية ثانية مو مكررين).
  /// نفس الرقم بنوع ثاني، أو نفس الموضوع والتاريخ برقم ثاني، ما يوقفه (يبقى تنبيه بشاشة الوثيقة).
  List<DuplicateHit> blockingDuplicatesOf(ArchiveDoc d, {Set<String> ignore = const {}}) => [
        for (final h in duplicatesOf(d))
          if (!ignore.contains(h.doc.id) &&
              h.doc.kind == d.kind &&
              numberKey(h.doc.number) == numberKey(d.number) &&
              (d.kind == DocKind.outgoing ||
                  arabicKey(h.doc.unit) == arabicKey(d.unit) ||
                  (d.date.isNotEmpty && h.doc.date == d.date)))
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

/// يكتب ملف (نموذج/سجل/فهرس) بأمان: بملف مؤقت جنبه وبعدين يبدّله مرة وحدة، حتى الملف
/// ما يبقى نص مكتوب إذا البرنامج انسكر أو الجهاز طفى بنص الكتابة، ولا أحد يقراه نص.
Future<void> writeFileAtomic(File f, List<int> bytes) async {
  final tmp = File('${f.path}.nexa_tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  try {
    await tmp.rename(f.path);
  } catch (_) {
    try {
      await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}
