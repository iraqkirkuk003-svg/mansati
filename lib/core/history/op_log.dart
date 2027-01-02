import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../checker/checker.dart' show CellEdit;
import '../tables/table_source.dart';

/// عملية وحدة بالسجل: شنو انعمل، متى، شنو الملفات الي طلعت منها، وشنو تغيّر بالضبط.
class OpEntry {
  OpEntry({
    required this.id,
    required this.time,
    required this.title,
    required this.outputs,
    this.changes = const [],
    this.undone = false,
  });

  final String id;
  final DateTime time;
  final String title;

  /// الملفات الناتجة: (معرّف الملف بنيكسا، الاسم).
  final List<(String, String)> outputs;

  /// تفاصيل التغيير (سطر لكل خلية)، مثل: "جرد.xlsx • الورقة 1 • C10: عريف ← ن ض/6".
  final List<String> changes;
  bool undone;

  Map<String, Object?> toJson() => {
        'id': id,
        'time': time.toIso8601String(),
        'title': title,
        'outputs': [for (final (i, n) in outputs) {'id': i, 'name': n}],
        'changes': changes,
        'undone': undone,
      };

  static OpEntry fromJson(Map<String, dynamic> j) => OpEntry(
        id: j['id'] as String,
        time: DateTime.tryParse(j['time'] as String? ?? '') ?? DateTime.now(),
        title: j['title'] as String? ?? '',
        outputs: [
          for (final o in (j['outputs'] as List? ?? const []))
            ((o as Map)['id'] as String, o['name'] as String? ?? ''),
        ],
        changes: [for (final c in (j['changes'] as List? ?? const [])) '$c'],
        undone: j['undone'] == true,
      );
}

/// سجل العمليات: يتحفظ بملف JSON جنب ملفات نيكسا. آخر 300 عملية بس.
class OpLog {
  OpLog(this._file);

  static const maxEntries = 300;
  static const maxChanges = 2000;
  static OpLog? _instance;

  final File _file;
  List<OpEntry>? _entries;
  static var _seq = 0;

  /// للاختبارات: كل اختبار يبدأ من الملف لا من حفظ بقي معلّقاً في الذي قبله.
  static void resetForTest() => _instance = null;

  static Future<OpLog> instance() async {
    if (_instance != null) return _instance!;
    final support = await getApplicationSupportDirectory();
    return _instance = OpLog(File('${support.path}${Platform.pathSeparator}op_log.json'));
  }

  Future<List<OpEntry>> entries() async {
    if (_entries != null) return _entries!;
    try {
      if (await _file.exists()) {
        final list = jsonDecode(await _file.readAsString()) as List;
        return _entries = [for (final j in list) OpEntry.fromJson(j as Map<String, dynamic>)];
      }
    } catch (_) {
      // ملف تالف: نبدي من جديد بدل ما يوقف البرنامج
    }
    return _entries = [];
  }

  Future<void>? _saving;
  static bool get saving => _instance?._saving != null;
  var _dirty = false;

  /// عمليتان معاً (واحدة بالخلفية وتراجع عن أخرى) لا تكتبان الملف نفسه في اللحظة نفسها: حفظ واحد يجمعهما.
  Future<void> _save() {
    _dirty = true;
    return _saving ??= _saveLoop();
  }

  Future<void> _saveLoop() async {
    await Future<void>.value(); // الحفظ الجاري مسجّل قبل أن يبدأ
    try {
      while (_dirty) {
        _dirty = false;
        await _file.parent.create(recursive: true);
        final tmp = File('${_file.path}.tmp');
        await tmp.writeAsString(jsonEncode([for (final e in _entries!) e.toJson()]));
        await tmp.rename(_file.path);
      }
    } finally {
      _saving = null; // في اللحظة نفسها، فلا تضيع عملية تأتي بعدها
    }
  }

  Future<OpEntry> add(String title, List<(String, String)> outputs, {List<String> changes = const []}) async {
    final list = await entries();
    final e = OpEntry(
      id: '${DateTime.now().microsecondsSinceEpoch}_${_seq++}',
      time: DateTime.now(),
      title: title,
      outputs: outputs,
      changes: changes.length > maxChanges
          ? [...changes.take(maxChanges), '… و${changes.length - maxChanges} تغييراً آخر']
          : changes,
    );
    list.insert(0, e);
    if (list.length > maxEntries) list.removeRange(maxEntries, list.length);
    await _save();
    return e;
  }

  /// يرجع عمليات حُذفت من السجل إلى مكانها حسب وقتها.
  Future<void> putBack(Iterable<OpEntry> l) async {
    final list = await entries(), have = {for (final e in list) e.id};
    list
      ..addAll(l.where((e) => !have.contains(e.id)))
      ..sort((a, b) => b.time.compareTo(a.time));
    if (list.length > maxEntries) list.removeRange(maxEntries, list.length);
    await _save();
  }

  Future<void> markUndone(OpEntry e) async {
    e.undone = true;
    await _save();
  }

  /// يمسح عمليات محددة من السجل (الملفات تبقى).
  Future<void> removeIds(Set<String> ids) async {
    (await entries()).removeWhere((e) => ids.contains(e.id));
    await _save();
  }

  Future<void> clear() async {
    (await entries()).clear();
    await _save();
  }
}

/// اسم الخلية مثل إكسل: (0,0) = A1.
String cellName(int row, int col) {
  var c = col + 1;
  var s = '';
  while (c > 0) {
    final m = (c - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    c = (c - 1) ~/ 26;
  }
  return '$s${row + 1}';
}

/// يوصف كل تعديل بسطر: الملف • الورقة • الخلية: القديم ← الجديد.
List<String> describeEdits(TableFile f, List<CellEdit> edits) {
  final out = <String>[];
  for (final e in edits) {
    var sheetName = '${e.sheetIndex + 1}';
    var old = '';
    for (final s in f.sheets) {
      if (s.index != e.sheetIndex) continue;
      sheetName = s.name;
      // الورقة ممكن تكون مقسومة جداول جنب بعض: ناخذ الجزء الي بيه العمود
      final r = e.row, c = e.col - s.colOffset;
      if (r < s.rows.length && c >= 0 && c < s.rows[r].length) {
        old = s.rows[r][c];
        break;
      }
    }
    final where = '${f.name} • $sheetName • ${cellName(e.row, e.col)}';
    out.add(e.keepValue
        ? '$where: تظليل فقط (${old.isEmpty ? 'فارغ' : old})'
        : '$where: ${old.isEmpty ? '(فارغ)' : old} ← ${e.value.isEmpty ? '(فارغ)' : e.value}');
  }
  return out;
}
