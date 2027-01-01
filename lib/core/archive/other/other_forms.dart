import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../ar_text.dart';
import '../../long_dir.dart' show placeKey;
import '../archive_store.dart' show ArchiveStore, writeFileAtomic;
import '../archive_text.dart';
import 'other_analyze.dart';
import 'other_render.dart';

/// «نماذج أخرى» (طلب عباس 1 يناير 2027): أي جدول أو استمارة غير نماذج الترحيل يفهمها البرنامج ويصنع خانات إملائها.
/// منعزلة عن الأرشفة تماماً: ملف بياناتها وحده، وملفاتها في مجلد «نماذج أخرى» وحده، ولا تمس كتاباً ولا سجلاً ولا فهرساً.

enum OtherType {
  text('نص'),
  long('نص طويل'),
  number('رقم'),
  date('تاريخ'),
  choice('اختيار من قائمة'),
  seq('تسلسل تلقائي');

  const OtherType(this.label);
  final String label;
}

/// خانة إملاء. [at] مكانها في النموذج: «c:3» عمود من الجدول، أو فراغ («p:12:0» فقرة وورد، «x:4:2:0» خلية إكسل…).
class OtherField {
  OtherField({required this.id, required this.title, required this.at, this.type = OtherType.text, List<String>? options, this.required = false, this.hidden = false, this.head = false, this.preset = '', this.original = ''}) : options = options ?? [];
  final String id, at;

  /// عنوانها كما في النموذج (يبقى للرجوع إليه إن غُيّر [title]).
  final String original;
  String title, preset;
  OtherType type;
  List<String> options;
  bool required, hidden;

  /// فراغ في أعلى ورقة الجدول أو أسفلها: يُملأ مرة واحدة للنموذج كله.
  final bool head;

  int get col => at.startsWith('c:') ? int.parse(at.substring(2)) : -1;

  Map<String, dynamic> toJson() => {
        'id': id, 'title': title, 'at': at, 'type': type.name, //
        if (options.isNotEmpty) 'options': options,
        if (required) 'required': true,
        if (hidden) 'hidden': true,
        if (head) 'head': true,
        if (preset.isNotEmpty) 'preset': preset,
        if (original.isNotEmpty) 'original': original,
      };
  static OtherField fromJson(Map<String, dynamic> j) => OtherField(
        id: '${j['id']}',
        title: '${j['title']}',
        at: '${j['at']}',
        type: OtherType.values.where((t) => t.name == j['type']).firstOrNull ?? OtherType.text,
        options: [for (final x in j['options'] as List? ?? const []) '$x'],
        required: j['required'] == true,
        hidden: j['hidden'] == true,
        head: j['head'] == true,
        preset: '${j['preset'] ?? ''}',
        original: '${j['original'] ?? ''}',
      );
  OtherField copy() => fromJson(toJson());
}

/// إدخال واحد: صف في الجدول، أو ورقة من الاستمارة.
class OtherEntry {
  OtherEntry({required this.id, required this.values, required this.pos, required this.created, this.updated = 0, this.deletedAt, this.file = ''});
  final String id;
  Map<String, String> values;

  /// ترتيبه (كسر بين جارَيه عند النقل).
  double pos;
  final int created;
  int updated;
  int? deletedAt;

  /// ملفه المكتوب (للاستمارات).
  String file;
  bool get deleted => deletedAt != null;

