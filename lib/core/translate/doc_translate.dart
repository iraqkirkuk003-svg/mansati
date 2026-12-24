import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../ai/groq_client.dart';
import '../ole/xls_writer.dart';
import '../ooxml/package.dart';
import '../ooxml/spreadsheet.dart';

/// ترجمة الملفات بنفسها (عربي ↔ إنجليزي) مع الحفاظ على تنسيقها:
/// وورد، إكسل (xlsx و xls)، بوربوينت، CSV ونص. (الـ PDF بملف pdf_translate.dart)

/// يترجم قائمة أسطر ويرجع نفس العدد بنفس الترتيب.
typedef LineTranslator = Future<List<String>> Function(List<String> lines);

/// يقرر الاتجاه: إذا أغلب الحروف عربية نترجم للإنجليزي، وإلا للعربي.
bool guessToArabic(Iterable<String> samples) {
  var ar = 0, en = 0;
  for (final s in samples) {
    for (final c in s.runes) {
      if (c >= 0x0600 && c <= 0x06FF) {
        ar++;
      } else if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        en++;
      }
      if (ar + en > 4000) break;
    }
  }
  return en > ar;
}

/// النص يستاهل ترجمة؟ (بيه حروف، مو بس أرقام ورموز)
bool needsTranslation(String s) {
  for (final c in s.runes) {
    if ((c >= 0x0600 && c <= 0x06FF) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) return true;
  }
  return false;
}

/// مترجم بالذكاء الاصطناعي: يرسل الأسطر دفعات (JSON) ويرجعها بنفس الترتيب،
/// والنص المكرر يترجم مرة وحدة.
LineTranslator groqTranslator(GroqClient ai, {required bool toArabic, void Function(int done, int total)? onProgress}) {
  final cache = <String, String>{};
  return (lines) async {
    final todo = <String>[
      for (final l in {...lines})
        if (needsTranslation(l) && !cache.containsKey(l)) l,
    ];
    var done = 0;
    var i = 0;
    // النسبة تبين من البداية (0 من الكل) وتتحدث بعد كل دفعة
    onProgress?.call(0, todo.length);
    while (i < todo.length) {
      // دفعة: لحد 25 سطر أو 2500 حرف (دفعات أصغر = النسبة تتحرك أكثر، وإذا انقطع النت تنعاد دفعة صغيرة بس)
      final batch = <String>[];
      var chars = 0;
      while (i < todo.length && batch.length < 25 && (batch.isEmpty || chars + todo[i].length < 2500)) {
        batch.add(todo[i]);
        chars += todo[i].length;
        i++;
      }
      // حقول القوالب {{الاسم}} والروابط تبقى مثل ما هي: نبدلها برموز قبل الترجمة ونرجعها
      final masks = [for (final b in batch) maskPlaceholders(b)];
      final out = await _translateBatch(ai, [for (final m in masks) m.$1], toArabic);
      for (var k = 0; k < batch.length; k++) {
        var t = out[k];
        // الترجمة ضيّعت رمز حقل ({{الاسم}} أو رابط): نعيدها لوحدها، وإذا بعد ناقص نخلي السطر الأصلي
        // (حقل قالب ناقص يخرب التعبئة، فالأصل أسلم من ترجمة ناقصة)
        if (!_hasAllMarks(t, masks[k].$2.length)) {
          t = (await _translateBatch(ai, [masks[k].$1], toArabic)).single;
          if (!_hasAllMarks(t, masks[k].$2.length)) t = masks[k].$1;
        }
        // للعربي: الأرقام هندية مثل الوورد (١، ٣)، بس الي لاصقة بكلمة إنجليزية (COVID-19، 3D) والروابط تبقى
        if (toArabic) t = arabicIndicDigits(t.replaceAllMapped(RegExp(r'\[\[\s*(\d+)\s*\]\]'), (m) => '[[${m[1]}]]'));
        cache[batch[k]] = unmaskPlaceholders(t, masks[k].$2);
      }
      done += batch.length;
      onProgress?.call(done, todo.length);
    }
    return [for (final l in lines) cache[l] ?? l];
  };
}

