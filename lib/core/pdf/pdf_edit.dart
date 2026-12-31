import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfium_dart/pdfium_dart.dart' as pb;
import 'package:pdfrx/pdfrx.dart';

import '../convert/pdf_builder.dart' show PdfFonts;
import 'arabic_forms.dart';
import 'pdf_geometry.dart';

export 'pdf_geometry.dart';

/// سطر/خلية نص موجودة بالصفحة وتنعدل كوحدة وحدة.
class PdfTextBlock {
  PdfTextBlock({
    required this.page,
    required this.rect,
    required this.text,
    required this.fontSize,
    required this.color,
    required this.rtl,
    required this.objects,
    this.removable = true,
    DRect? rect0,
    this.frame = 0,
  }) : rect0 = rect0 ?? rect;

  /// رقم الصفحة يبدأ من 0.
  final int page;

  /// مكانه بإحداثيات العرض.
  final DRect rect;

  /// مكانه بإطار تكون بيه كتابته أفقية ([frame])، للكتابة البديلة بنفس الاتجاه.
  final DRect rect0;

  /// اتجاه سطره (0..3 ربع دورة) بالنسبة للصفحة.
  final int frame;
  final String text;
  final double fontSize;

  /// ARGB
  final int color;
  final bool rtl;

  /// أرقام كائنات النص بالصفحة الي ينرسم منها (تنحذف كلها لما يتعدل).
  final List<int> objects;

  /// false = النص جوه مجموعة بيها رسوم ثانية (خلفية، خطوط)، فحذفها يمسح غيره:
  /// هنا القديم يتغطى بالأبيض بدل ما ينحذف.
  final bool removable;
}

/// تعديل على ملف PDF.
sealed class PdfEdit {
  const PdfEdit(this.page);
  final int page;
}

/// تغيير نص موجود: الكلام القديم ينحذف فعلاً (مو بس يتغطى) وينكتب الجديد بمكانه.
class ReplaceTextEdit extends PdfEdit {
  ReplaceTextEdit(this.block, this.text, {double? fontSize, int? color})
      : fontSize = fontSize ?? block.fontSize,
        color = color ?? block.color,
        super(block.page);
  final PdfTextBlock block;
  final String text;
  final double fontSize;
  final int color;
}

/// نص جديد: [at] = الزاوية العليا (يسار للإنجليزي، يمين للعربي) بإحداثيات العرض.
class AddTextEdit extends PdfEdit {
  const AddTextEdit(super.page, this.x, this.y, this.text, {this.fontSize = 14, this.color = 0xFF000000});
  final double x, y;
  final String text;
  final double fontSize;
  final int color;
}

/// صورة جديدة بمستطيل (إحداثيات العرض).
class AddImageEdit extends PdfEdit {
  const AddImageEdit(super.page, this.rect, this.bytes);
  final DRect rect;
  final Uint8List bytes;
}

/// مسح منطقة: كل شي بالكامل داخلها ينحذف من الملف، والي جزء منه داخلها يتغطى بالأبيض.
class EraseEdit extends PdfEdit {
  const EraseEdit(super.page, this.rect);
  final DRect rect;
}

/// نتيجة الحفظ: الملف الجديد + كم كائن انحذف فعلاً وكم منطقة تغطت.
class PdfEditResult {
  PdfEditResult(this.bytes, this.removedObjects, this.coveredAreas);
  final Uint8List bytes;
  final int removedObjects;
  final int coveredAreas;
}

const _coverMark = 'NexaCover';

bool _hasMark(pb.PDFium p, pb.FPDF_PAGEOBJECT o, String name) {
  final n = p.FPDFPageObj_CountMarks(o);
  if (n <= 0) return false;
  final buf = calloc<ffi.Uint16>(64);
  final len = calloc<ffi.UnsignedLong>();
  try {
    for (var i = 0; i < n; i++) {
      final m = p.FPDFPageObj_GetMark(o, i);
      if (m == ffi.nullptr) continue;
      if (p.FPDFPageObjMark_GetName(m, buf.cast(), 128, len) == 0) continue;
      final chars = (len.value ~/ 2) - 1;
      if (chars <= 0) continue;
      if (String.fromCharCodes(buf.asTypedList(chars)) == name) return true;
    }
    return false;
  } finally {
    calloc.free(buf);
    calloc.free(len);
  }
}

pb.PDFium? _pdfium;
pb.PDFium get _p => _pdfium ??= pb.getPdfium(modulePath: Pdfrx.pdfiumModulePath);

PageGeom _geom(pb.PDFium p, pb.FPDF_PAGE page) {
  final r = calloc<pb.FS_RECTF>();
  try {
    if (p.FPDF_GetPageBoundingBox(page, r) == 0) {
      return PageGeom(left: 0, bottom: 0, width: p.FPDF_GetPageWidthF(page), height: p.FPDF_GetPageHeightF(page));
    }
    final l = math.min(r.ref.left, r.ref.right), rr = math.max(r.ref.left, r.ref.right);
    final b = math.min(r.ref.top, r.ref.bottom), t = math.max(r.ref.top, r.ref.bottom);
    return PageGeom(left: l, bottom: b, width: rr - l, height: t - b, rotation: p.FPDFPage_GetRotation(page) & 3);
  } finally {
    calloc.free(r);
  }
}

DRect? _objRect(pb.PDFium p, pb.FPDF_PAGEOBJECT o, PageGeom g) {
  final l = calloc<ffi.Float>(), b = calloc<ffi.Float>(), r = calloc<ffi.Float>(), t = calloc<ffi.Float>();
  try {
    if (p.FPDFPageObj_GetBounds(o, l, b, r, t) == 0) return null;
    return g.rectToDisplay(l.value, b.value, r.value, t.value);
  } finally {
    calloc.free(l);
    calloc.free(b);
    calloc.free(r);
    calloc.free(t);
  }
}

int _fillColor(pb.PDFium p, pb.FPDF_PAGEOBJECT o) {
  final r = calloc<ffi.UnsignedInt>(), g = calloc<ffi.UnsignedInt>(), b = calloc<ffi.UnsignedInt>(), a = calloc<ffi.UnsignedInt>();
  try {
    if (p.FPDFPageObj_GetFillColor(o, r, g, b, a) == 0) return 0xFF000000;
    return 0xFF000000 | (r.value & 255) << 16 | (g.value & 255) << 8 | (b.value & 255);
  } finally {
    calloc.free(r);
    calloc.free(g);
    calloc.free(b);
    calloc.free(a);
  }
}

bool _isArabic(int c) =>
    (c >= 0x0600 && c <= 0x06FF) || (c >= 0x0750 && c <= 0x077F) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF);
bool _isLtrStrong(int c) =>
    (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x660 && c <= 0x669) || (c >= 0xC0 && c <= 0x24F);

bool _isLam(int c) => c == 0x644 || (c >= 0xFEDD && c <= 0xFEE0);
bool _isAlef(int c) =>
    c == 0x627 || c == 0x623 || c == 0x625 || c == 0x622 || (c >= 0xFE81 && c <= 0xFE84) || (c >= 0xFE87 && c <= 0xFE88) || (c >= 0xFE8D && c <= 0xFE8E);

/// الحركات (ضمة، فتحة، شدة...) تنرسم فوك/تحت حرفها وما إلها مكان منفصل.
bool _isMark(int c) => (c >= 0x064B && c <= 0x065F) || c == 0x0670 || (c >= 0xFE70 && c <= 0xFE7F && c != 0xFE73);

/// الحركات والمسافات تتبع السطر الي حواليها وما تكوّن سطر لحالها.
bool _follower(int c) => _isMark(c) || c == 0x20 || c == 0xA0;

class _Ch {
  _Ch(this.code, this.rect, this.obj, this.size, this.raw, this.loose, this.frame);

  /// إطار اتجاه الكتابة (0..3 ربع دورة).
  final int frame;
  final int code;

  /// حدود الحبر (شكل الحرف نفسه).
  final DRect rect;

  /// حدود الحرف الكاملة (عرض التقدّم وارتفاع الخط): الحروف المتلاصقة تتلامس،
  /// فالفراغ بيناتها يعني مسافة حقيقية (الألف الرفيعة ما تسوي فراغ وهمي).
  final DRect loose;
  final int obj;
  final double size;

  /// عنوان كائن النص نفسه (حتى لو جوه مجموعة)، للون.
  final int raw;

  /// حروف ثانية بنفس الشكل المرسوم (الشكل "ﻻ" = ل + ا).
  final extra = <int>[];
}

