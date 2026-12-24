import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../file_store.dart';
import 'drive_client.dart';
import 'google_account.dart';
import 'google_config.dart';

/// إعدادات تنحفظ بالنسخة (بدون الرمز السري والبصمة ومفاتيح Google).
const backupSettingsKeys = ['theme_mode', 'theme_warm', 'id_templates_v1', 'persons_v1'];

const kAutoDrive = 'auto_drive_backup';
const kLastDrive = 'last_drive_backup';
// الأرشيف إله نسخته الخاصة (مجلد «نيكسا - الأرشيف» بالدرايف) لأنه ممكن يكون كبير؛
// تنرفع تلقائياً مع النسخ اليومي من شاشة الأرشيف، ويدويّاً من زر المزامنة.
const autoPrefix = 'نيكسا - نسخة تلقائية';
const keepAuto = 10;

String backupName({bool auto = false, DateTime? at}) {
  final d = at ?? DateTime.now();
  String two(int x) => x.toString().padLeft(2, '0');
  final p = auto ? autoPrefix : 'نيكسا - نسخة احتياطية';
  return '$p ${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}${two(d.minute)}.zip';
}

Future<Uint8List> makeBackupZip() async {
  final store = await FileStore.instance();
  final prefs = await SharedPreferences.getInstance();
  return store.exportZip({for (final k in backupSettingsKeys) k: prefs.get(k)});
}

/// يسترجع نسخة بدون ما يمسح الموجود. يرجع عدد الملفات المضافة.
Future<int> restoreBackupZip(Uint8List bytes) async {
  final store = await FileStore.instance();
  final (added, settings) = await store.importZip(bytes);
  final prefs = await SharedPreferences.getInstance();
  for (final k in ['id_templates_v1', 'persons_v1']) {
    final v = settings[k];
    if (v is String && prefs.getString(k) == null) await prefs.setString(k, v);
  }
  return added;
}

/// رفع نسخة للدرايف + حذف النسخ التلقائية القديمة (يبقي آخر 10).
Future<DriveFile> uploadBackup(DriveClient drive, {bool auto = false}) async {
  final folder = await drive.ensureFolder(GoogleConfig.backupFolderName);
  final f = await drive.upload(folder, backupName(auto: auto), await makeBackupZip());
  if (auto) {
    final olds = (await drive.list(folder)).where((x) => x.name.startsWith(autoPrefix)).toList();
    for (final o in olds.skip(keepAuto)) {
      try {
        await drive.delete(o.id);
      } catch (_) {}
    }
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(kLastDrive, DateTime.now().toIso8601String());
  return f;
}

/// نسخة تلقائية يومية للدرايف (تشتغل بهدوء وقت فتح البرنامج، وأي خطأ ينتجاهل).
Future<bool> autoBackupIfDue() async {
  try {
    if (!GoogleAccount.supported) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(kAutoDrive) != true) return false;
    if (await GoogleAccount.instance.email() == null) return false;
    final last = DateTime.tryParse(prefs.getString(kLastDrive) ?? '');
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) return false;
    await uploadBackup(GoogleAccount.instance.drive(interactive: false), auto: true);
    return true;
  } catch (_) {
    return false;
  }
}
