import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ar_text.dart';
import '../../core/cancel.dart';
import '../../core/errors.dart';
import '../../core/archive/archive_pick.dart';
import '../../core/archive/archive_sync.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/cloud/backup_content.dart';
import '../../core/cloud/backup_service.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_config.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart' show RestoreResult;
import '../../core/history/op_log.dart';
import '../../core/temp_files.dart';
import '../archive/archive_ctx.dart';
import '../archive/archive_sync_ui.dart' show archiveDriveFolder, mergeSelected;
import '../common/pick.dart';
import 'content_screen.dart';
import 'content_tree.dart';

/// نسخة على Google Drive: ملفات نيكسا أو الأرشيف.
class DriveCopy {
  DriveCopy(this.file, {required this.archive});
  final DriveFile file;
  final bool archive;

  ({String? when, String kind, String who, String label}) get label => copyLabel(file.name, archive: archive);
}

/// عنوان النسخة: الاسم الذي أعطاه المستخدم، وإلا وقتها.
String copyTitle(DriveCopy c) {
  final l = c.label;
  return l.label.isNotEmpty ? l.label : (l.when == null ? c.file.name : ltr(l.when!));
}

String copyNameFor(DriveCopy c, String label) => renamedCopy(c.file.name, label, archive: c.archive, part: c.archive && c.label.kind != 'أرشيف');

/// ما على هذا الجهاز: الملفات، والأرشيف إن وُجد.
class LocalSource {
  LocalSource(this.content, this.ctx, this.archive);
  final BackupContent content;
  final ArchiveCtx? ctx;
  final ArchiveContents? archive;

  List<PickNode> tree() => [...backupTree(content), if (archive != null) ...archiveTree(archive!)];

  static Future<LocalSource> load() async {
    ArchiveCtx? c;
    try {
      c = await ArchiveCtx.openSaved();
    } catch (_) {
      // مجلد الأرشيف غير متاح الآن (قرص مفصول، إذن): الملفات تُعرض وحدها
    }
    return LocalSource(await localContent(), c, c == null ? null : archiveContents(c.store.toJson()));
  }
}

const _archiveToo = 'backup_archive_too';

/// اختيار ما يدخل النسخة من هذا الجهاز. الملفات محددة كلها، والأرشيف حسب آخر اختيار للمستخدم.
Future<(LocalSource, Set<String>)?> chooseLocal(BuildContext context, {required String title, required String action, required IconData icon}) async {
  final src = await runWithProgress(context, 'جارٍ قراءة المحتوى…', LocalSource.load);
  if (src == null || !context.mounted) return null;
  final prefs = await SharedPreferences.getInstance(), tree = src.tree();
  if (!context.mounted) return null;
  final withArchive = prefs.getBool(_archiveToo) ?? false;
  final keys = await Navigator.push<Set<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => BackupContentScreen(
        title: title,
        tree: tree,
        action: action,
        actionIcon: icon,
        selected: {for (final n in tree) for (final l in n.leaves) if (!l.key.startsWith('a:') || withArchive) l.key},
        note: src.archive == null ? 'الأرشيف: لم يُختر مكانه على هذا الجهاز بعد، فلا يظهر هنا.' : 'افتح أي مجموعة لترى ما فيها، وألغِ تحديد ما لا تريده. الأرشيف يُحفظ في نسخة منفصلة.',
        empty: 'لا توجد ملفات في نيكسا بعد',
      ),
    ),
  );
  if (keys == null) return null;
  if (src.archive != null) await prefs.setBool(_archiveToo, keys.any((k) => k.startsWith('a:')));
  return (src, keys);
}

bool _hasFiles(Set<String> keys) => keys.any((k) => !k.startsWith('a:'));

/// يبقي من الشجرة ما اختير فقط (لتقرير ما رُفع).
List<PickNode> onlyPicked(List<PickNode> tree, Set<String> keys) => [
      for (final n in tree)
        if (!n.isGroup)
          if (keys.contains(n.key)) n else ...const <PickNode>[]
        else if (n.leaves.any((l) => keys.contains(l.key)))
          PickNode(key: n.key, title: n.title, subtitle: n.subtitle, icon: n.icon, color: n.color, children: onlyPicked(n.children, keys)),
    ];

