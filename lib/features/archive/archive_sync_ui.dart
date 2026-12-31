import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_sync.dart';
import '../../core/cloud/backup_service.dart' show autoDriveKey, backupOwnerUid;
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/long_dir.dart';
import '../../core/temp_files.dart';
import '../common/pick.dart' show pickedToFile;
import '../common/selection.dart' show savePackage;
import '../transfer/transfer_screen.dart' show TransferScreen, receiveFolder;
import 'archive_auto_sync.dart';
import 'archive_ctx.dart';

/// مزامنة الأرشيف: إرسال للجهاز الثاني بالواي فاي، دمج حزمة مستلمة، ورفع/دمج من Google Drive.

const archiveDriveFolder = 'نيكسا - الأرشيف';
const _keepDrive = 10;
const _mergedKey = 'archive_merged_files';

/// الحزمة بقفل الأرشيف: لا تُؤخذ أثناء إضافة أو نقل.
Future<File> _export(ArchiveCtx c) => c.store.exclusive(() => exportArchiveFile(c.store));

/// يدمج حزمة ويحدّث السجلات والفهارس للاضابير الي تغيّرت.
Future<String> mergePackage(ArchiveCtx c, File zip) async => '${await mergeSelected(c, zip, null)}';

/// مثلها للأضابير [folders] فقط (null = كلها)، مع التقرير كاملاً.
Future<MergeReport> mergeSelected(ArchiveCtx c, File zip, Set<String>? folders) => c.store.exclusive(() async {
      final r = await mergeArchivePackage(c.store, zip, folders: folders);
      await c.commit(registers: r.changedFolders);
      return r;
    });

Future<void> sendArchiveLan(BuildContext context, ArchiveCtx c) async {
  final f = await _export(c);
  try {
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => TransferScreen(initialFiles: [f])));
  } finally {
    await dropSendFile(f);
  }
}

Future<String?> mergeArchiveFile(ArchiveCtx c) async {
  final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip'], dialogTitle: 'حزمة أرشيف من جهاز آخر (.zip)');
  final p = picked.firstOrNull;
  if (p == null) return null;
  File? f;
  try {
    f = await pickedToFile(p);
    return 'دمج «${p.name}»: ${await mergePackage(c, f)}';
  } catch (e) {
    return 'تعذّر الدمج: ${friendlyError(e)}';
  } finally {
    await dropSendFile(f);
  }
}

