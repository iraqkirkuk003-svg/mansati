import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../file_store.dart';
import 'drive_client.dart';
import 'google_account.dart';
import 'google_config.dart';
import '../safe_zip.dart';

/// إعدادات تنحفظ بالنسخة (بدون الرمز السري والبصمة ومفاتيح Google).
const backupSettingsKeys = ['theme_mode', 'theme_warm', 'id_templates_v1', 'persons_v1'];

const kAutoDrive = 'auto_drive_backup';
const kLastDrive = 'last_drive_backup';

/// حساب نيكسا الشغّال (ينضبط من AppState.applyAccount): كل حساب نسخه بإسمه، والنسخ التلقائي إله.
String? backupOwnerUid;
String backupOwnerLabel = '';

/// مفاتيح النسخ التلقائي لكل حساب لحاله.
String get autoDriveKey => backupOwnerUid == null ? kAutoDrive : '${kAutoDrive}_$backupOwnerUid';
String get lastDriveKey => backupOwnerUid == null ? kLastDrive : '${kLastDrive}_$backupOwnerUid';

/// نسخة حساب ثاني: ما تنسترجع بهذا الحساب حتى ما تختلط الملفات.
class ForeignBackupError implements Exception {
  const ForeignBackupError();
  @override
  String toString() => 'هذه النسخة لحساب آخر في نيكسا. سجّل الدخول بالحساب نفسه الذي أنشأها لتسترجعها.';
}
// الأرشيف إله نسخته الخاصة (مجلد «نيكسا - الأرشيف» بالدرايف) لأنه ممكن يكون كبير؛
// تنرفع تلقائياً مع النسخ اليومي من شاشة الأرشيف، ويدويّاً من زر المزامنة.
const autoPrefix = 'نيكسا - نسخة تلقائية';
const keepAuto = 10;

String backupName({bool auto = false, DateTime? at}) {
  final d = at ?? DateTime.now();
  String two(int x) => x.toString().padLeft(2, '0');
  final p = auto ? autoPrefix : 'نيكسا - نسخة احتياطية';
  final who = backupOwnerLabel.replaceAll(RegExp(r'[\\/:*?"<>|@]+'), ' ').trim();
  return '$p ${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}${two(d.minute)}${who.isEmpty ? '' : ' - $who'}.zip';
}

Future<Uint8List> makeBackupZip() async {
  final store = await FileStore.instance();
  final prefs = await SharedPreferences.getInstance();
  return store.exportZip({for (final k in backupSettingsKeys) k: prefs.get(k), if (backupOwnerUid != null) 'owner_uid': backupOwnerUid});
}

/// يسترجع نسخة بدون ما يمسح الموجود. يرجع عدد الملفات المضافة.
Future<int> restoreBackupZip(Uint8List bytes) async {
  final store = await FileStore.instance();
  final owner = backupOwner(bytes);
  if (owner != null && backupOwnerUid != null && owner != backupOwnerUid) throw const ForeignBackupError();
  final (added, settings) = await store.importZip(bytes);
  final prefs = await SharedPreferences.getInstance();
  for (final k in ['id_templates_v1', 'persons_v1']) {
    final v = settings[k];
    if (v is String && prefs.getString(k) == null) await prefs.setString(k, v);
  }
  return added;
}

/// صاحب النسخة (uid) من settings.json، أو null لنسخة قديمة/بدون حساب.
String? backupOwner(Uint8List bytes) {
  try {
    final f = openZip(bytes).find('settings.json');
    if (f == null) return null;
    final m = jsonDecode(utf8.decode(f.readBytes()!));
    final o = m is Map ? m['owner_uid'] : null;
    return o is String && o.isNotEmpty ? o : null;
  } catch (_) {
    return null;
  }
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
  await prefs.setString(lastDriveKey, DateTime.now().toIso8601String());
  return f;
}

/// نسخة تلقائية يومية للدرايف (تشتغل بهدوء وقت فتح البرنامج، وأي خطأ ينتجاهل).
Future<bool> autoBackupIfDue() async {
  try {
    if (!GoogleAccount.supported) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(autoDriveKey) != true) return false;
    if (await GoogleAccount.instance.email() == null) return false;
    final last = DateTime.tryParse(prefs.getString(lastDriveKey) ?? '');
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) return false;
    await uploadBackup(GoogleAccount.instance.drive(interactive: false), auto: true);
    return true;
  } catch (_) {
    return false;
  }
}