/// أسماء ما اختير، لسجل العمليات.
List<String> pickedNames(List<PickNode> tree, Set<String> keys) => [for (final n in tree) for (final l in n.leaves) if (keys.contains(l.key)) l.title];

Future<void> logBackup(String title, List<PickNode> tree, Set<String> keys) async {
  final names = pickedNames(tree, keys), t = PickTotals([for (final n in tree) for (final l in n.leaves) if (keys.contains(l.key)) l]);
  await (await OpLog.instance()).add(title, const [], changes: ['$t', ...names]);
}

/// ملفات النسخة من المختار: نسخة الملفات، وحزمة الأرشيف (كاملة أو جزء).
Future<List<File>> localPackages(LocalSource src, Set<String> keys) async {
  final out = <File>[], folders = foldersOf(keys);
  try {
    if (_hasFiles(keys)) out.add(await makeBackup(pick: pickOf(keys)));
    if (folders.isNotEmpty) out.add(await _archivePack(src, folders));
  } catch (_) {
    for (final f in out) {
      await dropSendFile(f);
    }
    rethrow;
  }
  return out;
}

bool _wholeArchive(LocalSource src, Set<String> folders) => src.archive!.folders.length == folders.length;

/// حزمة الأضابير المختارة، والجزء منها باسم يدل عليه.
Future<File> _archivePack(LocalSource src, Set<String> folders) async {
  final all = _wholeArchive(src, folders), store = src.ctx!.store;
  final f = await store.exclusive(() => exportArchiveFile(store, folders: all ? null : folders));
  if (all) return f;
  try {
    return await f.rename((await sendFileFor(renamedCopy(archiveZipName(), '', part: true))).path);
  } finally {
    await dropSendFile(f); // المجلد القديم
  }
}

String archiveSummary(PickTotals t) => [counted(t.folders, 'إضبارة'), counted(t.docs, 'وثيقة'), if (t.images > 0) counted(t.images, 'صورة')].join(' • ');

PickTotals _totals(List<PickNode> tree, Set<String> keys, {required bool archive}) =>
    PickTotals([for (final n in tree) for (final l in n.leaves) if (keys.contains(l.key) && l.key.startsWith('a:') == archive) l]);

/// يرفع، وإن أُلغي أثناء الرفع تُنقل النسخة التي وصلت إلى سلة المحذوفات: الإلغاء لا يترك نسخة.
Future<DriveFile> _keepUnlessCancelled(ProgressTask task, DriveClient drive, Future<DriveFile> Function() put) async {
  task.check();
  final f = await put();
  try {
    task.check();
  } catch (_) {
    await drive.trash(f.id);
    rethrow;
  }
  return f;
}

