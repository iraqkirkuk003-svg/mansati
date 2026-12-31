import 'dart:io';

/// مفتاح مقارنة لمسار: على ويندوز «/» مثل فاصلته، والحرف الكبير مثل الصغير، والفاصلة الأخيرة لا تُحسب.
String placeKey(String path) {
  final p = Directory(path).absolute.path;
  final k = Platform.isWindows ? p.replaceAll('/', r'\').toLowerCase() : p;
  return k.replaceAll(RegExp(Platform.isWindows ? r'\\+$' : r'/+$'), '');
}

/// [path] داخل [root]؟ (المجلد نفسه لا يُحسب)
bool insidePlace(String path, String root) => placeKey(path).startsWith('${placeKey(root)}${Platform.pathSeparator}');

/// محتوى مجلد مهما طال مساره: ويندوز لا يسرد مجلداً يتجاوز مساره 260 حرفاً إلا بالبادئة الطويلة،
/// وبدونها قسم وإضبارة باسمين طويلين كانا يوقفان كتابة النماذج والنسخ. المسارات الراجعة مثل السرد العادي تماماً.
extension LongDir on Directory {
  static final _drive = RegExp(r'^[A-Za-z]:[\\/]');
  static const _prefix = r'\\?\';

  (String, String)? get _long {
    if (!Platform.isWindows || !_drive.hasMatch(path)) return null;
    final base = path.replaceAll(RegExp(r'[\\/]+$'), '');
    if (base.length < 3 || base.split(RegExp(r'[\\/]')).any((x) => x == '.' || x == '..')) return null;
    return (base, '$_prefix${base.replaceAll(RegExp(r'[\\/]+'), r'\')}');
  }

  static FileSystemEntity _back(FileSystemEntity e, (String, String) l) {
    final p = l.$1 + e.path.substring(l.$2.length);
    return e is File ? File(p) : (e is Directory ? Directory(p) : Link(p));
  }

  Stream<FileSystemEntity> entries({bool recursive = false, bool followLinks = false}) {
    final l = _long;
    if (l == null) return list(recursive: recursive, followLinks: followLinks);
    return Directory(l.$2).list(recursive: recursive, followLinks: followLinks).map((e) => _back(e, l));
  }

  List<FileSystemEntity> entriesSync({bool recursive = false, bool followLinks = false}) {
    final l = _long;
    if (l == null) return listSync(recursive: recursive, followLinks: followLinks);
    return [for (final e in Directory(l.$2).listSync(recursive: recursive, followLinks: followLinks)) _back(e, l)];
  }
}
