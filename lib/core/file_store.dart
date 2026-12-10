import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'file_kind.dart';

/// ملف محفوظ داخل منصتي.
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
/// (ما يشوفه غير منصتي)، حتى تبقى متاحة حتى لو انحذف الأصل.
class FileStore {
  FileStore._(this._base);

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
      // فهرس تالف: نبدأ من جديد بدون ما نحذف الملفات
    }
  }

  Future<void> _save() async {
    final tmp = File('${_index.path}.tmp');
    await tmp.writeAsString(jsonEncode([for (final f in _files) f.toJson(_base)]));
    await tmp.rename(_index.path);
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
    final ext = dot < 0 ? '' : name.substring(dot).toLowerCase();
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

  Future<void> markOpened(StoredFile f) async {
    f.lastOpened = DateTime.now();
    await _save();
  }

  Future<void> remove(StoredFile f) async {
    _files.removeWhere((x) => x.id == f.id);
    final file = File(f.path);
    if (await file.exists()) await file.delete();
    await _save();
  }
}
