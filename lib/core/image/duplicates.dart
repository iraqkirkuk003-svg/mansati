import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

/// الصور المكررة: المتطابقة تماماً (نفس الملف ولو باسم آخر)، والمتشابهة (نفس الصورة بحجم أو جودة أو إضاءة مختلفة).
/// لا يُحذف شيء هنا: النتيجة مجموعات يراجعها المستخدم، والمحذوف ينتقل إلى سلة يمكن الاسترجاع منها.

const _exts = {'jpg', 'jpeg', 'jpe', 'jfif', 'png', 'bmp', 'gif', 'webp', 'heic', 'heif', 'avif', 'tif', 'tiff'};

bool isImagePath(String p) {
  final i = p.lastIndexOf('.');
  return i > 0 && _exts.contains(p.substring(i + 1).toLowerCase());
}

/// صورة على القرص. [storeId] لصور نيكسا المحفوظة.
class DupFile {
  DupFile(this.path, this.size, this.modified, {String? name, this.storeId}) : name = name ?? path.split(RegExp(r'[\\/]')).last;
  final String path, name;
  final int size;
  final DateTime modified;
  final String? storeId;

  /// الأبعاد بعد القراءة (0 = لم تُقرأ).
  int width = 0, height = 0;
  int get pixels => width * height;
  String get folder {
    final p = path.split(RegExp(r'[\\/]'));
    return p.length < 2 ? '' : p[p.length - 2];
  }
}

/// مجموعة مكررات، والأوضح أولاً (الأبعاد ثم الحجم ثم الأقدم).
class DupGroup {
  DupGroup(this.files, {required this.exact});
  final List<DupFile> files;

  /// متطابقة تماماً (بايت ببايت)، وإلا متشابهة تحتاج نظرة قبل الحذف.
  final bool exact;

  /// ما يتوفر إذا بقيت الأولى فقط.
  int get extra => files.skip(1).fold(0, (a, f) => a + f.size);
}

/// كل الصور داخل المجلدات (مع الفرعية)، بلا المخفي ولا [skip] ولا المجلدات التي لا يُسمح بقراءتها.
Future<List<DupFile>> listImages(List<String> dirs, {List<String> skip = const [], void Function(int found)? onFound, bool Function()? cancelled}) async {
  final out = <DupFile>[], seen = <String>{};
  final stack = [for (final d in dirs) Directory(d)];
  while (stack.isNotEmpty) {
    if (cancelled?.call() ?? false) break;
    final d = stack.removeLast();
    try {
      await for (final e in d.list(followLinks: false)) {
        final name = e.path.split(RegExp(r'[\\/]')).last;
        if (name.startsWith('.') || name == r'$RECYCLE.BIN') continue;
        if (skip.any((s) => e.path == s || e.path.startsWith('$s${Platform.pathSeparator}'))) continue;
        if (e is Directory) {
          stack.add(e);
        } else if (e is File && isImagePath(name)) {
          final key = Platform.isWindows ? e.path.toLowerCase() : e.path;
          if (!seen.add(key)) continue;
          final s = await e.stat();
          if (s.size > 0) out.add(DupFile(e.path, s.size, s.modified));
          if (out.length % 50 == 0) onFound?.call(out.length);
        }
      }
    } on FileSystemException {
      continue;
    }
  }
  onFound?.call(out.length);
  return out;
}

/// بصمة شكل الصورة: 128 علامة تدرّج، وصورة رمادية 64×64 بلا إضاءتها العامة.
class ImageSig {
  ImageSig(this.a, this.b, this.fine, this.energy, this.width, this.height);
  final int a, b;

  /// التفاصيل مضغوطة إلى بايت لكل نقطة (4 ك.ب للصورة: آلاف الصور لا تملأ ذاكرة الهاتف).
  final Int8List fine;

  /// مقدار التفاصيل: صورة بلون واحد لا تُقارن بالشكل.
  final double energy;
  final int width, height;
}