final _placeholder = RegExp(r'\{\{[^{}]*\}\}|\{[A-Za-z_][A-Za-z0-9_]*\}|https?://\S+|[\w.+-]+@[\w-]+\.[\w.]+');

/// يبدل حقول القوالب ({{الاسم}})، والروابط والإيميلات، برموز [[0]] [[1]]...
(String, List<String>) maskPlaceholders(String s) {
  final kept = <String>[];
  final t = s.replaceAllMapped(_placeholder, (m) {
    kept.add(m[0]!);
    return '[[${kept.length - 1}]]';
  });
  return (t, kept);
}

bool _hasAllMarks(String s, int n) {
  for (var i = 0; i < n; i++) {
    if (!RegExp('\\[\\[\\s*$i\\s*\\]\\]').hasMatch(s)) return false;
  }
  return true;
}

String unmaskPlaceholders(String s, List<String> kept) =>
    s.replaceAllMapped(RegExp(r'\[\[\s*(\d+)\s*\]\]'), (m) {
      final i = int.parse(m[1]!);
      return i < kept.length ? kept[i] : m[0]!;
    });

/// أرقام إنجليزية ← عربية (٠-٩)، إلا الرقم الملاصق لحرف لاتيني (COVID-19، 3D، A4) أو رموز [[n]] المحمية.
String arabicIndicDigits(String s) => s.replaceAllMapped(RegExp(r'[A-Za-z0-9\-_./:\[\]]+'), (m) {
      final w = m[0]!;
      // كلمة بيها حرف إنجليزي (COVID-19، 3D، A4) أو رمز محمي [[0]]: تبقى مثل ما هي
      if (RegExp(r'[A-Za-z\[\]]').hasMatch(w)) return w;
      return w.replaceAllMapped(RegExp(r'\d'), (d) => String.fromCharCode(0x0660 + d[0]!.codeUnitAt(0) - 0x30));
    });

/// تعليمات الترجمة. الكلمات العادية المكتوبة بحروف كبيرة (DATA، READ، PRACTICE على رسمة) تترجم؛
/// بس الاختصارات الحقيقية (AI، PDF، USB) والأسماء والأرقام تبقى (ملف تجربة عباس 24 ديسمبر 2026:
/// DATA و IDEAS و READ و PRACTICE بقت إنجليزي بالترجمة لأنها انحسبت اختصارات).
String translatePrompt(List<String> batch, bool toArabic) {
  final target = toArabic ? 'العربية الفصحى' : 'English';
  return 'Translate every item of this JSON array into $target. '
      'Keep the same number of items and the same order. Keep numbers, dates, codes, '
      'true acronyms (letters pronounced separately, e.g. AI, PDF, USB, NATO) and proper names as they are '
      '(transliterate names only if needed). Ordinary words written in capital letters, such as labels on a '
      'diagram (e.g. DATA, IDEAS, READ, PRACTICE, NOTE), are NOT acronyms: translate them. '
      'Do not add notes. Answer with JSON: {"t": [ ...translated items... ]}\n\n'
      '${jsonEncode(batch)}';
}

/// انقطاع النت بنص الترجمة (تبديل الشبكة، أو الهاتف بالخلفية): ننتظر ونكمل من نفس الدفعة
/// بدل ما تنلغي الترجمة كلها. المجموع لحد دقيقتين تقريباً.
const translateNetWaits = [10, 20, 30, 45];
Duration Function(int) translateNetWait = (i) => Duration(seconds: translateNetWaits[i]);

bool _netError(Object e) {
  if (e is TimeoutException) return true;
  final m = '$e';
  return m.contains('اتصال') || m.contains('انتهى الوقت') || m.contains('لا يستجيب') ||
      m.contains('SocketException') || m.contains('Connection') || m.contains('ClientException');
}

/// يعيد [job] إذا النت انقطع أو الخدمة ما ردّت (ينتظر بينهن)، وأي غلط ثاني يطلع مباشرة.
Future<T> withNetRetry<T>(Future<T> Function() job) async {
  for (var net = 0;; net++) {
    try {
      return await job();
    } catch (e) {
      if (!_netError(e) || net >= translateNetWaits.length) rethrow;
      await Future<void>.delayed(translateNetWait(net));
    }
  }
}