/// اختيار ثم رفع إلى Google Drive بنسبة وإلغاء، ثم تقرير بما رُفع.
Future<void> uploadFlow(BuildContext context, DriveClient drive) async {
  final got = await chooseLocal(context, title: 'ماذا ترفع؟', action: 'رفع المحدد إلى Google Drive', icon: Icons.cloud_upload_rounded);
  if (got == null || !context.mounted) return;
  final (src, keys) = got;
  final tree = src.tree();
  final done = await runTask<int>(context, 'جارٍ الرفع إلى Google Drive…', (task) async {
    final folders = foldersOf(keys), files = _hasFiles(keys), both = files && folders.isNotEmpty;
    var bytes = 0;
    final up = <DriveFile>[];
    void Function(int, int) step(String what, double from, double span) => (sent, total) {
          if (sent < total) task.check();
          task.fraction(from + span * (total == 0 ? 0 : sent / total), '$what: ${formatSize(sent)} من ${formatSize(total)}');
        };
    if (files) {
      final pick = pickOf(keys);
      task.fraction(0, 'تجهيز الملفات…');
      final f = await _keepUnlessCancelled(task, drive, () => uploadBackup(drive, pick: pick, progress: step('الملفات', 0, both ? 0.5 : 1)));
      up.add(f);
      bytes += f.size ?? 0;
    }
    if (folders.isNotEmpty) {
      task.fraction(both ? 0.5 : 0, 'تجهيز الأرشيف…');
      final all = _wholeArchive(src, folders), pack = await _archivePack(src, folders);
      try {
        final dir = await drive.ensureFolder(archiveDriveFolder);
        final f = await _keepUnlessCancelled(task, drive, () => drive.uploadFile(dir, pack.uri.pathSegments.last, pack, description: '${all ? '' : 'نسخة جزئية • '}${archiveSummary(_totals(tree, keys, archive: true))}', progress: step('الأرشيف', both ? 0.5 : 0, both ? 0.5 : 1)));
        bytes += f.size ?? 0;
      } on CancelSignal {
        // أُلغيت كلها: ما رُفع قبل الأرشيف يُسحب أيضاً
        for (final f in up) {
          await drive.trash(f.id);
        }
        rethrow;
      } catch (e) {
        if (up.isEmpty) rethrow;
        throw 'رُفعت نسخة الملفات ✅، وتعذّر رفع الأرشيف: ${friendlyError(e)}';
      } finally {
        await dropSendFile(pack);
      }
    }
    await logBackup('رفع نسخة إلى Google Drive', tree, keys);
    return bytes;
  });
  if (done == null) return;
  final head = 'رُفعت النسخة إلى Google Drive ✅ (${formatSize(done)})';
  // الشاشة أُغلقت أثناء الرفع: تظهر رسالة بدل التقرير
  await showReport(context, 'تفاصيل ما رُفع', head, onlyPicked(tree, keys));
}

/// تقرير بعد العملية. إن اكتملت في الخلفية تظهر رسالة فيها «التفاصيل» ولا تُفتح شاشة فوق عمل المستخدم.
Future<void> showReport(BuildContext context, String title, String head, List<PickNode> tree, {Set<String> open = const {}}) async {
  Route<void> page() => MaterialPageRoute<void>(builder: (_) => BackupContentScreen(title: title, head: head, tree: tree, open: open, empty: head));
  if (!TaskHub.instance.takeBackgroundDone() && context.mounted) {
    await Navigator.push(context, page());
    return;
  }
  appMessengerKey.currentState?.showSnackBar(SnackBar(
    content: Text(head),
    action: SnackBarAction(label: 'التفاصيل', onPressed: () => appNavigatorKey.currentState?.push(page())),
  ));
}

/// نتيجة استعادة: كل اسم أين صار.
List<PickNode> restoreReport({RestoreResult? files, MergeReport? archive, BackupContent? picked, BackupContent? had}) {
  final persons = {for (final p in had?.persons ?? const <BackupEntry>[]) p.id}, temps = {for (final p in had?.templates ?? const <BackupEntry>[]) p.id};
  String folder(dynamic f, int n) => '${f.name} — ${showNumber('${f.number}')} (${counted(n, 'وثيقة')})';
  return namesTree([
    if (files != null) ('أُضيفت', Icons.check_circle_rounded, files.addedNames.map(prettyName).toList()),
    if (archive != null) ('أضابير أُضيفت إليها وثائق', Icons.create_new_folder_rounded, [for (final e in archive.addedTo.entries) folder(e.key, e.value)]),
    if (archive != null) ('أضابير تحدّثت وثائقها', Icons.sync_rounded, [for (final e in archive.updatedIn.entries) folder(e.key, e.value)]),
    if (picked != null) ('أشخاص وقوالب أُضيفت', Icons.person_add_rounded, [for (final p in picked.persons) if (!persons.contains(p.id)) p.name, for (final t in picked.templates) if (!temps.contains(t.id)) t.name]),
    if (files != null) ('موجودة من قبل، لم تتغير', Icons.inventory_2_rounded, files.keptNames.map(prettyName).toList()),
    if (files != null) ('تالفة داخل النسخة، لم تُضف', Icons.error_outline_rounded, files.damagedNames.map(prettyName).toList()),
  ]);
}

