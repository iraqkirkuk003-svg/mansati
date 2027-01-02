import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/ai_reader.dart';
import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_cover.dart' show builtinCoverVersion, coverPath, coverTemplate, installBuiltinCover, writeCover;
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_mirror.dart';
import '../../core/archive/form_names.dart' show seedFormNames;
import '../../core/archive/archive_move.dart' show findExistingArchives, projectBin;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_undo.dart';
import '../../core/archive/folder_refs.dart' show learnAllFolderRefs;
import '../../core/archive/page_prep.dart';
import '../../core/archive/page_upright.dart';
import '../../core/archive/reader.dart';
import '../../core/archive/other/other_forms.dart' show OtherStore;
import '../../core/convert/pdf_tools.dart';
import '../../core/errors.dart';
import '../../core/ar_text.dart';
import '../../core/archive/archive_text.dart' show screenIndic;
import '../../core/long_dir.dart';

/// الأرشيف المفتوح بالبرنامج (مجلده يختاره المستخدم: اللابتوب، هارد خارجي، أو مجلد البرنامج بالهاتف).
class ArchiveCtx {
  ArchiveCtx._(this.store, this.mirror, this.undo);
  final ArchiveStore store;

  /// التراجع عن آخر العمليات.
  final ArchiveUndo undo;

  /// النسخة المتزامنة داخل نيكسا (تتحدث بعد كل حفظ).
  final ArchiveMirror mirror;

  /// وقت الفتح: ملفات انمسحت من مجلد الجهاز ورجعت من نسخة نيكسا (يبين للمستخدم).
  final restored = <String>[];

  /// مجلد الأرشيف كله رجع من نسخة نيكسا (كم ملف). 0 = ما احتاج.
  int restoredAll = 0;

  /// كتب صورة من صورها ضاعت (خطأ v0.3.90) وما انلگت بنسخة نيكسا: تبين للمستخدم حتى يعيد إضافتها.
  final missingImages = <ArchiveDoc>[];
  static ArchiveCtx? _current;
  static const _legacyKey = 'archive_root';

  /// حساب نيكسا الشغّال (كل حساب أرشيفه الخاص). null = بدون حسابات (بناء بدون Firebase، أو الاختبار).
  static String? accountUid;
  static String accountEmail = '';

  /// البرنامج فيه حسابات، والعمل الآن بدون حساب: أرشيف مربوط بحساب لا يُفتح إلا بالدخول إليه.
  static bool accountsOn = false;
  static const _guestKey = 'archive_without_account';

  /// اختار المستخدم العمل في الأرشفة بدون حساب على هذا الجهاز.
  static Future<bool> guestAllowed() async => (await SharedPreferences.getInstance()).getBool(_guestKey) ?? false;
  static Future<void> allowGuest() async => (await SharedPreferences.getInstance()).setBool(_guestKey, true);

  /// مكان أرشيف الحساب الشغّال محفوظ بمفتاح خاص بيه.
  static String get _key => accountUid == null ? _legacyKey : '${_legacyKey}_$accountUid';

  static ArchiveCtx? get current => _current;

  /// بعد نقل الأرشيف لجهاز ثاني ومسحه من هذا: البرنامج ينسى مكانه (يرجع لشاشة البداية).
  static Future<void> forget({bool dropMirror = false}) async {
    final c = _current;
    _current = null;
    await (await SharedPreferences.getInstance()).remove(_key);
    // الأرشيف انمسح بطلبك بعد ما انتقل: نسخته داخل نيكسا تنمسح هم (حتى ما يرجع وحده)
    if (dropMirror && c != null) {
      try {
        if (await c.mirror.base.exists()) await c.mirror.base.delete(recursive: true);
        final base = await mirrorBase();
        final roots = await _readRoots(base)
          ..removeWhere((_, v) => v == c.archiveId);
        await _writeRoots(base, roots);
      } catch (_) {}
    }
  }

  String get archiveId => '${store.extra['archiveId']}';

  // ───── النسخة المتزامنة داخل نيكسا ─────

  /// مكان النسخ (الاختبارات تبدّله).
  static Directory? mirrorBaseOverride;

