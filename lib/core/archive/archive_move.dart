import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show getCrc32;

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

/// مجلد النسخ المؤقت بجانب المكان الجديد: اسمه مخفي فلا يُحسب مشروعاً، ولا يأخذ اسمه النهائي إلا كاملاً مفحوصاً.
const movingDir = '.nexa_mv';

/// ينقل مشروعاً كاملاً إلى مجلد آخر بلا أي احتمال ضياع (طلب عباس 1 يناير 2027: تغيير المسار بأمان عالٍ):
/// - القرص نفسه: إعادة تسمية بلحظة واحدة.
/// - قرص آخر أو ملف مفتوح: كل ملف يُنسخ ويُقرأ من جديد ويُقارن محتواه، في مجلد مؤقت، ثم يأخذ اسمه النهائي دفعة واحدة،
///   وبعدها فقط يُزال القديم. أي خطأ أو انقطاع قبل ذلك: القديم كما هو، والمؤقت يُمسح (الآن أو في المحاولة التالية).
/// يرجع عدد الملفات. [to] يجب أن يكون فارغاً. [left]: بقيت ملفات من القديم لم تُزل (مفتوحة في برنامج آخر).
Future<int> moveArchiveTree(Directory from, Directory to, {void Function(int done, int total)? progress, void Function()? left, bool copyOnly = false}) async {
  final sep = Platform.pathSeparator;
  String norm(String p) => p.length > 1 && p.endsWith(sep) ? p.substring(0, p.length - 1) : p;
  final src = norm(from.absolute.path), dst = norm(to.absolute.path);
  if (placeKey(src) == placeKey(dst)) return 0;
  if (insidePlace(dst, src)) throw StateError('المجلد الجديد داخل مجلد الأرشيف الحالي: اختر مكاناً آخر');
  if (await dirHasFiles(to)) throw StateError('المجلد الجديد يحتوي على ملفات: اختر مجلداً فارغاً أو اسماً آخر');
  Future<List<File>> files() async => [
        if (await from.exists())
          await for (final e in from.entries(recursive: true))
            if (e is File) e
      ];
  final all = await files();
  final there = Directory(dst), had = await there.exists();
  if (!copyOnly && await from.exists()) {
    try {
      if (had) await there.delete(recursive: true); // فارغ (تأكدنا فوق)
      await there.parent.create(recursive: true);
      await Directory(src).rename(dst);
      progress?.call(all.length, all.length);
      return all.length;
    } catch (_) {
      if (had && !await there.exists()) await there.create(recursive: true);
    }
  }
  final cut = dst.lastIndexOf(RegExp(r'[\\/]')), slot = Directory('${dst.substring(0, cut)}$sep$movingDir'), tmp = '${slot.path}$sep${dst.substring(cut + 1)}';
  Future<void> clean() async {
    try {
      if (await Directory(tmp).exists()) await Directory(tmp).delete(recursive: true);
      if (await slot.exists() && await slot.entries().isEmpty) await slot.delete();
    } catch (_) {
      // يُمسح في المحاولة التالية
    }
  }

  await clean(); // بقايا نقل انقطع
  try {
    await Directory(tmp).create(recursive: true);
    // المجلدات الفارغة أيضاً (إضبارة بلا كتب بعد)
    await for (final e in from.entries(recursive: true)) {
      if (e is Directory) await Directory('$tmp${norm(e.absolute.path).substring(src.length)}').create(recursive: true);
    }
    for (final (i, f) in all.indexed) {
      final rel = norm(f.absolute.path).substring(src.length + 1);
      final t = File('$tmp$sep$rel');
      await t.parent.create(recursive: true);
      final want = await _copyFile(f, t), got = await _sumOf(t);
      if (want != got) throw StateError('ملف لم يُنسخ سليماً: $rel');
      progress?.call(i + 1, all.length);
    }
    // تغيّر المشروع أثناء النسخ (برنامج آخر يكتب فيه): لا يُعتمد الناقص
    if ((await files()).length != all.length) throw StateError('تغيّرت ملفات المشروع أثناء النقل: أغلق البرامج التي تستعملها ثم أعد المحاولة');
    if (await there.exists()) await there.delete(recursive: true); // فارغ
    for (var i = 0;; i++) {
      try {
        await Directory(tmp).rename(dst);
        break;
      } catch (_) {
        // فاحص الفيروسات يمسك الملفات الجديدة لحظات على ويندوز
        if (i == 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  } catch (_) {
    await clean();
    if (had && !await there.exists()) await there.create(recursive: true);
    rethrow;
  }
  await clean();
  // الجديد كامل مفحوص. القديم: بياناته أولاً حتى لا يُحسب مشروعاً ثانياً إن بقي منه ملف مفتوح
  try {
    final db = Directory('$src$sep.nexa_archive');
    if (await db.exists()) await db.delete(recursive: true);
  } catch (_) {}
  try {
    if (await from.exists()) await from.delete(recursive: true);
  } catch (_) {
    for (final f in all) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
  if (await dirHasFiles(from)) left?.call();
  return all.length;
}

/// ينسخ الملف بوقته، ويرجع مجموع ما قُرئ منه.
Future<(int, int)> _copyFile(File f, File t) async {
  final a = await f.open();
  try {
    final b = await t.open(mode: FileMode.write);
    var crc = 0, n = 0;
    try {
      while (true) {
        final part = await a.read(1 << 20);
        if (part.isEmpty) break;
        await b.writeFrom(part);
        crc = getCrc32(part, crc);
        n += part.length;
      }
      await b.flush();
    } finally {
      await b.close();
    }
    try {
      await t.setLastModified(await f.lastModified());
    } catch (_) {
      // بعض بطاقات الذاكرة لا تقبل تغيير الوقت
    }
    return (n, crc);
  } finally {
    await a.close();
  }
}

Future<(int, int)> _sumOf(File f) async {
  var crc = 0, n = 0;
  final a = await f.open();
  try {
    while (true) {
      final part = await a.read(1 << 20);
      if (part.isEmpty) return (n, crc);
      crc = getCrc32(part, crc);
      n += part.length;
    }
  } finally {
    await a.close();
  }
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