/// يعرض محتوى ملف نسخة أو حزمة أرشيف، ويستعيد ما يختاره المستخدم، ثم تقرير بالأسماء.
Future<void> restoreFlow(BuildContext context, File zip, {bool? archive, String title = 'ماذا تستعيد؟'}) async {
  final isArchive = archive ?? await isArchivePackage(zip);
  if (!context.mounted) return;
  if (isArchive) return _restoreArchive(context, zip, title);
  final read = await runWithProgress(context, 'جارٍ قراءة النسخة…', () async => (await readBackupContent(zip), await localContent()));
  if (read == null || !context.mounted) return;
  final (content, here) = read;
  final tree = backupTree(content, have: here);
  final keys = await Navigator.push<Set<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => BackupContentScreen(
        title: title,
        tree: tree,
        action: 'استعادة المحدد',
        actionIcon: Icons.settings_backup_restore_rounded,
        selected: {for (final n in tree) for (final l in n.leaves) if (l.tagGood || l.key == 's') l.key},
        note: 'المحدد هو الناقص عندك فقط. إن حددت ملفاً موجوداً يُضاف ملفاً ثانياً باسم «(من النسخة)»، ولا يُحذف أو يتغير شيء من ملفاتك.',
        empty: 'لا توجد ملفات في هذه النسخة',
      ),
    ),
  );
  if (keys == null || !context.mounted) return;
  final pick = pickOf(keys, have: {for (final f in here.files) f.id});
  final r = await runWithProgress(context, 'جارٍ الاستعادة…', () async {
    final r = await restoreBackup(zip, pick: pick);
    await logBackup('استعادة من نسخة احتياطية', tree, keys);
    return r;
  });
  if (r == null || !context.mounted) return;
  await showReport(context, 'نتيجة الاستعادة', restoredText(r), restoreReport(files: r, picked: content.pick(pick), had: here), open: const {'g0', 'g3'});
}

Future<void> _restoreArchive(BuildContext context, File zip, String title) async {
  final read = await runWithProgress(context, 'جارٍ قراءة الأرشيف…', () async {
    final c = await ArchiveCtx.openSaved();
    if (c == null) throw 'افتح قسم «الأرشفة والترحيل» واختر مكان الأرشيف أولاً، ثم أعد الاستعادة.';
    return (c, await readArchiveContents(zip, mine: '${c.store.extra['ownerUid'] ?? ''}'));
  });
  if (read == null || !context.mounted) return;
  final (c, content) = read;
  final tree = archiveTree(content, haveDocs: {for (final d in c.store.docs) d.id}, haveFolders: {for (final f in c.store.folders) f.id}, binned: {for (final d in c.store.trashed) d.id});
  final keys = await Navigator.push<Set<String>>(
    context,
    MaterialPageRoute(
      builder: (_) => BackupContentScreen(
        title: title,
        tree: tree,
        action: 'دمج المحدد في الأرشيف',
        actionIcon: Icons.merge_rounded,
        selected: {for (final n in tree) for (final l in n.leaves) l.key},
        open: {for (final n in tree) n.key},
        note: 'الدمج يضيف الناقص ويأخذ التعديل الأحدث، ولا يُحذف شيء نهائياً. السجلات والفهارس تُكتب من جديد.',
        empty: 'لا توجد أضابير في هذه النسخة',
      ),
    ),
  );
  if (keys == null || !context.mounted) return;
  final folders = foldersOf(keys);
  final r = await runWithProgress(context, 'جارٍ الدمج في الأرشيف…', () async {
    final r = await mergeSelected(c, zip, folders.length == content.folders.length ? null : folders);
    await logBackup('دمج أرشيف من نسخة', tree, keys);
    return r;
  });
  if (r == null || !context.mounted) return;
  // وثائق في النسخة حذفها المستخدم هنا: الدمج يحترم الحذف، فيُسأل هل يريدها
  final inCopy = {for (final f in content.folders) if (folders.contains(f.id)) ...f.docs};
  final binned = [for (final d in c.store.trashed) if (inCopy.contains(d.id)) d];
  var back = 0;
  if (binned.isNotEmpty) {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${counted(binned.length, 'وثيقة')} في سلة المحذوفات'),
        content: const Text('هذه الوثائق موجودة في النسخة، وقد حذفتها من الأرشيف هنا. هل تريد إرجاعها؟', style: TextStyle(height: 1.7)),
        actions: [
          TextButton(key: const Key('bin_keep'), onPressed: () => Navigator.pop(ctx, false), child: const Text('اتركها محذوفة')),
          FilledButton(key: const Key('bin_back'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أرجعها')),
        ],
      ),
    );
    if (yes == true && context.mounted) {
      final done = await runWithProgress(context, 'جارٍ إرجاع الوثائق…', () async {
        await c.store.exclusive(() async {
          for (final d in binned) {
            c.store.restore(d);
          }
          await c.commit(registers: {for (final d in binned) c.store.folderOf(d)});
        });
        return true;
      });
      if (done == true) back = binned.length;
    }
  }
  if (!context.mounted) return;
  await showReport(context, 'نتيجة الدمج', '$r${back > 0 ? '، ورجعت ${counted(back, 'وثيقة')} من سلة المحذوفات' : ''}', restoreReport(archive: r), open: const {'g1', 'g2'});
}

