import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../ar_text.dart';
import '../file_store.dart';
import 'backup_content.dart';
import 'drive_client.dart';
import 'google_account.dart';
import 'google_config.dart';
import '../temp_files.dart';
import '../zip_stream.dart';

/// إعدادات تنحفظ بالنسخة (بدون الرمز السري والبصمة ومفاتيح Google).
const backupSettingsKeys = [
  'theme_mode', 'theme_warm', 'theme_gold', 'theme_glass', 'theme_glass_level', 'theme_glass_blur', 'theme_glass_shine', 'theme_glass_color', 'arabic_digits', //
  'id_templates_v1', 'persons_v1',
];

const kAutoDrive = 'auto_drive_backup';
const kLastDrive = 'last_drive_backup';

/// حساب نيكسا الشغّال (ينضبط من AppState.applyAccount): كل حساب نسخه بإسمه، والنسخ التلقائي إله.
String? backupOwnerUid;
String backupOwnerLabel = '';

/// مفاتيح النسخ التلقائي لكل حساب لحاله.
String get autoDriveKey => backupOwnerUid == null ? kAutoDrive : '${kAutoDrive}_$backupOwnerUid';
String get lastDriveKey => backupOwnerUid == null ? kLastDrive : '${kLastDrive}_$backupOwnerUid';

/// آخر نسخة كاملة (النسخ التلقائي يعتمد عليها).
String get lastFullKey => '${lastDriveKey}_full';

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

final _stamp = RegExp(r'^(.*?)\s*(\d{4})-(\d{2})-(\d{2}) (\d{2})(\d{2})(?: - (.*))?$');
/// جزء من الأرشيف: اسم مختلف حتى لا يُحسب نسخة كاملة عند النقل إلى جهاز جديد أو تنظيف القديم.
const archivePartPrefix = 'نيكسا - جزء من الأرشيف';
const _ownNames = {'نيكسا - نسخة احتياطية', autoPrefix, 'نيكسا - أرشيف', archivePartPrefix, 'منصتي - نسخة احتياطية', 'منصتي - نسخة تلقائية'};

/// ما يُعرض للمستخدم من اسم النسخة: وقتها، ونوعها، وصاحبها، والاسم الذي سمّاها به (الاسم الأصلي أرقامه تتداخل مع العربي).
({String? when, String kind, String who, String label}) copyLabel(String name, {bool archive = false}) {
  final bare = name.replaceFirst(RegExp(r'\.zip$'), ''), m = _stamp.firstMatch(bare);
  final head = (m?[1] ?? bare).trim(), auto = head.contains('نسخة تلقائية');
  return (
    when: m == null ? null : '${m[2]}/${m[3]}/${m[4]} - ${m[5]}:${m[6]}',
    kind: archive ? (head == archivePartPrefix ? 'جزء من الأرشيف' : 'أرشيف') : (auto ? 'ملفات، تلقائية' : 'ملفات'),
    who: m?[7]?.trim() ?? '',
    label: _ownNames.contains(head) ? '' : head,
  );
}

