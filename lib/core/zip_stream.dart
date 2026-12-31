import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'safe_zip.dart' show isZipBomb;

/// حزم zip الكبيرة (النسخ الاحتياطي، نقل الأرشيف): تُكتب وتُقرأ من القرص قطعةً قطعة، ولا تُحمَّل كلها
/// بالذاكرة أبداً، فلا ينهار الهاتف مهما كبرت (مقاطع فيديو، أرشيف سنوات). كل ملف يُتحقق من بصمته (CRC) عند القراءة.
/// العمليات متزامنة لأنها تُنفَّذ بخيط منفصل.

const _chunk = 1 << 20;
const _max32 = 0xFFFFFFFF;

/// بصمة CRC-32 تُحسب على دفعات.
class Crc32 {
  static final Uint32List _t = () {
    final t = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[i] = c;
    }
    return t;
  }();
  int _c = _max32;

  void add(List<int> data) {
    var c = _c;
    final t = _t;
    for (var i = 0; i < data.length; i++) {
      c = t[(c ^ data[i]) & 0xFF] ^ (c >> 8);
    }
    _c = c;
  }

  int get value => (_c ^ _max32) & _max32;
}

class ZipItem {
  ZipItem(this.name, this.method, this.crc, this.csize, this.usize, this.offset);
  final String name;
  final int method, crc, csize, usize, offset;
  bool get isFile => !name.endsWith('/');
}

/// كاتب الحزمة. الملفات المضغوطة أصلاً (صور، فيديو، أوفيس) تُخزن كما هي، والباقي يُضغط.
class ZipFileWriter {
  ZipFileWriter(File out) : _raf = out.openSync(mode: FileMode.write);

  final RandomAccessFile _raf;
  final _items = <ZipItem>[];
  int _pos = 0;

  static final _packed = RegExp(
      r'\.(jpe?g|png|webp|gif|heic|zip|docx|xlsx|pptx|xlsm|pdf|mp4|m4v|mov|mkv|avi|webm|3gp|mp3|m4a|aac|ogg|opus|flac|wma|wmv|7z|rar|gz)$',
      caseSensitive: false);

  void addBytes(String name, List<int> data) {
    _add(name, data.length, (emit) {
      for (var i = 0; i < data.length; i += _chunk) {
        emit(data.sublist(i, i + _chunk < data.length ? i + _chunk : data.length));
      }
    });
  }

  /// يضيف ملفاً من القرص. يرجع false إذا لم يعد موجوداً.
  bool addFile(String name, File f) {
    if (!f.existsSync()) return false;
    final src = f.openSync();
    try {
      _add(name, src.lengthSync(), (emit) {
        while (true) {
          final b = src.readSync(_chunk);
          if (b.isEmpty) break;
          emit(b);
        }
      });
    } finally {
      src.closeSync();
    }
    return true;
  }

  /// ينقل ملفاً من حزمة أخرى كما هو، قطعةً قطعة مع التحقق من بصمته. تالف = FormatException.
  void addFrom(ZipFileReader r, ZipItem e, {String? name}) => _add(name ?? e.name, e.usize, (emit) => r._stream(e, emit));

  void _add(String name, int length, void Function(void Function(List<int>) emit) read) {
    final big = length >= 0xE0000000; // يقارب 4 غيغابايت: صيغة zip64
    final deflate = !big && length > 64 && !_packed.hasMatch(name);
    final nb = utf8.encode(name);
    final start = _pos;
    _write(_local(nb, deflate, 0, 0, 0, big));
    final crc = Crc32();
    final dataStart = _pos;
    var usize = 0;
    final z = deflate ? RawZLibFilter.deflateFilter(raw: true, level: 6) : null;
    void drain({bool end = false}) {
      List<int>? o;
      while ((o = z!.processed(flush: end, end: end)) != null) {
        _write(o!);
      }
    }

    read((b) {
      crc.add(b);
      usize += b.length;
      if (z == null) {
        _write(b);
      } else {
        z.process(b, 0, b.length);
        drain();
      }
    });
    if (z != null) drain(end: true);
    final csize = _pos - dataStart;
    // القياسات والبصمة تُعرف بعد القراءة: يُكمل الرأس الآن
    _raf.setPositionSync(start);
    _raf.writeFromSync(_local(nb, deflate, crc.value, csize, usize, big));
    _raf.setPositionSync(_pos);
    _items.add(ZipItem(name, deflate ? 8 : 0, crc.value, csize, usize, start));
  }