/// حزم أرشيف وصلت بالواي فاي (بمجلد الاستلام) وما اندمجت بعد.
Future<List<File>> receivedArchives() async {
  try {
    final dir = await receiveFolder();
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getStringList(_mergedKey) ?? const [];
    final out = <File>[];
    await for (final e in dir.entries(followLinks: true)) {
      if (e is! File) continue;
      final n = e.uri.pathSegments.last;
      if (!n.startsWith(archiveZipPrefix) || !n.endsWith('.zip')) continue;
      if (done.contains('$n|${await e.length()}')) continue;
      out.add(e);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

Future<String> mergeReceived(ArchiveCtx c, File f) async {
  final msg = await mergePackage(c, f);
  await markReceivedMerged(f);
  return msg;
}

/// حزمة وصلت بالواي فاي واندمجت/انتقلت: ما يرجع يطلع تنبيهها.
Future<void> markReceivedMerged(File f) async {
  final prefs = await SharedPreferences.getInstance();
  final n = f.uri.pathSegments.last;
  await prefs.setStringList(_mergedKey, [...(prefs.getStringList(_mergedKey) ?? const []), '$n|${await f.length()}']);
}

Future<String> uploadArchiveDrive(ArchiveCtx c) async {
  final drive = GoogleAccount.instance.drive();
  final folder = await drive.ensureFolder(archiveDriveFolder);
  final pack = await _export(c);
  final DriveFile f;
  final int size;
  try {
    size = await pack.length();
    f = await drive.uploadFile(folder, archiveZipName(), pack);
  } finally {
    await dropSendFile(pack);
  }
  final olds = (await drive.list(folder)).where((x) => x.name.startsWith(archiveZipPrefix)).toList();
  for (final o in olds.skip(_keepDrive)) {
    try {
      await drive.delete(o.id);
    } catch (_) {}
  }
  return 'رُفع الأرشيف إلى Drive ✅ (${formatSize(f.size ?? size)})';
}

Future<String?> mergeFromDrive(BuildContext context, ArchiveCtx c) async {
  final drive = GoogleAccount.instance.drive();
  final folder = await drive.ensureFolder(archiveDriveFolder);
  final files = (await drive.list(folder)).where((x) => x.name.endsWith('.zip')).toList();
  if (files.isEmpty) return 'لا يوجد أرشيف مرفوع على Drive بعد';
  if (!context.mounted) return null;
  final pick = await showModalBottomSheet<DriveFile>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('اختر النسخة التي تريد دمجها', style: TextStyle(fontWeight: FontWeight.w700))),
        for (final f in files)
          ListTile(
            leading: const Icon(Icons.inventory_2_rounded),
            title: Text(f.name.replaceAll('.zip', '')),
            subtitle: f.size == null ? null : Text(formatSize(f.size!)),
            onTap: () => Navigator.pop(ctx, f),
          ),
      ]),
    ),
  );
  if (pick == null) return null;
  final f = await sendFileFor('drive.zip');
  try {
    await drive.downloadTo(pick.id, f);
    return 'دمج «${pick.name}»: ${await mergePackage(c, f)}';
  } finally {
    await dropSendFile(f);
  }
}

/// آخر نسخة تلقائية (لكل حساب لحاله).
String get _lastAuto => backupOwnerUid == null ? 'archive_last_drive' : 'archive_last_drive_$backupOwnerUid';

/// نسخة تلقائية للأرشيف بالدرايف مرة باليوم (إذا النسخ التلقائي مشغّل بالنسخ الاحتياطي). أي خطأ ينتجاهل.
Future<void> autoArchiveDrive(ArchiveCtx c) async {
  try {
    if (!GoogleAccount.supported) return;
    final prefs = await SharedPreferences.getInstance();
    // نفس مفتاح شاشة النسخ الاحتياطي (لكل حساب مفتاحه)
    if (prefs.getBool(autoDriveKey) != true) return;
    if (await GoogleAccount.instance.email() == null) return;
    final last = DateTime.tryParse(prefs.getString(_lastAuto) ?? '');
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) return;
    final drive = GoogleAccount.instance.drive(interactive: false);
    final folder = await drive.ensureFolder(archiveDriveFolder);
    final pack = await _export(c);
    try {
      await drive.uploadFile(folder, archiveZipName(), pack);
    } finally {
      await dropSendFile(pack);
    }
    final olds = (await drive.list(folder)).where((x) => x.name.startsWith(archiveZipPrefix)).toList();
    for (final o in olds.skip(_keepDrive)) {
      try {
        await drive.delete(o.id);
      } catch (_) {}
    }
    await prefs.setString(_lastAuto, DateTime.now().toIso8601String());
  } catch (_) {}
}

