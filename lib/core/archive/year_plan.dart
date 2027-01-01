import 'dart:io';

import 'archive_delete.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'folder_refs.dart';

/// خطة إنشاء سنة (أو إكمال سنة موجودة) من سنة سابقة ومن مرجع الأضابير: كل قسم وكل إضبارة، ينتقل أو لا، باسمه ورقمه
/// بعد تعديل المستخدم (طلب عباس 1 يناير 2027). لا يُكتب شيء قبل [applyYearPlan].

enum PlanFrom { year, ref, typed }

class PlanFolder {
  PlanFolder(this.name, this.number, {this.source, this.from = PlanFrom.year, this.on = true, this.exists = false, this.note = ''});
  String name, number;

  /// عدّلها المستخدم في المعاينة (أو كتبها): تُضاف إلى المرجع مثل أي إضبارة يضيفها بيده.
  bool edited = false;

  /// إضبارة السنة السابقة (لنسخ نموذجها الخاص).
  final ArchiveFolder? source;
  final PlanFrom from;
  bool on;

  /// موجودة في السنة المطلوبة من قبل: لا تتغير.
  final bool exists;
  final String note;
  bool get customForm => source != null && source!.template.file.isNotEmpty;
  PlanFolder copy() => PlanFolder(name, number, source: source, from: from, on: on, exists: exists, note: note)..edited = edited;
}

class PlanSection {
  PlanSection(this.name, this.folders, {this.from = PlanFrom.year, this.on = true, this.exists = false});
  String name;
  final List<PlanFolder> folders;
  final PlanFrom from;
  bool on;
  final bool exists;
  PlanSection copy() => PlanSection(name, [for (final f in folders) f.copy()], from: from, on: on, exists: exists);
}

class YearPlan {
  YearPlan(this.year, this.from, this.sections);
  final int year;
  final ArchiveYear? from;
  List<PlanSection> sections;
  List<PlanSection> snapshot() => [for (final s in sections) s.copy()];

  Iterable<PlanFolder> get _taken => [for (final s in sections) if (s.on) for (final f in s.folders) if (f.on && !f.exists) f];
  int get newSections => sections.where((s) => s.on && !s.exists).length;
  int get newFolders => _taken.length;
  int get customForms => _taken.where((f) => f.customForm).length;
  int get leftSections => sections.where((s) => !s.on && !s.exists).length;
  int get leftFolders => [for (final s in sections) for (final f in s.folders) if (!f.exists && !(s.on && f.on)) f].length;
}

/// السنوات التي يمكن النقل منها إلى [year]، الأقرب قبلها أولاً.
List<ArchiveYear> planSources(ArchiveStore s, int year) => [for (final y in s.years) if (y.year != year && s.sectionsOf(y.id).isNotEmpty) y]
  ..sort((a, b) => a.year < year && b.year < year || a.year > year && b.year > year ? b.year.compareTo(a.year) : (a.year < year ? -1 : 1));

/// كل أقسام [from] (حتى التي بلا أضابير) وأضابيرها، ثم ما في المرجع وليس فيها.
YearPlan buildYearPlan(ArchiveStore s, int year, {ArchiveYear? from, bool refs = true}) {
  final into = s.years.where((y) => y.year == year).firstOrNull;
  final plan = YearPlan(year, from, []);
  final used = <String>{}; // أرقام في الخطة
  PlanSection section(String name, PlanFrom f) {
    final have = plan.sections.where((x) => arabicKey(x.name) == arabicKey(name)).firstOrNull;
    if (have != null) return have;
    final there = into != null && s.sectionsOf(into.id).any((x) => arabicKey(x.name) == arabicKey(name));
    final n = PlanSection(name, [], from: f, exists: there);
    plan.sections.add(n);
    return n;
  }

  ArchiveFolder? here(String number) => into == null ? null : s.folderByNumber(into.id, number);
  if (from != null) {
    for (final x in s.sectionsOf(from.id)) {
      final sec = section(x.name, PlanFrom.year);
      for (final f in s.foldersOf(x.id)) {
        if (!used.add(numberKey(f.number))) continue;
        sec.folders.add(PlanFolder(f.name, f.number, source: f, exists: here(f.number) != null));
      }
    }
  }
  if (refs) {
    for (final e in folderRefsOf(s).entries) {
      for (final r in e.value) {
        if (!used.add(numberKey(r.number))) continue;
        // كانت في سنة سابقة وليست في السنة المنقول منها: تركها المستخدم، فلا تعود وحدها
        final old = from == null ? null : s.folders.where((f) => numberKey(f.number) == numberKey(r.number)).map((f) => s.yearOf(s.sectionOf(f)).year).fold<int?>(null, (a, b) => a == null || b > a ? b : a);
        final there = here(r.number) != null;
        section(e.key, PlanFrom.ref).folders.add(PlanFolder(r.name, indicDigits(r.number),
            from: PlanFrom.ref, exists: there, on: there || old == null, note: old == null || there ? '' : 'كانت في سنة $old وليست في ${from!.year}'));
      }
    }
    for (final x in plan.sections) {
      if (x.from == PlanFrom.ref && !x.exists && x.folders.every((f) => !f.on)) x.on = false;
    }
  }
  return plan;
}

