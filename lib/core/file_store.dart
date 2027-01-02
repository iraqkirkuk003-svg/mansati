import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path_provider/path_provider.dart';

import 'app_trash.dart';
import 'file_kind.dart';
import 'zip_stream.dart';

/// ملف محفوظ داخل نيكسا.
class StoredFile {
  StoredFile({
    required this.id,
    required this.name,
    required this.kind,
    required this.size,
    required this.added,
    required this.path,
    this.lastOpened,
  });

  final String id;
  final String name;
  final FileKind kind;
  final int size;
  final DateTime added;
  DateTime? lastOpened;

  /// المسار الكامل على الجهاز.
  final String path;

  Map<String, dynamic> toJson(String base) => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'size': size,
        'added': added.toIso8601String(),
        'lastOpened': lastOpened?.toIso8601String(),
        'file': path.substring(base.length + 1),
      };

  static StoredFile fromJson(Map<String, dynamic> j, String base) => StoredFile(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: FileKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => FileKind.unknown),
        size: j['size'] as int,
        added: DateTime.parse(j['added'] as String),
        lastOpened: j['lastOpened'] == null ? null : DateTime.parse(j['lastOpened'] as String),
        path: '$base${Platform.pathSeparator}${j['file']}',
      );
}

/// مخزن الملفات: نسخة من كل ملف تفتحه تنحفظ داخل مجلد التطبيق الخاص
/// (ما يشوفه غير نيكسا)، حتى تبقى متاحة حتى لو انحذف الأصل.
class FileStore {
  FileStore._(this._base);

  /// يزيد بعد كل إضافة أو حذف أو فتح، فتتحدث لوحات «آخر الملفات» وحدها.
  static final changes = ValueNotifier<int>(0);

  static FileStore? _instance;
  final String _base;
  final List<StoredFile> _files = [];