/// بصمة من بكسلات RGBA مربعة (الضلع [n] من مضاعفات 64).
ImageSig signatureOf(Uint8List rgba, int n, int width, int height) {
  final k = n ~/ 64;
  final g = Float64List(64 * 64);
  for (var y = 0; y < 64; y++) {
    for (var x = 0; x < 64; x++) {
      var s = 0.0;
      for (var j = 0; j < k; j++) {
        var p = ((y * k + j) * n + x * k) * 4;
        for (var i = 0; i < k; i++, p += 4) {
          // الشفاف يُحسب على أبيض
          final al = rgba[p + 3] / 255;
          s += (0.299 * rgba[p] + 0.587 * rgba[p + 1] + 0.114 * rgba[p + 2]) * al + 255 * (1 - al);
        }
      }
      g[y * 64 + x] = s / (k * k);
    }
  }
  // جدول جمع للمتوسطات السريعة
  final t = Float64List(65 * 65);
  for (var y = 0; y < 64; y++) {
    var row = 0.0;
    for (var x = 0; x < 64; x++) {
      row += g[y * 64 + x];
      t[(y + 1) * 65 + x + 1] = t[y * 65 + x + 1] + row;
    }
  }
  double mean(int x0, int y0, int x1, int y1) => (t[y1 * 65 + x1] - t[y0 * 65 + x1] - t[y1 * 65 + x0] + t[y0 * 65 + x0]) / ((x1 - x0) * (y1 - y0));
  int hash(bool across) {
    var h = 0;
    for (var i = 0; i < 8; i++) {
      for (var j = 0; j < 8; j++) {
        int c(int v) => (v * 64 / 9).round();
        final p = across ? mean(c(j), i * 8, c(j + 1), i * 8 + 8) : mean(i * 8, c(j), i * 8 + 8, c(j + 1));
        final q = across ? mean(c(j + 1), i * 8, c(j + 2), i * 8 + 8) : mean(i * 8, c(j + 1), i * 8 + 8, c(j + 2));
        h = (h << 1) | (q > p ? 1 : 0);
      }
    }
    return h;
  }

  final f = Float32List(64 * 64);
  var sum = 0.0;
  for (var y = 0; y < 64; y++) {
    for (var x = 0; x < 64; x++) {
      final v = g[y * 64 + x] - mean(math.max(0, x - 4), math.max(0, y - 4), math.min(64, x + 5), math.min(64, y + 5));
      f[y * 64 + x] = v;
      sum += v;
    }
  }
  final avg = sum / f.length;
  var e = 0.0;
  for (var i = 0; i < f.length; i++) {
    f[i] -= avg;
    e += f[i] * f[i];
  }
  var top = 0.0;
  for (final v in f) {
    if (v.abs() > top) top = v.abs();
  }
  final small = Int8List(f.length);
  if (top > 0) {
    for (var i = 0; i < f.length; i++) {
      small[i] = (f[i] / top * 127).round();
    }
  }
  return ImageSig(hash(true), hash(false), small, math.sqrt(e), width, height);
}

int _bits(int v) {
  var n = 0;
  while (v != 0) {
    v &= v - 1;
    n++;
  }
  return n;
}

/// نفس الصورة؟ الحدود من قياس على صور وصفحات حقيقية: نسخ الصورة نفسها (تصغير، ضغط واتساب، إضاءة) 0.89 فأعلى،
/// وصفحات مختلفة بنفس الترويسة 0.74 فأقل.
bool sameLook(ImageSig p, ImageSig q) {
  if (p.energy < 60 || q.energy < 60) return false;
  final ra = p.width / p.height, rb = q.width / q.height;
  if ((ra / rb - 1).abs() > 0.03) return false;
  if (_bits(p.a ^ q.a) + _bits(p.b ^ q.b) > 20) return false;
  var s = 0, x = 0, y = 0;
  for (var i = 0; i < p.fine.length; i++) {
    final u = p.fine[i], v = q.fine[i];
    s += u * v;
    x += u * u;
    y += v * v;
  }
  return x > 0 && y > 0 && s / math.sqrt(x * y) >= 0.86;
}

/// يقرأ الصورة مصغّرة (بقارئ النظام: سريع، ويحترم اتجاه التصوير) ويحسب بصمتها. null إذا تالفة أو غير مدعومة.
Future<ImageSig?> readSignature(String path) async {
  ui.ImmutableBuffer? buf;
  ui.ImageDescriptor? d;
  ui.Codec? c;
  ui.Image? im;
  try {
    buf = await ui.ImmutableBuffer.fromFilePath(path);
    d = await ui.ImageDescriptor.encoded(buf);
    c = await d.instantiateCodec(targetWidth: 256, targetHeight: 256);
    im = (await c.getNextFrame()).image;
    final px = await im.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    if (px == null || im.width != 256 || im.height != 256) return null;
    return signatureOf(px.buffer.asUint8List(px.offsetInBytes, px.lengthInBytes), 256, d.width, d.height);
  } catch (_) {
    return null;
  } finally {
    im?.dispose();
    c?.dispose();
    d?.dispose();
    buf?.dispose();
  }
}

