import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_sync.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/temp_files.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';
import '../../core/long_dir.dart';

/// مزامنة الأرشيف بين الأجهزة عبر Google Drive (نفس الحساب بالجهازين):
/// كل جهاز يرفع حزمته («sync-<الأرشيف>-<الجهاز>.zip») بمجلد «نيكسا - مزامنة»، ويدمج حزم الأجهزة الثانية
/// الي تغيّرت (الدمج يضيف الناقص، والأحدث يغلب بالتعديل والاعتماد والحذف، وما يكرر شي).
/// تلقائي (عند الفتح، كل ١٠ دقايق، وعند الخروج من البرنامج) إذا مشغّل، أو يدوي بزر «زامن هسه».

const syncDriveFolder = 'نيكسا - مزامنة';
const _autoKey = 'archive_auto_sync';
const _deviceKey = 'nexa_device_id';
const _upSigKey = 'archive_sync_up_sig';
const _lastKey = 'archive_sync_last';

class SyncResult {
  int merged = 0, uploaded = 0;
  final notes = <String>[];
  String? error;
  @override
  String toString() => error != null
      ? 'تعذّرت المزامنة: $error'
      : [
          if (merged > 0) 'دُمج من ${counted(merged, 'جهاز', gen: true)}' else 'لا جديد من الأجهزة الأخرى',
          if (uploaded > 0) 'رُفع أرشيف هذا الجهاز',
          ...notes,
        ].join(' • ');
}

class ArchiveAutoSync {
  ArchiveAutoSync._();
  static final instance = ArchiveAutoSync._();

  Timer? _timer;
  Future<SyncResult>? _running;

  static Future<bool> enabled() async => (await SharedPreferences.getInstance()).getBool(_autoKey) ?? false;
  static Future<void> setEnabled(bool v) async => (await SharedPreferences.getInstance()).setBool(_autoKey, v);

  /// آخر مزامنة ناجحة (للعرض).
  static Future<DateTime?> last() async => DateTime.tryParse((await SharedPreferences.getInstance()).getString(_lastKey) ?? '');

