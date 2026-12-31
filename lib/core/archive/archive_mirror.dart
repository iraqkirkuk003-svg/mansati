import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../long_dir.dart';
import 'zip_box.dart';

/// نسخة متزامنة للأرشيف داخل نيكسا (مكان البرنامج الخاص، مو مجلد الجهاز):
/// - [sync]: بعد كل عملية، الي تغيّر بمجلد الجهاز ينسخ للنسخة، والي انمسح بالبرنامج ينمسح منها،
///   ويه «بيان» (manifest) بآخر حالة متزامنة، ونسخة يومية لبيانات الأرشيف (آخر 30 يوم).
/// - [repair]: وقت الفتح، أي ملف جان بآخر تزامن وانمسح من مجلد الجهاز (من مدير الملفات أو غيره)
///   يرجع من النسخة.
/// - [restoreAll]: مجلد الأرشيف كله انحذف: يرجع كامل من النسخة.
/// كل نسخ ملف: لملف مؤقت ثم تبديل، حتى الإطفاء أو السكر بالنص ما يتلف النسخة.
class ArchiveMirror {
  ArchiveMirror(this.root, this.base, {this.guard, this.verify});

  /// بصمة صورة الكتاب (من بيانات الأرشيف): false = تالفة (ما تنكتب فوق السليمة بالنسخة)، null = ما معروفة.
  final bool? Function(String rel, List<int> bytes)? verify;

  bool _isData(String rel) => rel.endsWith('.zip') || rel.endsWith('.xlsx') || rel.endsWith('.docx') || rel.endsWith('.json');

  /// قفل الأرشيف (حتى ما ينسخ ملف بنص كتابته): كل نسخ ملف يمر منه.
  final Future<void> Function(Future<void> Function() f)? guard;

  /// مجلد الأرشيف بالجهاز
  final Directory root;

  /// مكان النسخة (داخل نيكسا): support/archive_mirror/<معرّف الأرشيف>
  final Directory base;

  static const keepDays = 30;
  static String get _sep => Platform.pathSeparator;

  Directory get files => Directory('${base.path}${_sep}files');
  Directory get versions => Directory('${base.path}${_sep}versions');

  /// الي انمسح من الأرشيف يبقى هنا 30 يوم (deleted/التاريخ/المسار) حتى النسخ اليومية تكدر ترجّعه.
  Directory get deleted => Directory('${base.path}${_sep}deleted');
  File get _manifest => File('${base.path}${_sep}manifest.json');
  File get _meta => File('${base.path}${_sep}meta.json');

  /// ملفات ما تنحفظ (مؤقتة)
  static bool skip(String rel) {
    final r = rel.replaceAll('\\', '/');
    return r.endsWith('.tmp') || r.endsWith('.nexa_tmp') || r.endsWith('.nexa_len') || r.startsWith('.nexa_archive/staging/');
  }

  String _rel(File f, Directory from) => f.path.substring(from.path.length).replaceFirst(RegExp(r'^[\\/]+'), '');

  /// ملفات المجلد: مسار نسبي (بفواصل الجهاز) ← (الحجم، وقت التعديل)
  Future<Map<String, (int, int)>> _scan(Directory d) async {
    final out = <String, (int, int)>{};
    if (!await d.exists()) return out;
    await for (final e in d.entries(recursive: true)) {
      if (e is! File) continue;
      final rel = _rel(e, d);
      if (skip(rel)) continue;
      try {
        final st = await e.stat();
        out[rel] = (st.size, st.modified.millisecondsSinceEpoch);
      } catch (_) {}
    }
    return out;
  }

