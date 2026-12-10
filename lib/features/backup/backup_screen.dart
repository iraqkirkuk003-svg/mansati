import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';

/// إعدادات تنحفظ بالنسخة (بدون الرمز السري والبصمة).
const _settingsKeys = ['theme_mode', 'id_templates_v1', 'persons_v1'];

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;

  String get _fileName {
    final d = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    return 'منصتي - نسخة احتياطية ${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}${two(d.minute)}.zip';
  }

  Future<File> _make() async {
    final store = await FileStore.instance();
    final prefs = await SharedPreferences.getInstance();
    final settings = {for (final k in _settingsKeys) k: prefs.get(k)};
    final zip = await store.exportZip(settings);
    final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}$_fileName');
    await tmp.writeAsBytes(zip, flush: true);
    return tmp;
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('صار خطأ: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveLocal() => _run(() async {
        final f = await _make();
        final uri = await FilePicker.saveFile(
          fileName: _fileName,
          bytes: await f.readAsBytes(),
          dialogTitle: 'وين تحفظ النسخة؟',
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(uri == null ? 'انلغى الحفظ' : 'انحفظت النسخة ✅ (${formatSize(await f.length())})'),
          ));
        }
      });

  Future<void> _share() => _run(() async {
        final f = await _make();
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], fileNameOverrides: [_fileName]));
      });

  Future<void> _restore() => _run(() async {
        final picked = await FilePicker.pickFiles(dialogTitle: 'اختار ملف النسخة (.zip)');
        if (picked.isEmpty) return;
        final store = await FileStore.instance();
        final (added, settings) = await store.importZip(await picked.first.readAsBytes());
        final prefs = await SharedPreferences.getInstance();
        for (final k in ['id_templates_v1', 'persons_v1']) {
          final v = settings[k];
          if (v is String && (prefs.getString(k) == null)) await prefs.setString(k, v);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('انسترجع ✅ انضاف $added ملف')));
        }
      });

  @override
  Widget build(BuildContext context) {
    final mobile = Platform.isAndroid;
    Widget tile(IconData i, String t, String s, VoidCallback f) => Card(
          child: ListTile(leading: Icon(i, size: 30), title: Text(t), subtitle: Text(s), onTap: _busy ? null : f),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ الاحتياطي')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_busy) const LinearProgressIndicator(),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('النسخة فيها كل ملفاتك بمنصتي + قوالب المستمسكات + الإعدادات (بدون الرمز السري).',
                style: TextStyle(height: 1.6)),
          ),
          tile(mobile ? Icons.phone_android_rounded : Icons.laptop_windows_rounded,
              mobile ? 'حفظ على الهاتف' : 'حفظ على اللابتوب', 'تختار المجلد', _saveLocal),
          tile(Icons.cloud_upload_rounded, 'MEGA أو Google Drive',
              mobile
                  ? 'يفتح المشاركة، واختار تطبيق MEGA أو Drive وارفعها'
                  : 'احفظها بمجلد MEGA أو Google Drive باللابتوب فتترفع تلقائياً',
              mobile ? _share : _saveLocal),
          tile(Icons.share_rounded, 'مشاركة لأي تطبيق', 'واتساب، تلغرام، إيميل...', _share),
          const Divider(height: 32),
          tile(Icons.settings_backup_restore_rounded, 'استرجاع من نسخة',
              'من الهاتف أو اللابتوب أو مجلد MEGA/Drive. الملفات الموجودة ما تنمسح', _restore),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('الرفع المباشر لـGoogle Drive (بتسجيل دخول Google) راح يتفعل بالتحديث الجاي.',
                style: TextStyle(height: 1.6)),
          ),
        ],
      ),
    );
  }
}