Future<List<String>> _translateBatch(GroqClient ai, List<String> batch, bool toArabic) =>
    withNetRetry(() => _translateBatchOnce(ai, batch, toArabic));

Future<List<String>> _translateBatchOnce(GroqClient ai, List<String> batch, bool toArabic) async {
  final prompt = translatePrompt(batch, toArabic);
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      final j = await ai.askJson(prompt, system: 'You are a precise professional translator (Arabic <-> English).');
      final list = (j['t'] as List?)?.map((e) => '$e').toList();
      if (list != null && list.length == batch.length) return list;
      // العدد ما تطابق: نترجم وحدة وحدة
      if (batch.length > 1) {
        return [for (final b in batch) (await _translateBatch(ai, [b], toArabic)).single];
      }
    } on GroqException catch (e) {
      if (e.status == 429 && attempt < 2) {
        await Future<void>.delayed(Duration(seconds: 8 * (attempt + 1)));
        continue;
      }
      rethrow;
    } catch (_) {
      if (attempt == 2) rethrow;
    }
  }
  return batch;
}

// ======================= وورد =======================
const _wordParts = ['word/document.xml', 'word/footnotes.xml', 'word/endnotes.xml'];

/// يترجم ملف وورد بمكانه: كل فقرة تترجم كاملة وتنكتب بأول قطعة نص بيها (بنفس خطها)،
/// والصور والجداول والتنسيق يبقون. الاتجاه يتقلب حسب لغة الترجمة.
Future<Uint8List> translateDocx(Uint8List bytes, LineTranslator tr, {required bool toArabic}) async {
  final archive = ZipDecoder().decodeBytes(bytes);
  final pkg = OoxmlPackage(bytes);
  final names = [
    ..._wordParts.where(pkg.has),
    for (final f in archive.files)
      if (RegExp(r'^word/(header|footer)\d*\.xml$').hasMatch(f.name)) f.name,
  ];
  final docs = {for (final n in names) n: pkg.xml(n)!};
  final paras = <(XmlElement, List<XmlElement>)>[];
  for (final d in docs.values) {
    for (final p in descendantsNamed(d, 'p')) {
      // نصوص الفقرة نفسها (مو فقرات مربعات النص الي جوه رسمة: هذني يجون لحالهم)
      final ts = [
        for (final t in descendantsNamed(p, 't'))
          if (_nearestPara(t) == p) t,
      ];
      if (ts.isEmpty) continue;
      paras.add((p, ts));
    }
  }
  final texts = [for (final (_, ts) in paras) ts.map((t) => t.innerText).join()];
  final out = await tr(texts);
  for (var i = 0; i < paras.length; i++) {
    final (p, ts) = paras[i];
    if (!needsTranslation(texts[i])) continue;
    ts.first.innerText = out[i];
    ts.first.setAttribute('xml:space', 'preserve');
    for (final t in ts.skip(1)) {
      t.innerText = '';
    }
    _setParaDirection(p, toArabic);
    for (final r in descendantsNamed(p, 'r')) {
      _setRunRtl(r, toArabic);
    }
  }
  for (final d in docs.values) {
    for (final tbl in descendantsNamed(d, 'tbl')) {
      _setTableRtl(tbl, toArabic);
    }
  }
  return _rezip(archive, {
    for (final e in docs.entries) e.key: Uint8List.fromList(utf8.encode(e.value.toXmlString())),
  });
}

XmlElement? _nearestPara(XmlElement e) {
  XmlNode? n = e.parent;
  while (n != null) {
    if (n is XmlElement && n.name.local == 'p') return n;
    n = n.parent;
  }
  return null;
}

XmlElement _child(XmlElement parent, String local, {bool first = false}) {
  final have = childNamed(parent, local);
  if (have != null) return have;
  final e = XmlElement(XmlName(parent.name.prefix == null ? local : '${parent.name.prefix}:$local'));
  if (first) {
    parent.children.insert(0, e);
  } else {
    parent.children.add(e);
  }
  return e;
}

