import 'dart:io';

import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/long_dir.dart';

/// ملفات مجلد (مع المجلدات الفرعية) بأسماء «٨١٢/١.jpg».
Set<String> filesUnder(String abs) {
  final d = Directory(abs);
  if (!d.existsSync()) return {};
  return {
    for (final e in d.entriesSync(recursive: true).whereType<File>())
      e.path.substring(d.path.length).replaceFirst(RegExp(r'^[\\/]+'), '').replaceAll(RegExp(r'[\\/]+'), '/'),
  };
}

/// كل مجلدات الكتب المصورة بالاضابير (نسبةً للأرشيف) ← أسماء صورها.
Map<String, Set<String>> photoDirContents(ArchiveStore s) {
  final out = <String, Set<String>>{};
  final sep = Platform.pathSeparator;
  for (final f in s.folders) {
    final fd = Directory('${s.root.path}$sep${s.folderPath(f)}');
    if (!fd.existsSync()) continue;
    for (final e in fd.entriesSync().whereType<Directory>()) {
      final name = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
      if (!ArchiveStore.photosDirPattern.hasMatch(name)) continue;
      out['${s.folderPath(f)}$sep$name'] = filesUnder(e.path);
    }
  }
  return out;
}

/// ماكو zip كتب مصورة (الإصدارات القديمة) بأي اضبارة.
bool noPhotoZips(ArchiveStore s) {
  final sep = Platform.pathSeparator;
  for (final f in s.folders) {
    final fd = Directory('${s.root.path}$sep${s.folderPath(f)}');
    if (!fd.existsSync()) continue;
    if (fd.entriesSync().whereType<File>().any((e) => ArchiveStore.photosZipPattern.hasMatch(e.uri.pathSegments.last))) return false;
  }
  return true;
}
