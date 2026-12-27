import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/ai_reader.dart';
import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/reader.dart';
import '../../core/convert/pdf_tools.dart';

/// الأرشيف المفتوح بالبرنامج (مجلده يختاره المستخدم: اللابتوب، هارد خارجي، أو مجلد البرنامج بالهاتف).
class ArchiveCtx {
  ArchiveCtx._(this.store);
  final ArchiveStore store;
  static ArchiveCtx? _current;
  static const _key = 'archive_root';

  static ArchiveCtx? get current => _current;

  /// بعد نقل الأرشيف لجهاز ثاني ومسحه من هذا: البرنامج ينسى مكانه (يرجع لشاشة البداية).
  static Future<void> forget() async {
    _current = null;
    await (await SharedPreferences.getInstance()).remove(_key);
  }

  /// مجلد الأرشيف المحفوظ (null = ما انختار بعد).
  static Future<String?> savedRoot() async => (await SharedPreferences.getInstance()).getString(_key);

  /// المجلد الافتراضي: الهاتف = داخل البرنامج، اللابتوب = المستندات.
  static Future<String> defaultRoot() async {
    final base = Platform.isAndroid || Platform.isIOS ? await getApplicationDocumentsDirectory() : await getApplicationDocumentsDirectory();
    return '${base.path}${Platform.pathSeparator}الأرشفة والترحيل';
  }

  static Future<ArchiveCtx> open(String root) async {
    final s = await ArchiveStore.open(Directory(root));
    await s.purge(); // اللي مرت عليهن 30 يوم بالسلة
    await s.relayoutAll(); // الترتيب الجديد: ملف وحده إذا بدون مرفقات، ومجلد إذا وياه مرفقات
    // الأرقام المطبوعة من أول كتاب (بذرة مرة وحدة)
    if (s.extra['digitsSeeded'] != 1) {
      try {
        seedDigits(s, [for (final (a, t) in digitSeedAssets) ((await rootBundle.load(a)).buffer.asUint8List(), t)]);
        await s.save();
      } catch (_) {}
    }
    // النماذج المرجعية (ترحيل صنف ج + فهرس الأضابير، مفرّغة) مرة وحدة
    if (s.extra['builtinTemplates'] != 1) {
      try {
        await installBuiltinTemplates(s, (await rootBundle.load('assets/templates/register_c.xlsx')).buffer.asUint8List(),
            (await rootBundle.load('assets/templates/index.docx')).buffer.asUint8List());
        await s.save();
      } catch (_) {}
    }
    // اضبارة رقمها انكتب ويا اسمها: يتصلّح لرقم بس، وسجلها ينكتب من جديد
    final fixed = await s.fixFolderNumbers();
    await (await SharedPreferences.getInstance()).setString(_key, root);
    final ctx = _current = ArchiveCtx._(s);
    // كل اضبارة إلها سجل ترحيل بمجلدها (حتى الفارغة)، وكل سنة إلها فهرس: مرة وحدة للموجود
    if (s.extra['registersAll'] != 2) {
      try {
        await ctx.commit(registers: s.folders);
        for (final y in s.years) {
          await writeIndex(s, y);
        }
        s.extra['registersAll'] = 2; // 2 = وياها سجل أرقام الكتب لكل قسم
        await s.save();
      } catch (_) {}
    } else if (fixed.isNotEmpty) {
      try {
        await ctx.commit(registers: fixed);
      } catch (_) {}
    }
    return ctx;
  }

  static void close() => _current = null;

  /// قارئ Gemini (مفتاحه مبني بالتطبيق). الاختبارات تبدّله بقارئ وهمي.
  static AiReaders? Function() aiFactory = AiReaders.builtIn;
  AiReaders? _ai;
  bool _aiMade = false;
  AiReaders? get ai {
    if (!_aiMade) {
      _ai = aiFactory();
      _aiMade = true;
    }
    return _ai;
  }