/// ما يمنع الإنشاء: القسم أو الإضبارة ← السبب.
Map<Object, String> planProblems(ArchiveStore s, YearPlan p) {
  final out = <Object, String>{}, secs = <String, PlanSection>{}, dirs = <String>{}, nums = <String, PlanFolder>{};
  final into = s.years.where((y) => y.year == p.year).firstOrNull;
  for (final x in p.sections) {
    if (!x.on) continue;
    final k = arabicKey(x.name);
    if (x.name.trim().isEmpty) {
      out[x] = 'اكتب اسم القسم';
    } else if (secs.containsKey(k) || !dirs.add(safeName(x.name).toLowerCase())) {
      out[x] = 'اسم القسم مكرر';
    } else if (!x.exists && into != null && s.sectionsOf(into.id).any((y) => arabicKey(y.name) == k)) {
      out[x] = 'القسم موجود في سنة ${p.year}';
    }
    secs[k] = x;
    final names = <String>{};
    for (final f in x.folders) {
      if (!f.on && !f.exists) continue;
      final n = numberKey(folderNumberOnly(plainNumber(f.number)));
      if (!f.exists && (f.name.trim().isEmpty || n.isEmpty)) {
        out[f] = 'اكتب اسم الإضبارة ورقمها';
        continue;
      }
      final twin = nums[n];
      if (twin != null) {
        out[f.exists ? twin : f] = 'الرقم مكرر: «${(f.exists ? f : twin).name}»';
      } else if (!f.exists && into != null && s.folderByNumber(into.id, f.number) != null) {
        out[f] = 'الرقم مستخدم في سنة ${p.year}: «${s.folderByNumber(into.id, f.number)!.name}»';
      } else if (!names.add(safeName('${f.name.trim()} - ${f.number}').toLowerCase())) {
        out[f] = 'الاسم والرقم مكرران';
      }
      nums.putIfAbsent(n, () => f);
    }
  }
  return out;
}

/// ينشئ ما اختير في الخطة. السنة المنقول منها ووثائقها لا تتغير. يسجّل ما أُنشئ حتى يمكن التراجع عنه.
Future<RefApplyResult> applyYearPlan(ArchiveStore s, YearPlan p) async {
  final res = RefApplyResult(), learned = <List<String>>[];
  var year = s.years.where((y) => y.year == p.year).firstOrNull;
  final made = year == null;
  final y = year ??= s.addYear(p.year);
  final custom = <(ArchiveFolder, ArchiveFolder)>[];
  for (final x in p.sections.where((x) => x.on)) {
    var sec = s.sectionsOf(y.id).where((o) => arabicKey(o.name) == arabicKey(x.name)).firstOrNull;
    if (sec == null) {
      try {
        sec = s.addSection(y.id, x.name);
      } on StateError catch (e) {
        res.skipped.add('قسم «${x.name}»: ${e.message}');
        continue;
      }
      res.addedSections.add(sec);
    }
    for (final f in x.folders) {
      if (f.exists) {
        res.existing++;
        continue;
      }
      if (!f.on) continue;
      try {
        final n = s.addFolder(sec.id, f.name, f.number);
        res.added.add(n);
        if ((f.edited || f.from == PlanFrom.typed) && learnFolderRef(s, sec.name, n.name, n.number)) learned.add([sec.name, n.number]);
        if (f.customForm) custom.add((f.source!, n));
      } on StateError catch (e) {
        res.skipped.add('«${f.name}» ${showNumber(f.number)}: ${e.message}');
      }
    }
  }
  await copyFolderForms(s, custom);
  s.extra['yearMade'] = [
    ..._made(s).skip(_made(s).length > 4 ? 1 : 0),
    {
      'year': y.id, 'new': made, 'from': p.from?.year, 'at': DateTime.now().toIso8601String(), //
      'sections': [for (final x in res.addedSections) x.id], 'folders': [for (final f in res.added) f.id], 'refs': learned,
    },
  ];
  return res;
}

