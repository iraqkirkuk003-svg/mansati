import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'archive_store.dart';
import 'archive_text.dart';
import 'line_fit.dart';

/// قارئ الوثائق بدون إنترنت:
/// - المستخدم يعلّم مرة وحدة مكان كل معلومة بالوثيقة (العدد، التاريخ، الموضوع، الوحدة) ويتحفظ «شكل الوثيقة».
/// - النص المطبوع (الموضوع، الوحدة) يقراه محرك Tesseract العربي المحلي.
/// - الأرقام الهندية والمكتوبة باليد يقراها «قارئ أرقام يتعلم»: يحفظ شكل كل رقم من تصحيحات المستخدم،
///   وكل ما يتصحح يتعلم أكثر. الي ما يتأكد منه يطلع «مشكوك» ويوقف للمراجعة (ما يخمن).

// ═════════════════ محرك النص ═════════════════

class OcrResult {
  const OcrResult(this.text, this.confidence, [this.words = const []]);
  final String text;

  /// 0..100
  final double confidence;

  /// الكلمات ويه مكانها بالبكسل (إذا انطلبت).
  final List<OcrWord> words;
}

class OcrWord {
  const OcrWord(this.text, this.l, this.t, this.r, this.b, this.conf);
  final String text;
  final int l, t, r, b;
  final double conf;
  int get cy => (t + b) ~/ 2;
  int get h => b - t;
}

abstract class OcrEngine {
  /// [words] = يرجع الكلمات ويه مكانها (للتحديد التلقائي للمواضع).
  Future<OcrResult> recognize(Uint8List png, {int psm = 7, bool words = false});
}

/// Tesseract كبرنامج (اللابتوب، واختبارات لينكس): النتيجة TSV فيها ثقة كل كلمة.
class ProcessTesseract implements OcrEngine {
  ProcessTesseract(this.exe, this.tessdata);
  final String exe;
  final String tessdata;

  @override
  Future<OcrResult> recognize(Uint8List png, {int psm = 7, bool words = false}) async {
    final dir = await Directory.systemTemp.createTemp('nexa_ocr');
    try {
      final f = File('${dir.path}${Platform.pathSeparator}in.png');
      await f.writeAsBytes(png);
      final r = await Process.run(exe, [f.path, 'stdout', '-l', 'ara', '--psm', '$psm', '--tessdata-dir', tessdata, '-c', 'tessedit_create_tsv=1'],
          stdoutEncoding: utf8, stderrEncoding: utf8);
      if (r.exitCode != 0) throw StateError('تعذّرت القراءة: ${r.stderr}');
      return parseTsv('${r.stdout}');
    } finally {
      await dir.delete(recursive: true);
    }
  }
}

/// نتيجة TSV لـ Tesseract: الكلمات بأسطرها، والثقة = متوسط ثقة الكلمات.
OcrResult parseTsv(String tsv) {
  final lines = <String, List<String>>{};
  final confs = <double>[];
  final words = <OcrWord>[];
  for (final row in tsv.split('\n').skip(1)) {
    final c = row.split('\t');
    if (c.length < 12) continue;
    final conf = double.tryParse(c[10]) ?? -1;
    final word = c[11].trim();
    if (conf < 0 || word.isEmpty) continue;
    (lines['${c[2]}-${c[3]}-${c[4]}'] ??= []).add(word);
    confs.add(conf);
    final l = int.tryParse(c[6]) ?? 0, t = int.tryParse(c[7]) ?? 0, w = int.tryParse(c[8]) ?? 0, h = int.tryParse(c[9]) ?? 0;
    words.add(OcrWord(word, l, t, l + w, t + h, conf));
  }
  final text = lines.values.map((w) => w.join(' ')).join('\n');
  return OcrResult(text, confs.isEmpty ? 0 : confs.reduce((a, b) => a + b) / confs.length, words);
}

// ═════════════════ قارئ الأرقام الي يتعلم ═════════════════

const _side = 20;

/// شكل حرف محفوظ (رقم أو /): مصفوفة 20×20 + نسبة العرض للارتفاع.
class Glyph {
  Glyph(this.label, this.bits, this.aspect);
  final String label;
  final Uint8List bits;
  final double aspect;
  Map<String, dynamic> toJson() => {'l': label, 'b': base64Encode(bits), 'a': aspect};
  static Glyph fromJson(Map<String, dynamic> j) => Glyph(j['l'], base64Decode(j['b']), (j['a'] as num).toDouble());
}

class _Comp {
  _Comp(this.x0, this.y0, this.x1, this.y1);
  int x0, y0, x1, y1;
  int get w => x1 - x0 + 1;
  int get h => y1 - y0 + 1;
}

/// قراءة رقم: النص بترتيب الورقة (المجموعات من اليمين) والثقة (0..1)، وكم حرف ما انعرف.
class DigitRead {
  const DigitRead(this.text, this.confidence, this.unknown, this.glyphs);
  final String text;
  final double confidence;
  final int unknown;
  final int glyphs;
}

class DigitReader {
  DigitReader([List<Glyph>? glyphs]) : glyphs = glyphs ?? [];
  final List<Glyph> glyphs;

  /// أقصى عدد أشكال محفوظة لكل حرف (الأحدث يبقى).
  static const perLabel = 40;

  /// أقصى مسافة حتى ينحسب الحرف «معروف».
  static const threshold = 0.24;

  /// فرق المسافة بين أقرب حرفين مختلفين الي تحته الحرف يعتبر ملتبس.
  static const ambiguity = 0.06;

  static DigitReader fromJson(List<dynamic>? j) => DigitReader([for (final g in j ?? const []) Glyph.fromJson(g)]);
  List<Map<String, dynamic>> toJson() => [for (final g in glyphs) g.toJson()];