/// كل النسخ على Google Drive: الملفات والأرشيف، الأحدث أولاً.
Future<List<DriveCopy>> listCopies(DriveClient drive) async {
  final out = <DriveCopy>[];
  // المجلد الذي لم يُنشأ بعد لا يُنشأ بمجرد العرض
  for (final (name, archive) in [(GoogleConfig.backupFolderName, false), (GoogleConfig.oldBackupFolderName, false), (archiveDriveFolder, true)]) {
    final id = await drive.findFolder(name);
    if (id == null) continue;
    out.addAll([for (final f in await drive.list(id)) if (f.name.endsWith('.zip')) DriveCopy(f, archive: archive)]);
  }
  return out..sort((a, b) => (b.file.modified ?? DateTime(2000)).compareTo(a.file.modified ?? DateTime(2000)));
}

/// ينزّل نسخة بنسبة وإلغاء ثم ينفذ [then] عليها، ويحذف الملف المؤقت بعدها دائماً.
Future<void> withCopy(BuildContext context, DriveClient drive, DriveCopy c, Future<void> Function(BuildContext context, File zip) then) async {
  final f = await sendFileFor(c.file.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' '));
  try {
    if (!context.mounted) return;
    final ok = await runTask<bool>(context, 'جارٍ تنزيل النسخة…', allowBackground: false, (task) async {
      final total = c.file.size ?? 0;
      await drive.downloadTo(c.file.id, f, progress: (got) {
        task.check();
        total > 0 ? task.fraction(got / total, '${formatSize(got)} من ${formatSize(total)}') : task.text.value = formatSize(got);
      });
      return true;
    });
    if (ok != true || !context.mounted) return;
    await then(context, f);
  } finally {
    await dropSendFile(f);
  }
}

