import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'archive_store.dart';
import 'archive_sync.dart' show inArchivePackage;
import '../zip_stream.dart';
import '../ar_text.dart';
import '../long_dir.dart';

/// اسم المجلد الرئيسي للأرشيف: ثابت بكل جهاز (هاتف أو لابتوب)، حتى البرنامج يلگاه وحده بعد النقل.
const archiveFolderName = 'الأرشفة والترحيل';

/// بيانات أرشيف جاي: من حزمة (zip) أو من مجلد منسوخ (كيبل/هارد).
class IncomingArchive {
  IncomingArchive._(this.db, {this.file, this.folder});
  final Map<String, dynamic> db;
  final File? file;
  final Directory? folder;

  int get years => (db['years'] as List? ?? const []).length;
  int get sections => (db['sections'] as List? ?? const []).length;
  int get folders => (db['folders'] as List? ?? const []).length;
  int get docs => [for (final d in (db['docs'] as List? ?? const [])) if (d is Map && d['deletedAt'] == null) d].length;

  /// حزمة أرشيف نيكسا (zip على القرص). غير صالحة = خطأ واضح.
  static IncomingArchive fromZipFile(File f) {
    final ZipFileReader z;
    try {
      z = ZipFileReader.open(f);
    } on FormatException {
      throw const FormatException('الملف ليس حزمة أرشيف (ملف zip تالف أو ناقص)');
    }
    try {
      final b = z.read('.nexa_archive/archive.json');
      if (b == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
      return IncomingArchive._(_decode(b), file: f);
    } finally {
      z.close();
    }
  }

  /// مجلد أرشيف منسوخ (بيه .nexa_archive/archive.json).
  static Future<IncomingArchive> fromFolder(Directory d) async {
    final f = File('${d.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json');
    if (!await f.exists()) throw const FormatException('هذا المجلد ليس أرشيف نيكسا (لا يحتوي على بيانات الأرشيف)');
    return IncomingArchive._(_decode(await f.readAsBytes()), folder: d);
  }

  static Map<String, dynamic> _decode(List<int> b) {
    try {
      return jsonDecode(utf8.decode(b)) as Map<String, dynamic>;
    } catch (_) {
      throw const FormatException('بيانات الأرشيف تالفة');
    }
  }
}

/// عدد ملفات الأرشيف الي تنحط بالحزمة (نفس قاعدة التصدير).
Future<int> archiveFileCount(Directory root) async {
  var n = 0;
  if (!await root.exists()) return 0;
  await for (final e in root.entries(recursive: true)) {
    if (e is! File) continue;
    final rel = e.path.substring(root.path.length).replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    if (inArchivePackage(rel)) n++;
  }
  return n;
}

/// يتأكد إن الحزمة كاملة قبل أي حذف بالجهاز القديم: تنفتح، بيها بيانات الأرشيف، ونفس عدد الملفات
/// والوثائق الي بالأرشيف. يرجع رسالة الخطأ أو null إذا سليمة.
Future<String?> verifyPackage(File zip, ArchiveStore s) async {
  final IncomingArchive inc;
  final int files;
  try {
    inc = IncomingArchive.fromZipFile(zip);
    // كل ملف داخلها يُقرأ وتُطابق بصمته
    final path = zip.path;
    files = await Isolate.run(() {
      final z = ZipFileReader.open(File(path));
      try {
        return z.verifyAll();
      } finally {
        z.close();
      }
    });
  } on FormatException catch (e) {
    return e.message;
  }
  final want = await archiveFileCount(s.root);
  if (files != want) return 'في الحزمة ${counted(files, 'ملف')} والأرشيف $want: غير مكتملة';
  final docs = s.docs.where((d) => !d.isDeleted).length;
  if (inc.docs != docs) return 'في الحزمة ${counted(inc.docs, 'وثيقة')} والأرشيف $docs: غير مكتملة';
  return null;
}

/// اسم النسخة القديمة جنب المجلد: «الأرشفة والترحيل (قديم 2026-12-27 13-05)».
String backupPathFor(Directory d, {DateTime? now}) {
  final t = (now ?? DateTime.now()).toIso8601String().substring(0, 16).replaceAll('T', ' ').replaceAll(':', '-');
  var p = '${d.path} (قديم $t)';
  var i = 2;
  while (Directory(p).existsSync() || File(p).existsSync()) {
    p = '${d.path} (قديم $t - $i)';
    i++;
  }
  return p;
}

/// التبديل: الأرشيف الموجود ينحفظ نسخة باسم «(قديم …)» جنبه (ما ينمسح)، والمجلد يفرغ للجديد.
Future<String> backupExisting(Directory d) async {
  final to = backupPathFor(d);
  await d.rename(to);
  return to;
}

/// ينسخ مجلد أرشيف (منسوخ بالكيبل/هارد) لمكان الأرشيف بهذا الجهاز، ويتأكد من حجم كل ملف.
/// الأصل ما يتغير. [to] لازم فارغ. أي خطأ = الي انسخ ينمسح والأصل سليم.
Future<int> copyArchiveTree(Directory from, Directory to, {void Function(int done, int total)? progress}) async {
  final sep = Platform.pathSeparator;
  String norm(String p) => p.endsWith(sep) ? p.substring(0, p.length - 1) : p;
  final src = norm(from.absolute.path), dst = norm(to.absolute.path);
  if (placeKey(src) == placeKey(dst)) throw StateError('المجلد نفسه');
  if (insidePlace(dst, src)) throw StateError('المكان الجديد داخل المجلد المنسوخ');
  if (await to.exists() && !(await to.entries(followLinks: true).isEmpty)) throw StateError('مكان الأرشيف في هذا الجهاز يحتوي على ملفات');
  final files = <File>[];
  final dirs = <Directory>[];
  await for (final e in from.entries(recursive: true)) {
    if (e is File) files.add(e);
    if (e is Directory) dirs.add(e);
  }
  await Directory(dst).create(recursive: true);
  try {
    // المجلدات الفارغة هم تنتقل (مجلدات الكتب المصورة الي ما بيها كتب بعد، مثل الجهاز الأول بالضبط)
    for (final d in dirs) {
      await Directory('$dst$sep${norm(d.absolute.path).substring(src.length + 1)}').create(recursive: true);
    }
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final rel = norm(f.absolute.path).substring(src.length + 1);
      final t = File('$dst$sep$rel');
      await t.parent.create(recursive: true);
      await f.copy(t.path);
      if (await t.length() != await f.length()) throw StateError('ملف لم يُنسخ كاملاً: $rel');
      progress?.call(i + 1, files.length);
    }
  } catch (_) {
    try {
      await Directory(dst).delete(recursive: true);
    } catch (_) {}
    rethrow;
  }
  return files.length;
}

