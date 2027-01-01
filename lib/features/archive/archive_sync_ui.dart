import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_sync.dart';
import '../../core/cloud/backup_service.dart' show autoDriveKey, backupOwnerUid;
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/long_dir.dart';
import '../../core/temp_files.dart';
import '../common/pick.dart' show pickPackage;
import '../common/selection.dart' show savePackage;
import '../transfer/transfer_screen.dart' show TransferScreen, receiveFolder;
import 'archive_ctx.dart';
import 'archive_transfer_ui.dart' show reviewMerge;

/// مزامنة الأرشيف: إرسال للجهاز الثاني بالواي فاي، دمج حزمة مستلمة، ورفع/دمج من Google Drive.

const archiveDriveFolder = 'نيكسا - الأرشيف';
const _keepDrive = 10;
const _mergedKey = 'archive_merged_files';

/// الحزمة بقفل الأرشيف: لا تُؤخذ أثناء إضافة أو نقل.
Future<File> _export(ArchiveCtx c) => c.store.exclusive(() => exportArchiveFile(c.store));

/// يدمج حزمة (أضابيرها [folders] فقط، null = كلها) ويحدّث السجلات والفهارس للأضابير التي تغيّرت.
/// خطوة واحدة في «تراجع»، إلا مزامنة جهاز مربوط [sync].
Future<MergeReport> mergeSelected(ArchiveCtx c, File zip, Set<String>? folders, {MergeChoice choice = const MergeChoice(), bool sync = false, String label = ''}) => c.store.exclusive(() async {
      Future<MergeReport> go() async {
        final r = await mergeArchivePackage(c.store, zip, folders: folders, choice: choice, sync: sync);
        r.leftSections.forEach(c.rewrite);
        await c.commit(registers: r.changedFolders);
        return r;
      }

      return sync ? go() : c.undo.group('دمج نسخة', go, detail: label, merge: true);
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

Future<String?> mergeArchiveFile(BuildContext context, ArchiveCtx c) async {
  final p = await pickPackage('حزمة أرشيف من جهاز آخر (.zip)', ext: const ['zip']);
  if (p == null) return null;
  File? f;
  try {
    f = await p.file();
    if (!context.mounted) return null;
    final r = await reviewMerge(context, c, f, p.name);
    return r == null ? null : 'دمج «${p.name}»: $r';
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

Future<String?> mergeReceived(BuildContext context, ArchiveCtx c, File f) async {
  final r = await reviewMerge(context, c, f, f.uri.pathSegments.last);
  if (r == null) return null;
  await markReceivedMerged(f);
  return '$r';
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
  await noteOutsideCopy(c, 'Google Drive');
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
    if (!context.mounted) return null;
    final r = await reviewMerge(context, c, f, pick.name);
    return r == null ? null : 'دمج «${pick.name}»: $r';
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
    await noteOutsideCopy(c, 'Google Drive');
  } catch (_) {}
}

/// آخر نسخة كاملة خرجت من هذا الجهاز: متى وإلى أين.
String _outsideKey(ArchiveCtx c) => 'archive_outside_copy_${c.archiveId}';

Future<void> noteOutsideCopy(ArchiveCtx c, String where) async =>
    (await SharedPreferences.getInstance()).setString(_outsideKey(c), '${DateTime.now().toIso8601String()}|$where');

Future<(DateTime, String)?> lastOutsideCopy(ArchiveCtx c) async {
  final v = ((await SharedPreferences.getInstance()).getString(_outsideKey(c)) ?? '').split('|'), at = DateTime.tryParse(v.first);
  return at == null ? null : (at, v.skip(1).join('|'));
}

/// حفظ حزمة المشروع كاملة في مكان يختاره (فلاش، قرص، مجلد MEGA). null = أُلغي.
Future<String?> saveArchiveCopy(BuildContext context, ArchiveCtx c) async {
  final f = await _export(c);
  try {
    if (!context.mounted || !await savePackage(context, f, title: 'أين تريد حفظ نسخة الأرشيف؟')) return null;
    await noteOutsideCopy(c, 'ملف حفظته');
    return 'حُفظت نسخة الأرشيف ✅';
  } finally {
    await dropSendFile(f);
  }
}

/// مشاركة الحزمة إلى تطبيق (MEGA، تيليغرام…).
Future<String?> shareArchiveCopy(ArchiveCtx c) async {
  final f = await _export(c); // تُحذف عند الفتح التالي: التطبيق المستلم قد يقرأها بعد إغلاق المشاركة
  final r = await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], fileNameOverrides: [f.uri.pathSegments.last]));
  if (r.status != ShareResultStatus.success) return null;
  await noteOutsideCopy(c, 'مشاركة إلى تطبيق');
  return 'سُلّمت النسخة إلى التطبيق: تأكد فيه من اكتمال الرفع';
}
