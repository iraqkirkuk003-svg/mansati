import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../common/pick.dart' show messengerOf;
import '../../core/archive/archive_import_years.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_move.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/archive_transfer.dart' show archiveFolderName;
import '../../core/archive/folder_refs.dart';
import '../../app_state.dart';
import '../../core/errors.dart';
import '../account/account_screen.dart';
import '../account/profile_screen.dart';
import '../../glass.dart';
import '../../surfaces.dart';
import '../common/recent_files.dart';
import '../common/output.dart';
import '../common/pick.dart' show runWithProgress;
import 'archive_auto_sync.dart';
import 'archive_ctx.dart';
import 'doc_screen.dart';
import 'archive_sync_ui.dart';
import 'project_copies_screen.dart';
import 'archive_transfer_ui.dart';
import 'archive_versions_screen.dart';
import 'device_folder.dart';
import 'folder_refs_ui.dart';
import 'folder_rename_ui.dart';
import 'folder_screen.dart';
import 'forms_delete_screen.dart';
import 'forms_issue_banner.dart';
import 'new_year.dart';
import 'manual_doc_screen.dart';
import 'reference_screen.dart';
import '../common/search_box.dart';
import '../../core/ar_text.dart';
import '../../core/archive/section_keys.dart';
import 'add_folder_dialog.dart';
import 'archive_edit_ui.dart';
import 'archive_setup.dart';

/// قسم الأرشفة والترحيل: السنة ← القسم ← الاضبارة، وكل اضبارة بيها وثائقها الصادرة والواردة.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({super.key});
  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

/// من هذا العرض وفوك (الحاسبة، التابلت بالعرض): لوحة جانبية للأقسام وشبكة للأضابير.
const wideArchiveWidth = 1000.0;

