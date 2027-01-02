import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../ar_text.dart';
import 'archive_delete.dart';
import 'archive_stamp.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'zip_box.dart';

/// التراجع عن آخر العمليات في الأرشفة كلها (طلب عباس 1 يناير 2027): إضافة وحذف وتعديل ونقل وأسماء وأرقام ونماذج ومرجع.
///
/// بعد كل حفظ تُقارن البيانات بما قبله، وما تغيّر يُسجَّل بقيمته السابقة وبصمة قيمته الجديدة. التراجع يعيد كل شيء ما زال
/// كما تركته العملية؛ وما تغيّر بعدها يبقى ويُذكر. التراجع نفسه عملية تُسجَّل، فالتراجع عنه «إعادة».
/// الصور والنماذج التي أزالتها العملية محفوظة خارج الأرشيف ([hold]) حتى تعود.

class UndoStep {
  UndoStep(this.at, this.label, this.detail, this.before, this.after, {this.redo = false});
  final DateTime at;
  final String label, detail;

  /// المفتاح ← قيمته قبل العملية (null: لم يكن موجوداً)، وبصمتها بعدها (null: لم يعد موجوداً).
  final Map<String, String?> before, after;

  /// هذه العملية كانت تراجعاً: التراجع عنها إعادة.
  final bool redo;
  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 'label': label, 'detail': detail, 'before': before, 'after': after, if (redo) 'redo': true};
  static UndoStep fromJson(Map j) => UndoStep(DateTime.parse('${j['at']}'), '${j['label']}', '${j['detail']}', {for (final e in (j['before'] as Map).entries) '${e.key}': e.value as String?},
      {for (final e in (j['after'] as Map).entries) '${e.key}': e.value as String?},
      redo: j['redo'] == true);

  int _n(String kind, bool Function(bool had, bool has) f) => before.keys.where((k) => k.startsWith('$kind:') && f(before[k] != null, after[k] != null)).length;

  /// «أُضيفت 3 وثائق، عُدّلت إضبارة واحدة».
  String get summary {
    final out = <String>[];
    for (final (k, noun) in const [('year', 'سنة'), ('sec', 'قسم'), ('fol', 'إضبارة'), ('doc', 'وثيقة')]) {
      for (final (verb, f) in [
        ('إضافة', (bool a, bool b) => !a && b),
        ('حذف', (bool a, bool b) => a && !b),
        ('تعديل', (bool a, bool b) => a && b),
      ]) {
        final n = _n(k, f);
        if (n > 0) out.add('$verb ${counted(n, noun, gen: true)}');
      }
    }
    if (before.keys.any((k) => k.startsWith('x:') || k.startsWith('unit:'))) out.add('المرجع أو النماذج');
    return out.join('، ');
  }
}

class UndoReport {
  int done = 0;

  /// تعذّر بعضه لأن ملفاً مفتوح في برنامج آخر: تبقى العملية في القائمة لإكمالها.
  bool locked = false;

  /// ما بقي لأنه تغيّر بعد العملية، أو لأن صورته لم تعد محفوظة.
  final kept = <String>[];
  final folders = <ArchiveFolder>{};
  final years = <String>{};
}

const _extras = ['folderRefs', 'sectionKeys', 'yearUnits', 'gradeTemplates', 'yearGradeTemplates', 'bookTemplates', 'indexTemplates', 'indexMaps', 'coverTemplate', 'coverLines', 'formation', 'oldYears', 'syncId'];

class ArchiveUndo {
  ArchiveUndo(this.s, this.dir);
  final ArchiveStore s;

  /// خارج مجلد الأرشيف (لا يدخل في النسخ ولا في النقل).
  final Directory dir;
  static const keepSteps = 40, keepDays = 14, _maxHold = 600 * 1024 * 1024;
  final steps = <UndoStep>[];
  Map<String, String> _base = {};
  var _logAt = 0, _group = 0;
  String? _label;
  var _detail = '';
  bool _redo = false;
  Object? lastError;