/// اسم جديد للنسخة يحفظ وقتها وصاحبها. النسخة المسمّاة لا يحذفها التنظيف التلقائي. [label] فارغ = الاسم الأصلي.
String renamedCopy(String name, String label, {bool archive = false, bool part = false}) {
  final m = _stamp.firstMatch(name.replaceFirst(RegExp(r'\.zip$'), ''));
  var clean = label.replaceAll(RegExp(r'[\\/:*?"<>|\n\r]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // اسم يبدأ مثل أسماء نيكسا يدخل في تنظيف القديم: يُحذف منه ذلك الجزء
  if (_ownNames.any(clean.startsWith)) clean = clean.replaceFirst(RegExp(r'^\S+ - '), '');
  if (clean.length > 80) clean = clean.substring(0, 80).trim();
  final head = clean.isEmpty ? (part ? archivePartPrefix : archive ? 'نيكسا - أرشيف' : 'نيكسا - نسخة احتياطية') : clean;
  if (m == null) return '$head.zip';
  return '$head ${m[2]}-${m[3]}-${m[4]} ${m[5]}${m[6]}${m[7] == null ? '' : ' - ${m[7]}'}.zip';
}

/// رسالة ما بعد الاستعادة: ماذا أُضيف، وماذا كان موجوداً.
String restoredText(RestoreResult r) {
  final bad = r.damaged > 0 ? '، و${counted(r.damaged, 'ملف', adj: 'تالف')} داخل النسخة لم يُضف' : '';
  if (r.added > 0) return 'تمت الاستعادة ✅ أُضيف ${counted(r.added, 'ملف')}${r.kept > 0 ? '، والباقي (${r.kept}) موجود من قبل' : ''}$bad';
  if (r.kept > 0) return 'ملفات هذه النسخة (${r.kept}) موجودة كلها في نيكسا، فلم يُضف شيء$bad';
  return bad.isEmpty ? 'لا توجد ملفات في هذه النسخة' : 'لم يُضف شيء$bad';
}

/// يكتب نسخة احتياطية كاملة إلى ملف مؤقت باسمها ([dropSendFile] يحذفه بعد الانتهاء).
/// [pick]: ما اختاره المستخدم (null = الكل).
Future<File> makeBackup({bool auto = false, BackupPick? pick}) async {
  final store = await FileStore.instance();
  final prefs = await SharedPreferences.getInstance();
  final f = await sendFileFor(backupName(auto: auto));
  final settings = {for (final k in backupSettingsKeys) k: prefs.get(k)};
  await store.exportTo(f, {...pick == null ? settings : pick.settingsOf(settings), if (backupOwnerUid != null) 'owner_uid': backupOwnerUid}, only: pick?.files);
  return f;
}

/// يسترجع نسخة بدون ما يمسح الموجود.
/// [pick]: ما اختاره المستخدم من النسخة (null = الكل).
Future<RestoreResult> restoreBackup(File zip, {BackupPick? pick}) async {
  final store = await FileStore.instance();
  final owner = backupOwner(zip);
  if (owner != null && backupOwnerUid != null && owner != backupOwnerUid) throw const ForeignBackupError();
  final r = await store.importFrom(zip, only: pick?.files, again: pick?.again ?? const {});
  await restoreBackupSettings(pick == null ? r.settings : pick.settingsOf(r.settings));
  return r;
}

/// القوالب والأشخاص تُدمج (الموجود على الجهاز يبقى كما هو، والناقص يُضاف)، وباقي الإعدادات تُؤخذ إذا لم تُضبط هنا.
Future<void> restoreBackupSettings(Map<String, dynamic> settings) async {
  final prefs = await SharedPreferences.getInstance();
  for (final k in backupSettingsKeys) {
    final v = settings[k];
    if (v == null) continue;
    if (k == 'id_templates_v1' || k == 'persons_v1') {
      if (v is! String) continue;
      final now = prefs.getString(k);
      final merged = mergeById(now, v);
      if (merged != null && merged != now) await prefs.setString(k, merged);
    } else if (prefs.get(k) == null) {
      if (v is bool) await prefs.setBool(k, v);
      if (v is int) await prefs.setInt(k, v);
      if (v is double) await prefs.setDouble(k, v);
    }
  }
}

/// دمج قائمتين (JSON) بالمعرّف: عناصر [now] تبقى، والناقص من [other] يُضاف. تالفة = null.
String? mergeById(String? now, String other) {
  List<Map<String, dynamic>>? read(String? s) {
    if (s == null) return [];
    try {
      return [for (final x in jsonDecode(s) as List) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return null;
    }
  }

  final a = read(now) ?? [], b = read(other);
  if (b == null) return null;
  final ids = {for (final x in a) '${x['id']}'};
  final add = [for (final x in b) if (x['id'] != null && ids.add('${x['id']}')) x];
  return add.isEmpty ? now : jsonEncode([...a, ...add]);
}

/// صاحب النسخة (uid) من settings.json، أو null لنسخة قديمة/بدون حساب.
String? backupOwner(File zip) {
  try {
    final z = ZipFileReader.open(zip);
    try {
      final b = z.read('settings.json');
      final m = b == null ? null : jsonDecode(utf8.decode(b));
      final o = m is Map ? m['owner_uid'] : null;
      return o is String && o.isNotEmpty ? o : null;
    } finally {
      z.close();
    }
  } catch (_) {
    return null;
  }
}

/// رفع نسخة للدرايف + حذف النسخ التلقائية القديمة (يبقي آخر 10).
Future<DriveFile> uploadBackup(DriveClient drive, {bool auto = false, BackupPick? pick, String? description, void Function(int sent, int total)? progress}) async {
  final folder = await drive.ensureFolder(GoogleConfig.backupFolderName), here = await localContent();
  final zip = await makeBackup(auto: auto, pick: pick);
  final DriveFile f;
  try {
    f = await drive.uploadFile(folder, zip.uri.pathSegments.last, zip, description: description ?? (pick == null ? here : here.pick(pick)).summary, progress: progress);
  } finally {
    await dropSendFile(zip);
  }
  if (auto) {
    // نسخ هذا الحساب التلقائية فقط (اسمه آخر اسم النسخة): حساب ثانٍ على نفس الدرايف نسخه تبقى
    final mine = f.name.replaceFirst(RegExp(r'^.*?\d{4}-\d{2}-\d{2} \d{4}'), '');
    final olds = (await drive.list(folder)).where((x) => x.name.startsWith(autoPrefix) && x.name.replaceFirst(RegExp(r'^.*?\d{4}-\d{2}-\d{2} \d{4}'), '') == mine).toList();
    for (final o in olds.skip(keepAuto)) {
      try {
        await drive.delete(o.id);
      } catch (_) {}
    }
  }
  final prefs = await SharedPreferences.getInstance();
  final was = prefs.getString(lastDriveKey);
  await prefs.setString(lastDriveKey, DateTime.now().toIso8601String());
  // نسخة ببعض الملفات لا تؤجّل النسخة التلقائية الكاملة
  final all = here.all;
  final full = pick == null || pick.files.containsAll(all.files) && pick.persons.containsAll(all.persons) && pick.templates.containsAll(all.templates);
  if (full) {
    await prefs.setString(lastFullKey, DateTime.now().toIso8601String());
  } else if (prefs.getString(lastFullKey) == null) {
    await prefs.setString(lastFullKey, was ?? DateTime(2000).toIso8601String());
  }
  return f;
}

/// نسخة تلقائية يومية للدرايف (تشتغل بهدوء وقت فتح البرنامج، وأي خطأ ينتجاهل).
Future<bool> autoBackupIfDue() async {
  try {
    if (!GoogleAccount.supported) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(autoDriveKey) != true) return false;
    if (await GoogleAccount.instance.email() == null) return false;
    final last = DateTime.tryParse(prefs.getString(lastFullKey) ?? prefs.getString(lastDriveKey) ?? '');
    if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) return false;
    await uploadBackup(GoogleAccount.instance.drive(interactive: false), auto: true);
    return true;
  } catch (_) {
    return false;
  }
}
