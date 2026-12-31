import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../common/hint.dart';
import '../common/ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/cloud/backup_service.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/cloud/google_config.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart' show RestoreResult;
import '../../core/temp_files.dart';
import '../common/selection.dart' show savePackage;
import '../../core/errors.dart';
import '../../core/ar_text.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  String? _email;
  bool _auto = false;
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final mail = GoogleAccount.supported ? await GoogleAccount.instance.email() : null;
    if (!mounted) return;
    setState(() {
      _email = mail;
      _auto = prefs.getBool(autoDriveKey) ?? false;
      _last = DateTime.tryParse(prefs.getString(lastDriveKey) ?? '');
    });
  }

  void _msg(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      _msg(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _saveLocal() => _run(() async {
        final f = await makeBackup();
        try {
          if (!mounted) return;
          final size = await f.length();
          final ok = await savePackage(context, f, title: 'أين تحفظ النسخة؟');
          _msg(ok ? 'حُفظت النسخة ✅ (${formatSize(size)})' : 'أُلغي الحفظ');
        } finally {
          await dropSendFile(f);
        }
      });

  Future<void> _share() => _run(() async {
        final f = await makeBackup(); // يُحذف عند الفتح التالي: التطبيق المستلم قد يقرأه بعد إغلاق المشاركة
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], fileNameOverrides: [f.uri.pathSegments.last]));
      });

  Future<void> _restoreFile() => _run(() async {
        final picked = await FilePicker.pickFiles(dialogTitle: 'اختر ملف النسخة (.zip)');
        if (picked.isEmpty) return;
        final p = picked.first;
        final path = p.path ?? '';
        final local = path.isNotEmpty && await File(path).exists();
        final f = local ? File(path) : await writeSendFile('restore.zip', await p.readAsBytes());
        try {
          _restored(await restoreBackup(f));
        } finally {
          await dropSendFile(f);
        }
      });

  void _restored(RestoreResult r) => _msg(restoredText(r));

  Future<void> _signIn() => _run(() async {
        final mail = await GoogleAccount.instance.signIn();
        _msg('تم تسجيل الدخول: $mail ✅');
      });

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تسجيل خروج'),
        content: const Text('النسخ الموجودة في Google Drive تبقى. يتوقف النسخ التلقائي إلى أن تسجّل الدخول.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('خروج')),
        ],
      ),
    );
    if (ok == true) await _run(() => GoogleAccount.instance.signOut());
  }

  Future<void> _upload() => _run(() async {
        final f = await uploadBackup(GoogleAccount.instance.drive());
        _msg('رُفعت إلى Google Drive ✅ ${f.size != null ? '(${formatSize(f.size!)})' : ''}');
      });

  Future<void> _restoreDrive() async {
    List<DriveFile>? files;
    DriveClient? drive;
    await _run(() async {
      drive = GoogleAccount.instance.drive();
      final folder = await drive!.ensureFolder(GoogleConfig.backupFolderName);
      final all = await drive!.list(folder);
      // النسخ القديمة (قبل تغيير الاسم) تنعرض هم
      final old = await drive!.findFolder(GoogleConfig.oldBackupFolderName);
      if (old != null) all.addAll(await drive!.list(old));
      all.sort((a, b) => (b.modified ?? DateTime(2000)).compareTo(a.modified ?? DateTime(2000)));
      files = all;
    });
    if (!mounted || files == null) return;
    if (files!.isEmpty) return _msg('لا توجد نسخ في Google Drive بعد');
    final pick = await showModalBottomSheet<DriveFile>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('اختر النسخة التي تريد استعادتها', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          for (final f in files!)
            ListTile(
              leading: const Icon(Icons.cloud_done_rounded),
              title: Text(switch (backupLabel(f.name).when) {
                final w? => ltr(w),
                _ => f.name.replaceAll('.zip', ''),
              }),
              subtitle: Text([
                'نسخة ${backupLabel(f.name).kind}',
                if (f.size != null) formatSize(f.size!),
                if (backupLabel(f.name).who.isNotEmpty) backupLabel(f.name).who,
              ].join(' • ')),
              onTap: () => Navigator.pop(c, f),
            ),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    await _run(() async {
      final f = await sendFileFor('restore.zip');
      try {
        await drive!.downloadTo(pick.id, f);
        _restored(await restoreBackup(f));
      } finally {
        await dropSendFile(f);
      }
    });
  }

  Future<void> _toggleAuto(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoDriveKey, v);
    if (!mounted) return;
    setState(() => _auto = v);
    if (v) {
      await _run(() async {
        if (await autoBackupIfDue()) _msg('رُفعت أول نسخة تلقائية ✅');
      });
    }
  }

  String _fmt(DateTime d) {
    String two(int x) => x.toString().padLeft(2, '0');
    return '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final mobile = Platform.isAndroid;
    final signed = _email != null;
    Widget tile(IconData i, String t, String s, VoidCallback? f) => ToolCard(icon: i, title: t, subtitle: s, onTap: _busy ? null : f);
    Widget head(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ الاحتياطي')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('تحتوي النسخة على كل ملفاتك في نيكسا + قوالب المستمسكات + الإعدادات (بدون الرمز السري).',
                style: TextStyle(height: 1.6)),
          ),
          // ── Google Drive ──
          if (GoogleAccount.supported) ...[
            head('Google Drive'),
            TileGrid(minWidth: 360, children: [
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: CircleAvatar(child: Icon(signed ? Icons.verified_user_rounded : Icons.account_circle_rounded)),
                title: signed ? Align(alignment: AlignmentDirectional.centerStart, child: EmailText(_email!)) : const Text('تسجيل الدخول بحساب Google'),
                subtitle: Text(signed
                    ? 'لا يرى نيكسا إلا ملفاته في Google Drive (مجلد "${GoogleConfig.backupFolderName}")'
                    : 'لرفع النسخ مباشرة إلى Google Drive واستعادتها من أي جهاز'),
                trailing: signed
                    ? TextButton(
                        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(48, 44)),
                        onPressed: _busy ? null : _signOut,
                        child: const Text('خروج'),
                      )
                    : FilledButton(onPressed: _busy ? null : _signIn, child: const Text('دخول')),
              ),
            ),
            if (signed) ...[
              tile(Icons.cloud_upload_rounded, 'رفع نسخة إلى Google Drive الآن',
                  _last == null ? 'لم تُرفع أي نسخة بعد' : 'آخر رفع: ${_fmt(_last!)}', _upload),
              tile(Icons.cloud_download_rounded, 'استعادة من Google Drive', 'تختار من النسخ المرفوعة. الموجود لا يُحذف',
                  _restoreDrive),
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  secondary: const Icon(Icons.autorenew_rounded, size: 30),
                  title: const Text('نسخ تلقائي يومي إلى Google Drive'),
                  subtitle: const Text('مرة في اليوم عند فتح نيكسا، ويحتفظ بآخر 10 نسخ تلقائية'),
                  value: _auto,
                  onChanged: _busy ? null : _toggleAuto,
                ),
              ),
            ],
            ]),
          ],
          // ── الجهاز و MEGA ──
          head('حفظ نسخة'),
          TileGrid(minWidth: 300, children: [
          tile(mobile ? Icons.phone_android_rounded : Icons.laptop_windows_rounded,
              mobile ? 'حفظ على الهاتف' : 'حفظ على اللابتوب', 'تختار المجلد', _saveLocal),
          tile(Icons.cloud_rounded, 'MEGA',
              mobile
                  ? 'تُفتح المشاركة، فاختر تطبيق MEGA وارفعها'
                  : 'احفظها في مجلد MEGA على اللابتوب فتُرفع تلقائياً',
              mobile ? _share : _saveLocal),
          tile(Icons.share_rounded, 'مشاركة إلى أي تطبيق', 'واتساب، تيليغرام، بريد إلكتروني...', _share),
          ]),
          head('استعادة'),
          TileGrid(minWidth: 300, children: [
          tile(Icons.settings_backup_restore_rounded, 'استعادة من ملف نسخة',
              'من الهاتف أو اللابتوب أو مجلد MEGA. الملفات الموجودة لا تُحذف', _restoreFile),
          ]),
        ],
      ),
    );
  }
}