/// قائمة المزامنة (من شاشة الأرشيف).
Future<String?> archiveSyncSheet(BuildContext context, ArchiveCtx c) async {
  final drive = GoogleAccount.supported && await GoogleAccount.instance.email() != null;
  if (!context.mounted) return null;
  final v = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('المزامنة والنسخ: الدمج يضيف الناقص فقط، ولا يحذف شيئاً', style: TextStyle(fontWeight: FontWeight.w700))),
        ListTile(key: const Key('sync_lan_send'), leading: const Icon(Icons.wifi_rounded), title: const Text('إرسال الأرشيف إلى الجهاز الآخر (واي فاي)'),
            subtitle: const Text('في الجهاز الآخر افتح «النقل عبر الواي فاي ← استقبال»'), onTap: () => Navigator.pop(ctx, 'lan')),
        ListTile(key: const Key('sync_file_merge'), leading: const Icon(Icons.merge_rounded), title: const Text('دمج حزمة أرشيف (ملف zip)'),
            onTap: () => Navigator.pop(ctx, 'file')),
        if (drive) ...[
          _AutoSyncTile(onNow: () => Navigator.pop(ctx, 'now')),
          ListTile(leading: const Icon(Icons.cloud_upload_rounded), title: const Text('رفع نسخة الأرشيف إلى Google Drive'),
              subtitle: const Text('يحتفظ بآخر 10 نسخ'), onTap: () => Navigator.pop(ctx, 'up')),
          ListTile(leading: const Icon(Icons.cloud_download_rounded), title: const Text('دمج من Google Drive'), onTap: () => Navigator.pop(ctx, 'down')),
        ] else
          const ListTile(leading: Icon(Icons.cloud_off_rounded), title: Text('Google Drive'), subtitle: Text('سجّل الدخول من «النسخ الاحتياطي» لتستخدمه هنا')),
        ListTile(leading: const Icon(Icons.save_alt_rounded), title: const Text('حفظ نسخة الأرشيف (قرص خارجي، MEGA…)'), onTap: () => Navigator.pop(ctx, 'save')),
      ]),
    ),
  );
  if (!context.mounted) return null;
  try {
    switch (v) {
      case 'lan':
        await sendArchiveLan(context, c);
        return null;
      case 'file':
        return await mergeArchiveFile(c);
      case 'now':
        return '${await ArchiveAutoSync.instance.syncNow()}';
      case 'up':
        return await uploadArchiveDrive(c);
      case 'down':
        return await mergeFromDrive(context, c);
      case 'save':
        final f = await _export(c);
        try {
          if (!context.mounted) return null;
          return await savePackage(context, f, title: 'أين تريد حفظ نسخة الأرشيف؟') ? 'حُفظت نسخة الأرشيف ✅' : null;
        } finally {
          await dropSendFile(f);
        }
    }
  } catch (e) {
    return friendlyError(e);
  }
  return null;
}


/// مزامنة الأجهزة (Google Drive): مفتاح التلقائي، وزر «زامن هسه».
class _AutoSyncTile extends StatefulWidget {
  const _AutoSyncTile({required this.onNow});
  final VoidCallback onNow;
  @override
  State<_AutoSyncTile> createState() => _AutoSyncTileState();
}

class _AutoSyncTileState extends State<_AutoSyncTile> {
  bool? _on;
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    () async {
      final on = await ArchiveAutoSync.enabled();
      final last = await ArchiveAutoSync.last();
      if (mounted) {
        setState(() {
          _on = on;
          _last = last;
        });
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    final l = _last;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SwitchListTile(
        key: const Key('sync_auto'),
        secondary: const Icon(Icons.sync_rounded),
        title: const Text('مزامنة تلقائية بين الهاتف والحاسوب'),
        subtitle: const Text('حساب Google نفسه في الجهازين: عند الفتح، وكل ١٠ دقائق، وعند الخروج'),
        value: _on ?? false,
        onChanged: _on == null
            ? null
            : (v) async {
                await ArchiveAutoSync.setEnabled(v);
                if (v) {
                  await ArchiveAutoSync.instance.start();
                } else {
                  ArchiveAutoSync.instance.stop();
                }
                if (mounted) setState(() => _on = v);
              },
      ),
      ListTile(
        key: const Key('sync_now'),
        leading: const Icon(Icons.sync_alt_rounded),
        title: const Text('زامن الآن (يدوياً)'),
        subtitle: Text(l == null
            ? 'لم تتم أي مزامنة بعد'
            : 'آخر مزامنة: ${l.year}/${l.month.toString().padLeft(2, '0')}/${l.day.toString().padLeft(2, '0')} ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}'),
        onTap: widget.onNow,
      ),
    ]);
  }
}
