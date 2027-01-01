import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/archive/archive_diff.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_move.dart' show findExistingArchives;
import '../../core/archive/archive_stamp.dart' show syncIdIn, syncIdOf;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_sync.dart';
import '../../core/archive/archive_transfer.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart' show formatSize;
import '../../core/temp_files.dart';
import '../common/pick.dart';
import '../common/selection.dart' show savePackage;
import '../transfer/transfer_screen.dart' show TransferScreen;
import 'archive_auto_sync.dart' show ArchiveAutoSync;
import 'archive_ctx.dart';
import 'archive_diff_screen.dart';
import 'project_place.dart';
import 'archive_sync_ui.dart' show archiveDriveFolder, markReceivedMerged, mergeSelected, receivedArchives, sendArchiveLan, uploadArchiveDrive;
import '../../core/ar_text.dart';
import '../../core/long_dir.dart';

// ─────────────────────────── الاستلام (الجهاز الجديد) ───────────────────────────

/// ينقل أرشيف من جهاز ثاني لهذا الجهاز: واي فاي، Google Drive، ملف حزمة (هارد/فلاشة/كيبل)، أو مجلد منسوخ.
/// قبل أي تغيير يقارن ويعرض الفروقات (إذا هنا أرشيف). يرجع الأرشيف المفتوح بعد النقل، أو null.
/// [fixedRoot] مكان الأرشيف بهذا الجهاز إذا ماكو أرشيف مفتوح («الأرشفة والترحيل» بالمستندات).
/// [ensureFilesAccess] بالهاتف: إذن الملفات (للتدوير على مجلد منسوخ).
Future<ArchiveCtx?> receiveArchive(BuildContext context,
    {ArchiveCtx? current, required String fixedRoot, Future<bool> Function()? ensureFilesAccess}) async {
  final drive = GoogleAccount.supported && await GoogleAccount.instance.email() != null;
  if (!context.mounted) return null;
  final how = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('جلب مشروع (أرشيف) إلى هذا الجهاز', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('قبل أي تغيير تظهر مقارنة: ما سيُضاف، وما هو مطابق، وما هو مختلف.', textAlign: TextAlign.center),
          ),
          ListTile(
            key: const Key('move_in_wifi'),
            leading: const Icon(Icons.wifi_rounded),
            title: const Text('واي فاي مباشر'),
            subtitle: const Text('الجهازان على الشبكة نفسها: اختر «إرسال الأرشيف» في الجهاز القديم، والاستقبال هنا'),
            onTap: () => Navigator.pop(ctx, 'wifi'),
          ),
          ListTile(
            key: const Key('move_in_drive'),
            leading: const Icon(Icons.cloud_download_rounded),
            title: const Text('Google Drive'),
            subtitle: Text(drive ? 'آخر نسخة رفعتها من الجهاز القديم' : 'سجّل الدخول من «النسخ الاحتياطي» أولاً'),
            enabled: drive,
            onTap: () => Navigator.pop(ctx, 'drive'),
          ),
          ListTile(
            key: const Key('move_in_file'),
            leading: const Icon(Icons.inventory_2_rounded),
            title: const Text('ملف حزمة (قرص خارجي، ذاكرة فلاش، كابل USB / Type-C)'),
            subtitle: const Text('الملف الذي حفظته من الجهاز القديم («حفظ حزمة الأرشيف»)'),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          ListTile(
            key: const Key('move_in_folder'),
            leading: const Icon(Icons.folder_copy_rounded),
            title: const Text('مجلد مشروع من أي مكان (هذا الجهاز، قرص، بطاقة ذاكرة)'),
            subtitle: const Text('يبحث البرنامج عن مشاريعك، أو تختار المجلد بنفسك. الأصل يبقى مكانه'),
            onTap: () => Navigator.pop(ctx, 'folder'),
          ),
        ]),
      ),
    ),
  );
  if (how == null || !context.mounted) return null;

  // ١) المصدر
  IncomingArchive? inc;
  String source = '';
  File? received; // حزمة وصلت بالواي فاي: تنعلّم مدموجة بعد النجاح
  File? temp; // حزمة نزلت مؤقتاً: تنمسح بالنهاية مهما صار
  try {
  try {
    switch (how) {
      case 'wifi':
        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const TransferScreen()));
        final got = await receivedArchives();
        if (got.isEmpty) {
          _snack(context, 'لم يصل أرشيف بعد: في الجهاز القديم اختر «نقل إلى جهاز آخر ← واي فاي» وأرسله، ثم عُد إلى هنا');
          return null;
        }
        got.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
        source = got.first.uri.pathSegments.last;
        received = got.first;
        inc = IncomingArchive.fromZipFile(got.first);
      case 'drive':
        final d = GoogleAccount.instance.drive();
        final folder = await d.ensureFolder(archiveDriveFolder);
        final files = (await d.list(folder)).where((x) => x.name.startsWith(archiveZipPrefix)).toList();
        if (files.isEmpty) {
          _snack(context, 'لا يوجد أرشيف مرفوع على Drive: في الجهاز القديم اختر «نقل إلى جهاز آخر ← Google Drive»');
          return null;
        }
        if (!context.mounted) return null;
        final pick = await showModalBottomSheet<int>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('اختر النسخة (الأحدث في الأعلى)', style: TextStyle(fontWeight: FontWeight.w700))),
              for (var i = 0; i < files.length; i++)
                ListTile(
                  leading: const Icon(Icons.inventory_2_rounded),
                  title: Text(files[i].name.replaceAll('.zip', '')),
                  subtitle: files[i].size == null ? null : Text(formatSize(files[i].size!)),
                  onTap: () => Navigator.pop(ctx, i),
                ),
            ]),
          ),
        );
        if (pick == null || !context.mounted) return null;
        source = files[pick].name;
        final f = temp = await sendFileFor('drive.zip');
        if (!context.mounted) return null;
        final done = await runWithProgress(context, 'جارٍ تنزيل الأرشيف من Drive…', () async {
          await d.downloadTo(files[pick].id, f);
          return true;
        });
        if (done == null) return null;
        inc = IncomingArchive.fromZipFile(f);
      case 'file':
        final p = await pickPackage('حزمة الأرشيف (.zip)', ext: const ['zip']);
        if (p == null || !context.mounted) return null;
        source = p.name;
        final f = temp = await runWithProgress(context, 'جارٍ قراءة الحزمة…', p.file);
        if (f == null) return null;
        inc = IncomingArchive.fromZipFile(f);
      case 'folder':
        if (ensureFilesAccess != null && !await ensureFilesAccess()) return null;
        if (!context.mounted) return null;
        final dir = await _pickCopiedFolder(context, exclude: current?.store.root.path);
        if (dir == null) return null;
        source = dir;
        inc = await IncomingArchive.fromFolder(Directory(dir));
    }
  } on FormatException catch (e) {
    if (context.mounted) await _info(context, 'غير ممكن', e.message);
    return null;
  } catch (e) {
    if (context.mounted) await _info(context, 'غير ممكن', friendlyError(e));
    return null;
  }
  if (inc == null || !context.mounted) return null;
  final incoming = inc;
  // مشروع حساب آخر لا يُفتح هنا: يُقال قبل أي تغيير
  final owner = '${(incoming.db['extra'] as Map?)?['ownerUid'] ?? ''}', email = '${(incoming.db['extra'] as Map?)?['ownerEmail'] ?? ''}';
  if (owner.isNotEmpty && (ArchiveCtx.accountUid != null || ArchiveCtx.accountsOn) && owner != ArchiveCtx.accountUid) {
    await _info(context, 'مشروع حساب آخر', 'هذا المشروع مربوط بحساب${email.isEmpty ? '' : ' ($email)'}: سجّل الدخول به في نيكسا ثم أعد النقل. لم يتغير شيء هنا.');
    return null;
  }

  // ٢) وين ينحط: الأرشيف المفتوح، أو المكان الثابت بهذا الجهاز
  var target = Directory(current?.store.root.path ?? fixedRoot);
  if (incoming.folder != null && _same(incoming.folder!.path, target.path)) {
    await _info(context, 'المجلد نفسه', 'هذا المجلد هو نفسه الأرشيف المفتوح هنا.');
    return null;
  }
  ArchiveStore? here = current?.store;
  if (here == null && File('${target.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json').existsSync()) {
    here = await ArchiveStore.open(target);
  }
  final hereHasData = here != null && (here.folders.isNotEmpty || here.docs.isNotEmpty || here.years.isNotEmpty);
  if (!context.mounted) return null;

  // ٣) المقارنة والقرار
  String? act;
  var choice = const MergeChoice();
  if (hereHasData) {
    final diff = planMerge(here, incoming.db);
    final said = await Navigator.push<DiffDecision>(context, MaterialPageRoute(builder: (_) => ArchiveDiffScreen(diff: diff, source: source)));
    act = said?.act;
    choice = said?.choice ?? choice;
  } else {
    act = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        icon: const Icon(Icons.move_down_rounded),
        title: const Text('نقل الأرشيف إلى هذا الجهاز'),
        content: SingleChildScrollView(child: Text('من: $source\n\n'
            'سيُنقل: ${counted(incoming.years, 'سنة')}، ${counted(incoming.sections, 'قسم')}، ${counted(incoming.folders, 'إضبارة')}، ${counted(incoming.docs, 'وثيقة')}، مع النماذج والمرجع.\n\n'
            'المكان هنا: ${target.path}${placeNote(target.path) == null ? '' : '\n\n${placeNote(target.path)}'}')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          TextButton(
            key: const Key('move_in_place'),
            child: const Text('مكان آخر'),
            onPressed: () async {
              final p = await pickProjectPlace(ctx);
              if (p == null || !ctx.mounted) return;
              // فيه مشروع: لا يُستبدل من هنا
              if (await ArchiveCtx.hasArchive(p)) {
                if (ctx.mounted) await _info(ctx, 'فيه مشروع', 'في هذا المكان مشروع آخر: $p\nاختر مجلداً غيره، أو افتح ذلك المشروع أولاً ثم ادمج.');
                return;
              }
              set(() => target = Directory(p));
            },
          ),
          FilledButton(key: const Key('move_in_go'), onPressed: () => Navigator.pop(ctx, 'replace'), child: const Text('نقل')),
        ],
      )),
    );
  }
  if (act == null || !context.mounted) return null;

  // ٤) التنفيذ
  String? backup;
  final res = await runWithProgress(context, act == 'merge' ? 'جارٍ الدمج…' : 'جارٍ نقل الأرشيف…', () async {
    if (act == 'merge') {
      final s = here!;
      final zip = incoming.file ?? await exportArchiveFile(await ArchiveStore.open(incoming.folder!), save: false);
      try {
        Future<void> merge() async {
          await mergeArchivePackage(s, zip, choice: choice);
          await s.save();
        }

        // خطوة تراجع واحدة للدمج كله
        current == null ? await merge() : await s.exclusive(() => current.undo.group('دمج مشروع', merge, detail: source, merge: true));
      } finally {
        if (incoming.file == null) await dropSendFile(zip);
      }
    } else {
      // التزامن للأرشيف الحالي يوقف قبل ما ينحفظ جانباً (ما ينسخ ملف بنص الحركة)
      await current?.mirror.stop();
      if (await target.exists() && !(await target.entries(followLinks: true).isEmpty)) backup = await backupExisting(target);
      try {
        if (incoming.folder != null) {
          await copyArchiveTree(incoming.folder!, target);
        } else {
          await unpackArchive(incoming.file!, target);
        }
      } catch (_) {
        // انقطع النقل (قرص ممتلئ، قُطع القرص الخارجي): يعود الموجود إلى مكانه ويكمل عمله
        if (backup != null) {
          if (await target.exists()) await target.delete(recursive: true);
          await Directory(backup!).rename(target.path);
          current?.mirror.resume();
        }
        rethrow;
      }
    }
    // يفتح بهذا الجهاز (المكان ينحفظ)، والنماذج والفهارس تنكتب من جديد بمسارات هذا الجهاز
    final c = await ArchiveCtx.open(target.path, replaced: act != 'merge');
    await c.store.ensureFolders();
    await c.commit(registers: c.store.folders);
    for (final y in c.store.years.toList()) {
      try {
        await writeIndex(c.store, y);
      } catch (_) {}
    }
    return c;
  });
  if (res == null || !context.mounted) return null;
  if (received != null) await markReceivedMerged(received);
  if (!context.mounted) return null;

  // ٥) التأكد
  final s = res.store;
  final docs = s.docs.where((d) => !d.isDeleted).length;
  // بالنقل (تبديل/مكان فارغ) لازم نفس عدد الوثائق بالضبط؛ بالدمج يتجمعن
  final ok = act == 'merge' || docs == incoming.docs;
  final lines = [
    if (act == 'merge') 'دُمج الأرشيف ✅' else 'نُقل الأرشيف إلى هذا الجهاز ✅',
    'يحتوي الآن على: ${counted(s.years.length, 'سنة')}، ${counted(s.sections.length, 'قسم')}، ${counted(s.folders.length, 'إضبارة')}، ${counted(docs, 'وثيقة')}.',
    if (act != 'merge' && !ok) '⚠ الوثائق هنا $docs والواردة ${incoming.docs}: راجعها.',
    'المكان: ${s.root.path}',
    if (backup != null) 'حُفظ الأرشيف الذي كان هنا نسخةً باسم: ${backup!.split(RegExp(r'[\\/]')).last}',
  ];
  await _info(context, act == 'merge' ? 'تم الدمج' : 'تم النقل', lines.join('\n'));
  return res;
  } finally {
    await dropSendFile(temp);
  }
}

