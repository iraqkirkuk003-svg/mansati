import 'dart:io';

/// استقبال من جهاز السكنر (مربوط باللابتوب ويحفظ كل ورقة صورة بمجلد):
/// نيكسا يراقب المجلد، وكل ورقة جديدة يخلص السكنر من كتابتها تطلع بالقائمة،
/// وبعد ما تنضاف للأرشيف تنتقل لمجلد «تم نقلها لنيكسا» داخل مجلد السكنر (ما تنمسح).

/// أنواع الملفات الي يطلعها السكنر.
const scannerExts = {'.jpg', '.jpeg', '.png', '.bmp', '.tif', '.tiff', '.pdf', '.webp'};

/// المجلد الي تنتقل له الأوراق بعد إضافتها.
const scannerDoneDir = 'تم نقلها لنيكسا';

class ScannerWatch {
  /// [browse]: مجلد أو قرص فيه وثائق (وليس الماسح): يدخل المجلدات الفرعية، والترتيب بالاسم، ولا يُنقل أي ملف من مكانه.
  /// [skipDirs]: مجلدات لا تُقرأ (الأرشيف نفسه).
  ScannerWatch(this.dir, {this.browse = false, this.imported = const {}, this.skipDirs = const {}});
  final Directory dir;
  final bool browse;
  final Set<String> imported, skipDirs;

  /// أقصى عدد ملفات في المرة الواحدة (قرص كامل اختير بالخطأ).
  static const browseMax = 2000;

  /// في القرص أكثر من [browseMax].
  bool tooMany = false;

  /// بصمة ملف أُضيف: مكانه وحجمه.
  static Future<String> stamp(File f) async => '${f.path}|${await f.length()}';

  /// الملفات الي كانت بالمجلد قبل البدء (ما تنضاف إلا إذا طلبها المستخدم).
  final _old = <String>{};
  final _sizes = <String, int>{};
  final _taken = <String>{};

  int get oldCount => _old.length;

  static bool isScan(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    if (name.startsWith('.') || name.startsWith('~')) return false;
    final i = name.lastIndexOf('.');
    return i > 0 && scannerExts.contains(name.substring(i).toLowerCase());
  }

  Future<List<File>> _files() async {
    if (!await dir.exists()) return const [];
    final out = <File>[];
    if (browse) {
      await _walk(dir, out, 0);
      return out;
    }
    await for (final e in dir.list(followLinks: false)) {
      if (e is File && isScan(e.path)) out.add(e);
    }
    return out;
  }

  Future<void> _walk(Directory d, List<File> out, int depth) async {
    final subs = <Directory>[];
    try {
      await for (final e in d.list(followLinks: false)) {
        final name = e.path.split(RegExp(r'[\\/]')).last;
        if (name.startsWith('.') || name.startsWith(r'$')) continue;
        if (e is Directory) {
          if (name != scannerDoneDir && !skipDirs.contains(e.path)) subs.add(e);
        } else if (e is File && isScan(e.path)) {
          if (out.length >= browseMax) {
            tooMany = true;
            return;
          }
          out.add(e);
        }
      }
    } on FileSystemException {
      return; // مجلد نظام محمي
    }
    if (depth >= 8) return;
    for (final x in subs) {
      await _walk(x, out, depth + 1);
    }
  }

  /// ترتيب الأسماء كما يفهمها الإنسان: 2 قبل 10.
  static int byName(String a, String b) {
    final re = RegExp(r'\d+|\D+'), x = re.allMatches(a.toLowerCase()).toList(), y = re.allMatches(b.toLowerCase()).toList();
    for (var i = 0; i < x.length && i < y.length; i++) {
      final p = x[i][0]!, q = y[i][0]!, n = int.tryParse(p), m = int.tryParse(q);
      final c = n != null && m != null ? n.compareTo(m) : p.compareTo(q);
      if (c != 0) return c;
    }
    return x.length.compareTo(y.length);
  }

  /// يبدي. الموجود بالمجلد ينسحب هم (الي انضاف قبل ينتقل لـ«تم نقلها لنيكسا» فما يتكرر)،
  /// إلا إذا [ignoreExisting] = الجديد بس.
  Future<void> start({bool ignoreExisting = false}) async {
    _old.clear();
    if (ignoreExisting) _old.addAll([for (final f in await _files()) f.path]);
    if (browse && imported.isNotEmpty) {
      for (final f in await _files()) {
        try {
          if (imported.contains(await stamp(f))) _old.add(f.path);
        } on FileSystemException {
          // ملف محمي: يُتجاهل
        }
      }
    }
  }

  /// يضيف الأوراق القديمة (الي كانت قبل البدء) للفحص الجاي.
  void includeOld() => _old.clear();

  /// يتجاهل ورقة (المستخدم شالها من القائمة): ما ترجع تطلع.
  void skip(File f) => _taken.add(f.path);

  /// الأوراق الجديدة الي خلص السكنر من كتابتها (حجمها ثابت بفحصين ورا بعض)، بترتيب الحفظ.
  Future<List<File>> poll() async {
    final files = await _files();
    final present = {for (final f in files) f.path};
    _sizes.removeWhere((k, _) => !present.contains(k));
    final ready = <(File, DateTime)>[];
    for (final f in files) {
      if (_old.contains(f.path) || _taken.contains(f.path)) continue;
      final int size;
      final DateTime when;
      try {
        size = await f.length();
        when = await f.lastModified();
      } catch (_) {
        continue; // السكنر بعده ماسكه
      }
      final prev = _sizes[f.path];
      _sizes[f.path] = size;
      if (size > 0 && prev == size) {
        _taken.add(f.path);
        ready.add((f, when));
      }
    }
    ready.sort((a, b) {
      if (browse) return byName(a.$1.path, b.$1.path);
      final c = a.$2.compareTo(b.$2);
      return c != 0 ? c : a.$1.path.compareTo(b.$1.path);
    });
    return [for (final r in ready) r.$1];
  }

  /// بعد الإضافة: الأوراق تنتقل لـ«تم نقلها لنيكسا» (اسم مكرر ياخذ رقم). يرجع المسارات الجديدة.
  Future<List<File>> markDone(List<File> files) async {
    if (browse) return files; // ملفات المستخدم في قرصه: لا تُنقل ولا تتغير
    final done = Directory('${dir.path}${Platform.pathSeparator}$scannerDoneDir');
    await done.create(recursive: true);
    final out = <File>[];
    for (final f in files) {
      if (!await f.exists()) continue;
      final name = f.path.split(RegExp(r'[\\/]')).last;
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name, ext = dot > 0 ? name.substring(dot) : '';
      var target = File('${done.path}${Platform.pathSeparator}$name');
      for (var i = 2; await target.exists(); i++) {
        target = File('${done.path}${Platform.pathSeparator}$stem ($i)$ext');
      }
      try {
        out.add(await f.rename(target.path));
      } catch (_) {
        // قرص ثاني أو ملف ماسوك: نسخ وبعدها مسح
        out.add(await f.copy(target.path));
        await f.delete();
      }
    }
    return out;
  }
}