/// يرتب حروف سطر واحد (مرسومة بأي ترتيب) لنص منطقي يُقرأ ويتعدل.
/// [chars] مرتبة من اليسار لليمين حسب مكانها.
/// [extras]: حروف إضافية لنفس الشكل المرسوم (مثل "لا" شكل واحد = حرفين) حسب رقم الحرف.
String lineText(List<({int code, double left, double right, double size})> chars, bool rtl,
    [Map<int, List<int>> extras = const {}]) {
  if (chars.isEmpty) return '';
  // الحركة تنلصق بالحرف الي تحتها (نفس مكانه الأفقي) وتنكتب بعده
  final order = [for (var i = 0; i < chars.length; i++) if (!_isMark(chars[i].code)) i]
    ..sort((a, b) {
      final d = (chars[a].left + chars[a].right).compareTo(chars[b].left + chars[b].right);
      return d != 0 ? d : a.compareTo(b);
    });
  final bases = [for (final i in order) chars[i]];
  final marks = <int, List<int>>{};
  for (final m in chars.where((c) => _isMark(c.code))) {
    if (bases.isEmpty) break;
    final mc = (m.left + m.right) / 2;
    var bi = 0;
    var bd = double.infinity;
    for (var i = 0; i < bases.length; i++) {
      final b = bases[i];
      if (b.code == 0x20 || b.code == 0xA0) continue;
      final d = mc < b.left ? b.left - mc : (mc > b.right ? mc - b.right : 0.0);
      if (d < bd) {
        bd = d;
        bi = i;
      }
    }
    (marks[bi] ??= []).add(m.code);
  }
  // كل وحدة = حرف + حركاته. الكلمات حسب المسافة المكتوبة أو الفراغ المرسوم
  final hasSpaces = bases.any((c) => c.code == 0x20 || c.code == 0xA0);
  final words = <List<List<int>>>[[]];
  for (var i = 0; i < bases.length; i++) {
    final c = bases[i];
    if (c.code == 0x20 || c.code == 0xA0) {
      if (words.last.isNotEmpty) words.add([]);
      continue;
    }
    if (i > 0 && words.last.isNotEmpty) {
      final gap = c.left - bases[i - 1].right;
      final em = math.max(c.size, bases[i - 1].size);
      // إذا الملف بيه مسافات مكتوبة نعتمدها، والفراغ لوحده لازم يكون كبير حتى ينحسب مسافة
      // (بعد الألف وأخواتها فراغ طبيعي داخل الكلمة العربية يقارب خُمس الحجم)
      final arabic = c.code >= 0x600 && bases[i - 1].code >= 0x600;
      if (gap > em * (hasSpaces ? 0.8 : (arabic ? 0.25 : 0.18))) words.add([]);
    }
    words.last.add([c.code, ...?extras[order[i]], ...?marks[i]]);
  }
  words.removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return '';
  // سطر مرئي من اليسار لليمين (المسافة وحدة لحالها)
  final visual = <List<int>>[];
  for (var i = 0; i < words.length; i++) {
    if (i > 0) visual.add(const [0x20]);
    visual.addAll(words[i]);
  }
  String flat(Iterable<List<int>> units) => String.fromCharCodes([for (final u in units) ...u]);
  if (!rtl) return flat(visual);
  // عربي: القراءة من اليمين لليسار، والأرقام والإنجليزي جوه السطر تبقى من اليسار لليمين
  final r = visual.reversed.toList();
  final logical = <List<int>>[];
  var i = 0;
  while (i < r.length) {
    if (!_isLtrStrong(r[i].first)) {
      logical.add(r[i]);
      i++;
      continue;
    }
    // نطاق إنجليزي/أرقام: من أول حرف لاتيني/رقم لآخر واحد قبل أول حرف عربي
    // (الرموز والمسافات بيناتهم جزء منه: 1,234 أو 6/1 أو English line)
    var j = i;
    for (var k = i + 1; k < r.length && !_isArabic(r[k].first); k++) {
      if (_isLtrStrong(r[k].first)) j = k;
    }
    logical.addAll(r.sublist(i, j + 1).reversed);
    i = j + 1;
  }
  return unshapeArabic(flat(logical));
}


/// كل استدعاءات PDFium المباشرة تشتغل بعامل pdfrx نفسه (مو بالواجهة):
/// PDFium يطلب الخطوط الناقصة من الملف عبر دوال مسجّلة بهذا العامل، ولما ينطلب منها
/// من مكان ثاني البرنامج ينهار (ملف «كتيب الخطاط» بخطوط غير مضمّنة). والعامل يمشي
/// الطلبات وحدة وحدة، فما يصير تداخل ويّا عرض الصفحات.
Future<R> _inWorker<M, R>(PdfDocument doc, FutureOr<R> Function(({int doc, M arg}) m) task, M arg) async {
  final h = await doc.useNativeDocumentHandle((h) => h);
  return PdfrxEntryFunctions.instance.compute(task, (doc: h, arg: arg));
}

/// يقرا كل النصوص القابلة للتعديل بصفحة.
Future<({PageGeom geom, List<PdfTextBlock> blocks})> loadTextBlocks(PdfDocument doc, int pageIndex) =>
    _inWorker(doc, _loadBlocksIn, pageIndex);

