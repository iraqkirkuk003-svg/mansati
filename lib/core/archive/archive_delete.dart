import 'dart:io';

import 'archive_store.dart';
import 'archive_text.dart' show safeName;
import 'form_names.dart';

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
      // أسماء ما كتبه نيكسا فقط: ملف المستخدم يبقى ولو بدأ بكلمة «اضبارة»
      final folderNames = [for (final f in gone) [...folderForms(f), ...notedForms(s, f.id)]];
      final secNames = [for (final x in secs) [...sectionForms(s, x), ...notedForms(s, x.id)]];
      final docs = s.dropFolders(gone, secs, year);
      if (s.extra['formNames'] is Map) {
        final ids = {for (final f in gone) f.id, for (final x in secs) x.id};
        s.extra['formNames'] = {for (final e in (s.extra['formNames'] as Map).entries) if (!ids.contains(e.key)) e.key: e.value};
      }
      await s.save();
      for (final (i, d) in folderDirs.indexed) {
        await _clean(d, folderNames[i]);
      }
      for (final (i, d) in secDirs.indexed) {
        await _clean(d, secNames[i]);
      }
      if (yearDir != null) await _clean(yearDir, const []);
      return docs;
    });

/// يمسح نماذج نيكسا والمجلدات الفارغة، ثم المجلد نفسه إذا فرغ.
Future<void> _clean(Directory d, List<String> names) async {
  try {
    if (!await d.exists()) return;
    await dropForms(d, names);
    await dropEmptyDirs(d);
  } on FileSystemException {
    // ملف مفتوح في برنامج آخر: يبقى المجلد، والبيانات محفوظة بدونه
  }
}

/// ينقل كل وثائق إضبارة (حتى التي في السلة) إلى إضبارة أخرى، ويصير رقم إضبارتها رقم الجديدة.
Future<int> moveAllDocs(ArchiveStore s, ArchiveFolder from, ArchiveFolder to) => s.exclusive(() async {
      final docs = s.docs.where((d) => d.folderId == from.id).toList();
      for (final d in docs) {
        await s.updateDoc(d, folder: to, fileRef: to.number);
      }
      return docs.length;
    });