  void _write(List<int> b) {
    _raf.writeFromSync(b);
    _pos += b.length;
  }

  static Uint8List _local(List<int> name, bool deflate, int crc, int csize, int usize, bool big) {
    final extra = big ? 20 : 0;
    final b = ByteData(30 + name.length + extra)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, big ? 45 : 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little) // الأسماء UTF-8
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint16(12, 0x5C21, Endian.little) // تاريخ ثابت 2026/1/1
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, big ? _max32 : csize, Endian.little)
      ..setUint32(22, big ? _max32 : usize, Endian.little)
      ..setUint16(26, name.length, Endian.little)
      ..setUint16(28, extra, Endian.little);
    final out = b.buffer.asUint8List()..setRange(30, 30 + name.length, name);
    if (big) {
      b
        ..setUint16(30 + name.length, 1, Endian.little)
        ..setUint16(32 + name.length, 16, Endian.little)
        ..setUint64(34 + name.length, usize, Endian.little)
        ..setUint64(42 + name.length, csize, Endian.little);
    }
    return out;
  }

  static Uint8List _central(ZipItem e) {
    final name = utf8.encode(e.name);
    final wide = [if (e.usize >= _max32) e.usize, if (e.csize >= _max32) e.csize, if (e.offset >= _max32) e.offset];
    final extra = wide.isEmpty ? 0 : 4 + wide.length * 8;
    final b = ByteData(46 + name.length + extra)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 45, Endian.little)
      ..setUint16(6, wide.isEmpty ? 20 : 45, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, e.method, Endian.little)
      ..setUint16(14, 0x5C21, Endian.little)
      ..setUint32(16, e.crc, Endian.little)
      ..setUint32(20, e.csize >= _max32 ? _max32 : e.csize, Endian.little)
      ..setUint32(24, e.usize >= _max32 ? _max32 : e.usize, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint16(30, extra, Endian.little)
      ..setUint32(42, e.offset >= _max32 ? _max32 : e.offset, Endian.little);
    b.buffer.asUint8List().setRange(46, 46 + name.length, name);
    if (wide.isNotEmpty) {
      var p = 46 + name.length;
      b
        ..setUint16(p, 1, Endian.little)
        ..setUint16(p + 2, wide.length * 8, Endian.little);
      p += 4;
      for (final v in wide) {
        b.setUint64(p, v, Endian.little);
        p += 8;
      }
    }
    return b.buffer.asUint8List();
  }

  /// يكتب الفهرس ويغلق الملف.
  void finish() {
    final cd = _pos;
    for (final e in _items) {
      _write(_central(e));
    }
    final cdLen = _pos - cd, n = _items.length;
    if (n >= 0xFFFF || cd >= _max32 || cdLen >= _max32) {
      final at = _pos;
      _write((ByteData(76)
            ..setUint32(0, 0x06064b50, Endian.little)
            ..setUint64(4, 44, Endian.little)
            ..setUint16(12, 45, Endian.little)
            ..setUint16(14, 45, Endian.little)
            ..setUint64(24, n, Endian.little)
            ..setUint64(32, n, Endian.little)
            ..setUint64(40, cdLen, Endian.little)
            ..setUint64(48, cd, Endian.little)
            ..setUint32(56, 0x07064b50, Endian.little)
            ..setUint64(64, at, Endian.little)
            ..setUint32(72, 1, Endian.little))
          .buffer
          .asUint8List());
    }
    final c = n >= 0xFFFF ? 0xFFFF : n;
    _write((ByteData(22)
          ..setUint32(0, 0x06054b50, Endian.little)
          ..setUint16(8, c, Endian.little)
          ..setUint16(10, c, Endian.little)
          ..setUint32(12, cdLen >= _max32 ? _max32 : cdLen, Endian.little)
          ..setUint32(16, cd >= _max32 ? _max32 : cd, Endian.little))
        .buffer
        .asUint8List());
    _raf
      ..flushSync()
      ..closeSync();
  }

  /// إغلاق بعد خطأ (الملف ناقص ويُحذف).
  void abort() {
    try {
      _raf.closeSync();
    } catch (_) {}
  }
}