({PageGeom geom, List<PdfTextBlock> blocks}) _loadBlocksIn(({int doc, int arg}) m) {
    final h = m.doc, pageIndex = m.arg;
    final p = _p;
    final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(h), pageIndex);
    if (page == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${pageIndex + 1}');
    final tp = p.FPDFText_LoadPage(page);
    try {
      final g = _geom(p, page);
      // كل حرف ينحسب بإطار تكون بيه كتابته أفقية (حسب اتجاه سطره الحقيقي بالملف):
      // نص الملف الأصلي بصفحة مدوّرة، ونص مضاف بالعرض، كلهم ينقرون صح.
      // وبالآخر الحدود تتحول لمكانها بالعرض.
      final frames = [for (var q = 0; q < 4; q++) PageGeom(left: g.left, bottom: g.bottom, width: g.width, height: g.height, rotation: q)];
      DRect toShown(DRect r0, int q) {
        final (x1, y1) = frames[q].toPage(r0.left, r0.top);
        final (x2, y2) = frames[q].toPage(r0.right, r0.bottom);
        return g.rectToDisplay(math.min(x1, x2), math.min(y1, y2), math.max(x1, x2), math.max(y1, y2));
      }

      final objIndex = <int, int>{};
      // تغطيات نيكسا السابقة: النص الي جوّاها مخفي فعلاً، فما ينقرا
      final covers = <({int index, DRect rect})>[];
      final n = p.FPDFPage_CountObjects(page);
      // الكتابة جوه مجموعة (مثل الي يضيفها نيكسا) تنحسب على المجموعة كلها
      final locked = <int>{};
      void mapForm(pb.FPDF_PAGEOBJECT form, int top, int depth) {
        if (depth > 8) return;
        final k = p.FPDFFormObj_CountObjects(form);
        for (var j = 0; j < k; j++) {
          final child = p.FPDFFormObj_GetObject(form, j);
          objIndex[child.address] = top;
          final t = p.FPDFPageObj_GetType(child);
          if (t == pb.FPDF_PAGEOBJ_FORM) {
            mapForm(child, top, depth + 1);
          } else if (t != pb.FPDF_PAGEOBJ_TEXT) {
            locked.add(top);
          }
        }
      }

      for (var i = 0; i < n; i++) {
        final o = p.FPDFPage_GetObject(page, i);
        objIndex[o.address] = i;
        if (p.FPDFPageObj_GetType(o) == pb.FPDF_PAGEOBJ_FORM) mapForm(o, i, 0);
        if (_hasMark(p, o, _coverMark)) {
          final r = _objRect(p, o, g);
          if (r != null) covers.add((index: i, rect: r));
        }
      }
      final l = calloc<ffi.Double>(), r = calloc<ffi.Double>(), b = calloc<ffi.Double>(), t = calloc<ffi.Double>();
      final fr = calloc<pb.FS_RECTF>();
      final mx = calloc<pb.FS_MATRIX>();
      final allChars = <_Ch>[];
      try {
        final count = p.FPDFText_CountChars(tp);
        for (var i = 0; i < count; i++) {
          if (p.FPDFText_IsGenerated(tp, i) == 1) continue;
          final c = p.FPDFText_GetUnicode(tp, i);
          if (c < 0x20 || c == 0xFFFE || c == 0xFFFF) continue;
          if (p.FPDFText_GetCharBox(tp, i, l, r, b, t) == 0) continue;
          final o = p.FPDFText_GetTextObject(tp, i);
          final oi = objIndex[o.address];
          if (oi == null) continue;
          // اتجاه السطر الحقيقي: ربع دورة (0، 90، 180، 270)
          var q = 0;
          // الحجم الحقيقي = حجم الخط × تكبير المصفوفة (ملفات مثل «كتيب الخطاط» حجمها 1 والمصفوفة 11)
          var size = p.FPDFText_GetFontSize(tp, i);
          if (p.FPDFText_GetMatrix(tp, i, mx) != 0) {
            final ang = math.atan2(mx.ref.b, mx.ref.a);
            q = ((ang / (math.pi / 2)).round() % 4 + 4) % 4;
            final scale = math.sqrt((mx.ref.a * mx.ref.d - mx.ref.b * mx.ref.c).abs());
            if (scale > 0.01 && scale.isFinite) size *= scale;
          }
          final gq = frames[q];
          final rect = gq.rectToDisplay(l.value, b.value, r.value, t.value);
          if (rect.width <= 0 && rect.height <= 0) continue;
          if (covers.any((c) =>
              c.index > oi &&
              rect.cx >= c.rect.left && rect.cx <= c.rect.right &&
              rect.cy >= c.rect.top && rect.cy <= c.rect.bottom)) {
            continue;
          }
          final prev = allChars.isEmpty ? null : allChars.last;
          if (prev != null &&
              prev.raw == o.address &&
              prev.frame == q &&
              (prev.rect.left - rect.left).abs() < 0.01 &&
              (prev.rect.right - rect.right).abs() < 0.01 &&
              (prev.rect.top - rect.top).abs() < 0.01 &&
              (prev.rect.bottom - rect.bottom).abs() < 0.01) {
            // شكل واحد بحرفين. بشكل "لا" اللام دائماً أول (المحرك أحياناً يطلعهم بالعكس: إ ثم ل)
            if (prev.extra.isEmpty && _isAlef(prev.code) && _isLam(c)) {
              final swapped = _Ch(c, prev.rect, prev.obj, prev.size, prev.raw, prev.loose, q);
              swapped.extra.add(prev.code);
              allChars[allChars.length - 1] = swapped;
            } else {
              prev.extra.add(c);
            }
            continue;
          }
          final lr = p.FPDFText_GetLooseCharBox(tp, i, fr) != 0
              ? gq.rectToDisplay(fr.ref.left, math.min(fr.ref.top, fr.ref.bottom), fr.ref.right, math.max(fr.ref.top, fr.ref.bottom))
              : rect;
          final loose = lr.width > 0 && lr.height > 0 ? lr : rect;
          // شكل "لا/لأ/لإ" المدموج: بعض البرامج (ليبر أوفيس) تقسمه حرفين ويحط اللام يسار الألف،
          // وهذا مستحيل بالكتابة العربية (اللام قبل الألف = يمينها). فنرجعهم وحدة وحدة بالترتيب الصح.
          if (prev != null &&
              prev.raw == o.address &&
              prev.frame == q &&
              _isLam(prev.code) &&
              _isAlef(c) &&
              prev.extra.isEmpty &&
              prev.loose.cx < loose.cx) {
            final merged = _Ch(prev.code, prev.rect.union(rect), prev.obj, prev.size, prev.raw, prev.loose.union(loose), q);
            merged.extra.add(c);
            allChars[allChars.length - 1] = merged;
            continue;
          }
          allChars.add(_Ch(c, rect, oi, size, o.address, loose, q));
        }
      } finally {
        calloc.free(l);
        calloc.free(r);
        calloc.free(b);
        calloc.free(t);
        calloc.free(fr);
        calloc.free(mx);
      }

      final blocks = <PdfTextBlock>[];
      for (final q in [0, 1, 2, 3]) {
      final chars = [for (final c in allChars) if (c.frame == q) c];
      if (chars.isEmpty) continue;

      // سطور: الحرف ينضم للسطر إذا مركزه داخل حزمة السطر (الهمزة فوك الألف، الحركات،
      // والياء النازلة كلها تبقى بسطرها). الحزمة = ارتفاع الحروف الاعتيادية بالسطر.
      // الحروف أولاً (حتى تتكون السطور)، وبعدين الحركات تروح لأقرب سطر
      chars.sort((a, b) {
        final ma = _follower(a.code) ? 1 : 0, mb = _follower(b.code) ? 1 : 0;
        return ma != mb ? ma - mb : a.rect.cy.compareTo(b.rect.cy);
      });
      final lines = <({List<_Ch> chars, double top, double bottom})>[];
      final work = <List<_Ch>>[];
      final bands = <List<double>>[];
      for (final c in chars) {
        var best = -1;
        var bestD = double.infinity;
        for (var i = 0; i < bands.length; i++) {
          final t = bands[i][0], b = bands[i][1];
          final pad = (b - t) * (_follower(c.code) ? 0.9 : 0.25);
          if (c.rect.cy >= t - pad && c.rect.cy <= b + pad) {
            final d = (c.rect.cy - (t + b) / 2).abs();
            if (d < bestD) {
              bestD = d;
              best = i;
            }
          }
        }
        if (best < 0) {
          work.add([c]);
          final h = math.max(c.rect.height, c.size * 0.5);
          bands.add([c.rect.cy - h / 2, c.rect.cy + h / 2]);
        } else {
          work[best].add(c);
          if (!_follower(c.code)) {
            bands[best][0] = math.min(bands[best][0], c.rect.top);
            bands[best][1] = math.max(bands[best][1], c.rect.bottom);
          }
        }
      }
      for (var i = 0; i < work.length; i++) {
        lines.add((chars: work[i], top: bands[i][0], bottom: bands[i][1]));
      }
      // كل سطر يتقسم لمقاطع (خلايا) حسب الفراغ الكبير
      final runs = <List<_Ch>>[];
      for (final line in lines) {
        final ln = line.chars..sort((a, b) => a.loose.left.compareTo(b.loose.left));
        var cur = <_Ch>[ln.first];
        for (var i = 1; i < ln.length; i++) {
          final em = math.max(ln[i].size, ln[i - 1].size);
          if (ln[i].loose.left - ln[i - 1].loose.right > em * 1.2) {
            runs.add(cur);
            cur = [];
          }
          cur.add(ln[i]);
        }
        runs.add(cur);
      }
      // مقاطع تشترك بنفس كائن النص لازم تنعدل سوة (حذف الكائن يمسحها كلها)
      final parent = List<int>.generate(runs.length, (i) => i);
      int find(int x) => parent[x] == x ? x : parent[x] = find(parent[x]);
      final byObj = <int, int>{};
      for (var i = 0; i < runs.length; i++) {
        for (final c in runs[i]) {
          if (locked.contains(c.obj)) continue;
          final prev = byObj[c.obj];
          if (prev == null) {
            byObj[c.obj] = i;
          } else {
            parent[find(i)] = find(prev);
          }
        }
      }
      final groups = <int, List<int>>{};
      for (var i = 0; i < runs.length; i++) {
        (groups[find(i)] ??= []).add(i);
      }
      for (final idx in groups.values) {
        bool ink(_Ch c) => c.code != 0x20 && c.code != 0xA0;
        final parts = [for (final i in idx) if (runs[i].any(ink)) runs[i]]
          ..sort((a, b) => a.firstWhere(ink).rect.cy.compareTo(b.firstWhere(ink).rect.cy));
        if (parts.isEmpty) continue;
        final all = [for (final r in parts) ...r.where(ink)];
        final arabic = all.where((c) => _isArabic(c.code)).length;
        final latin = all.where((c) => _isLtrStrong(c.code) && !(c.code >= 0x30 && c.code <= 0x39)).length;
        final rtl = arabic >= latin && arabic > 0;
        final text = [
          for (final r in parts)
            lineText([for (final c in r) (code: c.code, left: c.loose.left, right: c.loose.right, size: c.size)], rtl,
                {for (var i = 0; i < r.length; i++) if (r[i].extra.isNotEmpty) i: r[i].extra}),
        ].join('\n');
        var rect = all.first.rect;
        for (final c in all.skip(1)) {
          rect = rect.union(c.rect);
        }
        final sizes = [for (final c in all) c.size]..sort();
        final objs = {for (final r in parts) for (final c in r) if (!locked.contains(c.obj)) c.obj}.toList()..sort();
        final removable = parts.every((r) => r.every((c) => !locked.contains(c.obj)));
        blocks.add(PdfTextBlock(
          page: pageIndex,
          rect: toShown(rect, q),
          rect0: rect,
          frame: q,
          text: text,
          fontSize: sizes[sizes.length ~/ 2],
          color: _fillColor(p, pb.FPDF_PAGEOBJECT.fromAddress(all.first.raw)),
          rtl: rtl,
          objects: removable ? objs : const [],
          removable: removable,
        ));
      }
      }
      blocks.sort((a, b) => a.rect.top != b.rect.top ? a.rect.top.compareTo(b.rect.top) : b.rect.right.compareTo(a.rect.right));
      return (geom: g, blocks: blocks);
    } finally {
      p.FPDFText_ClosePage(tp);
      p.FPDF_ClosePage(page);
    }
}

