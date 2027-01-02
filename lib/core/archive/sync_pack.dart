import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../long_dir.dart';
import '../safe_path.dart';
import '../temp_files.dart';
import '../zip_stream.dart';
import 'archive_diff.dart' show DocMatcher, incomingNewer;
import 'archive_pick.dart' show archiveFilesOf;
import 'archive_stamp.dart';
import 'archive_store.dart';
import 'archive_sync.dart' show inArchivePackage, zipPath;
import 'other/other_forms.dart' show OtherStore;
import 'zip_box.dart' show readArchiveJson;

/// مزامنة خفيفة لجهازين وأكثر يعملون معاً (عباس، 2 يناير 2027): كل صورة تُرفع إلى Drive مرة واحدة باسم بصمتها،
/// وحزمة الجهاز فيها البيانات والنماذج فقط. فكتاب جديد يعني رفع صورته وحدها، لا المشروع كله.

const _db = '.nexa_archive/archive.json';

/// في حزمة البيانات: مكان كل صورة (المسار ← بصمتها) ورقمها في Drive (البصمة ← المعرّف).
const picsEntry = '.nexa_archive/pics.json';

String picKey(String sum) => sum.replaceAll(':', '_');
String picExt(String rel) {
  final n = rel.split(RegExp(r'[\\/]')).last, i = n.lastIndexOf('.');
  return i <= 0 ? '.jpg' : n.substring(i).toLowerCase();
}

/// صور كل الوثائق: المسار ← البصمة. صورة بلا بصمة (إصدار قديم) تُقرأ فتُبصم، والضائعة لا تُذكر.
Future<Map<String, String>> pageSums(ArchiveStore s) async {
  final out = <String, String>{};
  for (final d in s.docs.toList()) {
    for (final p in [...d.pages]) {
      if (ArchiveStore.isZipRef(p)) continue; // داخل zip قديم: ينتقل مع الحزمة نفسها
      if (s.sumAt(p) == null) await s.pageBytes(p);
      final sum = s.sumAt(p);
      if (sum != null) out[p] = picKey(sum);
    }
  }
  return out;
}

/// حزمة البيانات: كل ما يحتاجه الدمج بلا الصور المرفوعة وحدها [pics]، وبلا السجلات (تُكتب في كل جهاز من بياناته).
Future<File> exportStateFile(ArchiveStore s, String name, Map<String, String> pics, Map<String, String> ids) async {
  await s.save();
  final root = s.root.path, out = await sendFileFor(name), path = out.path, other = OtherStore.dataDir;
  final meta = jsonEncode({'pages': {for (final e in pics.entries) zipPath(e.key): e.value}, 'ids': {for (final k in {...pics.values}) if (ids[k] != null) k: ids[k]}});
  final skip = {for (final p in pics.keys) zipPath(p)};
  try {
    await _bg(_writeState, (root, path, other, meta, skip));
  } catch (_) {
    await dropSendFile(out);
    rethrow;
  }
  return out;
}

/// حزمة جهاز آخر جاهزة للدمج: [zip] كاملة بالصور التي يحتاجها هذا الجهاز، و[waiting] وثائق لم تصل صورها بعد.
class ReadyPack {
  ReadyPack(this.zip, this.waiting, this.ids);
  final File zip;
  final Set<String> waiting;
  final Map<String, String> ids;
}