  /// يقرا الكتاب بـ Gemini من صورة صفحته الأولى. null = ماكو نت/مفتاح أو ما انفهم الجواب (يرجع للقارئ الداخلي).
  Future<ReadResult?> aiRead(File firstPage, DocKind kind, ArchiveFolder folder, {bool force = false}) async {
    final c = ai;
    if (c == null || !c.first.hasKey) return null;
    // النت انقطع قبل شوية: باقي الكتب بالدفعة تنقرا بالقارئ الداخلي مباشرة (بدون انتظار كل مرة)
    if (!force && _aiDownUntil != null && DateTime.now().isBefore(_aiDownUntil!)) return null;
    try {
      final bytes = await compute(shrinkForAi, await firstPage.readAsBytes());
      Object? err;
      final r = await aiReadDocument(store, c.first, bytes, kind, folder, second: c.second, judge: c.judge, onError: (e) => err = e);
      // كل القراءات فشلت بخطأ (نت/زحمة): الدفعة تكمل بالقارئ الداخلي دقيقتين بدون انتظار
      if (r == null && err != null) _aiDownUntil = DateTime.now().add(const Duration(minutes: 2));
      if (r != null) _aiDownUntil = null;
      return r;
    } catch (_) {
      return null;
    }
  }

  DateTime? _aiDownUntil;

  /// يحفظ البيانات ويعيد كتابة سجل كل اضبارة تغيّرت (إكسل/وورد بنموذجها).
  Future<void> commit({Iterable<ArchiveFolder> registers = const []}) async {
    await store.save();
    final years = <String>{};
    final secs = <ArchiveSection>{};
    for (final f in registers.toSet()) {
      await writeRegisters(store, f);
      years.add(store.yearOf(store.sectionOf(f)).id);
      secs.add(store.sectionOf(f));
    }
    // سجل أرقام الكتب (صادرة/واردة) لكل قسم تغيّر
    for (final sec in secs) {
      try {
        await writeSectionBooks(store, sec);
      } catch (_) {}
    }
    // فهرس الأضابير السنوي ينحدّث وياها
    for (final y in years) {
      try {
        await writeIndex(store, store.years.firstWhere((x) => x.id == y));
      } catch (_) {}
    }
    await store.save();
  }

  // ───── القارئ ─────

  OcrEngine? _engine;
  bool _engineTried = false;

  /// محرك قراءة العربي المحلي (بدون إنترنت): اللابتوب برنامج Tesseract المرفق، والهاتف المكتبة المدمجة.
  Future<OcrEngine?> engine() async {
    if (_engineTried) return _engine;
    _engineTried = true;
    try {
      final tessdata = await _tessdata();
      if (Platform.isAndroid) {
        _engine = ChannelTesseract(tessdata);
      } else if (Platform.isWindows) {
        // المرفق مع البرنامج أولاً، وإذا ما موجود (نسخة تطوير) المنصّب بالجهاز
        for (final exe in [
          File('${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}tesseract${Platform.pathSeparator}tesseract.exe'),
          File('${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\Tesseract-OCR\\tesseract.exe'),
        ]) {
          if (await exe.exists()) {
            _engine = ProcessTesseract(exe.path, tessdata);
            break;
          }
        }
      } else {
        final r = await Process.run('which', ['tesseract']);
        if (r.exitCode == 0) _engine = ProcessTesseract('${r.stdout}'.trim(), tessdata);
      }
    } catch (_) {
      _engine = null;
    }
    return _engine;
  }

  /// ملف اللغة العربية ينسخ من داخل البرنامج لمجلد البيانات (مرة وحدة).
  static Future<String> _tessdata() async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}tessdata');
    final f = File('${dir.path}${Platform.pathSeparator}ara.traineddata');
    if (!await f.exists()) {
      await dir.create(recursive: true);
      final data = await rootBundle.load('assets/tessdata/ara.traineddata');
      await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    return dir.path;
  }

  DigitReader get digits => digitsOf(store);
}

/// الهاتف: المكتبة المدمجة (tesseract4android) عبر قناة.
class ChannelTesseract implements OcrEngine {
  ChannelTesseract(this.tessdata);
  final String tessdata;
  static const _ch = MethodChannel('nexa/ocr');