bool _rtlText(String s) => s.runes.any(_isArabic);

/// الإضافات الجديدة لصفحة، كل وحدة (نص، صورة، تغطية) بصفحة مستقلة بالطبقة
/// حتى تنضاف ككائن منفصل وتنعدل أو تنحذف بعدين لحالها.
/// ترجع الملف وعدد الوحدات.
Future<(Uint8List, List<List<double>>)> _overlay(PageGeom g, List<PdfEdit> edits, List<({DRect rect, int color})> covers, PdfFonts fonts) async {
  final doc = pw.Document();
  // الكتابة البديلة تنكتب باتجاه سطر النص الأصلي (إطار الكتلة)، حتى لو الصفحة مدوّرة
  final children = <(pw.Widget, PageGeom)>[
    for (final c in covers)
      (pw.Positioned(left: c.rect.left, top: c.rect.top, child: pw.Container(width: c.rect.width, height: c.rect.height, color: PdfColor.fromInt(c.color))), g),
  ];
  final w = g.displayWidth;
  pw.Widget text(String s, double size, int color) => pw.Text(
        s,
        style: pw.TextStyle(font: fonts.regular, fontSize: size, color: PdfColor.fromInt(color), lineSpacing: 0, wordSpacing: 1.7),
        textDirection: _rtlText(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        textAlign: _rtlText(s) ? pw.TextAlign.right : pw.TextAlign.left,
      );
  for (final e in edits) {
    switch (e) {
      case ReplaceTextEdit():
        final r = e.block.rect0;
        final gb = PageGeom(left: g.left, bottom: g.bottom, width: g.width, height: g.height, rotation: e.block.frame);
        final lines = '\n'.allMatches(e.text).length + 1;
        final lineH = e.fontSize * 1.75;
        final boxH = math.max(r.height, lineH * lines);
        final top = r.cy - boxH / 2;
        final rtl = _rtlText(e.text);
        final w0 = gb.displayWidth;
        // العربي يبدأ من نفس الحافة اليمنى للقديم، والإنجليزي من نفس الحافة اليسرى
        children.add((
          rtl
              ? pw.Positioned(
                  right: w0 - r.right,
                  top: top,
                  child: pw.Container(height: boxH, alignment: pw.Alignment.centerRight, child: text(e.text, e.fontSize, e.color)))
              : pw.Positioned(
                  left: r.left,
                  top: top,
                  child: pw.Container(height: boxH, alignment: pw.Alignment.centerLeft, child: text(e.text, e.fontSize, e.color))),
          gb
        ));
      case AddTextEdit():
        final rtl = _rtlText(e.text);
        children.add((
          rtl
              ? pw.Positioned(right: w - e.x, top: e.y, child: text(e.text, e.fontSize, e.color))
              : pw.Positioned(left: e.x, top: e.y, child: text(e.text, e.fontSize, e.color)),
          g
        ));
      case AddImageEdit():
        children.add((
          pw.Positioned(
            left: e.rect.left,
            top: e.rect.top,
            child: pw.SizedBox(
              width: e.rect.width,
              height: e.rect.height,
              child: pw.Image(pw.MemoryImage(e.bytes), fit: pw.BoxFit.fill),
            ),
          ),
          g
        ));
      case EraseEdit():
        break;
    }
  }
  for (final (child, pg) in children) {
    final pw0 = pg.displayWidth, ph0 = pg.displayHeight;
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(pw0, ph0, marginAll: 0),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.SizedBox(width: pw0, height: ph0, child: pw.Stack(overflow: pw.Overflow.visible, children: [child])),
    ));
  }
  return (await doc.save(), [for (final (_, pg) in children) pg.overlayMatrix()]);
}

/// يطبق التعديلات على الملف ويرجع ملف PDF جديد. الأصل ما يتغير.
/// المحتوى الأصلي يبقى مثل ما هو (نص حقيقي قابل للبحث والنسخ)، والي ينحذف ينحذف فعلاً من الملف.
/// [forceCover] للفحص بس: يتصرف كأن الحذف مو آمن (يغطي بلون الخلفية بدل الحذف).
Future<PdfEditResult> applyPdfEdits(Uint8List source, List<PdfEdit> edits, PdfFonts fonts, {bool forceCover = false}) async {
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-edit');
  try {
    final pages = <int, List<PdfEdit>>{};
    for (final e in edits) {
      (pages[e.page] ??= []).add(e);
    }
    var removed = 0, covered = 0;
    final keep = <({int buf, int doc})>[];
    try {
      for (final entry in pages.entries) {
        final pageIndex = entry.key;
        final list = entry.value;
        // 1) نحسب شنو ينحذف وشنو يتغطى
        final plan = await _inWorker(doc, _planIn, (page: pageIndex, edits: list, source: source, forceCover: forceCover));

        // 2) الطبقة الجديدة
        final needsOverlay = plan.covers.isNotEmpty || list.any((e) => e is! EraseEdit);
        final overlay = needsOverlay ? await _overlay(plan.geom, list, plan.covers, fonts) : null;

        // 3) الحذف والإضافة بالملف نفسه
        final applied = await _inWorker(doc, _applyIn, (page: pageIndex, remove: plan.remove, overlay: overlay, coverCount: plan.covers.length));
        removed += applied.removed;
        keep.addAll(applied.keep);
        covered += plan.covers.length;
      }
      await doc.reloadPages(pageNumbersToReload: [for (final i in pages.keys) i + 1]);
      final bytes = await doc.encodePdf();
      return PdfEditResult(bytes, removed, covered);
    } finally {
      if (keep.isNotEmpty) {
        await _inWorker(doc, _closeIn, keep);
      }
    }
  } finally {
    await doc.dispose();
  }
}


({PageGeom geom, Set<int> remove, List<({DRect rect, int color})> covers}) _planIn(
    ({int doc, ({int page, List<PdfEdit> edits, Uint8List source, bool forceCover}) arg}) m) {
          final h = m.doc, pageIndex = m.arg.page, list = m.arg.edits;
          final p = _p;
          final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(h), pageIndex);
          if (page == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${pageIndex + 1}');
          try {
            final g = _geom(p, page);
            final n = p.FPDFPage_CountObjects(page);
            final remove = <int>{};
            final covers = <DRect>[];
            // إذا الحذف طلع مو آمن نغطي بدله هذني المناطق
            final fallback = <DRect>[];
            for (final e in list) {
              if (e is ReplaceTextEdit) {
                final r0 = e.block.rect;
                if (e.block.removable) {
                  remove.addAll(e.block.objects.where((i) => i < n));
                  fallback.add(DRect(r0.left - 1, r0.top - 1, r0.right + 1, r0.bottom + 1));
                } else {
                  final r = e.block.rect;
                  covers.add(DRect(r.left - 1, r.top - 1, r.right + 1, r.bottom + 1));
                }
              }
              if (e is EraseEdit) {
                final er = e.rect.normalized();
                var partial = false;
                for (var i = 0; i < n; i++) {
                  final o = p.FPDFPage_GetObject(page, i);
                  final rr = _objRect(p, o, g);
                  if (rr == null || rr.overlapArea(er) <= 0) continue;
                  if (er.containsRect(rr)) {
                    remove.add(i);
                    fallback.add(rr);
                  } else {
                    final type = p.FPDFPageObj_GetType(o);
                    // خلفية كاملة الصفحة ما تحتاج تغطية، بس الكتابة والصور والخطوط الي طالعة من المنطقة
                    final big = rr.area > g.displayWidth * g.displayHeight * 0.5;
                    if (type == pb.FPDF_PAGEOBJ_TEXT || type == pb.FPDF_PAGEOBJ_IMAGE || !big) partial = true;
                  }
                }
                if (partial) covers.add(er);
              }
            }
            final removedRects = <DRect>[
              for (final i in remove)
                if (_objRect(p, p.FPDFPage_GetObject(page, i), g) case final r?) r,
            ];
            final check = (remove.isEmpty && covers.isEmpty)
                ? null
                : _trialRemoval(p, m.arg.source, pageIndex, g, remove, removedRects);
            int colorOf(DRect r) => check == null ? 0xFFFFFFFF : _ringColor(check.before, r);
            if (check != null && (!check.safe || (m.arg.forceCover && remove.isNotEmpty))) {
              // حذف الكائنات يخرّب باقي الصفحة (PDFium يعيد كتابة المحتوى ويضيّع ألوان/حالة الرسم
              // الي بعدها، مثل «كتيب الخطاط»): ما نمس المحتوى الأصلي، نغطي بلون الخلفية بس
              return (geom: g, remove: <int>{}, covers: [for (final r in [...covers, ...fallback]) (rect: r, color: colorOf(r))]);
            }
            return (geom: g, remove: remove, covers: [for (final r in covers) (rect: r, color: colorOf(r))]);
          } finally {
            p.FPDF_ClosePage(page);
          }
}