/// أبعاد الصورة من رأس الملف (بلا فك الصورة).
Future<(int, int)> _dims(String path) async {
  ui.ImmutableBuffer? buf;
  ui.ImageDescriptor? d;
  try {
    buf = await ui.ImmutableBuffer.fromFilePath(path);
    d = await ui.ImageDescriptor.encoded(buf);
    return (d.width, d.height);
  } catch (_) {
    return (0, 0);
  } finally {
    d?.dispose();
    buf?.dispose();
  }
}

Future<String?> _digest(String path) async {
  try {
    return (await sha256.bind(File(path).openRead()).first).toString();
  } on FileSystemException {
    return null;
  }
}

int _best(DupFile a, DupFile b) {
  if (a.pixels != b.pixels) return b.pixels - a.pixels;
  if (a.size != b.size) return b.size - a.size;
  final t = a.modified.compareTo(b.modified);
  return t != 0 ? t : a.path.length - b.path.length;
}

class DupResult {
  DupResult(this.groups, this.unread);
  final List<DupGroup> groups;

  /// صور لم تُقرأ (تالفة أو بصيغة غير مدعومة): لا تدخل في مقارنة الشكل.
  final int unread;
}

/// يبحث عن المكررات. [similar]: مع المتشابهة أيضاً. [progress] من 0 إلى 1.
Future<DupResult> findDuplicates(List<DupFile> files, {bool similar = true, void Function(double f, String what)? progress, void Function()? check}) async {
  // نفس الحجم فقط يحتاج بصمة المحتوى كاملاً
  final bySize = <int, List<DupFile>>{};
  for (final f in files) {
    (bySize[f.size] ??= []).add(f);
  }
  final same = [for (final l in bySize.values) if (l.length > 1) ...l];
  final byHash = <String, List<DupFile>>{};
  for (var i = 0; i < same.length; i += 4) {
    check?.call();
    progress?.call((i / same.length) * (similar ? 0.2 : 1), 'مقارنة المحتوى: ${i + 1} من ${same.length}');
    final part = same.sublist(i, math.min(i + 4, same.length));
    final h = await Future.wait([for (final f in part) _digest(f.path)]);
    for (var k = 0; k < part.length; k++) {
      if (h[k] != null) (byHash['${part[k].size}|${h[k]}'] ??= []).add(part[k]);
    }
  }
  final exact = [for (final l in byHash.values) if (l.length > 1) l];
  final dropped = <DupFile>{for (final l in exact) ...l.skip(1)};
  final rest = [for (final f in files) if (!dropped.contains(f)) f];
  final groups = <DupGroup>[];
  var unread = 0;
  if (similar && rest.length > 1) {
    final sigs = <ImageSig?>[];
    for (var i = 0; i < rest.length; i += 4) {
      check?.call();
      progress?.call(0.2 + 0.75 * i / rest.length, 'قراءة الصور: ${i + 1} من ${rest.length}');
      sigs.addAll(await Future.wait([for (final f in rest.sublist(i, math.min(i + 4, rest.length))) readSignature(f.path)]));
    }
    for (var i = 0; i < rest.length; i++) {
      final s = sigs[i];
      if (s == null) {
        unread++;
        continue;
      }
      rest[i]
        ..width = s.width
        ..height = s.height;
    }
    check?.call();
    progress?.call(0.96, 'تجميع المتشابهة…');
    final order = [for (var i = 0; i < rest.length; i++) if (sigs[i] != null) i]..sort((a, b) => _best(rest[a], rest[b]));
    final look = await Isolate.run(() => _cluster([for (final i in order) sigs[i]!]));
    final used = <DupFile>{};
    for (final g in look) {
      final l = [for (final k in g) rest[order[k]]];
      used.addAll(l);
      // نسخ المتطابقة تماماً مع المتشابهة في مجموعة واحدة
      final all = <DupFile>[];
      for (final f in l) {
        final copies = exact.where((e) => e.first == f).firstOrNull ?? [f];
        for (final c in copies) {
          c
            ..width = f.width
            ..height = f.height;
        }
        all.addAll(copies);
      }
      groups.add(DupGroup(all..sort(_best), exact: false));
    }
    exact.removeWhere((l) => used.contains(l.first));
  }
  for (final l in exact) {
    if (l.first.pixels == 0) {
      final s = await _dims(l.first.path);
      l.first
        ..width = s.$1
        ..height = s.$2;
    }
    for (final f in l.skip(1)) {
      f
        ..width = l.first.width
        ..height = l.first.height;
    }
    groups.add(DupGroup(l..sort(_best), exact: true));
  }
  groups.sort((a, b) => a.exact != b.exact ? (a.exact ? -1 : 1) : b.extra - a.extra);
  progress?.call(1, '');
  return DupResult(groups, unread);
}

