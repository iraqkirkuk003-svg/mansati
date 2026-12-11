import 'dart:typed_data';

/// تعديل ملف إكسل قديم (.xls، BIFF8) بمكانه: نفس الملف بكل تنسيقه (خطوط، ألوان، حدود،
/// عرض الأعمدة، الدمج، من اليمين لليسار...) وبس الخلايا المطلوبة تتغير وتتظلل.
///
/// الطريقة: نقرا "الملف المركب" (OLE2)، نعدل سجلات الخلايا بمجرى Workbook، نضيف تنسيقات
/// مظللة (XF) منسوخة من تنسيق كل خلية، ونرجع نكتب الملف المركب بنفس مدخلاته.

/// تعديل خلية: [value] = null يعني تظليل بس (القيمة تبقى).
class XlsCellEdit {
  XlsCellEdit({required this.sheet, required this.row, required this.col, this.value, this.number});
  final int sheet;
  final int row;
  final int col;
  final String? value;

  /// إذا القيمة رقم والخلية الأصلية رقم: تنكتب رقم.
  final double? number;
}

const _free = 0xFFFFFFFF, _end = 0xFFFFFFFE, _fatSect = 0xFFFFFFFD, _difSect = 0xFFFFFFFC;

int _u16(List<int> b, int o) => b[o] | (b[o + 1] << 8);
int _u32(List<int> b, int o) => (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) & 0xFFFFFFFF;
void _p16(List<int> b, int o, int v) {
  b[o] = v & 0xFF;
  b[o + 1] = (v >> 8) & 0xFF;
}

void _p32(List<int> b, int o, int v) {
  for (var i = 0; i < 4; i++) {
    b[o + i] = (v >> (8 * i)) & 0xFF;
  }
}

void _p64(List<int> b, int o, int v) {
  _p32(b, o, v & 0xFFFFFFFF);
  _p32(b, o + 4, 0);
}

// ======================= قراءة الملف المركب =======================
class _CfbIn {
  _CfbIn(this.b) {
    if (b.length < 512 || b[0] != 0xD0 || b[1] != 0xCF || b[2] != 0x11 || b[3] != 0xE0) {
      throw const FormatException('ليس ملف إكسل قديماً');
    }
    ss = 1 << _u16(b, 30);
    mss = 1 << _u16(b, 32);
    final nfat = _u32(b, 44);
    final dirStart = _u32(b, 48);
    cutoff = _u32(b, 56);
    final miniFatStart = _u32(b, 60);
    var difat = _u32(b, 68);
    final fats = <int>[];
    for (var i = 0; i < 109 && fats.length < nfat; i++) {
      final s = _u32(b, 76 + i * 4);
      if (s < 0xFFFFFFFA) fats.add(s);
    }
    var guard = 0;
    while (fats.length < nfat && difat < 0xFFFFFFFA && guard++ < 100000) {
      final off = (difat + 1) * ss;
      final per = ss ~/ 4 - 1;
      for (var i = 0; i < per && fats.length < nfat; i++) {
        final s = _u32(b, off + i * 4);
        if (s < 0xFFFFFFFA) fats.add(s);
      }
      difat = _u32(b, off + per * 4);
    }
    for (final s in fats) {
      final off = (s + 1) * ss;
      for (var i = 0; i < ss ~/ 4; i++) {
        fat.add(off + i * 4 + 4 <= b.length ? _u32(b, off + i * 4) : _free);
      }
    }
    final d = _chain(dirStart);
    for (var i = 0; i + 128 <= d.length; i += 128) {
      entries.add(Uint8List.fromList(d.sublist(i, i + 128)));
    }
    if (entries.isEmpty) throw const FormatException('ملف مركب بدون مدخلات');
    final root = entries.first;
    final ms = _chain(_u32(root, 116));
    final msLen = _u32(root, 120);
    ministream = ms.length > msLen ? ms.sublist(0, msLen) : ms;
    if (miniFatStart < 0xFFFFFFFA) {
      final mf = _chain(miniFatStart);
      for (var i = 0; i + 4 <= mf.length; i += 4) {
        minifat.add(_u32(mf, i));
      }
    }
  }