/// صورة صغيرة للصفحة (BGRx) بإحداثيات العرض.
class _Snap {
  _Snap(this.px, this.w, this.h, this.stride, this.k);
  final Uint8List px;
  final int w, h, stride;
  final double k; // بكسل لكل نقطة
}

_Snap _render(pb.PDFium p, pb.FPDF_PAGE page, PageGeom g) {
  final longest = math.max(g.displayWidth, g.displayHeight);
  final k = 480 / longest;
  final w = math.max(1, (g.displayWidth * k).round()), h = math.max(1, (g.displayHeight * k).round());
  final bmp = p.FPDFBitmap_Create(w, h, 0);
  try {
    p.FPDFBitmap_FillRect(bmp, 0, 0, w, h, 0xFFFFFFFF);
    p.FPDF_RenderPageBitmap(bmp, page, 0, 0, w, h, 0, 0);
    final stride = p.FPDFBitmap_GetStride(bmp);
    final px = Uint8List.fromList(p.FPDFBitmap_GetBuffer(bmp).cast<ffi.Uint8>().asTypedList(stride * h));
    return _Snap(px, w, h, stride, k);
  } finally {
    p.FPDFBitmap_Destroy(bmp);
  }
}

/// أكثر لون يتكرر بإطار رفيع حوالين المستطيل.
int _ringColor(_Snap s, DRect r) {
  final counts = <int, int>{};
  final sums = <int, List<int>>{};
  void at(double x, double y) {
    final xi = (x * s.k).round(), yi = (y * s.k).round();
    if (xi < 0 || yi < 0 || xi >= s.w || yi >= s.h) return;
    final o = yi * s.stride + xi * 4;
    final key = (s.px[o + 2] & 0xF0) << 16 | (s.px[o + 1] & 0xF0) << 8 | (s.px[o] & 0xF0);
    final sm = sums[key] ??= [0, 0, 0];
    sm[0] += s.px[o + 2];
    sm[1] += s.px[o + 1];
    sm[2] += s.px[o];
    counts[key] = (counts[key] ?? 0) + 1;
  }
  const pad = 3.0;
  final l = r.left - pad, t = r.top - pad, rr = r.right + pad, bb = r.bottom + pad;
  final sx = math.max(0.5, (rr - l) / 40), sy = math.max(0.5, (bb - t) / 12);
  for (var x = l; x <= rr; x += sx) {
    at(x, t);
    at(x, bb);
  }
  for (var y = t; y <= bb; y += sy) {
    at(l, y);
    at(rr, y);
  }
  if (counts.isEmpty) return 0xFFFFFFFF;
  final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  return 0xFF000000 | ((sums[best]![0] ~/ counts[best]!) << 16 | (sums[best]![1] ~/ counts[best]!) << 8 | (sums[best]![2] ~/ counts[best]!));
}

/// تجربة الحذف على نسخة منفصلة: نحذف، نعيد كتابة المحتوى، نعيد فتح الصفحة من جديد
/// ونقارن الصورة بالأصل خارج أماكن الحذف. إذا تغيّر شي ثاني = الحذف مو آمن.
({bool safe, _Snap before}) _trialRemoval(
    pb.PDFium p, Uint8List source, int pageIndex, PageGeom g, Set<int> remove, List<DRect> removedRects) {
  final buf = malloc<ffi.Uint8>(source.length);
  buf.asTypedList(source.length).setAll(0, source);
  final d = p.FPDF_LoadMemDocument64(buf.cast(), source.length, ffi.nullptr);
  try {
    if (d == ffi.nullptr) throw StateError('تعذّر فتح الملف');
    var page = p.FPDF_LoadPage(d, pageIndex);
    final before = _render(p, page, g);
    if (remove.isEmpty) {
      p.FPDF_ClosePage(page);
      return (safe: true, before: before);
    }
    final objs = [for (final i in remove) p.FPDFPage_GetObject(page, i)];
    for (final o in objs) {
      if (p.FPDFPage_RemoveObject(page, o) != 0) p.FPDFPageObj_Destroy(o);
    }
    final ok = p.FPDFPage_GenerateContent(page) != 0;
    p.FPDF_ClosePage(page);
    if (!ok) return (safe: false, before: before);
    page = p.FPDF_LoadPage(d, pageIndex);
    final after = _render(p, page, g);
    p.FPDF_ClosePage(page);
    if (after.w != before.w || after.h != before.h) return (safe: false, before: before);
    final skip = [for (final r in removedRects) DRect(r.left - 2, r.top - 2, r.right + 2, r.bottom + 2)];
    var compared = 0, changed = 0;
    for (var y = 0; y < before.h; y++) {
      final py = (y + 0.5) / before.k;
      for (var x = 0; x < before.w; x++) {
        final pxp = (x + 0.5) / before.k;
        if (skip.any((r) => pxp >= r.left && pxp <= r.right && py >= r.top && py <= r.bottom)) continue;
        compared++;
        final o = y * before.stride + x * 4;
        final dd = math.max((before.px[o] - after.px[o]).abs(),
            math.max((before.px[o + 1] - after.px[o + 1]).abs(), (before.px[o + 2] - after.px[o + 2]).abs()));
        if (dd > 48) changed++;
      }
    }
    return (safe: compared == 0 || changed <= compared * 0.002, before: before);
  } finally {
    if (d != ffi.nullptr) p.FPDF_CloseDocument(d);
    malloc.free(buf);
  }
}

({int removed, List<({int buf, int doc})> keep}) _applyIn(
    ({int doc, ({int page, Set<int> remove, (Uint8List, List<List<double>>)? overlay, int coverCount}) arg}) m) {
          final h = m.doc, pageIndex = m.arg.page, overlay = m.arg.overlay, coverCount = m.arg.coverCount;
          final plan = (remove: m.arg.remove);
          var removed = 0;
          final keep = <({int buf, int doc})>[];
          final p = _p;
          final dest = pb.FPDF_DOCUMENT.fromAddress(h);
          final page = p.FPDF_LoadPage(dest, pageIndex);
          try {
            final objs = [for (final i in plan.remove) p.FPDFPage_GetObject(page, i)];
            for (final o in objs) {
              if (p.FPDFPage_RemoveObject(page, o) != 0) {
                p.FPDFPageObj_Destroy(o);
                removed++;
              }
            }
            if (overlay != null) {
              final data = overlay.$1;
              final buf = malloc<ffi.Uint8>(data.length);
              buf.asTypedList(data.length).setAll(0, data);
              final src = p.FPDF_LoadMemDocument64(buf.cast(), data.length, ffi.nullptr);
              if (src == ffi.nullptr) {
                malloc.free(buf);
                throw StateError('تعذّر بناء طبقة التعديل');
              }
              keep.add((buf: buf.address, doc: src.address));
              for (var k = 0; k < overlay.$2.length; k++) {
                final m = overlay.$2[k];
                final xo = p.FPDF_NewXObjectFromPage(dest, src, k);
                if (xo == ffi.nullptr) throw StateError('تعذّرت إضافة طبقة التعديل');
                final form = p.FPDF_NewFormObjectFromXObject(xo);
                p.FPDFPageObj_Transform(form, m[0], m[1], m[2], m[3], m[4], m[5]);
                if (k < coverCount) {
                  final nm = _coverMark.toNativeUtf8();
                  p.FPDFPageObj_AddMark(form, nm.cast());
                  malloc.free(nm);
                }
                p.FPDFPage_InsertObject(page, form);
                p.FPDF_CloseXObject(xo);
              }
            }
            if (p.FPDFPage_GenerateContent(page) == 0) throw StateError('تعذّر حفظ الصفحة ${pageIndex + 1}');
          } finally {
            p.FPDF_ClosePage(page);
          }
        
          return (removed: removed, keep: keep);
}