bool _same(String a, String b) {
  String n(String p) => p.replaceAll(RegExp(r'[\\/]+$'), '');
  return n(Directory(a).absolute.path) == n(Directory(b).absolute.path);
}

/// للفحص: مجلد جاهز بدل نافذة الاختيار.
@visibleForTesting
Future<String?> Function()? debugPickProject;

/// يدوّر على مجلد أرشيف منسوخ (المستندات، التنزيلات، الهارد/الفلاشة…) أو يخليك تختار (باللابتوب).
Future<String?> _pickCopiedFolder(BuildContext context, {String? exclude}) async {
  String? home;
  String? docs;
  try {
    docs = (await getApplicationDocumentsDirectory()).path;
    home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
  } catch (_) {}
  if (!context.mounted) return null;
  final found = await runWithProgress(context, 'جارٍ البحث عن مجلد الأرشيف…', () => findExistingArchives(copySearchBases(docs: docs, home: home)));
  final list = [for (final f in found ?? const <String>[]) if (exclude == null || !_same(f, exclude)) f];
  if (!context.mounted) return null;
  final desktop = !Platform.isAndroid && !Platform.isIOS;
  final p = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(list.isEmpty ? 'لم يُعثر على مشروع تلقائياً: اختر مجلده' : 'عُثر على ${list.length}: اختر المجلد الذي نسخته', style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        for (final f in list)
          ListTile(
            key: Key('move_in_found_$f'),
            leading: const Icon(Icons.inventory_2_rounded),
            title: Text(f.split(RegExp(r'[\\/]')).last),
            subtitle: Text(f, maxLines: 2, overflow: TextOverflow.ellipsis),
            onTap: () => Navigator.pop(ctx, f),
          ),
        ListTile(
          key: const Key('move_in_pick'),
          leading: const Icon(Icons.drive_folder_upload_rounded),
          title: const Text('اختيار المجلد بنفسي (قرص خارجي، ذاكرة، أي مكان)'),
          onTap: () async {
            final p = await (debugPickProject ?? () => FilePicker.getDirectoryPath(dialogTitle: 'مجلد المشروع'))();
            if (ctx.mounted) Navigator.pop(ctx, p);
          },
        ),
        if (!desktop && list.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text('إذا لم يستطع الهاتف قراءة مجلد من ذاكرة فلاش: انسخه إلى المستندات أو التنزيلات، أو استخدم «ملف حزمة».'),
          ),
      ]),
    ),
  );
  if (p == null || await ArchiveCtx.hasArchive(p)) return p;
  // اختار المجلد الذي فوقه (المستندات، القرص): المشروع داخله
  final inside = await findExistingArchives([Directory(p)]);
  return inside.firstOrNull ?? p;
}