  Future<Map<String, (int, int)>> _readManifest() async {
    try {
      final j = jsonDecode(await _manifest.readAsString()) as Map<String, dynamic>;
      return {
        for (final e in (j['files'] as Map? ?? const {}).entries)
          '${e.key}'.replaceAll(RegExp(r'[\\/]'), _sep): ((e.value as List)[0] as int, (e.value as List)[1] as int),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _atomicCopy(File src, File dst) async {
    // zip إضافته انقطعت بالنص: يرجع سليم قبل النسخ
    if (src.path.endsWith('.zip')) await ZipBox.heal(src);
    await dst.parent.create(recursive: true);
    final tmp = File('${dst.path}.nexa_tmp');
    final n = await src.length();
    await src.copy(tmp.path);
    if (await tmp.length() != n) {
      await tmp.delete();
      throw FileSystemException('لم يُنسخ كاملاً', src.path);
    }
    await ZipBox.replace(tmp, dst.path);
  }

  static Future<void> _atomicWrite(File dst, String text) async {
    await dst.parent.create(recursive: true);
    final tmp = File('${dst.path}.nexa_tmp');
    await tmp.writeAsString(text, flush: true);
    await ZipBox.replace(tmp, dst.path);
  }

  Future<void> _guarded(Future<void> Function() f) => guard == null ? f() : guard!(f);

  /// مجلد الجهاز ← النسخة. يرجع (كم ملف انسخ، كم انمسح من النسخة).
  Future<({int copied, int removed})> sync({DateTime? now}) async {
    final cur = await _scan(root);
    if (!cur.keys.any((k) => k.replaceAll('\\', '/') == '.nexa_archive/archive.json')) {
      // ماكو بيانات أرشيف بالمجلد (انحذف/ما انفتح): ما نمسح النسخة أبداً
      return (copied: 0, removed: 0);
    }
    final man = await _readManifest();
    var copied = 0, removed = 0;
    final day = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    for (final e in cur.entries.toList()) {
      final m = man[e.key];
      final dst = File('${files.path}$_sep${e.key}');
      if (m != null && m == e.value && await dst.exists()) continue;
      try {
        final src = File('${root.path}$_sep${e.key}');
        await _guarded(() async {
          // zip الكتب انضافت له صور بنهايته (نفس الجيل): تنسخ الزيادة بس، مو الملف كله
          if (e.key.endsWith('.zip') && await dst.exists() && await _appendTail(src, dst)) return;
          // الي بالجهاز تلف (كارت خربان): ما ينكتب فوق النسخة السليمة أبداً
          // (النماذج والسجلات xlsx/docx هي zip هم: نفس التأكد)
          if (e.key.endsWith('.zip')) await ZipBox.verifyAll(src);
          if (e.key.endsWith('.xlsx') || e.key.endsWith('.docx')) await ZipBox.list(src);
          if (e.key.endsWith('archive.json')) readArchiveJson(await src.readAsString());
          // صورة صارت صفر بايت: ما تنكتب فوق النسخة السليمة
          if (await src.length() == 0 && await dst.exists() && await dst.length() > 0) throw const FormatException('ملف فارغ');
          // صورة كتاب تلفت بمكانها (بصمتها ما تطابق): السليمة بالنسخة تبقى
          if (verify != null && !_isData(e.key) && verify!(e.key, await src.readAsBytes()) == false) throw const FormatException('صورة تالفة');
          // تغيّر كله: الصور الي طلعت منه تنحفظ 30 يوم (حتى النسخة اليومية ترجّعها)
          if (e.key.endsWith('.zip') && await dst.exists()) await _keepRemovedEntries(dst, src, e.key, day);
          await _atomicCopy(src, dst);
        });
        copied++;
      } catch (_) {
        // الملف انشغل/انمسح/تلف: النسخة السابقة تبقى بالبيان (ما تنحسب محذوفة)، والتزامن الجاي يعيد المحاولة
        if (m != null) {
          cur[e.key] = m;
        } else {
          cur.remove(e.key);
        }
      }
    }
    // الي انمسح بالبرنامج من مجلد الجهاز يطلع من النسخة (حتى ما يرجع بالغلط)، ويبقى 30 يوم بـ deleted
    for (final rel in man.keys) {
      if (cur.containsKey(rel)) continue;
      final f = File('${files.path}$_sep$rel');
      try {
        if (await f.exists()) {
          final keep = File('${deleted.path}$_sep$day$_sep$rel');
          await keep.parent.create(recursive: true);
          if (await keep.exists()) await keep.delete();
          await f.rename(keep.path);
        }
        removed++;
      } catch (_) {}
    }
    await _atomicWrite(_manifest, jsonEncode({
      'at': (now ?? DateTime.now()).toIso8601String(),
      'files': {for (final e in cur.entries) e.key.replaceAll('\\', '/'): [e.value.$1, e.value.$2]},
    }));
    await _atomicWrite(_meta, jsonEncode({'root': root.absolute.path, 'at': (now ?? DateTime.now()).toIso8601String()}));
    await _snapshot(now ?? DateTime.now());
    await _purgeDeleted(now ?? DateTime.now());
    return (copied: copied, removed: removed);
  }

  /// نسخة اليوم من بيانات الأرشيف (archive.json)، والأقدم من 30 يوم تنمسح.
  Future<void> _snapshot(DateTime now) async {
    final db = File('${root.path}$_sep.nexa_archive${_sep}archive.json');
    if (!await db.exists()) return;
    final day = now.toIso8601String().substring(0, 10);
    await versions.create(recursive: true);
    final text = await db.readAsString();
    try {
      jsonDecode(text); // تالف = ما ينحفظ نسخة
    } catch (_) {
      return;
    }
    await _atomicWrite(File('${versions.path}$_sep$day.json'), text);
    final cut = now.subtract(const Duration(days: keepDays));
    await for (final e in versions.entries(followLinks: true)) {
      if (e is! File || !e.path.endsWith('.json')) continue;
      final d = DateTime.tryParse(e.uri.pathSegments.last.replaceAll('.json', ''));
      if (d != null && d.isBefore(DateTime(cut.year, cut.month, cut.day))) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }

  /// [dst] نسخة سابقة من [src] (نفس الجيل وأقصر): الزيادة تنضاف بنهايتها (بأمان ضد الانقطاع). false = ما ينفع.
  static Future<bool> _appendTail(File src, File dst) async {
    final g = ZipBox.generationSync(src);
    if (g == null || g != ZipBox.generationSync(dst)) return false;
    final from = await dst.length(), to = await src.length();
    if (to <= from) return false;
    final side = File('${dst.path}.nexa_len');
    await side.writeAsString('$from', flush: true);
    try {
      final r = await src.open();
      final w = await dst.open(mode: FileMode.append);
      try {
        await r.setPosition(from);
        var left = to - from;
        while (left > 0) {
          final chunk = await r.read(left > 4 << 20 ? 4 << 20 : left);
          if (chunk.isEmpty) throw const FileSystemException('لم يُنسخ كاملاً');
          await w.writeFrom(chunk);
          left -= chunk.length;
        }
        await w.flush();
      } finally {
        await r.close();
        await w.close();
      }
      if (await dst.length() != to) throw const FileSystemException('لم يُنسخ كاملاً');
      // الصور الجديدة (بالزيادة) سليمة ببصمتها، قبل ما تتثبت بالنسخة
      final entries = await ZipBox.listRaw(dst);
      final fresh = entries.where((x) => x.offset >= from).map((x) => x.name).toSet();
      for (final n in fresh) {
        if (await ZipBox.readRaw(dst, n) == null) throw const FormatException('صورة ناقصة');
      }
      await side.delete();
      return true;
    } catch (_) {
      await ZipBox.heal(dst);
      return false;
    }
  }

  Future<void> _keepRemovedEntries(File oldCopy, File now, String rel, String day) async {
    try {
      final have = {for (final x in await ZipBox.list(now)) x.name};
      for (final x in await ZipBox.list(oldCopy)) {
        if (have.contains(x.name)) continue;
        final data = await ZipBox.read(oldCopy, x.name);
        if (data == null) continue;
        final keep = File('${deleted.path}$_sep$day$_sep$rel.entries$_sep${x.name.replaceAll('/', _sep)}');
        await keep.parent.create(recursive: true);
        await keep.writeAsBytes(data, flush: true);
      }
    } catch (_) {
      // zip ما ينقرا: ما يوقف التزامن
    }
  }

  /// ملف انمسح من مجلد [relDir] (مثل الجديدة `.nexa_archive/pending`) واسمه يبدي بـ [prefix]، بآخر 30 يوم (الأحدث).
  File? findDeletedByPrefix(String relDir, String prefix) {
    final r = relDir.replaceAll(RegExp(r'[\\/]+'), _sep);
    if (!deleted.existsSync()) return null;
    final days = [for (final e in deleted.entriesSync(followLinks: true)) if (e is Directory) e.path]..sort((a, b) => b.compareTo(a));
    for (final d in days) {
      final dir = Directory('$d$_sep$r');
      if (!dir.existsSync()) continue;
      for (final e in dir.entriesSync(followLinks: true)) {
        if (e is File && e.uri.pathSegments.last.startsWith(prefix)) return e;
      }
    }
    // لساته بالنسخة نفسها (ما انمسح بعد)
    final live = Directory('${files.path}$_sep$r');
    if (live.existsSync()) {
      for (final e in live.entriesSync(followLinks: true)) {
        if (e is File && e.uri.pathSegments.last.startsWith(prefix)) return e;
      }
    }
    return null;
  }

  /// صورة كانت داخل zip الكتب [zipRel] باسم [entry]: من النسخة، أو الي طلعت منه بآخر 30 يوم.
  File? findZipEntry(String zipRel, String entry) {
    final z = zipRel.replaceAll(RegExp(r'[\\/]+'), _sep);
    if (!deleted.existsSync()) return null;
    final days = [for (final e in deleted.entriesSync(followLinks: true)) if (e is Directory) e.path]..sort((a, b) => b.compareTo(a));
    for (final d in days) {
      final g = File('$d$_sep$z.entries$_sep${entry.replaceAll('/', _sep)}');
      if (g.existsSync()) return g;
    }
    return null;
  }

  Future<void> _purgeDeleted(DateTime now) async {
    if (!await deleted.exists()) return;
    final cut = now.subtract(const Duration(days: keepDays));
    await for (final e in deleted.entries(followLinks: true)) {
      final d = DateTime.tryParse(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
      if (e is Directory && d != null && d.isBefore(DateTime(cut.year, cut.month, cut.day))) {
        try {
          await e.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// ملف من النسخة أو من المحذوف بآخر 30 يوم (الأحدث). ماكو = null.
  File? findAny(String rel) {
    final r = rel.replaceAll(RegExp(r'[\\/]+'), _sep);
    final f = File('${files.path}$_sep$r');
    if (f.existsSync()) return f;
    if (!deleted.existsSync()) return null;
    final days = [for (final e in deleted.entriesSync(followLinks: true)) if (e is Directory) e.path]..sort((a, b) => b.compareTo(a));
    for (final d in days) {
      final g = File('$d$_sep$r');
      if (g.existsSync()) return g;
    }
    return null;
  }

  /// وقت الفتح: الي جان بآخر تزامن وانمسح من مجلد الجهاز يرجع من النسخة. يرجع المسارات الي رجعت.
  Future<List<String>> repair() async {
    final man = await _readManifest();
    final back = <String>[];
    for (final e in man.entries) {
      final rel = e.key;
      final here = File('${root.path}$_sep$rel');
      final src = File('${files.path}$_sep$rel');
      if (!await src.exists()) continue;
      if (await here.exists()) {
        // موجود بس تالف (zip الكتب أو بيانات ما تنقرا، وحجمه غير آخر تزامن): يرجع السليم والتالف ينحفظ جنبه
        try {
          // تالف (حتى لو بنفس الحجم: تلف بمكانه) والنسخة سليمة
          if (!await _broken(here) || await _broken(src)) continue;
          // التالف ينحفظ بمجلد نيكسا المخفي (مو داخل الاضبارة)
          final bad = File('${root.path}$_sep.nexa_archive${_sep}damaged$_sep${DateTime.now().millisecondsSinceEpoch}$_sep$rel');
          await bad.parent.create(recursive: true);
          await here.copy(bad.path);
        } catch (_) {
          continue;
        }
      }
      try {
        await _atomicCopy(src, here);
        back.add(rel);
      } catch (_) {}
    }
    return back;
  }

  /// صورة من النسخة (للعرض إذا الي بالجهاز تلف/انمسح): الصفحة المفتوحة أو الي داخل zip، والمحذوف بآخر 30 يوم.
  Future<List<int>?> pageFromCopy(String ref, {String mark = '::'}) async {
    try {
      final i = ref.indexOf(mark);
      if (i < 0) {
        final f = findAny(ref);
        final b = f == null ? null : await f.readAsBytes();
        if (b != null && verify != null && verify!(ref, b) == false) return null;
        return b;
      }
      final z = ref.substring(0, i), e = ref.substring(i + mark.length);
      final mz = fileAt(z);
      if (await mz.exists()) {
        try {
          final b = await ZipBox.read(mz, e);
          if (b != null) return b;
        } catch (_) {}
      }
      final k = findZipEntry(z, e);
      return k == null ? null : await k.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// ملف zip أو json ما ينقرا.
  static Future<bool> _broken(File f) async {
    try {
      // صفر بايت (نقل/كتابة انقطعت، كارت خربان): تالف، والنسخة السليمة ترجع
      if (await f.length() == 0) return true;
      if (f.path.endsWith('.zip')) {
        await ZipBox.list(f); // الفهرس بس (سريع حتى للكبيرة)؛ صورة تالفة بداخله ترجع وقت ما تنقرا
      } else if (f.path.endsWith('.xlsx') || f.path.endsWith('.docx')) {
        await ZipBox.list(f);
      } else if (f.path.endsWith('archive.json')) {
        readArchiveJson(await f.readAsString()); // ويه البصمة
      } else if (f.path.endsWith('.json')) {
        jsonDecode(await f.readAsString());
      } else {
        return false;
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  /// بيانات الأرشيف راحت من مجلد الجهاز (المجلد انمسح): كل ملف بالنسخة ومو موجود بالجهاز يرجع لـ [to].
  /// الموجود بالجهاز ما ينكتب فوقه. يرجع كم ملف.
  Future<int> restoreAll(Directory to) async {
    var n = 0;
    if (!await files.exists()) return 0;
    await for (final e in files.entries(recursive: true)) {
      if (e is! File) continue;
      final rel = _rel(e, files);
      if (skip(rel)) continue;
      final dst = File('${to.path}$_sep$rel');
      if (await dst.exists()) continue;
      await _atomicCopy(e, dst);
      n++;
    }
    return n;
  }

  /// النسخة بيها بيانات أرشيف؟
  bool get hasData => File('${files.path}$_sep.nexa_archive${_sep}archive.json').existsSync();

  /// مكان مجلد الجهاز آخر مرة تزامن (حتى يعرف أي نسخة لأي أرشيف)
  String? get lastRoot {
    try {
      return (jsonDecode(_meta.readAsStringSync()) as Map)['root'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// النسخ اليومية (الأحدث أول): التاريخ ← الملف
  List<(DateTime, File)> listVersions() {
    if (!versions.existsSync()) return const [];
    final out = <(DateTime, File)>[];
    for (final e in versions.entriesSync(followLinks: true)) {
      if (e is! File || !e.path.endsWith('.json')) continue;
      final d = DateTime.tryParse(e.uri.pathSegments.last.replaceAll('.json', ''));
      if (d != null) out.add((d, e));
    }
    out.sort((a, b) => b.$1.compareTo(a.$1));
    return out;
  }

  /// ملف من النسخة (لاسترجاع نسخة يومية: الصور والنماذج من هنا)
  File fileAt(String rel) => File('${files.path}$_sep${rel.replaceAll(RegExp(r'[\\/]+'), _sep)}');

  // ── التزامن بالخلفية: بعد العملية بثانيتين، وما يتداخل تزامنين ──
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;

  bool _stopped = false;

  /// يوقف التزامن (قبل نقل/مسح مجلد الأرشيف) وينتظر الشغال يخلص.
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    await _running;
  }

  void schedule({Duration delay = const Duration(seconds: 2)}) {
    if (_stopped) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(now()));
  }

  /// يكمل لما يخلص التزامن الي بعد الشغال هسه.
  Completer<void>? _againDone;

  /// تزامن هسه. لو واحد شغال: هذا بدا قبل الطلب (يمكن ما شاف آخر تغيير)، فينتظر لحد ما يخلص
  /// التزامن الي بعده. هيچ «بعد now() النسخة فيها آخر شي انحفظ» صحيح دايماً.
  Future<void> now() async {
    _timer?.cancel();
    if (_stopped) return;
    if (_running != null) {
      _again = true;
      final c = _againDone ??= Completer<void>();
      return c.future;
    }
    final run = () async {
      try {
        await sync();
      } catch (_) {
        // التزامن ما يوقف الشغل: المرة الجاية يكمل
      }
    }();
    _running = run;
    await run;
    _running = null;
    if (_again) {
      _again = false;
      final c = _againDone;
      _againDone = null;
      try {
        await now();
      } finally {
        c?.complete();
      }
    }
  }
}
