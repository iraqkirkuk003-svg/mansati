import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_stamp.dart';
import '../../core/archive/other/other_forms.dart' show OtherStore;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_sync.dart';
import '../../core/archive/sync_pack.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/temp_files.dart';
import '../common/device_identity.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';

/// مزامنة الأرشيف بين الأجهزة عبر Google Drive (نفس الحساب بالجهازين):
/// كل جهاز يرفع بياناته («state-<الأرشيف>-<الجهاز>.zip») بمجلد «نيكسا - مزامنة»، وكل صورة مرة واحدة باسم بصمتها بمجلد
/// «نيكسا - صور المزامنة»، ويدمج بيانات الأجهزة الثانية الي تغيّرت (الدمج يضيف الناقص، والأحدث يغلب، وما يكرر شي).
/// تلقائي إذا مشغّل: يرفع بعد ثوانٍ من كل عمل، ويسأل عن الجديد كل دقيقة والبرنامج مفتوح. ويدوي بزر «زامن الآن».
/// حزمة الإصدارات السابقة الكاملة («sync-…») تُقرأ أيضاً.

const syncDriveFolder = 'نيكسا - مزامنة', syncPicsFolder = 'نيكسا - صور المزامنة';
final _packName = RegExp(r'^(sync|state)-(.+)-([a-z0-9]+)\.zip$');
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
  Timer? _soon;

  /// وصل عمل من جهاز آخر ودُمج: الشاشات المفتوحة تتحدث، ونصه يظهر للمستخدم.
  final arrived = ValueNotifier<({int n, String text})>((n: 0, text: ''));

  /// حزم لم تكتمل صورها بعد (الجهاز الآخر لم يُكمل رفعها): تُعاد بعد قليل لا كل دقيقة.
  final _later = <String, DateTime>{};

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

  static const every = Duration(minutes: 1), afterWork = Duration(seconds: 15);

  /// يبدي التلقائي (إذا مشغّل): مزامنة هسه، وسؤال خفيف كل دقيقة عن جديد الأجهزة.
  Future<void> start() async {
    _timer?.cancel();
    if (!await enabled()) return;
    ArchiveCtx.committed = touched;
    unawaited(syncNow(quiet: true));
    _timer = Timer.periodic(every, (_) => unawaited(syncNow(quiet: true)));
  }

  /// حُفظ عمل هنا: يُرفع بعد ثوانٍ من آخر حفظ (كتب متتالية تُرفع معاً).
  void touched() {
    if (_timer == null) return;
    _soon?.cancel();
    _soon = Timer(afterWork, () => unawaited(syncNow(quiet: true)));
  }

  void stop() {
    _timer?.cancel();
    _soon?.cancel();
    _timer = _soon = null;
  }

  /// الخروج من البرنامج: يرفع آخر الشغل إذا لم يُرفع بعد (إذا التلقائي مشغّل).
  Future<void> onPause() async {
    final c = ArchiveCtx.current;
    if (c == null || !await enabled() || await uploaded(c)) return;
    await syncNow(quiet: true);
  }

  /// الرجوع إلى البرنامج: جديد الأجهزة فوراً.
  Future<void> onResume() async {
    if (_timer != null) await syncNow(quiet: true);
  }

  /// أكبر حجم صور يُرفع تلقائياً مرة واحدة (حتى لا تُستهلك باقة الإنترنت بلا علم صاحبها): أكثر منه بزر «زامن الآن».
  static const maxAutoBytes = 700 * 1024 * 1024;

  /// حزم الأجهزة على Drive: أجهزة هذا المشروع (ومنها هذا الجهاز)، ومشاريع من أجهزة أخرى بالحساب نفسه لم تُربط به.
  Future<List<SyncPeer>> peers(ArchiveCtx c) async {
    final drive = GoogleAccount.instance.drive(interactive: false), p = await SharedPreferences.getInstance();
    final folder = await drive.findFolder(syncDriveFolder);
    if (folder == null) return const [];
    final me = await deviceId(), id = syncIdOf(c.store), out = <String, SyncPeer>{};
    for (final f in await drive.list(folder)) {
      final m = _packName.firstMatch(f.name);
      if (m == null) continue;
      final dev = m[3]!, x = SyncPeer(f, m[2]!, dev, me: dev == me, linked: m[2] == id, merged: p.getString(_seenKey(m[2]!, dev)) == _sigOf(f));
      if (x.me && !x.linked) continue; // مشروع آخر من هذا الجهاز
      final old = out['${x.project}|$dev'];
      if (old == null || _better(f, old.file)) out['${x.project}|$dev'] = x;
    }
    return out.values.toList();
  }

  /// حزمة الإصدار الجديد تغلب القديمة للجهاز نفسه، وإلا الأحدث.
  static bool _better(DriveFile a, DriveFile b) {
    final x = a.name.startsWith('state-'), y = b.name.startsWith('state-');
    return x != y ? x : (a.modified ?? DateTime(0)).isAfter(b.modified ?? DateTime(0));
  }

  // ───── صور المزامنة ─────

  static Future<File> _idsFile(String project) async =>
      File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}sync_pics${Platform.pathSeparator}$project-${await deviceId()}.json');

  /// صور المشروع الموجودة في Drive (البصمة ← المعرّف). تُراجع مع Drive نفسه كل يوم، وبزر «زامن الآن» كل عشر دقائق:
  /// صورة حذفها أحد من Drive تُرفع من جديد.
  static Future<Map<String, String>> _ids(DriveClient drive, String project, {required bool quiet}) async {
    final f = await _idsFile(project), email = await GoogleAccount.instance.email() ?? '';
    Map<String, dynamic> j = {};
    try {
      j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    final at = DateTime.tryParse('${j['at'] ?? ''}'), fresh = at != null && DateTime.now().difference(at).abs() < (quiet ? const Duration(days: 1) : const Duration(minutes: 10));
    if (j['email'] == email && fresh) return {for (final e in (j['ids'] as Map).entries) '${e.key}': '${e.value}'};
    final folder = await drive.findFolder(syncPicsFolder), out = <String, String>{};
    if (folder != null) {
      for (final x in await drive.list(folder)) {
        final dot = x.name.lastIndexOf('.');
        // حجمها يطابق اسمها: رفع انقطع لا يُحسب
        final k = dot < 0 ? x.name : x.name.substring(0, dot);
        if (x.size == null || k.startsWith('${x.size}_')) out[k] = x.id;
      }
    }
    await _keepIds(project, out, DateTime.now());
    return out;
  }

  static Future<void> _keepIds(String project, Map<String, String> ids, [DateTime? checked]) async {
    final f = await _idsFile(project);
    var at = checked;
    if (at == null) {
      try {
        at = DateTime.tryParse('${(jsonDecode(await f.readAsString()) as Map)['at']}');
      } catch (_) {}
    }
    await f.parent.create(recursive: true);
    await writeFileAtomic(f, utf8.encode(jsonEncode({'at': (at ?? DateTime.now()).toIso8601String(), 'email': await GoogleAccount.instance.email() ?? '', 'ids': ids})));
  }

  static Future<Directory> _cache() async => Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_sync_pics_${await deviceId()}');

  /// حزمة جهاز آخر من Drive، كاملة بالصور التي تنقص هذا الجهاز. [all]: لشاشة المقارنة (يختار منها ما يشاء).
  static Future<ReadyPack> fetch(ArchiveCtx c, DriveFile f, {bool all = false}) async {
    final drive = GoogleAccount.instance.drive(interactive: false), state = await sendFileFor('sync.zip');
    try {
      await drive.downloadTo(f.id, state);
      final r = await readyPack(c.store, state, (id, to) async {
        try {
          await drive.downloadTo(id, to);
          return true;
        } on DriveError catch (e) {
          if (e.status == 404) return false; // حُذفت من Drive: يرفعها صاحبها من جديد
          rethrow;
        }
      }, await _cache(), all: all);
      if (r.zip.path != state.path) await dropSendFile(state);
      return r;
    } catch (_) {
      await dropSendFile(state);
      rethrow;
    }
  }

  static Future<void> _dropCache() async {
    try {
      await (await _cache()).delete(recursive: true);
    } catch (_) {}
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
    File? zip;
    try {
      final pack = await fetch(c, x.file);
      zip = pack.zip;
      final r = await c.store.exclusive(() async {
        final r = await mergeArchivePackage(c.store, pack.zip, sync: true, choice: MergeChoice(skip: {for (final d in pack.waiting) 'doc:$d'}));
        // الهوية هوية المشروع المرفوع: الجهاز الآخر يراه مباشرة بلا أي خطوة فيه
        c.store.extra['syncId'] = x.project;
        await c.commit(registers: r.changedFolders);
        return r;
      });
      if (pack.waiting.isEmpty) await (await SharedPreferences.getInstance()).setString(_seenKey(x.project, x.device), _sigOf(x.file));
      // المشروع على جهازين الآن: المزامنة تعمل وحدها
      await setEnabled(true);
      if (_timer == null) await start();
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
      final start = syncIdOf(c.store);
      final files = [for (final f in await drive.list(folder)) if (_packName.firstMatch(f.name) case final m? when m[2] == start) (f, m[3]!)];
      final p = await SharedPreferences.getInstance();
      // ١) بيانات الأجهزة الثانية الي تغيّرت من آخر دمج
      final others = <String, DriveFile>{};
      for (final (f, dev) in files) {
        if (dev == me) continue;
        final old = others[dev];
        if (old == null || _better(f, old)) others[dev] = f;
      }
      final learned = <String, String>{};
      for (final e in others.entries) {
        final key = _seenKey(start, e.key), sig = _sigOf(e.value);
        if (p.getString(key) == sig) continue;
        if (quiet && (_later[sig]?.isAfter(DateTime.now()) ?? false)) continue;
        if (c != ArchiveCtx.current) break;
        final pack = await fetch(c, e.value);
        final MergeReport r;
        try {
          if (c != ArchiveCtx.current) break;
          learned.addAll(pack.ids);
          // الدمج والحفظ بقفل الأرشيف: ما يتداخل ويّه إضافة أو اعتماد أو نقل شغّال هسه
          r = await c.store.exclusive(() async {
            // أُغلق أو نُقل المشروع وهي تنتظر القفل: لا تكتب في مكانه القديم
            if (c != ArchiveCtx.current) return MergeReport();
            final r = await mergeArchivePackage(c.store, pack.zip, sync: true, choice: MergeChoice(skip: {for (final d in pack.waiting) 'doc:$d'}));
            // ماكو جديد: ما ينحفظ شي (حتى الجهازين ما يبقون يرفعون لبعض بلا داعي)
            if (r.any) {
              await c.commit(registers: r.changedFolders);
            }
            return r;
          });
        } finally {
          await dropSendFile(pack.zip);
        }
        if (c != ArchiveCtx.current) break;
        if (pack.waiting.isEmpty) {
          await p.setString(key, sig);
          _later.remove(sig);
        } else {
          _later[sig] = DateTime.now().add(const Duration(minutes: 5));
          res.notes.add('${counted(pack.waiting.length, 'وثيقة')} بانتظار اكتمال رفع صورها من الجهاز الآخر');
        }
        if (!r.any) continue;
        res.merged++;
        final from = e.value.description.split(' • ').first.trim();
        res.notes.add('$r');
        arrived.value = (n: arrived.value.n + 1, text: 'وصل من «${from.isEmpty ? 'جهاز آخر' : from}»: $r');
      }
      await _dropCache();
      if (c != ArchiveCtx.current) return res;
      // ٢) رفع عمل هذا الجهاز: الصور الجديدة أولاً (كل صورة مرة واحدة)، ثم البيانات، فلا يصل كتاب بلا صورته
      final upKey = '${_upSigKey}_$start', name = 'state-$start-$me.zip';
      final mineOld = [for (final (f, dev) in files) if (dev == me) f];
      final ids = await _ids(drive, start, quiet: quiet);
      if (learned.isNotEmpty) ids.addAll({for (final e in learned.entries) if (!ids.containsKey(e.key)) e.key: e.value});
      var pics = await pageSums(c.store);
      List<MapEntry<String, String>> missing() => [for (final e in {for (final e in pics.entries) if (!ids.containsKey(e.value)) e.value: e.key}.entries) e];
      if (await _dbSig(c) != p.getString(upKey) || !mineOld.any((f) => f.name == name) || res.merged > 0 || missing().isNotEmpty) {
        final heavy = missing().fold<int>(0, (n, e) => n + (int.tryParse(e.key.split('_').first) ?? 0));
        if (quiet && heavy > maxAutoBytes) {
          res.notes.add('صور جديدة أكبر من ${maxAutoBytes ~/ (1024 * 1024)} ميغابايت: اضغط «زامن الآن» على شبكة واي فاي لرفعها');
          return res;
        }
        String? picsAt;
        DriveFile? up;
        for (var round = 0; round < 3; round++) {
          final todo = missing();
          if (todo.isNotEmpty) {
            picsAt ??= await drive.ensureFolder(syncPicsFolder);
            var n = 0;
            try {
              await Future.wait([
                for (var w = 0; w < 3; w++)
                  () async {
                    while (todo.isNotEmpty && c == ArchiveCtx.current) {
                      final e = todo.removeLast(), b = await c.store.pageBytes(e.value, heal: false);
                      if (b == null || picKey(ArchiveStore.sumOf(b)) != e.key) continue; // انتقلت أو تغيّرت الآن: الدورة التالية
                      final f = await writeSendFile('${e.key}${picExt(e.value)}', b);
                      try {
                        ids[e.key] = (await drive.uploadFile(picsAt!, '${e.key}${picExt(e.value)}', f, mime: 'application/octet-stream')).id;
                        // ما رُفع محفوظ: انقطاع الإنترنت لا يعيده من أوله
                        if (++n % 10 == 0) await _keepIds(start, ids);
                      } finally {
                        await dropSendFile(f);
                      }
                    }
                  }()
              ]);
            } finally {
              await _keepIds(start, ids);
            }
          } else if (learned.isNotEmpty) {
            await _keepIds(start, ids);
          }
          if (c != ArchiveCtx.current) return res;
          // البيانات بالقفل: صورة كاملة للحظة واحدة (مو نص ملف ينكتب هسه)
          final (pack, sig, whole) = await c.store.exclusive(() async {
            pics = await pageSums(c.store);
            final whole = missing().isEmpty, b = await exportStateFile(c.store, name, pics, ids);
            return (b, await _dbSig(c), whole); // بعد الحفظ الي يسويه التصدير
          });
          try {
            if (!whole && round < 2) continue; // أُضيف كتاب أثناء الرفع: صورته أولاً
            up = await drive.uploadFile(folder, name, pack, description: await _about(c));
            await p.setString(upKey, whole ? sig : '');
          } finally {
            await dropSendFile(pack);
          }
          break;
        }
        for (final o in mineOld) {
          if (up == null || o.id == up.id) continue;
          try {
            await drive.delete(o.id);
          } catch (_) {}
        }
        if (up != null) res.uploaded++;
        // وقت Google مقابل ساعة الجهاز: «الأحدث يغلب» يحتاج ساعة مضبوطة في كل جهاز
        final gap = up?.modified?.difference(DateTime.now()).abs();
        if (gap != null && gap > const Duration(minutes: 5) && !Platform.environment.containsKey('FLUTTER_TEST')) {
          res.notes.add('ساعة هذا الجهاز غير مضبوطة (الفرق ${counted(gap.inMinutes, 'دقيقة')}): اضبطها على الوقت التلقائي حتى يُعرف التعديل الأحدث');
        }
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

/// شاشة مفتوحة تتحدث وحدها إذا وصل عمل من جهاز آخر.
mixin ArrivedWork<T extends StatefulWidget> on State<T> {
  @override
  void initState() {
    super.initState();
    ArchiveAutoSync.instance.arrived.addListener(_arrived);
  }

  @override
  void dispose() {
    ArchiveAutoSync.instance.arrived.removeListener(_arrived);
    super.dispose();
  }

  void _arrived() {
    if (mounted) onArrived(ArchiveAutoSync.instance.arrived.value.text);
  }

  void onArrived(String text) => setState(() {});
}