/// دمج حزمة بعد مقارنتها واختيار ما يُؤخذ منها. null = ألغى. [linked]: حزمة جهاز يتزامن مع هذا المشروع.
Future<MergeReport?> reviewMerge(BuildContext context, ArchiveCtx c, File zip, String source, {bool linked = false}) async {
  final got = await runWithProgress(context, 'جارٍ المقارنة…', () async {
    final db = IncomingArchive.fromZipFile(zip).db;
    return (planMerge(c.store, db), !linked && syncIdIn(db['extra']) == syncIdOf(c.store) && await ArchiveAutoSync.enabled());
  });
  if (got == null || !context.mounted) return null;
  final said = await Navigator.push<DiffDecision>(context, MaterialPageRoute(builder: (_) => ArchiveDiffScreen(diff: got.$1, source: source, canReplace: false, linked: linked, auto: got.$2)));
  if (said == null || !context.mounted) return null;
  return runWithProgress(context, 'جارٍ الدمج…', () => mergeSelected(c, zip, null, choice: said.choice, sync: linked, label: source));
}

// ─────────────────────────── الإرسال (الجهاز القديم) ───────────────────────────

/// ينقل الأرشيف من هذا الجهاز إلى جهاز آخر. بعد ما يتأكد إن النقل سليم يسأل إذا تريد تمسحه من هنا.
/// يرجع true إذا انمسح من هذا الجهاز (البرنامج يرجع لشاشة البداية).
Future<bool> sendArchive(BuildContext context, ArchiveCtx c) async {
  final drive = GoogleAccount.supported && await GoogleAccount.instance.email() != null;
  if (!context.mounted) return false;
  final how = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('نقل الأرشيف من هذا الجهاز إلى جهاز آخر', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('النقل نسخ: يبقى الأرشيف هنا إلى أن تتأكد من فتحه في الجهاز الجديد.', textAlign: TextAlign.center),
          ),
          ListTile(
            key: const Key('move_out_wifi'),
            leading: const Icon(Icons.wifi_rounded),
            title: const Text('واي فاي مباشر'),
            subtitle: const Text('في الجهاز الجديد: «نقل الأرشيف من جهاز آخر ← واي فاي»'),
            onTap: () => Navigator.pop(ctx, 'wifi'),
          ),
          ListTile(
            key: const Key('move_out_drive'),
            leading: const Icon(Icons.cloud_upload_rounded),
            title: const Text('Google Drive'),
            subtitle: Text(drive ? 'يرفع نسخة، وتنزّلها في الجهاز الجديد' : 'سجّل الدخول من «النسخ الاحتياطي» أولاً'),
            enabled: drive,
            onTap: () => Navigator.pop(ctx, 'drive'),
          ),
          ListTile(
            key: const Key('move_out_file'),
            leading: const Icon(Icons.save_alt_rounded),
            title: const Text('حفظ حزمة الأرشيف (قرص خارجي، ذاكرة فلاش، كابل USB / Type-C)'),
            subtitle: const Text('ملف واحد يضم كل شيء: احفظه على قرص خارجي أو ذاكرة فلاش، أو انقله بالكابل'),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          ListTile(
            key: const Key('move_out_folder'),
            leading: const Icon(Icons.folder_copy_rounded),
            title: Text('نسخ مجلد «$archiveFolderName» بالكابل'),
            subtitle: const Text('يعرض مكانه، فتنسخه كاملاً إلى الجهاز الجديد'),
            onTap: () => Navigator.pop(ctx, 'folder'),
          ),
        ]),
      ),
    ),
  );
  if (how == null || !context.mounted) return false;
  try {
    switch (how) {
      case 'wifi':
        await sendArchiveLan(context, c);
      case 'drive':
        final msg = await runWithProgress(context, 'جارٍ رفع الأرشيف إلى Drive…', () => uploadArchiveDrive(c));
        if (msg == null || !context.mounted) return false;
        _snack(context, msg);
      case 'file':
        final pack = await runWithProgress(context, 'جارٍ تجهيز حزمة الأرشيف…', () async {
          final z = await c.store.exclusive(() => exportArchiveFile(c.store));
          final bad = await verifyPackage(z, c.store);
          if (bad != null) {
            await dropSendFile(z);
            throw StateError('الحزمة غير مكتملة: $bad');
          }
          return z;
        });
        try {
          if (pack == null || !context.mounted) return false;
          final size = await pack.length();
          if (!context.mounted || !await savePackage(context, pack, title: 'أين تريد حفظ حزمة الأرشيف؟ (قرص خارجي، ذاكرة فلاش…)')) return false;
          if (context.mounted) _snack(context, 'حُفظت حزمة الأرشيف ✅ (${formatSize(size)})');
        } finally {
          await dropSendFile(pack);
        }
      case 'folder':
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.folder_copy_rounded),
            title: Text('نسخ مجلد «$archiveFolderName»'),
            content: SelectableText('١) صِل الجهاز بالكابل (USB / Type-C) أو بالقرص الخارجي.\n'
                '٢) انسخ هذا المجلد كاملاً:\n${c.store.root.path}\n'
                '٣) في الجهاز الجديد ضعه في المستندات (أو التنزيلات)، وافتح نيكسا ← «نقل الأرشيف من جهاز آخر» ← «مجلد منسوخ».'),
            actions: [
              TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(text: c.store.root.path)),
                child: const Text('نسخ المسار'),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
            ],
          ),
        );
    }
  } catch (e) {
    if (context.mounted) await _info(context, 'لم يتم', e is StateError ? e.message : friendlyError(e));
    return false;
  }
  if (!context.mounted) return false;
  return _offerDeleteHere(context, c);
}

