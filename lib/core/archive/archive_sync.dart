import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'archive_delete.dart' show removeFromArchive;
import 'archive_diff.dart' show DocMatcher, docChanges, incomingNewer, sumsIn, unionPages;
import 'archive_stamp.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'archive_pick.dart';
import 'folder_refs.dart' show renameFolderRef;
import 'form_file.dart';
import 'zip_box.dart' show archiveJsonWithCheck, readArchiveJson;
import '../safe_path.dart';
import '../temp_files.dart';
import '../zip_stream.dart';
import '../ar_text.dart';
import '../long_dir.dart';
import 'other/other_forms.dart' show OtherStore;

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

  /// أسماء ونماذج وإعدادات أحدث في الجهاز الآخر أُخذت، وما حُذف هناك فحُذف هنا.
  final renamed = <String>[], removed = <String>[];

  /// تغيّر شيء يحتاج حفظاً.
  bool get any => years + sections + folders + docs + updated + units + files > 0 || renamed.isNotEmpty || removed.isNotEmpty || changedFolders.isNotEmpty;
  final changedFolders = <ArchiveFolder>{};

  /// أقسام خرجت منها أضابير: سجلاتها تُكتب من جديد.
  final leftSections = <ArchiveSection>{};

  /// ما اختاره المستخدم ولم يمكن، بسببه.
  final kept = <String>[];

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
      if (renamed.isNotEmpty) 'تحديث: ${renamed.toSet().join('، ')}',
      if (removed.isNotEmpty) 'حُذف كما في الجهاز الآخر: ${removed.join('، ')}',
    ];
    return '${p.isEmpty ? 'لا يوجد جديد (الأرشيف مطابق)' : 'أُضيف: ${p.join('، ')}'}${kept.isEmpty ? '' : '. ${kept.join('، ')}'}';
  }
}

/// ما اختاره المستخدم في شاشة المقارنة. المفتاح: «doc:معرّف الوثيقة في الوارد»، وكذلك folder وsection وyear.
class MergeChoice {
  const MergeChoice({this.skip = const {}, this.force = const {}, this.settings = true});

  /// [skip]: مما سيُضاف أو يُحدَّث ولا يريده. [force]: المختلف الذي اختار فيه الوارد بدل الموجود.
  final Set<String> skip, force;