void _closeIn(({int doc, List<({int buf, int doc})> arg}) m) {
  for (final k in m.arg) {
    _p.FPDF_CloseDocument(pb.FPDF_DOCUMENT.fromAddress(k.doc));
    malloc.free(ffi.Pointer<ffi.Uint8>.fromAddress(k.buf));
  }
}

/// ملف جديد لكل عنصر في [plan] صفحة بمقاس ورقته (بالنقاط)، فيها صفحة الأصل [page] مُدارة كما تُعرض،
/// ومصغّرة أو مكبّرة لتملأ المساحة داخل الهامش وبالوسط. المحتوى يبقى نصاً حقيقياً (ليس صورة).
/// الصفحة نفسها ممكن تتكرر (لعدد النسخ).
Future<Uint8List> imposePages(Uint8List source, List<({int page, double width, double height, double margin})> plan) async {
  if (plan.isEmpty) throw ArgumentError('لا توجد صفحات');
  final blank = pw.Document();
  for (final p in plan) {
    blank.addPage(pw.Page(pageFormat: PdfPageFormat(p.width, p.height, marginAll: 0), margin: pw.EdgeInsets.zero, build: (_) => pw.SizedBox()));
  }
  final target = await PdfDocument.openData(await blank.save(), sourceName: 'nexa-impose');
  try {
    final keep = await _inWorker(target, _imposeIn, (source: source, plan: [for (final p in plan) (p.page, p.width, p.height, p.margin)]));
    try {
      await target.reloadPages(pageNumbersToReload: [for (var i = 0; i < plan.length; i++) i + 1]);
      return await target.encodePdf();
    } finally {
      await _inWorker(target, _closeIn, [keep]);
    }
  } finally {
    await target.dispose();
  }
}

({int buf, int doc}) _imposeIn(({int doc, ({Uint8List source, List<(int, double, double, double)> plan}) arg}) m) {
  final p = _p;
  final dest = pb.FPDF_DOCUMENT.fromAddress(m.doc);
  final data = m.arg.source;
  final buf = malloc<ffi.Uint8>(data.length);
  buf.asTypedList(data.length).setAll(0, data);
  final src = p.FPDF_LoadMemDocument64(buf.cast(), data.length, ffi.nullptr);
  if (src == ffi.nullptr) {
    malloc.free(buf);
    throw StateError('تعذّر فتح الملف للطباعة');
  }
  try {
    final count = p.FPDF_GetPageCount(src);
    final geoms = <int, PageGeom>{};
    for (var i = 0; i < m.arg.plan.length; i++) {
      final (sp, w, h, margin) = m.arg.plan[i];
      if (sp < 0 || sp >= count) throw RangeError('الصفحة ${sp + 1} غير موجودة');
      final g = geoms[sp] ??= () {
        final pg = p.FPDF_LoadPage(src, sp);
        if (pg == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${sp + 1}');
        try {
          return _geom(p, pg);
        } finally {
          p.FPDF_ClosePage(pg);
        }
      }();
      final mt = fitPageMatrix(g, w, h, margin);
      final page = p.FPDF_LoadPage(dest, i);
      if (page == ffi.nullptr) throw StateError('تعذّر تجهيز الورقة ${i + 1}');
      try {
        final xo = p.FPDF_NewXObjectFromPage(dest, src, sp);
        if (xo == ffi.nullptr) throw StateError('تعذّر نسخ الصفحة ${sp + 1}');
        final form = p.FPDF_NewFormObjectFromXObject(xo);
        p.FPDFPageObj_Transform(form, mt[0], mt[1], mt[2], mt[3], mt[4], mt[5]);
        p.FPDFPage_InsertObject(page, form);
        p.FPDF_CloseXObject(xo);
        if (p.FPDFPage_GenerateContent(page) == 0) throw StateError('تعذّر حفظ الورقة ${i + 1}');
      } finally {
        p.FPDF_ClosePage(page);
      }
    }
  } catch (_) {
    p.FPDF_CloseDocument(src);
    malloc.free(buf);
    rethrow;
  }
  return (buf: buf.address, doc: src.address);
}

/// طبقة كاملة فوق صفحات الملف (علامة مائية، ترقيم، رأس وتذييل، توقيع وختم).
/// [build] يأخذ رقم الصفحة (من 0) وعددها وأبعادها كما تُعرض، ويرجع ويدجت بحجم الصفحة، أو null لتركها.
/// المحتوى الأصلي يبقى كما هو (نص حقيقي قابل للبحث)، والطبقة تُضاف ككائن واحد فوقه.
Future<Uint8List> overlayPages(Uint8List source, FutureOr<pw.Widget?> Function(int page, int count, double width, double height) build,
    {pw.ThemeData? theme}) async {
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-stamp');
  try {
    final count = doc.pages.length;
    final keep = <({int buf, int doc})>[];
    final touched = <int>[];
    try {
      for (var i = 0; i < count; i++) {
        final g = await _inWorker(doc, _geomIn, i);
        final w = g.displayWidth, h = g.displayHeight;
        final child = await build(i, count, w, h);
        if (child == null) continue;
        final layer = pw.Document();
        layer.addPage(pw.Page(
          pageFormat: PdfPageFormat(w, h, marginAll: 0),
          margin: pw.EdgeInsets.zero,
          theme: theme,
          build: (_) => pw.SizedBox(width: w, height: h, child: child),
        ));
        final bytes = await layer.save();
        final applied = await _inWorker(doc, _applyIn, (page: i, remove: <int>{}, overlay: (bytes, [g.overlayMatrix()]), coverCount: 0));
        keep.addAll(applied.keep);
        touched.add(i);
      }
      if (touched.isEmpty) return source;
      await doc.reloadPages(pageNumbersToReload: [for (final i in touched) i + 1]);
      return await doc.encodePdf();
    } finally {
      if (keep.isNotEmpty) await _inWorker(doc, _closeIn, keep);
    }
  } finally {
    await doc.dispose();
  }
}

PageGeom _geomIn(({int doc, int arg}) m) {
  final p = _p;
  final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(m.doc), m.arg);
  if (page == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${m.arg + 1}');
  try {
    return _geom(p, page);
  } finally {
    p.FPDF_ClosePage(page);
  }
}

/// صورة مضمّنة في الملف بدقتها الأصلية (بكسلات خام من PDFium).
class EmbeddedImage {
  const EmbeddedImage(this.page, this.width, this.height, this.stride, this.format, this.pixels);
  final int page, width, height, stride;

  /// 1 رمادي، 2 BGR، 3 BGRx، 4 BGRA.
  final int format;
  final Uint8List pixels;
}

/// كل الصور المضمّنة بصفحات [pages] (null = الكل)، ومنها الي داخل النماذج المتداخلة.
/// الصور الأصغر من [minSide] بكسل تُترك (أيقونات وخطوط).
Future<List<EmbeddedImage>> pdfEmbeddedImages(Uint8List source, {List<int>? pages, int minSide = 24}) async {
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-images');
  try {
    final out = <EmbeddedImage>[];
    for (final i in pages ?? List.generate(doc.pages.length, (i) => i)) {
      out.addAll(await _inWorker(doc, _imagesIn, (page: i, minSide: minSide)));
    }
    return out;
  } finally {
    await doc.dispose();
  }
}

List<EmbeddedImage> _imagesIn(({int doc, ({int page, int minSide}) arg}) m) {
  final p = _p;
  final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(m.doc), m.arg.page);
  if (page == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${m.arg.page + 1}');
  final out = <EmbeddedImage>[];
  void visit(pb.FPDF_PAGEOBJECT o, int depth) {
    final t = p.FPDFPageObj_GetType(o);
    if (t == 5 && depth < 6) {
      // نموذج (Form XObject): نفتش داخله
      final n = p.FPDFFormObj_CountObjects(o);
      for (var k = 0; k < n; k++) {
        final c = p.FPDFFormObj_GetObject(o, k);
        if (c != ffi.nullptr) visit(c, depth + 1);
      }
      return;
    }
    if (t != 3) return;
    final bmp = p.FPDFImageObj_GetBitmap(o);
    if (bmp == ffi.nullptr) return;
    try {
      final w = p.FPDFBitmap_GetWidth(bmp), h = p.FPDFBitmap_GetHeight(bmp), stride = p.FPDFBitmap_GetStride(bmp);
      final fmt = p.FPDFBitmap_GetFormat(bmp);
      final buf = p.FPDFBitmap_GetBuffer(bmp);
      if (w < m.arg.minSide || h < m.arg.minSide || fmt < 1 || fmt > 4 || buf == ffi.nullptr || stride <= 0) return;
      out.add(EmbeddedImage(m.arg.page, w, h, stride, fmt, Uint8List.fromList(buf.cast<ffi.Uint8>().asTypedList(stride * h))));
    } finally {
      p.FPDFBitmap_Destroy(bmp);
    }
  }

  try {
    final n = p.FPDFPage_CountObjects(page);
    for (var i = 0; i < n; i++) {
      final o = p.FPDFPage_GetObject(page, i);
      if (o != ffi.nullptr) visit(o, 0);
    }
    return out;
  } finally {
    p.FPDF_ClosePage(page);
  }
}

/// ملاحظة (تعليق PDF حقيقي من نوع Text) عند نقطة بإحداثيات العرض.
class PdfNote {
  const PdfNote(this.page, this.x, this.y, this.text, {this.author = 'نيكسا'});
  final int page;
  final double x, y;
  final String text, author;
}

/// يضيف الملاحظات كتعليقات حقيقية تظهر في برامج قراءة PDF (أيقونة تفتح النص).
Future<Uint8List> addPdfNotes(Uint8List source, List<PdfNote> notes) async {
  if (notes.isEmpty) return source;
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-notes');
  try {
    for (final n in notes) {
      final ok = await _inWorker(doc, _noteIn, n);
      if (!ok) throw StateError('تعذّرت إضافة الملاحظة في الصفحة ${n.page + 1}');
    }
    await doc.reloadPages(pageNumbersToReload: {for (final n in notes) n.page + 1}.toList());
    return await doc.encodePdf();
  } finally {
    await doc.dispose();
  }
}

bool _noteIn(({int doc, PdfNote arg}) m) {
  final p = _p, n = m.arg;
  final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(m.doc), n.page);
  if (page == ffi.nullptr) return false;
  final r = calloc<pb.FS_RECTF>();
  try {
    final g = _geom(p, page);
    final (x, y) = g.toPage(n.x, n.y);
    final a = p.FPDFPage_CreateAnnot(page, 1); // FPDF_ANNOT_TEXT
    if (a == ffi.nullptr) return false;
    try {
      r.ref
        ..left = x
        ..right = x + 20
        ..top = y
        ..bottom = y - 20;
      if (p.FPDFAnnot_SetRect(a, r) == 0) return false;
      bool put(String key, String value) {
        final k = key.toNativeUtf8();
        final units = [...value.codeUnits, 0];
        final v = calloc<ffi.Uint16>(units.length);
        v.asTypedList(units.length).setAll(0, units);
        try {
          return p.FPDFAnnot_SetStringValue(a, k.cast(), v.cast()) != 0;
        } finally {
          calloc.free(k);
          calloc.free(v);
        }
      }

      return put('Contents', n.text) && put('T', n.author);
    } finally {
      p.FPDFPage_CloseAnnot(a);
    }
  } finally {
    calloc.free(r);
    p.FPDF_ClosePage(page);
  }
}