/// بعد النقل: يسأل إذا انفتح بالجديد، وإذا تريد تمسحه من هنا (بتأكيد واضح لأنه نهائي).
Future<bool> _offerDeleteHere(BuildContext context, ArchiveCtx c) async {
  final s = c.store;
  final docs = s.docs.where((d) => !d.isDeleted).length;
  var sure = false;
  final del = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('الأرشيف هنا'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('بعد وصوله وفتحه في الجهاز الجديد والتأكد من اكتماله (${counted(s.years.length, 'سنة')}، ${counted(s.folders.length, 'إضبارة')}، ${counted(docs, 'وثيقة')})، '
              'يمكنك حذفه من هذا الجهاز أو إبقاؤه.'),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const Key('move_out_sure'),
            contentPadding: EdgeInsets.zero,
            value: sure,
            onChanged: (v) => set(() => sure = v ?? false),
            title: const Text('تأكدت: فُتح في الجهاز الجديد وهو مكتمل'),
          ),
        ]),
        actions: [
          TextButton(key: const Key('move_out_keep'), onPressed: () => Navigator.pop(ctx, false), child: const Text('أبقِه هنا')),
          FilledButton(
            key: const Key('move_out_delete'),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError, iconColor: Theme.of(ctx).colorScheme.onError),
            onPressed: sure ? () => Navigator.pop(ctx, true) : null,
            child: const Text('احذفه من هذا الجهاز'),
          ),
        ],
      ),
    ),
  );
  if (del != true || !context.mounted) return false;
  // تأكيد ثاني: نهائي
  final last = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: Theme.of(ctx).colorScheme.error),
      title: const Text('حذف نهائي؟'),
      content: Text('سيُحذف مجلد الأرشيف كاملاً من هذا الجهاز:\n${s.root.path}\nولا يمكن استرجاعه (إلا من الجهاز الجديد أو من حزمة محفوظة).'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لا')),
        FilledButton(
          key: const Key('move_out_delete_final'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError, iconColor: Theme.of(ctx).colorScheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('احذف'),
        ),
      ],
    ),
  );
  if (last != true || !context.mounted) return false;
  final done = await runWithProgress(context, 'جارٍ حذف الأرشيف من هذا الجهاز…', () async {
    await ArchiveCtx.current?.mirror.stop();
    await deleteArchiveTree(s.root);
    await ArchiveCtx.forget(dropMirror: true);
    return true;
  });
  return done == true;
}

void _snack(BuildContext context, String m) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

Future<void> _info(BuildContext context, String title, String body) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(body)),
        actions: [FilledButton(key: const Key('move_info_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );
