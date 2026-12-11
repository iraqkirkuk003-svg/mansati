import 'dart:convert';
import 'dart:typed_data';

import '../ooxml/xlsx_parser.dart' show XlsxSheet, XlsxWorkbook, formatExcelDate, formatNumber, isDateFormatCode;
import '../text_decode.dart' show decodeCp1256;

/// قارئ ملفات إكسل القديمة (.xls، Excel 97-2003 بصيغة BIFF8، ومعها BIFF5 القديمة).
/// الملف عبارة عن "ملف مركب" (OLE2) بداخله مجرى اسمه Workbook.

// ======================= الملف المركب OLE2 =======================
class _Cfb {
  _Cfb(this.b) {
    if (b.length < 512 || b[0] != 0xD0 || b[1] != 0xCF || b[2] != 0x11 || b[3] != 0xE0) {
      throw const FormatException('ليس ملف أوفيس قديماً صالحاً');
    }
    sectorSize = 1 << _u16(30);
    miniSectorSize = 1 << _u16(32);
    final numFatSectors = _u32(44);
    dirStart = _u32(48);
    miniCutoff = _u32(56);
    final miniFatStart = _u32(60);
    var difatStart = _u32(68);
    final numDifat = _u32(72);

    // قائمة قطاعات جدول التخصيص (FAT)
    final fatSectors = <int>[];
    for (var i = 0; i < 109 && fatSectors.length < numFatSectors; i++) {
      final s = _u32(76 + i * 4);
      if (s >= 0xFFFFFFFA) break;
      fatSectors.add(s);
    }
    var guard = 0;
    while (fatSectors.length < numFatSectors && difatStart < 0xFFFFFFFA && guard < numDifat + 1) {
      final off = _sectorOffset(difatStart);
      final per = sectorSize ~/ 4 - 1;
      for (var i = 0; i < per && fatSectors.length < numFatSectors; i++) {
        final s = _u32At(off + i * 4);
        if (s >= 0xFFFFFFFA) continue;
        fatSectors.add(s);
      }
      difatStart = _u32At(off + per * 4);
      guard++;
    }
    for (final s in fatSectors) {
      final off = _sectorOffset(s);
      for (var i = 0; i < sectorSize ~/ 4; i++) {
        fat.add(_u32At(off + i * 4));
      }
    }
    // المدخلات
    final dir = _chain(dirStart);
    for (var i = 0; i + 128 <= dir.length; i += 128) {
      final nameLen = dir[i + 64] | (dir[i + 65] << 8);
      final type = dir[i + 66];
      if (type == 0) continue;
      final units = <int>[];
      for (var k = 0; k + 1 < nameLen - 2 && k < 64; k += 2) {
        units.add(dir[i + k] | (dir[i + k + 1] << 8));
      }
      final start = ByteData.sublistView(dir, i + 116, i + 120).getUint32(0, Endian.little);
      final size = ByteData.sublistView(dir, i + 120, i + 124).getUint32(0, Endian.little);
      entries.add((String.fromCharCodes(units), type, start, size));
    }
    // المجرى الصغير
    final root = entries.where((e) => e.$2 == 5).firstOrNull;
    if (root != null) {
      ministream = _chain(root.$3);
      if (miniFatStart < 0xFFFFFFFA) {
        final mf = _chain(miniFatStart);
        for (var i = 0; i + 4 <= mf.length; i += 4) {
          minifat.add(ByteData.sublistView(mf, i, i + 4).getUint32(0, Endian.little));
        }
      }
    }
  }

  final Uint8List b;
  late final int sectorSize, miniSectorSize, dirStart, miniCutoff;
  final fat = <int>[];
  final minifat = <int>[];
  Uint8List ministream = Uint8List(0);
  final entries = <(String, int, int, int)>[];

  int _u16(int o) => b[o] | (b[o + 1] << 8);
  int _u32(int o) => _u32At(o);
  int _u32At(int o) => o + 4 > b.length ? 0xFFFFFFFE : ByteData.sublistView(b, o, o + 4).getUint32(0, Endian.little);
  int _sectorOffset(int s) => (s + 1) * sectorSize;

