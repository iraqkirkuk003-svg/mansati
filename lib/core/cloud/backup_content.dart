import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:shared_preferences/shared_preferences.dart';

import '../ar_text.dart';
import '../file_kind.dart';
import '../file_store.dart';
import '../temp_files.dart';
import '../zip_stream.dart';
import 'backup_service.dart' show ForeignBackupError, backupOwnerUid, backupSettingsKeys, mergeById;

/// ملف داخل نسخة (أو على هذا الجهاز).
class BackupFile {
  const BackupFile(this.id, this.name, this.kind, this.size, this.added);
  final String id, name;
  final FileKind kind;
  final int size;
  final DateTime? added;
}

/// شخص أو قالب مستمسك.
class BackupEntry {
  const BackupEntry(this.id, this.name, [this.files = 0]);
  final String id, name;

  /// ملفات الشخص المرتبطة به.
  final int files;
}

const _personsKey = 'persons_v1', _templatesKey = 'id_templates_v1';

/// ما في النسخة: الملفات بأسمائها وأنواعها، والأشخاص، والقوالب، والإعدادات.
class BackupContent {
  const BackupContent({required this.files, required this.persons, required this.templates, required this.settings, this.partial = false});
  final List<BackupFile> files;
  final List<BackupEntry> persons, templates;

  /// فيها إعدادات (الشكل والأرقام).
  final bool settings;

  /// رُفعت باختيار بعض الملفات لا كلها.
  final bool partial;

  int get bytes => files.fold(0, (a, f) => a + f.size);

  Map<FileKind, List<BackupFile>> get byKind {
    final m = {for (final k in FileKind.values) k: [for (final f in files) if (f.kind == k) f]};
    return m..removeWhere((_, l) => l.isEmpty);
  }

  String get summary => [
        if (partial) 'نسخة جزئية',
        counted(files.length, 'ملف'),
        if (persons.isNotEmpty) counted(persons.length, 'شخص'),
        if (templates.isNotEmpty) counted(templates.length, 'قالب'),
      ].join(' • ');

  BackupPick get all => BackupPick(files: {for (final f in files) f.id}, persons: {for (final p in persons) p.id}, templates: {for (final t in templates) t.id}, settings: settings);

  /// ما اختير فقط، للعرض بعد الرفع.
  BackupContent pick(BackupPick p) => BackupContent(
        files: [for (final f in files) if (p.files.contains(f.id)) f],
        persons: [for (final x in persons) if (p.persons.contains(x.id)) x],
        templates: [for (final x in templates) if (p.templates.contains(x.id)) x],
        settings: settings && p.settings,
        partial: partial || p.files.length < files.length,
      );
}

/// اختيار المستخدم: معرّفات الملفات والأشخاص والقوالب، والإعدادات.
class BackupPick {
  const BackupPick({required this.files, required this.persons, required this.templates, required this.settings, this.again = const {}});
  final Set<String> files, persons, templates;

  /// ملفات موجودة هنا اختيرت من النسخة: تُضاف ملفات ثانية بجانبها.
  final Set<String> again;
  final bool settings;

  bool get isEmpty => files.isEmpty && persons.isEmpty && templates.isEmpty && !settings;

  /// الإعدادات بعد الاختيار: الأشخاص والقوالب المختارة فقط، والباقي إن طُلب.
  Map<String, Object?> settingsOf(Map<String, Object?> all) => {
        for (final e in all.entries)
          if (e.key == _personsKey)
            e.key: _only(e.value, persons)
          else if (e.key == _templatesKey)
            e.key: _only(e.value, templates)
          else if (settings || !backupSettingsKeys.contains(e.key))
            e.key: e.value,
      };

  static String? _only(Object? v, Set<String> ids) {
    if (v is! String) return null;
    try {
      final l = [for (final x in jsonDecode(v) as List) if (x is Map && ids.contains('${x['id']}')) x];
      return l.isEmpty ? null : jsonEncode(l);
    } catch (_) {
      return null;
    }
  }
}

List<BackupEntry> _entries(Object? v) {
  if (v is! String) return const [];
  try {
    return [
      for (final x in jsonDecode(v) as List)
        if (x is Map && x['id'] != null) BackupEntry('${x['id']}', '${x['name'] ?? ''}', (x['files'] as List? ?? const []).length)
    ];
  } catch (_) {
    return const [];
  }
}

bool _hasSettings(Map<String, Object?> s) => backupSettingsKeys.any((k) => k != _personsKey && k != _templatesKey && s[k] != null);

