import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;
import 'package:pointycastle/export.dart' as pc;

/// حماية PDF بكلمة مرور (AES-256، المعيار R6 من PDF 2.0): كل النصوص والمحتوى يُشفَّر،
/// ولا يُفتح الملف إلا بكلمة المرور، في أي برنامج قراءة PDF.
/// يعيد كتابة الملف كاملاً: يفك «حاويات الكائنات» (ObjStm) ويكتب جدول xref عادياً.
class PdfCryptError implements Exception {
  const PdfCryptError(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------- قراءة كائنات PDF ----------------

class _Name {
  const _Name(this.raw);
  final String raw; // مع «/» وكما هو مكتوب (latin1)
}

class _Ref {
  const _Ref(this.n, this.g);
  final int n, g;
}

class _Str {
  const _Str(this.b);
  final Uint8List b;
}

class _Num {
  const _Num(this.t);
  final String t;
}

class _Kw {
  const _Kw(this.t);
  final String t;
}

class _Obj {
  _Obj(this.num, this.val, [this.stream]);
  final int num;
  final Object val;
  Object? stream; // Uint8List، أو (بداية، نهاية) قبل حل الطول
  bool fromStm = false;
}

bool _ws(int c) => c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A || c == 0x0C || c == 0x00;
bool _delim(int c) => c == 0x28 || c == 0x29 || c == 0x3C || c == 0x3E || c == 0x5B || c == 0x5D || c == 0x7B || c == 0x7D || c == 0x2F || c == 0x25;
bool _digit(int c) => c >= 0x30 && c <= 0x39;

bool _startsWith(Uint8List d, String s, int p) {
  if (p + s.length > d.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (d[p + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

int _find(Uint8List d, String s, int from) {
  final f = s.codeUnitAt(0);
  for (var i = from; i <= d.length - s.length; i++) {
    if (d[i] == f && _startsWith(d, s, i)) return i;
  }
  return -1;
}

int _skipWs(Uint8List d, int p) {
  while (p < d.length && _ws(d[p])) {
    p++;
  }
  return p;
}

final _intRe = RegExp(r'^[+-]?\d+$');
final _uintRe = RegExp(r'^\d+$');
final _realRe = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)$');

class _Lexer {
  _Lexer(this.d, [this.p = 0]);
  final Uint8List d;
  int p;

  void ws() {
    while (p < d.length) {
      final ch = d[p];
      if (_ws(ch)) {
        p++;
      } else if (ch == 0x25) {
        while (p < d.length && d[p] != 0x0D && d[p] != 0x0A) {
          p++;
        }
      } else {
        break;
      }
    }
  }

  String _token() {
    final st = p;
    while (p < d.length && !_ws(d[p]) && !_delim(d[p])) {
      p++;
    }
    return latin1.decode(d.sublist(st, p));
  }

  Object value() {
    ws();
    if (p >= d.length) throw const PdfCryptError('نهاية غير متوقعة للملف');
    final ch = d[p];
    if (ch == 0x2F) {
      final st = p;
      p++;
      while (p < d.length && !_ws(d[p]) && !_delim(d[p])) {
        p++;
      }
      return _Name(latin1.decode(d.sublist(st, p)));
    }
    if (ch == 0x28) return _lit();
    if (ch == 0x3C) {
      if (p + 1 < d.length && d[p + 1] == 0x3C) {
        p += 2;
        final r = <String, Object>{};
        while (true) {
          ws();
          if (p + 1 >= d.length) throw const PdfCryptError('قاموس غير مكتمل');
          if (d[p] == 0x3E && d[p + 1] == 0x3E) {
            p += 2;
            return r;
          }
          final k = value();
          if (k is! _Name) throw const PdfCryptError('مفتاح قاموس غير صالح');
          r[k.raw] = value();
        }
      }
      return _hex();
    }
    if (ch == 0x5B) {
      p++;
      final a = <Object>[];
      while (true) {
        ws();
        if (p >= d.length) throw const PdfCryptError('مصفوفة غير مكتملة');
        if (d[p] == 0x5D) {
          p++;
          return a;
        }
        a.add(value());
      }
    }
    final st = p;
    final t = _token();
    if (t.isEmpty) throw PdfCryptError('رمز غير مفهوم عند $st');
    if (_intRe.hasMatch(t)) {
      // ربما مرجع: «رقم رقم R»
      final save = p;
      if (_uintRe.hasMatch(t)) {
        ws();
        final gs = p;
        while (p < d.length && _digit(d[p])) {
          p++;
        }
        if (p > gs) {
          final g = int.parse(latin1.decode(d.sublist(gs, p)));
          ws();
          if (p < d.length && d[p] == 0x52 && (p + 1 >= d.length || _ws(d[p + 1]) || _delim(d[p + 1]))) {
            p++;
            return _Ref(int.parse(t), g);
          }
        }
      }
      p = save;
      return _Num(t);
    }
    if (_realRe.hasMatch(t)) return _Num(t);
    return _Kw(t);
  }

  _Str _lit() {
    p++;
    var depth = 1;
    final out = BytesBuilder(copy: false);
    while (true) {
      if (p >= d.length) throw const PdfCryptError('نص غير مكتمل');
      final ch = d[p++];
      if (ch == 0x5C) {
        final e = d[p++];
        const esc = {0x6E: 10, 0x72: 13, 0x74: 9, 0x62: 8, 0x66: 12, 0x28: 0x28, 0x29: 0x29, 0x5C: 0x5C};
        if (esc.containsKey(e)) {
          out.addByte(esc[e]!);
        } else if (e >= 0x30 && e <= 0x37) {
          var v = e - 0x30;
          for (var k = 0; k < 2; k++) {
            if (d[p] >= 0x30 && d[p] <= 0x37) {
              v = v * 8 + d[p] - 0x30;
              p++;
            } else {
              break;
            }
          }
          out.addByte(v & 0xFF);
        } else if (e == 0x0D) {
          if (d[p] == 0x0A) p++;
        } else if (e == 0x0A) {
          // سطر مكسور داخل النص
        } else {
          out.addByte(e);
        }
      } else if (ch == 0x28) {
        depth++;
        out.addByte(ch);
      } else if (ch == 0x29) {
        depth--;
        if (depth == 0) return _Str(out.takeBytes());
        out.addByte(ch);
      } else {
        out.addByte(ch);
      }
    }
  }

  _Str _hex() {
    p++;
    final h = StringBuffer();
    while (p < d.length && d[p] != 0x3E) {
      if (!_ws(d[p])) h.writeCharCode(d[p]);
      p++;
    }
    p++;
    var s = h.toString();
    if (s.length.isOdd) s += '0';
    final b = Uint8List(s.length ~/ 2);
    for (var i = 0; i < b.length; i++) {
      final v = int.tryParse(s.substring(i * 2, i * 2 + 2), radix: 16);
      if (v == null) throw const PdfCryptError('نص سداسي غير صالح');
      b[i] = v;
    }
    return _Str(b);
  }
}

final _objHead = RegExp(r'^(\d+)\s+(\d+)\s+obj');

({Map<int, _Obj> objs, Map<String, Object> trailer}) _parse(Uint8List data) {
  final objs = <int, _Obj>{};
  final trailer = <String, Object>{};
  final lx = _Lexer(data);
  final n = data.length;
  while (true) {
    lx.ws();
    if (lx.p >= n) break;
    final ch = data[lx.p];
    if (_digit(ch)) {
      final window = latin1.decode(data.sublist(lx.p, math.min(n, lx.p + 40)));
      final m = _objHead.firstMatch(window);
      if (m != null) {
        lx.p += m.end;
        final id = int.parse(m.group(1)!);
        final v = lx.value();
        lx.ws();
        Object? stream;
        if (_startsWith(data, 'stream', lx.p)) {
          var p = lx.p + 6;
          if (p + 1 < n && data[p] == 0x0D && data[p + 1] == 0x0A) {
            p += 2;
          } else if (p < n && (data[p] == 0x0A || data[p] == 0x0D)) {
            p += 1;
          }
          final len = v is Map<String, Object> ? v['/Length'] : null;
          final ln = len is _Num ? int.tryParse(len.t) : null;
          if (ln != null && p + ln <= n && _startsWith(data, 'endstream', _skipWs(data, p + ln))) {
            stream = Uint8List.sublistView(data, p, p + ln);
            lx.p = _skipWs(data, p + ln) + 9;
          } else {
            final e = _find(data, 'endstream', p);
            if (e < 0) throw const PdfCryptError('ملف PDF تالف (stream بلا نهاية)');
            stream = (p, e);
            lx.p = e + 9;
          }
          lx.ws();
        }
        if (_startsWith(data, 'endobj', lx.p)) lx.p += 6;
        objs[id] = _Obj(id, v, stream);
        continue;
      }
    }
    if (_startsWith(data, 'xref', lx.p)) {
      final t = _find(data, 'trailer', lx.p);
      if (t < 0) {
        lx.p = n;
        break;
      }
      lx.p = t + 7;
      final tr = lx.value();
      if (tr is Map<String, Object>) trailer.addAll(tr);
      continue;
    }
    if (_startsWith(data, 'startxref', lx.p)) {
      lx.p += 9;
      lx.ws();
      while (lx.p < n && _digit(data[lx.p])) {
        lx.p++;
      }
      continue;
    }
    lx.p++;
  }
  // الأطوال غير المباشرة (/Length 12 0 R)
  for (final o in objs.values) {
    final s = o.stream;
    if (s is (int, int)) {
      final (p, e) = s;
      final len = (o.val as Map<String, Object>)['/Length'];
      int? ln;
      if (len is _Ref) {
        final lv = objs[len.n]?.val;
        if (lv is _Num) ln = int.tryParse(lv.t);
      }
      if (ln != null && p + ln <= e) {
        o.stream = Uint8List.sublistView(data, p, p + ln);
      } else {
        var q = e;
        if (q - 2 >= p && data[q - 2] == 0x0D && data[q - 1] == 0x0A) {
          q -= 2;
        } else if (q - 1 >= p && (data[q - 1] == 0x0A || data[q - 1] == 0x0D)) {
          q -= 1;
        }
        o.stream = Uint8List.sublistView(data, p, q);
      }
    }
  }
  return (objs: objs, trailer: trailer);
}

String? _nm(Object? v) => v is _Name ? v.raw : null;

Uint8List _decode(Map<String, Object> d, Uint8List data) {
  final f = d['/Filter'];
  final list = f is _Name ? [f] : (f is List ? f : const []);
  var out = data;
  for (final x in list) {
    if (x is _Name && x.raw == '/FlateDecode') {
      out = Uint8List.fromList(ZLibCodec().decode(out));
    } else {
      throw PdfCryptError('نوع ضغط غير مدعوم داخل الملف (${x is _Name ? x.raw : x})');
    }
  }
  return out;
}

bool _isType(_Obj o, String t) => o.val is Map<String, Object> && _nm((o.val as Map<String, Object>)['/Type']) == t;

void _expandObjStm(Map<int, _Obj> objs) {
  for (final o in objs.values.toList()) {
    if (!_isType(o, '/ObjStm')) continue;
    final v = o.val as Map<String, Object>;
    final raw = _decode(v, o.stream as Uint8List);
    final count = int.parse((v['/N'] as _Num).t), first = int.parse((v['/First'] as _Num).t);
    final hl = _Lexer(raw);
    final pairs = <(int, int)>[];
    for (var i = 0; i < count; i++) {
      final a = hl.value(), b = hl.value();
      pairs.add((int.parse((a as _Num).t), int.parse((b as _Num).t)));
    }
    for (final (id, off) in pairs) {
      final cur = objs[id];
      if (cur != null && cur.stream != null) continue;
      if (cur != null && !identical(cur, o) && !cur.fromStm) continue;
      objs[id] = _Obj(id, _Lexer(raw, first + off).value())..fromStm = true;
    }
    objs.remove(o.num);
  }
  objs.removeWhere((_, o) => _isType(o, '/XRef'));
}

// ---------------- AES-256 (R6) ----------------

Uint8List _aesCbc(Uint8List key, Uint8List iv, Uint8List data) {
  final cbc = pc.CBCBlockCipher(pc.AESEngine())..init(true, pc.ParametersWithIV(pc.KeyParameter(key), iv));
  final out = Uint8List(data.length);
  for (var off = 0; off < data.length; off += 16) {
    cbc.processBlock(data, off, out, off);
  }
  return out;
}

Uint8List _aesEcb(Uint8List key, Uint8List data) {
  final e = pc.AESEngine()..init(true, pc.KeyParameter(key));
  final out = Uint8List(data.length);
  for (var off = 0; off < data.length; off += 16) {
    e.processBlock(data, off, out, off);
  }
  return out;
}

Uint8List _cat(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.takeBytes();
}

/// الخوارزمية 2.B من معيار PDF 2.0.
Uint8List _hash2b(Uint8List pwd, Uint8List salt, Uint8List udata) {
  var k = Uint8List.fromList(c.sha256.convert(_cat([pwd, salt, udata])).bytes);
  var i = 0;
  while (true) {
    final one = _cat([pwd, k, udata]);
    final k1 = Uint8List(one.length * 64);
    for (var r = 0; r < 64; r++) {
      k1.setRange(r * one.length, (r + 1) * one.length, one);
    }
    final e = _aesCbc(Uint8List.sublistView(k, 0, 16), Uint8List.sublistView(k, 16, 32), k1);
    var sum = 0;
    for (var j = 0; j < 16; j++) {
      sum += e[j];
    }
    final h = switch (sum % 3) { 0 => c.sha256, 1 => c.sha384, _ => c.sha512 };
    k = Uint8List.fromList(h.convert(e).bytes);
    i++;
    if (i >= 64 && e[e.length - 1] <= i - 32) break;
  }
  return Uint8List.sublistView(k, 0, 32);
}

/// صلاحيات القارئ (البتات 3 طباعة، 4 تعديل، 5 نسخ، 6 تعليقات، 9 تعبئة، 10 وصول، 11 تجميع، 12 طباعة عالية).
int pdfPermissions({bool print = true, bool copy = true, bool modify = true}) {
  var p = 0xFFFFFFFC; // الكل مسموح (بتّا 1 و2 صفر)
  if (!print) p &= ~((1 << 2) | (1 << 11));
  if (!modify) p &= ~((1 << 3) | (1 << 5) | (1 << 8) | (1 << 10));
  if (!copy) p &= ~((1 << 4) | (1 << 9));
  return p.toSigned(32);
}

/// يشفّر ملف PDF غير محمي بكلمة مرور. [ownerPassword] لصلاحيات التعديل (إذا فارغة تُولَّد عشوائياً).
/// [random] للفحص فقط.
Uint8List encryptPdf(Uint8List source, String userPassword,
    {String? ownerPassword, int? permissions, Uint8List Function(int n)? random}) {
  if (userPassword.isEmpty) throw const PdfCryptError('اكتب كلمة المرور');
  final sec = math.Random.secure();
  Uint8List rnd(int n) => random?.call(n) ?? Uint8List.fromList(List.generate(n, (_) => sec.nextInt(256)));
  final perms = permissions ?? pdfPermissions();
  final parsed = _parse(source);
  final objs = parsed.objs, trailer = parsed.trailer;
  if (trailer.containsKey('/Encrypt')) throw const PdfCryptError('الملف محمي بكلمة مرور مسبقاً: أزل الحماية أولاً');
  for (final o in objs.values) {
    if (_isType(o, '/XRef')) {
      final v = o.val as Map<String, Object>;
      if (v.containsKey('/Encrypt')) throw const PdfCryptError('الملف محمي بكلمة مرور مسبقاً: أزل الحماية أولاً');
      for (final k in ['/Root', '/Info', '/ID']) {
        if (v.containsKey(k) && !trailer.containsKey(k)) trailer[k] = v[k]!;
      }
    }
  }
  if (trailer['/Root'] is! _Ref) throw const PdfCryptError('ملف PDF تالف (لا يوجد جذر المستند)');
  _expandObjStm(objs);
  if (!objs.containsKey((trailer['/Root'] as _Ref).n)) throw const PdfCryptError('ملف PDF تالف (جذر المستند مفقود)');

  Uint8List pw(String s) {
    final b = utf8.encode(s);
    return Uint8List.fromList(b.length > 127 ? b.sublist(0, 127) : b);
  }

  final up = pw(userPassword);
  final op = ownerPassword == null || ownerPassword.isEmpty ? rnd(32) : pw(ownerPassword);
  final fk = rnd(32);
  final uvs = rnd(8), uks = rnd(8), ovs = rnd(8), oks = rnd(8);
  final empty = Uint8List(0), zero16 = Uint8List(16);
  final u = _cat([_hash2b(up, uvs, empty), uvs, uks]);
  final ue = _aesCbc(_hash2b(up, uks, empty), zero16, fk);
  final o = _cat([_hash2b(op, ovs, u), ovs, oks]);
  final oe = _aesCbc(_hash2b(op, oks, u), zero16, fk);
  final p32 = perms & 0xFFFFFFFF;
  final permsBlock = _aesEcb(
      fk, _cat([[p32 & 0xFF, (p32 >> 8) & 0xFF, (p32 >> 16) & 0xFF, (p32 >> 24) & 0xFF], [0xFF, 0xFF, 0xFF, 0xFF], 'Tadb'.codeUnits, rnd(4)]));

  Uint8List enc(Uint8List data) {
    final iv = rnd(16);
    final pad = 16 - data.length % 16;
    final padded = Uint8List(data.length + pad)
      ..setRange(0, data.length, data)
      ..fillRange(data.length, data.length + pad, pad);
    return _cat([iv, _aesCbc(fk, iv, padded)]);
  }

  final order = objs.keys.toList()..sort();
  final newNum = {for (var i = 0; i < order.length; i++) order[i]: i + 1};
  String hex(List<int> b) => '<${b.map((x) => x.toRadixString(16).padLeft(2, '0')).join()}>';

  void ser(Object v, bool encStrings, BytesBuilder out) {
    if (v is Map<String, Object>) {
      out.add(const [0x3C, 0x3C]);
      v.forEach((k, x) {
        out.add(latin1.encode(k));
        out.addByte(0x20);
        ser(x, encStrings, out);
        out.addByte(0x0A);
      });
      out.add(const [0x3E, 0x3E]);
    } else if (v is List) {
      out.addByte(0x5B);
      for (var i = 0; i < v.length; i++) {
        if (i > 0) out.addByte(0x20);
        ser(v[i] as Object, encStrings, out);
      }
      out.addByte(0x5D);
    } else if (v is _Name) {
      out.add(latin1.encode(v.raw));
    } else if (v is _Num) {
      out.add(latin1.encode(v.t));
    } else if (v is _Kw) {
      out.add(latin1.encode(v.t));
    } else if (v is _Ref) {
      final nn = newNum[v.n];
      out.add(latin1.encode(nn == null ? 'null' : '$nn 0 R'));
    } else if (v is _Str) {
      out.add(latin1.encode(hex(encStrings ? enc(v.b) : v.b)));
    } else {
      throw PdfCryptError('كائن غير معروف: $v');
    }
  }

  final out = BytesBuilder(copy: false)..add(latin1.encode('%PDF-1.7\n%\u00e2\u00e3\u00cf\u00d3\n'));
  final offs = <int>[];
  for (final old in order) {
    final ob = objs[old]!;
    offs.add(out.length);
    out.add(latin1.encode('${newNum[old]} 0 obj\n'));
    final s = ob.stream;
    if (s is Uint8List) {
      final data = enc(s);
      final d = Map<String, Object>.of(ob.val as Map<String, Object>)..['/Length'] = _Num('${data.length}');
      ser(d, true, out);
      out.add(latin1.encode('\nstream\n'));
      out.add(data);
      out.add(latin1.encode('\nendstream'));
    } else {
      ser(ob.val, true, out);
    }
    out.add(latin1.encode('\nendobj\n'));
  }
  final encNum = order.length + 1;
  offs.add(out.length);
  out.add(latin1.encode('$encNum 0 obj\n<</Filter /Standard /V 5 /R 6 /Length 256 '
      '/CF <</StdCF <</AuthEvent /DocOpen /CFM /AESV3 /Length 32>>>> /StmF /StdCF /StrF /StdCF '
      '/O ${hex(o)} /U ${hex(u)} /OE ${hex(oe)} /UE ${hex(ue)} /P $perms /Perms ${hex(permsBlock)} /EncryptMetadata true>>\nendobj\n'));
  final xref = out.length;
  out.add(latin1.encode('xref\n0 ${encNum + 1}\n0000000000 65535 f \n'));
  for (final off in offs) {
    out.add(latin1.encode('${off.toString().padLeft(10, '0')} 00000 n \n'));
  }
  final tb = BytesBuilder(copy: false);
  final id = trailer['/ID'];
  if (id is List && id.length == 2 && id.every((x) => x is _Str)) {
    ser(id, false, tb);
  } else {
    final r = hex(rnd(16));
    tb.add(latin1.encode('[$r $r]'));
  }
  final root = BytesBuilder(copy: false);
  ser(trailer['/Root']!, false, root);
  out.add(latin1.encode('trailer\n<</Size ${encNum + 1} /Root '));
  out.add(root.takeBytes());
  out.add(latin1.encode(' /Encrypt $encNum 0 R /ID '));
  out.add(tb.takeBytes());
  final info = trailer['/Info'];
  if (info is _Ref && newNum.containsKey(info.n)) out.add(latin1.encode(' /Info ${newNum[info.n]} 0 R'));
  out.add(latin1.encode('>>\nstartxref\n$xref\n%%EOF\n'));
  return out.takeBytes();
}

/// هل الملف محمي بكلمة مرور؟ (يبحث عن /Encrypt في المقطورة أو في كائن XRef)
bool isPdfEncrypted(Uint8List data) {
  return _find(data, '/Encrypt', 0) >= 0;
}