class _ArchiveScreenState extends State<ArchiveScreen> {
  ArchiveCtx? _ctx;
  bool _loading = true;
  String? _yearId;
  String _query = '';
  String? _secId; // القسم المفتوح بشاشة الحاسبة (عريضة)
  List<File> _received = const [];
  bool _needLogin = false; // حسابات نيكسا مشغّلة وماكو حساب داخل

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // كل شخص بحسابه: بدون حساب ما ينفتح أرشيف
    final accounts = AppScope.maybeRead(context)?.accounts;
    if (accounts != null && accounts.active == null && !await ArchiveCtx.guestAllowed()) {
      if (!mounted) return;
      ArchiveCtx.close();
      setState(() {
        _needLogin = true;
        _loading = false;
        _ctx = null;
      });
      return;
    }
    _needLogin = false;
    // الأرشيف المفتوح لحساب ثاني (تبدّل الحساب): يتسكّر
    final open = ArchiveCtx.current;
    if (open != null && ArchiveCtx.accountUid != null && open.store.extra['ownerUid'] != ArchiveCtx.accountUid) ArchiveCtx.close();
    final savedPath = await ArchiveCtx.savedRoot();
    var saved = ArchiveCtx.current;
    if (saved == null && savedPath != null) {
      // المجلد تغيّر اسمه أو مكانه من مدير الملفات (أو انمسح): يدوّر عليه بدل ما يفتح أرشيف فارغ
      String? at;
      try {
        at = await ArchiveCtx.locate(savedPath, bases: await _bases(ask: false));
      } catch (_) {}
      if (at != null) {
        saved = await _tryOpen(at);
        if (saved != null && at != savedPath) _snack('تغيّر اسم مجلد الأرشيف أو مكانه، وقد عُثر عليه وفُتح: $at');
      }
    }
    // البرنامج انحذف وانصب من جديد (أو الإعدادات انمسحت، أو المجلد تغيّر اسمه): يلكى الأرشيف بمكانه ويكمل عليه
    if (saved == null) {
      String? found;
      try {
        found = await _findOld(ask: false);
      } catch (_) {}
      if (found != null) {
        saved = await _tryOpen(found);
        if (saved != null) _snack('عُثر على أرشيفك السابق وفُتح: $found');
      } else if (savedPath != null) {
        _snack('مجلد الأرشيف غير موجود في مكانه ($savedPath). إذا غيّرت اسمه فاختر «فتح أرشيف سابق».');
      }
    }
    if (!mounted) return;
    setState(() {
      _ctx = saved;
      _loading = false;
      _yearId = saved == null ? null : _latestYear(saved.store);
    });
    _checkReceived();
    if (saved != null) {
      autoArchiveDrive(saved);
      _reportRestored(saved);
    }
  }

  /// استُعيدت ملفات من نسخة نيكسا وقت الفتح: يگلّك شنو رجع.
  Future<void> _reportRestored(ArchiveCtx c) async {
    if (c.missingImages.isNotEmpty && mounted) {
      final s = c.store;
      final lines = [
        for (final d in c.missingImages.take(20))
          '• ${d.kind.label} ${showNumber(d.number)} — إضبارة «${s.folders.where((f) => f.id == d.folderId).firstOrNull?.name ?? ''}»',
      ];
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('archive_missing_images'),
          title: const Text('كتب ناقصة صورة'),
          content: SingleChildScrollView(
            child: Text('في التحديث السابق، أخذت صورة الأصل ومرفقها الاسم نفسه في الكتب ذات الأرقام الصغيرة التي لها مرفقات، فضاعت إحداهما. '
                'لم يُعثر على الصورة الضائعة لهذه الكتب في نسخة نيكسا، فافتح كل كتاب واضغط «إضافة مرفق» وأضف صورته من جديد (من مجلد الماسح الضوئي أو الصور):\n'
                '${lines.join('\n')}${c.missingImages.length > 20 ? '\n… و${c.missingImages.length - 20} أخرى' : ''}'),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    if (c.store.strays.isNotEmpty && mounted) {
      final l = [...c.store.strays];
      c.store.strays.clear();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('archive_strays'),
          title: const Text('صور ليست لأي وثيقة'),
          content: SingleChildScrollView(
            child: Text('وُجدت ${counted(l.length, 'صورة')} في مجلدات الكتب المصورة ولم تُضف من نيكسا، فلا سجل لها. نُقلت إلى مجلد «${ArchiveStore.strayDir}» داخل الأرشيف ولم يُحذف منها شيء.\n'
                'لإضافتها: «إضافة وثيقة» ← «من مجلد أو قرص» واختر ذلك المجلد.\n\n'
                '${[for (final x in l.take(12)) '• ${x.replaceAll(RegExp(r'[\\/]+'), ' / ')}'].join('\n')}${l.length > 12 ? '\n… و${l.length - 12} غيرها' : ''}', style: const TextStyle(height: 1.6)),
          ),
          actions: [FilledButton(key: const Key('archive_strays_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    if (c.restored.isEmpty && c.restoredAll == 0) return;
    final names = [for (final r in c.restored.take(12)) '• ${r.replaceAll(RegExp(r'[\\/]+'), ' / ')}'];
    final more = c.restored.length - names.length;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('استُعيدت ملفات من نسخة نيكسا'),
        content: SingleChildScrollView(
          child: Text(c.restoredAll > 0
              ? 'لم يكن مجلد الأرشيف موجوداً في الجهاز، فاستُعيد كاملاً من النسخة داخل نيكسا (${counted(c.restoredAll, 'ملف')}).'
              : 'حُذفت هذه الملفات من مجلد الأرشيف في الجهاز، فاستُعيدت تلقائياً من النسخة داخل نيكسا:\n${names.join('\n')}${more > 0 ? '\n… و${counted(more, 'ملف')} ثاني' : ''}'),
        ),
        actions: [FilledButton(key: const Key('archive_restored_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );
  }

  /// أماكن البحث عن مجلد الأرشيف: المستندات (ومجلداتها) ومجلد البرنامج.
  Future<List<Directory>> _bases({required bool ask}) async {
    final bases = <Directory>[Directory(await ArchiveCtx.defaultRoot()).parent];
    var dev = await DeviceFolder.info();
    if (dev != null && !dev.granted && ask && mounted) {
      await _deviceFolderPermission();
      dev = await DeviceFolder.info();
    }
    if (dev != null && dev.granted) bases.insert(0, Directory(dev.docs));
    return bases;
  }

  /// «توحيد اسم المجلد»: الأرشيف ينتقل للاسم الثابت «الأرشفة والترحيل» بالمستندات.
  /// بنفس القرص = إعادة تسمية (بلحظة، ما ينسخ)، وبقرص ثاني = نسخ كل ملف والتأكد منه وبعدها بس يمسح القديم.
  Future<void> _unifyName() async {
    final c = _ctx;
    if (c == null) return;
    final target = await _fixedRoot();
    final from = c.store.root.absolute.path;
    if (!mounted) return;
    if (Directory(target).absolute.path == from) {
      _snack('مجلد أرشيفك اسمه «$archiveFolderName» مسبقاً');
      return;
    }
    if (await dirHasFiles(Directory(target))) {
      _snack('يوجد مجلد «$archiveFolderName» فيه ملفات في المكان الجديد. افتحه أو غيّر اسمه أولاً حتى لا تختلط الملفات.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('توحيد اسم المجلد'),
        content: Text('مجلد الأرشيف ينتقل:\nمن: $from\nإلى: $target\n\nيُنقل عملك كله معه، ويتعرّف البرنامج على المكان الجديد تلقائياً.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_unify_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('توحيد')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await c.store.save();
      await c.mirror.stop();
      final t = Directory(target);
      var renamed = false;
      try {
        if (await t.exists()) await t.delete(recursive: true); // فارغ (تأكدنا فوق)
        await t.parent.create(recursive: true);
        await c.store.root.rename(t.path);
        renamed = true;
      } catch (_) {}
      if (!renamed) await moveArchiveTree(c.store.root, t);
      final n = await _tryOpen(t.path);
      if (n == null || !mounted) return;
      setState(() {
        _ctx = n;
        _yearId = _latestYear(n.store);
      });
      _snack('أصبح اسم المجلد «$archiveFolderName»: ${t.path}');
    } catch (e) {
      // ما انتقل: يرجع يشتغل بالمكان القديم
      final back = await _tryOpen(from);
      if (mounted && back != null) setState(() => _ctx = back);
      _snack('لم يتغيّر شيء، وعملك باقٍ في مكانه: ${friendlyError(e)}');
    }
  }

  /// أرشيف وصل من الجهاز الثاني بالواي فاي: يطلع تنبيه للدمج.
  Future<void> _checkReceived() async {
    final r = await receivedArchives();
    if (mounted) setState(() => _received = r);
  }

  Future<void> _sync() async {
    final c = _ctx;
    if (c == null) return;
    final go = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => ProjectCopiesScreen(ctx: c)));
    if (!mounted) return;
    setState(() {});
    if (go == 'move_out') return _moveOut();
    if (go == 'move_in') return _moveIn();
    _checkReceived();
  }

  Future<ArchiveCtx?> _tryOpen(String root) async {
    try {
      final c = await ArchiveCtx.open(root);
      // المزامنة التلقائية بين الأجهزة (إذا مشغّلة): هسه وكل ١٠ دقايق
      unawaited(ArchiveAutoSync.instance.start());
      return c;
    } catch (e) {
      _snack('تعذّر فتح الأرشيف: ${friendlyError(e)}');
      return null;
    }
  }

  void _snack(String m) {
    // الرسالة الجديدة تبدّل ما قبلها فوراً (لا تنتظر دورها)
    messengerOf(mounted ? context : null)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  /// يدوّر على أرشيف نيكسا سابق: المستندات (ومجلداتها)، ومجلد البرنامج. بالهاتف يحتاج إذن الملفات
  /// ([ask] = يطلبه إذا ما مفعّل). أكثر من واحد ← تختار. يرجع المسار أو null.
  Future<String?> _findOld({required bool ask}) async {
    final bases = await _bases(ask: ask);
    // أرشيف حساب ثاني بنفس الجهاز ما يطلع (كل حساب يشوف أرشيفه بس)
    final found = [
      for (final f in await findExistingArchives(bases))
        if (await ArchiveCtx.mineOrFree(f)) f,
    ];
    if (found.isEmpty) {
      if (ask) _snack('لم يُعثر على أرشيف سابق في المستندات');
      return null;
    }
    if (found.length == 1 || !mounted) return found.first;
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('عُثر على أكثر من أرشيف: اختر الأرشيف الذي تريد المتابعة عليه')),
          for (final f in found)
            ListTile(leading: const Icon(Icons.inventory_2_rounded), title: Text(f.split(RegExp(r'[\\/]')).last), subtitle: Text(f), onTap: () => Navigator.pop(ctx, f)),
        ]),
      ),
    );
  }

  /// مكان الأرشيف الثابت بهذا الجهاز: المستندات ← «الأرشفة والترحيل» (بالهاتف بإذن الملفات، وبدونه داخل البرنامج).
  Future<String> _fixedRoot() async {
    var info = await DeviceFolder.info();
    if (info != null && !info.granted && mounted) {
      await _deviceFolderPermission();
      info = await DeviceFolder.info();
    }
    final base = info != null && info.granted ? '${info.docs}${Platform.pathSeparator}$archiveFolderName' : await ArchiveCtx.defaultRoot();
    // الحساب الثاني بالجهاز: مجلده الخاص جنب الأول (ما يكتب بأرشيف غيره)
    if (await ArchiveCtx.mineOrFree(base)) return base;
    final who = ArchiveCtx.accountEmail.split('@').first.replaceAll(RegExp(r'[^\w\u0600-\u06FF.-]'), '');
    return '$base - ${who.isEmpty ? 'حساب ثاني' : who}';
  }

  Future<bool> _filesAccess() async {
    var info = await DeviceFolder.info();
    if (info == null || info.granted) return true;
    if (!mounted) return false;
    await _deviceFolderPermission();
    info = await DeviceFolder.info();
    if (info == null || !info.granted) {
      _snack('لا يمكن البحث عن المجلد المنسوخ دون إذن الوصول إلى الملفات');
      return false;
    }
    return true;
  }

  /// نقل الأرشيف من جهاز ثاني لهذا الجهاز (مع مقارنة قبل أي تغيير).
  Future<void> _moveIn() async {
    final root = _ctx == null ? await _fixedRoot() : _ctx!.store.root.path;
    if (!mounted) return;
    final c = await receiveArchive(context, current: _ctx, fixedRoot: root, ensureFilesAccess: _filesAccess);
    if (c == null || !mounted) return;
    setState(() {
      _ctx = c;
      _yearId = _latestYear(c.store);
    });
    _checkReceived();
  }

  /// مشاريع هذا الجهاز: فتح أحدها، أو مشروع جديد، أو جلب مشروع. كل مشروع مجلد مستقل في المستندات ولا يختلط بغيره.
  Future<void> _projects() async {
    final bases = await _bases(ask: true), now = _ctx?.store.root.absolute.path;
    final found = <(String, int, int)>[];
    for (final f in await findExistingArchives(bases)) {
      if (!await ArchiveCtx.mineOrFree(f)) continue;
      final n = await archiveCounts(f);
      found.add((f, n.$1, n.$2));
    }
    if (now != null && !found.any((x) => x.$1 == now)) found.insert(0, (now, _ctx!.store.folders.length, _ctx!.store.docs.length));
    if (!mounted) return;
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('مشاريع الأرشفة على هذا الجهاز', style: TextStyle(fontWeight: FontWeight.w700))),
            for (final (f, folders, docs) in found)
              ListTile(
                key: Key('project_${f.split(RegExp(r'[\\/]')).last}'),
                leading: Icon(f == now ? Icons.check_circle_rounded : Icons.inventory_2_rounded),
                title: Text(f.split(RegExp(r'[\\/]')).last),
                subtitle: Text('${counted(folders, 'إضبارة')} • ${counted(docs, 'وثيقة')}\n$f', maxLines: 3, overflow: TextOverflow.ellipsis),
                selected: f == now,
                onTap: () => Navigator.pop(ctx, f),
              ),
            const Divider(),
            ListTile(key: const Key('project_new'), leading: const Icon(Icons.create_new_folder_rounded), title: const Text('مشروع جديد'), subtitle: const Text('مجلد مستقل باسم تختاره'), onTap: () => Navigator.pop(ctx, '__new__')),
            ListTile(key: const Key('project_bring'), leading: const Icon(Icons.move_down_rounded), title: const Text('جلب مشروع من أي مكان'), subtitle: const Text('مجلد، قرص، ملف حزمة، واي فاي، أو Google Drive'), onTap: () => Navigator.pop(ctx, '__bring__')),
          ]),
        ),
      ),
    );
    if (act == null || act == now || !mounted) return;
    if (act == '__bring__') return _bringProject();
    if (act != '__new__') return _switchProject(act);
    final at = await _newProjectFolder('مشروع جديد');
    if (at != null) await _switchProject(at);
  }

  /// مجلد فارغ في المستندات باسم يكتبه المستخدم (null: ألغى أو الاسم مستخدم).
  Future<String?> _newProjectFolder(String title) async {
    final name = safeFolderName(await _ask(title, label: 'اسم المشروع (مثل: أرشيف 2027)') ?? '');
    if (name.isEmpty || !mounted) return null;
    final at = '${Directory(await _fixedRoot()).parent.path}${Platform.pathSeparator}$name';
    if (await dirHasFiles(Directory(at))) {
      _snack('يوجد مجلد «$name» فيه ملفات: اختر اسماً آخر');
      return null;
    }
    return at;
  }

  /// يحفظ المشروع المفتوح ويفتح غيره. إن تعذّر الفتح يعود إلى الأول.
  Future<void> _switchProject(String path) async {
    final from = _ctx?.store.root.path;
    await _ctx?.store.save();
    await _ctx?.mirror.stop();
    ArchiveCtx.close();
    final c = await _tryOpen(path) ?? (from == null ? null : await _tryOpen(from));
    if (!mounted) return;
    setState(() {
      _ctx = c;
      _secId = null;
      _query = '';
      _yearId = c == null ? null : _latestYear(c.store);
    });
    if (c != null && c.store.root.path == path) _snack('المشروع المفتوح: ${path.split(RegExp(r'[\\/]')).last}');
  }

  /// جلب مشروع: يُدمج مع المفتوح (بعد المقارنة)، أو يبقى مشروعاً مستقلاً.
  Future<void> _bringProject() async {
    final cur = _ctx;
    if (cur == null || cur.store.years.isEmpty) return _moveIn();
    final merge = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('أين يوضع المشروع؟'),
        content: const Text('مشروع مستقل: مجلد خاص به، ولا يتغير مشروعك المفتوح.\nدمج: تظهر مقارنة قبل أي تغيير، ثم يُضاف الناقص إلى المشروع المفتوح.', style: TextStyle(height: 1.7)),
        actions: [
          TextButton(key: const Key('bring_merge'), onPressed: () => Navigator.pop(ctx, true), child: const Text('دمج')),
          FilledButton(key: const Key('bring_apart'), onPressed: () => Navigator.pop(ctx, false), child: const Text('مشروع مستقل')),
        ],
      ),
    );
    if (merge == null || !mounted) return;
    if (merge) return _moveIn();
    final at = await _newProjectFolder('اسم المشروع بعد جلبه');
    if (at == null || !mounted) return;
    final from = cur.store.root.path;
    await cur.store.save();
    if (!mounted) return;
    final c = await receiveArchive(context, fixedRoot: at, ensureFilesAccess: _filesAccess);
    if (!mounted) return;
    if (c == null) {
      // لم يُجلب: المفتوح كما هو (قد يكون فُتح غيره أثناء المحاولة)
      if (ArchiveCtx.current?.store.root.path != from) await _switchProject(from);
      return;
    }
    await cur.mirror.stop();
    setState(() {
      _ctx = c;
      _secId = null;
      _yearId = _latestYear(c.store);
    });
  }

  /// نقل الأرشيف من هذا الجهاز لجهاز ثاني (وبعد التأكد: مسحه من هنا إذا تريد).
  Future<void> _moveOut() async {
    final c = _ctx;
    if (c == null) return;
    final gone = await sendArchive(context, c);
    if (!mounted) return;
    if (gone) {
      setState(() {
        _ctx = null;
        _yearId = null;
      });
      _snack('حُذف الأرشيف من هذا الجهاز. تابع عملك على الجهاز الجديد.');
    } else {
      setState(() {});
    }
  }

  Future<void> _openOld() async {
    final f = await _findOld(ask: true);
    if (f == null || !mounted) return;
    final c = await _tryOpen(f);
    if (c == null || !mounted) return;
    setState(() {
      _ctx = c;
      _yearId = _latestYear(c.store);
    });
    _snack('فُتح الأرشيف: $f');
  }

  /// اختيار مجلد الأرشيف: مجلد عمل ظاهر بالجهاز باسم تختاره، داخل البرنامج، أو أي مكان (باللابتوب).
  Future<void> _chooseRoot() async {
    final def = await ArchiveCtx.defaultRoot();
    final dev = await DeviceFolder.info();
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('مكان الأرشيف: تُحفظ فيه كل السنوات والأقسام والأضابير والوثائق والنماذج والسجلات', textAlign: TextAlign.center),
          ),
          if (dev != null)
            ListTile(
              key: const Key('archive_root_device'),
              leading: const Icon(Icons.create_new_folder_rounded),
              title: const Text('مجلد «$archiveFolderName» في الجهاز'),
              subtitle: Text(Platform.isAndroid ? 'يظهر في مدير الملفات: المستندات ← $archiveFolderName' : 'في المستندات: ${dev.docs}', maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, '__device__'),
            ),
          ListTile(
            key: const Key('archive_root_default'),
            leading: const Icon(Icons.folder_rounded),
            title: Text(Platform.isAndroid ? 'داخل البرنامج (لا يظهر، ويُحذف إذا حذفت البرنامج)' : 'مجلد المستندات'),
            subtitle: Text(def, maxLines: 2, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.pop(ctx, def),
          ),
          if (!Platform.isAndroid && !Platform.isIOS)
            ListTile(
              key: const Key('archive_root_pick'),
              leading: const Icon(Icons.drive_folder_upload_rounded),
              title: const Text('اختر أي مكان (مثل قرص خارجي)'),
              onTap: () async {
                final p = await FilePicker.getDirectoryPath(dialogTitle: 'اختر مجلد الأرشيف');
                if (ctx.mounted) Navigator.pop(ctx, p);
              },
            ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    var target = choice;
    if (choice == '__device__') {
      final t = await _deviceFolder();
      if (t == null) return;
      target = t;
    }
    await _switchRoot(target);
  }

  /// مجلد عمل باسم يختاره المستخدم بالمستندات (بالهاتف يحتاج إذن الوصول للملفات مرة وحدة).
  Future<String?> _deviceFolder() async {
    var info = await DeviceFolder.info();
    if (info == null || !mounted) return null;
    if (!info.granted) {
      if (!await _deviceFolderPermission()) return null;
      info = await DeviceFolder.info();
      if (info == null || !info.granted) {
        _snack('لم يُفعَّل الإذن: لا يمكن إنشاء المجلد في ذاكرة الجهاز');
        return null;
      }
    }
    // اسم المجلد الرئيسي ثابت بكل جهاز، حتى البرنامج يلگاه وحده بعد النقل إلى جهاز آخر
    return '${info.docs}${Platform.pathSeparator}$archiveFolderName';
  }

  /// إذن «إدارة كل الملفات» بالهاتف (مرة وحدة): يرجع true إذا المستخدم راح للإعدادات ورجع.
  Future<bool> _deviceFolderPermission() async {
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إذن الوصول للملفات'),
        content: const Text('ليصل نيكسا إلى مجلد العمل في ذاكرة الجهاز (ويبقى المجلد حتى لو حُذف البرنامج)، فعّل «السماح بإدارة كل الملفات» لنيكسا في الشاشة التالية، ثم عُد.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_perm_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('فتح الإعدادات')),
        ],
      ),
    );
    if (go != true || !mounted) return false;
    await DeviceFolder.request();
    if (!mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: const Text('بعد تفعيل الإذن عُد إلى هنا واضغط «تم».'),
        actions: [FilledButton(key: const Key('archive_perm_done'), onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
      ),
    );
    return true;
  }

  /// يفتح الأرشيف بالمكان الجديد؛ إذا عندك شغل بمكان ثاني يسألك تنقله وياك.
  Future<void> _switchRoot(String target) async {
    final cur = _ctx;
    final curPath = cur?.store.root.path;
    if (cur != null && curPath != target && await dirHasFiles(cur.store.root)) {
      final targetHas = await dirHasFiles(Directory(target));
      if (!mounted) return;
      final act = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('عملك الحالي'),
          content: Text(targetHas
              ? 'المجلد الجديد يحتوي على أرشيف. هل تريد فتحه؟ (يبقى عملك الحالي في مكانه)'
              : 'هل تريد نقل عملك الحالي (السنوات والأقسام والأضابير والوثائق والنماذج) إلى المجلد الجديد؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            if (!targetHas) TextButton(key: const Key('archive_root_empty'), onPressed: () => Navigator.pop(ctx, 'open'), child: const Text('أرشيف جديد فارغ')),
            FilledButton(
                key: const Key('archive_root_move'),
                onPressed: () => Navigator.pop(ctx, targetHas ? 'open' : 'move'),
                child: Text(targetHas ? 'فتح' : 'نقل')),
          ],
        ),
      );
      if (act == null || !mounted) return;
      if (act == 'move') {
        final done = ValueNotifier<String>('يبدأ النقل…');
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            content: Row(children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(child: ValueListenableBuilder<String>(valueListenable: done, builder: (_, v, __) => Text(v))),
            ]),
          ),
        );
        try {
          await cur.store.save();
          await cur.mirror.stop();
          final n = await moveArchiveTree(cur.store.root, Directory(target), progress: (a, b) => done.value = 'نقل $a من ${counted(b, 'ملف', gen: true)}');
          if (mounted) Navigator.of(context).pop();
          _snack('نُقل عملك (${counted(n, 'ملف')}) إلى: $target');
        } catch (e) {
          if (cur.store.root.existsSync()) cur.mirror.resume();
          if (mounted) Navigator.of(context).pop();
          _snack('لم يُنقل شيء، وعملك باقٍ في مكانه: ${friendlyError(e)}');
          return;
        }
      }
    }
    final c = await _tryOpen(target);
    if (c == null || !mounted) return;
    setState(() {
      _ctx = c;
      _yearId = _latestYear(c.store);
    });
  }

  Future<String?> _ask(String title, {String label = '', String initial = '', TextInputType? keyboard}) async {
    final ctl = TextEditingController(text: initial);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('archive_ask_field'),
          controller: ctl,
          autofocus: true,
          keyboardType: keyboard,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_ask_ok'), onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('حسناً')),
        ],
      ),
    );
    return r?.trim();
  }

  Future<void> _run(void Function(ArchiveStore s) fn) async {
    final c = _ctx!;
    try {
      fn(c.store);
      await c.commit();
      await c.store.ensureFolders();
      if (mounted) setState(() {});
    } catch (e) {
      _snack(e is StateError ? e.message : friendlyError(e));
    }
  }

  Future<void> _addYear() async {
    final v = await _ask('سنة جديدة', label: 'السنة', initial: '${archiveClock().year}', keyboard: TextInputType.number);
    final y = int.tryParse(westernDigits(v ?? ''));
    if (y == null) return;
    await _createYear(y);
  }

  /// [copy]: أضابير السنة السابقة تُنسخ مباشرة (زر «إنشاء سنة»)، وإلا يُسأل.
  Future<void> _createYear(int y, {bool copy = false}) async {
    if (y < 1900 || y > 2200) return _snack('اكتب السنة بأربعة أرقام، مثل ${archiveClock().year}');
    final c = _ctx!;
    if (c.store.years.any((x) => x.year == y)) return _snack('السنة $y موجودة');
    await _run((s) => _yearId = s.addYear(y).id);
    if (!mounted) return;
    // مرجع الأضابير: أقسام السنة الجديدة وأضابيرها تنعمل وحدها
    if (mounted) {
      if (folderRefsOf(c.store).isNotEmpty && c.store.years.any((x) => x.id == _yearId && x.year == y)) {
        final res = applyFolderRefsToYear(c.store, _yearId!);
        await commitRefResult(context, c, res);
        if (mounted) setState(() {});
      }
    }
    // أضابير السنة السابقة التي لم يضفها المرجع
    final from = yearToCopy(c.store, y), id = _yearId;
    if (mounted && from != null && id != null && c.store.years.any((x) => x.id == id && x.year == y)) {
      final n = missingFromYear(c.store, from.id, id);
      if (n > 0 && (copy || await _askCopyYear(from.year, y, n)) && mounted) {
        final res = await runWithProgress(context, 'جارٍ نسخ أقسام ${from.year} وأضابيرها…', () async {
          final res = await copyYearFolders(c.store, from.id, id);
          await c.store.ensureFolders();
          await c.commit(registers: res.added);
          return res;
        });
        if (!mounted) return;
        setState(() {});
        if (res != null) {
          _snack('أُنشئت سنة $y: ${counted(res.addedSections.length, 'قسم')} و${counted(res.added.length, 'إضبارة')}${res.skipped.isEmpty ? '' : '. لم تُنسخ ${res.skipped.length}: ${res.skipped.join('، ')}'}');
        }
      }
    }
    // فهرس الأضابير ثابت لكل سنة: ينكتب من أول ما تنضاف السنة
    for (final x in c.store.years.where((x) => x.id == _yearId).toList()) {
      try {
        await writeIndex(c.store, x);
      } catch (_) {}
    }
  }

  /// بداية العمل على جهاز جديد: الوحدة والسنة والأقسام دفعة واحدة، ثم سجلات كل قسم.
  Future<void> _setup(ArchiveSetup v) async {
    final c = _ctx!, s = c.store;
    if (v.unit.isNotEmpty) s.changeOwnUnit(v.unit);
    if (v.formation.isNotEmpty) s.extra['formation'] = v.formation;
    await _createYear(v.year);
    final y = s.years.where((x) => x.year == v.year).firstOrNull;
    if (y == null || !mounted) return;
    await _run((s) {
      for (final n in v.sections) {
        if (s.sectionsOf(y.id).any((x) => sectionNameKey(x.name) == sectionNameKey(n))) continue;
        c.rewrite(s.addSection(y.id, n));
      }
      _yearId = y.id;
    });
    if (mounted) _snack('جاهز: سنة ${v.year} و${counted(s.sectionsOf(y.id).length, 'قسم')}. أضف وثيقة وستُنشأ إضبارتها وحدها، أو أضف أضابير كل قسم من مرجعه');
  }

  Future<bool> _askCopyYear(int from, int to, int n) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('copy_year_dialog'),
          title: Text('نسخ أضابير سنة $from؟'),
          content: Text('تُضاف إلى سنة $to أقسام $from وأضابيرها (${counted(n, 'إضبارة')}) بأسمائها وأرقامها ونماذجها، بلا كتب. سنة $from تبقى كما هي.', style: const TextStyle(height: 1.7)),
          actions: [
            TextButton(key: const Key('copy_year_no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('سنة فارغة')),
            FilledButton(key: const Key('copy_year_yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('انسخها')),
          ],
        ),
      ) ==
      true;

  /// تعديل رقم السنة: مجلدها وكل الي جوّاه ينتقل، والفهرس والسجلات وسجل أرقام الكتب ينكتبون من جديد
  /// بالرقم الجديد. تواريخ الكتب ثابتة ما تتغير (تاريخ الوثيقة هو المكتوب بيها).
  Future<void> _editYear(ArchiveYear y) async {
    final c = _ctx!;
    final s = c.store;
    final ctl = TextEditingController(text: '${y.year}');
    var gone = false;
    final count = s.docs.where((d) => !d.isDeleted && s.yearOf(s.sectionOf(s.folderOf(d))).id == y.id).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, _) => AlertDialog(
          title: Text('تعديل سنة ${y.year}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                key: const Key('archive_year_edit_field'),
                controller: ctl,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'السنة الصحيحة'),
              ),
              const SizedBox(height: 12),
              Text('يُنقل مجلد السنة بكل أقسامها وأضابيرها وصورها إلى الرقم الجديد، وتُعاد كتابة الفهرس والسجلات.',
                  style: Theme.of(ctx).textTheme.bodySmall),
              if (count > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('تبقى تواريخ الكتب (${counted(count, 'كتاب')}) كما هي: تاريخ الوثيقة ثابت لا يتغير.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            TextButton(
              key: const Key('archive_year_delete'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () {
                gone = true;
                Navigator.pop(ctx, false);
              },
              child: const Text('حذف السنة'),
            ),
            FilledButton(key: const Key('archive_year_edit_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تعديل')),
          ],
        ),
      ),
    );
    if (gone && mounted) {
      final done = await deleteFromArchive(context, c, year: y);
      if (done && mounted) setState(() => _yearId = _latestYear(s));
      return;
    }
    final nv = int.tryParse(westernDigits(ctl.text.trim()));
    if (ok != true || nv == null || nv == y.year || !mounted) return;
    final old = y.year;
    if (s.years.any((o) => o.id != y.id && o.year == nv)) {
      _snack('سنة $nv موجودة');
      return;
    }
    // runWithProgress يبين الخطأ إذا صار (والبيانات ما تنحفظ نص)
    final n = await runWithProgress(context, 'جارٍ تعديل السنة ونقل مجلدها…', () async {
      await s.renameYear(y, nv);
      // السجلات وسجل أرقام الكتب والفهرس بالرقم الجديد
      await c.commit(registers: s.foldersOfYear(y.id));
      await writeIndex(s, y);
      return true;
    });
    if (!mounted) return;
    setState(() {});
    if (n == true) _snack('أصبحت سنة $old ← ${y.year}: نُقل مجلدها وأُعيدت كتابة الفهرس والسجلات (تواريخ الكتب ثابتة)');
  }

  /// سنين مشتغلة بالحاسبة قبل نيكسا (مجلد لكل سنة بيه ملف إكسل لكل اضبارة وفهرس السنة):
  /// يفحص، يبين الملخص، وبعد الموافقة يضيف الأضابير والكتب ويكتب السجلات والفهرس. الأصل ما يتغير.
  Future<void> _importOldYears() async {
    final c = _ctx!;
    final s = c.store;
    final path = await FilePicker.getDirectoryPath(dialogTitle: 'المجلد الذي يحتوي على سنوات الترحيل (مثل «ترحيل الوثائق من 2015 الى 2019»)');
    if (path == null || !mounted) return;
    final plan = await runWithProgress(context, 'جارٍ قراءة السنوات والأضابير…', () => scanOldYears(Directory(path), s));
    if (plan == null || !mounted) return;
    if (plan.every((y) => y.registers.isEmpty && y.index == null)) {
      _snack('لم يُعثر في هذا المجلد على سنوات فيها ملفات أضابير («اضبارة … رقم») أو فهرس');
      return;
    }
    // الأضابير الي مو بالمرجع: لقسم المرجع إذا قسم واحد (مثل «الإدارة»)، وإلا «الإدارة» إذا موجود
    final refSecs = folderRefsOf(s).keys.toList();
    final other = TextEditingController(
        text: refSecs.length == 1
            ? refSecs.single
            : refSecs.firstWhere((k) => arabicKey(k) == arabicKey('الإدارة'), orElse: () => s.sections.any((x) => arabicKey(x.name) == arabicKey('الإدارة')) ? 'الإدارة' : 'أضابير أخرى'));
    final units = unitsOf(plan);
    final own = suggestOwn(s, units);
    // نوع الكتب الي ما مكتوب نوعها بالملاحظات: صادرة (السجلات القديمة)، واردة، أو حسب اسم الدائرة
    var kindPick = 'unit';
    // كتاب تاريخه سنة ثانية (سجل منسوخ من سنة قبلها) ما ينضاف؛ والمكرر بأكثر من اضبارة بأول اضبارة بس
    var onlyOwnYear = true, firstFolderOnly = true;
    final offYear = plan.fold(0, (a, y) => a + y.otherYearRows);
    final secNames = {for (final y in plan) for (final r in y.registers) if (r.section != null) r.section!};
    final allHaveSection = plan.every((y) => y.registers.every((r) => r.section != null));
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        key: const Key('import_years_preview'),
        title: const Text('إضافة السنوات القديمة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final y in plan)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(child: Text('${y.year % 100}'.padLeft(2, '0'))),
                title: Text('سنة ${y.year}'),
                subtitle: Text([
                  '${counted(y.registers.length, 'إضبارة')} • ${counted(y.rows, 'كتاب')}',
                  if (y.registers.any((r) => r.section != null))
                    'القسم: ${{for (final r in y.registers) if (r.section != null) r.section!}.join('، ')}',
                  if (y.otherYearRows > 0) '${counted(y.otherYearRows, 'كتاب')} تاريخه في سنة أخرى',
                  y.index == null ? 'بدون فهرس' : 'الفهرس: ${y.index!.uri.pathSegments.last}',
                  if (s.years.any((x) => x.year == y.year)) 'السنة موجودة: يُضاف الناقص فقط',
                  if (y.registers.any((r) => r.problem != null)) '${counted(y.registers.where((r) => r.problem != null).length, 'ملف')} لم يُقرأ',
                  if (y.index == null && y.legacyIndex != null) 'الفهرس ${y.legacyIndex} بصيغة وورد قديمة (.doc): احفظه بصيغة .docx ليصبح نموذج السنة',
                  if (y.skipped.isNotEmpty) 'ملفات ليست أضابير: ${y.skipped.take(3).join('، ')}${y.skipped.length > 3 ? '…' : ''}',
                ].join('\n')),
              ),
            const SizedBox(height: 8),
            const Text('الكتب التي لم يُكتب نوعها في الملاحظات تُحسب:', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(spacing: 6, children: [
              for (final (k, l) in [('out', 'كلها صادرة'), ('in', 'كلها واردة'), ('unit', 'حسب اسم الدائرة')])
                ChoiceChip(key: Key('import_years_kind_$k'), label: Text(l), selected: kindPick == k, onSelected: (_) => setD(() => kindPick = k)),
            ]),
            if (units.isNotEmpty && kindPick == 'unit') ...[
              const SizedBox(height: 8),
              const Text('حدّد اسم وحدتك (الكتب الصادرة منها = صادرة، والباقي = واردة):', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final e in units.take(12))
                CheckboxListTile(
                  key: Key('import_years_own_${units.indexOf(e)}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: own.contains(e.key),
                  onChanged: (v) => setD(() => v == true ? own.add(e.key) : own.remove(e.key)),
                  title: Text(e.key, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${counted(e.value, 'كتاب')}'),
                ),
            ],
            CheckboxListTile(
              key: const Key('import_years_only_year'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: onlyOwnYear,
              onChanged: (v) => setD(() => onlyOwnYear = v ?? true),
              title: Text('الكتاب الذي تاريخه في سنة أخرى لا يُضاف${offYear > 0 ? ' (${counted(offYear, 'كتاب')})' : ''}'),
            ),
            CheckboxListTile(
              key: const Key('import_years_first_folder'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: firstFolderOnly,
              onChanged: (v) => setD(() => firstFolderOnly = v ?? true),
              title: const Text('الكتاب المكرر في أكثر من إضبارة في السنة نفسها يُضاف إلى أول إضبارة فقط'),
            ),
            const SizedBox(height: 8),
            if (secNames.isNotEmpty) Text('الأضابير الموجودة في مجلد قسم تذهب إلى قسمها: ${secNames.join('، ')}'),
            if (!allHaveSection) ...[
              const Text('كل إضبارة تذهب إلى قسمها حسب مرجع الأضابير (برقمها). والتي ليست في المرجع تذهب إلى قسم:'),
              TextField(key: const Key('import_years_other'), controller: other),
            ],
            const SizedBox(height: 8),
            Text('كل صف يصبح كتاباً مرحّلاً (بدون صورة) بترتيبه نفسه، وفهرس كل سنة يصبح نموذج فهرسها. لا تتغير الملفات الأصلية، والإعادة لا تكرر شيئاً.',
                style: Theme.of(ctx).textTheme.bodySmall),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('import_years_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إضافة')),
        ],
      )),
    );
    if (go != true || !mounted) return;
    // بقفل الأرشيف: المزامنة التلقائية أو أي حفظ ثاني ما يتداخل ويّه الإضافة
    final res = await runWithProgress(context, 'جارٍ إضافة الأضابير والكتب وكتابة السجلات والفهرس…', () => s.exclusive(() async {
      final (rep, touched) = await importOldYears(s, plan, otherSection: other.text.trim().isEmpty ? 'أضابير أخرى' : other.text.trim(),
          ownUnits: own,
          onlyOwnYear: onlyOwnYear,
          firstFolderOnly: firstFolderOnly,
          kind: switch (kindPick) {
            'out' => DocKind.outgoing,
            'in' => DocKind.incoming,
            _ => null,
          });
      await c.commit(registers: touched);
      for (final y in s.years.where((y) => plan.any((p) => p.year == y.year)).toList()) {
        await writeIndex(s, y);
      }
      return rep;
    }));
    if (!mounted) return;
    final last = plan.isEmpty ? null : s.years.where((y) => y.year == plan.last.year).firstOrNull;
    setState(() => _yearId = last?.id ?? _yearId);
    if (res != null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('import_years_done'),
          icon: const Icon(Icons.check_circle_rounded),
          title: const Text('أُضيفت السنوات'),
          content: Text('$res'),
          actions: [FilledButton(key: const Key('import_years_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
  }

  Future<void> _addSection() async {
    final v = await _ask('قسم/وحدة جديدة', label: 'اسم القسم أو مفتاحه (مثل 4 للميرة)');
    if (v == null || v.isEmpty) return;
    ArchiveSection? made;
    await _run((s) {
      final name = SectionKeys.of(s).resolve(v);
      if (name == null) throw StateError('لا يوجد قسم مفتاحه «$v»: اكتب اسم القسم');
      made = s.addSection(_yearId!, RegExp(r'^\d+$').hasMatch(westernDigits(v)) ? name : v);
    });
    // قسم جديد: أول إضبارة فيه برقمها واسمها حالاً (أو لاحقاً)
    if (made != null && mounted && _ctx!.store.foldersOf(made!.id).isEmpty) await _addFolder(made!, first: true);
  }

  Future<void> _addFolder(ArchiveSection sec, {bool first = false}) async {
    final r = await askNewFolder(context, _ctx!.store, sec, first: first);
    if (r == null || !mounted) return;
    ArchiveFolder? made;
    await _run((s) {
      made = s.addFolder(sec.id, r.$2, indicDigits(r.$1));
      learnFolderRef(s, sec.name, made!.name, made!.number);
    });
    // سجل الترحيل ينضاف بمجلد الاضبارة فوراً (بنموذجه، باسمها ورقمها)، والفهرس ينحدّث
    if (made != null) {
      try {
        await _ctx!.commit(registers: [made!]);
      } catch (_) {}
    }
  }

  Future<void> _editSection(ArchiveSection sec) async {
    await editSectionEverywhere(context, _ctx!, sec);
    if (mounted) setState(() {});
  }

  /// مرجع القسم فارغ: من ملف أو بالكتابة.
  Future<void> _fillRefs(ArchiveSection sec) async {
    final hand = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text('أضابير قسم «${sec.name}»'), children: [
        ListTile(key: const Key('refs_pick_file'), leading: const Icon(Icons.upload_file_rounded), title: const Text('من ملف'), subtitle: const Text('وورد أو إكسل أو صورة أو PDF'), onTap: () => Navigator.pop(ctx, false)),
        ListTile(key: const Key('refs_pick_hand'), leading: const Icon(Icons.edit_note_rounded), title: const Text('بالكتابة'), subtitle: const Text('اسم كل إضبارة ورقمها'), onTap: () => Navigator.pop(ctx, true)),
      ]),
    );
    if (hand == null || !mounted) return;
    await (hand ? writeFolderRefs(context, _ctx!, section: sec.name, yearId: sec.yearId) : importFolderRefs(context, _ctx!, section: sec.name, yearId: sec.yearId));
  }

  Future<void> _rename(ArchiveFolder f) async {
    await renameFolderEverywhere(context, _ctx!, f);
    if (mounted) setState(() {});
  }

  /// زر الحسابات (إذا حسابات نيكسا مشغّلة): تبديل، إضافة، خروج ← الأرشيف يتبدّل ويه الحساب.
  Widget? _accountButton() {
    final acc = AppScope.maybeRead(context)?.accounts;
    if (acc == null) return null;
    final a = acc.active;
    return IconButton(
      key: const Key('archive_account'),
      tooltip: a == null ? 'الحساب' : 'الحساب: ${a.label}',
      icon: const Icon(Icons.account_circle_rounded),
      onPressed: () async {
        final changed = await openProfile(context);
        if (changed && mounted) _reopen();
      },
    );
  }

  void _reopen() {
    ArchiveAutoSync.instance.stop();
    ArchiveCtx.close();
    setState(() {
      _ctx = null;
      _loading = true;
      _yearId = null;
    });
    _init();
  }

  @override
  Widget build(BuildContext context) {
    if (_needLogin && !_loading) {
      final acc = AppScope.read(context).accounts!;
      return Scaffold(
        appBar: AppBar(title: const Text('الأرشفة والترحيل')),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('بالحساب: مشروعك مربوط بك ويُستعاد على أي جهاز من نسختك السحابية. بدون حساب: يبقى على هذا الجهاز، ويمكنك ربطه بحسابك لاحقاً.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.6)),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                key: const Key('archive_no_account'),
                icon: const Icon(Icons.person_off_rounded),
                label: const Text('المتابعة بدون حساب'),
                onPressed: () async {
                  await ArchiveCtx.allowGuest();
                  if (mounted) _reopen();
                },
              ),
            ]),
          ),
        ),
        body: AccountForm(
          key: const Key('archive_login'),
          accounts: acc,
          onDone: () {
            AppScope.read(context).applyAccount();
            _reopen();
          },
        ),
      );
    }
    if (_loading) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            ValueListenableBuilder<String?>(
              valueListenable: ArchiveCtx.openStatus,
              builder: (_, v, __) => v == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.all(16), child: Text(v, textAlign: TextAlign.center)),
            ),
          ]),
        ),
      );
    }
    final c = _ctx;
    if (c == null) return _welcome();
    final s = c.store;
    final year = s.years.where((y) => y.id == _yearId).firstOrNull;
    final sf = Surfaces.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('الأرشفة', style: TextStyle(fontSize: 24))),
        centerTitle: false,
        flexibleSpace: sf.bar == null ? null : DecoratedBox(decoration: BoxDecoration(gradient: Surfaces.vertical(sf.bar!)), child: const SizedBox.expand()),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.folder_open_rounded, size: 18, color: sf.gold ? goldLine : null),
              const SizedBox(width: 6),
              Flexible(
                child: Text('المكان: ${s.root.path}',
                    key: const Key('archive_place'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: sf.gold ? sf.onPanelSoft : null)),
              ),
            ]),
          ),
        ),
        actions: [
          if (_accountButton() != null) ...[_accountButton()!, const _BarLine()],
          IconButton(
            key: const Key('archive_reference'),
            tooltip: 'المرجع',
            icon: const Icon(Icons.menu_book_rounded),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => ReferenceScreen(ctx: c, yearId: _yearId)));
              if (mounted) setState(() {});
            },
          ),
          const _BarLine(),
          IconButton(key: const Key('archive_sync'), tooltip: 'النسخ والمزامنة', icon: const Icon(Icons.sync_rounded), onPressed: _sync),
          const _BarLine(),
          PopupMenuButton<String>(tooltip: 'المزيد: الفهرس، الحذف، السلة، السجل، النقل والنسخ', 
            key: const Key('archive_menu'),
            onSelected: (v) async {
              if (v == 'trash') await Navigator.push(context, MaterialPageRoute(builder: (_) => TrashScreen(ctx: c)));
              if (v == 'log') await Navigator.push(context, MaterialPageRoute(builder: (_) => LogScreen(ctx: c)));
              if (v == 'projects') await _projects();
              if (v == 'root') await _chooseRoot();
              if (v == 'unify') await _unifyName();
              if (v == 'import_years') await _importOldYears();
              if (v == 'versions') await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ArchiveVersionsScreen(ctx: c)));
              if (v == 'copies') await _sync();
              if (v == 'move_out') await _moveOut();
              if (v == 'move_in') await _moveIn();
              if (v == 'forms_delete' && year != null) {
                await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FormsDeleteScreen(ctx: c, yearId: year.id)));
              }
              if (v == 'index' && year != null) {
                final files = await writeIndex(s, year);
                await s.save();
                if (mounted) {
                  await deliverOutputs(context, [for (final f in files) (f.uri.pathSegments.last, await f.readAsBytes())], title: 'فهرس الأضابير ${year.year}');
                }
              }
              if (mounted) setState(() {});
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                  key: Key('archive_menu_projects'),
                  value: 'projects',
                  child: ListTile(leading: Icon(Icons.inventory_2_rounded), title: Text('المشاريع'), subtitle: Text('جديد، فتح، أو جلب من أي مكان'))),
              if (year != null)
                PopupMenuItem(value: 'index', child: ListTile(leading: const Icon(Icons.format_list_numbered_rtl_rounded), title: Text('فهرس الأضابير ${year.year}'))),
              if (year != null)
                const PopupMenuItem(
                    key: Key('archive_forms_delete'),
                    value: 'forms_delete',
                    child: ListTile(leading: Icon(Icons.delete_sweep_rounded), title: Text('حذف من النماذج'), subtitle: Text('وثيقة برقمها، أو إفراغ النماذج'))),
              const PopupMenuItem(value: 'trash', child: ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('سلة المحذوفات'))),
              const PopupMenuItem(
                  key: Key('archive_menu_import_years'),
                  value: 'import_years',
                  child: ListTile(leading: Icon(Icons.history_edu_rounded), title: Text('إضافة سنوات قديمة (نماذج ترحيل وفهرس)'))),
              const PopupMenuItem(value: 'log', child: ListTile(leading: Icon(Icons.history_rounded), title: Text('سجل العمليات'))),
              const PopupMenuItem(
                  key: Key('archive_menu_copies'),
                  value: 'copies',
                  child: ListTile(leading: Icon(Icons.sync_rounded), title: Text('النسخ والمزامنة'), subtitle: Text('أين مشروعي، وما الناقص، وماذا أفعل'))),
              const PopupMenuItem(
                  key: Key('archive_menu_move_out'),
                  value: 'move_out',
                  child: ListTile(leading: Icon(Icons.move_up_rounded), title: Text('نقل إلى جهاز آخر'), subtitle: Text('هاتف أو حاسوب جديد'))),
              const PopupMenuItem(
                  key: Key('archive_menu_move_in'),
                  value: 'move_in',
                  child: ListTile(leading: Icon(Icons.move_down_rounded), title: Text('نقل من جهاز آخر'), subtitle: Text('مع مقارنة قبل أي تغيير'))),
              const PopupMenuItem(
                  key: Key('archive_menu_versions'),
                  value: 'versions',
                  child: ListTile(leading: Icon(Icons.restore_rounded), title: Text('النسخ اليومية'), subtitle: Text('آخر 30 يوماً: استرجاع المحذوف'))),
              if (s.root.absolute.path.split(RegExp(r'[\\/]')).where((x) => x.isNotEmpty).last != archiveFolderName)
                const PopupMenuItem(
                    key: Key('archive_menu_unify'),
                    value: 'unify',
                    child: ListTile(leading: Icon(Icons.drive_file_rename_outline_rounded), title: Text('توحيد اسم المجلد'), subtitle: Text('يصبح «$archiveFolderName»'))),
              const PopupMenuItem(value: 'root', child: ListTile(leading: Icon(Icons.folder_open_rounded), title: Text('تغيير مكان الأرشيف'))),
            ],
          ),
        ],
      ),
      body: _page(
        sf,
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= wideArchiveWidth ? _wideBody(c, s, year) : _narrowBody(c, s, year),
        ),
      ),
    );
  }

  /// خلفية الشاشة بالشكل الفحمي (لوحة سوداء تحت الصفوف)، وباقي الأشكال كما هي.
  Widget _page(Surfaces sf, Widget child) => sf.page == null
      ? child
      : DecoratedBox(
          decoration: BoxDecoration(gradient: Surfaces.vertical(sf.page!)),
          child: DefaultTextStyle.merge(style: TextStyle(color: sf.onPage), child: child),
        );

  Widget _searchBox(String hint) => SearchBox(fieldKey: const Key('archive_search'), hint: hint, onChanged: (v) => setState(() => _query = arabicKey(v)));

  /// الهاتف والشاشات الضيقة: قائمة وحدة (الأقسام تنفتح وتنطوي).
  Widget _narrowBody(ArchiveCtx c, ArchiveStore s, ArchiveYear? year) {
    return ListView(padding: const EdgeInsets.all(12), children: [
        FormsIssueBanner(ctx: c),
        NewYearBanner(store: s, onCreate: (y) => _createYear(y, copy: true)),
        _receivedCards(c),
        _yearPicker(s, year),
        const SizedBox(height: 12),
        if (year == null)
          ArchiveSetupCard(ctx: c, onCreate: _setup)
        else ...[
          // بلا فتح قسم أو إضبارة: كل كتاب إلى إضبارته حسب رقمها
          FilledButton.icon(
            key: const Key('archive_quick_add'),
            icon: const Icon(Icons.post_add_rounded),
            label: const Text('إضافة وثيقة'),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ManualDocScreen(ctx: _ctx!, yearId: year.id)));
              if (mounted) setState(() {});
            },
          ),
          const SizedBox(height: 8),
          _searchBox('ابحث باسم الإضبارة أو رقمها، أو القسم، أو رقم الكتاب'),
          const SizedBox(height: 8),
          ..._numberHits(s, year),
          _yearSummary(s, year),
          for (final sec in _sortedSections(s, year)) _sectionCard(s, sec),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('archive_add_section'),
            icon: const Icon(Icons.add_business_rounded),
            label: const Text('إضافة قسم/وحدة'),
            onPressed: _addSection,
          ),
        ],
      ]);
  }

  Widget _receivedCards(ArchiveCtx c) => Column(children: [
        for (final f in _received)
          Card(
            key: const Key('archive_received'),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: ListTile(
              leading: const Icon(Icons.move_to_inbox_rounded),
              title: const Text('وصل أرشيف من جهاز آخر'),
              subtitle: Text(f.uri.pathSegments.last.replaceAll('.zip', '')),
              trailing: FilledButton(
                onPressed: () async {
                  try {
                    final m = await mergeReceived(c, f);
                    _snack(m);
                  } catch (e) {
                    _snack('تعذّر الدمج: ${friendlyError(e)}');
                  }
                  await _checkReceived();
                },
                child: const Text('دمج'),
              ),
            ),
          ),
      ]);

  /// الحاسبة (شاشة عريضة): لوحة جانبية بالسنة والبحث والأقسام، والأضابير شبكة بطاقات تملي باقي الشاشة.
  Widget _wideBody(ArchiveCtx c, ArchiveStore s, ArchiveYear? year) {
    final cs = Theme.of(context).colorScheme;
    final secs = year == null ? const <ArchiveSection>[] : _sortedSections(s, year);
    final sel = secs.where((x) => x.id == _secId).firstOrNull ?? secs.firstOrNull;
    final sf = Surfaces.of(context);
    final side = ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
      _yearPicker(s, year),
      if (year != null) ...[
        const SizedBox(height: 10),
        _yearSummary(s, year),
        _searchBox('ابحث: إضبارة، قسم، أو رقم كتاب'),
        const SizedBox(height: 10),
        // بلا فتح قسم أو إضبارة: كل كتاب إلى إضبارته حسب رقمها
        FilledButton.icon(
          key: const Key('archive_quick_add'),
          icon: const Icon(Icons.post_add_rounded),
          label: const Text('إضافة وثيقة'),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ManualDocScreen(ctx: _ctx!, yearId: year.id)));
            if (mounted) setState(() {});
          },
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 6),
          child: Text('الأقسام', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: sf.onPage)),
        ),
        for (final sec in secs) _sectionTile(s, sec, selected: _query.isEmpty && sec.id == sel?.id),
        const SizedBox(height: 6),
        FilledButton.tonalIcon(
          key: const Key('archive_add_section'),
          icon: const Icon(Icons.add_business_rounded),
          label: const Text('إضافة قسم/وحدة'),
          onPressed: _addSection,
        ),
      ],
    ]);
    Widget main;
    if (year == null) {
      main = SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: ArchiveSetupCard(ctx: _ctx!, onCreate: _setup))),
      );
    } else if (_query.isNotEmpty) {
      // البحث: الكتب بالرقم، والأضابير المطابقة من كل الأقسام
      main = ListView(padding: const EdgeInsets.all(16), children: [
        ..._numberHits(s, year),
        for (final sec in secs) ..._folderGridSection(s, sec, filtered: true),
      ]);
    } else if (sel == null) {
      main = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.apartment_rounded, size: 48, color: sf.gold ? goldLine : cs.primary),
          const SizedBox(height: 10),
          const Text('أضف أول قسم لهذه السنة'),
          const SizedBox(height: 10),
          FilledButton.icon(icon: const Icon(Icons.add_business_rounded), label: const Text('إضافة قسم/وحدة'), onPressed: _addSection),
        ]),
      );
    } else {
      main = ListView(padding: const EdgeInsets.all(16), children: _folderGridSection(s, sel, header: true));
    }
    return Column(children: [
      FormsIssueBanner(ctx: c),
      NewYearBanner(store: s, onCreate: (y) => _createYear(y, copy: true)),
      _receivedCards(c),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 330, child: Material(color: sf.gold ? Colors.black.withValues(alpha: 0.22) : glassColor(context, cs.surfaceContainerLow), child: side)),
          VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Expanded(child: main),
        ]),
      ),
    ]);
  }

  /// سطر القسم باللوحة الجانبية (الحاسبة): الضغط يفتح أضابيره بالشبكة.
  Widget _sectionTile(ArchiveStore s, ArchiveSection sec, {required bool selected}) {
    final all = s.foldersOf(sec.id).toList();
    var done = 0, wait = 0;
    for (final f in all) {
      done += s.approvedOf(f).length;
      wait += s.pendingOf(f).length;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SurfaceRow(
        key: Key('archive_section_${sec.name}'),
        panel: selected,
        radius: 18,
        onTap: () => setState(() {
          _secId = sec.id;
          _query = '';
        }),
        child: _titleRow(
          icon: Icons.apartment_rounded,
          title: sec.name,
          sub: '${counted(all.length, 'إضبارة')} • ${counted(done, 'كتاب')}${wait > 0 ? ' • $wait تنتظر' : ''}',
          panel: selected,
        ),
      ),
    );
  }

  /// أيقونة وعنوان وسطر تحته (ألوانها من الصف أو اللوحة).
  Widget _titleRow({required IconData icon, required String title, required String sub, bool panel = false}) {
    final sf = Surfaces.of(context);
    return Row(children: [
      Icon(icon),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(sub, style: TextStyle(fontSize: 12.5, color: panel ? sf.onPanelSoft : sf.onRowSoft)),
        ]),
      ),
    ]);
  }

  /// أضابير القسم شبكة بطاقات بعرض الشاشة (عدد الأعمدة حسب العرض)، ويّه رأس القسم وأزراره.
  List<Widget> _folderGridSection(ArchiveStore s, ArchiveSection sec, {bool header = false, bool filtered = false}) {
    final sf = Surfaces.of(context);
    final all = s.foldersOf(sec.id).toList()..sort((a, b) => compareFolderNumbers(a.number, b.number));
    final folders = !filtered
        ? all
        : [
            for (final f in all)
              if (arabicKey(f.name).contains(_query) || numberKey(f.number).contains(numberKey(_query)) || arabicKey(sec.name).contains(_query)) f
          ];
    if (filtered && folders.isEmpty) return const [];
    var done = 0, wait = 0;
    for (final f in all) {
      done += s.approvedOf(f).length;
      wait += s.pendingOf(f).length;
    }
    final refs = folderRefsFor(s, sec.name);
    final missing = refs.where((r) => s.folderByNumber(sec.yearId, r.number) == null).length;
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(sec.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: sf.onPage)),
          Text('${counted(all.length, 'إضبارة')} • ${counted(done, 'كتاب')}${wait > 0 ? ' • $wait تنتظر' : ''}', style: TextStyle(color: sf.onPage?.withValues(alpha: 0.8) ?? Theme.of(context).colorScheme.onSurfaceVariant)),
          if (header) ...[
            FilledButton.tonalIcon(
              key: Key('archive_add_folder_${sec.name}'),
              icon: const Icon(Icons.create_new_folder_rounded),
              label: const Text('إضافة إضبارة'),
              onPressed: () => _addFolder(sec),
            ),
            FilledButton.tonalIcon(
              key: Key('archive_edit_section_${sec.name}'),
              icon: const Icon(Icons.edit_rounded),
              label: const Text('تعديل القسم أو حذفه'),
              onPressed: () => _editSection(sec),
            ),
            FilledButton.tonalIcon(
              key: Key('archive_refs_${sec.name}'),
              icon: const Icon(Icons.playlist_add_check_rounded),
              label: Text(refs.isEmpty
                  ? 'أضابير القسم (مرجع)'
                  : missing == 0
                      ? 'كل أضابير المرجع موجودة (${refs.length})'
                      : 'إضافة $missing ناقصة من المرجع'),
              onPressed: () async {
                if (refs.isEmpty) {
                  await _fillRefs(sec);
                } else {
                  final res = applyFolderRefs(s, sec);
                  await commitRefResult(context, _ctx!, res);
                }
                if (mounted) setState(() {});
              },
            ),
          ],
        ]),
      ),
      LayoutBuilder(builder: (context, box) {
        const gap = 12.0;
        final cols = ((box.maxWidth + gap) / (280 + gap)).floor().clamp(1, 6);
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final f in folders) SizedBox(width: w, child: _folderCard(s, f)),
          if (header && folders.isEmpty)
            SizedBox(width: box.maxWidth, child: const Padding(padding: EdgeInsets.all(24), child: Text('لا توجد أضابير في هذا القسم بعد', textAlign: TextAlign.center))),
        ]);
      }),
      const SizedBox(height: 20),
    ];
  }

  /// بطاقة اضبارة بالشبكة: رقمها، اسمها، وكتبها.
  Widget _folderCard(ArchiveStore s, ArchiveFolder f) {
    final sf = Surfaces.of(context);
    final done = s.approvedOf(f).length, wait = s.pendingOf(f).length;
    return SurfaceRow(
      key: Key('archive_folder_${f.number}'),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 8, 6),
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => FolderScreen(ctx: _ctx!, folder: f)));
        if (mounted) setState(() {});
      },
      child: Row(children: [
        // رقم الإضبارة: شارة ذهبية بأيقونتها
        Container(
          constraints: const BoxConstraints(minWidth: 62, maxWidth: 128),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(gradient: Surfaces.vertical(sf.badge), borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.calendar_month_rounded, size: 18, color: sf.gold && Theme.of(context).brightness == Brightness.dark ? goldLine : sf.onBadge),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(showNumber(f.number), textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: sf.onBadge)),
              ),
            ),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35)),
            Text('${counted(done, 'كتاب', adj: 'مرحّل')}${wait > 0 ? ' • $wait جديدة تنتظر' : ''}', style: TextStyle(fontSize: 12.5, color: sf.onRowSoft)),
          ]),
        ),
        SurfaceCircleButton(key: Key('archive_folder_edit_${f.number}'), tooltip: 'تعديل الإضبارة أو حذفها', icon: Icons.edit_rounded, onPressed: () => _rename(f)),
      ]),
    );
  }

  /// البحث برقم الكتاب: كل الكتب (صادرة وواردة) بالسنة الي رقمها يحتوي الأرقام المكتوبة.
  List<Widget> _numberHits(ArchiveStore s, ArchiveYear year) {
    final q = _query.replaceAll(RegExp(r'[^0-9]'), '');
    if (q.isEmpty) return const [];
    final ids = {for (final f in s.foldersOfYear(year.id)) f.id};
    final hits = s.docs.where((d) => !d.isDeleted && ids.contains(d.folderId) && numberKey(d.number).replaceAll(RegExp(r'[^0-9]'), '').contains(q)).toList()
      ..sort((a, b) => numberKey(a.number).length.compareTo(numberKey(b.number).length));
    return [
      Text(hits.isEmpty ? 'لا يوجد كتاب بهذا الرقم' : 'الكتب بهذا الرقم (${hits.length})', style: TextStyle(fontWeight: FontWeight.w700, color: Surfaces.of(context).onPage)),
      for (final d in hits.take(50))
        Card(
          child: ListTile(
            key: Key('archive_hit_${d.id}'),
            leading: Icon(d.kind == DocKind.outgoing ? Icons.north_east_rounded : Icons.south_west_rounded),
            title: Text('${d.kind.label} ${showNumber(indicDigits(d.number))} — ${d.subject}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${s.describe(s.folderOf(d))} • ${westernDigits(d.date)}${d.status == DocStatus.approved ? '' : ' • جديدة'}'),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => DocScreen(ctx: _ctx!, doc: d)));
              if (mounted) setState(() {});
            },
          ),
        ),
      const SizedBox(height: 8),
    ];
  }

  /// السنة الأحدث (الشغل الحالي) تنفتح أول شي.
  static String? _latestYear(ArchiveStore s) =>
      s.years.isEmpty ? null : (s.years.toList()..sort((a, b) => b.year.compareTo(a.year))).first.id;

  /// السنة: زر منسدل (السنة المختارة ظاهرة، والقائمة بيها كل السنين من الأحدث وإضافة سنة)،
  /// حتى كل سنة تبين لحالها بأقسامها وأضابيرها بدون زحمة أزرار.
  Widget _yearPicker(ArchiveStore s, ArchiveYear? year) {
    final cs = Theme.of(context).colorScheme;
    if (s.years.isEmpty) {
      return FilledButton.icon(
        key: const Key('archive_add_year'),
        icon: const Icon(Icons.add_rounded),
        label: const Text('إضافة سنة الأرشفة'),
        onPressed: _addYear,
      );
    }
    final years = s.years.toList()..sort((a, b) => b.year.compareTo(a.year));
    final sf = Surfaces.of(context);
    return SurfaceRow(
      padding: EdgeInsets.zero,
      child: PopupMenuButton<String>(
        key: const Key('archive_year_pick'),
        tooltip: 'اختيار السنة',
        position: PopupMenuPosition.under,
        onSelected: (v) {
          if (v == '__add__') {
            _addYear();
          } else if (v == '__edit__') {
            if (year != null) _editYear(year);
          } else {
            setState(() => _yearId = v);
          }
        },
        itemBuilder: (_) => [
          for (final y in years)
            PopupMenuItem<String>(
              key: Key('archive_year_item_${y.year}'),
              value: y.id,
              child: Row(children: [
                Icon(y.id == year?.id ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, size: 20, color: cs.primary),
                const SizedBox(width: 10),
                Text('سنة ${y.year}', style: TextStyle(fontWeight: y.id == year?.id ? FontWeight.w800 : FontWeight.w500)),
                const Spacer(),
                Text('${counted(s.sectionsOf(y.id).length, 'قسم')}', style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          const PopupMenuDivider(),
          if (year != null)
            PopupMenuItem<String>(
              key: const Key('archive_year_edit'),
              value: '__edit__',
              child: Row(children: [const Icon(Icons.edit_calendar_rounded, size: 20), const SizedBox(width: 10), Text('تعديل سنة ${year.year}')]),
            ),
          const PopupMenuItem<String>(
            key: Key('archive_add_year'),
            value: '__add__',
            child: Row(children: [Icon(Icons.add_rounded, size: 20), SizedBox(width: 10), Text('إضافة سنة')]),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Icon(Icons.calendar_month_rounded, size: 28, color: sf.gold ? sf.rowIcon : sf.rowIcon),
            const SizedBox(width: 12),
            Expanded(child: Text('سنة الأرشفة', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: sf.onRow))),
            Text(year == null ? 'اختر' : '${year.year}',
                key: Key('archive_year_${year?.year ?? ''}'),
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: sf.onRow)),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down_rounded, color: sf.onRow),
          ]),
        ),
      ),
    );
  }

  /// الأقسام بترتيب أرقام أضابيرها (مثل الفهرس: قسم أضابيره ٤٥/… قبل قسم ٥٠/…)، والقسم الفارغ بالأخير حسب الاسم.
  List<ArchiveSection> _sortedSections(ArchiveStore s, ArchiveYear year) {
    String? first(ArchiveSection sec) {
      final fs = s.foldersOf(sec.id).toList()..sort((a, b) => compareFolderNumbers(a.number, b.number));
      return fs.isEmpty ? null : fs.first.number;
    }

    final list = s.sectionsOf(year.id).toList();
    final key = {for (final x in list) x.id: first(x)};
    list.sort((a, b) {
      final ka = key[a.id], kb = key[b.id];
      if (ka == null || kb == null) {
        if (ka != kb) return ka == null ? 1 : -1;
        return arabicKey(a.name).compareTo(arabicKey(b.name));
      }
      final c = compareFolderNumbers(ka, kb);
      return c != 0 ? c : arabicKey(a.name).compareTo(arabicKey(b.name));
    });
    return list;
  }

  /// سطر السنة: كم قسم واضبارة وكتاب (مرحّل وينتظر)
  Widget _yearSummary(ArchiveStore s, ArchiveYear year) {
    final fs = s.foldersOfYear(year.id).toList();
    var done = 0, wait = 0;
    for (final f in fs) {
      done += s.approvedOf(f).length;
      wait += s.pendingOf(f).length;
    }
    Widget pill(IconData icon, String text) => SurfaceRow(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(children: [
              Icon(icon, size: 22),
              const SizedBox(width: 8),
              Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
        );
    return Padding(
      key: const Key('archive_year_summary'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(flex: 8, child: pill(Icons.apartment_rounded, '${counted(s.sectionsOf(year.id).length, 'قسم')}')),
          const SizedBox(width: 6),
          Expanded(flex: 9, child: pill(Icons.folder_rounded, '${counted(fs.length, 'إضبارة')}')),
          const SizedBox(width: 6),
          Expanded(flex: 11, child: pill(Icons.verified_user_rounded, '${counted(done, 'كتاب', adj: 'مرحّل')}')),
        ]),
        if (wait > 0) ...[const SizedBox(height: 6), pill(Icons.pending_actions_rounded, '$wait تنتظر المراجعة')],
      ]),
    );
  }

  Widget _sectionCard(ArchiveStore s, ArchiveSection sec) {
    final all = s.foldersOf(sec.id).toList()..sort((a, b) => compareFolderNumbers(a.number, b.number));
    final folders = _query.isEmpty
        ? all
        : [
            for (final f in all)
              if (arabicKey(f.name).contains(_query) || numberKey(f.number).contains(numberKey(_query)) || arabicKey(sec.name).contains(_query)) f
          ];
    if (_query.isNotEmpty && folders.isEmpty) return const SizedBox.shrink();
    var done = 0, wait = 0;
    for (final f in all) {
      done += s.approvedOf(f).length;
      wait += s.pendingOf(f).length;
    }
    final sf = Surfaces.of(context);
    // أقسام هواية: مطوية (تفتح بضغطة)، حتى الشاشة تبقى مرتبة؛ والبحث يفتحها
    final many = s.sectionsOf(sec.yearId).length > 3;
    final open = _query.isNotEmpty || (_open[sec.id] ?? !many);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          child: SurfaceRow(
            key: Key('archive_section_${sec.name}'),
            panel: true,
            onTap: () => setState(() => _open[sec.id] = !open),
            child: Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: sf.panelBox(24, goldEdge: true),
                child: Icon(Icons.apartment_rounded, size: 26, color: sf.panelIcon),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  Text('${counted(all.length, 'إضبارة')} • ${counted(done, 'كتاب')}${wait > 0 ? ' • $wait تنتظر' : ''}', style: TextStyle(color: sf.onPanelSoft)),
                ]),
              ),
              Container(width: 1.2, height: 34, margin: const EdgeInsetsDirectional.only(end: 10), color: sf.gold ? goldLine.withValues(alpha: 0.7) : sf.panelEdge),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: const Duration(milliseconds: 180),
                child: Icon(Icons.expand_more_rounded, size: 32, color: sf.panelIcon),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final f in folders) Padding(padding: const EdgeInsets.only(top: 6), child: _folderCard(s, f)),
                  const SizedBox(height: 6),
                  SurfaceRow(
                    key: Key('archive_add_folder_${sec.name}'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    onTap: () => _addFolder(sec),
                    child: const Row(children: [
                      Icon(Icons.create_new_folder_rounded),
                      SizedBox(width: 12),
                      Expanded(child: Text('إضافة إضبارة', style: TextStyle(fontWeight: FontWeight.w700))),
                    ]),
                  ),
                  const SizedBox(height: 6),
                  _refsTile(s, sec),
                  const SizedBox(height: 6),
                  SurfaceRow(
                    key: Key('archive_edit_section_${sec.name}'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    onTap: () => _editSection(sec),
                    child: const Row(children: [
                      Icon(Icons.edit_rounded),
                      SizedBox(width: 12),
                      Expanded(child: Text('تعديل القسم أو حذفه', style: TextStyle(fontWeight: FontWeight.w700))),
                    ]),
                  ),
                ]),
        ),
      ]),
    );
  }

  /// الأقسام المفتوحة والمطوية بيد المستخدم.
  final _open = <String, bool>{};

  /// أضابير القسم من مرجعه (الناقصة بس)، أو استيراد مرجعه من ملف إذا ماكو.
  Widget _refsTile(ArchiveStore s, ArchiveSection sec) {
    final refs = folderRefsFor(s, sec.name);
    final missing = refs.where((r) => s.folderByNumber(sec.yearId, r.number) == null).length;
    return SurfaceRow(
      key: Key('archive_refs_${sec.name}'),
      onTap: () async {
        if (refs.isEmpty) {
          await _fillRefs(sec);
        } else {
          final res = applyFolderRefs(s, sec);
          await commitRefResult(context, _ctx!, res);
        }
        if (mounted) setState(() {});
      },
      child: _titleRow(
        icon: Icons.playlist_add_check_rounded,
        title: refs.isEmpty ? 'أضابير القسم (مرجع)' : 'إضافة الأضابير من المرجع',
        sub: refs.isEmpty
            ? 'أسماء الأضابير وأرقامها: بالكتابة أو من ملف'
            : missing == 0
                ? 'كل أضابير المرجع (${refs.length}) موجودة'
                : '$missing ناقصة من ${refs.length} في المرجع',
      ),
    );
  }

  Widget _welcome() => Scaffold(
        appBar: AppBar(title: const Text('الأرشفة والترحيل'), actions: [if (_accountButton() != null) _accountButton()!]),
        body: StartPanel(
          icon: Icons.inventory_2_rounded,
          color: const Color(0xFF0F766E),
          title: 'أرشفة الوثائق الرسمية',
          text: 'السنة ← القسم ← الإضبارة ← الوثائق الصادرة والواردة، مع الترحيل إلى نماذج الإكسل أو الوورد. يعمل بدون إنترنت.',
          action: 'اختر مكان الأرشيف',
          actionKey: const Key('archive_choose_root'),
          onAction: _chooseRoot,
          more: [
            FilledButton.tonalIcon(
              key: const Key('archive_move_in'),
              icon: const Icon(Icons.move_down_rounded),
              label: const Text('جلب مشروعي من أي مكان'),
              onPressed: _moveIn,
            ),
            OutlinedButton.icon(
              key: const Key('archive_find_old'),
              icon: const Icon(Icons.manage_search_rounded),
              label: const Text('لديّ أرشيف سابق (بعد إعادة التثبيت)'),
              onPressed: _openOld,
            ),
          ],
          points: const [
            (Icons.document_scanner_rounded, 'مسح وقراءة الكتاب'),
            (Icons.table_view_rounded, 'ترحيل إلى النموذج'),
            (Icons.manage_search_rounded, 'بحث برقم الكتاب'),
            (Icons.cloud_sync_rounded, 'مزامنة ونسخ يومية'),
          ],
        ),
      );
}

/// خط ذهبي رفيع بين أيقونات الشريط العلوي (بالشكل الفحمي فقط).
class _BarLine extends StatelessWidget {
  const _BarLine();
  @override
  Widget build(BuildContext context) => Surfaces.of(context).gold
      ? Center(child: Container(width: 1.2, height: 26, color: goldLine.withValues(alpha: 0.75)))
      : const SizedBox.shrink();
}