/// ما على هذا الجهاز الآن.
Future<BackupContent> localContent() async {
  final store = await FileStore.instance(), prefs = await SharedPreferences.getInstance();
  final s = {for (final k in backupSettingsKeys) k: prefs.get(k)};
  return BackupContent(
    files: [for (final f in store.files) BackupFile(f.id, f.name, f.kind, f.size, f.added)],
    persons: _entries(s[_personsKey]),
    templates: _entries(s[_templatesKey]),
    settings: _hasSettings(s),
  );
}

/// ما داخل ملف نسخة، بلا استعادة أي شيء. نسخة حساب آخر تُرفض كما في الاستعادة.
Future<BackupContent> readBackupContent(File zip) async {
  final path = zip.path;
  final (manifest, index, settings) = await Isolate.run(() {
    final z = ZipFileReader.open(File(path));
    try {
      Object? json(String n) {
        final b = z.read(n);
        return b == null ? null : jsonDecode(utf8.decode(b));
      }

      return (json('manifest.json'), json('files/index.json'), json('settings.json'));
    } finally {
      z.close();
    }
  });
  if (manifest is! Map || (manifest['app'] != 'nexa' && manifest['app'] != 'mansati')) throw const FormatException('هذا الملف ليس نسخة احتياطية من نيكسا');
  final s = settings is Map ? Map<String, Object?>.from(settings) : <String, Object?>{};
  final owner = s['owner_uid'];
  if (owner is String && owner.isNotEmpty && backupOwnerUid != null && owner != backupOwnerUid) throw const ForeignBackupError();
  return BackupContent(
    files: [
      for (final x in index is List ? index : const [])
        if (x is Map && x['id'] is String)
          BackupFile('${x['id']}', '${x['name'] ?? ''}', FileKind.values.firstWhere((k) => k.name == x['kind'], orElse: () => FileKind.unknown), x['size'] is int ? x['size'] as int : 0,
              DateTime.tryParse('${x['added'] ?? ''}')),
    ],
    persons: _entries(s[_personsKey]),
    templates: _entries(s[_templatesKey]),
    settings: _hasSettings(s),
    partial: manifest['partial'] == true,
  );
}

/// نسخة جديدة من نسخة موجودة: تبقى منها [keep] فقط، ويضاف إليها [add] من ملفات هذا الجهاز وأشخاصه وقوالبه.
/// النسخة الأصلية لا تُلمس.
Future<File> rebuildBackup(File zip, String name, BackupPick keep, BackupPick add) async {
  final store = await FileStore.instance(), prefs = await SharedPreferences.getInstance();
  final base = store.baseDir;
  final extra = [for (final f in store.files) if (add.files.contains(f.id)) f.toJson(base)];
  final mine = add.settingsOf({for (final k in backupSettingsKeys) k: prefs.get(k)});
  final out = await sendFileFor(name);
  final from = zip.path, to = out.path, ids = keep.files;
  try {
    await Isolate.run(() {
      final z = ZipFileReader.open(File(from));
      try {
        Object? json(String n) {
          final b = z.read(n);
          return b == null ? null : jsonDecode(utf8.decode(b));
        }

        final was = json('settings.json');
        final old = keep.settingsOf(was is Map ? Map<String, Object?>.from(was) : {});
        final w = ZipFileWriter(File(to));
        try {
          final index = [for (final x in json('files/index.json') as List? ?? const []) if (x is Map && ids.contains(x['id']) && z.find('files/${x['file']}') != null) x];
          final have = {for (final x in index) x['id']}, plus = [for (final x in extra) if (!have.contains(x['id'])) x];
          w
            ..addBytes('manifest.json', utf8.encode(jsonEncode({'app': 'nexa', 'format': 1, 'created': DateTime.now().toIso8601String(), 'files': index.length + plus.length, 'partial': true})))
            ..addBytes(
                'settings.json',
                utf8.encode(jsonEncode({
                  ...mine,
                  ...old,
                  for (final k in const [_personsKey, _templatesKey]) k: _join(old[k], mine[k]),
                })))
            ..addBytes('files/index.json', utf8.encode(jsonEncode([...index, ...plus])));
          for (final x in index) {
            w.addFrom(z, z.find('files/${x['file']}')!);
          }
          for (final x in plus) {
            w.addFile('files/${x['file']}', File('$base${Platform.pathSeparator}${x['file']}'));
          }
          w.finish();
        } catch (_) {
          w.abort();
          rethrow;
        }
      } finally {
        z.close();
      }
    });
  } catch (_) {
    await dropSendFile(out);
    rethrow;
  }
  return out;
}

String? _join(Object? a, Object? b) {
  if (a is! String) return b is String ? b : null;
  return b is String ? mergeById(a, b) ?? a : a;
}