  final Uint8List b;
  late final int ss, mss, cutoff;
  final fat = <int>[];
  final minifat = <int>[];
  final entries = <Uint8List>[];
  late final Uint8List ministream;

  Uint8List _chain(int start) {
    final out = BytesBuilder(copy: false);
    var s = start, seen = 0;
    while (s < 0xFFFFFFFA && seen <= fat.length) {
      final off = (s + 1) * ss;
      if (off + ss > b.length) throw const FormatException('ملف مركّب ناقص');
      out.add(Uint8List.sublistView(b, off, off + ss));
      if (s >= fat.length) break;
      s = fat[s];
      seen++;
    }
    return out.takeBytes();
  }

  static String name(Uint8List e) {
    final n = _u16(e, 64);
    final units = <int>[for (var k = 0; k + 1 < n - 2 && k < 64; k += 2) _u16(e, k)];
    return String.fromCharCodes(units);
  }

  Uint8List stream(Uint8List e) {
    final start = _u32(e, 116);
    final size = _u32(e, 120);
    if (size < cutoff) {
      final out = BytesBuilder(copy: false);
      var s = start, seen = 0;
      while (s < 0xFFFFFFFA && seen <= minifat.length) {
        final off = s * mss;
        if (off + mss > ministream.length) break;
        out.add(Uint8List.sublistView(ministream, off, off + mss));
        if (s >= minifat.length) break;
        s = minifat[s];
        seen++;
      }
      final all = out.takeBytes();
      return all.length > size ? all.sublist(0, size) : all;
    }
    final all = _chain(start);
    return all.length > size ? all.sublist(0, size) : all;
  }
}