  Directory get hold => Directory('${dir.path}${Platform.pathSeparator}hold');
  Directory get _stepsDir => Directory('${dir.path}${Platform.pathSeparator}steps');

  /// لكل خطوة ملفها: حذف سنة كبيرة لا يُعاد كتابته مع كل حفظ بعده.
  final _written = <UndoStep, File>{};

  /// يُفتح بعد أن يكتمل فتح الأرشيف.
  Future<void> start() async {
    try {
      if (await _stepsDir.exists()) {
        for (final f in (await _stepsDir.list().where((e) => e is File && e.path.endsWith('.json')).cast<File>().toList())..sort((a, b) => a.path.compareTo(b.path))) {
          try {
            final x = UndoStep.fromJson(jsonDecode(await f.readAsString()) as Map);
            steps.add(x);
            _written[x] = f;
          } catch (_) {
            await f.delete(); // تالف: هذه الخطوة وحدها
          }
        }
      }
    } catch (_) {
      // المجلد لا يُقرأ: نبدأ بلا خطوات، والعمل لا يتأثر
    }
    _base = await _snap();
    _mark();
    s.onGone = (ref, bytes) => _hold(ArchiveStore.sumOf(bytes), bytes);
    s.afterSave = record;
  }

  void _mark() => _logAt = s.log.length;

  /// عملية واحدة للمستخدم فيها أكثر من حفظ: خطوة تراجع واحدة.
  /// [merge]: دمج اختاره المستخدم، فيُتراجع عنه (المزامنة التلقائية لا تُسجَّل).
  Future<T> group<T>(String label, Future<T> Function() f, {String detail = '', bool merge = false}) async {
    _group++;
    try {
      return await f();
    } finally {
      _group--;
      if (_group == 0) {
        _label = label;
        _detail = detail;
        if (merge) s.mergedNow = false;
        await record();
        _label = null;
      }
    }
  }

  // ───── ما يُقارن ─────

  final _docCache = <String, (int, String)>{};
  final _tplCache = <String, (int, int, String)>{};

  String _doc(ArchiveDoc d) {
    final sums = [for (final p in d.pages) s.sumAt(p) ?? '?'];
    final h = Object.hash(d.folderId, d.kind, d.number, d.fileRef, d.date, d.subject, d.unit, d.grade, d.inRef, d.series, d.status, d.approvedAt, d.deletedAt,
        Object.hashAll(sums), Object.hashAll(d.okDups), Object.hashAll(d.attachNames ?? const []), Object.hash(d.gradeText, Object.hashAll(d.doubts), Object.hashAll(d.cells.values), d.src));
    final had = _docCache[d.id];
    if (had != null && had.$1 == h) return had.$2;
    // أوقات المزامنة ليست من المحتوى: وثيقة رجعت بالتراجع هي نفسها، فيُتراجع عمّا قبلها أيضاً
    final j = jsonEncode({...d.toJson(), 'pages': sums, 'ext': [for (final p in d.pages) _ext(p)]}
      ..remove('editedAt')
      ..remove('was')
      ..remove('returnedAt'));
    _docCache[d.id] = (h, j);
    return j;
  }

  static String _ext(String p) {
    final n = p.split(RegExp(r'[\\/]')).last, i = n.lastIndexOf('.');
    return i <= 0 ? '.jpg' : n.substring(i).toLowerCase();
  }

  /// بصمة ملف النموذج، ونسخة منه في [hold] من أول ما يُرى (النموذج الجديد بالاسم نفسه يأخذ مكانه).
  Future<String> _tpl(String rel) async {
    final f = File('${s.root.path}${Platform.pathSeparator}$rel');
    try {
      final st = await f.stat();
      if (st.type == FileSystemEntityType.notFound) return '';
      final t = st.modified.millisecondsSinceEpoch, had = _tplCache[rel];
      if (had != null && had.$1 == st.size && had.$2 == t) return had.$3;
      final b = await f.readAsBytes(), sum = ArchiveStore.sumOf(b);
      await _hold(sum, b);
      _tplCache[rel] = (st.size, t, sum);
      return sum;
    } catch (_) {
      return '';
    }
  }

