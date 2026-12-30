import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path_provider/path_provider.dart';

import 'file_kind.dart';
import 'safe_zip.dart';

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
  bool _dirty = false;

  /// حفظ الفهرس: عمليات كثيرة معاً (استقبال مجلد، دفعة ملفات) تُجمع بحفظ واحد بعد الآخر،
  /// ولا تكتب عمليتان الملف نفسه في اللحظة نفسها.
  Future<void> _save() {
    _dirty = true;
    return _saving ??= _saveLoop().whenComplete(() => _saving = null);
  }

  Future<void> _saveLoop() async {
    while (_dirty) {
      _dirty = false;
      final tmp = File('${_index.path}.tmp');
      await tmp.writeAsString(jsonEncode([for (final f in _files) f.toJson(_base)]), flush: true);
      await tmp.rename(_index.path);
    }
    changes.value++;
  }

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

  /// نسخة احتياطية: كل الملفات + الفهرس + إعدادات مختارة، بملف zip واحد.
  Future<Uint8List> exportZip(Map<String, Object?> settings) async {
    final a = Archive();
    a.add(ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode({
      'app': 'nexa',
      'format': 1,
      'created': DateTime.now().toIso8601String(),
      'files': _files.length,
    }))));
    a.add(ArchiveFile.bytes('settings.json', utf8.encode(jsonEncode(settings))));
    a.add(ArchiveFile.bytes('files/index.json', utf8.encode(jsonEncode([for (final f in _files) f.toJson(_base)]))));
    for (final f in _files) {
      final file = File(f.path);
      if (!await file.exists()) continue;
      a.add(ArchiveFile.bytes('files/${f.path.substring(_base.length + 1)}', await file.readAsBytes()));
    }
    return ZipEncoder().encodeBytes(a);
  }

  /// استرجاع: يضيف الملفات الناقصة بس (ما يمسح الموجود). يرجع (عدد المضاف، الإعدادات).
  Future<(int, Map<String, dynamic>)> importZip(Uint8List bytes) async {
    final a = openZip(bytes);
    final manifest = a.find('manifest.json');
    if (manifest == null) throw const FormatException('هذا الملف ليس نسخة احتياطية من نيكسا');
    final m = jsonDecode(utf8.decode(manifest.readBytes()!)) as Map<String, dynamic>;
    // النسخ القديمة (قبل تغيير الاسم) مقبولة هم
    if (m['app'] != 'nexa' && m['app'] != 'mansati') throw const FormatException('هذا الملف ليس نسخة احتياطية من نيكسا');
    final idx = a.find('files/index.json');
    var added = 0;
    if (idx != null) {
      final list = jsonDecode(utf8.decode(idx.readBytes()!)) as List;
      for (final j in list) {
        final map = j as Map<String, dynamic>;
        if (_files.any((f) => f.id == map['id'])) continue;
        // اسم الملف بالنسخة لازم يكون اسم بس (بدون مجلدات أو ..)، حتى نسخة مخربطة ما تكتب برة مجلد نيكسا
        final rel = '${map['file'] ?? ''}';
        if (rel.isEmpty || rel.contains('/') || rel.contains('\\') || rel.contains('..')) continue;
        final entry = a.find('files/$rel');
        final data = entry?.readBytes();
        if (data == null) continue;
        final f = StoredFile.fromJson(map, _base);
        await File(f.path).writeAsBytes(data, flush: true);
        _files.add(f);
        added++;
      }
      await _save();
    }
    final st = a.find('settings.json');
    final settings = st == null
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(st.readBytes()!)) as Map<String, dynamic>;
    return (added, settings);
  }

  Future<void> remove(StoredFile f) async {
    _files.removeWhere((x) => x.id == f.id);
    final file = File(f.path);
    if (await file.exists()) await file.delete();
    await _save();
  }
}