/// مسح الأرشيف من الجهاز القديم (بعد ما النقل تأكد). نهائي.
Future<void> deleteArchiveTree(Directory root) async {
  if (await root.exists()) await root.delete(recursive: true);
}

/// أماكن يدوّر بيها على أرشيف منسوخ بالكيبل أو الهارد (وتحتها مستوى واحد).
List<Directory> copySearchBases({String? docs, String? home}) {
  final sep = Platform.pathSeparator;
  final out = <String>[];
  if (Platform.isAndroid) {
    out.addAll([
      '/storage/emulated/0',
      '/storage/emulated/0/Documents',
      '/storage/emulated/0/Download',
      '/storage/emulated/0/Download/نيكسا - المستلمة',
    ]);
    // كارت الذاكرة أو فلاشة/هارد موصول (OTG) إذا النظام يعطي مساره
    try {
      for (final e in Directory('/storage').entriesSync()) {
        final n = e.path.split('/').last;
        if (e is Directory && n != 'emulated' && n != 'self') out.add(e.path);
      }
    } catch (_) {}
  } else {
    if (docs != null) out.add(docs);
    if (home != null) out.addAll(['$home${sep}Desktop', '$home${sep}Downloads', '$home${sep}Documents']);
    if (Platform.isWindows) {
      // الهاردات والفلاشات (D:\ E:\ …)
      for (final c in 'CDEFGHIJKLMNOPQRSTUVWXYZ'.split('')) {
        if (Directory('$c:\\').existsSync()) out.add('$c:\\');
      }
    }
  }
  return [for (final p in out.toSet()) Directory(p)];
}