  static String _slash(String p) => p.replaceAll(RegExp(r'[\\/]+'), '/');

  /// كل مسارات النماذج داخل قيمة.
  static Set<String> _files(Object? v) => {
        if (v is Map)
          for (final x in v.values) ..._files(x),
        if (v is String && RegExp(r'\.(xlsx|docx)$', caseSensitive: false).hasMatch(v) && v.contains(RegExp(r'[\\/]'))) v,
      };

  Future<String> _withFiles(Object? v) async => jsonEncode({
        'v': v,
        'files': {for (final f in _files(v)) _slash(f): await _tpl(f)},
      });

  Future<Map<String, String>> _snap() async {
    final out = <String, String>{
      for (final y in s.years) 'year:${y.id}': jsonEncode(y.toJson()),
      for (final x in s.sections) 'sec:${x.id}': jsonEncode(x.toJson()),
      for (final u in s.units) 'unit:${u.id}': jsonEncode(u.toJson()),
      for (final d in s.docs) 'doc:${d.id}': _doc(d),
      'x:ownUnit': jsonEncode({'v': s.ownUnit}),
    };
    for (final f in s.folders) {
      out['fol:${f.id}'] = f.template.file.isEmpty ? jsonEncode({'v': f.toJson()}) : await _withFiles(f.toJson());
    }
    for (final k in _extras) {
      if (s.extra[k] != null) out['x:$k'] = await _withFiles(s.extra[k]);
    }
    if (_docCache.length > s.docs.length + 200) {
      final live = {for (final d in s.docs) d.id};
      _docCache.removeWhere((k, _) => !live.contains(k));
    }
    return out;
  }

  static String _hash(String v) => '${v.length}:${ZipBox.crc32(Uint8List.fromList(utf8.encode(v))).toRadixString(16)}';

  // ───── التسجيل ─────

  Future<void> record() async {
    if (_group > 0) return;
    try {
      final now = await _snap();
      final before = <String, String?>{}, after = <String, String?>{};
      for (final e in now.entries) {
        final was = _base[e.key];
        if (was == e.value) continue;
        before[e.key] = was;
        after[e.key] = _hash(e.value);
      }
      for (final e in _base.entries) {
        if (now.containsKey(e.key)) continue;
        before[e.key] = e.value;
        after[e.key] = null;
      }
      _base = now;
      final merged = s.mergedNow;
      s.mergedNow = false;
      final news = s.log.length > _logAt ? s.log.sublist(_logAt) : const <LogEntry>[];
      _mark();
      // هوية المزامنة وحدها ليست عملاً للمستخدم
      if (before.isEmpty || merged || before.keys.every((k) => k == 'x:syncId')) return;
      // اسم العملية: الأكبر أولاً (حذف السنة يحذف أقسامها وأضابيرها معها)
      final first = [for (final w in const ['سنة', 'سنوات', 'نماذج ممتلئة', 'قسم']) news.where((e) => e.action.contains(w)).firstOrNull].nonNulls.firstOrNull ??
          news.where((e) => e.action != 'حذف نهائي').firstOrNull ??
          news.firstOrNull;
      final step = UndoStep(DateTime.now(), _label ?? first?.action ?? (before.keys.every((k) => k.startsWith('x:') || k.startsWith('unit:')) ? 'تعديل المرجع أو النماذج' : 'تعديل'), _label != null ? _detail : (first?.details ?? ''), before, after, redo: _redo);
      steps.add(step);
      await _prune();
      await _save();
      lastError = null;
    } catch (e) {
      // القرص ممتلئ أو المجلد مقفول: العمل نفسه محفوظ، والتراجع عن هذه العملية وحدها غير متاح
      lastError = e;
    }
  }