/// كل صورة تُقارن بالأوضح في كل مجموعة، فلا تتسلسل التشابهات البعيدة.
List<List<int>> _cluster(List<ImageSig> s) {
  final groups = <List<int>>[];
  for (var i = 0; i < s.length; i++) {
    var found = false;
    for (final g in groups) {
      if (sameLook(s[g.first], s[i])) {
        g.add(i);
        found = true;
        break;
      }
    }
    if (!found) groups.add([i]);
  }
  return [for (final g in groups) if (g.length > 1) g];
}

/// سلة المكررات: الملف ينتقل إليها بمكانه الأصلي، ويرجع إليه عند الاسترجاع. يُحذف نهائياً ما مضى عليه 30 يوماً.
class DupTrash {
  DupTrash(this.dir);
  final Directory dir;
  File get _index => File('${dir.path}${Platform.pathSeparator}index.json');

  Future<List<Map<String, dynamic>>> items() async {
    try {
      return [for (final e in jsonDecode(await _index.readAsString()) as List) (e as Map).cast<String, dynamic>()];
    } on FileSystemException {
      return [];
    } on FormatException {
      return [];
    }
  }

  Future<void> _write(List<Map<String, dynamic>> l) async {
    final t = File('${_index.path}.tmp');
    await t.writeAsString(jsonEncode(l), flush: true);
    await t.rename(_index.path);
  }

  static Future<void> _move(String from, String to) async {
    try {
      await File(from).rename(to);
    } on FileSystemException {
      // قسم تخزين آخر: نسخ ثم تأكد من الحجم ثم حذف
      final f = File(from), n = await f.length();
      final when = await f.lastModified();
      await f.copy(to);
      if (await File(to).length() != n) {
        await File(to).delete();
        throw const FileSystemException('لم يكتمل النقل');
      }
      try {
        await File(to).setLastModified(when);
      } on FileSystemException {
        // تاريخ الملف لا يمنع النقل
      }
      await f.delete();
    }
  }

  /// ينقل الملف إلى السلة. يرجع رقمه فيها.
  Future<String> put(DupFile f) async {
    await dir.create(recursive: true);
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final to = '${dir.path}${Platform.pathSeparator}$id${f.name.contains('.') ? f.name.substring(f.name.lastIndexOf('.')) : ''}';
    await _move(f.path, to);
    await _write([...await items(), {'id': id, 'file': to.split(Platform.pathSeparator).last, 'from': f.path, 'name': f.name, 'size': f.size, 'at': DateTime.now().toIso8601String(), if (f.storeId != null) 'store': true}]);
    return id;
  }

  File fileOf(Map<String, dynamic> e) => File('${dir.path}${Platform.pathSeparator}${e['file']}');

  /// يرجع الملف إلى مكانه (باسم جديد إذا وُجد ملف بنفس الاسم). يرجع مساره.
  Future<String> restore(Map<String, dynamic> e, {String? to}) async {
    var path = to ?? e['from'] as String;
    final dot = path.lastIndexOf('.'), sep = path.lastIndexOf(RegExp(r'[\\/]'));
    final base = dot > sep ? path.substring(0, dot) : path, ext = dot > sep ? path.substring(dot) : '';
    for (var i = 2; await File(path).exists(); i++) {
      path = '$base ($i)$ext';
    }
    await File(path).parent.create(recursive: true);
    await _move(fileOf(e).path, path);
    await forget(e);
    return path;
  }

  Future<void> forget(Map<String, dynamic> e) async => _write([for (final x in await items()) if (x['id'] != e['id']) x]);

  /// حذف نهائي للكل، أو لما مضى عليه [age].
  Future<int> empty({Duration age = Duration.zero}) async {
    final cut = DateTime.now().subtract(age), keep = <Map<String, dynamic>>[];
    var n = 0;
    for (final e in await items()) {
      if (age > Duration.zero && (DateTime.tryParse('${e['at']}') ?? cut).isAfter(cut)) {
        keep.add(e);
        continue;
      }
      try {
        await fileOf(e).delete();
      } on FileSystemException {
        // محذوف من قبل
      }
      n++;
    }
    if (await dir.exists()) await _write(keep);
    return n;
  }
}