  static Future<String> deviceId() async {
    final p = await SharedPreferences.getInstance();
    var id = p.getString(_deviceKey);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(10, (_) => 'abcdefghijklmnopqrstuvwxyz0123456789'[r.nextInt(36)]).join();
      await p.setString(_deviceKey, id);
    }
    return id;
  }

  /// يبدي التلقائي (إذا مشغّل): مزامنة هسه وكل ١٠ دقايق.
  Future<void> start() async {
    _timer?.cancel();
    if (!await enabled()) return;
    unawaited(syncNow(quiet: true));
    _timer = Timer.periodic(const Duration(minutes: 10), (_) => unawaited(syncNow(quiet: true)));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// الخروج من البرنامج: يرفع آخر الشغل (إذا التلقائي مشغّل)، بس إذا آخر مزامنة قبل أكثر من ٣ دقايق
  /// (الطلعة والرجعة السريعة ما ترفع الأرشيف كل مرة).
  Future<void> onPause() async {
    if (!await enabled()) return;
    final l = await last();
    if (l != null && DateTime.now().difference(l) < const Duration(minutes: 3)) return;
    await syncNow(quiet: true);
  }

  /// أكبر حجم للأرشيف ينرفع تلقائياً كل مرة (حتى لا تُستهلك باقة الإنترنت): الأكبر يتزامن بالنقل اليدوي (هارد، فلاش، واي فاي).
  static const maxAutoBytes = 700 * 1024 * 1024;

  static Future<int> _archiveBytes(Directory root) async {
    var n = 0;
    await for (final e in root.entries(recursive: true)) {
      if (e is File) n += await e.length();
    }
    return n;
  }

  /// مزامنة هسه. [quiet]: بدون طلب تسجيل دخول (للتلقائي). مزامنة وحدة بالوقت.
  Future<SyncResult> syncNow({bool quiet = false}) {
    final r = _running;
    if (r != null) return r;
    final f = _sync(quiet).whenComplete(() => _running = null);
    _running = f;
    return f;
  }

  Future<SyncResult> _sync(bool quiet) async {
    final res = SyncResult();
    final c = ArchiveCtx.current;
    if (c == null) return res..error = 'الأرشيف غير مفتوح';
    if (!GoogleAccount.supported) return res..error = 'هذا الجهاز لا يدعم Google Drive';
    try {
      if (await GoogleAccount.instance.email() == null) return res..error = 'سجّل الدخول بحساب Google (الحساب نفسه في الجهازين) من «النسخ الاحتياطي»';
      final drive = GoogleAccount.instance.drive(interactive: !quiet);
      final folder = await drive.ensureFolder(syncDriveFolder);
      final me = await deviceId();
      final prefix = 'sync-${c.archiveId}-';
      final files = (await drive.list(folder)).where((f) => f.name.startsWith(prefix) && f.name.endsWith('.zip')).toList();
      final p = await SharedPreferences.getInstance();
      // ١) حزم الأجهزة الثانية الي تغيّرت من آخر دمج
      final others = <String, DriveFile>{};
      for (final f in files) {
        final dev = f.name.substring(prefix.length, f.name.length - 4);
        if (dev == me) continue;
        final old = others[dev];
        if (old == null || (f.modified ?? DateTime(0)).isAfter(old.modified ?? DateTime(0))) others[dev] = f;
      }
      for (final e in others.entries) {
        final key = 'archive_sync_seen_${c.archiveId}_${e.key}';
        final sig = '${e.value.id}|${e.value.modified?.toIso8601String()}';
        if (p.getString(key) == sig) continue;
        if (c != ArchiveCtx.current) break;
        final zip = await sendFileFor('sync.zip');
        final MergeReport r;
        try {
        await drive.downloadTo(e.value.id, zip);
        if (c != ArchiveCtx.current) break;
        // الدمج والحفظ بقفل الأرشيف: ما يتداخل ويّه إضافة أو اعتماد أو نقل شغّال هسه
        r = await c.store.exclusive(() async {
          final r = await mergeArchivePackage(c.store, zip);
          // ماكو جديد: ما ينحفظ شي (حتى الجهازين ما يبقون يرفعون لبعض بلا داعي)
          if (r.years + r.sections + r.folders + r.docs + r.updated + r.units + r.files > 0 || r.changedFolders.isNotEmpty) {
            await c.commit(registers: r.changedFolders);
          }
          return r;
        });
        } finally {
          await dropSendFile(zip);
        }
        await p.setString(key, sig);
        if (r.years + r.sections + r.folders + r.docs + r.updated + r.units + r.files == 0 && r.changedFolders.isEmpty) continue;
        res.merged++;
        res.notes.add('$r');
      }
      // ٢) رفع أرشيف هذا الجهاز إذا تغيّر (أو اندمج شي)
      final j = File('${c.store.root.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json');
      Future<String> sigNow() async => await j.exists() ? '${await j.length()}|${(await j.lastModified()).toIso8601String()}' : '';
      final mineOld = files.where((f) => f.name == '$prefix$me.zip').toList();
      final changed = await sigNow() != p.getString('${_upSigKey}_${c.archiveId}') || mineOld.isEmpty || res.merged > 0;
      if (changed && await _archiveBytes(c.store.root) > maxAutoBytes) {
        res.notes.add('الأرشيف أكبر من ${maxAutoBytes ~/ (1024 * 1024)} ميغابايت: انقله بطريقة أخرى (قرص خارجي، ذاكرة فلاش، واي فاي) حتى لا يُثقل الجهاز');
      } else if (changed) {
        // التصدير بالقفل: صورة كاملة للأرشيف (مو نص ملف ينكتب هسه)
        final (pack, sig) = await c.store.exclusive(() async {
          final b = await exportArchiveFile(c.store);
          return (b, await sigNow()); // بعد الحفظ الي يسويه التصدير
        });
        final DriveFile up;
        try {
          up = await drive.uploadFile(folder, '$prefix$me.zip', pack);
        } finally {
          await dropSendFile(pack);
        }
        for (final o in mineOld) {
          if (o.id == up.id) continue;
          try {
            await drive.delete(o.id);
          } catch (_) {}
        }
        await p.setString('${_upSigKey}_${c.archiveId}', sig);
        res.uploaded++;
      }
      await p.setString(_lastKey, DateTime.now().toIso8601String());
    } catch (e) {
      res.error = friendlyError(e);
    }
    return res;
  }
}
