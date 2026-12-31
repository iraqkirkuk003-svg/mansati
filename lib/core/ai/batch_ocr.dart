import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../normalize.dart';
import '../output_style.dart' show westernDigits;
import 'groq_client.dart';
import '../errors.dart';
import '../ar_text.dart';

/// يقرأ جدول من صورة وحدة (بالذكاء الاصطناعي) ويرجع الصفوف (الصف الأول عناوين).
typedef ImageTableReader = Future<List<List<String>>> Function(Uint8List image, List<String> fields);

class BatchImageResult {
  BatchImageResult(this.name, {this.rows = const [], this.error});
  final String name;
  final List<List<String>> rows;
  final String? error;
  bool get ok => error == null;
}

/// قراءة عشرات أو مئات الصور كمرجع واحد:
/// - صورة بعد صورة، والنتيجة تنحفظ أول بأول (إذا انقطع أو سديت البرنامج يكمل من وين وقف).
/// - إذا Google/Groq گال "تجاوزت الحد" ينتظر ويرجع يحاول.
/// - الصور الي فشلت تنعرض بأسمائها حتى تعيدها.
class BatchOcr {
  BatchOcr(
    this.read, {
    this.verify,
    this.cacheFile,
    this.pause = const Duration(milliseconds: 1500),
    this.maxTries = 6,
    Future<void> Function(Duration)? sleep,
  }) : _sleep = sleep ?? Future<void>.delayed;

  final ImageTableReader read;

  /// قراءة ثانية للتحقق (اختيارية): الخلايا الي تختلف بين القراءتين تنعلم "غير مؤكدة".
  final ImageTableReader? verify;
  final File? cacheFile;
  final Duration pause;
  final int maxTries;
  final Future<void> Function(Duration) _sleep;
  Map<String, dynamic>? _cache;

  String keyOf(Uint8List bytes, List<String> fields) =>
      '${sha1.convert(bytes)}|${fields.map(compareKey).join(',')}${verify != null ? '|v2' : ''}';

  Map<String, dynamic> _loadCache() {
    if (_cache != null) return _cache!;
    try {
      if (cacheFile != null && cacheFile!.existsSync()) {
        _cache = jsonDecode(cacheFile!.readAsStringSync()) as Map<String, dynamic>;
        return _cache!;
      }
    } catch (_) {}
    return _cache = {};
  }

  void _saveCache() {
    try {
      cacheFile?.writeAsStringSync(jsonEncode(_cache));
    } catch (_) {}
  }

  /// عدد الصور المقروءة سابقاً (ما تنعاد).
  int cachedCount(List<Uint8List> images, List<String> fields) {
    final c = _loadCache();
    return images.where((b) => c.containsKey(keyOf(b, fields))).length;
  }

  Future<List<BatchImageResult>> run(
    List<(String name, Uint8List bytes)> images,
    List<String> fields, {
    void Function(int done, int total, String status)? onProgress,
    bool Function()? cancelled,
  }) async {
    final cache = _loadCache();
    final out = <BatchImageResult>[];
    for (var i = 0; i < images.length; i++) {
      if (cancelled?.call() == true) break;
      final (name, bytes) = images[i];
      final key = keyOf(bytes, fields);
      final hit = cache[key];
      if (hit is List) {
        out.add(BatchImageResult(name, rows: [for (final r in hit) [for (final c in r as List) '$c']]));
        onProgress?.call(i + 1, images.length, 'صورة ${i + 1} من ${images.length} (مقروءة سابقاً)');
        continue;
      }
      onProgress?.call(i, images.length, 'جارٍ قراءة الصورة ${i + 1} من ${images.length}...');
      Future<(List<List<String>>?, String?)> attempt(ImageTableReader reader, String label) async {
        String? err;
        for (var t = 0; t < maxTries; t++) {
          if (cancelled?.call() == true) return (null, err);
          try {
            return (await reader(bytes, fields), null);
          } on GroqException catch (e) {
            err = e.message;
            final limited = e.status == 429 || e.status == 503 || e.status == 500;
            if (!limited) break;
            final wait = Duration(seconds: [10, 20, 40, 60, 60, 60][t.clamp(0, 5)]);
            onProgress?.call(i, images.length, 'بلغنا حد الاستخدام، سننتظر ${counted(wait.inSeconds, 'ثانية')} ثم نكمل ($label ${i + 1})');
            await _sleep(wait);
          } catch (e) {
            err = friendlyError(e);
            if (t >= 1) break; // خطأ قراءة: محاولة ثانية بس
            await _sleep(const Duration(seconds: 3));
          }
        }
        return (null, err);
      }

      var (rows, err) = await attempt(read, 'الصورة');
      if (rows != null && rows.isNotEmpty && verify != null && cancelled?.call() != true) {
        onProgress?.call(i, images.length, 'جارٍ التحقق من قراءة الصورة ${i + 1} (قراءة ثانية)...');
        await _sleep(pause);
        final (rows2, _) = await attempt(verify!, 'التحقق من الصورة');
        rows = crossCheckTables(rows, rows2);
      }
      if (rows != null && rows.isNotEmpty) {
        cache[key] = rows;
        _saveCache();
        out.add(BatchImageResult(name, rows: rows));
      } else {
        out.add(BatchImageResult(name, error: err ?? (rows == null ? 'أُلغي' : 'لا يوجد فيها جدول')));
      }
      onProgress?.call(i + 1, images.length, 'اكتملت ${i + 1} من ${images.length}');
      if (i < images.length - 1) await _sleep(pause);
    }
    return out;
  }
}

