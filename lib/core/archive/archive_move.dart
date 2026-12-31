import 'dart:convert';
import 'dart:io';

/// اسم مجلد عمل صالح (بدون رموز ممنوعة بأسماء الملفات).
String safeFolderName(String name) {
  final n = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return n.replaceAll(RegExp(r'^\.+|\.+$'), '').trim();
}

/// المجلد بيه ملفات؟ (غير موجود = فارغ)
Future<bool> dirHasFiles(Directory d) async {
  if (!await d.exists()) return false;
  await for (final e in d.list(recursive: true, followLinks: false)) {
    if (e is File) return true;
  }
  return false;
}

/// ينقل الأرشيف كامل لمجلد ثاني: ينسخ كل الملفات (السنوات، الاضابير، الوثائق، النماذج، السجلات)،
/// ويتأكد من كل ملف (حجمه)، وبعدها بس يمسح القديم. إذا صار أي خطأ القديم يبقى مثل ما هو.
/// يرجع عدد الملفات المنقولة. [to] لازم فارغ.
Future<int> moveArchiveTree(Directory from, Directory to, {void Function(int done, int total)? progress}) async {
  final sep = Platform.pathSeparator;
  String norm(String p) => p.endsWith(sep) ? p.substring(0, p.length - 1) : p;
  final src = norm(from.absolute.path), dst = norm(to.absolute.path);
  if (src == dst) return 0;
  if (dst.startsWith('$src$sep')) throw StateError('المجلد الجديد داخل مجلد الأرشيف الحالي: اختر مكاناً آخر');
  if (await dirHasFiles(to)) throw StateError('المجلد الجديد يحتوي على ملفات: اختر مجلداً فارغاً أو اسماً آخر');
  final files = <File>[];
  if (await from.exists()) {
    await for (final e in from.list(recursive: true, followLinks: false)) {
      if (e is File) files.add(e);
    }
  }
  await Directory(dst).create(recursive: true);
  final copied = <File>[];
  try {
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final rel = norm(f.absolute.path).substring(src.length + 1);
      final t = File('$dst$sep$rel');
      await t.parent.create(recursive: true);
      await f.copy(t.path);
      copied.add(t);
      if (await t.length() != await f.length()) throw StateError('ملف لم يُنسخ كاملاً: $rel');
      progress?.call(i + 1, files.length);
    }
  } catch (_) {
    // نرجّع الجديد فارغ والقديم يبقى
    for (final c in copied) {
      try {
        await c.delete();
      } catch (_) {}
    }
    rethrow;
  }
  try {
    await from.delete(recursive: true);
  } catch (_) {
    // النسخة الجديدة كاملة؛ القديم إذا ما انمسح ما يضر
  }
  return files.length;
}


/// عدد أضابير مشروع ووثائقه (للعرض قبل فتحه). ما ينقرأ = صفر.
Future<(int, int)> archiveCounts(String root) async {
  final sep = Platform.pathSeparator;
  for (final n in ['archive.json', 'archive.json.bak']) {
    try {
      final j = jsonDecode(await File('$root$sep.nexa_archive$sep$n').readAsString()) as Map;
      return ((j['folders'] as List? ?? const []).length, (j['docs'] as List? ?? const []).length);
    } catch (_) {}
  }
  return (0, 0);
}

/// أرشيفات نيكسا موجودة (بعد ما ينحذف البرنامج وينصب من جديد): أي مجلد بيه `.nexa_archive/archive.json`
/// داخل [bases] نفسها أو مجلد واحد تحتها (مثل المستندات ← «الأرشفة والترحيل»). الأحدث تعديلاً أول.
Future<List<String>> findExistingArchives(Iterable<Directory> bases) async {
  final sep = Platform.pathSeparator;
  final found = <String, DateTime>{};
  Future<void> probe(Directory d) async {
    final db = File('${d.path}$sep.nexa_archive${sep}archive.json');
    try {
      if (await db.exists()) found[d.absolute.path] = await db.lastModified();
    } catch (_) {}
  }

  for (final b in bases) {
    try {
      if (!await b.exists()) continue;
      await probe(b);
      await for (final e in b.list(followLinks: false)) {
        if (e is Directory && !e.path.split(RegExp(r'[\\/]')).last.startsWith('.')) await probe(e);
      }
    } catch (_) {
      // مجلد ما ينقرا (إذن): نكمل
    }
  }
  final l = found.keys.toList()..sort((a, b) => found[b]!.compareTo(found[a]!));
  return l;
}