  Future<void> _save() async {
    await _stepsDir.create(recursive: true);
    for (final x in steps) {
      if (_written.containsKey(x)) continue;
      final n = '${DateTime.now().microsecondsSinceEpoch}'.padLeft(20, '0'), f = File('${_stepsDir.path}${Platform.pathSeparator}$n.json'), t = File('${f.path}.tmp');
      await t.writeAsString(jsonEncode(x.toJson()), flush: true);
      await ZipBox.replace(t, f.path);
      _written[x] = f;
    }
    for (final x in _written.keys.toList()) {
      if (steps.contains(x)) continue;
      final f = _written.remove(x)!;
      if (await f.exists()) await f.delete();
    }
  }

  File _held(String sum) => File('${hold.path}${Platform.pathSeparator}${sum.replaceAll(':', '_')}');

  Future<void> _hold(String sum, List<int> bytes) async {
    final f = _held(sum);
    if (await f.exists() && await f.length() == bytes.length) return;
    await hold.create(recursive: true);
    final t = File('${f.path}.tmp');
    await t.writeAsBytes(bytes, flush: true);
    await ZipBox.replace(t, f.path);
  }

  Future<Uint8List?> _load(String sum) async {
    final f = _held(sum);
    if (!await f.exists()) return null;
    final b = await f.readAsBytes();
    return ArchiveStore.sumOf(b) == sum ? b : null;
  }

  static final _sumRe = RegExp(r'\d+:[0-9a-f]{1,8}(?=")');

  /// الأقدم من أسبوعين أو بعد الأربعين تُنسى، وما لا تحتاجه خطوة يُمسح من [hold].
  Future<void> _prune({DateTime? now}) async {
    final cut = (now ?? DateTime.now()).subtract(const Duration(days: keepDays)), n = steps.length;
    steps.removeWhere((x) => x.at.isBefore(cut));
    if (steps.length > keepSteps) steps.removeRange(0, steps.length - keepSteps);
    if (!await hold.exists()) return;
    Future<int> sweep() async {
      final need = <String>{
        for (final x in steps)
          for (final v in x.before.values)
            if (v != null) ...[for (final m in _sumRe.allMatches(v)) m[0]!.replaceAll(':', '_')],
        for (final v in _tplCache.values) v.$3.replaceAll(':', '_'),
      };
      var size = 0;
      await for (final e in hold.list()) {
        if (e is! File) continue;
        if (need.contains(e.uri.pathSegments.last)) {
          size += await e.length();
        } else {
          await e.delete();
        }
      }
      return size;
    }

    // الكنس عند خروج خطوات فقط (وكل عشر خطوات)، حتى يبقى الحفظ سريعاً
    if (steps.length >= n && n % 10 != 0) return;
    while (await sweep() > _maxHold && steps.length > 1) {
      steps.removeAt(0);
    }
  }

  // ───── التراجع ─────

  Future<UndoReport> undo(UndoStep step) => s.exclusive(() async {
        final rep = UndoReport();
        _redo = !step.redo;
        try {
          await group(step.label, () => _undo(step, rep), detail: step.detail);
        } finally {
          _redo = false;
        }
        if (!rep.locked) steps.remove(step);
        await _save();
        return rep;
      });