  Uint8List _chain(int start, {int? size}) {
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s < 0xFFFFFFFA && guard < fat.length + 2) {
      final off = _sectorOffset(s);
      if (off >= b.length) break;
      final end = off + sectorSize > b.length ? b.length : off + sectorSize;
      out.add(Uint8List.sublistView(b, off, end));
      s = s < fat.length ? fat[s] : 0xFFFFFFFE;
      guard++;
    }
    final all = out.takeBytes();
    return size != null && size < all.length ? Uint8List.sublistView(all, 0, size) : all;
  }

  Uint8List _miniChain(int start, int size) {
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s < 0xFFFFFFFA && guard < minifat.length + 2) {
      final off = s * miniSectorSize;
      if (off >= ministream.length) break;
      final end = off + miniSectorSize > ministream.length ? ministream.length : off + miniSectorSize;
      out.add(Uint8List.sublistView(ministream, off, end));
      s = s < minifat.length ? minifat[s] : 0xFFFFFFFE;
      guard++;
    }
    final all = out.takeBytes();
    return size < all.length ? Uint8List.sublistView(all, 0, size) : all;
  }

  Uint8List? stream(List<String> names) {
    for (final n in names) {
      final e = entries.where((x) => x.$2 == 2 && x.$1.toLowerCase() == n.toLowerCase()).firstOrNull;
      if (e == null) continue;
      return e.$4 < miniCutoff ? _miniChain(e.$3, e.$4) : _chain(e.$3, size: e.$4);
    }
    return null;
  }
}

// ======================= سجلات BIFF =======================
class _Rec {
  _Rec(this.type, this.data);
  final int type;
  final Uint8List data;

  /// أجزاء CONTINUE التابعة (للنصوص الطويلة).
  final cont = <Uint8List>[];
}

List<_Rec> _records(Uint8List s) {
  final out = <_Rec>[];
  var i = 0;
  while (i + 4 <= s.length) {
    final type = s[i] | (s[i + 1] << 8);
    final len = s[i + 2] | (s[i + 3] << 8);
    final end = i + 4 + len > s.length ? s.length : i + 4 + len;
    final data = Uint8List.sublistView(s, i + 4, end);
    if (type == 0x003C && out.isNotEmpty) {
      out.last.cont.add(data);
    } else {
      out.add(_Rec(type, data));
    }
    i = end;
  }
  return out;
}

/// قارئ يمشي عبر السجل وأجزاء CONTINUE التابعة له.
class _Reader {
  _Reader(_Rec r) : parts = [r.data, ...r.cont];
  final List<Uint8List> parts;
  int p = 0, o = 0;

  bool get atPartEnd => o >= parts[p].length;
  bool get done => p >= parts.length - 1 && atPartEnd;

  void _ensure() {
    while (p < parts.length - 1 && o >= parts[p].length) {
      p++;
      o = 0;
    }
  }

  int u8() {
    _ensure();
    if (p >= parts.length || o >= parts[p].length) throw const FormatException('نهاية غير متوقعة');
    return parts[p][o++];
  }

  int u16() => u8() | (u8() << 8);
  int u32() => u16() | (u16() << 16);
  void skip(int n) {
    for (var i = 0; i < n; i++) {
      u8();
    }
  }

  /// نص BIFF8 (XLUnicodeRichExtendedString): إذا عبر حدود CONTINUE يجي بايت أعلام جديد.
  String biff8String({required int cch}) {
    var flags = u8();
    var wide = flags & 0x01 != 0;
    final rich = flags & 0x08 != 0;
    final ext = flags & 0x04 != 0;
    var runs = 0, extLen = 0;
    if (rich) runs = u16();
    if (ext) extLen = u32();
    final sb = StringBuffer();
    var read = 0;
    while (read < cch) {
      if (atPartEnd && p < parts.length - 1) {
        // بداية جزء CONTINUE جديد ببايت أعلام للترميز
        p++;
        o = 0;
        flags = parts[p][o++];
        wide = flags & 0x01 != 0;
      }
      sb.writeCharCode(wide ? u16() : u8());
      read++;
    }
    skip(runs * 4 + extLen);
    return sb.toString();
  }
}

String _shortString(Uint8List d, int off, {required bool biff8, required int codepage}) {
  final cch = d[off];
  if (!biff8) return _decode8(Uint8List.sublistView(d, off + 1, off + 1 + cch), codepage);
  final flags = d[off + 1];
  final wide = flags & 1 != 0;
  final start = off + 2;
  return _chars(d, start, cch, wide);
}

String _chars(Uint8List d, int start, int cch, bool wide) {
  final units = <int>[];
  for (var i = 0; i < cch; i++) {
    if (wide) {
      final k = start + i * 2;
      if (k + 1 >= d.length) break;
      units.add(d[k] | (d[k + 1] << 8));
    } else {
      if (start + i >= d.length) break;
      units.add(d[start + i]);
    }
  }
  return String.fromCharCodes(units);
}