  Map<String, dynamic> toJson() => {'id': id, 'v': values, 'pos': pos, 'at': created, 'u': updated, if (deletedAt != null) 'del': deletedAt, if (file.isNotEmpty) 'file': file};
  static OtherEntry fromJson(Map<String, dynamic> j) => OtherEntry(
        id: '${j['id']}',
        values: {for (final e in (j['v'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
        pos: (j['pos'] as num? ?? 0).toDouble(),
        created: (j['at'] as num? ?? 0).toInt(),
        updated: (j['u'] as num? ?? 0).toInt(),
        deletedAt: (j['del'] as num?)?.toInt(),
        file: '${j['file'] ?? ''}',
      );
}

class OtherForm {
  OtherForm({required this.id, required this.name, required this.template, required this.table, required this.sheet, this.headerRow = -1, this.rows = 0, required this.fields, Map<String, String>? head, List<OtherEntry>? entries, required this.created, this.updated = 0, this.deletedAt, this.file = '', this.sum = ''})
      : head = head ?? {},
        entries = entries ?? [];
  final String id;
  String name;

  /// ملف النموذج الأصلي داخل بيانات المشروع (لا يُكتب فيه أبداً).
  String template;

  /// true: كل إدخال صف في جدول واحد. false: كل إدخال ورقة مستقلة.
  bool table;

  /// الورقة (إكسل) أو الجدول (وورد)، وآخر صف من عناوينه، وعدد صفوفه المهيأة للكتابة.
  int sheet, headerRow, rows;
  List<OtherField> fields;
  Map<String, String> head;
  final List<OtherEntry> entries;
  final int created;
  int updated;
  int? deletedAt;

  /// الملف المكتوب (للجداول) وبصمته كما كتبه البرنامج: إن تغيّر بيد المستخدم لا يُكتب فوقه بلا نسخة منه.
  String file, sum;
  bool get deleted => deletedAt != null;
  bool get word => template.toLowerCase().endsWith('.docx');

  /// الإدخالات الظاهرة بترتيبها.
  List<OtherEntry> get live => [for (final e in entries) if (!e.deleted) e]..sort((a, b) => a.pos != b.pos ? a.pos.compareTo(b.pos) : a.id.compareTo(b.id));

  /// خانات تُملأ مع كل إدخال، وخانات تُملأ مرة واحدة.
  List<OtherField> get inputs => [for (final f in fields) if (!f.hidden && !f.head && f.type != OtherType.seq) f];
  List<OtherField> get heads => [for (final f in fields) if (!f.hidden && f.head) f];

  /// اسم الإدخال في القوائم: أول خانتين نصيتين مكتوبتين.
  String titleOf(OtherEntry e) {
    final l = [
      for (final f in inputs)
        if (f.type == OtherType.text && (e.values[f.id] ?? '').trim().isNotEmpty) e.values[f.id]!.trim()
    ];
    if (l.isEmpty) l.addAll([for (final f in inputs) if ((e.values[f.id] ?? '').trim().isNotEmpty) e.values[f.id]!.trim()]);
    return l.isEmpty ? 'بلا بيانات' : l.take(2).join(' — ');
  }

  Map<String, dynamic> meta() => {
        'id': id, 'name': name, 'template': template, 'table': table, 'sheet': sheet, 'headerRow': headerRow, 'rows': rows, //
        'fields': [for (final f in fields) f.toJson()], 'head': head, 'at': created, 'u': updated,
        if (deletedAt != null) 'del': deletedAt,
        if (file.isNotEmpty) 'file': file,
        if (sum.isNotEmpty) 'sum': sum,
      };
  void take(Map<String, dynamic> j) {
    final x = fromJson(j);
    name = x.name;
    template = x.template;
    table = x.table;
    sheet = x.sheet;
    headerRow = x.headerRow;
    rows = x.rows;
    fields = x.fields;
    head = x.head;
    deletedAt = x.deletedAt;
  }

  static OtherForm fromJson(Map<String, dynamic> j) => OtherForm(
        id: '${j['id']}',
        name: '${j['name']}',
        template: '${j['template']}',
        table: j['table'] == true,
        sheet: (j['sheet'] as num? ?? 0).toInt(),
        headerRow: (j['headerRow'] as num? ?? -1).toInt(),
        rows: (j['rows'] as num? ?? 0).toInt(),
        fields: [for (final f in j['fields'] as List? ?? const []) OtherField.fromJson((f as Map).cast<String, dynamic>())],
        head: {for (final e in (j['head'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
        entries: [for (final e in j['entries'] as List? ?? const []) OtherEntry.fromJson((e as Map).cast<String, dynamic>())],
        created: (j['at'] as num? ?? 0).toInt(),
        updated: (j['u'] as num? ?? 0).toInt(),
        deletedAt: (j['del'] as num?)?.toInt(),
        file: '${j['file'] ?? ''}',
        sum: '${j['sum'] ?? ''}',
      );
}

/// عملية يمكن التراجع عنها: ما تغيّر فقط، قبلها وبعدها. المفتاح «f:النموذج» أو «e:النموذج:الإدخال».
class OtherStep {
  OtherStep(this.label, this.at, this.before, this.after, {this.redo = false});
  final String label;
  final DateTime at;
  final Map<String, dynamic> before, after;
  final bool redo;
  Map<String, dynamic> toJson() => {'label': label, 'at': at.toIso8601String(), 'before': before, 'after': after, if (redo) 'redo': true};
  static OtherStep fromJson(Map<String, dynamic> j) => OtherStep('${j['label']}', DateTime.parse('${j['at']}'), (j['before'] as Map).cast<String, dynamic>(), (j['after'] as Map).cast<String, dynamic>(), redo: j['redo'] == true);
}

class OtherMerge {
  int forms = 0, entries = 0, changed = 0;
  bool get any => forms + entries + changed > 0;
}

/// مجلد الملفات المكتوبة الظاهر في المشروع.
const otherDirName = 'نماذج أخرى';

class OtherStore {
  OtherStore._(this.root);
  final Directory root;
  final forms = <OtherForm>[];

  /// محذوف نهائياً (رقمه ← وقته): حتى لا يعود من جهاز آخر.
  final gone = <String, int>{};
  final steps = <OtherStep>[];
  static const trashDays = 30, _maxSteps = 60;
  static final _sep = Platform.pathSeparator;

  static String get dataDir => '.nexa_archive${_sep}other';
  File get _db => File('${root.path}$_sep$dataDir${_sep}forms.json');
  File get _undoDb => File('${root.path}$_sep$dataDir${_sep}undo.json');
  File fileAt(String rel) => File('${root.path}$_sep${rel.replaceAll('/', _sep)}');
  static int now() => DateTime.now().millisecondsSinceEpoch;
  static var _n = 0;
  static String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_n++ % 1296).toRadixString(36).padLeft(2, '0')}';

  List<OtherForm> get live => [for (final f in forms) if (!f.deleted) f]..sort((a, b) => a.created.compareTo(b.created));
  OtherForm? form(String id) => forms.where((f) => f.id == id).firstOrNull;

  static Future<OtherStore> open(Directory root) async {
    final s = OtherStore._(root);
    for (final f in [s._db, File('${s._db.path}.bak')]) {
      if (!await f.exists()) continue;
      try {
        s._take(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
        break;
      } catch (_) {
        // تالف: نسخته السابقة
        s.forms.clear();
        s.gone.clear();
      }
    }
    try {
      if (await s._undoDb.exists()) s.steps.addAll([for (final x in jsonDecode(await s._undoDb.readAsString()) as List) OtherStep.fromJson((x as Map).cast<String, dynamic>())]);
    } catch (_) {
      // التراجع القديم فقط
    }
    return s;
  }

  static final _shared = <String, Future<OtherStore>>{};

  /// نسخة واحدة مفتوحة لكل مشروع: الشاشات والمزامنة تعمل على البيانات نفسها.
  static Future<OtherStore> of(Directory root) => _shared[placeKey(root.path)] ??= open(root).then((s) async {
        await s.sweep();
        return s;
      });
  static void forget() => _shared.clear();

  /// في الحزمة أو المشروع [root] نماذج أخرى؟
  static Future<bool> has(Directory root) => File('${root.path}$_sep$dataDir${_sep}forms.json').exists();

  /// يدمج ما في حزمة جهاز آخر ([entry]: مسار ← محتواه). لا شيء فيها = null.
  static Future<OtherMerge?> mergePackage(Directory root, Uint8List? Function(String rel) entry) async {
    final b = entry('.nexa_archive/other/forms.json');
    if (b == null) return null;
    final Map<String, dynamic> j;
    try {
      j = jsonDecode(utf8.decode(b)) as Map<String, dynamic>;
    } catch (_) {
      return null; // تالفة في الحزمة: بقية المشروع تندمج
    }
    return (await of(root)).merge(j, (rel) async => entry(rel));
  }

  void _take(Map<String, dynamic> j) {
    forms.addAll([for (final f in j['forms'] as List? ?? const []) OtherForm.fromJson((f as Map).cast<String, dynamic>())]);
    gone.addAll({for (final e in (j['gone'] as Map? ?? const {}).entries) '${e.key}': (e.value as num).toInt()});
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'forms': [
          for (final f in forms) {...f.meta(), 'entries': [for (final e in f.entries) e.toJson()]}
        ],
        if (gone.isNotEmpty) 'gone': gone,
      };

  Future<void> save() async {
    await _db.parent.create(recursive: true);
    if (await _db.exists()) {
      try {
        jsonDecode(await _db.readAsString());
        await _db.copy('${_db.path}.bak');
      } catch (_) {
        // الموجود تالف: لا يُبدَّل به النسخة السليمة
      }
    }
    await writeFileAtomic(_db, utf8.encode(jsonEncode(toJson())));
  }

  Map<String, String> _flat() => {
        for (final f in forms) ...{
          'f:${f.id}': jsonEncode({...f.meta()}..remove('u')..remove('file')..remove('sum')),
          for (final e in f.entries) 'e:${f.id}:${e.id}': jsonEncode({...e.toJson()}..remove('u')..remove('file')),
        }
      };

  /// كل تغيير يمر من هنا: يُحفظ، وتُكتب ملفاته، ويُسجَّل للتراجع. يرجع تنبيهاً إن لم يُكتب ملف.
  Future<String> change(String label, void Function() f, {bool undoable = true}) async {
    final was = _flat();
    f();
    final (before, after) = _diff(was, _flat());
    if (before.isEmpty) return '';
    _stamp(before.keys);
    if (undoable) await _push(OtherStep(label, DateTime.now(), before, after));
    await save();
    return write(_formsOf(before.keys));
  }

  static (Map<String, dynamic>, Map<String, dynamic>) _diff(Map<String, String> was, Map<String, String> now) {
    final before = <String, dynamic>{}, after = <String, dynamic>{};
    for (final k in {...was.keys, ...now.keys}) {
      if (was[k] == now[k]) continue;
      before[k] = was[k] == null ? null : jsonDecode(was[k]!);
      after[k] = now[k] == null ? null : jsonDecode(now[k]!);
    }
    return (before, after);
  }

  void _stamp(Iterable<String> keys) {
    final t = now();
    for (final k in keys) {
      final p = k.split(':'), f = form(p[1]);
      if (f == null) continue;
      p.length == 2 ? f.updated = t : f.entries.where((e) => e.id == p[2]).firstOrNull?.updated = t;
    }
  }

  Set<String> _formsOf(Iterable<String> keys) => {for (final k in keys) k.split(':')[1]};

  Future<void> _push(OtherStep x) async {
    steps.add(x);
    final cut = DateTime.now().subtract(const Duration(days: 14));
    steps.removeWhere((s) => s.at.isBefore(cut));
    if (steps.length > _maxSteps) steps.removeRange(0, steps.length - _maxSteps);
    await _undoDb.parent.create(recursive: true);
    await writeFileAtomic(_undoDb, utf8.encode(jsonEncode([for (final s in steps) s.toJson()])));
  }

  /// يرجع ما غيّرته العملية فقط؛ ما عُدّل بعدها في غيرها يبقى. التراجع نفسه يُعاد.
  Future<String> undo(OtherStep x) async {
    final back = <String, dynamic>{};
    for (final e in x.before.entries) {
      final p = e.key.split(':'), v = e.value as Map?, f = form(p[1]);
      if (p.length == 2) {
        back[e.key] = f == null ? null : jsonDecode(jsonEncode(f.meta()));
        if (v == null) {
          if (f != null) f.deletedAt = now(); // لم يكن موجوداً: إلى السلة لا إلى العدم
        } else if (f != null) {
          f.take(v.cast<String, dynamic>());
        } else {
          forms.add(OtherForm.fromJson(v.cast<String, dynamic>()));
          gone.remove(p[1]);
        }
        continue;
      }
      if (f == null) continue;
      final i = f.entries.indexWhere((y) => y.id == p[2]);
      back[e.key] = i < 0 ? null : f.entries[i].toJson();
      if (v == null) {
        if (i >= 0) f.entries[i].deletedAt = now();
      } else {
        final y = OtherEntry.fromJson(v.cast<String, dynamic>());
        if (i >= 0) y.file = f.entries[i].file;
        gone.remove(y.id);
        i >= 0 ? f.entries[i] = y : f.entries.add(y);
      }
    }
    steps.remove(x);
    _stamp(x.before.keys);
    await _push(OtherStep(x.label, DateTime.now(), back, const {}, redo: !x.redo));
    await save();
    return write(_formsOf(x.before.keys));
  }

  // ───── النماذج والإدخالات ─────

  /// يضيف نموذجاً بعد مراجعته. [take]: ما كان مكتوباً فيه يصير إدخالات.
  Future<(OtherForm, String)> add(OtherDraft d, {bool take = true}) async {
    final id = newId(), rel = '$dataDir$_sep$id${d.word ? '.docx' : '.xlsx'}';
    final f = fileAt(rel);
    await f.parent.create(recursive: true);
    await writeFileAtomic(f, d.bytes);
    final t = now();
    final form = OtherForm(
        id: id, name: freeName(d.name), template: rel.replaceAll(r'\', '/'), table: d.table, sheet: d.sheet, headerRow: d.headerRow, rows: d.rows, fields: [for (final x in d.fields) x.copy()], head: {...d.head}, created: t, updated: t);
    if (take) {
      for (final (i, r) in d.existing.indexed) {
        form.entries.add(OtherEntry(id: newId(), values: {...r}, pos: i + 1, created: t, updated: t));
      }
    }
    final why = await change('إضافة نموذج «${form.name}»', () => forms.add(form));
    return (form, why);
  }

  /// اسم لا يتكرر بين النماذج (اسمه اسم مجلده).
  String freeName(String name, {String? except}) {
    final base = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim().replaceAll(RegExp(r'^\.+|\.+$'), '');
    final b = base.isEmpty ? 'نموذج' : (base.length > 60 ? base.substring(0, 60).trim() : base);
    for (var i = 1;; i++) {
      final n = i == 1 ? b : '$b ($i)';
      if (!forms.any((f) => f.id != except && arabicKey(f.name) == arabicKey(n))) return n;
    }
  }

  Future<String> putEntry(OtherForm f, Map<String, String> values, {OtherEntry? edit, OtherEntry? after}) {
    final v = {for (final e in values.entries) if (e.value.trim().isNotEmpty) e.key: e.value.trim()};
    if (edit != null) return change('تعديل «${f.titleOf(edit)}» في ${f.name}', () => edit.values = v);
    final e = OtherEntry(id: newId(), values: v, pos: after == null ? _end(f) : _between(f, after), created: now());
    return change('إضافة «${f.titleOf(e)}» إلى ${f.name}', () => f.entries.add(e));
  }

  double _end(OtherForm f) => f.entries.fold(0.0, (a, e) => e.pos > a ? e.pos : a) + 1;
  double _between(OtherForm f, OtherEntry a) {
    final l = f.live, i = l.indexOf(a);
    return i < 0 || i == l.length - 1 ? _end(f) : (a.pos + l[i + 1].pos) / 2;
  }

  Future<String> deleteEntries(OtherForm f, Iterable<OtherEntry> l) {
    final x = l.toList();
    return change(x.length == 1 ? 'حذف «${f.titleOf(x.single)}» من ${f.name}' : 'حذف ${counted(x.length, 'سطر', gen: true)} من ${f.name}', () {
      final t = now();
      for (final e in x) {
        e.deletedAt = t;
      }
    });
  }

  Future<String> restoreEntries(OtherForm f, Iterable<OtherEntry> l) => change('استرجاع إلى ${f.name}', () {
        for (final e in l.toList()) {
          e.deletedAt = null;
        }
      });

  /// ينقل إدخالاً إلى الموضع [to] (من 0) بين الظاهرة.
  Future<String> moveEntry(OtherForm f, OtherEntry e, int to) => change('نقل «${f.titleOf(e)}» في ${f.name}', () {
        final l = f.live..remove(e), i = to.clamp(0, l.length);
        e.pos = l.isEmpty ? 1 : (i == 0 ? l.first.pos - 1 : (i == l.length ? l.last.pos + 1 : (l[i - 1].pos + l[i].pos) / 2));
        // فراغات الكسور ضاقت: ترقيم جديد
        final n = f.live;
        for (var k = 1; k < n.length; k++) {
          if (n[k].pos - n[k - 1].pos < 1e-6) {
            for (final (q, y) in n.indexed) {
              y.pos = q + 1;
            }
            break;
          }
        }
      });

  Future<String> deleteForm(OtherForm f) => change('حذف نموذج «${f.name}»', () => f.deletedAt = now());
  Future<String> restoreForm(OtherForm f) => change('استرجاع نموذج «${f.name}»', () => f.deletedAt = null);

  /// حذف نهائي من سلة «نماذج أخرى». لا تراجع عنه.
  Future<void> purge({Iterable<OtherForm> forms_ = const [], Map<OtherForm, List<OtherEntry>> entries = const {}}) async {
    final t = now();
    for (final f in forms_.toList()) {
      gone[f.id] = t;
      forms.remove(f);
      try {
        await fileAt(f.template).delete();
      } on FileSystemException {
        // غير موجود
      }
    }
    for (final e in entries.entries) {
      for (final x in e.value) {
        gone[x.id] = t;
      }
      e.key.entries.removeWhere(e.value.contains);
    }
    steps.removeWhere((s) => s.before.keys.any((k) => gone.containsKey(k.split(':').last)));
    await save();
  }

  /// ما مضى عليه 30 يوماً في السلة.
  Future<void> sweep([int? at]) async {
    final cut = (at ?? now()) - trashDays * 86400000;
    final f = [for (final x in forms) if (x.deleted && x.deletedAt! < cut) x];
    final e = {
      for (final x in forms)
        if (!f.contains(x) && x.entries.any((y) => y.deleted && y.deletedAt! < cut)) x: [for (final y in x.entries) if (y.deleted && y.deletedAt! < cut) y]
    };
    gone.removeWhere((_, t) => t < cut - 180 * 86400000);
    if (f.isNotEmpty || e.isNotEmpty) await purge(forms_: f, entries: e);
  }

  // ───── الملفات المكتوبة ─────

  String _dirOf(OtherForm f) => '$otherDirName/${f.name}';

  Future<void> _drop(String rel) async {
    if (rel.isEmpty) return;
    final f = fileAt(rel);
    try {
      if (await f.exists()) await f.delete();
      if (await f.parent.exists() && await f.parent.list().isEmpty) await f.parent.delete();
      final top = Directory('${root.path}$_sep$otherDirName');
      if (await top.exists() && await top.list().isEmpty) await top.delete();
    } on FileSystemException {
      // مفتوح في برنامج آخر: يبقى
    }
  }

  static String sumOf(List<int> b) => ArchiveStore.sumOf(b is Uint8List ? b : Uint8List.fromList(b));

  /// يكتب ملفات النماذج [ids] من نموذجها الأصلي وإدخالاتها. يرجع سبب ما لم يُكتب، أو ''.
  /// غيّر المستخدم الملف بنفسه في إكسل: نسخته تبقى بجانبه ولا تضيع.
  Future<String> write(Iterable<String> ids) async {
    final why = <String>[];
    for (final id in ids) {
      final f = form(id);
      if (f == null) continue;
      try {
        f.table ? await _writeTable(f) : await _writeSheets(f);
      } on FileSystemException {
        why.add('لم يُكتب ملف «${f.name}»: أغلقه إن كان مفتوحاً في برنامج آخر. بياناتك محفوظة وسيُكتب مع أول تغيير');
      } catch (_) {
        why.add('تعذّرت كتابة ملف «${f.name}». بياناتك محفوظة');
      }
    }
    await save();
    return why.join('\n');
  }

  Future<void> _keepEdited(File f, String sum) async {
    if (sum.isEmpty || !await f.exists() || sumOf(await f.readAsBytes()) == sum) return;
    final dot = f.path.lastIndexOf('.'), d = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    final base = '${f.path.substring(0, dot)} (معدّل باليد ${d.year}-${two(d.month)}-${two(d.day)}';
    for (var i = 1;; i++) {
      final to = File('$base${i == 1 ? '' : ' $i'})${f.path.substring(dot)}');
      if (await to.exists()) continue;
      await f.copy(to.path);
      return;
    }
  }

  Future<void> _writeTable(OtherForm f) async {
    final ext = f.word ? '.docx' : '.xlsx', want = f.deleted ? '' : '${_dirOf(f)}/${f.name}$ext';
    if (f.file.isNotEmpty) await _keepEdited(fileAt(f.file), f.sum);
    if (f.file != want) {
      await _drop(f.file);
      f.file = f.sum = '';
    }
    if (want.isEmpty) return;
    final out = renderOther(f, await fileAt(f.template).readAsBytes());
    final to = fileAt(want);
    await to.parent.create(recursive: true);
    await writeFileAtomic(to, out);
    f
      ..file = want
      ..sum = sumOf(out);
  }

  Future<void> _writeSheets(OtherForm f) async {
    final ext = f.word ? '.docx' : '.xlsx', used = <String>{};
    Uint8List? tpl;
    for (final e in f.entries.where((e) => f.deleted || e.deleted)) {
      await _drop(e.file);
      e.file = '';
    }
    if (f.deleted) return;
    final live = f.live, sums = <String, String>{for (final x in f.sum.split('|')) if (x.contains('=')) x.split('=').first: x.split('=').last};
    for (final e in live) {
      var name = f.titleOf(e).replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F]'), '-').trim();
      if (name.length > 70) name = name.substring(0, 70).trim();
      var want = '';
      for (var i = 1;; i++) {
        want = '${_dirOf(f)}/$name${i == 1 ? '' : ' ($i)'}$ext';
        if (used.add(want.toLowerCase())) break;
      }
      final key = sumOf(utf8.encode(jsonEncode([e.values, for (final x in f.fields) x.toJson(), f.head, f.template])));
      final at = fileAt(want);
      if (e.file == want && sums[e.id] == key && await at.exists()) continue; // لم يتغير
      tpl ??= await fileAt(f.template).readAsBytes();
      final out = renderOther(f, tpl, only: e);
      if (e.file != want) await _drop(e.file);
      await at.parent.create(recursive: true);
      await writeFileAtomic(at, out);
      e.file = want;
      sums[e.id] = key;
    }
    final ids = {for (final e in live) e.id};
    f.sum = [for (final x in sums.entries) if (ids.contains(x.key)) '${x.key}=${x.value}'].join('|');
  }

  // ───── الدمج بين الأجهزة ─────

  /// يدمج بيانات جهاز آخر: لكل نموذج وإدخال يبقى الأحدث، والمحذوف نهائياً لا يعود. [template] يجلب ملف النموذج.
  Future<OtherMerge> merge(Map<String, dynamic> j, Future<Uint8List?> Function(String rel) template) async {
    final rep = OtherMerge(), other = OtherStore._(root).._take(j), touched = <String>{}, was = _flat();
    for (final e in other.gone.entries) {
      if ((gone[e.key] ?? 0) < e.value) gone[e.key] = e.value;
    }
    for (final x in other.forms) {
      if (gone.containsKey(x.id)) continue;
      var f = form(x.id);
      Future<bool> bring(String rel) async {
        final to = fileAt(rel);
        if (await to.exists()) return true;
        final b = await template(rel);
        if (b == null || rel.contains('..')) return false;
        await to.parent.create(recursive: true);
        await writeFileAtomic(to, b);
        return true;
      }

      if (f == null) {
        if (!await bring(x.template)) continue;
        final name = freeName(x.name);
        f = OtherForm.fromJson({...x.meta(), 'name': name, 'file': '', 'sum': ''});
        forms.add(f);
        rep.forms++;
        touched.add(f.id);
      } else if (x.updated > f.updated && await bring(x.template)) {
        final name = freeName(x.name, except: f.id);
        f
          ..take({...x.meta(), 'name': name})
          ..updated = x.updated;
        rep.changed++;
        touched.add(f.id);
      }
      for (final e in x.entries) {
        if (gone.containsKey(e.id)) continue;
        final i = f.entries.indexWhere((y) => y.id == e.id);
        if (i >= 0 && f.entries[i].updated >= e.updated) continue;
        final n = OtherEntry.fromJson(e.toJson())..file = i < 0 ? '' : f.entries[i].file;
        i < 0 ? f.entries.add(n) : f.entries[i] = n;
        i < 0 ? rep.entries++ : rep.changed++;
        touched.add(f.id);
      }
    }
    for (final f in forms.toList()) {
      if (gone.containsKey(f.id)) {
        f.deletedAt ??= now();
        await write([f.id]);
        forms.remove(f);
        continue;
      }
      if (f.entries.any((e) => gone.containsKey(e.id))) {
        for (final e in f.entries.where((e) => gone.containsKey(e.id))) {
          await _drop(e.file);
        }
        f.entries.removeWhere((e) => gone.containsKey(e.id));
        touched.add(f.id);
      }
    }
    final (before, after) = _diff(was, _flat());
    if (before.isNotEmpty) await _push(OtherStep('دمج من جهاز آخر', DateTime.now(), before, after));
    await save();
    if (touched.isNotEmpty) await write(touched);
    return rep;
  }
}