  /// الأشكال المكتوبة بالصورة (من اليسار لليمين): أبيض وأسود، مكونات متصلة، والشرطات الطويلة (-----) تنشال.
  static (img.Image, List<_Comp>) segment(img.Image src) {
    final g = img.grayscale(img.Image.from(src));
    final w = g.width, h = g.height;
    final lum = Uint8List(w * h);
    final hist = List<int>.filled(256, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = g.getPixel(x, y).r.toInt();
        lum[y * w + x] = v;
        hist[v]++;
      }
    }
    final t = _otsu(hist, w * h);
    final ink = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      ink[i] = lum[i] < t ? 1 : 0;
    }
    final seen = Uint8List(w * h);
    final comps = <_Comp>[];
    for (var i = 0; i < w * h; i++) {
      if (ink[i] == 0 || seen[i] == 1) continue;
      final c = _Comp(i % w, i ~/ w, i % w, i ~/ w);
      final stack = [i];
      seen[i] = 1;
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        final x = k % w, y = k ~/ w;
        if (x < c.x0) c.x0 = x;
        if (x > c.x1) c.x1 = x;
        if (y < c.y0) c.y0 = y;
        if (y > c.y1) c.y1 = y;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            final xx = x + dx, yy = y + dy;
            if (xx < 0 || yy < 0 || xx >= w || yy >= h) continue;
            final j = yy * w + xx;
            if (ink[j] == 1 && seen[j] == 0) {
              seen[j] = 1;
              stack.add(j);
            }
          }
        }
      }
      comps.add(c);
    }
    if (comps.isEmpty) return (g, comps);
    final maxH = comps.map((c) => c.h).reduce(math.max);
    final keep = <_Comp>[
      for (final c in comps)
        // الصفر الهندي نقطة صغيرة فينحسب، والغبار الأصغر منه ينشال؛ والشرطات الطويلة الفاصلة تنشال
        if (c.h >= maxH * 0.12 && c.w >= maxH * 0.08 && !(c.w > c.h * 3.2 && c.h < maxH * 0.35)) c,
    ];
    // أجزاء الحرف الوحد المتراكبة عمودياً (مثل رقم مقطوع) تندمج
    keep.sort((a, b) => a.x0.compareTo(b.x0));
    final merged = <_Comp>[];
    for (final c in keep) {
      if (merged.isNotEmpty) {
        final p = merged.last;
        final ov = math.min(p.x1, c.x1) - math.max(p.x0, c.x0);
        if (ov > math.min(p.w, c.w) * 0.6) {
          p
            ..x0 = math.min(p.x0, c.x0)
            ..x1 = math.max(p.x1, c.x1)
            ..y0 = math.min(p.y0, c.y0)
            ..y1 = math.max(p.y1, c.y1);
          continue;
        }
      }
      merged.add(c);
    }
    return (g, merged);
  }

  static (Uint8List, double) _normalize(img.Image g, _Comp c, int threshold) {
    final s = math.max(c.w, c.h);
    final bits = Uint8List(_side * _side);
    final ox = c.x0 - (s - c.w) / 2, oy = c.y0 - (s - c.h) / 2;
    for (var y = 0; y < _side; y++) {
      for (var x = 0; x < _side; x++) {
        // متوسط البكسلات داخل المربع الصغير
        final sx0 = (ox + x * s / _side).floor(), sx1 = (ox + (x + 1) * s / _side).ceil();
        final sy0 = (oy + y * s / _side).floor(), sy1 = (oy + (y + 1) * s / _side).ceil();
        var dark = 0, n = 0;
        for (var yy = sy0; yy < sy1; yy++) {
          for (var xx = sx0; xx < sx1; xx++) {
            n++;
            if (xx < c.x0 || xx > c.x1 || yy < c.y0 || yy > c.y1) continue;
            if (g.getPixel(xx, yy).r.toInt() < threshold) dark++;
          }
        }
        bits[y * _side + x] = n > 0 && dark * 3 >= n ? 1 : 0;
      }
    }
    return (bits, c.w / c.h);
  }

  static double _dist(Uint8List a, double aa, Uint8List b, double ab) {
    var d = 0;
    var ink = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) d++;
      if (a[i] == 1 || b[i] == 1) ink++;
    }
    // نسبة الاختلاف من الحبر (مو من كل المربع) + فرق الشكل (١ عمودي، / مايل وأعرض)
    return (ink == 0 ? 0 : d / ink) * 0.8 + (math.log(aa / ab)).abs() * 0.25;
  }

  int _threshold(img.Image g) {
    final hist = List<int>.filled(256, 0);
    for (final p in g) {
      hist[p.r.toInt()]++;
    }
    return _otsu(hist, g.width * g.height);
  }

  /// يقرا الأرقام بالصورة. المجموعات (بين /) من اليمين لليسار مثل الورقة، وأرقام كل مجموعة مثل ما مكتوبة.
  DigitRead read(img.Image crop) {
    final (g, comps) = segment(crop);
    if (comps.isEmpty) return const DigitRead('', 0, 0, 0);
    final t = _threshold(g);
    final labels = <String>[];
    var conf = 1.0;
    var unknown = 0;
    for (final c in comps) {
      final (bits, asp) = _normalize(g, c, t);
      // أقرب شكل لكل حرف
      final byLabel = <String, double>{};
      for (final gl in glyphs) {
        final d = _dist(bits, asp, gl.bits, gl.aspect);
        if (d < (byLabel[gl.label] ?? double.infinity)) byLabel[gl.label] = d;
      }
      final ranked = byLabel.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
      if (ranked.isEmpty || ranked.first.value > threshold) {
        unknown++;
        labels.add('?');
        conf = 0;
        continue;
      }
      labels.add(ranked.first.key);
      // الشك الحقيقي: الشكل قريب من حرفين مختلفين (مثل ١ و /)
      final margin = ranked.length < 2 ? threshold : ranked[1].value - ranked.first.value;
      conf = math.min(conf, (margin / ambiguity).clamp(0.0, 1.0));
    }
    // بترتيب الورقة: المجموعات من اليمين
    final groups = labels.join().split('/').reversed.where((x) => x.isNotEmpty).toList();
    return DigitRead(groups.map(_toArabicDigits).join('/'), conf, unknown, comps.length);
  }

  /// يتعلم من قيمة صحيحة (كتبها أو أكدها المستخدم): كل شكل بالصورة يتحفظ بحرفه.
  /// يرجع true إذا عدد الأشكال طابق الحروف (وإلا ما يتعلم حتى ما يتعلم غلط).
  bool learn(img.Image crop, String truth) {
    final (g, comps) = segment(crop);
    // ترتيب الحروف كما تبين بالصورة من اليسار: المجموعات معكوسة، وأرقام كل مجموعة مثل ما هي
    final visual = plainNumber(truth).split('/').where((x) => x.trim().isNotEmpty).toList().reversed.join('/');
    final chars = [for (final r in westernDigits(visual).runes) String.fromCharCode(r)].where((c) => c.trim().isNotEmpty).toList();
    if (chars.isEmpty) return false;
    final t = _threshold(g);
    // خط مائل زايد على الطرف (مثل «العدد/» داخل المربع) ينشال
    var list = [...comps];
    bool slash(_Comp c) => isSlashShape(_normalize(g, c, t).$1);
    while (list.length > chars.length && slash(list.last) && chars.last != '/') {
      list.removeLast();
    }
    while (list.length > chars.length && slash(list.first) && chars.first != '/') {
      list.removeAt(0);
    }
    if (chars.length != list.length) return false;
    comps
      ..clear()
      ..addAll(list);
    for (var i = 0; i < comps.length; i++) {
      final (bits, asp) = _normalize(g, comps[i], t);
      glyphs.add(Glyph(chars[i], bits, asp));
      final same = glyphs.where((x) => x.label == chars[i]).toList();
      if (same.length > perLabel) glyphs.remove(same.first);
    }
    return true;
  }

  int get learnedCount => glyphs.length;
}

/// شكل خط مائل «/»: الحبر بالزاوية اليمنى فوك واليسرى جوه، والزاويتين الثانيتين فارغة تقريباً.
bool isSlashShape(Uint8List bits) {
  int q(int x0, int y0) {
    var n = 0;
    for (var y = y0; y < y0 + _side ~/ 2; y++) {
      for (var x = x0; x < x0 + _side ~/ 2; x++) {
        n += bits[y * _side + x];
      }
    }
    return n;
  }

  final tl = q(0, 0), tr = q(_side ~/ 2, 0), bl = q(0, _side ~/ 2), br = q(_side ~/ 2, _side ~/ 2);
  final on = tr + bl, off = tl + br;
  return on > 8 && off * 3 < on;
}

String _toArabicDigits(String s) => s.replaceAllMapped(RegExp('[0-9]'), (m) => String.fromCharCode(0x0660 + m[0]!.codeUnitAt(0) - 0x30));