/// قارئ الحزمة من القرص. ملف تالف أو ليس zip = FormatException.
class ZipFileReader {
  ZipFileReader._(this._raf, this._base, this._len, this._own) {
    try {
      _read();
    } on FormatException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw const FormatException('ملف zip تالف');
    }
  }

  factory ZipFileReader.open(File f) {
    final raf = f.openSync();
    try {
      return ZipFileReader._(raf, 0, raf.lengthSync(), true);
    } catch (_) {
      raf.closeSync();
      rethrow;
    }
  }

  final RandomAccessFile _raf;
  final int _base, _len;
  final bool _own;
  final _map = <String, ZipItem>{};

  Iterable<ZipItem> get items => _map.values;
  ZipItem? find(String name) => _map[name];

  Uint8List _at(int pos, int n) {
    if (pos < 0 || n < 0 || pos + n > _len) throw const FormatException('ملف zip تالف أو ناقص');
    _raf.setPositionSync(_base + pos);
    final b = _raf.readSync(n);
    if (b.length != n) throw const FormatException('ملف zip ناقص');
    return b;
  }

  void _read() {
    if (_len < 22) throw const FormatException('ملف zip تالف (صغير)');
    final tailLen = _len < 65557 ? _len : 65557;
    final tail = _at(_len - tailLen, tailLen);
    final t = ByteData.sublistView(tail);
    var e = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (t.getUint32(i, Endian.little) == 0x06054b50) {
        e = i;
        break;
      }
    }
    if (e < 0) throw const FormatException('ليس ملف zip، أو ناقص');
    var count = t.getUint16(e + 10, Endian.little);
    var cdLen = t.getUint32(e + 12, Endian.little);
    var cd = t.getUint32(e + 16, Endian.little);
    if (e >= 20 && t.getUint32(e - 20, Endian.little) == 0x07064b50) {
      final d = ByteData.sublistView(_at(t.getUint64(e - 12, Endian.little), 56));
      if (d.getUint32(0, Endian.little) != 0x06064b50) throw const FormatException('ملف zip تالف (الفهرس)');
      count = d.getUint64(32, Endian.little);
      cdLen = d.getUint64(40, Endian.little);
      cd = d.getUint64(48, Endian.little);
    }
    final raw = _at(cd, cdLen);
    final b = ByteData.sublistView(raw);
    var p = 0, total = 0;
    for (var i = 0; i < count; i++) {
      if (p + 46 > raw.length || b.getUint32(p, Endian.little) != 0x02014b50) throw const FormatException('ملف zip تالف (الفهرس)');
      final nameLen = b.getUint16(p + 28, Endian.little), extraLen = b.getUint16(p + 30, Endian.little);
      final commentLen = b.getUint16(p + 32, Endian.little);
      var usize = b.getUint32(p + 24, Endian.little), csize = b.getUint32(p + 20, Endian.little), off = b.getUint32(p + 42, Endian.little);
      final nb = raw.sublist(p + 46, p + 46 + nameLen);
      String name;
      try {
        name = utf8.decode(nb);
      } catch (_) {
        name = latin1.decode(nb);
      }
      if (usize == _max32 || csize == _max32 || off == _max32) {
        var x = p + 46 + nameLen;
        final end = x + extraLen;
        while (x + 4 <= end) {
          final id = b.getUint16(x, Endian.little), size = b.getUint16(x + 2, Endian.little);
          x += 4;
          if (id == 1) {
            var q = x;
            if (usize == _max32) {
              usize = b.getUint64(q, Endian.little);
              q += 8;
            }
            if (csize == _max32) {
              csize = b.getUint64(q, Endian.little);
              q += 8;
            }
            if (off == _max32) off = b.getUint64(q, Endian.little);
            break;
          }
          x += size;
        }
      }
      name = name.replaceAll('\\', '/');
      _map[name] = ZipItem(name, b.getUint16(p + 10, Endian.little), b.getUint32(p + 16, Endian.little), csize, usize, off);
      total += usize;
      p += 46 + nameLen + extraLen + commentLen;
    }
    if (isZipBomb(_len, total)) {
      throw const FormatException('الملف غير سليم: حجمه بعد الفك هائل مقارنة بحجمه، ولم يُفتح حمايةً للجهاز');
    }
  }

  int _dataStart(ZipItem e) {
    final h = ByteData.sublistView(_at(e.offset, 30));
    if (h.getUint32(0, Endian.little) != 0x04034b50) throw FormatException('ملف zip تالف عند «${e.name}»');
    return e.offset + 30 + h.getUint16(26, Endian.little) + h.getUint16(28, Endian.little);
  }

  /// يقرأ محتوى ملف قطعةً قطعة ويتحقق من حجمه وبصمته. لا يتجاوز الحجم المعلن أبداً.
  void _stream(ZipItem e, void Function(List<int>) out) {
    final start = _dataStart(e);
    if (e.method != 0 && e.method != 8) throw FormatException('طريقة ضغط غير مدعومة عند «${e.name}»');
    final z = e.method == 8 ? RawZLibFilter.inflateFilter(raw: true) : null;
    final crc = Crc32();
    var n = 0;
    void emit(List<int> b) {
      n += b.length;
      if (n > e.usize) throw FormatException('«${e.name}» تالف داخل الحزمة');
      crc.add(b);
      out(b);
    }

    try {
      for (var done = 0; done < e.csize;) {
        final take = e.csize - done < _chunk ? e.csize - done : _chunk;
        final b = _at(start + done, take);
        done += take;
        if (z == null) {
          emit(b);
        } else {
          z.process(b, 0, b.length);
          List<int>? o;
          while ((o = z.processed(flush: false)) != null) {
            emit(o!);
          }
        }
      }
      if (z != null) {
        List<int>? o;
        while ((o = z.processed(end: true)) != null) {
          if (o!.isEmpty) break;
          emit(o);
        }
      }
    } on FormatException {
      rethrow;
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw FormatException('«${e.name}» تالف داخل الحزمة');
    }
    if (n != e.usize || crc.value != e.crc) throw FormatException('«${e.name}» تالف داخل الحزمة');
  }

  /// محتوى ملف صغير بالذاكرة. غير موجود = null، تالف = FormatException.
  Uint8List? read(String name) {
    final e = _map[name];
    if (e == null || !e.isFile) return null;
    final b = BytesBuilder(copy: false);
    _stream(e, b.add);
    return b.takeBytes();
  }

  /// يستخرج ملفاً إلى القرص. إذا كان تالفاً يُحذف الناقص ويُرمى FormatException.
  void extract(ZipItem e, File dest) {
    final w = dest.openSync(mode: FileMode.write);
    var ok = false;
    try {
      _stream(e, w.writeFromSync);
      w.flushSync();
      ok = true;
    } finally {
      w.closeSync();
      if (!ok) {
        try {
          dest.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// zip داخل الحزمة: يُقرأ من مكانه إذا كان مخزوناً بلا ضغط، وإلا يُستخرج إلى [tmp] أولاً.
  ZipFileReader? nested(String name, File Function() tmp) {
    final e = _map[name];
    if (e == null) return null;
    if (e.method == 0) return ZipFileReader._(_raf, _base + _dataStart(e), e.csize, false);
    final f = tmp();
    extract(e, f);
    return ZipFileReader.open(f);
  }

  /// يقرأ كل الملفات ويتحقق من بصماتها. يرجع عددها.
  int verifyAll() {
    var n = 0;
    for (final e in _map.values) {
      if (!e.isFile) continue;
      _stream(e, (_) {});
      n++;
    }
    return n;
  }

  void close() {
    if (_own) _raf.closeSync();
  }
}
