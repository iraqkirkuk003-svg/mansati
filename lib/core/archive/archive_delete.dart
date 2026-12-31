import 'dart:io';

import 'archive_store.dart';
import 'archive_text.dart' show safeName;

/// حذف أضابير وأقسام وسنة من الأرشيف (بعد تأكيد المستخدم في الشاشة).
/// البيانات تُحفظ أولاً، ثم تُمسح ملفات نيكسا فقط (نموذج الترحيل، الواجهة، السجلات، الفهرس، والمجلدات الفارغة):
/// أي ملف آخر وضعه المستخدم في المجلد يبقى مكانه.
/// الوثائق الباقية في هذه الأضابير (حتى التي في السلة) تُحذف نهائياً مع صورها. يرجع عددها.
Future<int> removeFromArchive(ArchiveStore s, {List<ArchiveFolder> folders = const [], List<ArchiveSection> sections = const [], ArchiveYear? year}) => s.exclusive(() async {
      final secs = {...sections, if (year != null) ...s.sectionsOf(year.id)};
      final gone = {...folders, for (final x in secs) ...s.foldersOf(x.id)};
      final sep = Platform.pathSeparator;
      final folderDirs = [for (final f in gone) s.dir(s.folderPath(f))];
      final secDirs = [for (final x in secs) s.dir('${s.yearOf(x).year}$sep${safeName(x.name)}')];
      final yearDir = year == null ? null : s.dir('${year.year}');
      final docs = s.dropFolders(gone, secs, year);
      await s.save();
      for (final d in folderDirs) {
        await _clean(d, const ['اضبارة ', 'واجهة اضبارة ']);
      }
      for (final d in secDirs) {
        await _clean(d, const ['سجل أرقام الكتب ', 'فهرس أضابير ']);
      }
      if (yearDir != null) await _clean(yearDir, const ['فهرس ']);
      return docs;
    });

/// يمسح ملفات نيكسا (بأول أسمائها) والمجلدات الفارغة، ثم المجلد نفسه إذا فرغ.
Future<void> _clean(Directory d, List<String> prefixes) async {
  try {
    if (!await d.exists()) return;
    for (final e in await d.list(followLinks: false).toList()) {
      final name = e.path.split(Platform.pathSeparator).last;
      if (e is File && prefixes.any(name.startsWith) && RegExp(r'\.(xlsx|docx)$').hasMatch(name)) await e.delete();
    }
    await _dropEmpty(d);
  } on FileSystemException {
    // ملف مفتوح في برنامج آخر: يبقى المجلد، والبيانات محفوظة بدونه
  }
}

Future<bool> _dropEmpty(Directory d) async {
  var empty = true;
  for (final e in await d.list(followLinks: false).toList()) {
    if (e is! Directory || !await _dropEmpty(e)) empty = false;
  }
  if (empty) await d.delete();
  return empty;
}

/// ينقل كل وثائق إضبارة (حتى التي في السلة) إلى إضبارة أخرى، ويصير رقم إضبارتها رقم الجديدة.
Future<int> moveAllDocs(ArchiveStore s, ArchiveFolder from, ArchiveFolder to) => s.exclusive(() async {
      final docs = s.docs.where((d) => d.folderId == from.id).toList();
      for (final d in docs) {
        await s.updateDoc(d, folder: to, fileRef: to.number);
      }
      return docs.length;
    });