int _otsu(List<int> hist, int total) {
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0.0, t = 128;
  for (var i = 0; i < 256; i++) {
    wB += hist[i];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += i * hist[i];
    final mB = sumB / wB, mF = (sum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      t = i;
    }
  }
  return t + 1;
}

// ═════════════════ مواضع المعلومات (شكل الوثيقة) ═════════════════

/// الحقول الي ممكن تتعلّم مواضعها.
const zoneFields = {
  'issue': 'العدد (رقم الإضبارة ورقم الوثيقة)',
  'date': 'التاريخ',
  'subject': 'الموضوع',
  'unit': 'اسم الجهة في الترويسة',
  'grade': 'التصنيف (الختم: محدود، سري...)',
  'fileHand': 'رقم الإضبارة بخط اليد (الواردة، أعلى الكتاب)',
};

/// مكان معلومة بالصفحة الأولى (نسب من 0 لـ 1 حتى ما تتأثر بحجم الصورة).
class Zone {
  Zone(this.field, this.l, this.t, this.r, this.b, {this.key, this.off});
  final String field;
  final double l, t, r, b;

  /// مربوط بكلمة («العدد»/«التاريخ»/«الموضوع»): مكانه يمشي ويا الكلمة بكل كتاب، حتى لو الترويسة
  /// أطول أو الصورة مزاحة. [off] = يسار/فوق/يمين/تحت نسبة لزاوية الكلمة (يمين-فوق) بوحدة ارتفاع الكلمة.
  final String? key;
  final List<double>? off;
  Map<String, dynamic> toJson() => {'f': field, 'l': l, 't': t, 'r': r, 'b': b, if (key != null) 'k': key, if (off != null) 'o': off};
  static Zone fromJson(Map<String, dynamic> j) => Zone(
      j['f'], (j['l'] as num).toDouble(), (j['t'] as num).toDouble(), (j['r'] as num).toDouble(), (j['b'] as num).toDouble(),
      key: j['k'] as String?, off: j['o'] == null ? null : [for (final v in j['o'] as List) (v as num).toDouble()]);

  img.Image crop(img.Image page) {
    final x = (l * page.width).floor().clamp(0, page.width - 1), y = (t * page.height).floor().clamp(0, page.height - 1);
    final w = ((r - l) * page.width).ceil().clamp(1, page.width - x), h = ((b - t) * page.height).ceil().clamp(1, page.height - y);
    return img.copyCrop(page, x: x, y: y, width: w, height: h);
  }
}

/// شكل وثيقة متعلّم: لنوع (صادرة/واردة)، وممكن أكثر من شكل للواردة (كل جهة ترسل بشكلها).
class DocLayout {
  DocLayout({required this.id, required this.kind, required this.name, List<Zone>? zones, this.uses = 0}) : zones = zones ?? [];
  final String id;
  final DocKind kind;
  String name;
  final List<Zone> zones;
  int uses;
  Zone? zone(String field) => zones.where((z) => z.field == field).firstOrNull;
  Map<String, dynamic> toJson() => {'id': id, 'kind': kind.key, 'name': name, 'zones': [for (final z in zones) z.toJson()], 'uses': uses};
  static DocLayout fromJson(Map<String, dynamic> j) => DocLayout(
      id: j['id'],
      kind: DocKindName.parse(j['kind']),
      name: j['name'] ?? '',
      zones: [for (final z in j['zones'] ?? []) Zone.fromJson(z)],
      uses: j['uses'] ?? 0);
}

List<DocLayout> layoutsOf(ArchiveStore s) => [for (final j in (s.extra['layouts'] as List? ?? [])) DocLayout.fromJson(j)];
void saveLayouts(ArchiveStore s, List<DocLayout> l) => s.extra['layouts'] = [for (final x in l) x.toJson()];
DigitReader digitsOf(ArchiveStore s) => DigitReader.fromJson(s.extra['digits'] as List?);
void saveDigits(ArchiveStore s, DigitReader r) => s.extra['digits'] = r.toJson();

/// نتيجة قراءة وثيقة: القيم + الحقول المشكوك بيها + اقتراحات الوحدة.
class ReadResult {
  String fileRef = '', number = '', date = '', subject = '', unit = '';

  /// الصنف (أ/ب/ج) إذا عرفه من كلمة متعلّمة، والكلمة المقروءة نفسها.
  String grade = '', gradeText = '';

  /// رقم الوارد المكتوب باليد (الواردة).
  String inRef = '';

  /// الواردة: رقم الإضبارة في عدد الجهة المرسلة. الترقيم موحّد، فغالباً هو رقم إضبارتي أيضاً: يُقترح ولا يُعتمد وحده.
  String senderRef = '';

  /// القراءة الأصلية للموضوع والجهة (قبل التصحيح) حتى يتعلم منها وقت الاعتماد.
  String readSubject = '', readUnit = '';
  final doubts = <String>{};
  final notes = <String, String>{};
  List<RefUnit> unitSuggestions = const [];
  DocLayout? layout;

  /// قراءة Gemini: القيم مثل ما رجعت (حتى يتعلم من تصحيحك وقت الاعتماد)، وأسماء المرفقات.
  Map<String, String> aiVals = const {};
  List<String>? attachNames;
  bool byAi = false;

  /// انقرت بقراءتين متطابقات (أو انحسم المختلف).
  bool verified = false;
}

/// الثقة الأقل من هذا = مشكوك.
const textConfidence = 72.0;
const digitConfidence = 0.5;