void _setParaDirection(XmlElement p, bool rtl) {
  final pPr = _child(p, 'pPr', first: true);
  pPr.children.removeWhere((n) => n is XmlElement && n.name.local == 'bidi');
  if (rtl) {
    final b = XmlElement(XmlName(p.name.prefix == null ? 'bidi' : '${p.name.prefix}:bidi'));
    // bidi يجي بعد العناصر الأولى (pStyle, keepNext...) — بالترتيب القياسي قبل spacing
    final order = ['pStyle', 'keepNext', 'keepLines', 'pageBreakBefore', 'framePr', 'widowControl', 'numPr',
      'suppressLineNumbers', 'pBdr', 'shd', 'tabs', 'suppressAutoHyphens', 'kinsoku', 'wordWrap',
      'overflowPunct', 'topLinePunct', 'autoSpaceDE', 'autoSpaceDN'];
    var at = 0;
    for (var i = 0; i < pPr.children.length; i++) {
      final n = pPr.children[i];
      if (n is XmlElement && order.contains(n.name.local)) at = i + 1;
    }
    pPr.children.insert(at, b);
  }
  // المحاذاة: البداية تصير الجهة الثانية (الوسط والضبط يبقون)
  final jc = childNamed(pPr, 'jc');
  if (jc != null) {
    final v = attr(jc, 'val');
    if (v == 'left' || v == 'right' || v == 'start' || v == 'end') pPr.children.remove(jc);
  }
}

void _setRunRtl(XmlElement r, bool rtl) {
  if (descendantsNamed(r, 't').isEmpty) return;
  final rPr = _child(r, 'rPr', first: true);
  rPr.children.removeWhere((n) => n is XmlElement && n.name.local == 'rtl');
  if (rtl) {
    rPr.children.add(XmlElement(XmlName(r.name.prefix == null ? 'rtl' : '${r.name.prefix}:rtl')));
  }
}

void _setTableRtl(XmlElement tbl, bool rtl) {
  final tblPr = _child(tbl, 'tblPr', first: true);
  tblPr.children.removeWhere((n) => n is XmlElement && n.name.local == 'bidiVisual');
  if (rtl) {
    final e = XmlElement(XmlName(tbl.name.prefix == null ? 'bidiVisual' : '${tbl.name.prefix}:bidiVisual'));
    // bidiVisual ثاني عنصر بعد tblStyle و tblpPr و tblOverlap
    var at = 0;
    for (var i = 0; i < tblPr.children.length; i++) {
      final n = tblPr.children[i];
      if (n is XmlElement && const ['tblStyle', 'tblpPr', 'tblOverlap'].contains(n.name.local)) at = i + 1;
    }
    tblPr.children.insert(at, e);
  }
}

// ======================= إكسل xlsx =======================
Future<Uint8List> translateXlsx(Uint8List bytes, LineTranslator tr, {required bool toArabic}) async {
  final archive = ZipDecoder().decodeBytes(bytes);
  final pkg = OoxmlPackage(bytes);
  final replaced = <String, Uint8List>{};
  final sst = pkg.xml('xl/sharedStrings.xml');
  final sheetNames = [
    for (final f in archive.files)
      if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(f.name)) f.name,
  ];
  final sheets = {for (final n in sheetNames) n: pkg.xml(n)!};
  final items = <XmlElement>[];
  if (sst != null) items.addAll(childrenNamed(sst.rootElement, 'si'));
  for (final s in sheets.values) {
    for (final c in descendantsNamed(s, 'c')) {
      if (attr(c, 't') == 'inlineStr') {
        final isEl = childNamed(c, 'is');
        if (isEl != null) items.add(isEl);
      }
    }
  }
  final texts = [for (final e in items) descendantsNamed(e, 't').map((t) => t.innerText).join()];
  final out = await tr(texts);
  for (var i = 0; i < items.length; i++) {
    if (!needsTranslation(texts[i])) continue;
    final e = items[i];
    final ts = descendantsNamed(e, 't').toList();
    // نص منسق (أجزاء بخطوط مختلفة): نكتب الترجمة بأول جزء ونفرغ الباقي
    ts.first.innerText = out[i];
    ts.first.setAttribute('xml:space', 'preserve');
    for (final t in ts.skip(1)) {
      t.innerText = '';
    }
  }
  if (sst != null) replaced['xl/sharedStrings.xml'] = Uint8List.fromList(utf8.encode(sst.toXmlString()));
  for (final e in sheets.entries) {
    for (final v in descendantsNamed(e.value, 'sheetView')) {
      v.removeAttribute('rightToLeft');
      if (toArabic) v.setAttribute('rightToLeft', '1');
    }
    replaced[e.key] = Uint8List.fromList(utf8.encode(e.value.toXmlString()));
  }
  return _rezip(archive, replaced);
}

