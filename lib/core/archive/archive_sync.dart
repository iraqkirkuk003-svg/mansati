import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'archive_diff.dart' show docChanges, incomingNewer, matchLocalDoc;
import 'archive_store.dart';
import 'archive_text.dart';
import 'archive_pick.dart';
import 'zip_box.dart' show archiveJsonWithCheck, readArchiveJson;
import '../safe_path.dart';
import '../temp_files.dart';
import '../zip_stream.dart';
import '../ar_text.dart';
import '../long_dir.dart';

/// نقل الأرشيف بين الأجهزة (الشبكة أو Google Drive) والنسخ الاحتياطي:
/// حزمة zip بكل مجلد الأرشيف، والدمج ما يمسح شي: يضيف الناقص، ويطابق السنوات والأقسام
/// والاضابير بأرقامها، والوثيقة الموجودة بالجهتين تبقى الأحدث (المعتمدة تغلب الجديدة).

const archiveZipPrefix = 'نيكسا - أرشيف';

String archiveZipName([DateTime? at]) {
  final d = at ?? DateTime.now();
  String two(int x) => x.toString().padLeft(2, '0');
  return '$archiveZipPrefix ${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}${two(d.minute)}.zip';
}

/// مسار نسبي بفواصل الجهاز الحالي (الويندوز «\» والأندرويد «/»).
String localPath(String rel) => rel.replaceAll(RegExp(r'[\\/]+'), Platform.pathSeparator);

/// مسار جاء من حزمة جهاز آخر: يُقبل إذا كان داخل مجلد الأرشيف فقط، وإلا يصبح فارغاً (بلا ملف).
String _insidePath(String rel) => isInsidePath(rel) ? localPath(rel) : '';

/// مسار نسبي موحد داخل الحزمة (دائماً «/»).
String zipPath(String rel) => rel.replaceAll(RegExp(r'[\\/]+'), '/');

/// حزمة الأرشيف كامل (البيانات + كل الملفات). النسخ المؤقتة (.tmp) ما تنحط.
/// [save] = false لأرشيف جاي من جهاز ثاني (فلاش/هارد): ينقرا مثل ما هو وما يتغير بيه شي.
Future<Uint8List> exportArchiveZip(ArchiveStore s, {bool save = true}) async {
  final f = await exportArchiveFile(s, save: save);
  try {
    return await f.readAsBytes();
  } finally {
    await dropSendFile(f);
  }
}

/// مثل [exportArchiveZip] إلى ملف مؤقت باسم الحزمة، بخيط منفصل وبدون تحميل الأرشيف بالذاكرة
/// (أرشيف سنوات بآلاف الصور لا يُسقط الهاتف). [dropSendFile] يحذفه بعد الانتهاء.
/// [folders]: معرّفات الأضابير المختارة فقط مع صورها (null = الأرشيف كله). السجلات والفهارس لا تدخل الحزمة الجزئية:
/// تُكتب من جديد في الجهاز الذي يستعيدها.
Future<File> exportArchiveFile(ArchiveStore s, {bool save = true, Set<String>? folders}) async {
  if (save) await s.save();
  final root = s.root.path;
  final out = await sendFileFor(archiveZipName());
  final path = out.path;
  try {
    await Isolate.run(() => folders == null ? _zipArchiveDir(root, path) : _zipArchivePart(root, path, folders));
  } catch (_) {
    await dropSendFile(out);
    rethrow;
  }
  return out;
}

/// ملف من مجلد الأرشيف يدخل الحزمة؟ (المؤقت ما يدخل)
bool inArchivePackage(String rel) => !(rel.endsWith('.tmp') || rel.endsWith('.nexa_tmp') || rel.endsWith('.nexa_len') || zipPath(rel).startsWith('.nexa_archive/staging/'));

void _zipArchiveDir(String root, String out) {
  final w = ZipFileWriter(File(out));
  try {
    for (final e in Directory(root).entriesSync(recursive: true)) {
      if (e is! File) continue;
      final rel = e.path.substring(root.length).replaceFirst(RegExp(r'^[\\/]+'), '');
      if (inArchivePackage(rel)) w.addFile(zipPath(rel), e);
    }
    w.finish();
  } catch (_) {
    w.abort();
    rethrow;
  }
}

const _dbEntry = '.nexa_archive/archive.json';

