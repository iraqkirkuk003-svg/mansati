import 'dart:convert';
import 'dart:io';

import '../long_dir.dart';

/// اسم مجلد عمل صالح (بدون رموز ممنوعة بأسماء الملفات).
String safeFolderName(String name) {
  final n = name.replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return n.replaceAll(RegExp(r'^\.+|\.+$'), '').trim();
}

/// المجلد بيه ملفات؟ (غير موجود = فارغ)
Future<bool> dirHasFiles(Directory d) async {
  if (!await d.exists()) return false;
  await for (final e in d.entries(recursive: true)) {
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
  if (placeKey(src) == placeKey(dst)) return 0;
  if (insidePlace(dst, src)) throw StateError('المجلد الجديد داخل مجلد الأرشيف الحالي: اختر مكاناً آخر');
  if (await dirHasFiles(to)) throw StateError('المجلد الجديد يحتوي على ملفات: اختر مجلداً فارغاً أو اسماً آخر');
  // على القرص نفسه: إعادة تسمية المجلد (لحظة واحدة مهما كبر الأرشيف). قرص آخر أو ملف مفتوح: النسخ أدناه
  if (await from.exists()) {
    var n = 0;
    await for (final e in from.entries(recursive: true)) {
      if (e is File) n++;
    }
    final there = Directory(dst), had = await there.exists();
    try {
      if (had) await there.delete(recursive: true); // فارغ (تأكدنا فوق)
      await there.parent.create(recursive: true);
      await Directory(src).rename(dst);
      progress?.call(n, n);
      return n;
    } catch (_) {
      if (had && !await there.exists()) await there.create(recursive: true);
    }
  }
  final files = <File>[];
  if (await from.exists()) {
    await for (final e in from.entries(recursive: true)) {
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


/// المشاريع المحذوفة تبقى هنا بجانب مكانها كاملة إلى أن يمسحها المستخدم نهائياً.
const projectBin = '.nexa_deleted_projects';

/// حذف مشروع: ينتقل كاملاً إلى [projectBin]، ويرجع مكانه هناك.
Future<String> binProject(String root, {DateTime? now}) async {
  final sep = Platform.pathSeparator, d = Directory(root).absolute, name = d.path.split(RegExp(r'[\\/]')).where((x) => x.isNotEmpty).last;
  final to = '${d.parent.path}$sep$projectBin$sep${(now ?? DateTime.now()).millisecondsSinceEpoch}$sep$name';
  await moveArchiveTree(d, Directory(to));
  return to;
}

/// المحذوفة بجانب المجلدات [parents]: المسار ووقت الحذف، الأحدث أولاً.
Future<List<(String, DateTime)>> binnedProjects(Iterable<String> parents) async {
  final sep = Platform.pathSeparator, out = <String, DateTime>{};
  for (final p in parents) {
    try {
      final bin = Directory('$p$sep$projectBin');
      if (!await bin.exists()) continue;
      await for (final t in bin.entries()) {
        final at = int.tryParse(t.path.split(RegExp(r'[\\/]')).last);
        if (t is! Directory || at == null) continue;
        await for (final e in t.entries()) {
          if (e is Directory && await File('${e.path}$sep.nexa_archive${sep}archive.json').exists()) out[e.absolute.path] = DateTime.fromMillisecondsSinceEpoch(at);
        }
      }
    } catch (_) {
      // مجلد لا يُقرأ: البقية
    }
  }
  return [for (final e in out.entries) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
}

/// يعيد المشروع المحذوف إلى جانب أخواته باسمه (أو باسم بجانبه إذا أُخذ اسمه). يرجع مكانه.
Future<String> unbinProject(String path) async {
  final sep = Platform.pathSeparator, d = Directory(path), name = path.split(RegExp(r'[\\/]')).last, home = d.parent.parent.parent.path;
  for (var i = 1;; i++) {
    final to = Directory('$home$sep${i == 1 ? name : '$name ($i)'}');
    if (await to.exists()) continue;
    await moveArchiveTree(d, to);
    await dropBinned(path);
    return to.path;
  }
}

/// مسح نهائي لمشروع محذوف (أو لمجلده الفارغ بعد الاسترجاع).
Future<void> dropBinned(String path) async {
  final slot = Directory(path).parent;
  if (slot.parent.path.split(RegExp(r'[\\/]')).last != projectBin) throw StateError('ليس مشروعاً محذوفاً');
  if (await slot.exists()) await slot.delete(recursive: true);
  try {
    if (await slot.parent.entries().isEmpty) await slot.parent.delete();
  } catch (_) {}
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
      await for (final e in b.entries()) {
        if (e is Directory && !e.path.split(RegExp(r'[\\/]')).last.startsWith('.')) await probe(e);
      }
    } catch (_) {
      // مجلد ما ينقرا (إذن): نكمل
    }
  }
  final l = found.keys.toList()..sort((a, b) => found[b]!.compareTo(found[a]!));
  return l;
}