  @override
  Future<OcrResult> recognize(Uint8List png, {int psm = 7, bool words = false}) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}ocr_${DateTime.now().microsecondsSinceEpoch}.png');
    await f.writeAsBytes(png);
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('recognize', {
        'path': f.path,
        // المكتبة تريد المجلد الأب لـ tessdata
        'dataPath': Directory(tessdata).parent.path,
        'lang': 'ara',
        'psm': psm,
        'words': words,
      });
      final ws = <OcrWord>[
        for (final w in (r?['words'] as List? ?? const []))
          if (w is Map)
            OcrWord('${w['t']}', (w['l'] as num).toInt(), (w['tp'] as num).toInt(), (w['r'] as num).toInt(), (w['b'] as num).toInt(),
                ((w['c'] ?? 0) as num).toDouble()),
      ];
      return OcrResult('${r?['text'] ?? ''}', ((r?['conf'] ?? 0) as num).toDouble(), ws);
    } finally {
      if (await f.exists()) await f.delete();
    }
  }
}

/// صفحات وثيقة من ملفات (صور أو PDF): كل صفحة PDF تصير صورة، والصور مثل ما هي.
Future<List<File>> pagesFromFiles(List<String> paths) async {
  final tmp = await getTemporaryDirectory();
  final out = <File>[];
  for (final p in paths) {
    if (p.toLowerCase().endsWith('.pdf')) {
      final pngs = await pdfToPngs(p, dpi: 200);
      for (var i = 0; i < pngs.length; i++) {
        final f = File('${tmp.path}${Platform.pathSeparator}pdf_${DateTime.now().microsecondsSinceEpoch}_$i.png');
        await f.writeAsBytes(pngs[i]);
        out.add(f);
      }
    } else {
      out.add(await _uprightJpeg(File(p), tmp));
    }
  }
  return out;
}

/// صورة كاميرا مخزّنة مقلوبة ويه علامة اتجاه (EXIF): تنحفظ معدّلة، حتى العرض والقراءة
/// ومواضع المربعات تكون على نفس الصورة بالضبط.
Future<File> _uprightJpeg(File f, Directory tmp) async {
  final low = f.path.toLowerCase();
  if (!low.endsWith('.jpg') && !low.endsWith('.jpeg')) return f;
  try {
    final bytes = await f.readAsBytes();
    final exif = img.decodeJpgExif(bytes);
    final o = exif?.imageIfd.orientation ?? 1;
    if (o == 1) return f;
    final im = img.decodeJpg(bytes);
    if (im == null) return f;
    final out = File('${tmp.path}${Platform.pathSeparator}upright_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await out.writeAsBytes(img.encodeJpg(img.bakeOrientation(im), quality: 92));
    return out;
  } catch (_) {
    return f;
  }
}

/// صورة الصفحة الأولى للقراءة.
Future<img.Image?> loadPage(ArchiveStore s, ArchiveDoc d) async {
  if (d.pages.isEmpty) return null;
  final f = File('${s.root.path}${Platform.pathSeparator}${d.pages.first}');
  if (!await f.exists()) return null;
  final im = img.decodeImage(await f.readAsBytes());
  return im == null ? null : img.bakeOrientation(im);
}


/// صورة أصغر للإرسال (أسرع على النت): أطول ضلع 2000 بكسل، JPEG. صورة ما تنفك = تنبعث مثل ما هي.
Uint8List shrinkForAi(Uint8List bytes) {
  final im = img.decodeImage(bytes);
  if (im == null) return bytes;
  var o = img.bakeOrientation(im);
  final long = o.width > o.height ? o.width : o.height;
  if (long > 2000) {
    o = o.width >= o.height ? img.copyResize(o, width: 2000, interpolation: img.Interpolation.average) : img.copyResize(o, height: 2000, interpolation: img.Interpolation.average);
  }
  return Uint8List.fromList(img.encodeJpg(o, quality: 88));
}