/// صفحة واحدة كملف PDF مستقل (لطباعة الصفحة الحالية).
Future<Uint8List> singlePage(Uint8List source, int pageIndex) => pickPages(source, [pageIndex]);

/// صفحات مختارة (بالترتيب المعطى، تبدأ من 0) كملف PDF مستقل.
Future<Uint8List> pickPages(Uint8List source, List<int> pages) async {
  final src = await PdfDocument.openData(source, sourceName: 'nexa-page');
  try {
    final out = await PdfDocument.createNew(sourceName: 'nexa-one');
    try {
      out.pages = [for (final i in pages) src.pages[i]];
      return await out.encodePdf();
    } finally {
      await out.dispose();
    }
  } finally {
    await src.dispose();
  }
}

/// للفحص: كل حرف بالصفحة مثل ما يقراه المحرك (الرمز، مولّد؟، الحدود، الكائن).
Future<List<String>> debugPageChars(PdfDocument doc, int pageIndex, {int limit = 60}) =>
    _inWorker(doc, _debugCharsIn, (page: pageIndex, limit: limit));

List<String> _debugCharsIn(({int doc, ({int page, int limit}) arg}) m) {
    final h = m.doc, pageIndex = m.arg.page, limit = m.arg.limit;
    final p = _p;
    final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(h), pageIndex);
    final tp = p.FPDFText_LoadPage(page);
    final l = calloc<ffi.Double>(), r = calloc<ffi.Double>(), b = calloc<ffi.Double>(), t = calloc<ffi.Double>();
    final fr = calloc<pb.FS_RECTF>();
    try {
      final out = <String>[];
      final n = math.min(p.FPDFText_CountChars(tp), limit);
      for (var i = 0; i < n; i++) {
        final c = p.FPDFText_GetUnicode(tp, i);
        p.FPDFText_GetCharBox(tp, i, l, r, b, t);
        p.FPDFText_GetLooseCharBox(tp, i, fr);
        out.add('$i U+${c.toRadixString(16)} gen=${p.FPDFText_IsGenerated(tp, i)} '
            'tight=${l.value.toStringAsFixed(2)}..${r.value.toStringAsFixed(2)} '
            'loose=${fr.ref.left.toStringAsFixed(2)}..${fr.ref.right.toStringAsFixed(2)} obj=${p.FPDFText_GetTextObject(tp, i).address}');
      }
      return out;
    } finally {
      calloc.free(l);
      calloc.free(r);
      calloc.free(b);
      calloc.free(t);
      calloc.free(fr);
      p.FPDFText_ClosePage(tp);
      p.FPDF_ClosePage(page);
    }
}

/// حرف بالصفحة لتحليل الشكل (فقرات، عناوين، صور): مكانه بإحداثيات العرض (الأعلى = 0)،
/// حجم خطه الحقيقي، عريض؟، ولونه. الحرف 10 = نهاية سطر بالملف.
typedef LayoutCharData = ({int code, double l, double t, double r, double b, double size, bool bold, int color});

/// كل حروف الصفحة بترتيبها بالملف (مع نهايات الأسطر) لتحليل الشكل.
Future<({double width, double height, List<LayoutCharData> chars})> loadLayoutChars(PdfDocument doc, int pageIndex) =>
    _inWorker(doc, _layoutCharsIn, pageIndex);

