import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// ملف zip للكتب المصورة (كل اضبارة: «كتب مصورة صادرة صنف ج.zip»…).
/// قارئ وكاتب صغير مستقل (بدون مكتبة): الصور تنخزن بدون ضغط (JPG أصلاً مضغوط) وبأسماء عربية (UTF-8)،
/// وكل تعديل يكتب zip جديد بملف مؤقت، يتأكد منه، وبعدين يبدّله مرة وحدة:
/// إذا انطفى الجهاز بالنص يبقى القديم سليم. كل قراءة تتأكد من بصمة الصورة (CRC) حتى التلف ينكشف.
class ZipEntryInfo {
  ZipEntryInfo(this.name, this.flags, this.method, this.time, this.date, this.crc, this.csize, this.usize, this.offset);
  final String name;
  final int flags, method, time, date, crc, csize, usize, offset;
}

class ZipBox {
  static const _eocdSig = 0x06054b50, _cdSig = 0x02014b50, _localSig = 0x04034b50;
  static const _maxU32 = 0xFFFFFFFF;

  static int _u16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _u32(Uint8List b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

  /// محتويات الملف. ملف مو zip أو تالف = FormatException.
  static Future<List<ZipEntryInfo>> list(File f) async {
    await heal(f);
    return _listFile(f);
  }

  /// بدون إصلاح الطول (والملف الجانبي موجود عن قصد وقت النسخ).
  static Future<List<ZipEntryInfo>> listRaw(File f) => _listFile(f);

  static Future<Uint8List?> readRaw(File f, String name) async {
    final raf = await f.open();
    try {
      final e = (await _list(raf)).where((x) => x.name == name).lastOrNull;
      return e == null ? null : await _readEntry(raf, e);
    } finally {
      await raf.close();
    }
  }

  static Future<List<ZipEntryInfo>> _listFile(File f) async {
    final raf = await f.open();
    try {
      return await _list(raf);
    } finally {
      await raf.close();
    }
  }

  static Future<List<ZipEntryInfo>> _list(RandomAccessFile raf) async {
    final len = await raf.length();
    if (len < 22) throw const FormatException('ملف zip تالف (صغير)');
    final tailLen = len < 65557 ? len : 65557;
    await raf.setPosition(len - tailLen);
    final tail = await raf.read(tailLen);
    var e = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) == _eocdSig) {
        e = i;
        break;
      }
    }
    if (e < 0) throw const FormatException('ملف zip تالف (لا توجد نهاية)');
    final count = _u16(tail, e + 10);
    final cdSize = _u32(tail, e + 12);
    final cdOff = _u32(tail, e + 16);
    if (cdOff + cdSize > len) throw const FormatException('ملف zip تالف (الفهرس برّه الملف)');
    await raf.setPosition(cdOff);
    final cd = await raf.read(cdSize);
    final out = <ZipEntryInfo>[];
    var p = 0;
    for (var i = 0; i < count; i++) {
      if (p + 46 > cd.length || _u32(cd, p) != _cdSig) throw const FormatException('ملف zip تالف (الفهرس)');
      final flags = _u16(cd, p + 8);
      final nameLen = _u16(cd, p + 28), extraLen = _u16(cd, p + 30), commentLen = _u16(cd, p + 32);
      if (p + 46 + nameLen > cd.length) throw const FormatException('ملف zip تالف (اسم)');
      final nameBytes = cd.sublist(p + 46, p + 46 + nameLen);
      final name = (flags & 0x800) != 0 ? utf8.decode(nameBytes, allowMalformed: true) : _decodeLegacy(nameBytes);
      out.add(ZipEntryInfo(name.replaceAll('\\', '/'), flags, _u16(cd, p + 10), _u16(cd, p + 12), _u16(cd, p + 14), _u32(cd, p + 16),
          _u32(cd, p + 20), _u32(cd, p + 24), _u32(cd, p + 42)));
      p += 46 + nameLen + extraLen + commentLen;
    }
    return out;
  }

  static String _decodeLegacy(List<int> b) {
    try {
      return utf8.decode(b);
    } catch (_) {
      return latin1.decode(b);
    }
  }

  static Future<int> _dataStart(RandomAccessFile raf, ZipEntryInfo e) async {
    await raf.setPosition(e.offset);
    final h = await raf.read(30);
    if (h.length < 30 || _u32(h, 0) != _localSig) throw FormatException('ملف zip تالف عند «${e.name}»');
    return e.offset + 30 + _u16(h, 26) + _u16(h, 28);
  }

  /// يقرا صورة من الـ zip ويتأكد من بصمتها. غير موجودة = null.
  static Future<Uint8List?> read(File f, String name) async {
    await heal(f);
    final raf = await f.open();
    try {
      final e = (await _list(raf)).where((x) => x.name == name).lastOrNull;
      if (e == null) return null;
      return await _readEntry(raf, e);
    } finally {
      await raf.close();
    }
  }

  static Future<Uint8List> _readEntry(RandomAccessFile raf, ZipEntryInfo e) async {
    await raf.setPosition(await _dataStart(raf, e));
    final raw = await raf.read(e.csize);
    if (raw.length != e.csize) throw FormatException('ملف zip ناقص عند «${e.name}»');
    final Uint8List data;
    if (e.method == 0) {
      data = raw;
    } else if (e.method == 8) {
      data = Uint8List.fromList(ZLibDecoder(raw: true).convert(raw));
    } else {
      throw FormatException('طريقة ضغط غير مدعومة (${e.method}) عند «${e.name}»');
    }
    if (data.length != e.usize || crc32(data) != e.crc) throw FormatException('الصورة «${e.name}» تالفة داخل الـ zip');
    return data;
  }

  /// قراءة صورة من zip بالذاكرة (zip داخل حزمة نقل الأرشيف). غير موجودة أو تالفة = null.
  static Uint8List? readBytesSync(Uint8List b, String name) {
    try {
      var e = -1;
      final stop = b.length - 65557 < 0 ? 0 : b.length - 65557;
      for (var i = b.length - 22; i >= stop; i--) {
        if (_u32(b, i) == _eocdSig) {
          e = i;
          break;
        }
      }
      if (e < 0) return null;
      final count = _u16(b, e + 10);
      var p = _u32(b, e + 16);
      for (var i = 0; i < count; i++) {
        if (_u32(b, p) != _cdSig) return null;
        final flags = _u16(b, p + 8), method = _u16(b, p + 10);
        final crc = _u32(b, p + 16), csize = _u32(b, p + 20), usize = _u32(b, p + 24);
        final nameLen = _u16(b, p + 28), extraLen = _u16(b, p + 30), commentLen = _u16(b, p + 32);
        final off = _u32(b, p + 42);
        final nb = b.sublist(p + 46, p + 46 + nameLen);
        final n = ((flags & 0x800) != 0 ? utf8.decode(nb, allowMalformed: true) : _decodeLegacy(nb)).replaceAll('\\', '/');
        p += 46 + nameLen + extraLen + commentLen;
        if (n != name) continue;
        if (_u32(b, off) != _localSig) return null;
        final start = off + 30 + _u16(b, off + 26) + _u16(b, off + 28);
        final raw = b.sublist(start, start + csize);
        final data = method == 0 ? raw : (method == 8 ? Uint8List.fromList(ZLibDecoder(raw: true).convert(raw)) : null);
        if (data == null || data.length != usize || crc32(data) != crc) return null;
        return data;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// قراءة صورة من ملف zip بدون انتظار (لاسترجاع نسخة يومية). غير موجودة أو تالفة = null.
  static Uint8List? readSync(File f, String name) {
    RandomAccessFile? raf;
    try {
      healSync(f);
      raf = f.openSync();
      final len = raf.lengthSync();
      final tailLen = len < 65557 ? len : 65557;
      raf.setPositionSync(len - tailLen);
      final tail = raf.readSync(tailLen);
      var e = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (_u32(tail, i) == _eocdSig) {
          e = i;
          break;
        }
      }
      if (e < 0) return null;
      final count = _u16(tail, e + 10), cdSize = _u32(tail, e + 12), cdOff = _u32(tail, e + 16);
      raf.setPositionSync(cdOff);
      final cd = raf.readSync(cdSize);
      var p = 0;
      for (var i = 0; i < count; i++) {
        if (_u32(cd, p) != _cdSig) return null;
        final flags = _u16(cd, p + 8), method = _u16(cd, p + 10);
        final crc = _u32(cd, p + 16), csize = _u32(cd, p + 20), usize = _u32(cd, p + 24);
        final nameLen = _u16(cd, p + 28), extraLen = _u16(cd, p + 30), commentLen = _u16(cd, p + 32);
        final off = _u32(cd, p + 42);
        final nb = cd.sublist(p + 46, p + 46 + nameLen);
        final n = ((flags & 0x800) != 0 ? utf8.decode(nb, allowMalformed: true) : _decodeLegacy(nb)).replaceAll('\\', '/');
        p += 46 + nameLen + extraLen + commentLen;
        if (n != name) continue;
        raf.setPositionSync(off);
        final h = raf.readSync(30);
        if (_u32(h, 0) != _localSig) return null;
        raf.setPositionSync(off + 30 + _u16(h, 26) + _u16(h, 28));
        final raw = raf.readSync(csize);
        final data = method == 0 ? raw : (method == 8 ? Uint8List.fromList(ZLibDecoder(raw: true).convert(raw)) : null);
        if (data == null || data.length != usize || crc32(data) != crc) return null;
        return data;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  /// يبدّل الملف المؤقت بالأصلي. الويندوز أحياناً يرفض لحظة (ملف مفتوح للنسخ): يعيد المحاولة.
  static Future<void> replace(File tmp, String path) async {
    for (var i = 0;; i++) {
      try {
        await tmp.rename(path);
        return;
      } on FileSystemException {
        if (i >= 8) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 100 * (i + 1)));
      }
    }
  }

  /// يقرا كل الصور ويتأكد منها (للتأكد قبل حذف الأصل). يرجع عددها.
  static Future<int> verifyAll(File f) async {
    await heal(f);
    final raf = await f.open();
    try {
      final all = await _list(raf);
      for (final e in all) {
        await _readEntry(raf, e);
      }
      return all.length;
    } finally {
      await raf.close();
    }
  }

  // ── الإضافة بالنهاية (بدون إعادة كتابة الملف كله) ──
  // كل zip إله «جيل» مكتوب بتعليق نهايته: يتغير بس من ينكتب الملف كله. الإضافة تكتب الصور الجديدة
  // وفهرس جديد بعد نهاية الملف القديم. قبلها ينكتب «الطول السليم» بملف جانبي (.nexa_len):
  // إذا انطفى الجهاز بالنص، أول قراءة ترجع الملف لطوله السليم (القديم كامل). النسخة داخل نيكسا تنسخ
  // بس الزيادة إذا نفس الجيل.

  static const _genTag = 'NEXA:';
  static File _side(File f) => File('${f.path}.nexa_len');

  /// إضافة انقطعت بالنص (ملف .nexa_len موجود): الملف يرجع لطوله السليم.
  static Future<void> heal(File f) async {
    final side = _side(f);
    if (!await side.exists()) return;
    try {
      final good = int.tryParse((await side.readAsString()).trim());
      if (good != null && await f.exists() && await f.length() > good) {
        final raf = await f.open(mode: FileMode.append);
        try {
          await raf.truncate(good);
        } finally {
          await raf.close();
        }
      }
      await side.delete();
    } catch (_) {}
  }

  static void healSync(File f) {
    final side = _side(f);
    if (!side.existsSync()) return;
    try {
      final good = int.tryParse(side.readAsStringSync().trim());
      if (good != null && f.existsSync() && f.lengthSync() > good) {
        final raf = f.openSync(mode: FileMode.append);
        try {
          raf.truncateSync(good);
        } finally {
          raf.closeSync();
        }
      }
      side.deleteSync();
    } catch (_) {}
  }

  /// جيل الملف (من تعليق النهاية). zip من برنامج ثاني أو قديم = null.
  static String? generationSync(File f) {
    try {
      healSync(f);
      final raf = f.openSync();
      try {
        final len = raf.lengthSync();
        final tailLen = len < 65557 ? len : 65557;
        raf.setPositionSync(len - tailLen);
        return _genOf(raf.readSync(tailLen));
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return null;
    }
  }

  static String? _genOf(Uint8List tail) {
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) == _eocdSig) {
        final cl = _u16(tail, i + 20);
        if (i + 22 + cl > tail.length) return null;
        final c = utf8.decode(tail.sublist(i + 22, i + 22 + cl), allowMalformed: true);
        return c.startsWith(_genTag) ? c.substring(_genTag.length) : null;
      }
    }
    return null;
  }

  static Uint8List _eocd(int count, int cdLen, int cdOff, String gen) {
    final comment = utf8.encode('$_genTag$gen');
    final b = ByteData(22)
      ..setUint32(0, _eocdSig, Endian.little)
      ..setUint16(8, count, Endian.little)
      ..setUint16(10, count, Endian.little)
      ..setUint32(12, cdLen, Endian.little)
      ..setUint32(16, cdOff, Endian.little)
      ..setUint16(20, comment.length, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(b.buffer.asUint8List())
          ..add(comment))
        .takeBytes();
  }

  static String _newGen() {
    final r = Random.secure();
    return List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  /// إضافة صور جديدة بنهاية الملف (الأسماء مو موجودة، وماكو شيل). يرجع false إذا ما ينفع (يكتب كله).
  static Future<bool> _append(File f, List<ZipEntryInfo> old, Map<String, Object> add) async {
    final gen = generationSync(f);
    if (gen == null || old.isEmpty) return false;
    final len = await f.length();
    // البايتات الميتة (فهارس قديمة) كثرت: يكتب الملف كله مرة (يرجع صغير)
    var live = 22 + _genTag.length + gen.length;
    for (final e in old) {
      final n = utf8.encode(e.name).length;
      live += 30 + n + e.csize + 46 + n;
    }
    final dead = len - live;
    if (dead > (4 << 20) && dead > len ~/ 5) return false;
    final side = _side(f);
    final st = File('${side.path}.nexa_tmp');
    await st.writeAsString('$len', flush: true);
    await replace(st, side.path);
    try {
      final raf = await f.open(mode: FileMode.append);
      final cd = BytesBuilder(copy: false);
      final expect = <String, (int, int)>{};
      try {
        for (final e in old) {
          final nb = utf8.encode(e.name);
          cd.add(_central(nb, e.flags | 0x800, e.method, e.time, e.date, e.crc, e.csize, e.usize, e.offset));
        }
        var pos = len;
        final buf = BytesBuilder(copy: false);
        final (t, d) = _dos(DateTime.now());
        for (final a in add.entries) {
          final data = a.value is File ? await (a.value as File).readAsBytes() : a.value as List<int>;
          final crc = crc32(data);
          final nb = utf8.encode(a.key);
          buf
            ..add(_local(nb, 0x800, 0, t, d, crc, data.length, data.length))
            ..add(data);
          cd.add(_central(nb, 0x800, 0, t, d, crc, data.length, data.length, pos));
          expect[a.key] = (crc, data.length);
          pos += 30 + nb.length + data.length;
          if (buf.length >= 4 << 20) await raf.writeFrom(buf.takeBytes());
        }
        final cdBytes = cd.takeBytes();
        final count = old.length + add.length;
        if (pos + cdBytes.length > _maxU32 || count > 0xFFFF) throw StateError('أصبح ملف الكتب المصورة أكبر من 4 GB');
        buf
          ..add(cdBytes)
          ..add(_eocd(count, cdBytes.length, pos, gen));
        await raf.writeFrom(buf.takeBytes());
        await raf.flush();
      } finally {
        await raf.close();
      }
      // التأكد قبل ما ينشال «الطول السليم»: كل الأسماء، والصور الجديدة ببصمتها
      final check = await _listFile(f);
      final names = {for (final e in check) e.name};
      if (check.length != old.length + add.length || !old.every((e) => names.contains(e.name))) {
        throw StateError('فشل التأكد من ملف الكتب المصورة (الإضافة)');
      }
      final r = await f.open();
      try {
        for (final e in check.where((e) => expect.containsKey(e.name))) {
          if (e.crc != expect[e.name]!.$1) throw StateError('فشل التأكد من «${e.name}»');
          await _readEntry(r, e);
        }
      } finally {
        await r.close();
      }
      await side.delete();
      return true;
    } catch (_) {
      // يرجع مثل ما جان
      await heal(f);
      rethrow;
    }
  }

  /// zip فارغ (بس النهاية).
  static Future<void> createEmpty(File f) => update(f);

  /// تعديل: [add] اسم داخل الـ zip ← ملف (أو بايتات)، [remove] أسماء تنشال. الاسم الموجود ينبدل.
  /// ينكتب zip جديد بملف مؤقت، يتأكد منه (الأسماء، والصور الجديدة ببصمتها)، وبعدين يبدّل القديم.
  static Future<void> update(File f, {Map<String, Object> add = const {}, Set<String> remove = const {}}) async {
    final old = await f.exists() ? await list(f) : <ZipEntryInfo>[];
    if (add.isNotEmpty && remove.isEmpty) {
      final names = {for (final e in old) e.name};
      if (add.keys.every((k) => !names.contains(k)) && await _append(f, old, add)) return;
    }
    final drop = {...remove, ...add.keys};
    // آخر نسخة من كل اسم (zip فيه اسم مكرر: الأخير هو المعتمد)
    final keepMap = <String, ZipEntryInfo>{};
    for (final e in old) {
      if (!drop.contains(e.name)) keepMap[e.name] = e;
    }
    final keep = keepMap.values.toList();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.nexa_tmp');
    final out = await tmp.open(mode: FileMode.write);
    // الكتابة بدفعات كبيرة (مو ملف ملف) حتى الآلاف من الصور تنكتب بسرعة
    final buf = BytesBuilder(copy: false);
    Future<void> put(List<int> b) async {
      buf.add(b);
      if (buf.length >= 4 << 20) await out.writeFrom(buf.takeBytes());
    }

    final cd = BytesBuilder(copy: false);
    final expect = <String, (int, int)>{}; // الاسم ← (البصمة، الحجم)
    var pos = 0;
    var count = 0;
    try {
      RandomAccessFile? src;
      if (keep.isNotEmpty) src = await f.open();
      try {
        for (final e in keep) {
          final start = await _dataStart(src!, e);
          final nameBytes = utf8.encode(e.name);
          final flags = (e.flags & ~0x8) | 0x800;
          await put(_local(nameBytes, flags, e.method, e.time, e.date, e.crc, e.csize, e.usize));
          await src.setPosition(start);
          var left = e.csize;
          while (left > 0) {
            final chunk = await src.read(left > 1 << 20 ? 1 << 20 : left);
            if (chunk.isEmpty) throw FormatException('ملف zip ناقص عند «${e.name}»');
            await put(chunk);
            left -= chunk.length;
          }
          cd.add(_central(nameBytes, flags, e.method, e.time, e.date, e.crc, e.csize, e.usize, pos));
          expect[e.name] = (e.crc, e.usize);
          pos += 30 + nameBytes.length + e.csize;
          count++;
        }
      } finally {
        await src?.close();
      }
      final (t, d) = _dos(DateTime.now());
      for (final a in add.entries) {
        final data = a.value is File ? await (a.value as File).readAsBytes() : a.value as List<int>;
        final crc = crc32(data);
        final nameBytes = utf8.encode(a.key);
        await put(_local(nameBytes, 0x800, 0, t, d, crc, data.length, data.length));
        await put(data);
        cd.add(_central(nameBytes, 0x800, 0, t, d, crc, data.length, data.length, pos));
        expect[a.key] = (crc, data.length);
        pos += 30 + nameBytes.length + data.length;
        count++;
      }
      final cdBytes = cd.takeBytes();
      if (pos > _maxU32 || pos + cdBytes.length > _maxU32 || count > 0xFFFF) {
        throw StateError('أصبح ملف الكتب المصورة أكبر من 4 GB');
      }
      await out.writeFrom(buf.takeBytes());
      await out.writeFrom(cdBytes);
      await out.writeFrom(_eocd(count, cdBytes.length, pos, _newGen()));
      await out.flush();
      await out.close();
      // التأكد: كل اسم موجود بحجمه وبصمته، والصور الجديدة تنقرا كاملة
      final check = await list(tmp);
      if (check.length != expect.length) throw StateError('فشل التأكد من ملف الكتب المصورة (العدد)');
      for (final e in check) {
        final x = expect[e.name];
        if (x == null || x.$1 != e.crc || x.$2 != e.usize) throw StateError('فشل التأكد من «${e.name}»');
      }
      if (add.isNotEmpty) {
        final size = await tmp.length();
        if (size <= 64 << 20) {
          // صغير: يقراه مرة وحدة ويتأكد من كل صورة جديدة ببصمتها، وبداية كل صورة قديمة
          final all = await tmp.readAsBytes();
          for (final e in check) {
            if (_u32(all, e.offset) != _localSig) throw StateError('فشل التأكد من «${e.name}»');
            if (!add.containsKey(e.name)) continue;
            final start = e.offset + 30 + _u16(all, e.offset + 26) + _u16(all, e.offset + 28);
            if (start + e.csize > all.length || crc32(Uint8List.sublistView(all, start, start + e.csize)) != e.crc) {
              throw StateError('فشل التأكد من «${e.name}»');
            }
          }
        } else {
          final raf = await tmp.open();
          try {
            for (final e in check.where((e) => add.containsKey(e.name))) {
              await _readEntry(raf, e);
            }
            for (final e in check.where((e) => !add.containsKey(e.name))) {
              await _dataStart(raf, e);
            }
          } finally {
            await raf.close();
          }
        }
      }
      await replace(tmp, f.path);
    } catch (_) {
      try {
        await out.close();
      } catch (_) {}
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Uint8List _local(List<int> name, int flags, int method, int time, int date, int crc, int csize, int usize) {
    final b = ByteData(30)
      ..setUint32(0, _localSig, Endian.little)
      ..setUint16(4, method == 8 ? 20 : 10, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint16(10, time, Endian.little)
      ..setUint16(12, date, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, csize, Endian.little)
      ..setUint32(22, usize, Endian.little)
      ..setUint16(26, name.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(b.buffer.asUint8List())
          ..add(name))
        .takeBytes();
  }

  static Uint8List _central(List<int> name, int flags, int method, int time, int date, int crc, int csize, int usize, int offset) {
    final b = ByteData(46)
      ..setUint32(0, _cdSig, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, method == 8 ? 20 : 10, Endian.little)
      ..setUint16(8, flags, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint16(12, time, Endian.little)
      ..setUint16(14, date, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, csize, Endian.little)
      ..setUint32(24, usize, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    return (BytesBuilder(copy: false)
          ..add(b.buffer.asUint8List())
          ..add(name))
        .takeBytes();
  }

  static (int, int) _dos(DateTime t) {
    final y = t.year < 1980 ? 1980 : t.year;
    return ((t.hour << 11) | (t.minute << 5) | (t.second ~/ 2), ((y - 1980) << 9) | (t.month << 5) | t.day);
  }

  static final _table = () {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[n] = c;
    }
    return t;
  }();

  static int crc32(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = _table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

/// بصمة ملف بيانات الأرشيف (archive.json): تنكتب ويّاه، وأي بايت يتغير (كارت خربان) ينكشف
/// بدل ما ينقرا غلط بدون ما أحد يدري.
const archiveJsonEncoder = JsonEncoder.withIndent(' ');

String archiveJsonWithCheck(Map<String, dynamic> map) => utf8.decode(archiveJsonBytes(map).$1);

/// البيانات ببصمتها جاهزة للكتابة، والبصمة نفسها (لمعرفة أن شيئاً لم يتغير). تُرمَّز مرة واحدة:
/// البصمة آخر حقل، فتُضاف إلى النص نفسه.
(Uint8List, int) archiveJsonBytes(Map<String, dynamic> map) {
  final body = utf8.encode(archiveJsonEncoder.convert(map)), crc = ZipBox.crc32(body);
  // «\n}» في الآخر
  final tail = utf8.encode('${map.isEmpty ? '' : ','}\n "check": "${crc.toRadixString(16)}"\n}'), cut = body.length - (map.isEmpty ? 1 : 2);
  return ((BytesBuilder(copy: false)..add(Uint8List.sublistView(body, 0, cut))..add(tail)).takeBytes(), crc);
}

/// يقرا بيانات الأرشيف ويتأكد من بصمتها. تالفة = FormatException. (ملف قديم بدون بصمة: يتقبل.)
Map<String, dynamic> readArchiveJson(String text) {
  final j = jsonDecode(text) as Map<String, dynamic>;
  final c = j.remove('check');
  if (c != null && '$c' != ZipBox.crc32(utf8.encode(archiveJsonEncoder.convert(j))).toRadixString(16)) {
    throw const FormatException('تغيّرت بيانات الأرشيف (بصمتها غير مطابقة)');
  }
  return j;
}