/// يُكمل حزمة البيانات [state] بالصور الناقصة هنا فقط ([all]: كل صورة ليست هنا، لشاشة المقارنة).
/// [fetch] ينزّل صورة بمعرّفها، ويرجع false إذا لم تعد في Drive. الحزمة القديمة الكاملة تبقى كما هي.
Future<ReadyPack> readyPack(ArchiveStore s, File state, Future<bool> Function(String id, File to) fetch, Directory cache, {bool all = false}) async {
  final path = state.path;
  final got = await _bg(_readState, path);
  if (got == null) return ReadyPack(state, const {}, const {});
  final (meta, j) = got;
  final pages = {for (final e in (meta['pages'] as Map).entries) '${e.key}': '${e.value}'}, ids = {for (final e in (meta['ids'] as Map).entries) '${e.key}': '${e.value}'};
  final here = <String, String>{for (final d in s.docs) for (final p in d.pages) if (s.sumAt(p) != null) picKey(s.sumAt(p)!): p};

  // الوثائق التي سيأخذ الدمج صورها
  final years = {for (final y in j['years'] as List? ?? const []) '${y['id']}': y['year']};
  final yearOf = <String, String?>{}, secYear = {for (final x in j['sections'] as List? ?? const []) '${x['id']}': years['${x['yearId']}']};
  for (final f in j['folders'] as List? ?? const []) {
    final y = secYear['${f['sectionId']}'];
    yearOf['${f['id']}'] = [for (final l in s.years) if (l.year == y) l.id].firstOrNull;
  }
  final match = DocMatcher(s), gone = goneDocsOf(s.extra), want = <String, String>{}, docOf = <String, Set<String>>{};
  for (final x in j['docs'] as List? ?? const []) {
    final d = ArchiveDoc.fromJson(Map<String, dynamic>.from(x as Map));
    final l = match.find(d, yearOf[d.folderId], const {});
    if (l == null && !all && gone[d.id] != null && stampTime(lastOf(d)).compareTo(gone[d.id]!) <= 0) continue;
    final mine = l == null ? const <String>{} : {for (final p in l.pages) if (s.sumAt(p) != null) picKey(s.sumAt(p)!)};
    final old = l == null || incomingNewer(l, d) ? const <String>{} : {for (final k in l.was.keys) picKey(k)};
    for (final p in d.pages) {
      final k = pages[zipPath(p)];
      if (k == null || mine.contains(k) || old.contains(k)) continue;
      want[zipPath(p)] = k;
      (docOf[k] ??= {}).add(d.id);
    }
  }

  // الصور: من هذا الجهاز إن كانت فيه، وإلا من Drive (ما نزل قبل انقطاع يبقى)
  await cache.create(recursive: true);
  final files = <String, File>{}, waiting = <String>{}, todo = {...want.values}.toList();
  Future<void> one(String k) async {
    final f = File('${cache.path}${Platform.pathSeparator}$k'), size = k.split('_').first;
    bool ok(List<int> b) => picKey(ArchiveStore.sumOf(b)) == k;
    if (await f.exists() && '${await f.length()}' == size && ok(await f.readAsBytes())) {
      files[k] = f;
      return;
    }
    final mine = here[k] == null ? null : await s.pageBytes(here[k]!);
    if (mine != null && ok(mine)) {
      await f.writeAsBytes(mine, flush: true);
      files[k] = f;
      return;
    }
    if (ids[k] != null && await fetch(ids[k]!, f) && ok(await f.readAsBytes())) {
      files[k] = f;
      return;
    }
    waiting.addAll(docOf[k]!);
  }

  await Future.wait([
    for (var w = 0; w < 4; w++)
      () async {
        while (todo.isNotEmpty) {
          await one(todo.removeLast());
        }
      }()
  ]);

  final out = await sendFileFor('merge.zip'), to = out.path;
  final add = {for (final e in want.entries) if (files[e.value] != null && isInsidePath(e.key)) e.key: files[e.value]!.path};
  try {
    await _bg(_fillState, (path, to, add));
  } catch (_) {
    await dropSendFile(out);
    rethrow;
  }
  return ReadyPack(out, waiting, ids);
}

// ───── الشغل الثقيل بخيط ثانٍ (دوال مستقلة: لا تحمل معها المشروع المفتوح) ─────

Future<R> _bg<A, R>(R Function(A) f, A arg) => Isolate.run(() => f(arg));

(Map<String, dynamic>, Map<String, dynamic>)? _readState(String path) {
  final z = ZipFileReader.open(File(path));
  try {
    final m = z.read(picsEntry), db = z.read(_db);
    return m == null || db == null ? null : (jsonDecode(utf8.decode(m)) as Map<String, dynamic>, readArchiveJson(utf8.decode(db)));
  } finally {
    z.close();
  }
}

void _writeState((String, String, String, String, Set<String>) a) {
  final (root, path, other, meta, skip) = a;
  final sep = Platform.pathSeparator, done = <String>{};
  final db = File('$root$sep${_db.replaceAll('/', sep)}'), j = readArchiveJson(db.readAsStringSync());
  final w = ZipFileWriter(File(path));
  void add(String rel) {
    final z = zipPath(rel);
    if (!skip.contains(z) && z != _db && !z.endsWith('.bak') && !z.endsWith('/other/undo.json') && inArchivePackage(rel) && done.add(z)) w.addFile(z, File('$root$sep$rel'));
  }

  try {
    w.addFile(_db, db);
    w.addBytes(picsEntry, utf8.encode(meta));
    for (final rel in archiveFilesOf(j, (p) => File('$root$sep$p').existsSync())) {
      add(rel);
    }
    final o = Directory('$root$sep$other');
    if (o.existsSync()) {
      for (final e in o.entriesSync(recursive: true)) {
        if (e is File) add(e.path.substring(root.length).replaceFirst(RegExp(r'^[\\/]+'), ''));
      }
    }
    w.finish();
  } catch (_) {
    w.abort();
    rethrow;
  }
}

void _fillState((String, String, Map<String, String>) a) {
  final (path, to, add) = a;
  final z = ZipFileReader.open(File(path)), w = ZipFileWriter(File(to));
  try {
    for (final i in z.items) {
      if (!i.name.endsWith('/')) w.addFrom(z, i);
    }
    for (final e in add.entries) {
      w.addFile(e.key, File(e.value));
    }
    w.finish();
  } catch (_) {
    w.abort();
    rethrow;
  } finally {
    z.close();
  }
}