/// يقرا الصفحة الأولى حسب شكل الوثيقة المتعلّم.
Future<ReadResult> readDocument(ArchiveStore store, img.Image page, DocLayout layout, OcrEngine? engine, DigitReader digits,
    {required DocKind kind}) async {
  final r = ReadResult()..layout = layout;
  final issue = layout.zone('issue');
  // الكلمة ما انلكت بهالكتاب: الحقل يبقى للمراجعة (ما نقرا بمكان ثابت ونخمن)
  if (issue == null) r.doubts.addAll(['number', 'fileRef']);
  if (layout.zone('date') == null) r.doubts.add('date');
  if (layout.zone('subject') == null) r.doubts.add('subject');
  if (issue != null) {
    final d = digits.read(_prep(issue.crop(page)));
    final folders = [for (final f in store.folders) f.number];
    if (kind == DocKind.incoming) {
      // الوارد: العدد مال الجهة المرسلة؛ رقم الوثيقة = آخر جزء، ورقم الاضبارة الصحيح من خط اليد (تحت)
      final p = issueParts(d.text);
      r.number = p.isEmpty ? '' : p.last;
      r.fileRef = p.length > 1 ? (matchFolderNumber(p.take(p.length - 1).join('/'), folders) ?? p.take(p.length - 1).join('/')) : '';
    } else {
      final parts = splitIssueNumber(d.text, fileParts: store.fileRefParts, folders: folders);
      r.fileRef = parts.fileRef;
      r.number = parts.docNumber;
    }
    if (d.unknown > 0 || d.confidence < digitConfidence || r.number.isEmpty) {
      r.doubts.add('number');
      r.notes['number'] = digits.learnedCount == 0
          ? 'المرة الأولى: اكتب العدد بنفسك وسيتعلم البرنامج شكل الأرقام'
          : 'غير متأكد من ${d.unknown > 0 ? '${d.unknown} رقم' : 'القراءة'} (خصوصاً المكتوب باليد)';
    }
    if (r.fileRef.isEmpty || d.unknown > 0) r.doubts.add('fileRef');
  }
  final date = layout.zone('date');
  if (date != null) {
    final d = digits.read(_prep(date.crop(page)));
    r.date = normalizeDate(d.text);
    if (!isRealDate(r.date) || d.unknown > 0 || d.confidence < digitConfidence) {
      r.doubts.add('date');
      r.notes['date'] = r.date.isEmpty ? 'لم يُقرأ تاريخ كامل' : 'غير متأكد من كل الأرقام';
    }
  }
  final subj = layout.zone('subject');
  if (subj != null && engine != null) {
    final o = await engine.recognize(_png(subj.crop(page)), psm: 6);
    r.subject = cleanSubject(o.text);
    if (r.subject.isEmpty || o.confidence < textConfidence) {
      r.doubts.add('subject');
      r.notes['subject'] = 'وضوح القراءة ${o.confidence.round()}٪: راجع الكلمات';
    }
  } else if (subj != null) {
    r.doubts.add('subject');
  }
  if (kind == DocKind.outgoing) {
    r.unit = store.ownUnit;
    // مربع الترويسة (إذا متعلّم): يقرا اسم وحدتي مثل ما مكتوب، حتى يتعلم أشكاله
    final u = layout.zone('unit');
    if (u != null && engine != null) {
      final o = await engine.recognize(_png(u.crop(page)), psm: 6);
      final text = cleanUnit(o.text);
      r.readUnit = text;
      if (r.unit.isEmpty && text.isNotEmpty) {
        r.unit = text;
        r.notes['unit'] = 'هذا ما قُرئ من الترويسة: صحّحه واضغط «ثبّته اسم وحدتي» (أو يُثبَّت تلقائياً عند الاعتماد)';
      } else if (r.unit.isNotEmpty && text.isNotEmpty && !store.isOwnUnitText(text)) {
        // الترويسة ما تشبه اسم وحدتي المثبّت: تنبيه (يمكن كتاب مو من وحدتك، أو قراءة غلط)
        r.doubts.add('unit');
        r.notes['unit'] = 'قُرئ في الترويسة «$text» ولا يشبه اسم وحدتك: إذا كان الكتاب من وحدتك فاضغط ✓ (ويتعلم البرنامج هذا الشكل)، وإلا فصحّحه';
      }
    }
    if (store.ownUnit.isEmpty) {
      r.doubts.add('unit');
      r.notes['unit'] ??= 'اكتب اسم وحدتك واضغط «ثبّته اسم وحدتي»: يبقى ثابتاً لكل الصادرة';
    }
  } else {
    final u = layout.zone('unit');
    if (u != null && engine != null) {
      final o = await engine.recognize(_png(u.crop(page)), psm: 6);
      final text = cleanUnit(o.text);
      final m = store.matchUnit(text);
      if (m.exact != null) {
        r.unit = m.exact!.name;
      } else {
        r.unit = text;
        r.readUnit = text;
        r.unitSuggestions = m.suggestions;
        r.doubts.add('unit');
        r.notes['unit'] = m.suggestions.isEmpty
            ? 'الاسم غير موجود في المرجع: عدّله أو أضفه إلى المرجع'
            : 'الاسم ناقص أو مختلف عن المرجع: اختر الصحيح';
      }
    } else {
      r.doubts.add('unit');
    }
  }
  // الواردة: رقم الاضبارة بخط اليد (مع رقم الوارد) يغلب على العدد إذا اختلفوا
  final hand = kind == DocKind.incoming ? layout.zone('fileHand') : null;
  if (hand != null) {
    final h = digits.read(_prep(hand.crop(page)));
    final p = issueParts(h.text);
    final folders = [for (final f in store.folders) f.number];
    String fileRef = '', rest = '';
    for (var k = p.length; k >= 1; k--) {
      final m = matchFolderNumber(p.take(k).join('/'), folders);
      if (m != null) {
        fileRef = m;
        rest = p.skip(k).join('/');
        break;
      }
    }
    if (fileRef.isEmpty && p.length > 1) {
      fileRef = p.take(p.length - 1).join('/');
      rest = p.last;
    }
    if (fileRef.isNotEmpty) {
      if (r.fileRef.isNotEmpty && numberKey(r.fileRef) != numberKey(fileRef)) {
        r.notes['fileRef'] = 'رقم الإضبارة بخط اليد (${showNumber(fileRef)}) يختلف عن العدد (${showNumber(r.fileRef)}): اعتُمد خط اليد';
      }
      r.fileRef = fileRef;
      r.inRef = rest;
      if (h.unknown == 0 && h.confidence >= digitConfidence && matchFolderNumber(fileRef, folders) != null) {
        r.doubts.remove('fileRef');
      } else {
        r.doubts.add('fileRef');
      }
    } else {
      r.doubts.add('fileRef');
      r.notes['fileRef'] = 'لم يُقرأ رقم الإضبارة المكتوب بخط اليد: اكتبه وسيتعلم البرنامج خطه';
    }
  }
  // الصنف: من مكانه بالكتاب (إذا متعلّم). كلمة جديدة = شك حتى تختار الصنف ويتعلمها.
  final g = layout.zone('grade');
  if (g != null && engine != null) {
    final o = await engine.recognize(_png(g.crop(page)), psm: 7);
    r.gradeText = cleanUnit(o.text);
    final known = store.gradeFromText(r.gradeText);
    if (known != null) {
      r.grade = known;
    } else if (r.gradeText.isNotEmpty) {
      r.doubts.add('grade');
      r.notes['grade'] = 'كلمة تصنيف جديدة «${r.gradeText}»: اختر صنفها (أ/ب/ج) وسيتعلمها البرنامج';
    }
  }
  return r;
}