  static Future<FileStore> instance() async {
    if (_instance != null) return _instance!;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}files');
    await dir.create(recursive: true);
    final store = FileStore._(dir.path);
    await store._load();
    // ما مضى عليه 30 يوماً في السلة
    try {
      await (await AppTrash.instance()).sweep();
    } catch (_) {}
    return _instance = store;
  }

  File get _index => File('$_base${Platform.pathSeparator}index.json');

  Future<void> _load() async {
    _files.clear();
    if (!await _index.exists()) return;
    try {
      final list = jsonDecode(await _index.readAsString()) as List;
      for (final j in list) {
        final f = StoredFile.fromJson(j as Map<String, dynamic>, _base);
        if (await File(f.path).exists()) _files.add(f);
      }
    } catch (_) {
      // فهرس تالف: نحتفظ به جانباً ونعيد بناء القائمة من الملفات الموجودة نفسها (لا يضيع أي ملف)
      _files.clear();
      try {
        await _index.rename('${_index.path}.bad');
      } catch (_) {}
      await for (final e in Directory(_base).list()) {
        if (e is! File) continue;
        final n = e.path.split(Platform.pathSeparator).last;
        if (n.startsWith('index.json')) continue;
        final dot = n.lastIndexOf('.');
        _files.add(StoredFile(
          id: dot < 0 ? n : n.substring(0, dot),
          name: 'ملف مستعاد ${_files.length + 1}${dot < 0 ? '' : n.substring(dot)}',
          kind: detectKind(n, await _head(e.path)),
          size: await e.length(),
          added: (await e.lastModified()),
          path: e.path,
        ));
      }
      if (_files.isNotEmpty) await _save();
    }
  }

  Future<void>? _saving;

  /// الفهرس يُكتب الآن.
  bool get saving => _saving != null;
  bool _dirty = false;
  int _writes = 0;

  /// حفظ الفهرس: عمليات كثيرة معاً (استقبال مجلد، دفعة ملفات) تُجمع بحفظ واحد بعد الآخر،
  /// ولا تكتب عمليتان الملف نفسه في اللحظة نفسها.
  Future<void> _save() {
    _dirty = true;
    return _saving ??= _saveLoop();
  }

  /// أين وصل الحفظ الجاري (للتشخيص).
  String saveStage = '';

  Future<void> _saveLoop() async {
    await Future<void>.value(); // الحفظ الجاري مسجّل قبل أن يبدأ
    try {
      while (_dirty) {
        _dirty = false;
        final tmp = File('${_index.path}.tmp');
        saveStage = 'كتابة';
        await tmp.writeAsString(jsonEncode([for (final f in _files) f.toJson(_base)]), flush: true);
        saveStage = 'تبديل';
        await tmp.rename(_index.path);
        saveStage = '';
      }
    } finally {
      // في اللحظة نفسها: تغيير يأتي بعدها يبدأ حفظاً جديداً، ولا يُظن أنه ضمن الحفظ المنتهي فيضيع
      _saving = null;
    }
    changes.value++;
  }

  /// للاختبار: حفظ علق في زمن اختبار انتهى لا يوقف ما بعده.
  void resetForTest() => _saving = null;

  /// الملفات مرتبة: آخر مفتوح أولاً.
  List<StoredFile> get files {
    final l = [..._files];
    l.sort((a, b) => (b.lastOpened ?? b.added).compareTo(a.lastOpened ?? a.added));
    return l;
  }

  Future<StoredFile> add(String name, Uint8List bytes) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 32)}';
    final dot = name.lastIndexOf('.');
    var ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
    // امتداد غريب (بي / أو \ أو طويل) ما ينحط باسم الملف على القرص
    if (!RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(ext)) ext = '';
    final path = '$_base${Platform.pathSeparator}$id$ext';
    await File(path).writeAsBytes(bytes, flush: true);
    final f = StoredFile(
      id: id,
      name: name,
      kind: detectKind(name, bytes),
      size: bytes.length,
      added: DateTime.now(),
      path: path,
    );
    _files.add(f);
    await _save();
    return f;
  }

  /// يضيف ملفاً كبيراً (فيديو، صوت) من مسار بدون تحميله بالذاكرة. مع [move] يُنقل بدل النسخ (أسرع).
  Future<StoredFile> addFile(String name, String source, {bool move = false}) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(1 << 32)}';
    final dot = name.lastIndexOf('.');
    var ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
    if (!RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(ext)) ext = '';
    final path = '$_base${Platform.pathSeparator}$id$ext';
    final src = File(source);
    if (move) {
      try {
        await src.rename(path);
      } catch (_) {
        await src.copy(path);
        try {
          await src.delete();
        } catch (_) {}
      }
    } else {
      await src.copy(path);
    }
    final head = await _head(path);
    final f = StoredFile(id: id, name: name, kind: detectKind(name, head), size: await File(path).length(), added: DateTime.now(), path: path);
    _files.add(f);
    await _save();
    return f;
  }

  /// يضيف ملفاً من القرص: الصغير يُقرأ كاملاً (نوعه يُعرف بدقة من محتواه)، والكبير يُنسخ قطعةً قطعة.
  Future<StoredFile> addAny(String name, File f) async =>
      await f.length() > (32 << 20) ? addFile(name, f.path) : add(name, await f.readAsBytes());

  static Future<Uint8List> _head(String path) async {
    final r = await File(path).open();
    try {
      return await r.read(4096);
    } finally {
      await r.close();
    }
  }

  Future<void> markOpened(StoredFile f) async {
    f.lastOpened = DateTime.now();
    await _save();
  }

  String get baseDir => _base;

  /// نسخة احتياطية: كل الملفات + الفهرس + إعدادات مختارة، بملف zip واحد يُكتب على القرص مباشرة بخيط منفصل
  /// (مقاطع الفيديو الكبيرة لا تُحمَّل بالذاكرة).
  /// [only]: معرّفات ما يدخل النسخة (null = الكل).
  Future<void> exportTo(File out, Map<String, Object?> settings, {Set<String>? only}) async {
    final pick = [for (final f in _files) if (only == null || only.contains(f.id)) f];
    final head = {
      'manifest.json': jsonEncode({'app': 'nexa', 'format': 1, 'created': DateTime.now().toIso8601String(), 'files': pick.length, if (only != null && pick.length < _files.length) 'partial': true}),
      'settings.json': jsonEncode(settings),
      'files/index.json': jsonEncode([for (final f in pick) f.toJson(_base)]),
    };
    final files = [for (final f in pick) ('files/${f.path.substring(_base.length + 1)}', f.path)];
    final path = out.path;
    await Isolate.run(() => _writeBackup(path, head, files));
  }

  static void _writeBackup(String path, Map<String, String> head, List<(String, String)> files) {
    final w = ZipFileWriter(File(path));
    try {
      for (final e in head.entries) {
        w.addBytes(e.key, utf8.encode(e.value));
      }
      for (final (name, src) in files) {
        w.addFile(name, File(src));
      }
      w.finish();
    } catch (_) {
      w.abort();
      try {
        File(path).deleteSync();
      } catch (_) {}
      rethrow;
    }
  }

  /// استرجاع: يضيف الملفات الناقصة فقط (لا يمسح الموجود). الملف التالف داخل النسخة يُتجاوز ويُعدّ، والباقي يُسترجع.
  /// [only]: معرّفات ما يُسترجع (null = الكل). [again]: موجودة هنا وطلب المستخدم نسختها من الحزمة: تُضاف ملفاً ثانياً
  /// باسم «(من النسخة)»، والذي هنا لا يُكتب فوقه أبداً.
  Future<RestoreResult> importFrom(File zip, {Set<String>? only, Set<String> again = const {}}) async {
    final path = zip.path, base = _base, have = {for (final f in _files) f.id};
    final (list, settings, damaged, kept) = await Isolate.run(() => _readBackup(path, base, have, only, again));
    for (final m in list) {
      _files.add(StoredFile.fromJson(m, _base));
    }
    if (list.isNotEmpty) await _save();
    return RestoreResult(list.length, damaged.length, settings, kept: kept.length, addedNames: [for (final m in list) '${m['name']}'], keptNames: kept, damagedNames: damaged);
  }

  static (List<Map<String, dynamic>>, Map<String, dynamic>, List<String>, List<String>) _readBackup(String path, String base, Set<String> have, Set<String>? only, Set<String> again) {
    const notOurs = FormatException('هذا الملف ليس نسخة احتياطية من نيكسا');
    final z = ZipFileReader.open(File(path));
    try {
      Object? json(String name) {
        final b = z.read(name);
        return b == null ? null : jsonDecode(utf8.decode(b));
      }

      final m = json('manifest.json');
      // النسخ القديمة (قبل تغيير الاسم) مقبولة هم
      if (m is! Map || (m['app'] != 'nexa' && m['app'] != 'mansati')) throw notOurs;
      final done = <Map<String, dynamic>>[];
      final damaged = <String>[], kept = <String>[];
      for (final x in (json('files/index.json') as List? ?? const [])) {
        if (x is! Map) continue;
        final map = Map<String, dynamic>.from(x);
        final id = map['id'];
        if (id is! String || only != null && !only.contains(id)) continue;
        final second = have.contains(id) && again.contains(id);
        if (!have.add(id) && !second) {
          kept.add('${map['name'] ?? ''}');
          continue;
        }
        // اسم الملف بالنسخة لازم يكون اسم بس (بدون مجلدات أو ..)، حتى نسخة مخربطة ما تكتب برة مجلد نيكسا
        var rel = '${map['file'] ?? ''}';
        if (rel.isEmpty || rel.startsWith('index.json') || RegExp(r'[/\\:]').hasMatch(rel) || rel.contains('..')) continue;
        final item = z.find('files/$rel');
        if (item == null) {
          damaged.add('${map['name'] ?? ''}');
          continue;
        }
        if (second) {
          final stamp = '${DateTime.now().microsecondsSinceEpoch}_${done.length}', dot = rel.lastIndexOf('.');
          rel = '$stamp${dot < 0 ? '' : rel.substring(dot)}';
          map
            ..['id'] = stamp
            ..['file'] = rel
            ..['name'] = restoredCopyName('${map['name'] ?? ''}');
        }
        final dest = File('$base${Platform.pathSeparator}$rel');
        if (dest.existsSync()) continue;
        try {
          StoredFile.fromJson(map, base); // بيانات ناقصة: قبل ما ينكتب شي
          z.extract(item, dest);
          done.add(map);
        } on FileSystemException {
          rethrow;
        } catch (_) {
          damaged.add('${map['name'] ?? ''}');
        }
      }
      final s = json('settings.json');
      return (done, s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{}, damaged, kept);
    } finally {
      z.close();
    }
  }

  /// يكتب محتوى جديداً لملف محفوظ (الحفظ المتكرر من المحرر لا يصنع نسخاً). كتابة آمنة: ملف مؤقت ثم استبدال.
  Future<StoredFile> overwrite(StoredFile f, Uint8List bytes) async {
    final i = _files.indexWhere((x) => x.id == f.id);
    if (i < 0) return add(f.name, bytes);
    final tmp = File('${f.path}.${++_writes}.tmp'); // حفظان سريعان متتاليان: لكل منهما ملفه المؤقت
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
    final n = StoredFile(id: f.id, name: f.name, kind: f.kind, size: bytes.length, added: DateTime.now(), path: f.path);
    _files[i] = n;
    await _save();
    return n;
  }

  /// يحذف ملفات دفعة واحدة إلى سلة نيكسا: تبقى 30 يوماً ويمكن إرجاعها ([putBack])، ولو أُغلق البرنامج.
  Future<void> removeAll(List<StoredFile> gone) async {
    final now = DateTime.now(), have = [for (final f in gone) if (_files.any((x) => x.id == f.id)) f];
    await (await AppTrash.instance()).put([
      for (final f in have)
        TrashItem(id: f.id, type: 'file', title: f.name, size: f.size, at: now, data: f.toJson(_base), file: f.path.split(RegExp(r'[\\/]')).last),
    ], from: {for (final f in have) f.id: File(f.path)});
    final ids = {for (final f in have) f.id};
    _files.removeWhere((x) => ids.contains(x.id));
    await _save();
  }

  /// يرجع من السلة ما حُذف بـ[removeAll]. يرجع عدد ما رجع.
  Future<int> putBack(List<StoredFile> gone) async {
    final t = await AppTrash.instance(), ids = {for (final f in gone) f.id};
    return (await restoreItems(t, [for (final i in await t.items()) if (i.type == 'file' && ids.contains(i.id)) i])).$1;
  }

  /// يرجع ملفات السلة إلى «ملفاتي» كما كانت. يرجع (ما رجع، ما تعذّر).
  Future<(int, int)> restoreItems(AppTrash t, List<TrashItem> l) async {
    final (ok, bad) = await t.takeBack(l, (i) async {
      var map = Map<String, dynamic>.from(i.data), held = t.fileOf(i);
      if (_files.any((x) => x.id == i.id) || await File('$_base${Platform.pathSeparator}${map['file']}').exists()) {
        // رقمه مستعمل (استُعيد من نسخة احتياطية مثلاً): يرجع بجانبه
        final rel = '${map['file']}', dot = rel.lastIndexOf('.'), id = '${DateTime.now().microsecondsSinceEpoch}';
        map = {...map, 'id': id, 'file': '$id${dot < 0 ? '' : rel.substring(dot)}'};
      }
      final f = StoredFile.fromJson(map, _base);
      try {
        await held.rename(f.path);
      } on FileSystemException {
        await held.copy(f.path);
        await held.delete();
      }
      _files.add(f);
    });
    if (ok.isNotEmpty) await _save();
    return (ok.length, bad);
  }

  /// حذف نهائي بلا سلة: لما أضافه البرنامج نفسه ولم يطلبه المستخدم.
  Future<void> remove(StoredFile f) async {
    _files.removeWhere((x) => x.id == f.id);
    final file = File(f.path);
    if (await file.exists()) await file.delete();
    await _save();
  }
}

/// اسم الملف المسترجع بجانب الموجود: «كشف (من النسخة).xlsx».
String restoredCopyName(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '$name (من النسخة)' : '${name.substring(0, dot)} (من النسخة)${name.substring(dot)}';
}

/// نتيجة الاسترجاع: كم ملفاً أُضيف، وكم تالفاً داخل النسخة، وكم كان موجوداً هنا أصلاً ([kept])، والإعدادات.
class RestoreResult {
  const RestoreResult(this.added, this.damaged, this.settings, {this.kept = 0, this.addedNames = const [], this.keptNames = const [], this.damagedNames = const []});
  final int added, damaged, kept;
  final List<String> addedNames, keptNames, damagedNames;
  final Map<String, dynamic> settings;
}
