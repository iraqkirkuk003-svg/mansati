import 'archive_stamp.dart' show lastOf;
import 'archive_store.dart';
import 'archive_text.dart';

/// حالة شي بالمقارنة بين الأرشيف الموجود والجاي (من جهاز ثاني).
enum DiffStatus {
  /// موجود بالجاي بس: ينضاف
  add,

  /// نفس الشي بالجهتين
  same,

  /// نفس الوثيقة والجاية أحدث: تتحدّث هنا
  update,

  /// مختلف بس الموجود يبقى (أحدث، أو الاسم/القسم مختلف)
  keep,

  /// بالجاي بس ما ينضاف (وين يروح غير معروف)
  skip,

  /// موجود هنا بس: يبقى بالدمج، وبالتبديل يروح (ينحفظ بالنسخة القديمة)
  localOnly,
}

extension DiffStatusText on DiffStatus {
  String get label => switch (this) {
        DiffStatus.add => 'سيُضاف',
        DiffStatus.same => 'مطابق',
        DiffStatus.update => 'سيُحدَّث',
        DiffStatus.keep => 'مختلف (يبقى الموجود)',
        DiffStatus.skip => 'لن يُضاف',
        DiffStatus.localOnly => 'هنا فقط',
      };
}

class DiffNode {
  DiffNode(this.level, this.title, this.status, {List<String>? notes}) : notes = notes ?? [];
  final String level; // year, section, folder, doc
  final String title;
  DiffStatus status;
  final List<String> notes;
  final children = <DiffNode>[];

  /// كل الوثائق تحته (لعدّ الحالات)
  Iterable<DiffNode> get docs sync* {
    if (level == 'doc') yield this;
    for (final c in children) {
      yield* c.docs;
    }
  }
}

class ArchiveDiff {
  final years = <DiffNode>[];
  final counts = <String, Map<DiffStatus, int>>{
    for (final l in ['year', 'section', 'folder', 'doc']) l: {for (final s in DiffStatus.values) s: 0},
  };
  int count(String level, DiffStatus s) => counts[level]![s]!;
  bool get identical =>
      counts.values.every((m) => m[DiffStatus.add] == 0 && m[DiffStatus.update] == 0 && m[DiffStatus.keep] == 0 && m[DiffStatus.skip] == 0) &&
      counts.values.every((m) => m[DiffStatus.localOnly] == 0);
}

/// مفتاح «نفس الكتاب» بين جهازين: النوع + الرقم + التاريخ (بنفس السنة). بدون رقم = ما ينطابق بالمفتاح.
String? docKey(ArchiveDoc d) {
  final n = numberKey(d.number);
  if (n.isEmpty || d.date.trim().isEmpty) return null;
  return '${d.kind.key}|$n|${normalizeDate(d.date).isEmpty ? d.date.trim() : normalizeDate(d.date)}';
}

/// يلگه الوثيقة المحلية المطابقة لوثيقة جاية: بالمعرّف، وإلا بالمفتاح (الكتاب نفسه كُتب في الجهازين) بنفس السنة.
/// [yearOfLocal] يرجع سنة وثيقة محلية. [usedIds] وثائق محلية انطابقت (ما تنطابق مرتين).
/// [among]: المحلية الي تنفع للمطابقة بالمفتاح (بالدمج: الي جانت موجودة قبل ما يبدي، مو الي انضافت بنفس الدمج).
ArchiveDoc? matchLocalDoc(ArchiveStore s, ArchiveDoc d, String? localYearId, {Set<String>? usedIds, Set<String>? among}) {
  final byId = s.docs.where((l) => l.id == d.id).firstOrNull;
  if (byId != null) return byId;
  final k = docKey(d);
  if (k == null || localYearId == null) return null;
  for (final l in s.docs) {
    if (usedIds != null && usedIds.contains(l.id)) continue;
    if (among != null && !among.contains(l.id)) continue;
    if (docKey(l) != k) continue;
    final f = s.folders.where((f) => f.id == l.folderId).firstOrNull;
    if (f == null) continue;
    final sec = s.sections.where((x) => x.id == f.sectionId).firstOrNull;
    if (sec?.yearId == localYearId) return l;
  }
  return null;
}