List<Map> _made(ArchiveStore s) => [for (final x in s.extra['yearMade'] as List? ?? const []) if (x is Map) x];

/// آخر إنشاء أو إكمال لهذه السنة ما زال يمكن التراجع عنه (أسبوعان)، أو null.
class YearMade {
  YearMade._(this._m, this.year, this.sections, this.folders, this.used);
  final Map _m;
  final ArchiveYear year;

  /// ما بقي مما أُنشئ، و[used] أضابير منها دخلتها وثائق (تبقى عند التراجع).
  final List<ArchiveSection> sections;
  final List<ArchiveFolder> folders, used;
  bool get isNew => _m['new'] == true;
  int? get from => (_m['from'] as num?)?.toInt();
}

YearMade? yearMadeOf(ArchiveStore s, String yearId, {DateTime? now}) {
  final m = _made(s).where((x) => x['year'] == yearId).lastOrNull, y = s.years.where((y) => y.id == yearId).firstOrNull;
  final at = m == null ? null : DateTime.tryParse('${m['at']}');
  if (m == null || y == null || at == null || (now ?? DateTime.now()).difference(at).inDays >= 14) return null;
  final sids = {...m['sections'] as List}, fids = {...m['folders'] as List};
  final folders = [for (final f in s.folders) if (fids.contains(f.id)) f], busy = {for (final d in s.docs) d.folderId};
  return YearMade._(m, y, [for (final x in s.sections) if (sids.contains(x.id)) x], folders, [for (final f in folders) if (busy.contains(f.id)) f]);
}

void forgetYearMade(ArchiveStore s, YearMade m) => s.extra['yearMade'] = [for (final x in _made(s)) if (!identical(x, m._m)) x];

/// يحذف ما أنشأه [applyYearPlan] فقط: الإضبارة التي دخلتها وثيقة تبقى بقسمها وسنتها، وما أضافه المستخدم بيده يبقى.
/// يرجع عدد الأضابير المحذوفة والأقسام، وهل حُذفت السنة.
Future<({int folders, int sections, bool year})> undoYearMade(ArchiveStore s, YearMade m) async {
  final now = yearMadeOf(s, m.year.id) ?? m;
  final fs = [for (final f in now.folders) if (!now.used.contains(f)) f], out = {for (final f in fs) f.id};
  final secs = [for (final x in now.sections) if (s.foldersOf(x.id).every((f) => out.contains(f.id))) x], sids = {for (final x in secs) x.id};
  final year = now.isNew && s.sectionsOf(m.year.id).every((x) => sids.contains(x.id));
  for (final r in now._m['refs'] as List? ?? const []) {
    final sec = '${(r as List)[0]}', k = numberKey('${r[1]}');
    if (now.used.any((f) => numberKey(f.number) == k)) continue;
    setFolderRefs(s, sec, [for (final x in folderRefsFor(s, sec)) if (numberKey(x.number) != k) x]);
  }
  forgetYearMade(s, now);
  await removeFromArchive(s, folders: fs, sections: secs, year: year ? m.year : null);
  return (folders: fs.length, sections: secs.length, year: year);
}

/// النموذج الخاص بإضبارة: نسخة مستقلة لإضبارة السنة الجديدة.
Future<void> copyFolderForms(ArchiveStore s, List<(ArchiveFolder, ArchiveFolder)> pairs) async {
  final sep = Platform.pathSeparator;
  for (final (f, n) in pairs) {
    final src = File('${s.root.path}$sep${f.template.file}');
    if (!await src.exists()) continue;
    final rel = '${s.folderTemplatesDir(n)}$sep${src.uri.pathSegments.last}';
    final dst = File('${s.root.path}$sep$rel');
    await dst.parent.create(recursive: true);
    await src.copy(dst.path);
    n.template = TemplateMap.fromJson(f.template.toJson())..file = rel;
  }
}