String _decode8(Uint8List b, int codepage) {
  if (codepage == 1256) return decodeCp1256(b);
  if (codepage == 65001) return utf8.decode(b, allowMalformed: true);
  return latin1.decode(b);
}

double _rk(int rk) {
  double v;
  if (rk & 0x02 != 0) {
    var i = rk >> 2;
    if (i & 0x20000000 != 0) i -= 0x40000000; // إشارة 30 بت
    v = i.toDouble();
  } else {
    final bd = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
    v = bd.getFloat64(0, Endian.little);
  }
  return rk & 0x01 != 0 ? v / 100 : v;
}

double _f64(Uint8List d, int off) => ByteData.sublistView(d, off, off + 8).getFloat64(0, Endian.little);
int _u16(Uint8List d, int o) => d[o] | (d[o + 1] << 8);
int _u32(Uint8List d, int o) => ByteData.sublistView(d, o, o + 4).getUint32(0, Endian.little);

/// يقرا ملف xls ويرجع نفس شكل ناتج قارئ xlsx.
XlsxWorkbook parseXls(Uint8List bytes) {
  final cfb = _Cfb(bytes);
  final stream = cfb.stream(['Workbook', 'Book']);
  if (stream == null) throw const FormatException('لا يحتوي الملف على جدول إكسل');
  final recs = _records(stream);

  var biff8 = true;
  var codepage = 1256;
  var date1904 = false;
  final sst = <String>[];
  final formats = <int, String>{};
  final xfFmt = <int>[];
  final sheets = <(String, int, bool)>[]; // الاسم، موقع BOF، مخفية

  // الإعدادات العامة (أول مجموعة سجلات قبل أول ورقة)
  for (final r in recs) {
    final d = r.data;
    switch (r.type) {
      case 0x0809: // BOF
        if (d.length >= 2) biff8 = _u16(d, 0) == 0x0600;
      case 0x0042: // CODEPAGE
        final cp = _u16(d, 0);
        codepage = cp == 1200 ? 1200 : cp;
      case 0x0022: // DATEMODE
        date1904 = _u16(d, 0) == 1;
      case 0x041E || 0x001E: // FORMAT
        final id = _u16(d, 0);
        if (biff8) {
          final cch = _u16(d, 2);
          formats[id] = _chars(d, 5, cch, d[4] & 1 != 0);
        } else {
          formats[id] = _decode8(Uint8List.sublistView(d, 3, 3 + d[2]), codepage);
        }
      case 0x00E0: // XF
        xfFmt.add(d.length >= 4 ? _u16(d, 2) : 0);
      case 0x0085: // BOUNDSHEET
        final pos = _u32(d, 0);
        final hidden = d[4] != 0;
        sheets.add((_shortString(d, 6, biff8: biff8, codepage: codepage), pos, hidden));
      case 0x00FC: // SST
        final rd = _Reader(r);
        rd.u32();
        final unique = rd.u32();
        for (var i = 0; i < unique; i++) {
          try {
            final cch = rd.u16();
            sst.add(rd.biff8String(cch: cch));
          } catch (_) {
            break;
          }
        }
    }
  }

  bool isDate(int xf) {
    if (xf < 0 || xf >= xfFmt.length) return false;
    final id = xfFmt[xf];
    if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
    final code = formats[id];
    return code != null && isDateFormatCode(code);
  }

  bool isPercent(int xf) {
    if (xf < 0 || xf >= xfFmt.length) return false;
    final id = xfFmt[xf];
    return id == 9 || id == 10 || (formats[id]?.contains('%') ?? false);
  }

  String num(double v, int xf) {
    if (isDate(xf)) return formatExcelDate(v, date1904: date1904);
    if (isPercent(xf)) return '${formatNumber(v * 100)}%';
    return formatNumber(v);
  }

  // مواقع السجلات بالمجرى حتى نلگى بداية كل ورقة
  final offsets = <int>[];
  {
    var i = 0;
    while (i + 4 <= stream.length) {
      offsets.add(i);
      final len = stream[i + 2] | (stream[i + 3] << 8);
      i += 4 + len;
    }
  }
  // نربط موقع كل سجل (غير CONTINUE) برقمه بالقائمة
  final recAt = <int, int>{};
  {
    var idx = -1;
    for (final off in offsets) {
      final type = stream[off] | (stream[off + 1] << 8);
      if (type != 0x003C) idx++;
      recAt[off] = idx;
    }
  }

  final out = <XlsxSheet>[];
  for (final (name, pos, hidden) in sheets) {
    final start = recAt[pos];
    if (start == null) {
      out.add(XlsxSheet(name: name, rows: [], hidden: hidden));
      continue;
    }
    final cells = <int, Map<int, String>>{};
    var maxR = -1, maxC = -1;
    void put(int r, int c, String v) {
      if (v.isEmpty) return;
      (cells[r] ??= {})[c] = v;
      if (r > maxR) maxR = r;
      if (c > maxC) maxC = c;
    }

    final merged = <String>[];
    int? pendingR, pendingC;
    for (var k = start + 1; k < recs.length; k++) {
      final r = recs[k];
      final d = r.data;
      if (r.type == 0x000A) break; // EOF
      try {
        switch (r.type) {
          case 0x00FD: // LABELSST
            final i = _u32(d, 6);
            put(_u16(d, 0), _u16(d, 2), i < sst.length ? sst[i] : '');
          case 0x0204: // LABEL
            final cch = _u16(d, 6);
            put(_u16(d, 0), _u16(d, 2),
                biff8 ? _chars(d, 9, cch, d[8] & 1 != 0) : _decode8(Uint8List.sublistView(d, 8, 8 + cch), codepage));
          case 0x00D6: // RSTRING (BIFF5)
            final cch = _u16(d, 6);
            put(_u16(d, 0), _u16(d, 2), _decode8(Uint8List.sublistView(d, 8, 8 + cch), codepage));
          case 0x0203: // NUMBER
            put(_u16(d, 0), _u16(d, 2), num(_f64(d, 6), _u16(d, 4)));
          case 0x027E: // RK
            put(_u16(d, 0), _u16(d, 2), num(_rk(_u32(d, 6)), _u16(d, 4)));
          case 0x00BD: // MULRK
            final row = _u16(d, 0);
            final first = _u16(d, 2);
            final n = (d.length - 6) ~/ 6;
            for (var i = 0; i < n; i++) {
              final xf = _u16(d, 4 + i * 6);
              put(row, first + i, num(_rk(_u32(d, 6 + i * 6)), xf));
            }
          case 0x0205: // BOOLERR
            final v = d[6], isErr = d[7];
            put(_u16(d, 0), _u16(d, 2), isErr == 0 ? (v == 1 ? 'TRUE' : 'FALSE') : '#ERR');
          case 0x0006: // FORMULA: نعرض النتيجة المحفوظة
            final row = _u16(d, 0), col = _u16(d, 2), xf = _u16(d, 4);
            if (d[12] == 0xFF && d[13] == 0xFF) {
              switch (d[6]) {
                case 0: // نص بالسجل الجاي STRING
                  pendingR = row;
                  pendingC = col;
                case 1:
                  put(row, col, d[8] == 1 ? 'TRUE' : 'FALSE');
              }
            } else {
              put(row, col, num(_f64(d, 6), xf));
            }
          case 0x0207: // STRING (نتيجة معادلة نصية)
            if (pendingR != null) {
              final rd = _Reader(r);
              final cch = rd.u16();
              put(pendingR, pendingC!, biff8 ? rd.biff8String(cch: cch) : _decode8(Uint8List.sublistView(d, 2, 2 + cch), codepage));
              pendingR = null;
            }
          case 0x00E5: // MERGEDCELLS
            final n = _u16(d, 0);
            for (var i = 0; i < n; i++) {
              final o = 2 + i * 8;
              final r1 = _u16(d, o), r2 = _u16(d, o + 2), c1 = _u16(d, o + 4), c2 = _u16(d, o + 6);
              merged.add('${_col(c1)}${r1 + 1}:${_col(c2)}${r2 + 1}');
            }
        }
      } catch (_) {
        // سجل تالف: نتجاوزه بدل ما نوقف القراءة كلها
      }
    }
    final cols = maxC + 1;
    out.add(XlsxSheet(
      name: name,
      hidden: hidden,
      merged: merged,
      rows: List.generate(maxR + 1, (r) => List.generate(cols, (c) => cells[r]?[c] ?? '')),
    ));
  }
  return XlsxWorkbook(out);
}

String _col(int i) {
  var n = i + 1;
  final s = <int>[];
  while (n > 0) {
    final r = (n - 1) % 26;
    s.insert(0, 65 + r);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(s);
}

/// هل البايتات ملف أوفيس قديم بداخله جدول إكسل؟
bool isXlsBytes(Uint8List b) {
  try {
    return _Cfb(b).stream(['Workbook', 'Book']) != null;
  } catch (_) {
    return false;
  }
}