/// الجاية أحدث من المحلية؟ (نفس قاعدة الدمج: المعتمدة تغلب الجديدة، وإلا الأحدث بالوقت)
bool incomingNewer(ArchiveDoc local, ArchiveDoc d) {
  // آخر شي صار للوثيقة: حذف، اعتماد، أو تعديل حقولها (التعديل بعد الاعتماد هم ينتقل)
  if (local.status == d.status) return lastOf(d).isAfter(lastOf(local));
  // مرحّلة هنا وغير مرحّلة هناك (أو بالعكس): المرحّلة تغلب، إلا إذا أُرجعت الأخرى للمراجعة بعد ترحيلها، أو حُذفت بعدها.
  // نفس الحكم من الجهتين، فيتفق الجهازان
  final a = d.status == DocStatus.approved ? d : local, p = d.status == DocStatus.approved ? local : d;
  final back = p.returnedAt?.isAfter(a.approvedAt ?? a.createdAt) ?? false;
  final pendingWins = back || (p.isDeleted || a.isDeleted) && lastOf(p).isAfter(lastOf(a));
  return identical(a, d) ? !pendingWins : pendingWins;
}

String _docTitle(ArchiveDoc d) =>
    '${d.kind.label} ${d.number.isEmpty ? 'بدون رقم' : showNumber(d.number)}${d.date.isEmpty ? '' : ' • ${d.date}'}${d.isDeleted ? ' (محذوفة)' : ''}';

/// الفروقات بين وثيقتين (القديم ← الجديد)، بالحقول الي تبين بالنماذج.
List<String> docChanges(ArchiveDoc local, ArchiveDoc d, {String? localFolder, String? inFolder}) {
  String st(ArchiveDoc x) => x.isDeleted ? 'محذوفة' : (x.status == DocStatus.approved ? 'مرحّلة' : 'جديدة');
  return [
    if (local.kind != d.kind) 'النوع: ${local.kind.label} ← ${d.kind.label}',
    if (numberKey(local.number) != numberKey(d.number)) 'الرقم: ${showNumber(local.number)} ← ${showNumber(d.number)}',
    if (local.date != d.date) 'التاريخ: ${local.date} ← ${d.date}',
    if (local.subject.trim() != d.subject.trim()) 'الموضوع: «${local.subject}» ← «${d.subject}»',
    if (arabicKey(local.unit) != arabicKey(d.unit)) 'الوحدة: «${local.unit}» ← «${d.unit}»',
    if (numberKey(local.fileRef) != numberKey(d.fileRef)) 'رقم الإضبارة: ${showNumber(local.fileRef)} ← ${showNumber(d.fileRef)}',
    if ((local.grade.isEmpty ? 'ج' : local.grade) != (d.grade.isEmpty ? 'ج' : d.grade)) 'الصنف: ${local.grade} ← ${d.grade}',
    if (numberKey(local.inRef) != numberKey(d.inRef)) 'رقم الوارد: ${showNumber(local.inRef)} ← ${showNumber(d.inRef)}',
    if (local.series != d.series) 'السلسلة: «${ArchiveStore.seriesLabel(local.series)}» ← «${ArchiveStore.seriesLabel(d.series)}»',
    if (st(local) != st(d)) 'الحالة: ${st(local)} ← ${st(d)}',
    if (d.pages.length > local.pages.length) 'صفحات زائدة في الوارد: ${d.pages.length - local.pages.length}',
    if (localFolder != null && inFolder != null && localFolder != inFolder) 'الإضبارة: $localFolder ← $inFolder',
  ];
}