// ======================= إكسل قديم xls =======================
Future<Uint8List> translateXls(Uint8List bytes, LineTranslator tr, {required bool toArabic}) async {
  final wb = parseSpreadsheet(bytes);
  final cells = <(int, int, int)>[];
  final texts = <String>[];
  for (var s = 0; s < wb.sheets.length; s++) {
    final rows = wb.sheets[s].rows;
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < rows[r].length; c++) {
        final v = rows[r][c];
        if (needsTranslation(v)) {
          cells.add((s, r, c));
          texts.add(v);
        }
      }
    }
  }
  final out = await tr(texts);
  return editXlsInPlace(
    bytes,
    [
      for (var i = 0; i < cells.length; i++)
        XlsCellEdit(sheet: cells[i].$1, row: cells[i].$2, col: cells[i].$3, value: out[i]),
    ],
    highlight: false,
    rightToLeft: toArabic,
  );
}

// ======================= بوربوينت =======================
Future<Uint8List> translatePptx(Uint8List bytes, LineTranslator tr, {required bool toArabic}) async {
  final archive = ZipDecoder().decodeBytes(bytes);
  final pkg = OoxmlPackage(bytes);
  final names = [
    for (final f in archive.files)
      if (RegExp(r'^ppt/(slides/slide|notesSlides/notesSlide)\d+\.xml$').hasMatch(f.name)) f.name,
  ];
  final docs = {for (final n in names) n: pkg.xml(n)!};
  final paras = <(XmlElement, List<XmlElement>)>[];
  for (final d in docs.values) {
    for (final p in descendantsNamed(d, 'p')) {
      final ts = descendantsNamed(p, 't').toList();
      if (ts.isNotEmpty) paras.add((p, ts));
    }
  }
  final texts = [for (final (_, ts) in paras) ts.map((t) => t.innerText).join()];
  final out = await tr(texts);
  for (var i = 0; i < paras.length; i++) {
    if (!needsTranslation(texts[i])) continue;
    final (p, ts) = paras[i];
    ts.first.innerText = out[i];
    for (final t in ts.skip(1)) {
      t.innerText = '';
    }
    final pPr = _child(p, 'pPr', first: true);
    pPr.setAttribute('rtl', toArabic ? '1' : '0');
    final al = pPr.getAttribute('algn');
    if (al == null || al == 'l' || al == 'r') pPr.setAttribute('algn', toArabic ? 'r' : 'l');
    for (final r in descendantsNamed(p, 'r')) {
      final rPr = childNamed(r, 'rPr');
      if (rPr != null) rPr.setAttribute('lang', toArabic ? 'ar-IQ' : 'en-US');
    }
  }
  return _rezip(archive, {
    for (final e in docs.entries) e.key: Uint8List.fromList(utf8.encode(e.value.toXmlString())),
  });
}

// ======================= نص و CSV =======================
Future<String> translatePlain(String text, LineTranslator tr) async {
  final lines = text.split('\n');
  final out = await tr([for (final l in lines) l.trimRight()]);
  return out.join('\n');
}

Uint8List _rezip(Archive src, Map<String, Uint8List> replaced) {
  final out = Archive();
  for (final f in src.files) {
    if (!f.isFile) continue;
    out.add(ArchiveFile.bytes(f.name, replaced[f.name] ?? f.readBytes() ?? Uint8List(0)));
  }
  return ZipEncoder().encodeBytes(out);
}