({double width, double height, List<LayoutCharData> chars}) _layoutCharsIn(({int doc, int arg}) m) {
  final p = _p;
  final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(m.doc), m.arg);
  if (page == ffi.nullptr) throw StateError('تعذّر فتح الصفحة ${m.arg + 1}');
  final tp = p.FPDFText_LoadPage(page);
  final l = calloc<ffi.Double>(), r = calloc<ffi.Double>(), b = calloc<ffi.Double>(), t = calloc<ffi.Double>();
  final mx = calloc<pb.FS_MATRIX>();
  final name = calloc<ffi.Uint8>(256);
  final flags = calloc<ffi.Int>();
  try {
    final g = _geom(p, page);
    final out = <LayoutCharData>[];
    final colorOf = <int, int>{};
    var prevObj = 0;
    final n = p.FPDFText_CountChars(tp);
    for (var i = 0; i < n; i++) {
      final c = p.FPDFText_GetUnicode(tp, i);
      if (c == 0x0A || c == 0x0D) {
        if (out.isEmpty || out.last.code != 0x0A) out.add((code: 0x0A, l: 0, t: 0, r: 0, b: 0, size: 0, bold: false, color: 0));
        continue;
      }
      if (c < 0x20 || c == 0xFFFE || c == 0xFFFF) continue;
      if (p.FPDFText_GetCharBox(tp, i, l, r, b, t) == 0) continue;
      var size = p.FPDFText_GetFontSize(tp, i);
      if (p.FPDFText_GetMatrix(tp, i, mx) != 0) {
        final s = math.sqrt((mx.ref.a * mx.ref.d - mx.ref.b * mx.ref.c).abs());
        if (s > 0.01 && s.isFinite) size *= s;
      }
      var bold = false;
      final len = p.FPDFText_GetFontInfo(tp, i, name.cast(), 255, flags);
      if (len > 0) {
        final bytes = name.asTypedList(math.min(len, 255));
        final fn = String.fromCharCodes(bytes.takeWhile((x) => x != 0));
        bold = RegExp(r'bold|black|heavy|semibold|demi', caseSensitive: false).hasMatch(fn);
      }
      final o = p.FPDFText_GetTextObject(tp, i);
      final color = colorOf[o.address] ??= _fillColor(p, o);
      final rect = g.rectToDisplay(l.value, math.min(b.value, t.value), r.value, math.max(b.value, t.value));
      final ch = (code: c, l: rect.left, t: rect.top, r: rect.right, b: rect.bottom, size: size, bold: bold, color: color);
      final pair = o.address == prevObj && out.isNotEmpty ? orderLamAlef(out.last, ch) : null;
      if (pair != null) {
        out.last = pair.$1;
        out.add(pair.$2);
      } else {
        out.add(ch);
      }
      prevObj = o.address;
    }
    return (width: g.displayWidth, height: g.displayHeight, chars: dropInnerZeroWidth(out));
  } finally {
    calloc.free(l);
    calloc.free(r);
    calloc.free(b);
    calloc.free(t);
    calloc.free(mx);
    calloc.free(name);
    calloc.free(flags);
    p.FPDFText_ClosePage(tp);
    p.FPDF_ClosePage(page);
  }
}

/// شكل «لا/لأ/لإ/لآ» المدموج يخرج حرفين: إما بالمكان نفسه (بأي ترتيب)، أو اللام يسار الألف (LibreOffice).
/// اللام في العربية دائماً يمين الألف، فيُعطى كل حرف مكانه الصحيح حتى يُقرأ «الأول» لا «األول».
/// يرجع null إذا لم يكن الحرفان من هذا الشكل.
(LayoutCharData, LayoutCharData)? orderLamAlef(LayoutCharData a, LayoutCharData b) {
  LayoutCharData at(LayoutCharData c, double l, double r) => (code: c.code, l: l, t: c.t, r: r, b: c.b, size: c.size, bold: c.bold, color: c.color);
  final same = (a.l - b.l).abs() < 0.01 && (a.r - b.r).abs() < 0.01 && (a.t - b.t).abs() < 0.01 && (a.b - b.b).abs() < 0.01;
  if (same && ((_isLam(a.code) && _isAlef(b.code)) || (_isAlef(a.code) && _isLam(b.code)))) {
    final lam = _isLam(a.code) ? a : b, alef = _isLam(a.code) ? b : a, mid = (a.l + a.r) / 2;
    return (at(lam, mid, a.r), at(alef, a.l, mid));
  }
  if (!same && _isLam(a.code) && _isAlef(b.code) && a.l + a.r < b.l + b.r && b.l - a.r < a.size * 0.2 && (a.b - b.b).abs() < a.size * 0.6) {
    return (at(a, b.l, b.r), at(b, a.l, a.r));
  }
  return null;
}

/// بعض البرامج (مثل LibreOffice بالعربي) تكتب حروف فارغة بلا عرض (cid بلا معنى) جوه كلمة عربية:
/// تنقرا فراغ وتكسر الكلمة («تجري بي») أو تفصل السطر. الحرف الفارغ/المجهول الي عرضه صفر
/// ونازل جوه حرف جاره ينشال؛ الفراغ الحقيقي بين كلمتين عرضه موجود أو يكون بالفجوة مو جوه حرف.
List<LayoutCharData> dropInnerZeroWidth(List<LayoutCharData> cs) {
  bool blankish(int c) => c == 0x20 || c == 0xA0 || c == 0xFFFD || (c >= 0xE000 && c <= 0xF8FF) || c == 0x200B;
  bool ink(LayoutCharData c) => c.code != 0x0A && !blankish(c.code) && c.r > c.l;
  final out = <LayoutCharData>[];
  for (var i = 0; i < cs.length; i++) {
    final c = cs[i];
    if (c.code != 0x0A && blankish(c.code) && (c.r - c.l) < math.max(0.3, c.size * 0.05)) {
      final x = (c.l + c.r) / 2;
      var inside = false;
      for (var j = math.max(0, i - 3); j <= math.min(cs.length - 1, i + 3) && !inside; j++) {
        final o = cs[j];
        if (j == i || !ink(o)) continue;
        // الحرف الفارغ صندوقه خط (ارتفاعه صفر عند السطر): يكفي يكون ضمن ارتفاع جاره تقريباً
        final cy = (c.t + c.b) / 2, tol = o.size * 0.3;
        final vert = cy >= o.t - tol && cy <= o.b + tol;
        inside = vert && x > o.l + 0.5 && x < o.r - 0.5;
      }
      if (inside) continue;
    }
    out.add(c);
  }
  return out;
}

/// يقرأ مدى الصفحات مثل «1-3، 5» أو «١-٣,٥» (الترقيم يبدأ من 1) ويرجعها تبدأ من 0 بدون تكرار.
/// يرجع null إذا كان النص غير صحيح أو فيه صفحة خارج [count].
List<int>? parsePageRange(String text, int count) {
  const ar = '٠١٢٣٤٥٦٧٨٩', fa = '۰۱۲۳۴۵۶۷۸۹';
  final b = StringBuffer();
  for (final ch in text.split('')) {
    final i = ar.indexOf(ch), j = fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : (j >= 0 ? '$j' : ch));
  }
  final parts = b.toString().replaceAll(RegExp(r'\s*[-–—]\s*'), '-').split(RegExp(r'[,،;؛\s]+')).where((x) => x.isNotEmpty).toList();
  if (parts.isEmpty) return null;
  final out = <int>[];
  for (final p in parts) {
    final m = RegExp(r'^(\d+)(?:\s*[-–—]\s*(\d+))?$').firstMatch(p);
    if (m == null) return null;
    final a = int.parse(m.group(1)!), z = int.parse(m.group(2) ?? m.group(1)!);
    if (a < 1 || z < 1 || a > count || z > count) return null;
    final step = a <= z ? 1 : -1;
    for (var k = a; step > 0 ? k <= z : k >= z; k += step) {
      if (!out.contains(k - 1)) out.add(k - 1);
    }
  }
  return out;
}

/// نص مخفي غير مقروء: صفحة ممسوحة ضوئياً عليها طبقة نص من التعرف الضوئي (OCR) خاطئة أو بترميز تالف،
/// مثل «i(Ji.,rrs."ll3lS .IJl». لا يُعرض للتعديل كنص لأن تعديله يخرّب الصفحة.
bool looksGarbled(String text) {
  final s = text.trim();
  if (s.isEmpty) return false;
  if (s.runes.any((c) => (c >= 0x600 && c <= 0x6FF) || (c >= 0x750 && c <= 0x77F) || (c >= 0xFB50 && c <= 0xFEFF))) return false;
  if (s.runes.any((c) => c == 0xFFFD)) return true; // رمز الاستبدال: ترميز تالف
  final chars = s.replaceAll(RegExp(r'\s'), '');
  if (chars.length < 8) return false;
  // خطوط نقاط أو رموز بلا حروف (مثل فواصل الجداول) ليست نصاً تالفاً
  if (RegExp(r'[A-Za-z]').allMatches(chars).length < 4) return false;
  final symbols = RegExp(r'''[^A-Za-z0-9\u00C0-\u024F]''').allMatches(chars).length;
  final words = s.split(RegExp(r'\s+')).where((w) => w.length >= 3).toList();
  // كلمة تخلط حروفاً وأرقاماً ورموزاً (مثل ll3lS أو (4it-) علامة التعرف الخاطئ
  final mixed = words.where((w) => RegExp(r'[A-Za-z]').hasMatch(w) && RegExp(r'[0-9|\\#+(){}\[\]"]').hasMatch(w)).length;
  // نسبة كبيرة من الحروف المتشابهة (l و I و |)
  final confusable = RegExp(r'[lI|1]').allMatches(chars).length;
  return symbols / chars.length > 0.18 ||
      (words.isNotEmpty && mixed / words.length >= 0.3) ||
      confusable / chars.length > 0.3;
}