void _zipArchivePart(String root, String out, Set<String> folders) {
  final j = pickArchiveJson(readArchiveJson(File('$root${Platform.pathSeparator}${localPath(_dbEntry)}').readAsStringSync()), folders);
  final w = ZipFileWriter(File(out));
  try {
    w.addBytes(_dbEntry, utf8.encode(archiveJsonWithCheck(j)));
    for (final rel in archiveFilesOf(j, (p) => File('$root${Platform.pathSeparator}$p').existsSync())) {
      if (inArchivePackage(rel)) w.addFile(zipPath(rel), File('$root${Platform.pathSeparator}$rel'));
    }
    w.finish();
  } catch (_) {
    w.abort();
    rethrow;
  }
}

/// حزمة جديدة من حزمة موجودة تبقى فيها الأضابير [folders] فقط. الأصلية لا تُلمس.
Future<File> trimArchivePackage(File zip, String name, Set<String> folders) async {
  final out = await sendFileFor(name);
  final from = zip.path, to = out.path;
  try {
    await Isolate.run(() {
      final z = ZipFileReader.open(File(from));
      try {
        final db = z.read(_dbEntry);
        if (db == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
        final j = pickArchiveJson(readArchiveJson(utf8.decode(db)), folders), w = ZipFileWriter(File(to));
        try {
          w.addBytes(_dbEntry, utf8.encode(archiveJsonWithCheck(j)));
          for (final p in {for (final p in archiveFilesOf(j, (p) => z.find(zipPath(p)) != null)) zipPath(p)}) {
            w.addFrom(z, z.find(p)!);
          }
          w.finish();
        } catch (_) {
          w.abort();
          rethrow;
        }
      } finally {
        z.close();
      }
    });
  } catch (_) {
    await dropSendFile(out);
    rethrow;
  }
  return out;
}

/// ملف zip هذا حزمة أرشيف (لا نسخة ملفات)؟
Future<bool> isArchivePackage(File f) async {
  final path = f.path;
  return Isolate.run(() {
    final z = ZipFileReader.open(File(path));
    try {
      return z.find(_dbEntry) != null;
    } finally {
      z.close();
    }
  });
}

/// محتوى حزمة أرشيف بلا دمجها: السنوات والأقسام والأضابير وعدد وثائق وصور كل واحدة.
/// [mine]: صاحب الأرشيف هنا؛ حزمة حساب آخر تُرفض كما في الدمج.
Future<ArchiveContents> readArchiveContents(File file, {String mine = ''}) async {
  final path = file.path;
  final (c, owner, email) = await Isolate.run(() {
    final zip = ZipFileReader.open(File(path));
    try {
      final db = zip.read(_dbEntry);
      if (db == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
      final Map<String, dynamic> j;
      try {
        j = readArchiveJson(utf8.decode(db));
      } catch (_) {
        throw const FormatException('بيانات الأرشيف داخل الحزمة تالفة');
      }
      final x = j['extra'] as Map?;
      return (archiveContents(j), '${x?['ownerUid'] ?? ''}', '${x?['ownerEmail'] ?? ''}');
    } finally {
      zip.close();
    }
  });
  if (mine.isNotEmpty && owner.isNotEmpty && mine != owner) throw ForeignArchiveError(email);
  return c;
}

class MergeReport {
  int years = 0, sections = 0, folders = 0, docs = 0, updated = 0, units = 0, files = 0;
  final changedFolders = <ArchiveFolder>{};

  /// الوثائق المضافة والمحدّثة لكل إضبارة (للتقرير).
  final addedTo = <ArchiveFolder, int>{}, updatedIn = <ArchiveFolder, int>{};
  @override
  String toString() {
    final p = [
      if (years > 0) '${counted(years, 'سنة')}',
      if (sections > 0) '${counted(sections, 'قسم')}',
      if (folders > 0) counted(folders, 'إضبارة'),
      if (docs > 0) '${counted(docs, 'وثيقة', adj: 'جديد')}',
      if (updated > 0) '${counted(updated, 'وثيقة')} حُدّثت',
      if (units > 0) '${counted(units, 'وحدة')} في المرجع',
    ];
    return p.isEmpty ? 'لا يوجد جديد (الأرشيف مطابق)' : 'أُضيف: ${p.join('، ')}';
  }
}

/// يدمج حزمة أرشيف من جهاز ثاني بالأرشيف الحالي. ما يحذف ولا يكتب فوق ملف موجود.
Future<MergeReport> mergeArchiveZip(ArchiveStore s, Uint8List bytes) async {
  final f = await writeSendFile('merge.zip', bytes);
  try {
    return await mergeArchivePackage(s, f);
  } finally {
    await dropSendFile(f);
  }
}

/// مثل [mergeArchiveZip] من ملف على القرص: كل صورة تُقرأ وحدها وقت الحاجة، والتالفة تُتجاوز.
/// [folders]: الأضابير المختارة من الحزمة فقط (null = كلها).
Future<MergeReport> mergeArchivePackage(ArchiveStore s, File file, {Set<String>? folders}) async {
  final zip = ZipFileReader.open(file);
  // صورة داخل zip الكتب المصورة: الـ zip من الحزمة وبعدين الصورة منه
  final inners = <String, ZipFileReader?>{};
  final temps = <File>[];
  final tmp = await Directory.systemTemp.createTemp('nexa_rx_merge');
  try {
    final db = zip.read('.nexa_archive/archive.json');
    if (db == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
    final Map<String, dynamic> j;
    try {
      j = readArchiveJson(utf8.decode(db));
    } catch (_) {
      throw const FormatException('بيانات الأرشيف داخل الحزمة تالفة');
    }
    Uint8List? entry(String rel) {
      try {
        if (ArchiveStore.isZipRef(rel)) {
          final (z, e) = ArchiveStore.splitZipRef(rel);
          final inner = inners.putIfAbsent(
              zipPath(z),
              () => zip.nested(zipPath(z), () {
                    final f = File('${tmp.path}${Platform.pathSeparator}${temps.length}.zip');
                    temps.add(f);
                    return f;
                  }));
          return inner?.read(e);
        }
        return zip.read(zipPath(rel));
      } on FormatException {
        return null; // صورة تالفة: الباقي يندمج
      }
    }

    return await mergeArchiveData(s, folders == null ? j : pickArchiveJson(j, folders), entry);
  } finally {
    for (final r in inners.values) {
      r?.close();
    }
    zip.close();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  }
}

/// حزمة/أرشيف لحساب نيكسا ثاني: ما تندمج.
class ForeignArchiveError implements Exception {
  ForeignArchiveError(this.email);
  final String email;
  @override
  String toString() => 'هذا أرشيف حساب آخر${email.isEmpty ? '' : ' ($email)'}: لا يُدمج بأرشيفك حتى لا يتداخل العمل والمرجع. سجّل الدخول بحسابه إذا أردته';
}

/// الدمج نفسه: بيانات أرشيف ([j] مثل archive.json) وملفاته من [entry] (مسار نسبي ← البايتات).
/// يستخدمه النقل بين الأجهزة، واسترجاع نسخة يومية (آخر 30 يوم).
Future<MergeReport> mergeArchiveData(ArchiveStore s, Map<String, dynamic> j, Uint8List? Function(String rel) entry) async {
  // كل حساب أرشيفه: حزمة أرشيف حساب ثاني (شخص ثاني، شغله ومرجعه غير) ما تندمج أبداً حتى ما يتداخل الشغل
  final mine = '${s.extra['ownerUid'] ?? ''}', theirs = '${(j['extra'] as Map?)?['ownerUid'] ?? ''}';
  if (mine.isNotEmpty && theirs.isNotEmpty && mine != theirs) {
    throw ForeignArchiveError('${(j['extra'] as Map?)?['ownerEmail'] ?? ''}');
  }
  final rep = MergeReport();
  final sep = Platform.pathSeparator;

  Future<bool> writeIfMissing(String relLocal, Uint8List? data) async {
    // حزمة من جهاز آخر: لا تكتب أي ملف خارج مجلد الأرشيف
    if (data == null || !isInsidePath(relLocal)) return false;
    final f = File('${s.root.path}$sep$relLocal');
    if (await f.exists()) return false;
    await f.parent.create(recursive: true);
    await f.writeAsBytes(data, flush: true);
    rep.files++;
    return true;
  }

  // السنوات بالرقم
  final yearMap = <String, String>{};
  for (final x in (j['years'] as List? ?? [])) {
    final y = ArchiveYear.fromJson(Map<String, dynamic>.from(x));
    final local = s.years.where((l) => l.year == y.year).firstOrNull;
    if (local != null) {
      yearMap[y.id] = local.id;
    } else {
      s.years.add(y);
      yearMap[y.id] = y.id;
      rep.years++;
    }
  }
  s.years.sort((a, b) => b.year.compareTo(a.year));
  // الأقسام بالاسم داخل السنة
  final secMap = <String, String>{};
  for (final x in (j['sections'] as List? ?? [])) {
    final sec = ArchiveSection.fromJson(Map<String, dynamic>.from(x));
    final yid = yearMap[sec.yearId] ?? sec.yearId;
    final local = s.sections.where((l) => l.yearId == yid && arabicKey(l.name) == arabicKey(sec.name)).firstOrNull ??
        s.sections.where((l) => l.id == sec.id).firstOrNull;
    if (local != null) {
      secMap[sec.id] = local.id;
    } else {
      s.sections.add(ArchiveSection(id: sec.id, yearId: yid, name: sec.name));
      secMap[sec.id] = sec.id;
      rep.sections++;
    }
  }
  // الاضابير برقمها داخل السنة
  final folderMap = <String, String>{};
  for (final x in (j['folders'] as List? ?? [])) {
    final f = ArchiveFolder.fromJson(Map<String, dynamic>.from(x));
    final sid = secMap[f.sectionId] ?? f.sectionId;
    final sec = s.sections.where((l) => l.id == sid).firstOrNull;
    if (sec == null) continue;
    final local = s.foldersOfYear(sec.yearId).where((l) => numberKey(l.number) == numberKey(f.number)).firstOrNull ??
        s.folders.where((l) => l.id == f.id).firstOrNull;
    if (local != null) {
      folderMap[f.id] = local.id;
      // نموذج خاص بالجهاز الثاني والمحلي بدونه: ينجاب
      if (local.template.file.isEmpty && f.template.file.isNotEmpty) {
        final rel = _insidePath(f.template.file);
        await writeIfMissing(rel, entry(f.template.file));
        f.template.file = rel;
        local.template = f.template;
      }
    } else {
      f.template.file = _insidePath(f.template.file);
      if (f.template.file.isNotEmpty) await writeIfMissing(f.template.file, entry(f.template.file));
      s.folders.add(ArchiveFolder(id: f.id, sectionId: sid, name: f.name, number: f.number, template: f.template));
      folderMap[f.id] = f.id;
      rep.folders++;
      await s.dir(s.folderPath(s.folders.last)).create(recursive: true);
    }
  }
  // الوثائق: بالمعرّف، أو نفس الكتاب (النوع + الرقم + التاريخ بنفس السنة) إذا انكتب بالجهازين، حتى ما يتكرر.
  // المطابقة بنفس دالة المقارنة ([matchLocalDoc]) حتى الي تشوفه بالمقارنة هو الي يصير بالضبط.
  final before = {for (final l in s.docs) l.id};
  final matched = <String>{};
  for (final x in (j['docs'] as List? ?? [])) {
    final d = ArchiveDoc.fromJson(Map<String, dynamic>.from(x));
    final fid = folderMap[d.folderId] ?? d.folderId;
    final folder = s.folders.where((f) => f.id == fid).firstOrNull;
    if (folder == null) continue;
    final yid = s.sections.where((sc) => sc.id == folder.sectionId).firstOrNull?.yearId;
    final local = matchLocalDoc(s, d, yid, usedIds: matched, among: before);
    if (local != null) matched.add(local.id);
    final incomingPages = [...d.pages];
    if (local == null) {
      d.folderId = fid;
      d.pages.clear();
      s.docs.add(d);
      // الصفحات تنكتب بمكان الوثيقة الصحيح بهذا الجهاز (حتى لو اسم الاضبارة مختلف)
      await s.putPages(d, await _temps(incomingPages, entry));
      rep.files += d.pages.length;
      rep.docs++;
      rep.changedFolders.add(s.folderOf(d));
      rep.addedTo.update(s.folderOf(d), (n) => n + 1, ifAbsent: () => 1);
      continue;
    }
    // موجودة بالجهتين: الأحدث يغلب (المعتمدة على الجديدة، والحذف إذا صار بعد آخر اعتماد).
    // ماكو فرق بالحقول = مطابقة (نفس حكم المقارنة [planMerge])، ما تتغير.
    if (!incomingNewer(local, d)) continue;
    if (docChanges(local, d, localFolder: s.folderOf(local).number, inFolder: folder.number).isEmpty) continue;
    final was = s.folderOf(local);
    local
      ..kind = d.kind
      ..number = d.number
      ..fileRef = d.fileRef
      ..date = d.date
      ..subject = d.subject
      ..unit = d.unit
      ..grade = d.grade
      ..gradeText = d.gradeText
      ..inRef = d.inRef
      ..series = d.series
      ..status = d.status
      ..approvedAt = d.approvedAt
      ..editedAt = d.editedAt
      ..deletedAt = d.deletedAt
      ..folderId = fid;
    local.doubts
      ..clear()
      ..addAll(d.doubts);
    local.okDups.addAll(d.okDups);
    // صفحات ناقصة (مرفق انضاف بالجهاز الثاني)
    if (incomingPages.length > local.pages.length) {
      await s.putPages(local, await _temps(incomingPages.sublist(local.pages.length), entry));
    } else {
      await s.place(local);
    }
    rep.updated++;
    rep.updatedIn.update(s.folderOf(local), (n) => n + 1, ifAbsent: () => 1);
    rep.changedFolders
      ..add(was)
      ..add(s.folderOf(local));
  }
  // المرجع
  for (final x in (j['units'] as List? ?? [])) {
    final u = RefUnit.fromJson(Map<String, dynamic>.from(x));
    final local = s.units.where((l) => l.id == u.id || arabicKey(l.name) == arabicKey(u.name)).firstOrNull;
    if (local == null) {
      s.units.add(u);
      rep.units++;
    } else {
      for (final c in u.codes) {
        if (!local.codes.any((lc) => arabicKey(lc) == arabicKey(c))) local.codes.add(c);
      }
    }
  }
  // السجل
  final seen = {for (final l in s.log) '${l.at.toIso8601String()}|${l.action}|${l.details}'};
  for (final x in (j['log'] as List? ?? [])) {
    final l = LogEntry.fromJson(Map<String, dynamic>.from(x));
    if (seen.add('${l.at.toIso8601String()}|${l.action}|${l.details}')) s.log.add(l);
  }
  s.log.sort((a, b) => a.at.compareTo(b.at));
  if (s.ownUnit.isEmpty) s.ownUnit = j['ownUnit'] ?? '';
  await _mergeExtra(s, Map<String, dynamic>.from(j['extra'] as Map? ?? {}), writeIfMissing, entry);
  return rep;
}

/// ملفات مؤقتة من صفحات الحزمة (بالترتيب).
Future<List<File>> _temps(List<String> pages, Uint8List? Function(String) entry) async {
  final out = <File>[];
  for (var i = 0; i < pages.length; i++) {
    final data = entry(pages[i]);
    if (data == null) continue;
    final name = zipPath(pages[i]).split('/').last;
    final ext = name.contains('.') ? name.substring(name.lastIndexOf('.')) : '.jpg';
    final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}merge_${DateTime.now().microsecondsSinceEpoch}_$i$ext');
    await f.writeAsBytes(data, flush: true);
    out.add(f);
  }
  return out;
}

/// التعلم من الجهاز الثاني ينضاف: المواضع، أشكال الأرقام، كلمات التصنيف، ربط العناوين، النماذج.
Future<void> _mergeExtra(ArchiveStore s, Map<String, dynamic> inc, Future<bool> Function(String, Uint8List?) write,
    Uint8List? Function(String) entry) async {
  final e = s.extra;
  // مواضع القراءة: بالمعرّف
  final layouts = [...(e['layouts'] as List? ?? [])];
  final ids = {for (final l in layouts) (l as Map)['id']};
  for (final l in (inc['layouts'] as List? ?? [])) {
    if (!ids.contains((l as Map)['id'])) layouts.add(l);
  }
  e['layouts'] = layouts;
  // أشكال الأرقام: اتحاد بدون تكرار
  final digits = [...(e['digits'] as List? ?? [])];
  final keys = {for (final g in digits) '${(g as Map)['l']}|${g['b']}'};
  for (final g in (inc['digits'] as List? ?? [])) {
    if (keys.add('${(g as Map)['l']}|${g['b']}')) digits.add(g);
  }
  e['digits'] = digits;
  for (final k in ['gradeWords', 'learnedHeaders']) {
    e[k] = {...Map<String, dynamic>.from(inc[k] as Map? ?? {}), ...Map<String, dynamic>.from(e[k] as Map? ?? {})};
  }
  // نماذج الأصناف والفهرس: الناقص ينجاب وياه ملفه
  final gt = Map<String, dynamic>.from(e['gradeTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['gradeTemplates'] as Map? ?? {}).entries) {
    if (gt.containsKey(x.key)) continue;
    final m = TemplateMap.fromJson(Map<String, dynamic>.from(x.value as Map));
    final rel = _insidePath(m.file);
    await write(rel, entry(m.file));
    m.file = rel;
    gt[x.key] = m.toJson();
  }
  e['gradeTemplates'] = gt;
  final it = Map<String, dynamic>.from(e['indexTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['indexTemplates'] as Map? ?? {}).entries) {
    if (it.containsKey(x.key)) continue;
    final rel = _insidePath('${x.value}');
    await write(rel, entry('${x.value}'));
    it[x.key] = rel;
  }
  e['indexTemplates'] = it;
  // نماذج سجل أرقام الكتب (الصادرة/الواردة): الناقص ينجاب وياه ملفه
  final bt = Map<String, dynamic>.from(e['bookTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['bookTemplates'] as Map? ?? {}).entries) {
    if (bt.containsKey(x.key)) continue;
    final m = TemplateMap.fromJson(Map<String, dynamic>.from(x.value as Map));
    final rel = _insidePath(m.file);
    await write(rel, entry(m.file));
    m.file = rel;
    bt[x.key] = m.toJson();
  }
  e['bookTemplates'] = bt;
  // مرجع الأضابير: لكل قسم، الاضابير الناقصة (برقمها) تنضاف، والموجودة تبقى باسمها هنا
  final refs = Map<String, dynamic>.from(e['folderRefs'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['folderRefs'] as Map? ?? {}).entries) {
    if (x.value is! List) continue;
    final key = refs.keys.where((k) => arabicKey(k) == arabicKey(x.key)).firstOrNull ?? x.key;
    final list = [...(refs[key] as List? ?? const [])];
    final have = {for (final r in list) if (r is Map) numberKey('${r['number'] ?? ''}')};
    for (final r in x.value as List) {
      if (r is! Map) continue;
      if (have.add(numberKey('${r['number'] ?? ''}'))) list.add({'name': '${r['name'] ?? ''}', 'number': '${r['number'] ?? ''}'});
    }
    refs[key] = list;
  }
  e['folderRefs'] = refs;
  // اسم وحدتي لكل سنة: الناقص هنا ينضاف (الموجود يبقى)
  final yu = Map<String, dynamic>.from(e['yearUnits'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['yearUnits'] as Map? ?? {}).entries) {
    if ('${x.value}'.trim().isNotEmpty) yu.putIfAbsent(x.key, () => '${x.value}');
  }
  if (yu.isNotEmpty) e['yearUnits'] = yu;
  // رموز وحدتي: اتحاد
  final codes = [for (final c in (e['ownCodes'] as List? ?? const [])) '$c'];
  for (final c in (inc['ownCodes'] as List? ?? const [])) {
    if (!codes.any((o) => arabicKey(o) == arabicKey('$c'))) codes.add('$c');
  }
  e['ownCodes'] = codes;
  // تعلّم القارئ: تصحيحات الذكاء، الكلمات، وتصليح الكلمات (الموجود هنا يغلب)
  final fixes = [...(e['aiFixes'] as List? ?? const [])];
  final fk = {for (final f in fixes) if (f is Map) '${f['k']}|${f['f']}|${arabicKey('${f['r']}')}'};
  for (final f in (inc['aiFixes'] as List? ?? const [])) {
    if (f is Map && fk.add('${f['k']}|${f['f']}|${arabicKey('${f['r']}')}')) fixes.add(f);
  }
  e['aiFixes'] = fixes.length > aiFixesKept ? fixes.sublist(fixes.length - aiFixesKept) : fixes;
  final vocab = {for (final w in (e['vocab'] as List? ?? const [])) '$w', for (final w in (inc['vocab'] as List? ?? const [])) '$w'};
  e['vocab'] = (vocab.toList()..sort()).take(5000).toList();
  e['wordFix'] = {...Map<String, dynamic>.from(inc['wordFix'] as Map? ?? {}), ...Map<String, dynamic>.from(e['wordFix'] as Map? ?? {})};
  if ((e['formation'] as String? ?? '').isEmpty && inc['formation'] != null) e['formation'] = inc['formation'];
  e['lastGrade'] ??= inc['lastGrade'];
}