/// يقارن الأرشيف الموجود [s] ويه أرشيف جاي (محتوى archive.json من الحزمة أو المجلد) **بدون ما يغيّر شي**،
/// بنفس قواعد [mergeArchiveZip] بالضبط: السنوات بالرقم، الأقسام بالاسم داخل السنة، الاضابير برقمها
/// داخل السنة، الوثائق بالمعرّف أو بالنوع والرقم والتاريخ. ويبين الي موجود هنا بس.
ArchiveDiff planMerge(ArchiveStore s, Map<String, dynamic> j) {
  final diff = ArchiveDiff();
  void inc(String level, DiffStatus st) => diff.counts[level]![st] = diff.counts[level]![st]! + 1;

  final inYears = [for (final x in (j['years'] as List? ?? [])) ArchiveYear.fromJson(Map<String, dynamic>.from(x))];
  final inSecs = [for (final x in (j['sections'] as List? ?? [])) ArchiveSection.fromJson(Map<String, dynamic>.from(x))];
  final inFolders = [for (final x in (j['folders'] as List? ?? [])) ArchiveFolder.fromJson(Map<String, dynamic>.from(x))];
  final inDocs = [for (final x in (j['docs'] as List? ?? [])) ArchiveDoc.fromJson(Map<String, dynamic>.from(x))];

  // ── السنوات ──
  final yearNode = <String, DiffNode>{}; // id الجاي ← عقدة
  final yearLocal = <String, String?>{}; // id الجاي ← id المحلي (null = جديدة)
  for (final y in inYears) {
    final local = s.years.where((l) => l.year == y.year).firstOrNull ?? s.years.where((l) => l.id == y.id).firstOrNull;
    final n = DiffNode('year', 'سنة ${y.year}', local == null ? DiffStatus.add : (local.year == y.year ? DiffStatus.same : DiffStatus.keep));
    if (n.status == DiffStatus.keep) n.notes.add('هنا سنة ${local!.year}: تبقى ${local.year}');
    inc('year', n.status);
    yearNode[y.id] = n;
    yearLocal[y.id] = local?.id;
    diff.years.add(n);
  }
  // ── الأقسام ──
  final secNode = <String, DiffNode>{};
  final secLocal = <String, ArchiveSection?>{};
  final secYearLocal = <String, String?>{}; // سنة القسم المحلية
  for (final sec in inSecs) {
    final yNode = yearNode[sec.yearId];
    if (yNode == null) continue;
    final yid = yearLocal[sec.yearId];
    // نفس الدمج: بالاسم داخل السنة، وإلا بالمعرّف (حتى لو السنة جديدة)
    final local = (yid == null ? null : s.sections.where((l) => l.yearId == yid && arabicKey(l.name) == arabicKey(sec.name)).firstOrNull) ??
        s.sections.where((l) => l.id == sec.id).firstOrNull;
    final n = DiffNode('section', 'قسم «${sec.name}»', local == null ? DiffStatus.add : DiffStatus.same);
    if (local != null && local.name != sec.name) n.notes.add('الاسم هنا «${local.name}»');
    inc('section', n.status);
    secNode[sec.id] = n;
    secLocal[sec.id] = local;
    secYearLocal[sec.id] = local?.yearId ?? yid;
    yNode.children.add(n);
  }
  // ── الاضابير ──
  final folderNode = <String, DiffNode>{};
  final folderLocal = <String, ArchiveFolder?>{};
  final folderYearLocal = <String, String?>{};
  for (final f in inFolders) {
    final sNode = secNode[f.sectionId];
    if (sNode == null) {
      // قسمها مو بالحزمة: الدمج يتركها
      inc('folder', DiffStatus.skip);
      continue;
    }
    final yid = secYearLocal[f.sectionId];
    // نفس الدمج: برقمها داخل السنة، وإلا بالمعرّف
    final local = (yid == null ? null : s.foldersOfYear(yid).where((l) => numberKey(l.number) == numberKey(f.number)).firstOrNull) ??
        s.folders.where((l) => l.id == f.id).firstOrNull;
    final n = DiffNode('folder', 'إضبارة «${f.name}» ${showNumber(f.number)}', local == null ? DiffStatus.add : DiffStatus.same);
    if (local != null) {
      if (arabicKey(local.name) != arabicKey(f.name)) {
        n.status = DiffStatus.keep;
        n.notes.add('اسمها هنا «${local.name}»: يبقى «${local.name}»');
      }
      final ls = s.sections.where((x) => x.id == local.sectionId).firstOrNull;
      final want = secLocal[f.sectionId];
      if (ls != null && (want == null || want.id != ls.id)) {
        n.status = DiffStatus.keep;
        n.notes.add('هنا في قسم «${ls.name}»: تبقى في قسمها');
      }
    }
    inc('folder', n.status);
    folderNode[f.id] = n;
    folderLocal[f.id] = local;
    folderYearLocal[f.id] = local == null ? yid : s.sections.where((x) => x.id == local.sectionId).firstOrNull?.yearId ?? yid;
    sNode.children.add(n);
  }
  // ── الوثائق ──
  final matched = <String>{};
  for (final d in inDocs) {
    final fNode = folderNode[d.folderId];
    if (fNode == null) {
      inc('doc', DiffStatus.skip);
      continue;
    }
    final yid = folderYearLocal[d.folderId];
    final local = matchLocalDoc(s, d, yid, usedIds: matched);
    final DiffNode n;
    if (local == null) {
      n = DiffNode('doc', _docTitle(d), DiffStatus.add, notes: [if (d.subject.isNotEmpty) d.subject]);
    } else {
      matched.add(local.id);
      final lf = s.folders.where((x) => x.id == local.folderId).firstOrNull;
      final ch = docChanges(local, d, localFolder: lf?.number, inFolder: (folderLocal[d.folderId] ?? inFolders.firstWhere((x) => x.id == d.folderId)).number);
      if (ch.isEmpty) {
        n = DiffNode('doc', _docTitle(d), DiffStatus.same);
      } else if (incomingNewer(local, d)) {
        n = DiffNode('doc', _docTitle(d), DiffStatus.update, notes: ch);
      } else {
        n = DiffNode('doc', _docTitle(d), DiffStatus.keep, notes: ['الموجودة هنا أحدث: تبقى', ...ch.map((c) => '(في الوارد) $c')]);
      }
      if (local.id != d.id) n.notes.add('الكتاب نفسه كُتب في الجهازين');
    }
    inc('doc', n.status);
    fNode.children.add(n);
  }
  // ── الموجود هنا بس ──
  final inYearNums = {for (final y in inYears) y.year};
  for (final y in s.years) {
    if (!inYearNums.contains(y.year)) {
      final n = DiffNode('year', 'سنة ${y.year}', DiffStatus.localOnly);
      inc('year', DiffStatus.localOnly);
      diff.years.add(n);
    }
  }
  final mappedSecs = {for (final v in secLocal.values) if (v != null) v.id};
  final mappedFolders = {for (final v in folderLocal.values) if (v != null) v.id};
  for (final sec in s.sections) {
    if (mappedSecs.contains(sec.id)) continue;
    inc('section', DiffStatus.localOnly);
  }
  for (final f in s.folders) {
    if (mappedFolders.contains(f.id)) continue;
    inc('folder', DiffStatus.localOnly);
  }
  for (final l in s.docs) {
    if (matched.contains(l.id) || l.isDeleted) continue;
    inc('doc', DiffStatus.localOnly);
  }
  // عقد «هنا بس» تحت الاضابير المطابقة (حتى تبين شنو يبقى/يروح)
  for (final e in folderLocal.entries) {
    final lf = e.value;
    if (lf == null) continue;
    final extra = s.docs.where((l) => l.folderId == lf.id && !l.isDeleted && !matched.contains(l.id)).toList();
    for (final l in extra) {
      folderNode[e.key]!.children.add(DiffNode('doc', _docTitle(l), DiffStatus.localOnly));
    }
  }
  return diff;
}