  Future<void> _undo(UndoStep step, UndoReport rep) async {
    final now = await _snap();
    // ما زال كما تركته العملية
    bool same(String k) => step.after[k] == (now[k] == null ? null : _hash(now[k]!));
    final keys = step.before.keys.toList();
    Iterable<String> of(String kind) => keys.where((k) => k.startsWith('$kind:'));
    String id(String k) => k.substring(k.indexOf(':') + 1);
    Map<String, dynamic> val(String k) => Map<String, dynamic>.from(jsonDecode(step.before[k]!) as Map);
    bool gone(String k) => step.before[k] != null && step.after[k] == null;
    bool fresh(String k) => step.before[k] == null;
    // رجع من قبل (تراجع لم يكتمل، أو أعاده المستخدم بيده): لا يُعاد ولا يُعدّ باقياً
    bool restored(String k) => now[k] == step.before[k];
    bool edited(String k) => step.before[k] != null && step.after[k] != null && !restored(k);
    void lock(String what) {
      rep.locked = true;
      rep.kept.add('$what: مفتوح في برنامج آخر، أغلقه ثم أعد التراجع');
    }

    void keep(String what) => rep.kept.add(what);
    ArchiveYear? year(String i) => s.years.where((y) => y.id == i).firstOrNull;
    ArchiveSection? sec(String i) => s.sections.where((x) => x.id == i).firstOrNull;
    ArchiveFolder? fol(String i) => s.folders.where((f) => f.id == i).firstOrNull;
    void touch(ArchiveFolder? f) {
      if (f == null) return;
      rep.folders.add(f);
      rep.years.add(s.sectionOf(f).yearId);
    }

    // ١) ما حُذف من السنوات والأقسام والأضابير يعود، وما تغيّر اسمه أو رقمه أو مكانه يرجع
    for (final k in of('year')) {
      if (gone(k) && year(id(k)) == null) {
        final y = ArchiveYear.fromJson(val(k));
        if (s.years.any((o) => o.year == y.year)) {
          keep('سنة ${y.year}: أُنشئت من جديد بعدها');
          continue;
        }
        s.years
          ..add(y)
          ..sort((a, b) => b.year.compareTo(a.year));
        rep.years.add(y.id);
        rep.done++;
      } else if (edited(k)) {
        final y = year(id(k)), to = ArchiveYear.fromJson(val(k)).year;
        if (y == null || !same(k)) {
          keep('سنة $to');
          continue;
        }
        try {
          await s.renameYear(y, to);
        } on FileSystemException {
          lock('سنة ${y.year}');
          continue;
        }
        rep.folders.addAll(s.foldersOfYear(y.id));
        rep.years.add(y.id);
        rep.done++;
      }
    }
    for (final k in of('sec')) {
      if (fresh(k)) continue;
      final x = ArchiveSection.fromJson(val(k)), have = sec(x.id);
      if (gone(k) && have == null) {
        final twin = s.sections.any((o) => o.yearId == x.yearId && arabicKey(o.name) == arabicKey(x.name));
        if (year(x.yearId) == null || twin) {
          keep('قسم «${x.name}»${twin ? ': موجود باسمه' : ''}');
          continue;
        }
        s.sections.add(x);
        rep.years.add(x.yearId);
        rep.done++;
      } else if (edited(k)) {
        if (have == null || !same(k)) {
          keep('قسم «${x.name}»');
          continue;
        }
        try {
          rep.folders.addAll(await s.renameSection(have, x.name));
        } on FileSystemException {
          lock('قسم «${have.name}»');
          continue;
        }
        rep.years.add(have.yearId);
        rep.done++;
      }
    }
    for (final k in of('fol')) {
      if (fresh(k)) continue;
      final j = val(k), f = ArchiveFolder.fromJson(Map<String, dynamic>.from(j['v'] as Map)), have = fol(f.id), name = 'إضبارة «${f.name}»';
      if (gone(k) && have == null) {
        final home = sec(f.sectionId), clash = home == null ? null : s.folderByNumber(home.yearId, f.number);
        if (home == null || clash != null) {
          keep('$name${clash == null ? '' : ': رقمها مستخدم لـ «${clash.name}»'}');
          continue;
        }
        if (!await _putFiles(j)) f.template = TemplateMap();
        s.folders.add(f);
        touch(f);
        rep.done++;
      } else if (edited(k)) {
        final home = sec(f.sectionId);
        if (have == null || home == null || !same(k)) {
          keep(name);
          continue;
        }
        try {
          if (have.name != f.name || have.number != f.number || have.sectionId != f.sectionId) {
            rep.years.add(s.sectionOf(have).yearId);
            await s.renameFolder(have, f.name, f.number, section: home);
          }
          if (await _putFiles(j)) have.template = f.template;
          touch(have);
          rep.done++;
        } on StateError catch (e) {
          keep('$name: ${e.message}');
        } on FileSystemException {
          lock(name);
        }
      }
    }

    // ٢) الوثائق
    final dropFolders = {for (final k in of('fol')) if (fresh(k) && same(k)) id(k)}, drop = <ArchiveDoc>[];
    final docs = {for (final d in s.docs) d.id: d};
    for (final k in of('doc')) {
      final d = docs[id(k)];
      if (fresh(k)) {
        if (d == null) continue;
        if (!same(k)) {
          keep('وثيقة ${showNumber(d.number)}: عُدّلت بعدها');
          continue;
        }
        touch(fol(d.folderId));
        // لها صور: إلى السلة (تبقى 30 يوماً)، إلا إذا كانت إضبارتها نفسها ستُزال
        if (d.pages.isNotEmpty && !dropFolders.contains(d.folderId)) {
          s.trash(d);
        } else {
          drop.add(d);
        }
        rep.done++;
        continue;
      }
      if (restored(k)) continue;
      final j = val(k), want = ArchiveDoc.fromJson(j), sums = [...want.pages], exts = [for (final x in j['ext'] as List? ?? const []) '$x'];
      final name = 'وثيقة ${showNumber(want.number)}';
      if (fol(want.folderId) == null || (d != null && !same(k))) {
        keep(name);
        continue;
      }
      // الصور: الموجودة في الكتاب الآن تبقى ملفاتها، والمزالة من المحفوظ
      final pages = <String>[], left = [...?d?.pages];
      var lost = false;
      for (var i = 0; i < sums.length; i++) {
        final at = left.indexWhere((p) => (s.sumAt(p) ?? '?') == sums[i]);
        if (at >= 0) {
          pages.add(left.removeAt(at));
          continue;
        }
        final b = sums[i] == '?' ? null : await _load(sums[i]);
        if (b == null) {
          lost = true;
          break;
        }
        pages.add(await s.stageBytes(b, i < exts.length ? exts[i] : '.jpg'));
      }
      if (lost) {
        keep('$name: صورتها لم تعد محفوظة');
        continue;
      }
      if (d != null) touch(fol(d.folderId));
      final t = d == null ? DateTime.now() : lastOf(d).add(const Duration(milliseconds: 1)), at = DateTime.now().isAfter(t) ? DateTime.now() : t;
      final back = d != null && d.status == DocStatus.approved && want.status != DocStatus.approved;
      if (left.isNotEmpty) s.dropPages(left);
      final out = d ?? want;
      // ما أُزيل بالتراجع (مرفق أو صورة مدوّرة): لا يعيده الجهاز الآخر
      final placed = [for (final x in sums) if (d != null && !d.pages.any((p) => s.sumAt(p) == x)) x];
      for (final (i, p) in left.indexed) {
        final x = s.sumAt(p);
        if (x != null) out.was[x] = i < placed.length ? placed[i] : '';
      }
      out.was.removeWhere((k, _) => sums.contains(k));
      final returned = d?.returnedAt;
      if (d != null) d.take(want);
      out
        ..pages.clear()
        ..pages.addAll(pages)
        ..editedAt = at; // الأحدث: لا يعيد الجهاز الآخر ما تراجعت عنه
      out.returnedAt = back ? at : returned;
      if (d == null) {
        s.docs.add(out);
        s.extra['goneDocs'] = {...goneDocsOf(s.extra)}..remove(out.id);
      }
      touch(fol(out.folderId));
      rep.done++;
    }
    if (drop.isNotEmpty) s.removeDocs(drop);

    // ٣) المرجع والنماذج والإعدادات
    for (final k in of('unit')) {
      if (!same(k)) continue;
      final i = s.units.indexWhere((u) => u.id == id(k));
      if (fresh(k)) {
        if (i >= 0) s.units.removeAt(i);
      } else {
        final u = RefUnit.fromJson(val(k));
        i < 0 ? s.units.add(u) : s.units[i] = u;
      }
    }
    var all = false;
    for (final k in of('x')) {
      final key = id(k);
      if (restored(k)) continue;
      if (!same(k)) {
        keep(const {'folderRefs': 'مرجع الأضابير', 'sectionKeys': 'مفاتيح الأقسام'}[key] ?? 'النماذج');
        continue;
      }
      if (key == 'ownUnit') {
        s.ownUnit = '${val(k)['v']}';
        all = true;
      } else if (fresh(k)) {
        s.extra.remove(key);
      } else {
        final j = val(k);
        if (!await _putFiles(j)) {
          keep('نموذج سابق لم يعد محفوظاً');
          continue;
        }
        s.extra[key] = j['v'];
      }
      if (key != 'folderRefs' && key != 'sectionKeys' && key != 'oldYears' && key != 'syncId') all = true;
      rep.done++;
    }

    // ٤) ما أضافته العملية من أضابير وأقسام وسنوات يُزال إذا بقي فارغاً
    final busy = {for (final d in s.docs) if (!d.isDeleted) d.folderId};
    final fs = <ArchiveFolder>[];
    for (final k in of('fol')) {
      if (!fresh(k)) continue;
      final f = fol(id(k));
      if (f == null) continue;
      if (!same(k) || busy.contains(f.id)) {
        keep('إضبارة «${f.name}»: ${busy.contains(f.id) ? 'فيها وثائق' : 'عُدّلت بعدها'}');
      } else {
        fs.add(f);
      }
    }
    final out = {for (final f in fs) f.id};
    final secs = [
      for (final k in of('sec'))
        if (fresh(k) && sec(id(k)) != null && s.foldersOf(id(k)).every((f) => out.contains(f.id))) sec(id(k))!,
    ];
    final sids = {for (final x in secs) x.id};
    final ys = [
      for (final k in of('year'))
        if (fresh(k) && year(id(k)) != null && s.sectionsOf(id(k)).every((x) => sids.contains(x.id))) year(id(k))!,
    ];
    for (final f in fs) {
      rep.folders.remove(f);
      rep.years.add(s.sectionOf(f).yearId);
    }
    rep.years.addAll([for (final x in secs) x.yearId]);
    if (fs.isNotEmpty || secs.isNotEmpty) await removeFromArchive(s, folders: fs, sections: secs);
    for (final y in ys) {
      await removeFromArchive(s, year: y);
    }
    rep.done += fs.length + secs.length + ys.length;
    if (all) rep.folders.addAll(s.folders);
    rep.folders.removeWhere((f) => !s.folders.contains(f));
    rep.years.removeWhere((y) => !s.years.any((x) => x.id == y));
    await s.ensureFolders();
    await s.save();
  }

  /// ملفات النماذج كما كانت (بمحتواها، حتى لو أخذ نموذج آخر اسمها). false = أحدها لم يعد محفوظاً.
  Future<bool> _putFiles(Map<String, dynamic> j) async {
    final sep = Platform.pathSeparator;
    for (final e in (j['files'] as Map? ?? const {}).entries) {
      final sum = '${e.value}', f = File('${s.root.path}$sep${'${e.key}'.replaceAll('/', sep)}');
      if (sum.isEmpty) continue;
      if (await f.exists() && ArchiveStore.sumOf(await f.readAsBytes()) == sum) continue;
      final b = await _load(sum);
      if (b == null) return false;
      await f.parent.create(recursive: true);
      await writeFileAtomic(f, b);
    }
    return true;
  }
}