// ======================= كتابة الملف المركب =======================
/// يكتب ملف مركب بقطاعات 512 بايت بنفس شجرة المدخلات، والمجاري بالبيانات الجديدة.
Uint8List _writeCfb(List<Uint8List> src, Map<int, Uint8List> streams) {
  const ss = 512, mss = 64, cut = 4096;
  final entries = [for (final e in src) Uint8List.fromList(e)];
  final big = <int, Uint8List>{}, mini = <int, Uint8List>{};
  for (final e in streams.entries) {
    (e.value.length >= cut ? big : mini)[e.key] = e.value;
  }
  final ministream = BytesBuilder();
  final minifat = <int>[];
  for (final i in (mini.keys.toList()..sort())) {
    final data = mini[i]!;
    final n = (data.length + mss - 1) ~/ mss;
    final start = n == 0 ? _end : ministream.length ~/ mss;
    for (var k = 0; k < n; k++) {
      minifat.add(k < n - 1 ? start + k + 1 : _end);
    }
    ministream.add(data);
    ministream.add(Uint8List(n * mss - data.length));
    _p32(entries[i], 116, start);
    _p64(entries[i], 120, data.length);
  }
  final ms = ministream.takeBytes();
  int secs(int n) => (n + ss - 1) ~/ ss;
  final layout = <(Object, int)>[('dir', secs(entries.length * 128))];
  if (minifat.isNotEmpty) layout.add(('minifat', secs(minifat.length * 4)));
  if (ms.isNotEmpty) layout.add(('ministream', secs(ms.length)));
  for (final i in (big.keys.toList()..sort())) {
    layout.add((i, secs(big[i]!.length)));
  }
  final dataSecs = layout.fold<int>(0, (a, l) => a + l.$2);
  var nfat = 1, ndifat = 0;
  while (true) {
    ndifat = nfat <= 109 ? 0 : (nfat - 109 + 126) ~/ 127;
    if (nfat * 128 >= dataSecs + nfat + ndifat) break;
    nfat++;
  }
  final fat = List<int>.filled(nfat * 128, _free);
  final starts = <Object, int>{};
  var pos = 0;
  for (final (key, n) in layout) {
    starts[key] = n == 0 ? _end : pos;
    for (var k = 0; k < n; k++) {
      fat[pos + k] = k < n - 1 ? pos + k + 1 : _end;
    }
    pos += n;
  }
  final fatStart = pos;
  for (var k = 0; k < nfat; k++) {
    fat[fatStart + k] = _fatSect;
  }
  pos += nfat;
  final difatStart = pos;
  for (var k = 0; k < ndifat; k++) {
    fat[difatStart + k] = _difSect;
  }
  for (final i in big.keys) {
    _p32(entries[i], 116, starts[i]!);
    _p64(entries[i], 120, big[i]!.length);
  }
  _p32(entries[0], 116, ms.isEmpty ? _end : starts['ministream']!);
  _p64(entries[0], 120, ms.length);

  final h = Uint8List(512);
  h.setAll(0, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
  _p16(h, 24, 0x3E);
  _p16(h, 26, 3);
  _p16(h, 28, 0xFFFE);
  _p16(h, 30, 9);
  _p16(h, 32, 6);
  _p32(h, 44, nfat);
  _p32(h, 48, starts['dir']!);
  _p32(h, 56, cut);
  _p32(h, 60, minifat.isEmpty ? _end : starts['minifat']!);
  _p32(h, 64, minifat.isEmpty ? 0 : secs(minifat.length * 4));
  _p32(h, 68, ndifat == 0 ? _end : difatStart);
  _p32(h, 72, ndifat);
  for (var k = 0; k < 109; k++) {
    _p32(h, 76 + k * 4, k < nfat ? fatStart + k : _free);
  }
  final out = BytesBuilder();
  out.add(h);
  void pad(List<int> b) {
    out.add(b);
    final r = (-b.length) % ss;
    if (r != 0) out.add(Uint8List(r));
  }

  for (final (key, _) in layout) {
    if (key == 'dir') {
      final d = BytesBuilder();
      for (final e in entries) {
        d.add(e);
      }
      final empty = Uint8List(128);
      _p32(empty, 68, _free);
      _p32(empty, 72, _free);
      _p32(empty, 76, _free);
      while (d.length % ss != 0) {
        d.add(empty);
      }
      out.add(d.takeBytes());
    } else if (key == 'minifat') {
      final m = Uint8List(minifat.length * 4);
      for (var k = 0; k < minifat.length; k++) {
        _p32(m, k * 4, minifat[k]);
      }
      pad(m);
    } else if (key == 'ministream') {
      pad(ms);
    } else {
      pad(big[key]!);
    }
  }
  final fb = Uint8List(fat.length * 4);
  for (var k = 0; k < fat.length; k++) {
    _p32(fb, k * 4, fat[k]);
  }
  out.add(fb);
  for (var d = 0; d < ndifat; d++) {
    final blk = Uint8List(512);
    for (var k = 0; k < 127; k++) {
      final idx = 109 + d * 127 + k;
      _p32(blk, k * 4, idx < nfat ? fatStart + idx : _free);
    }
    _p32(blk, 508, d < ndifat - 1 ? difatStart + d + 1 : _end);
    out.add(blk);
  }
  return out.takeBytes();
}

// ======================= BIFF8 =======================
class _Rec {
  _Rec(this.type, this.data);
  int type;
  Uint8List data;
  int get size => 4 + data.length;
}

const _cellTypes = {0x00FD, 0x0204, 0x00D6, 0x0203, 0x027E, 0x0205, 0x0201, 0x0006};
const _rkMulti = 0x00BD, _blankMulti = 0x00BE;

/// اللون الأصفر بلوحة الألوان الافتراضية للإكسل القديم.
const _defaultYellow = 13;

/// يعدل ملف xls بمكانه. يرمي خطأ إذا الملف مو BIFF8 أو مشفّر (وقتها نطلع xlsx بداله).
/// [rightToLeft] (اختياري) يقلب اتجاه كل الأوراق.
Uint8List editXlsInPlace(Uint8List bytes, List<XlsCellEdit> edits, {bool highlight = true, bool? rightToLeft}) {
  final cfb = _CfbIn(bytes);
  var wbi = -1;
  for (var i = 0; i < cfb.entries.length; i++) {
    final n = _CfbIn.name(cfb.entries[i]).toLowerCase();
    if (cfb.entries[i][66] == 2 && (n == 'workbook' || n == 'book')) {
      wbi = i;
      break;
    }
  }
  if (wbi < 0) throw const FormatException('لا يحتوي على مجرى Workbook');
  final wb = cfb.stream(cfb.entries[wbi]);

  // السجلات مقسومة على المجاري الفرعية (BOF ... EOF)
  final subs = <List<_Rec>>[];
  var cur = <_Rec>[];
  var p = 0;
  while (p + 4 <= wb.length) {
    final t = _u16(wb, p), n = _u16(wb, p + 2);
    if (p + 4 + n > wb.length) break;
    cur.add(_Rec(t, Uint8List.fromList(wb.sublist(p + 4, p + 4 + n))));
    p += 4 + n;
    if (t == 0x000A) {
      subs.add(cur);
      cur = [];
    }
  }
  if (cur.isNotEmpty && cur.any((r) => r.type != 0)) subs.add(cur);
  if (subs.isEmpty) throw const FormatException('Workbook فارغ');
  var glob = subs.first;
  if (glob.first.type != 0x0809 || glob.first.data.length < 2 || _u16(glob.first.data, 0) != 0x0600) {
    throw const FormatException('ليس بصيغة BIFF8');
  }
  if (glob.any((r) => r.type == 0x002F)) throw const FormatException('الملف مشفّر');

  // موقع كل مجرى فرعي بالأصل، وربط أوراق BOUNDSHEET بيها
  final subOff = <int>[];
  p = 0;
  for (final s in subs) {
    subOff.add(p);
    for (final r in s) {
      p += r.size;
    }
  }
  final offToSub = {for (var k = 0; k < subOff.length; k++) subOff[k]: k};
  final sheetSub = [
    for (final r in glob)
      if (r.type == 0x0085) offToSub[_u32(r.data, 0)],
  ];

  // رقم الأصفر باللوحة (إذا الملف غيّر اللوحة)
  var yellow = _defaultYellow;
  for (final r in glob) {
    if (r.type == 0x0092 && r.data.length >= 2) {
      final n = _u16(r.data, 0);
      var found = -1;
      for (var k = 0; k < n && 2 + k * 4 + 3 <= r.data.length; k++) {
        final c = r.data.sublist(2 + k * 4, 5 + k * 4);
        if (c[0] == 0xFF && c[1] == 0xFF && c[2] == 0x00) {
          found = 8 + k;
          break;
        }
      }
      if (found >= 0) yellow = found;
    }
  }

  final xfIdx = [for (var k = 0; k < glob.length; k++) if (glob[k].type == 0x00E0) k];
  if (xfIdx.isEmpty) throw const FormatException('لا يحتوي على تنسيقات');
  final nxf = xfIdx.length;
  final cloned = <int, int>{};
  final newXfs = <Uint8List>[];
  int hl(int ix) {
    if (!highlight) return ix;
    final have = cloned[ix];
    if (have != null) return have;
    final srcIx = ix < nxf ? ix : (nxf > 15 ? 15 : 0);
    final d = Uint8List.fromList(glob[xfIdx[srcIx]].data);
    if (d.length < 20) return ix;
    var v = _u32(d, 14);
    v = (v & ~(0x3F << 26)) | (1 << 26); // نقش صلب
    _p32(d, 14, v);
    var w = _u16(d, 18);
    w = (w & ~0x3FFF) | yellow | (0x41 << 7);
    _p16(d, 18, w);
    if (_u16(d, 4) & 0x0004 == 0) d[9] |= 0x40;
    final id = nxf + newXfs.length;
    if (id >= 4050) return ix; // حد الإكسل للتنسيقات
    cloned[ix] = id;
    newXfs.add(d);
    return id;
  }

  final bySheet = <int, Map<int, XlsCellEdit>>{};
  for (final e in edits) {
    (bySheet[e.sheet] ??= {})[e.row * 65536 + e.col] = e;
  }
  final newSubs = [...subs];
  for (final e in bySheet.entries) {
    if (e.key >= sheetSub.length) continue;
    final k = sheetSub[e.key];
    if (k == null) continue;
    newSubs[k] = _editSheet(subs[k], e.value, hl);
  }
  if (newXfs.isNotEmpty) {
    final last = xfIdx.last;
    glob = [...glob.sublist(0, last + 1), for (final d in newXfs) _Rec(0x00E0, d), ...glob.sublist(last + 1)];
  }
  newSubs[0] = glob;
  // INDEX و DBCELL مجرد مواقع مساعدة: نشيلها والإكسل يرجع يحسبها
  for (var k = 1; k < newSubs.length; k++) {
    newSubs[k] = [for (final r in newSubs[k]) if (r.type != 0x020B && r.type != 0x00D7) r];
    if (rightToLeft != null) {
      for (final r in newSubs[k]) {
        if (r.type == 0x023E && r.data.length >= 2) {
          final g = _u16(r.data, 0);
          _p16(r.data, 0, rightToLeft ? g | 0x0040 : g & ~0x0040);
        }
      }
    }
  }
  int size(List<_Rec> s) => s.fold(0, (a, r) => a + r.size);
  int? oldSst;
  p = 0;
  for (final r in subs.first) {
    if (r.type == 0x00FC) oldSst = p;
    p += r.size;
  }
  final pos = <int>[0];
  for (var k = 0; k < newSubs.length - 1; k++) {
    pos.add(pos.last + size(newSubs[k]));
  }
  var bsk = 0;
  int? newSst;
  p = 0;
  for (final r in glob) {
    if (r.type == 0x0085) {
      final k = bsk < sheetSub.length ? sheetSub[bsk] : null;
      bsk++;
      if (k != null) _p32(r.data, 0, pos[k]);
    }
    if (r.type == 0x00FC) newSst = p;
    p += r.size;
  }
  if (oldSst != null && newSst != null && newSst != oldSst) {
    final delta = newSst - oldSst;
    for (final r in glob) {
      if (r.type != 0x00FF) continue;
      for (var q = 2; q + 8 <= r.data.length; q += 8) {
        _p32(r.data, q, _u32(r.data, q) + delta);
      }
    }
  }
  final ob = BytesBuilder();
  for (final s in newSubs) {
    for (final r in s) {
      final h = Uint8List(4);
      _p16(h, 0, r.type);
      _p16(h, 2, r.data.length);
      ob.add(h);
      ob.add(r.data);
    }
  }
  var out = ob.takeBytes();
  if (out.length < 4096) out = Uint8List(4096)..setAll(0, out);
  final streams = <int, Uint8List>{};
  for (var i = 0; i < cfb.entries.length; i++) {
    if (cfb.entries[i][66] == 2) streams[i] = i == wbi ? out : cfb.stream(cfb.entries[i]);
  }
  return _writeCfb(cfb.entries, streams);
}

List<_Rec> _editSheet(List<_Rec> sub, Map<int, XlsCellEdit> emap, int Function(int) hl) {
  final out = <_Rec>[];
  final done = <int>{};
  var skipString = false;
  for (final r in sub) {
    if (skipString) {
      skipString = false;
      if (r.type == 0x0207) continue;
    }
    final d = r.data;
    if ((r.type == _rkMulti || r.type == _blankMulti) && d.length >= 6) {
      final row = _u16(d, 0), c0 = _u16(d, 2), c1 = _u16(d, d.length - 2);
      var hit = false;
      for (var c = c0; c <= c1; c++) {
        if (emap.containsKey(row * 65536 + c)) hit = true;
      }
      if (hit) {
        // نفكها لخلايا مفردة حتى نعدل وحدة بيها
        for (var c = c0; c <= c1; c++) {
          late _Rec one;
          if (r.type == _rkMulti) {
            final o = 4 + (c - c0) * 6;
            final x = Uint8List(10);
            _p16(x, 0, row);
            _p16(x, 2, c);
            x.setRange(4, 10, d.sublist(o, o + 6));
            one = _Rec(0x027E, x);
          } else {
            final o = 4 + (c - c0) * 2;
            final x = Uint8List(6);
            _p16(x, 0, row);
            _p16(x, 2, c);
            x.setRange(4, 6, d.sublist(o, o + 2));
            one = _Rec(0x0201, x);
          }
          out.add(_apply(one, emap[row * 65536 + c], hl, done));
        }
        continue;
      }
    }
    if (_cellTypes.contains(r.type) && d.length >= 6) {
      final e = emap[_u16(d, 0) * 65536 + _u16(d, 2)];
      if (e != null) {
        final r2 = _apply(r, e, hl, done);
        if (r.type == 0x0006 && r2.type != 0x0006) skipString = true;
        out.add(r2);
        continue;
      }
    }
    out.add(r);
  }
  final missing = [
    for (final k in (emap.keys.toList()..sort()))
      if (!done.contains(k) && emap[k]!.value != null) emap[k]!,
  ];
  return missing.isEmpty ? out : _insert(out, missing, hl);
}

_Rec _apply(_Rec r, XlsCellEdit? e, int Function(int) hl, Set<int> done) {
  if (e == null) return r;
  final d = r.data;
  final row = _u16(d, 0), col = _u16(d, 2), xf = _u16(d, 4);
  done.add(row * 65536 + col);
  final nx = hl(xf);
  if (e.value == null) {
    final x = Uint8List.fromList(d);
    _p16(x, 4, nx);
    return _Rec(r.type, x);
  }
  if (e.number != null && (r.type == 0x0203 || r.type == 0x027E || r.type == 0x0006)) {
    final x = Uint8List(14);
    _p16(x, 0, row);
    _p16(x, 2, col);
    _p16(x, 4, nx);
    ByteData.sublistView(x).setFloat64(6, e.number!, Endian.little);
    return _Rec(0x0203, x);
  }
  return _label(row, col, nx, e.value!);
}

_Rec _label(int row, int col, int xf, String s) {
  // نص بترميز UTF-16 (حد الخلية بالإكسل القديم 255 حرف بهذا السجل)
  final units = s.length > 255 ? s.substring(0, 255).codeUnits : s.codeUnits;
  final x = Uint8List(9 + units.length * 2);
  _p16(x, 0, row);
  _p16(x, 2, col);
  _p16(x, 4, xf);
  _p16(x, 6, units.length);
  x[8] = 1;
  for (var k = 0; k < units.length; k++) {
    _p16(x, 9 + k * 2, units[k]);
  }
  return _Rec(0x0204, x);
}

List<_Rec> _insert(List<_Rec> out, List<XlsCellEdit> missing, int Function(int) hl) {
  int? key(_Rec r) =>
      (_cellTypes.contains(r.type) || r.type == _rkMulti || r.type == _blankMulti) && r.data.length >= 4
          ? _u16(r.data, 0) * 65536 + _u16(r.data, 2)
          : null;
  final res = <_Rec>[];
  var mi = 0;
  var seenCell = false;
  _Rec make(XlsCellEdit e) => _label(e.row, e.col, hl(15), e.value!);
  for (final r in out) {
    final k = key(r);
    if (k != null) {
      seenCell = true;
      while (mi < missing.length && missing[mi].row * 65536 + missing[mi].col < k) {
        res.add(make(missing[mi++]));
      }
    } else if (r.type == 0x000A || (seenCell && (r.type == 0x023E || r.type == 0x00E5 || r.type == 0x01B0))) {
      while (mi < missing.length) {
        res.add(make(missing[mi++]));
      }
    }
    res.add(r);
  }
  for (final r in res) {
    if (r.type == 0x0200 && r.data.length >= 12) {
      var r0 = _u32(r.data, 0), r1 = _u32(r.data, 4), c0 = _u16(r.data, 8), c1 = _u16(r.data, 10);
      for (final e in missing) {
        if (e.row < r0) r0 = e.row;
        if (e.row + 1 > r1) r1 = e.row + 1;
        if (e.col < c0) c0 = e.col;
        if (e.col + 1 > c1) c1 = e.col + 1;
      }
      _p32(r.data, 0, r0);
      _p32(r.data, 4, r1);
      _p16(r.data, 8, c0);
      _p16(r.data, 10, c1);
    }
  }
  return res;
}