/// يقارن قراءتين لنفس الصورة: الصفوف تتطابق بالرقم الإحصائي (أو أول عمود أرقام)،
/// وكل خلية تختلف بين القراءتين ينكتب اسم عمودها بعمود [doubtColumnHeader].
/// إذا القراءة الثانية فشلت، كل الحقول تبقى مؤكدة كالسابق (ما نعلم شي).
List<List<String>> crossCheckTables(List<List<String>> a, List<List<String>>? b) {
  if (a.isEmpty || b == null || b.length < 2) return a;
  final ha = a.first, hb = b.first;
  final colB = [for (final h in ha) hb.indexWhere((x) => compareKey(x) == compareKey(h))];
  int keyCol(List<List<String>> t) {
    final h = t.first;
    final byName = h.indexWhere((x) => compareKey(x).contains('احصا'));
    if (byName >= 0) return byName;
    for (var c = 0; c < h.length; c++) {
      final digits = t.skip(1).where((r) => c < r.length && RegExp(r'^\d{6,}$').hasMatch(westernDigits(r[c]).trim())).length;
      if (digits >= (t.length - 1) / 2) return c;
    }
    return -1;
  }

  final ka = keyCol(a), kb = keyCol(b);
  String k(List<String> r, int c) => c >= 0 && c < r.length ? westernDigits(r[c]).replaceAll(RegExp(r'\D'), '') : '';
  final byKey = <String, List<String>>{};
  if (kb >= 0) {
    for (final r in b.skip(1)) {
      final key = k(r, kb);
      if (key.isNotEmpty) byKey[key] = r;
    }
  }
  final out = <List<String>>[
    [...ha, doubtColumnHeader],
  ];
  for (var i = 1; i < a.length; i++) {
    final r = a[i];
    final other = ka >= 0 && kb >= 0 ? byKey[k(r, ka)] : (i < b.length ? b[i] : null);
    final doubt = <String>[];
    for (var c = 0; c < ha.length; c++) {
      if (c == ka) continue;
      final va = c < r.length ? r[c] : '';
      final j = colB[c];
      final vb = other == null || j < 0 || j >= other.length ? null : other[j];
      if (vb == null || compareKey(va) != compareKey(vb)) doubt.add(ha[c].trim());
    }
    out.add([...r, ...List.filled(ha.length - r.length > 0 ? ha.length - r.length : 0, ''), doubt.join('، ')]);
  }
  return out;
}

/// يجمع جداول كل الصور بجدول واحد: الأعمدة تتوحد بالاسم، وعمود المصدر يبين من يا صورة.
List<List<String>> mergeImageTables(List<BatchImageResult> results) {
  final headers = <String>[];
  final keyIdx = <String, int>{};
  for (final r in results) {
    if (!r.ok || r.rows.isEmpty) continue;
    for (final h in r.rows.first) {
      final k = compareKey(h);
      if (k.isEmpty || keyIdx.containsKey(k)) continue;
      keyIdx[k] = headers.length;
      headers.add(h.trim());
    }
  }
  final out = <List<String>>[
    [...headers, sourceColumnHeader],
  ];
  for (final r in results) {
    if (!r.ok || r.rows.length < 2) continue;
    final map = [for (final h in r.rows.first) keyIdx[compareKey(h)]];
    for (final row in r.rows.skip(1)) {
      if (row.every((c) => c.trim().isEmpty)) continue;
      final line = List<String>.filled(headers.length + 1, '');
      for (var c = 0; c < row.length && c < map.length; c++) {
        final j = map[c];
        if (j != null) line[j] = row[c];
      }
      line[headers.length] = r.name;
      out.add(line);
    }
  }
  return out;
}