  /// المرجع والوحدات والنماذج الناقصة أيضاً.
  final bool settings;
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
/// [sync]: مزامنة تلقائية بين جهازين (لا استعادة نسخة): ما حُذف نهائياً هنا لا يعود، وما حُذف هناك يُحذف هنا.
Future<MergeReport> mergeArchivePackage(ArchiveStore s, File file, {Set<String>? folders, bool sync = false, MergeChoice choice = const MergeChoice()}) async {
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

    final rep = await mergeArchiveData(s, folders == null ? j : pickArchiveJson(j, folders), entry, whole: folders == null, sync: sync, choice: choice);
    // «نماذج أخرى» منعزلة: بياناتها وحدها، ولا تمس ما فوق
    if (folders == null && choice.settings) {
      final o = await OtherStore.mergePackage(s.root, entry);
      if (o != null && o.any) rep.renamed.add('النماذج الأخرى (${counted(o.forms + o.entries + o.changed, 'تغيير')})');
    }
    return rep;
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
Future<MergeReport> mergeArchiveData(ArchiveStore s, Map<String, dynamic> j, Uint8List? Function(String rel) entry, {bool whole = true, bool sync = false, MergeChoice choice = const MergeChoice()}) async {
  // كل حساب أرشيفه: حزمة أرشيف حساب ثاني (شخص ثاني، شغله ومرجعه غير) ما تندمج أبداً حتى ما يتداخل الشغل
  final mine = '${s.extra['ownerUid'] ?? ''}', theirs = '${(j['extra'] as Map?)?['ownerUid'] ?? ''}';
  if (mine.isNotEmpty && theirs.isNotEmpty && mine != theirs) {
    throw ForeignArchiveError('${(j['extra'] as Map?)?['ownerEmail'] ?? ''}');
  }
  s.mergedNow = true;
  final rep = MergeReport();
  final sep = Platform.pathSeparator;
  stampChanges(s); // أوقات ما هنا قبل المقارنة
  final theirStamps = whole ? stampsOf(j['extra']) : <String, Stamp>{}, had = tracked(s).keys.toSet();
  final gone = _Gone(s, j, theirStamps, on: sync);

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
    final local = s.years.where((l) => l.year == y.year).firstOrNull ?? s.years.where((l) => l.id == y.id).firstOrNull;
    if (local != null) {
      yearMap[y.id] = local.id;
    } else if (gone.year(y.id) || choice.skip.contains('year:${y.id}')) {
      continue;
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
    } else if (gone.section(sec.id) || choice.skip.contains('section:${sec.id}') || !s.years.any((y) => y.id == yid)) {
      continue;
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
      // اسمها وقسمها كما في الوارد، باختيار المستخدم
      if (choice.force.contains('folder:${f.id}')) {
        final to = sec.yearId == s.sectionOf(local).yearId ? sec : s.sectionOf(local);
        if (local.name != f.name || to.id != local.sectionId) {
          final old = s.sectionOf(local).name;
          rep.leftSections.add(s.sectionOf(local));
          try {
            await s.renameFolder(local, f.name, local.number, section: to);
            renameFolderRef(s, old, local.number, local.name, local.number);
            rep.changedFolders.add(local);
            rep.renamed.add('أسماء الأضابير وأقسامها');
          } on StateError {
            rep.kept.add('«${local.name}» بقيت باسمها: الاسم «${f.name}» مستخدم لغيرها');
          } on FileSystemException {
            rep.kept.add('«${local.name}» بقيت باسمها: مجلدها مفتوح في برنامج آخر');
          }
        }
      }
    } else if (gone.folder(f.id) || choice.skip.contains('folder:${f.id}')) {
      continue;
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
  // المطابقة بنفس دالة المقارنة ([DocMatcher]) حتى الي تشوفه بالمقارنة هو الي يصير بالضبط.
  final match = DocMatcher(s), folderById = {for (final f in s.folders) f.id: f}, yearOfSec = {for (final x in s.sections) x.id: x.yearId};
  final matched = <String>{}, sums = sumsIn(j);
  for (final x in (j['docs'] as List? ?? [])) {
    final d = ArchiveDoc.fromJson(Map<String, dynamic>.from(x));
    final fid = folderMap[d.folderId] ?? d.folderId;
    final folder = folderById[fid];
    if (folder == null) continue;
    final local = match.find(d, yearOfSec[folder.sectionId], matched), key = 'doc:${d.id}', forced = choice.force.contains(key);
    if (local != null) matched.add(local.id);
    if (choice.skip.contains(key)) continue;
    final incomingPages = [...d.pages];
    if (local == null) {
      if (gone.doc(d)) continue;
      // استعادة وثيقة حُذفت نهائياً: أحدث من حذفها، فلا يعيد الجهاز الآخر حذفها
      if (gone.docs.containsKey(d.id)) {
        d.editedAt = DateTime.now();
        s.extra['goneDocs'] = {...goneDocsOf(s.extra)}..remove(d.id);
      }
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
    if (local.id != d.id) s.extra['sameDocs'] = {...sameDocsOf(s.extra), d.id: local.id};
    final newer = incomingNewer(local, d), fields = newer || forced;
    // صور الكتاب تجتمع من الجهازين مهما كان الأحدث: مرفق أُضيف هنا وتعديل هناك لا يلغي أحدهما الآخر
    final pages = fields || sync ? unionPages(s, local, d, sums, newer: fields) : null;
    if (!fields && !(pages?.changes ?? false)) continue;
    if (docChanges(local, d, localFolder: s.folderOf(local).number, inFolder: folder.number, pages: pages).isEmpty) continue;
    final was = s.folderOf(local), wasApproved = local.status == DocStatus.approved;
    if (fields) {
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
      ..returnedAt = d.returnedAt
      ..deletedAt = d.deletedAt
      ..folderId = fid;
    local.doubts
      ..clear()
      ..addAll(d.doubts);
    local.okDups.addAll(d.okDups);
    if (!newer) {
      // اختار الوارد الأقدم: يصير هو الأحدث، فلا تعيده المزامنة إلى ما كان
      final now = DateTime.now();
      local.editedAt = now;
      if (local.isDeleted) local.deletedAt = now;
      if (wasApproved && local.status != DocStatus.approved) local.returnedAt = now;
    }
    }
    if (pages != null && pages.changes) {
      final left = [...local.pages], mine = [...pages.mine], next = <String>[];
      var lost = false;
      for (final x in pages.out) {
        final at = mine.indexOf(x);
        if (at >= 0) {
          mine.removeAt(at);
          next.add(left.removeAt(at));
          continue;
        }
        final i = pages.theirs.indexOf(x), b = i < 0 ? null : entry(incomingPages[i]);
        if (b == null || b.isEmpty) {
          lost = true; // صورتها ليست في الحزمة: تبقى صور هذا الجهاز كما هي
          break;
        }
        final name = incomingPages[i].split(RegExp(r'[\\/]')).last, dot = name.lastIndexOf('.');
        next.add(await s.stageBytes(b, dot < 0 ? '.jpg' : name.substring(dot)));
      }
      if (!lost) {
        local.pages
          ..clear()
          ..addAll(next);
        local.was
          ..clear()
          ..addAll(pages.was);
        if (left.isNotEmpty) s.dropPages(left);
      }
      await s.place(local);
    } else if (pages == null && incomingPages.length > local.pages.length) {
      // إصدار قديم بلا بصمات: الزائد في الوارد مرفق أُضيف هناك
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
  // المرجع (وسجل العمليات)
  if (!choice.settings) return rep;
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
  if (whole) {
    await _takeNewer(s, j, theirStamps, entry, rep, missingOnly: !sync);
    if (sync) await _applyGone(s, j, theirStamps, rep);
    alignStamps(s, theirStamps, had);
    // أخذ جزءاً من مشروع آخر: لا يُربطان، وإلا أكملت المزامنة ما تركه
    if (!sync && (choice.skip.isNotEmpty || choice.force.isNotEmpty)) return rep;
    // مشروعان بدآ منفصلين ودُمجا: هوية واحدة للمزامنة (الأصغر، فيتفق الجهازان مهما كان ترتيب الدمج)
    final a = syncIdOf(s), b = syncIdIn(j['extra']);
    if (a.isNotEmpty && b.isNotEmpty && a != b) s.extra['syncId'] = a.compareTo(b) < 0 ? a : b;
  }
  return rep;
}

/// ما حُذف نهائياً هنا ولم يتغير بعد حذفه في الجهاز الآخر: لا يعود بالمزامنة.
class _Gone {
  _Gone(ArchiveStore s, this.j, this.theirs, {required this.on})
      : mine = stampsOf(s.extra),
        docs = goneDocsOf(s.extra);
  final Map<String, dynamic> j;
  final Map<String, Stamp> theirs, mine;
  final Map<String, String> docs;
  final bool on;

  bool doc(ArchiveDoc d) => on && docs[d.id] != null && stampTime(lastOf(d)).compareTo(docs[d.id]!) <= 0;
  bool _is(String key) {
    final m = mine[key];
    return on && m != null && m.hash.isEmpty && (theirs[key]?.at ?? '').compareTo(m.at) < 0;
  }

  List<Map> _in(String k, String by, String id) => [for (final x in j[k] as List? ?? const []) if ((x as Map)[by] == id) x];
  bool folder(String id) => _is('fol:$id') && _in('docs', 'folderId', id).every((d) => doc(ArchiveDoc.fromJson(Map<String, dynamic>.from(d))));
  bool section(String id) => _is('sec:$id') && _in('folders', 'sectionId', id).every((f) => folder('${f['id']}'));
  bool year(String id) => _is('year:$id') && _in('sections', 'yearId', id).every((x) => section('${x['id']}'));
}

/// [missingOnly]: دمج حزمة يدوي: ما لا وجود له هنا فقط، والموجود يبقى كما تعرضه المقارنة.
/// الأسماء والنماذج والإعدادات التي تغيّرت في الجهاز الآخر بعد آخر تغيير لها هنا: تؤخذ. ما لا يمكن (رقم مستعمل مثلاً) يبقى.
Future<void> _takeNewer(ArchiveStore s, Map<String, dynamic> j, Map<String, Stamp> theirs, Uint8List? Function(String) entry, MergeReport rep, {required bool missingOnly}) async {
  final inc = trackedOf(j), mine = tracked(s), e = s.extra, ie = Map<String, dynamic>.from(j['extra'] as Map? ?? {});
  Map m(Object? x) => x is Map ? x : const {};
  Map? byId(String list, String id) => [for (final x in j[list] as List? ?? const []) if ((x as Map)['id'] == id) x].firstOrNull;
  var forms = false;
  bool newer(String key) {
    final t = theirs[key], l = stampOf(e, key);
    if (t == null || t.hash == (l?.hash ?? '')) return false;
    // غير موجود هنا أصلاً، أو هنا النموذج الجاهز الذي لم يغيّره أحد وهناك نموذج اختاره المستخدم
    if (missingOnly) return l == null;
    if (l == null || (l.at.isEmpty && isBuiltinForm(mine[key] ?? '') && !isBuiltinForm(inc[key] ?? '') && inc.containsKey(key))) return true;
    return t.at.isNotEmpty && t.at.compareTo(l.at) > 0;
  }

  Future<void> take(String key, String label, Future<bool> Function() f, {bool onForms = true}) async {
    if (!newer(key)) return;
    final was = tracked(s)[key];
    try {
      if (!await f()) return;
    } on StateError {
      return; // الاسم أو الرقم مستعمل هنا لغيره
    } on FileSystemException {
      return; // ملف مفتوح: يبقى القديم ويُعاد في المزامنة القادمة
    }
    adoptStamp(s, key, theirs[key]!.at);
    if (tracked(s)[key] == was) return;
    rep.renamed.add(label);
    if (onForms) forms = true;
  }

  /// ملف نموذج من الحزمة إلى مكانه، والموجود المختلف يبقى باسم مؤرخ.
  Future<String?> file(String from) async {
    final rel = _insidePath(from), data = rel.isEmpty ? null : entry(from);
    if (data == null) return null;
    final f = File('${s.root.path}${Platform.pathSeparator}$rel');
    if (await f.exists()) {
      if (ArchiveStore.sumOf(await f.readAsBytes()) == ArchiveStore.sumOf(data)) return rel;
      await f.rename('${f.path}.${DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-')}.قديم');
    }
    await f.parent.create(recursive: true);
    await f.writeAsBytes(data, flush: true);
    return rel;
  }

  Future<Map<String, dynamic>?> tpl(Object? x) async {
    final t = TemplateMap.fromJson(Map<String, dynamic>.from(x as Map));
    if (t.file.isNotEmpty && t.file != ArchiveStore.noGradeMark) {
      final rel = await file(t.file);
      if (rel == null) return null;
      t.file = rel;
    }
    return t.toJson();
  }

  for (final y in s.years.toList()) {
    final x = byId('years', y.id);
    if (x != null) await take('year:${y.id}', 'السنوات', () async => s.renameYear(y, x['year'] as int).then((_) => true));
  }
  for (final sec in s.sections.toList()) {
    final x = byId('sections', sec.id);
    if (x != null) await take('sec:${sec.id}', 'أسماء الأقسام', () async => s.renameSection(sec, '${x['name']}').then((_) => true));
  }
  for (final f in s.folders.toList()) {
    final x = byId('folders', f.id);
    if (x == null) continue;
    await take('fol:${f.id}', 'أسماء الأضابير وأرقامها', () async {
      final to = s.sections.where((c) => c.id == x['sectionId'] && c.yearId == s.sectionOf(f).yearId).firstOrNull;
      await s.renameFolder(f, '${x['name']}', '${x['number']}', section: to);
      return true;
    });
    await take('ft:${f.id}', 'النماذج', () async {
      final t = inc.containsKey('ft:${f.id}') ? await tpl(x['template']) : TemplateMap().toJson();
      if (t == null) return false;
      f.template = TemplateMap.fromJson(t);
      return true;
    });
  }
  for (final u in s.units) {
    final x = byId('units', u.id);
    if (x == null) continue;
    await take('unit:${u.id}', 'المرجع', () async {
      u.name = '${x['name']}'; // رموزها اتحاد ما في الجهازين (دُمجت قبل هذا)
      return true;
    }, onForms: false);
  }
  await take('own', 'اسم الوحدة', () async {
    s.ownUnit = '${j['ownUnit'] ?? ''}';
    return true;
  });
  await take('parts', 'المرجع', () async {
    s.fileRefParts = (j['fileRefParts'] as num?)?.toInt() ?? 2;
    return true;
  }, onForms: false);
  await take('formation', 'التشكيل', () async {
    inc.containsKey('formation') ? e['formation'] = ie['formation'] : e.remove('formation');
    return true;
  });
  for (final (name, pre, label, onForms) in [('yearUnits', 'yu', 'اسم الوحدة', true), ('oldYears', 'oy', 'السنوات القديمة', false), ('sectionKeys', 'key', 'المرجع', false), ('folderRefs', 'ref', 'المرجع', false)]) {
    for (final k in {...m(e[name]).keys, ...m(ie[name]).keys}) {
      await take('$pre:$k', label, () async {
        final now = {...m(e[name])};
        // القسم نفسه مكتوب هنا بشكل آخر («الادارة/الإدارة»): دُمج معه
        if (!now.containsKey(k) && now.keys.any((x) => arabicKey('$x') == arabicKey('$k'))) return false;
        if (!inc.containsKey('$pre:$k')) {
          now.remove(k);
        } else if (pre == 'ref') {
          // قائمة أضابير القسم: الأسماء من الأحدث، وما أُضيف هنا وحده يبقى
          final names = {for (final r in m(ie[name])[k] as List? ?? const []) numberKey('${(r as Map)['number'] ?? ''}'): '${r['name'] ?? ''}'};
          now[k] = [for (final r in now[k] as List? ?? const []) {'name': names[numberKey('${(r as Map)['number'] ?? ''}')] ?? '${r['name'] ?? ''}', 'number': '${r['number'] ?? ''}'}];
        } else {
          now[k] = m(ie[name])[k];
        }
        e[name] = now;
        return true;
      }, onForms: onForms);
    }
  }
  for (final (name, pre) in [('gradeTemplates', 'grade'), ('bookTemplates', 'book')]) {
    for (final k in {...m(e[name]).keys, ...m(ie[name]).keys}) {
      await take('$pre:$k', 'النماذج', () async {
        final now = {...m(e[name])};
        if (inc.containsKey('$pre:$k')) {
          final t = await tpl(m(ie[name])[k]);
          if (t == null) return false;
          now[k] = t;
        } else {
          now.remove(k);
        }
        e[name] = now;
        return true;
      });
    }
  }
  final yg = m(e['yearGradeTemplates']), iyg = m(ie['yearGradeTemplates']);
  for (final y in {...yg.keys, ...iyg.keys}) {
    for (final g in {...m(yg[y]).keys, ...m(iyg[y]).keys}) {
      await take('yg:$y:$g', 'النماذج', () async {
        final all = {...m(e['yearGradeTemplates'])}, now = {...m(all[y])};
        if (inc.containsKey('yg:$y:$g')) {
          final t = await tpl(m(iyg[y])[g]);
          if (t == null) return false;
          now[g] = t;
        } else {
          now.remove(g);
        }
        now.isEmpty ? all.remove(y) : all[y] = now;
        e['yearGradeTemplates'] = all;
        return true;
      });
    }
  }
  for (final k in {...m(e['indexTemplates']).keys, ...m(ie['indexTemplates']).keys}) {
    await take('index:$k', 'النماذج', () async {
      final now = {...m(e['indexTemplates'])}, maps = {...m(e['indexMaps'])}..remove(k);
      if (inc.containsKey('index:$k')) {
        final rel = await file('${m(ie['indexTemplates'])[k]}');
        if (rel == null) return false;
        now[k] = rel;
        if (m(ie['indexMaps'])[k] != null) maps[k] = m(ie['indexMaps'])[k];
      } else {
        now.remove(k);
      }
      e['indexTemplates'] = now;
      e['indexMaps'] = maps;
      return true;
    });
  }
  await take('cover', 'النماذج', () async {
    if (inc.containsKey('cover')) {
      final rel = await file('${ie['coverTemplate']}');
      if (rel == null) return false;
      e['coverTemplate'] = rel;
      ie['coverLines'] is Map ? e['coverLines'] = ie['coverLines'] : e.remove('coverLines');
    } else {
      e
        ..remove('coverTemplate')
        ..remove('coverLines');
    }
    return true;
  });
  if (forms) rep.changedFolders.addAll(s.folders);
}

/// ما حُذف نهائياً في الجهاز الآخر: الوثيقة تذهب هنا إلى السلة (30 يوماً)، والإضبارة والقسم والسنة تُحذف إذا خلت من أي وثيقة.
Future<void> _applyGone(ArchiveStore s, Map<String, dynamic> j, Map<String, Stamp> theirs, MergeReport rep) async {
  final docs = goneDocsOf(j['extra']);
  var n = 0;
  for (final d in s.docs) {
    final t = docs[d.id];
    if (t == null || d.isDeleted || stampTime(lastOf(d)).compareTo(t) >= 0) continue;
    d.deletedAt = DateTime.parse(t).toLocal();
    rep.changedFolders.add(s.folderOf(d));
    n++;
  }
  if (n > 0) rep.removed.add('${counted(n, 'وثيقة')} (إلى السلة)');
  final mine = stampsOf(s.extra);
  bool gone(String key) => theirs[key]?.hash == '' && theirs[key]!.at.compareTo(mine[key]?.at ?? '') > 0;
  final used = {for (final d in s.docs) d.folderId};
  final fs = [for (final f in s.folders) if (gone('fol:${f.id}') && !used.contains(f.id)) f];
  final left = {for (final f in s.folders) if (!fs.contains(f)) f.sectionId};
  final secs = [for (final x in s.sections) if (gone('sec:${x.id}') && !left.contains(x.id)) x];
  if (fs.isNotEmpty || secs.isNotEmpty) {
    await removeFromArchive(s, folders: fs, sections: secs);
    rep.changedFolders.removeAll(fs);
    if (fs.isNotEmpty) rep.removed.add(counted(fs.length, 'إضبارة'));
    if (secs.isNotEmpty) rep.removed.add(counted(secs.length, 'قسم'));
  }
  for (final y in s.years.toList()) {
    if (!gone('year:${y.id}') || s.sections.any((x) => x.yearId == y.id)) continue;
    await removeFromArchive(s, year: y);
    rep.removed.add('سنة ${y.year}');
  }
  for (final k in [for (final e in theirs.entries) if (e.value.hash.isEmpty) e.key]) {
    if (k.startsWith('unit:') && gone(k)) s.units.removeWhere((u) => 'unit:${u.id}' == k);
  }
}

/// حزمة كاملة إلى مكان فارغ: كل ملفاتها كما هي (حتى ما وضعه المستخدم بنفسه)، وبكل إعداداتها وهويتها.
Future<void> unpackArchive(File zip, Directory to) async {
  final from = zip.path, root = to.path, sep = Platform.pathSeparator;
  await Isolate.run(() {
    final z = ZipFileReader.open(File(from));
    try {
      if (z.find(_dbEntry) == null) throw const FormatException('هذا الملف ليس حزمة أرشيف من نيكسا');
      for (final x in z.items) {
        if (x.name.endsWith('/') || !isInsidePath(x.name) || !inArchivePackage(x.name)) continue;
        final f = File('$root$sep${localPath(x.name)}');
        f.parent.createSync(recursive: true);
        try {
          z.extract(x, f);
        } on FormatException {
          if (x.name == _dbEntry) rethrow; // صورة تالفة في الحزمة: الباقي يُنقل
        }
      }
    } finally {
      z.close();
    }
  });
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
  Future<String> form(String from) async {
    final data = entry(from), rel = _insidePath(from);
    if (rel.isEmpty || data == null) return rel;
    final at = await freeFormPath(s, rel, data);
    await write(at, data);
    return at;
  }

  // نماذج الأصناف والفهرس: الناقص ينجاب وياه ملفه
  final gt = Map<String, dynamic>.from(e['gradeTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['gradeTemplates'] as Map? ?? {}).entries) {
    if (gt.containsKey(x.key)) continue;
    final m = TemplateMap.fromJson(Map<String, dynamic>.from(x.value as Map));
    final rel = await form(m.file);
    m.file = rel;
    gt[x.key] = m.toJson();
  }
  e['gradeTemplates'] = gt;
  final it = Map<String, dynamic>.from(e['indexTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['indexTemplates'] as Map? ?? {}).entries) {
    if (it.containsKey(x.key)) continue;
    final rel = await form('${x.value}');
    it[x.key] = rel;
    // وربطه كما اختاره المستخدم هناك
    final im = (inc['indexMaps'] as Map?)?[x.key];
    if (im != null) e['indexMaps'] = {...((e['indexMaps'] as Map?) ?? const {}), x.key: im};
  }
  e['indexTemplates'] = it;
  // نماذج سجل أرقام الكتب (الصادرة/الواردة): الناقص ينجاب وياه ملفه
  final bt = Map<String, dynamic>.from(e['bookTemplates'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['bookTemplates'] as Map? ?? {}).entries) {
    if (bt.containsKey(x.key)) continue;
    final m = TemplateMap.fromJson(Map<String, dynamic>.from(x.value as Map));
    final rel = await form(m.file);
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
  // السجلات الأصلية للسنوات القديمة والنماذج الممتلئة: نسخها مع أضابيرها
  final orig = Map<String, dynamic>.from(e['originals'] as Map? ?? {});
  for (final x in Map<String, dynamic>.from(inc['originals'] as Map? ?? {}).entries) {
    if (x.value is! List || !s.folders.any((f) => f.id == x.key)) continue;
    final list = {for (final r in orig[x.key] as List? ?? const []) '$r'};
    for (final r in x.value as List) {
      final rel = _insidePath('$r'), slash = rel.replaceAll(r'\', '/');
      if (rel.isEmpty || list.contains(slash)) continue;
      // قد يكون وصل قبل قليل لأنه نموذج الإضبارة نفسه
      if (await write(rel, entry('$r')) || await File('${s.root.path}${Platform.pathSeparator}$rel').exists()) list.add(slash);
    }
    if (list.isNotEmpty) orig[x.key] = list.toList();
  }
  if (orig.isNotEmpty) e['originals'] = orig;
}