/// الموضوع كامل مثل ما هو، بس بدون كلمة «الموضوع /» وتطويل الحروف.
String cleanSubject(String s) => s
    .replaceAll('ـ', '')
    .replaceAll(RegExp(r'^\s*ال?موضوع\s*[/:،]?\s*'), '')
    .replaceAll(RegExp(r'\s*\n\s*'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    // وسخ القراءة بالآخر: رموز أو حرف/رقم منفرد (مثل « 0 |»)
    .replaceAll(RegExp(r'(\s+[|\\/_\-–.،,:;0Oo©®™"`~^*]{1,2})+\s*$'), '')
    .replaceAll(RegExp(r'^[\s./|]+|[\s.|]+$'), '')
    .trim();

/// اسم الجهة: الأسطر تنضم، وبدون «إلى/» والتطويل.
String cleanUnit(String s) => s
    .replaceAll('ـ', '')
    .replaceAll(RegExp(r'^\s*(إلى|الى|من)\s*[/:]?\s*'), '')
    .replaceAll(RegExp(r'\s*\n\s*'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// تكبير الصور الصغيرة (المحرك والقارئ أدق بالحروف الكبيرة).
img.Image _prep(img.Image c) => c.height < 60 ? img.copyResize(c, height: 60 * 2, interpolation: img.Interpolation.cubic) : c;

Uint8List _png(img.Image c) {
  final p = c.height < 40 ? img.copyResize(c, height: c.height * 3, interpolation: img.Interpolation.cubic) : c;
  return Uint8List.fromList(img.encodePng(p));
}

/// بعد ما المستخدم يصحح/يأكد: القارئ يتعلم أشكال أرقام العدد والتاريخ من الوثيقة.
int learnFromApproved(DigitReader digits, img.Image page, DocLayout layout, ArchiveDoc d, int fileRefParts) {
  var n = 0;
  final issue = layout.zone('issue');
  if (issue != null && d.number.isNotEmpty) {
    final fileRef = d.fileRef.isEmpty ? '' : '${plainNumber(d.fileRef)}/';
    if (digits.learn(_prep(issue.crop(page)), '$fileRef${plainNumber(d.number)}')) n++;
  }
  final date = layout.zone('date');
  if (date != null && d.date.isNotEmpty) {
    // التاريخ بالورقة: سنة/شهر/يوم ← بترتيب الورقة من اليمين: يوم/شهر/سنة
    final p = d.date.split('/');
    if (p.length == 3) {
      final day = int.parse(p[2]).toString(), month = int.parse(p[1]).toString();
      final candidates = ['$day/$month/${p[0]}', '${p[2]}/${p[1]}/${p[0]}'];
      for (final c in candidates) {
        if (digits.learn(_prep(date.crop(page)), c)) {
          n++;
          break;
        }
      }
    }
  }
  final hand = d.kind == DocKind.incoming ? layout.zone('fileHand') : null;
  if (hand != null && d.fileRef.isNotEmpty) {
    final truth = '${plainNumber(d.fileRef)}${d.inRef.isEmpty ? '' : '/${plainNumber(d.inRef)}'}';
    if (digits.learn(_prep(hand.crop(page)), truth)) n++;
  }
  return n;
}

/// نص الصفحة كامل (بدون إنترنت) بحجم معقول حتى القراءة بالهاتف تبقى سريعة.
Future<String> readPageText(OcrEngine engine, img.Image page) async => (await readPageOcr(engine, page)).text;

/// تجهيز صورة الكتاب للقارئ (فك، تدوير حسب الكاميرا، تصغير، رمادي) ← PNG. شغل ثقيل: ينحسب بخيط
/// ثاني ([readFileOcr]) حتى الشاشة تبقى سلسة.
Uint8List? ocrInputPng(Uint8List bytes) {
  final im = img.decodeImage(bytes);
  if (im == null) return null;
  final page = img.bakeOrientation(im);
  final scaled = page.width > 1800 ? img.copyResize(page, width: 1800) : page;
  return _png(img.grayscale(img.Image.from(scaled)));
}

/// قراءة صفحة من ملفها: التجهيز بخيط ثاني، والقراءة بالقارئ.
Future<OcrResult> readFileOcr(OcrEngine engine, File f) async {
  final bytes = await f.readAsBytes();
  final png = await Isolate.run(() => ocrInputPng(bytes));
  return png == null ? OcrResult('', 0) : engine.recognize(png, psm: 4);
}

Future<OcrResult> readPageOcr(OcrEngine engine, img.Image page) async {
  final scaled = page.width > 1800 ? img.copyResize(page, width: 1800) : page;
  return engine.recognize(_png(img.grayscale(img.Image.from(scaled))), psm: 4);
}

/// قائمة المرفقات من صفحة الكتاب الأصلي ← [parseAttachmentList].
Future<List<String>?> readAttachmentList(OcrEngine engine, img.Image page) async => parseAttachmentList(await readPageText(engine, page));

/// تعبئة تلقائية من نص الكتاب كامل (بدون تعليم مواضع): «العدد»، «التاريخ»، «الموضوع»، الترويسة
/// (الجهة)، والختم (الصنف). الي ينقرى واضح ينملي بدون شك؛ الي مو واضح ينملي إذا ممكن ويصير ⚠️
/// حتى تأكده، وما يخمن شي ما لكاه. [conf] ثقة القراءة الكلية (أقل من [textConfidence] = شك بالنصوص).
ReadResult readFromText(ArchiveStore store, String text, double conf, {required DocKind kind}) {
  final r = ReadResult();
  final lines = [for (final l in text.split(RegExp(r'\r?\n'))) l.replaceAll('ـ', '').replaceAll(RegExp('[\u200E\u200F]'), '').trim()];
  String after(String line) {
    final m = RegExp(r'[/:]').firstMatch(line);
    return m == null ? line.replaceFirst(RegExp(r'^\S+\s*'), '') : line.substring(m.end);
  }

  // الكلمة المفتاحية ممكن قبلها كم حرف وسخ من القراءة (ختم، خط): ناخذ الي من الكلمة وبعد
  String? from(String line, RegExp key) {
    final m = key.firstMatch(line);
    return m == null ? null : line.substring(m.start);
  }

  // القراءة تحوّل التطويل (ـــ) لحرف «س» أحياناً («العسدد»، «الشاريسخ»): الكلمات المفتاحية تتحمله
  final subjectKey = fuzzyKeyword('الموضوع');
  final dateKey = RegExp('(${fuzzyKeyword('التاريخ').pattern}|${fuzzyKeyword('الشاريخ').pattern})');
  final issueKey = RegExp('${fuzzyKeyword('العدد').pattern}[\\s]*[/:]');

  final folders = [for (final f in store.folders) f.number];
  var headerEnd = lines.length;
  for (var i = 0; i < lines.length; i++) {
    final k = arabicKey(lines[i]);
    if (k.isEmpty) continue;
    final subjLine = r.subject.isEmpty && !k.startsWith('كتاب') ? from(lines[i], subjectKey) : null;
    final dateLine = r.date.isEmpty ? from(lines[i], dateKey) : null;
    final issueLine = r.number.isEmpty && r.fileRef.isEmpty ? from(lines[i], issueKey) : null;
    if (subjLine != null && subjLine.indexOf(RegExp(r'[/:]')) >= 0 && subjLine.indexOf(RegExp(r'[/:]')) < 14) {
      r.subject = store.applyWordFixes(cleanSubject(after(subjLine)));
      r.readSubject = r.subject;
      // موثوق: القراءة واضحة، أو كل كلماته معروفة من مواضيعك السابقة
      if (r.subject.isEmpty || (conf < textConfidence && !store.allKnown(r.subject))) r.doubts.add('subject');
    } else if (dateLine != null) {
      // تاريخ كامل بسنة 4 أرقام بس (رقم ناقص أو خط يد ما انقرى = فارغ + تنبيه، بدون تخمين)
      final m = RegExp(r'(\d{4})\s*[/\-.]\s*(\d{1,2})\s*[/\-.]\s*(\d{1,2})(?!\d)|(?<!\d)(\d{1,2})\s*[/\-.]\s*(\d{1,2})\s*[/\-.]\s*(\d{4})')
          .firstMatch(westernDigits(after(dateLine)));
      final d = m == null ? '' : normalizeDate(m[0]!);
      if (d.isNotEmpty && isRealDate(d)) {
        r.date = d;
      } else {
        r.doubts.add('date');
        r.notes['date'] = 'لم يُقرأ التاريخ بوضوح (قد يكون بخط اليد): اكتبه';
      }
    } else if (issueLine != null) {
      if (headerEnd > i) headerEnd = i;
      final raw = after(issueLine);
      final p = issueParts(raw.replaceAll(RegExp(r'[^0-9٠-٩/\s\-–.]'), ' '));
      if (kind == DocKind.incoming) {
        r.number = p.isEmpty ? '' : p.last;
        // الوارد: رقم اضبارة الجهة المرسلة (مو اضبارتنا) — ينحفظ إذا مقروء أرقام بس
        r.fileRef = p.length > 1 ? (matchFolderNumber(p.take(p.length - 1).join('/'), folders) ?? p.take(p.length - 1).join('/')) : '';
      } else {
        // الصادر: رقم الاضبارة لازم يطابق اضبارة موجودة عندك، والا ما ينكتب (ممكن مقروء غلط)
        final sp = splitIssueNumber(raw, fileParts: store.fileRefParts, folders: folders);
        final matched = matchFolderNumber(sp.fileRef, folders) != null;
        r.fileRef = matched ? sp.fileRef : '';
        r.number = matched && RegExp(r'^[0-9٠-٩]+$').hasMatch(sp.docNumber) ? sp.docNumber : '';
      }
      // آخر جزء بعد الخط المائل مو رقم (شرطات أو خط يد ما انقرى) = رقم الوثيقة ما انقرى، ما ناخذ رقم الاضبارة بداله
      final segs = [for (final x in westernDigits(raw).split('/')) x.trim()];
      final last = segs.lastWhere((x) => x.isNotEmpty, orElse: () => '');
      if (!RegExp(r'^\d+$').hasMatch(last)) {
        if (kind == DocKind.incoming && r.number.isNotEmpty) {
          final all = issueParts(raw.replaceAll(RegExp(r'[^0-9٠-٩/\s\-–.]'), ' '));
          r.fileRef = matchFolderNumber(all.join('/'), folders) ?? all.join('/');
        }
        r.number = '';
      }
      // رقم الوثيقة غالباً بخط اليد: إذا ما انقرى رقم واضح، أو القراءة مو قوية = شك
      if (r.number.isEmpty || !RegExp(r'^[0-9٠-٩]+$').hasMatch(r.number) || conf < 80) {
        r.doubts.add('number');
        r.notes['number'] = 'لم يُقرأ رقم الوثيقة (بخط اليد) بوضوح: اكتبه، وسيتعلم البرنامج خطك عندما تعلّم مكانه';
      }
      if (r.fileRef.isEmpty || matchFolderNumber(r.fileRef, folders) == null) r.doubts.add('fileRef');
    } else if (RegExp(r'^(الي|الى)\s*[/:]').hasMatch(k) && headerEnd > i) {
      headerEnd = i;
    }
    // الصنف: ختم بسطر لحاله فوق (محدود/سري/مكتوم…)
    if (r.gradeText.isEmpty && i < 6 && RegExp(r'^(محدود|سري|سري جدا|سري للغايه|مكتوم|شخصي)$').hasMatch(k)) {
      r.gradeText = lines[i];
      final g = store.gradeFromText(r.gradeText);
      if (g != null) {
        r.grade = g;
      } else {
        r.doubts.add('grade');
        r.notes['grade'] = 'كلمة تصنيف جديدة «${r.gradeText}»: اختر صنفها (أ/ب/ج) وسيتعلمها البرنامج';
      }
    }
  }
  if (r.subject.isEmpty) r.doubts.add('subject');
  if (r.fileRef.isEmpty) r.doubts.add('fileRef');
  if (r.date.isEmpty) r.doubts.add('date');
  if (r.number.isEmpty) r.doubts.add('number');
  // الترويسة: أسطر كلمات بس قبل «العدد/إلى» (بدون البسملة والختم والشعارات والقسم بين قوسين،
  // وبدون أي سطر بيه أرقام أو رموز — مثل سطر تاريخ انقرى غلط)
  final head = lines.take(headerEnd).where((l) {
    final k = arabicKey(l);
    return k.length >= 4 &&
        !RegExp(r'^(بسم الله|محدود|سري|مكتوم|الجيش|سور الوطن|ودرعه|نصر من الله)').hasMatch(k) &&
        !dateKey.hasMatch(l) &&
        !issueKey.hasMatch(l) &&
        !l.contains(RegExp(r'[()]')) && // القسم بين قوسين مثل «(الحركات)»
        RegExp(r'^[\u0600-\u06FF\s]+$').hasMatch(l);
  }).toList();
  // الجهة تنكتب بس إذا سطر بالترويسة يطابق المرجع (اسم أو شكل متعلّم من تصحيح سابق).
  // غير هيج تبقى فارغة + تنبيه (ما نكتب قراءة مو أكيدة)، والسطر المقروء ينحفظ حتى يتعلم من تصحيحك.
  if (kind == DocKind.incoming) {
    for (final l in head.reversed) {
      final m = store.matchUnit(l);
      if (m.exact != null) {
        r.unit = m.exact!.name;
        break;
      }
    }
    if (r.unit.isEmpty) {
      if (head.isNotEmpty) r.readUnit = cleanUnit(head.last);
      r.doubts.add('unit');
      r.unitSuggestions = head.isEmpty ? const [] : store.matchUnit(head.last).suggestions;
      r.notes['unit'] = 'اكتب اسم الجهة (أو اختره من الاقتراحات): بعد الاعتماد يتعلم البرنامج شكلها في الكتاب ويتعرّف عليها في المرة القادمة';
    }
  } else {
    if (head.isNotEmpty) r.readUnit = cleanUnit(head.last);
    if (store.ownUnit.trim().isEmpty) {
      r.doubts.add('unit');
      r.notes['unit'] = 'اكتب اسم وحدتك مرة واحدة: بعد الاعتماد يُثبَّت في المرجع ويُكتب تلقائياً في كل صادرة';
    }
  }
  if (r.doubts.any(const {'number', 'date', 'fileRef'}.contains)) {
    r.notes['teach'] = 'الأرقام الصغيرة وخط اليد لا تُقرأ جيداً من الصفحة كاملة: استخدم «علّم المواضع» مرة واحدة لهذا الشكل ليقرأها البرنامج ويتعلمها';
  }
  return r;
}

/// يدمج قراءتين: الأولى (المواضع المتعلّمة) تغلب، والفارغ ينملي من الثانية (النص كامل).
ReadResult mergeReads(ReadResult first, ReadResult second) {
  final r = ReadResult()..layout = first.layout;
  String pick(String a, String b) => a.isNotEmpty ? a : b;
  r
    ..fileRef = pick(first.fileRef, second.fileRef)
    ..number = pick(first.number, second.number)
    ..date = pick(first.date, second.date)
    ..subject = pick(first.subject, second.subject)
    ..unit = pick(first.unit, second.unit)
    ..grade = pick(first.grade, second.grade)
    ..gradeText = pick(first.gradeText, second.gradeText)
    ..inRef = pick(first.inRef, second.inRef)
    ..readSubject = pick(first.readSubject, second.readSubject)
    ..readUnit = pick(first.readUnit, second.readUnit)
    ..unitSuggestions = first.unitSuggestions.isNotEmpty ? first.unitSuggestions : second.unitSuggestions;
  for (final f in {...first.doubts, ...second.doubts}) {
    final fromFirst = switch (f) {
      'fileRef' => first.fileRef.isNotEmpty,
      'number' => first.number.isNotEmpty,
      'date' => first.date.isNotEmpty,
      'subject' => first.subject.isNotEmpty,
      'unit' => first.unit.isNotEmpty,
      'grade' => first.grade.isNotEmpty || first.gradeText.isNotEmpty,
      _ => true,
    };
    // الحقل جاي من القراءة الأولى: شكّه منها؛ والا من الثانية
    if (fromFirst ? first.doubts.contains(f) : second.doubts.contains(f)) r.doubts.add(f);
  }
  r.notes
    ..addAll(second.notes)
    ..addAll(first.notes);
  return r;
}

/// كلمة مفتاحية تتحمل أخطاء القراءة الشائعة: تطويل انقرى «س» أو فراغ بين الحروف، والهمزات.
RegExp fuzzyKeyword(String word) {
  final norm = word.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ى', 'ي');
  final parts = <String>[];
  for (final ch in norm.split('')) {
    final c = switch (ch) {
      'ا' => '[اأإآ]',
      'ي' => '[يى]',
      'ه' => '[هة]',
      _ => RegExp.escape(ch),
    };
    parts.add(c);
  }
  return RegExp(parts.join(r'[سـ\s]*'));
}

/// معاينة مربع وقت التعليم: يقرا المربع مثل ما راح يقراه بعدين (الأرقام بقارئ الأرقام المتعلّم،
/// والنص بقارئ النص) حتى تشوف فوراً إذا المربع بمكانه الصح.
Future<String> readZoneText(img.Image page, Zone z, OcrEngine? engine, DigitReader digits) async {
  final crop = z.crop(page);
  if (z.field == 'issue' || z.field == 'date' || z.field == 'fileHand') {
    // الأرقام بقارئ الأرقام بس (قارئ النص العام يطلع رموز غلط على الأرقام العربية)
    final d = digits.read(_prep(crop));
    final t = d.text.replaceAll('?', '؟').trim();
    if (t.isEmpty) return '';
    return d.unknown == 0 ? t : '$t   (؟ = رقم لم يتعلمه البرنامج بعد: اكتب الرقم الصحيح في الحقل واعتمد، وسيتعلمه)';
  }
  if (engine == null) return '';
  final o = await engine.recognize(_png(crop), psm: z.field == 'subject' ? 6 : 7);
  return o.text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// بذرة الأرقام المطبوعة (٠-٩ و«/» بخطوط عربية شائعة) حتى القارئ يعرف الأرقام المطبوعة من أول كتاب.
/// خط اليد يتعلمه بعدين من كل وثيقة معتمدة (والأحدث يغلب لأن البذرة تطلع أول ما يمتلي كل حرف).
const digitSeedAssets = [
  ('assets/digits/seed_0.png', '0123456789'),
  ('assets/digits/seed_1.png', '0123456789'),
  ('assets/digits/seed_2.png', '0123456789'),
  ('assets/digits/slash_0.png', '1/2'),
  ('assets/digits/slash_1.png', '1/2'),
  ('assets/digits/slash_2.png', '1/2'),
];

/// يزرع البذرة مرة وحدة بالأرشيف (يرجع عدد الصور الي اتعلمت).
int seedDigits(ArchiveStore s, List<(Uint8List, String)> strips) {
  if (s.extra['digitsSeeded'] == 1) return 0;
  final r = digitsOf(s);
  var n = 0;
  for (final (bytes, truth) in strips) {
    final im = img.decodeImage(bytes);
    if (im != null && r.learn(im, truth)) n++;
  }
  saveDigits(s, r);
  s.extra['digitsSeeded'] = 1;
  return n;
}

/// تحديد المواضع تلقائياً من الكلمات: يلكى «العدد» و«التاريخ» و«الموضوع» بالصفحة (حتى لو انقرت
/// بتطويل «س»)، ويحدد المكان جنبها: الأرقام يسار «العدد/» و«التاريخ:» (ويا خط اليد)، وسطر الموضوع،
/// واسم الوحدة (السطر فوق «العدد» بنفس العمود). يرجع null إذا ما لكى ولا كلمة (ما يخمن).
Future<DocLayout?> autoLayout(img.Image page, OcrEngine engine, {required DocKind kind, InkMap? ink}) async =>
    (await scanPage(page, engine, kind: kind, ink: ink)).layout;

/// نتيجة فحص الصفحة: مكان الكلمات المفتاحية (بنقاط الصفحة المصغّرة [w]×[h]) والمواضع التلقائية.
class PageScan {
  PageScan(this.keys, this.w, this.h, this.layout);
  final Map<String, OcrWord> keys;
  final double w, h;
  final DocLayout? layout;
}

/// يربط كل مربع بأقرب كلمة مفتاحية بهالصفحة (حقله نفسه أولاً)، حتى بالكتب الجاية يمشي وياها.
Zone anchorZone(Zone z, PageScan s) {
  String? key = s.keys.containsKey(z.field) ? z.field : null;
  if (key == null && s.keys.isNotEmpty) {
    final cy = (z.t + z.b) / 2 * s.h;
    key = (s.keys.entries.toList()..sort((a, b) => (a.value.cy - cy).abs().compareTo((b.value.cy - cy).abs()))).first.key;
  }
  if (key == null) return Zone(z.field, z.l, z.t, z.r, z.b);
  final k = s.keys[key]!;
  final kh = math.max(k.h, 1).toDouble();
  return Zone(z.field, z.l, z.t, z.r, z.b,
      key: key, off: [(z.l * s.w - k.r) / kh, (z.t * s.h - k.t) / kh, (z.r * s.w - k.r) / kh, (z.b * s.h - k.t) / kh]);
}

DocLayout anchorLayout(DocLayout l, PageScan? s) => s == null || s.keys.isEmpty
    ? l
    : DocLayout(id: l.id, kind: l.kind, name: l.name, uses: l.uses, zones: [for (final z in l.zones) anchorZone(z, s)]);

/// شكل الوثيقة على هالصفحة بالذات: المربع المربوط بكلمة يروح وين ما الكلمة هسه، والمربع القديم
/// (بدون ربط) ينبدل بالتلقائي من الكلمات. إذا الكلمة ما موجودة بهالكتاب الحقل يبقى فارغ للمراجعة.
/// صفحة بلا ولا كلمة مفتاحية: يبقى الشكل المتعلّم مثل ما هو.
DocLayout placeLayout(DocLayout l, PageScan? s) {
  if (s == null || s.keys.isEmpty) return l;
  const keyed = {'issue', 'date', 'subject', 'unit'};
  final out = <Zone>[];
  for (final f in zoneFields.keys) {
    final z = l.zone(f);
    final a = s.layout?.zone(f);
    final k = z?.key == null ? null : s.keys[z!.key];
    if (z != null && k != null && z.off != null && z.off!.length == 4) {
      final kh = math.max(k.h, 1).toDouble(), o = z.off!;
      double cx(double v) => (v / s.w).clamp(0.0, 1.0);
      double cy(double v) => (v / s.h).clamp(0.0, 1.0);
      final nl = cx(k.r + o[0] * kh), nr = cx(k.r + o[2] * kh), nt = cy(k.t + o[1] * kh), nb = cy(k.t + o[3] * kh);
      if (nr - nl > 0.005 && nb - nt > 0.002) out.add(Zone(f, nl, nt, nr, nb, key: z.key, off: o));
    } else if (a != null && (z == null || z.key == null || keyed.contains(f))) {
      out.add(a);
    } else if (z != null && z.key == null && !keyed.contains(f)) {
      out.add(z);
    }
  }
  return DocLayout(id: l.id, kind: l.kind, name: l.name, zones: out, uses: l.uses);
}

/// الشكل المتعلّم محطوط على هالصفحة (فحص وحدة بالقارئ). بدون قارئ يرجع مثل ما هو.
Future<DocLayout> layoutOnPage(DocLayout l, img.Image page, OcrEngine? engine, {required DocKind kind}) async {
  if (engine == null) return l;
  return placeLayout(l, await scanPage(page, engine, kind: kind));
}

Future<PageScan> scanPage(img.Image page, OcrEngine engine, {required DocKind kind, InkMap? ink}) async {
  final scaled = page.width > 1800 ? img.copyResize(page, width: 1800) : page;
  final o = await engine.recognize(_png(img.grayscale(img.Image.from(scaled))), psm: 4, words: true);
  final pw = scaled.width.toDouble(), ph = scaled.height.toDouble();
  final keys = <String, OcrWord>{};
  if (o.words.isEmpty) return PageScan(keys, pw, ph, null);
  final map = ink ?? InkMap.fromImage(scaled);
  final sx = map.width / pw, sy = map.height / ph;
  OcrWord? find(List<RegExp> keys, {double maxY = 0.6}) {
    for (final w in o.words) {
      if (w.t > ph * maxY) continue;
      final t = w.text.replaceAll('ـ', '');
      if (keys.any((k) => k.hasMatch(t))) return w;
    }
    return null;
  }

  // الحبر يسار الكلمة المفتاحية بنفس السطر (الأرقام وخط اليد ما تنقرى كلمات زينة، فنمشي على الحبر)
  ({double l, double t, double r, double b})? leftOf(OcrWord k, {bool includeKey = false}) {
    final top = ((k.t - k.h * 0.6) * sy).round().clamp(0, map.height - 1);
    final bottom = ((k.b + k.h * 0.5) * sy).round().clamp(0, map.height - 1);
    final bh = bottom - top + 1;
    bool col(int x) {
      if (x < 0 || x >= map.width) return false;
      var c = 0;
      for (var y = top; y <= bottom; y++) {
        if (map.ink[y * map.width + x] == 1) c++;
      }
      return c > 0 && c < bh * 0.9;
    }

    final startX = ((k.l * sx).round() - 2).clamp(0, map.width - 1);
    final g = (map.width * 0.05).round();
    var x = startX, left = -1, run = 0;
    // نتخطى الفراغ والعلامات الرفيعة («:» و«/») بعد الكلمة لحد أول كتابة حقيقية (بعرض رقم تقريباً)
    final minW = (k.h * sx * 0.35).round().clamp(2, 40);
    while (x > 0 && startX - x < map.width * 0.15) {
      if (!col(x)) {
        x--;
        continue;
      }
      var w = 0;
      while (x - w >= 0 && col(x - w)) {
        w++;
      }
      if (w >= minW) break;
      x -= w;
    }
    final firstInk = x; // بداية الكتابة الحقيقية (بدون «:» و«/» الي بعد الكلمة)
    while (x >= 0 && run < g && startX - x < map.width * 0.45) {
      if (col(x)) {
        left = x;
        run = 0;
      } else {
        run++;
      }
      x--;
    }
    if (left < 0) return null;
    final right = includeKey ? (k.r * sx).round() + 3 : (firstInk + 4).clamp(0, map.width - 1);
    return (l: (left - 3) / map.width, t: top / map.height, r: right / map.width, b: bottom / map.height);
  }

  final zones = <Zone>[];
  final issueW = find([fuzzyKeyword('العدد')]);
  Zone? issueZ;
  if (issueW != null) {
    keys['issue'] = issueW;
    final z = leftOf(issueW);
    if (z != null) zones.add(issueZ = Zone('issue', z.l, z.t, z.r, z.b));
  }
  final dateW = find([fuzzyKeyword('التاريخ'), fuzzyKeyword('الشاريخ')]);
  if (dateW != null) {
    keys['date'] = dateW;
    final z = leftOf(dateW);
    if (z != null) zones.add(Zone('date', z.l, z.t, z.r, z.b));
  }
  final subjW = find([fuzzyKeyword('الموضوع')], maxY: 0.8);
  if (subjW != null) {
    keys['subject'] = subjW;
    final z = leftOf(subjW, includeKey: true);
    if (z != null) zones.add(Zone('subject', z.l, z.t, z.r, z.b));
  }
  // اسم الوحدة: أقرب سطر كتابة عربية فوق «العدد» بنفس عمود العدد (مو بين قوسين، ومو الشعار أو صورة):
  // الكلمات لازم وسطها بين بداية أرقام العدد ونهاية كلمة «العدد»، والسطر كلمتين عربي واضحات على الأقل.
  if (issueW != null) {
    final colL = issueZ != null ? issueZ.l * pw - pw * 0.03 : issueW.l - pw * 0.15;
    final colR = issueW.r + pw * 0.03;
    final above = o.words.where((w) {
      final cx = (w.l + w.r) / 2;
      return w.b < issueW.t && w.t > issueW.t - issueW.h * 6 && cx >= colL && cx <= colR;
    }).toList();
    // نجمع الكلمات بأسطر حسب الارتفاع
    final rows = <List<OcrWord>>[];
    for (final w in above..sort((a, b) => b.cy.compareTo(a.cy))) {
      final row = rows.where((r) => (r.first.cy - w.cy).abs() < w.h * 0.6).firstOrNull;
      if (row == null) {
        rows.add([w]);
      } else {
        row.add(w);
      }
    }
    for (final row in rows) {
      row.sort((a, b) => b.l.compareTo(a.l));
      final text = row.map((w) => w.text).join(' ');
      if (text.contains('(') || text.contains(')')) continue;
      if (!looksLikeName(text)) continue;
      final conf = row.map((w) => w.conf).reduce((a, b) => a + b) / row.length;
      if (conf < 20) continue; // الخط العريض بتطويل ينقرى بثقة قليلة، بس الشعار ينشال بالعمود
      final l = row.map((w) => w.l).reduce(math.min), r = row.map((w) => w.r).reduce(math.max);
      final t = row.map((w) => w.t).reduce(math.min), b = row.map((w) => w.b).reduce(math.max);
      final pad = (b - t) * 0.3;
      zones.add(Zone('unit', (l - 4) / pw, (t - pad) / ph, (r + 4) / pw, (b + pad) / ph));
      break;
    }
  }
  if (!zones.any((z) => z.field == 'issue' || z.field == 'date' || z.field == 'subject')) return PageScan(keys, pw, ph, null);
  final scan = PageScan(keys, pw, ph, null);
  final lay = DocLayout(id: 'auto_${DateTime.now().microsecondsSinceEpoch}', kind: kind, name: 'تلقائي', zones: zones, uses: 0);
  return PageScan(keys, pw, ph, anchorLayout(lay, scan));
}

/// سطر يشبه اسم جهة: كلمتين عربي (كل وحدة حرفين أو أكثر) والحروف العربية أغلب الكتابة
/// (مو رموز أو أرقام أو قراءة شعار).
bool looksLikeName(String text) {
  final t = text.replaceAll('ـ', '');
  final words = t.split(RegExp(r'\s+')).where((w) => RegExp(r'^[\u0621-\u064A]{2,}$').hasMatch(w.replaceAll(RegExp(r'[^\u0621-\u064A]'), '')) && w.replaceAll(RegExp(r'[\u0621-\u064A]'), '').length <= 1).toList();
  if (words.length < 2) return false;
  final letters = RegExp(r'[\u0621-\u064A]').allMatches(t).length;
  final other = t.replaceAll(RegExp(r'[\u0621-\u064A\s]'), '').length;
  return letters >= 6 && other * 5 <= letters;
}