  /// باختبارات البرنامج النسخة تشتغل بس إذا الاختبار حدّد مكانها (حتى ما تبقى مؤقتات شغالة).
  static bool get mirrorOn => mirrorBaseOverride != null || !Platform.environment.containsKey('FLUTTER_TEST');

  static Future<Directory> mirrorBase() async {
    if (mirrorBaseOverride != null) return mirrorBaseOverride!;
    try {
      return Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}archive_mirror');
    } catch (_) {
      return Directory('${Directory.systemTemp.path}${Platform.pathSeparator}nexa_archive_mirror');
    }
  }

  static String _abs(String p) => Directory(p).absolute.path.replaceAll(RegExp(r'[\\/]+$'), '');

  /// أي مجلد أرشيف ← معرّفه (آخر مكان انفتح بيه).
  static Future<Map<String, String>> _readRoots(Directory base) async {
    try {
      final j = jsonDecode(await File('${base.path}${Platform.pathSeparator}roots.json').readAsString()) as Map;
      return {for (final e in j.entries) '${e.key}': '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  /// كل مشروع فُتح على هذا الجهاز وما زال مكانه، حتى ما هو خارج المستندات (قرص آخر، بطاقة ذاكرة).
  static Future<List<String>> knownProjects() async {
    if (!mirrorOn) return const [];
    return [for (final p in (await _readRoots(await mirrorBase())).keys) if (!p.split(RegExp(r'[\\/]')).contains(projectBin) && await hasArchive(p)) p];
  }

  /// قبل النقل: المكان الجديد مسجَّل مع القديم، فإذا انطفأ الجهاز بعد النقل مباشرة يُفتح المشروع من مكانه الجديد وحده.
  static Future<void> projectMoving(String from, String to) async {
    if (!mirrorOn) return;
    try {
      final base = await mirrorBase(), roots = await _readRoots(base), id = roots[_abs(from)] ?? await archiveIdAt(from);
      if (id == null) return;
      roots[_abs(from)] = id;
      roots[_abs(to)] = id;
      await _writeRoots(base, roots);
    } catch (_) {}
  }

  /// مجلد مشروع انتقل من [from] إلى [to] (اسم أو مكان أو المحذوفات): نسخة نيكسا تتبعه، والمكان القديم لم يعد له.
  /// بلا هذا يرجع المشروع القديم من نسخته داخل أي مشروع جديد يُنشأ في مكانه. [to] = null: المكان لمشروع جديد فارغ.
  static Future<void> projectMoved(String from, String? to) async {
    if (!mirrorOn) return;
    try {
      final base = await mirrorBase(), roots = await _readRoots(base), id = roots.remove(_abs(from));
      if (id == null) return;
      if (to != null) roots[_abs(to)] = id;
      await _writeRoots(base, roots);
    } catch (_) {}
  }

  /// مشروع مُسح نهائياً: نسخة نيكسا وسجل التراجع له يُمسحان، إلا إذا كان لمشروع آخر على الجهاز المعرّف نفسه.
  static Future<void> projectWiped(String path) async {
    if (!mirrorOn) return;
    try {
      final base = await mirrorBase(), roots = await _readRoots(base), id = roots.remove(_abs(path));
      if (id == null) return;
      await _writeRoots(base, roots);
      if (roots.containsValue(id)) return;
      for (final d in [Directory('${base.path}${Platform.pathSeparator}$id'), Directory('${base.parent.path}${Platform.pathSeparator}archive_undo${Platform.pathSeparator}$id')]) {
        if (await d.exists()) await d.delete(recursive: true);
      }
    } catch (_) {}
  }

  static Future<void> _writeRoots(Directory base, Map<String, String> roots) async {
    await base.create(recursive: true);
    await writeFileAtomic(File('${base.path}${Platform.pathSeparator}roots.json'), utf8.encode(jsonEncode(roots)));
  }

  /// نسخ نيكسا لأرشيفات ما بقت مستخدمة (انبدلت بالنقل) ومضى عليها 30 يوم بدون تزامن: تنمسح (حتى ما تاكل المساحة).
  static Future<void> _dropStaleMirrors(Directory base, Set<String> live) async {
    try {
      final cut = DateTime.now().subtract(const Duration(days: ArchiveMirror.keepDays));
      await for (final e in base.entries()) {
        if (e is! Directory) continue;
        final id = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
        if (live.contains(id)) continue;
        final meta = File('${e.path}${Platform.pathSeparator}meta.json');
        final at = await meta.exists() ? await meta.lastModified() : (await e.stat()).modified;
        if (at.isBefore(cut)) await e.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// معرّف الأرشيف المكتوب ببياناته (أو نسختها السابقة). ماكو = null.
  static Future<String?> archiveIdAt(String root) async {
    final sep = Platform.pathSeparator;
    for (final n in ['archive.json', 'archive.json.bak']) {
      try {
        final j = jsonDecode(await File('$root$sep.nexa_archive$sep$n').readAsString()) as Map;
        final id = (j['extra'] as Map?)?['archiveId'];
        if (id is String && id.isNotEmpty) return id;
        return null;
      } catch (_) {}
    }
    return null;
  }

  static Future<bool> hasArchive(String root) =>
      File('$root${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json').exists();

  /// المجلد المحفوظ ما بيه أرشيف (تغيّر اسمه أو مكانه من مدير الملفات، أو انمسح):
  /// يدوّر على نفس الأرشيف بمعرّفه بالأماكن [bases] (وجنب المكان القديم). ما لقاه ونسخة نيكسا موجودة =
  /// نفس المكان (الفتح يرجّعه من النسخة). ماكو شي = null (ما ينسوي أرشيف فارغ أبداً).
  static Future<String?> locate(String saved, {Iterable<Directory> bases = const []}) async {
    if (await hasArchive(saved)) return saved;
    final base = await mirrorBase();
    final roots = await _readRoots(base), id = roots[_abs(saved)];
    if (id == null) return null;
    // انتقل بالبرنامج نفسه ولو إلى قرص آخر
    for (final e in roots.entries) {
      if (e.value == id && await hasArchive(e.key) && await archiveIdAt(e.key) == id) return e.key;
    }
    final found = await findExistingArchives([...bases, Directory(saved).parent]);
    for (final c in found) {
      if (await archiveIdAt(c) == id) return c;
    }
    final m = ArchiveMirror(Directory(saved), Directory('${base.path}${Platform.pathSeparator}$id'));
    return m.hasData ? saved : null;
  }

  /// مجلد الأرشيف المحفوظ (null = ما انختار بعد). أول حساب يدخل ياخذ الأرشيف الموجود قبل الحسابات
  /// (إذا مو لحساب ثاني).
  static Future<String?> savedRoot() async {
    final p = await SharedPreferences.getInstance();
    final mine = p.getString(_key);
    if (accountUid == null) return mine != null && await mineOrFree(mine) ? mine : null;
    if (mine != null) return mine;
    final legacy = p.getString(_legacyKey);
    if (legacy == null) return null;
    final owner = await archiveOwnerAt(legacy);
    return owner == null || owner == accountUid ? legacy : null;
  }

  /// صاحب الأرشيف (حساب نيكسا) المكتوب ببياناته. ماكو = null (أرشيف قبل الحسابات).
  static Future<String?> archiveOwnerAt(String root) async {
    final sep = Platform.pathSeparator;
    for (final n in ['archive.json', 'archive.json.bak']) {
      try {
        final j = jsonDecode(await File('$root$sep.nexa_archive$sep$n').readAsString()) as Map;
        final id = (j['extra'] as Map?)?['ownerUid'];
        return id is String && id.isNotEmpty ? id : null;
      } catch (_) {}
    }
    return null;
  }

  /// الأرشيف مسموح للحساب الشغّال؟ (إله، أو قبل الحسابات)
  static Future<bool> mineOrFree(String root) async {
    if (accountUid == null && !accountsOn) return true;
    final o = await archiveOwnerAt(root);
    return o == null || o == accountUid;
  }

  /// المجلد الافتراضي: الهاتف = داخل البرنامج، اللابتوب = المستندات.
  static Future<String> defaultRoot() async {
    final base = Platform.isAndroid || Platform.isIOS ? await getApplicationDocumentsDirectory() : await getApplicationDocumentsDirectory();
    return '${base.path}${Platform.pathSeparator}الأرشفة والترحيل';
  }

  /// الأرشيف المفتوح، أو المحفوظ مكانه على هذا الجهاز لهذا الحساب. لا يوجد = null (لا يُنشأ أرشيف فارغ).
  static Future<ArchiveCtx?> openSaved() async {
    final now = _current;
    if (now != null && (accountUid == null || now.store.extra['ownerUid'] == accountUid)) return now;
    final saved = await savedRoot();
    if (saved == null) return null;
    final at = await locate(saved);
    if (at == null || !await mineOrFree(at)) return null;
    // المفتوح نفسه: لا يُفتح مرتين في الذاكرة (تعديل أحدهما يضيع بالآخر)
    if (now != null && _abs(now.store.root.path) == _abs(at)) return now;
    return open(at);
  }

  /// [replaced]: محتوى المجلد استُبدل الآن بمشروع منقول: نسخة نيكسا السابقة لا ترجع ملفاتها القديمة إليه.
  static Future<ArchiveCtx> open(String root, {bool replaced = false}) async {
    try {
      return await _open(root, replaced);
    } finally {
      openStatus.value = null;
    }
  }

  static Future<ArchiveCtx> _open(String root, bool replaced) async {
    final sep = Platform.pathSeparator;
    final on = mirrorOn;
    final base = await mirrorBase();
    final roots = on ? await _readRoots(base) : <String, String>{};
    final abs = _abs(root);
    final had = await hasArchive(root);
    var id = await archiveIdAt(root) ?? roots[abs];
    // نفس المعرّف بمجلد ثاني لساته موجود = هذا نسخة منه (مو نفس الأرشيف انتقل): إله معرّف ونسخة خاصة
    if (id != null && had) {
      for (final e in roots.entries) {
        if (e.value == id && e.key != abs && await hasArchive(e.key) && await archiveIdAt(e.key) == id) {
          id = null;
          break;
        }
      }
    }
    final restored = <String>[];
    var restoredAll = 0;
    if (id != null && on) {
      final m = ArchiveMirror(Directory(root), Directory('${base.path}$sep$id'));
      try {
        if (replaced && had) {
          await m.reset();
        } else if (!had && m.hasData) {
          openStatus.value = 'مجلد الأرشيف غير موجود: جارٍ استعادته كاملاً من نسخة نيكسا…';
          restoredAll = await m.restoreAll(Directory(root));
        } else if (had) {
          restored.addAll(await m.repair());
        }
      } catch (_) {}
    }
    final s = await ArchiveStore.open(Directory(root));
    screenIndic = s.extra['numerals'] == 'indic';
    seedFormNames(s);
    // كل حساب أرشيفه: أرشيف حساب ثاني ما ينفتح أبداً، وأرشيف قبل الحسابات يصير لهذا الحساب
    final uid = accountUid;
    if (uid == null && accountsOn && '${s.extra['ownerUid'] ?? ''}'.isNotEmpty) {
      throw StateError('هذا المشروع مربوط بحساب (${s.extra['ownerEmail'] ?? ''}): سجّل الدخول به لفتحه');
    }
    if (uid != null) {
      final owner = s.extra['ownerUid'];
      if (owner is String && owner.isNotEmpty && owner != uid) {
        throw StateError('هذا الأرشيف لحساب آخر (${s.extra['ownerEmail'] ?? ''}): لا يُفتح بحسابك. سجّل الدخول بحسابه، أو اختر مجلداً آخر');
      }
      if (owner != uid) {
        s.extra['ownerUid'] = uid;
        s.extra['ownerEmail'] = accountEmail;
        await s.save();
      }
    }
    if (id == null || s.extra['archiveId'] != id) {
      // نسخة مستقلة من مشروع ما زال على هذا الجهاز: لا تتزامن باسمه حتى لا يختلطا
      if (id == null && s.extra['archiveId'] != null) s.extra.remove('syncId');
      s.extra['archiveId'] = id ??= newId();
      await s.save();
    }
    roots
      ..removeWhere((k, v) => v == id && k != abs)
      ..[abs] = id;
    if (on) {
      try {
        await _writeRoots(base, roots);
      } catch (_) {}
      unawaited(_dropStaleMirrors(base, roots.values.toSet()));
    }
    final mirror = ArchiveMirror(Directory(root), Directory('${base.path}$sep$id'), guard: s.exclusive, verify: s.pageOk, needed: () => {for (final d in s.docs) for (final p in d.pages) ArchiveStore.isZipRef(p) ? ArchiveStore.splitZipRef(p).$1 : p});
    if (!on) await mirror.stop();
    // صورة تلفت/انمسحت بالجهاز وقت العرض أو القراءة: تنجاب من نسخة نيكسا وترجع لمكانها
    if (on) s.recover = (ref) => mirror.pageFromCopy(ref, mark: ArchiveStore.zipMark);
    // إصلاح خطأ v0.3.90 (صورة الأصل والمرفق بنفس الاسم): الضايعة ترجع من نسخة نيكسا إذا موجودة
    final hurt = <ArchiveDoc>[];
    if (s.docs.any((d) => d.pages.toSet().length != d.pages.length)) {
      hurt.addAll(await s.repairDuplicatePages((d, i) async {
        final f = mirror.findDeletedByPrefix(s.pendingDir, '${d.id}-$i-');
        return f?.readAsBytes();
      }));
      await s.save();
    }
    await s.purge(); // اللي مرت عليهن 30 يوم بالسلة
    if (s.extra['layoutV'] != 6 && s.docs.any((d) => d.pages.isNotEmpty)) {
      openStatus.value = 'أول فتح بعد التحديث: تُنقل الكتب المصورة إلى مجلدات في أضابيرها (${counted(s.docs.where((d) => d.pages.isNotEmpty).length, 'كتاب')}). لا تُغلق البرنامج… وإذا أُغلق فلن يضيع شيء وسيُكمل في الفتح القادم.';
    }
    await s.relayoutAll(); // الكتب المصورة: مجلد لكل نوع وصنف بالاضبارة (zip القديم يتحول)
    // مجلدات الكتب المصورة لكل اضبارة (حتى الفارغة: بعد النقل أو الإرجاع من نسخة نيكسا ما تنفقد)
    for (final f in s.folders.toList()) {
      try {
        await s.ensurePhotoDirs(f);
      } catch (_) {}
    }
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
    // واجهة الاضبارة الجاهزة (وورد): كل اضبارة إلها واجهة بمجلدها، مرة وحدة
    if (s.extra['builtinCover'] != builtinCoverVersion) {
      try {
        await installBuiltinCover(s, (await rootBundle.load('assets/templates/cover.docx')).buffer.asUint8List());
        for (final f in s.folders.toList()) {
          await writeCover(s, f);
        }
        await s.save();
      } catch (_) {}
    }
    // أضابيري الموجودة تنضاف للمرجع إذا ماكو (مرة وحدة؛ وبعدها كل إضبارة جديدة من شاشة الإضافة)
    if (s.extra['refsLearned'] != true) {
      learnAllFolderRefs(s);
      s.extra['refsLearned'] = true;
    }
    // اضبارة رقمها انكتب ويا اسمها: يتصلّح لرقم بس، وسجلها ينكتب من جديد
    final fixed = await s.fixFolderNumbers();
    await (await SharedPreferences.getInstance()).setString(_key, root);
    final ctx = _current = ArchiveCtx._(s, mirror, ArchiveUndo(s, Directory('${base.parent.path}${sep}archive_undo$sep$id')));
    ctx.restored.addAll(restored);
    ctx.restoredAll = restoredAll;
    ctx.missingImages.addAll(hurt);
    // كل اضبارة إلها سجل ترحيل بمجلدها (حتى الفارغة)، وكل سنة إلها فهرس: مرة وحدة للموجود
    // صور انمسحت ورجعت من النسخة: سجلات اضابيرها تنكتب من جديد (أي سجل قديم رجع وياها ينشال)
    final touched = <ArchiveFolder>{
      for (final f in s.folders)
        if (restored.any((r) => r.startsWith('${s.folderPath(f)}$sep'))) f,
    };
    if (s.extra['registersAll'] != 7) {
      try {
        await ctx.commit(registers: s.folders);
        for (final y in s.years.toList()) {
          await writeIndex(s, y);
        }
        s.extra['registersAll'] = 7; // 7 = إطار جدول الترحيل يكمل بعد الكتاب السادس، 6 = رقم الإضبارة بترتيب الورقة في العناوين والواجهة والفهرس، 2 = وياها سجل أرقام الكتب لكل قسم، 3 = ملفات الكتب المصورة ونماذج كل الأصناف، 4 = واجهة وورد لكل اضبارة، 5 = فهرس لكل قسم بمجلده
        await s.save();
      } catch (_) {}
    } else if (fixed.isNotEmpty || touched.isNotEmpty) {
      try {
        await ctx.commit(registers: {...fixed, ...touched});
      } catch (_) {}
    }
    unawaited(cleanTemp());
    // بقايا انطفاء بالنص (صورة ما إلها كتاب) تنحفظ جانباً 30 يوم
    try {
      await s.cleanOrphans();
    } catch (_) {}
    // بعد كل حفظ النسخة داخل نيكسا تتحدث، وهسه أول تزامن (يبني النسخة إذا ناقصة)
    s.onSaved = mirror.schedule;
    await ctx.undo.start();
    unawaited(mirror.now());
    return ctx;
  }

  static void close() {
    _current = null;
    OtherStore.forget();
  }

  /// شنو يسوي وقت الفتح (يبين تحت مؤشر الانتظار، حتى الفتح الطويل ما يبين معلّك).
  static final openStatus = ValueNotifier<String?>(null);

  /// الملفات المؤقتة (نسخ الصور المختارة، صفحات PDF، صور العرض من الـ zip) الأقدم من يوم تنمسح،
  /// حتى المؤقت ما يكبر بمرور الشهور. ملفات نيكسا بس (بأسمائها)، والأرشيف نفسه ما ينمس.
  static Future<int> cleanTemp({DateTime? now}) async {
    final cut = (now ?? DateTime.now()).subtract(const Duration(days: 1));
    final ours = RegExp(r'^(in|scan|merge|att|pdf|upright|ocr)_\d{10,}');
    var n = 0;
    Future<void> sweep(Directory d, bool Function(String) pick) async {
      if (!await d.exists()) return;
      await for (final e in d.entries()) {
        if (e is! File || !pick(e.uri.pathSegments.last)) continue;
        try {
          if ((await e.lastModified()).isBefore(cut)) {
            await e.delete();
            n++;
          }
        } catch (_) {}
      }
    }

    try {
      await sweep(Directory.systemTemp, ours.hasMatch);
      await sweep(Directory('${Directory.systemTemp.path}${Platform.pathSeparator}nexa_pages'), (_) => true);
    } catch (_) {}
    return n;
  }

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

  /// [picked]: المستخدم اختار [folder]؛ وإلا هي أي إضبارة من السنة (لمعرفة أرقام أضابيرها فقط).
  /// يقرا الكتاب بـ Gemini من صورة صفحته الأولى. null = ماكو نت/مفتاح أو ما انفهم الجواب (يرجع للقارئ الداخلي).
  /// شكل الأرقام في شاشات الأرشفة (يُحفظ مع الأرشيف).
  Future<void> setNumerals(bool indic) async {
    screenIndic = indic;
    store.extra['numerals'] = indic ? 'indic' : 'west';
    await store.save();
  }

  Future<ReadResult?> aiRead(File firstPage, DocKind kind, ArchiveFolder? folder, {bool force = false, bool picked = true, String? year, void Function(ReadResult first)? onFirst}) async {
    final c = ai;
    if (c == null || !c.first.hasKey) return null;
    // النت انقطع قبل شوية: باقي الكتب بالدفعة تنقرا بالقارئ الداخلي مباشرة (بدون انتظار كل مرة)
    if (!force && _aiDownUntil != null && DateTime.now().isBefore(_aiDownUntil!)) return null;
    try {
      final pages = await aiPages(await firstPage.readAsBytes());
      Object? err;
      final r = await aiReadDocument(store, c.first, pages, kind, folder,
          second: c.second,
          judge: c.judge,
          picked: picked,
          year: year,
          onFirst: onFirst,
          after: onFirst == null ? null : const Duration(seconds: 12),
          judgeTimeout: onFirst == null ? null : const Duration(seconds: 20),
          onError: (e) => err = e);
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
  Future<void> commit({Iterable<ArchiveFolder> registers = const []}) => store.exclusive(() => _commit(registers));

  /// نماذج ما انكتبت (الملف مفتوح بإكسل باللابتوب، أو المكان ما يسمح): الاضبارة/القسم/السنة ← السبب.
  /// تنعاد وحدها بكل حفظ جاي، والشاشات تبين تنبيه بزر «إعادة».
  final unwritten = <String, String>{};
  final formsIssue = ValueNotifier<int>(0);
  final _badSecs = <String>{}, _badYears = <String>{};

  /// سجلات هذا القسم وفهرس السنة تُكتب من جديد مع الحفظ القادم (حتى لو لم تتغير إضبارة فيه).
  void rewrite(ArchiveSection sec) {
    _badSecs.add(sec.id);
    _badYears.add(sec.yearId);
  }

  void rewriteYear(String yearId) => _badYears.add(yearId);

  /// يتراجع عن عملية (أو يعيدها) ويعيد كتابة نماذج ما تغيّر.
  Future<UndoReport> undoStep(UndoStep step) => store.exclusive(() async {
        final rep = await undo.undo(step);
        rep.years.forEach(rewriteYear);
        for (final x in store.sections) {
          if (rep.years.contains(x.yearId)) _badSecs.add(x.id);
        }
        await _commit(rep.folders);
        return rep;
      });

  String _why(Object e) => e is FileSystemException ? 'الملف مفتوح في برنامج آخر (مثل إكسل) أو المكان لا يسمح بالكتابة: أغلقه واضغط «إعادة»' : friendlyError(e);

  Future<void> _commit(Iterable<ArchiveFolder> registers) async {
    await store.save();
    final years = <String>{..._badYears.where((y) => store.years.any((x) => x.id == y))};
    final secs = <ArchiveSection>{...store.sections.where((x) => _badSecs.contains(x.id))};
    // أي اضبارة ناقصها شي مطلوب (اضبارة جديدة من أي مكان، أو صنف انضاف نموذجه)، أو نموذجها ما انكتب قبل
    final all = registers.toSet();
    final sep = Platform.pathSeparator;
    for (final f in store.folders) {
      if (all.contains(f)) continue;
      if (unwritten.containsKey(f.id)) {
        all.add(f);
        continue;
      }
      try {
        if (store.photoDirsOf(f).any((z) => !Directory('${store.root.path}$sep$z').existsSync())) all.add(f);
        // الواجهة ناقصة (اضبارة قديمة، انمسحت، أو بعدها zip من الإصدار القبله)
        if (coverTemplate(store) != null && !File('${store.root.path}$sep${coverPath(store, f)}').existsSync()) all.add(f);
      } catch (_) {}
    }
    // نموذج مفتوح ببرنامج ثاني ما يوقف الباقي: كل الاضابير تنكتب، والي ما انكتب ينعاد بعدين
    for (final f in all) {
      try {
        years.add(store.yearOf(store.sectionOf(f)).id);
        secs.add(store.sectionOf(f));
        await writeRegisters(store, f);
        unwritten.remove(f.id);
      } catch (e) {
        unwritten[f.id] = 'نموذج إضبارة «${f.name}»: ${_why(e)}';
      }
    }
    // سجل أرقام الكتب (صادرة/واردة) لكل قسم تغيّر
    for (final sec in secs) {
      try {
        await writeSectionBooks(store, sec);
        _badSecs.remove(sec.id);
        unwritten.remove('sec:${sec.id}');
      } catch (e) {
        _badSecs.add(sec.id);
        unwritten['sec:${sec.id}'] = 'سجل أرقام الكتب لقسم «${sec.name}»: ${_why(e)}';
      }
    }
    // قسم ناقصه فهرس أضابيره بمجلده (قسم جديد، أو أرشيف من الإصدار القبله: الفهرس جان بمجلد السنة)
    for (final sec in store.sections) {
      try {
        final yr = store.years.firstWhere((x) => x.id == sec.yearId);
        if (!File('${store.root.path}$sep${sectionIndexPath(yr, sec)}').existsSync()) years.add(yr.id);
      } catch (_) {}
    }
    // فهرس أضابير كل قسم ينحدّث وياها
    for (final y in years) {
      final yr = store.years.where((x) => x.id == y).firstOrNull;
      if (yr == null) continue;
      try {
        await writeIndex(store, yr);
        _badYears.remove(y);
        unwritten.remove('year:$y');
      } catch (e) {
        _badYears.add(y);
        unwritten['year:$y'] = 'فهرس الأضابير ${yr.year}: ${_why(e)}';
      }
    }
    if (store.placeIssue != null) {
      unwritten['photos'] = 'بعض الكتب المصورة لم تُنقل إلى مجلد الكتب المصورة في إضبارتها (صورها سليمة في مكانها): ${store.placeIssue}';
    } else {
      unwritten.remove('photos');
    }
    // اضبارة انشالت من البيانات: تنبيهها يروح
    unwritten.removeWhere((k, _) => k != 'photos' && !k.contains(':') && !store.folders.any((f) => f.id == k));
    formsIssue.value++;
    await store.save();
    committed?.call();
  }

  /// بعد كل حفظ (المزامنة بين الأجهزة ترفعه بعد ثوانٍ).
  static void Function()? committed;

  // ───── القارئ ─────

  OcrEngine? _engine;
  bool _engineTried = false;

  /// محرك قراءة العربي المحلي (بدون إنترنت): اللابتوب برنامج Tesseract المرفق، والهاتف المكتبة المدمجة.
  Future<OcrEngine?> engine() async {
    if (_engineTried) return _engine;
    _engineTried = true;
    _engine = await localOcrEngine();
    return _engine;
  }

  /// صورة كتاب مقلوبة أو على جنب تُعدَّل وحدها (بلا إنترنت، في أقل من ثانية للمعدولة). غير المحسومة تبقى كما هي.
  Future<File> upright(File f) async {
    try {
      final e = await engine();
      if (e == null) return f;
      final q = await uprightTurns(e, await f.readAsBytes());
      return q == 0 ? f : await turnPage(f, q);
    } catch (_) {
      return f;
    }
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

OcrEngine? _shared;
bool _sharedTried = false;

/// محرك قراءة العربي المحلي المشترك (للأرشفة ولأدوات PDF): بدون إنترنت.
Future<OcrEngine?> localOcrEngine() async {
  if (_sharedTried) return _shared;
  _sharedTried = true;
  OcrEngine? found;
    try {
      final tessdata = await ArchiveCtx._tessdata();
      if (Platform.isAndroid) {
        found = ChannelTesseract(tessdata);
      } else if (Platform.isWindows) {
        // المرفق مع البرنامج أولاً، وإذا ما موجود (نسخة تطوير) المنصّب بالجهاز
        for (final exe in [
          File('${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}tesseract${Platform.pathSeparator}tesseract.exe'),
          File('${Platform.environment['ProgramFiles'] ?? r'C:\Program Files'}\\Tesseract-OCR\\tesseract.exe'),
        ]) {
          if (await exe.exists()) {
            found = ProcessTesseract(exe.path, tessdata);
            break;
          }
        }
      } else {
        final r = await Process.run('which', ['tesseract']);
        if (r.exitCode == 0) found = ProcessTesseract('${r.stdout}'.trim(), tessdata);
      }
    } catch (_) {
      found = null;
    }
  _shared = found;
  return found;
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
  final bytes = await s.pageBytes(d.pages.first);
  if (bytes == null) return null;
  final im = img.decodeImage(bytes);
  return im == null ? null : img.bakeOrientation(im);
}
