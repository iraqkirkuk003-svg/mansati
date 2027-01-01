import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_stamp.dart';
import '../../core/archive/other/other_forms.dart' show OtherStore;
import '../../core/archive/archive_sync.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/temp_files.dart';
import '../common/device_identity.dart';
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

  /// حزم الأجهزة على Drive: أجهزة هذا المشروع (ومنها هذا الجهاز)، ومشاريع من أجهزة أخرى بالحساب نفسه لم تُربط به.
  Future<List<SyncPeer>> peers(ArchiveCtx c) async {
    final drive = GoogleAccount.instance.drive(interactive: false), p = await SharedPreferences.getInstance();
    final folder = await drive.findFolder(syncDriveFolder);
    if (folder == null) return const [];
    final me = await deviceId(), id = syncIdOf(c.store), out = <String, SyncPeer>{};
    for (final f in await drive.list(folder)) {
      final m = RegExp(r'^sync-(.+)-([a-z0-9]+)\.zip$').firstMatch(f.name);
      if (m == null) continue;
      final dev = m[2]!, x = SyncPeer(f, m[1]!, dev, me: dev == me, linked: m[1] == id, merged: p.getString(_seenKey(m[1]!, dev)) == _sigOf(f));
      if (x.me && !x.linked) continue; // مشروع آخر من هذا الجهاز
      final old = out['${x.project}|$dev'];
      if (old == null || (f.modified ?? DateTime(0)).isAfter(old.file.modified ?? DateTime(0))) out['${x.project}|$dev'] = x;
    }
    return out.values.toList();
  }

  static String _seenKey(String project, String dev) => 'archive_sync_seen_${project}_$dev';
  static String _sigOf(DriveFile f) => '${f.id}|${f.modified?.toIso8601String()}';
  static Future<String> _dbSig(ArchiveCtx c) async {
    final j = File('${c.store.root.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json');
    // «نماذج أخرى» لها ملفها: تغييرها وحده يُرفع أيضاً
    final o = File('${c.store.root.path}${Platform.pathSeparator}${OtherStore.dataDir}${Platform.pathSeparator}forms.json');
    final other = await o.exists() ? '|${await o.length()}|${(await o.lastModified()).toIso8601String()}' : '';
    return await j.exists() ? '${await j.length()}|${(await j.lastModified()).toIso8601String()}$other' : '';
  }

  /// آخر عمل في هذا الجهاز رُفع؟
  static Future<bool> uploaded(ArchiveCtx c) async =>
      await _dbSig(c) == (await SharedPreferences.getInstance()).getString('${_upSigKey}_${syncIdOf(c.store)}');

  /// يربط مشروعاً من جهاز آخر بهذا المشروع ويدمجه: بعدها يتزامنان كأي جهازين.
  Future<SyncResult> link(ArchiveCtx c, SyncPeer x) async {
    final drive = GoogleAccount.instance.drive(), zip = await sendFileFor('sync.zip');
    try {
      await drive.downloadTo(x.file.id, zip);
      final r = await c.store.exclusive(() async {
        final r = await mergeArchivePackage(c.store, zip, sync: true);
        // الهوية هوية المشروع المرفوع: الجهاز الآخر يراه مباشرة بلا أي خطوة فيه
        c.store.extra['syncId'] = x.project;
        await c.commit(registers: r.changedFolders);
        return r;
      });
      await (await SharedPreferences.getInstance()).setString(_seenKey(x.project, x.device), _sigOf(x.file));
      final s = await syncNow();
      return s..notes.insert(0, '$r');
    } catch (e) {
      return SyncResult()..error = friendlyError(e);
    } finally {
      await dropSendFile(zip);
    }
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
      final start = syncIdOf(c.store), prefix = 'sync-$start-';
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
        final key = _seenKey(start, e.key), sig = _sigOf(e.value);
        if (p.getString(key) == sig) continue;
        if (c != ArchiveCtx.current) break;
        final zip = await sendFileFor('sync.zip');
        final MergeReport r;
        try {
        await drive.downloadTo(e.value.id, zip);
        if (c != ArchiveCtx.current) break;
        // الدمج والحفظ بقفل الأرشيف: ما يتداخل ويّه إضافة أو اعتماد أو نقل شغّال هسه
        r = await c.store.exclusive(() async {
          // أُغلق أو نُقل المشروع وهي تنتظر القفل: لا تكتب في مكانه القديم
          if (c != ArchiveCtx.current) return MergeReport();
          final r = await mergeArchivePackage(c.store, zip, sync: true);
          // ماكو جديد: ما ينحفظ شي (حتى الجهازين ما يبقون يرفعون لبعض بلا داعي)
          if (r.any) {
            await c.commit(registers: r.changedFolders);
          }
          return r;
        });
        } finally {
          await dropSendFile(zip);
        }
        if (c != ArchiveCtx.current) break;
        await p.setString(key, sig);
        if (!r.any) continue;
        res.merged++;
        res.notes.add('$r');
      }
      // ٢) رفع أرشيف هذا الجهاز إذا تغيّر (أو اندمج شي)
      final upKey = '${_upSigKey}_$start';
      final mineOld = files.where((f) => f.name == '$prefix$me.zip').toList();
      final changed = await _dbSig(c) != p.getString(upKey) || mineOld.isEmpty || res.merged > 0;
      if (c != ArchiveCtx.current) return res;
      if (changed && await _archiveBytes(c.store.root) > maxAutoBytes) {
        res.notes.add('الأرشيف أكبر من ${maxAutoBytes ~/ (1024 * 1024)} ميغابايت: انقله بطريقة أخرى (قرص خارجي، ذاكرة فلاش، واي فاي) حتى لا يُثقل الجهاز');
      } else if (changed) {
        // التصدير بالقفل: صورة كاملة للأرشيف (مو نص ملف ينكتب هسه)
        final (pack, sig) = await c.store.exclusive(() async {
          final b = await exportArchiveFile(c.store);
          return (b, await _dbSig(c)); // بعد الحفظ الي يسويه التصدير
        });
        final DriveFile up;
        try {
          up = await drive.uploadFile(folder, '$prefix$me.zip', pack, description: await _about(c));
        } finally {
          await dropSendFile(pack);
        }
        for (final o in mineOld) {
          if (o.id == up.id) continue;
          try {
            await drive.delete(o.id);
          } catch (_) {}
        }
        await p.setString(upKey, sig);
        res.uploaded++;
      }
      await p.setString(_lastKey, DateTime.now().toIso8601String());
    } catch (e) {
      res.error = friendlyError(e);
    }
    return res;
  }
}

/// ملخص حزمة الجهاز (يظهر في الجهاز الآخر قبل التنزيل): اسمه وما فيه.
Future<String> _about(ArchiveCtx c) async {
  final s = c.store, docs = s.docs.where((d) => !d.isDeleted).length;
  return '${(await currentDeviceInfo()).name} • ${counted(s.folders.length, 'إضبارة')}، ${counted(docs, 'وثيقة')}';
}

/// حزمة جهاز على Drive.
class SyncPeer {
  SyncPeer(this.file, this.project, this.device, {required this.me, required this.linked, required this.merged});
  final DriveFile file;
  final String project, device;

  /// هذا الجهاز نفسه / مشروعه هو هذا المشروع / آخر ما رفعه دُمج هنا.
  final bool me, linked, merged;
  String get name => file.description.split(' • ').first.trim().isEmpty ? 'جهاز آخر' : file.description.split(' • ').first.trim();
  String get what => file.description.contains(' • ') ? file.description.split(' • ').skip(1).join(' • ') : '';
}
