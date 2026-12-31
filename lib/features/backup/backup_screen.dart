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
import '../../core/temp_files.dart';
import '../common/pick.dart';
import '../common/selection.dart' show savePackage;
import 'backup_actions.dart';
import 'copies_screen.dart';
import '../../core/errors.dart';
import '../../core/ar_text.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, this.drive});

  /// للاختبار: Google Drive وهمي بلا تسجيل دخول.
  final DriveClient? drive;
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
    final mail = widget.drive != null ? 'test@example.com' : GoogleAccount.supported ? await GoogleAccount.instance.email() : null;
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

  /// نسخة من المختار تُحفظ في الجهاز أو تُشارك. الأرشيف المختار يخرج ملفاً ثانياً.
  Future<void> _local({required bool share}) => _run(() async {
        final got = await chooseLocal(context, title: share ? 'ماذا تشارك؟' : 'ماذا تحفظ؟', action: share ? 'مشاركة المحدد' : 'حفظ المحدد', icon: share ? Icons.share_rounded : Icons.save_alt_rounded);
        if (got == null || !mounted) return;
        final (src, keys) = got;
        final packs = await runWithProgress(context, 'جارٍ تجهيز النسخة…', () => localPackages(src, keys));
        if (packs == null) return;
        var saved = 0, bytes = 0;
        try {
          if (share) {
            // تُحذف عند الفتح التالي: التطبيق المستلم قد يقرأها بعد إغلاق المشاركة
            await SharePlus.instance.share(ShareParams(files: [for (final f in packs) XFile(f.path)], fileNameOverrides: [for (final f in packs) f.uri.pathSegments.last]));
            return;
          }
          for (final f in packs) {
            if (!mounted) return;
            final size = await f.length();
            if (!mounted || !await savePackage(context, f, title: 'أين تحفظ النسخة؟')) break;
            saved++;
            bytes += size;
          }
        } finally {
          if (!share) {
            for (final f in packs) {
              await dropSendFile(f);
            }
          }
        }
        if (saved < packs.length) return _msg(saved == 0 ? 'أُلغي الحفظ' : 'حُفظت نسخة الملفات فقط، وأُلغي حفظ الأرشيف');
        await logBackup('حفظ نسخة في الجهاز', src.tree(), keys);
        if (mounted) await showReport(context, 'تفاصيل ما حُفظ', 'حُفظت النسخة ✅ (${formatSize(bytes)})', onlyPicked(src.tree(), keys));
      });

  Future<void> _saveLocal() => _local(share: false);
  Future<void> _share() => _local(share: true);

  Future<void> _restoreFile() => _run(() async {
        final picked = await FilePicker.pickFiles(dialogTitle: 'اختر ملف النسخة (.zip)');
        if (picked.isEmpty) return;
        final f = await pickedToFile(picked.first);
        try {
          if (mounted) await restoreFlow(context, f);
        } finally {
          await dropSendFile(f);
        }
      });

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

  DriveClient get _drive => widget.drive ?? GoogleAccount.instance.drive();

  Future<void> _upload() => _run(() => uploadFlow(context, _drive));

  Future<void> _copies() async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DriveCopiesScreen(drive: _drive)));
    await _load();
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
            child: Text('تختار ما يدخل النسخة: ملفاتك، وملفات الأشخاص، وقوالب المستمسكات، والإعدادات (بدون الرمز السري)، والأرشيف.',
                style: TextStyle(height: 1.6)),
          ),
          // ── Google Drive ──
          if (GoogleAccount.supported || widget.drive != null) ...[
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
              tile(Icons.cloud_upload_rounded, 'رفع نسخة إلى Google Drive',
                  'تختار ما تريد رفعه. ${_last == null ? 'لم تُرفع أي نسخة بعد' : 'آخر رفع: ${ltr(_fmt(_last!))}'}', _upload),
              tile(Icons.cloud_sync_rounded, 'النسخ المرفوعة', 'عرض ما فيها، واستعادة الكل أو جزء، وتعديل، وتسمية، وتنزيل، وحذف', _copies),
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
              mobile ? 'حفظ على الهاتف' : 'حفظ على اللابتوب', 'تختار المحتوى والمجلد', _saveLocal),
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
              'من الهاتف أو اللابتوب أو مجلد MEGA. ترى ما فيها وتختار، والموجود لا يُحذف', _restoreFile),
          ]),
        ],
      ),
    );
  }
}