/// تعديل محتوى نسخة مرفوعة: إزالة عناصر منها، أو إضافة ملفات من هذا الجهاز.
/// تُرفع النسخة المعدّلة أولاً، ثم تُنقل القديمة إلى سلة محذوفات Google Drive؛ فلا تضيع نسخة إن انقطع الاتصال.
/// ترجع true إذا تغيّرت النسخة.
Future<bool> editCopy(BuildContext context, DriveClient drive, DriveCopy c) async {
  var changed = false;
  await withCopy(context, drive, c, (context, zip) async {
    final read = await runWithProgress(context, 'جارٍ قراءة النسخة…', () async {
      if (c.archive) return (archiveTree(await readArchiveContents(zip, mine: await _archiveOwner())), const <PickNode>[]);
      final content = await readBackupContent(zip), here = await localContent();
      final files = {for (final f in content.files) f.id}, persons = {for (final p in content.persons) p.id}, temps = {for (final t in content.templates) t.id};
      final rest = BackupContent(
        files: [for (final f in here.files) if (!files.contains(f.id)) f],
        persons: [for (final p in here.persons) if (!persons.contains(p.id)) p],
        templates: [for (final t in here.templates) if (!temps.contains(t.id)) t],
        settings: here.settings && !content.settings,
      );
      return (backupTree(content), backupTree(rest, prefix: '+'));
    });
    if (read == null || !context.mounted) return;
    final (inside, extra) = read;
    final before = {for (final n in inside) for (final l in n.leaves) l.key};
    final tree = [
      PickNode(key: 'in', title: 'في النسخة', icon: Icons.cloud_done_rounded, children: inside),
      if (extra.isNotEmpty) PickNode(key: 'out', title: 'إضافة من هذا الجهاز', icon: Icons.add_circle_rounded, children: extra),
    ];
    final keys = await Navigator.push<Set<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => BackupContentScreen(
          title: 'تعديل محتوى النسخة',
          tree: inside.isEmpty && extra.isEmpty ? const [] : [if (inside.isNotEmpty) tree.first, if (extra.isNotEmpty) tree.last],
          action: 'حفظ التعديل في Google Drive',
          actionIcon: Icons.save_rounded,
          selected: before,
          open: const {'in'},
          note: c.archive
              ? 'ألغِ تحديد ما تريد إزالته من هذه النسخة. الأرشيف على جهازك لا يتغير.'
              : 'ألغِ تحديد ما تريد إزالته من هذه النسخة، وحدّد ما تريد إضافته إليها من هذا الجهاز. ملفاتك على الجهاز لا تتغير.',
        ),
      ),
    );
    if (keys == null || !context.mounted) return;
    if (keys.length == before.length && keys.containsAll(before)) {
      messengerOf(context)?.showSnackBar(const SnackBar(content: Text('لم تغيّر شيئاً في النسخة')));
      return;
    }
    final done = await runTask<bool>(context, 'جارٍ حفظ النسخة المعدّلة…', allowBackground: false, (task) async {
      task.fraction(0, 'تجهيز النسخة…');
      final label = c.label.label;
      // المعدّلة تأخذ اسم صاحبها، وليست نسخة تلقائية (التنظيف لا يحذفها)
      final name = label.isNotEmpty ? c.file.name : renamedCopy(c.file.name, '', archive: c.archive, part: c.archive);
      final leaves = [for (final n in tree) for (final l in n.leaves) if (keys.contains(l.key)) l], sum = PickTotals(leaves);
      final f = c.archive ? await trimArchivePackage(zip, name, foldersOf(keys)) : await rebuildBackup(zip, name, pickOf(keys), pickOf(keys, prefix: '+'));
      try {
        final dir = await drive.ensureFolder(c.archive ? archiveDriveFolder : GoogleConfig.backupFolderName);
        await _keepUnlessCancelled(task, drive, () => drive.uploadFile(dir, name, f, description: 'نسخة معدّلة • ${c.archive ? archiveSummary(sum) : [counted(sum.files, 'ملف'), if (sum.persons > 0) counted(sum.persons, 'شخص'), if (sum.templates > 0) counted(sum.templates, 'قالب')].join(' • ')}',
            progress: (sent, total) {
          if (sent < total) task.check();
          task.fraction(total == 0 ? 0 : sent / total, '${formatSize(sent)} من ${formatSize(total)}');
        }));
      } finally {
        await dropSendFile(f);
      }
      await drive.trash(c.file.id);
      await (await OpLog.instance()).add('تعديل نسخة على Google Drive', const [], changes: [
        for (final n in tree) for (final l in n.leaves) if (before.contains(l.key) && !keys.contains(l.key)) 'أُزيل: ${l.title}' else if (!before.contains(l.key) && keys.contains(l.key)) 'أُضيف: ${l.title}',
      ]);
      return true;
    });
    if (done != true) return;
    changed = true;
    if (context.mounted) messengerOf(context)?.showSnackBar(const SnackBar(content: Text('حُفظت النسخة المعدّلة ✅ والقديمة في سلة محذوفات Google Drive')));
  });
  return changed;
}

Future<String> _archiveOwner() async => '${(await ArchiveCtx.openSaved())?.store.extra['ownerUid'] ?? backupOwnerUid ?? ''}';
