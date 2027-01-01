import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'archive_cover.dart' show attachCoverTemplate;
import 'archive_excel.dart';
import 'archive_import_years.dart' show carryFrom;
import 'archive_index.dart' show attachIndexTemplate;
import 'archive_store.dart';
import 'archive_text.dart';
import 'folder_refs.dart';
import 'section_keys.dart';

/// مقارنة مرجعين (القديم والجديد، أو مرجعي ومرجع مشروع أو جهاز أو سنة أو يوم سابق)، واختيار ما يُؤخذ
/// إضبارةً إضبارة ونموذجاً نموذجاً (طلب عباس 1 يناير 2027).

/// مرجع وارد: أضابير كل قسم، ومعها نماذجه وإعداداته إذا كان من مشروع.
class RefSource {
  RefSource(this.title, this.refs, {this.data, this.entry});
  final String title;
  final Map<String, List<FolderRef>> refs;

  /// archive.json للمشروع الوارد، وملفاته.
  final Map<String, dynamic>? data;
  final Future<Uint8List?> Function(String rel)? entry;

  /// من بيانات مشروع: مرجعه المحفوظ، وأضابير آخر سنة فيه التي لم تُكتب في المرجع.
  factory RefSource.project(String title, Map<String, dynamic> j, Future<Uint8List?> Function(String rel) entry) {
    final out = <String, List<FolderRef>>{}, seen = <String>{}, raw = (j['extra'] as Map?)?['folderRefs'];
    void add(String section, String name, String number) {
      final k = numberKey(number);
      if (k.isEmpty || isUnnamedFolder(name.trim()) || section.trim().isEmpty || !seen.add(k)) return;
      final key = out.keys.where((x) => arabicKey(x) == arabicKey(section)).firstOrNull ?? section.trim();
      (out[key] ??= []).add(FolderRef(name.trim(), number));
    }

    if (raw is Map) {
      for (final e in raw.entries) {
        for (final r in e.value as List? ?? const []) {
          if (r is Map) add('${e.key}', '${r['name'] ?? ''}', '${r['number'] ?? ''}');
        }
      }
    }
    final years = [for (final y in j['years'] as List? ?? const []) y as Map]..sort((a, b) => (b['year'] as int).compareTo(a['year'] as int));
    if (years.isNotEmpty) {
      final secs = {for (final x in j['sections'] as List? ?? const []) if ((x as Map)['yearId'] == years.first['id']) '${x['id']}': '${x['name']}'};
      for (final f in j['folders'] as List? ?? const []) {
        final sec = secs['${(f as Map)['sectionId']}'];
        if (sec != null) add(sec, '${f['name'] ?? ''}', '${f['number'] ?? ''}');
      }
    }
    return RefSource(title, out, data: j, entry: entry);
  }

  /// أضابير سنة في المشروع نفسه (مثل سنة قديمة بأسمائها وأرقامها وقتها).
  factory RefSource.year(ArchiveStore s, ArchiveYear y) => RefSource('سنة ${y.year}', {
        for (final sec in s.sectionsOf(y.id)) sec.name: [for (final f in s.foldersOf(sec.id)) if (!isUnnamedFolder(f.name)) FolderRef(f.name, f.number)],
      });
}

enum RefDiff {
  add('جديدة'),
  name('الاسم مختلف'),
  number('الرقم مختلف'),
  section('القسم مختلف'),
  same('مطابقة'),
  onlyHere('عندك فقط');

  const RefDiff(this.label);
  final String label;
}

/// إضبارة في أحد المرجعين أو كليهما.
class RefRow {
  RefRow(this.status, this.section, {this.here, this.hereSection = '', FolderRef? there, this.take = false})
      : name = there?.name ?? here!.name,
        number = there?.number ?? here!.number;
  final RefDiff status;

  /// القسم كما في الوارد (ولما هو عندك فقط: قسمه عندك).
  String section;
  final FolderRef? here;
  final String hereSection;

  /// ما سيُكتب إذا أُخذت (يمكن للمستخدم تعديله).
  String name, number;

  /// تُؤخذ. وما هو «عندك فقط»: يُحذف من المرجع.
  bool take;
}

List<RefRow> compareRefs(Map<String, List<FolderRef>> here, Map<String, List<FolderRef>> there, {bool takeNames = false}) {
  final mine = [for (final e in here.entries) for (final r in e.value) (e.key, r)], byNumber = {for (final x in mine) numberKey(x.$2.number): x}, used = <FolderRef>{}, out = <RefRow>[];
  bool same(String a, String b) => arabicKey(a) == arabicKey(b);
  // الرقم أولاً: هو هوية الإضبارة. ثم الاسم في القسم نفسه (تغيّر رقمها)
  final left = <(String, FolderRef)>[], rows = <FolderRef, RefRow>{};
  for (final e in there.entries) {
    for (final r in e.value) {
      final h = byNumber[numberKey(r.number)];
      if (h == null || used.contains(h.$2)) {
        left.add((e.key, r));
        continue;
      }
      used.add(h.$2);
      final st = !same(h.$2.name, r.name) ? RefDiff.name : (!same(h.$1, e.key) ? RefDiff.section : RefDiff.same);
      rows[r] = RefRow(st, e.key, here: h.$2, hereSection: h.$1, there: r, take: takeNames && st == RefDiff.name);
    }
  }
  for (final (sec, r) in left) {
    final h = mine.where((x) => !used.contains(x.$2) && same(x.$1, sec) && same(x.$2.name, r.name)).firstOrNull;
    if (h != null) used.add(h.$2);
    rows[r] = RefRow(h == null ? RefDiff.add : RefDiff.number, sec, here: h?.$2, hereSection: h?.$1 ?? '', there: r, take: h == null);
  }
  for (final e in there.entries) {
    out.addAll([for (final r in e.value) rows[r]!]);
  }
  for (final (sec, r) in mine) {
    if (!used.contains(r)) out.add(RefRow(RefDiff.onlyHere, sec, here: r, hereSection: sec));
  }
  return out;
}

/// المرجع بعد أخذ المحدد. يرمي [StateError] إذا صار رقم واحد لإضبارتين (قبل أي تغيير).
Map<String, List<FolderRef>> mergedRefs(Map<String, List<FolderRef>> here, List<RefRow> rows) {
  // كل إضبارة برقمها قبل التغيير: أرقام تتبدل بين إضبارتين لا تختلط
  final out = {for (final e in here.entries) e.key: [for (final r in e.value) (was: numberKey(r.number), ref: r)]};
  String key(String sec) => out.keys.where((k) => arabicKey(k) == arabicKey(sec)).firstOrNull ?? sec.trim();
  for (final r in rows) {
    if (!r.take || r.status == RefDiff.same) continue;
    if (r.status == RefDiff.onlyHere) {
      out[key(r.hereSection)]!.removeWhere((x) => x.was == numberKey(r.here!.number));
      continue;
    }
    if (r.name.trim().isEmpty || numberKey(r.number).isEmpty) throw StateError('إضبارة بلا ${r.name.trim().isEmpty ? 'اسم' : 'رقم'}: أكملها أو ألغِ تحديدها');
    final to = out[key(r.section)] ??= [], made = (was: r.here == null ? '' : numberKey(r.here!.number), ref: FolderRef(r.name.trim(), r.number));
    if (r.here == null) {
      to.add(made);
      continue;
    }
    final from = out[key(r.hereSection)]!, i = from.indexWhere((x) => x.was == made.was);
    if (i < 0) {
      to.add(made); // حُذفت من المرجع أثناء المقارنة
    } else if (identical(from, to)) {
      from[i] = made;
    } else {
      from.removeAt(i);
      to.add(made);
    }
  }
  final seen = <String, String>{};
  for (final l in out.values) {
    for (final (was: _, ref: r) in l) {
      final other = seen[numberKey(r.number)];
      if (other != null) throw StateError('الرقم ${showNumber(r.number)} لإضبارتين: «$other» و«${r.name}». عدّل أحدهما أو ألغِ تحديده');
      seen[numberKey(r.number)] = r.name;
    }
  }
  return {for (final e in out.entries) e.key: [for (final x in e.value) x.ref]};
}

/// نموذج أو إعداد في المشروع الوارد يختلف عمّا عندك.
class RefItem {
  RefItem(this.key, this.title, this.detail, this._apply, {this.isNew = false, this.take = false, this.form = false});
  final String key, title, detail;
  final bool isNew;

  /// نموذج سجل ترحيل: له اختيار «كل السنوات» أو «القادمة فقط».
  final bool form;
  bool take;
  final Future<Iterable<ArchiveFolder>> Function(ArchiveStore s, TemplateReach reach) _apply;
}

/// النماذج والمفاتيح والوحدات وما تعلّمه البرنامج: ما ليس عندك (محدد)، وما يختلف (تختاره أنت).
Future<List<RefItem>> compareSettings(ArchiveStore s, RefSource src) async {
  final j = src.data, entry = src.entry, out = <RefItem>[];
  if (j == null || entry == null) return out;
  final x = (j['extra'] as Map?) ?? const {}, e = s.extra, sep = Platform.pathSeparator;
  Map m(Object? v) => v is Map ? v : const {};
  Map<String, dynamic> copy(Object? v) => Map<String, dynamic>.from(jsonDecode(jsonEncode(v)) as Map);
  String norm(Object? v) => jsonEncode(v).replaceAll(r'\\', '/');
  Future<Uint8List?> mine(String rel) async {
    final f = File('${s.root.path}$sep${rel.replaceAll(RegExp(r'[\\/]+'), sep)}');
    return rel.isNotEmpty && await f.exists() ? f.readAsBytes() : null;
  }

  Future<void> form(String key, String title, String rel, Object? links, String hereRel, Object? hereLinks, Future<Iterable<ArchiveFolder>> Function(ArchiveStore s, TemplateReach reach, String name, Uint8List b) apply, {bool register = false}) async {
    if (rel.isEmpty || rel == ArchiveStore.noGradeMark) return;
    final b = await entry(rel);
    if (b == null) return;
    final h = await mine(hereRel), name = rel.split(RegExp(r'[\\/]')).last;
    if (h != null && ArchiveStore.sumOf(h) == ArchiveStore.sumOf(b) && norm(links) == norm(hereLinks)) return;
    out.add(RefItem(key, title, h == null ? '«$name»' : 'عندك «${hereRel.split(RegExp(r'[\\/]')).last}»، والوارد «$name»', (s, reach) => apply(s, reach, name, b), isNew: h == null, take: h == null, form: register));
  }

  Map links(Object? v) => {for (final q in const ['sheet', 'headerRow', 'cols', 'lines']) q: m(v)[q]};
  for (final g in m(x['gradeTemplates']).entries) {
    final here = m(e['gradeTemplates'])[g.key];
    await form('grade:${g.key}', 'نموذج سجل الترحيل، صنف ${g.key}', '${m(g.value)['file'] ?? ''}', links(g.value), '${m(here)['file'] ?? ''}', links(here),
        (s, reach, name, b) => attachGradeTemplateFor(s, '${g.key}', name, b, TemplateMap.fromJson(copy(g.value)..remove('keep')), reach: reach), register: true);
  }
  for (final k in DocKind.values) {
    final t = m(x['bookTemplates'])[k.name], here = m(e['bookTemplates'])[k.name];
    if (t == null) continue;
    await form('book:${k.name}', 'سجل أرقام الكتب، ${k.label}', '${m(t)['file'] ?? ''}', links(t), '${m(here)['file'] ?? ''}', links(here), (s, _, name, b) async {
      await attachBookTemplate(s, k, name, b, TemplateMap.fromJson(copy(t)));
      return s.folders;
    });
  }
  for (final t in m(x['indexTemplates']).entries) {
    if ('${t.key}'.startsWith('y')) continue; // فهرس سنة بعينها هناك
    final link = m(x['indexMaps'])[t.key];
    await form('index:${t.key}', t.key == 'all' ? 'فهرس الأضابير' : 'فهرس الأضابير، صنف ${t.key}', '${t.value}', link, '${m(e['indexTemplates'])[t.key] ?? ''}', m(e['indexMaps'])[t.key], (s, _, name, b) async {
      await attachIndexTemplate(s, '${t.key}', name, b);
      if (link != null) s.extra['indexMaps'] = {...m(s.extra['indexMaps']), t.key: copy(link)};
      return const [];
    });
  }
  await form('cover', 'واجهة الإضبارة', '${x['coverTemplate'] ?? ''}', x['coverLines'], '${e['coverTemplate'] ?? ''}', e['coverLines'], (s, _, name, b) async {
    await attachCoverTemplate(s, name, b, lines: x['coverLines'] is Map ? {for (final l in m(x['coverLines']).entries) '${l.key}': '${l.value}'} : null);
    return s.folders;
  });

  final keys = SectionKeys.of(s);
  for (final k in m(x['sectionKeys']).entries) {
    final have = keys.keyOf('${k.key}') ?? '';
    if (have == '${k.value}' || '${k.value}'.isEmpty) continue;
    out.add(RefItem('key:${k.key}', 'مفتاح قسم «${k.key}»', have.isEmpty ? '${k.value}' : 'عندك $have، والوارد ${k.value}', (s, _) async {
      setSectionKey(s, '${k.key}', '${k.value}');
      return const [];
    }, isNew: have.isEmpty, take: have.isEmpty));
  }

  final units = [for (final u in j['units'] as List? ?? const []) RefUnit.fromJson(copy(u))], fresh = <RefUnit>[], more = <(RefUnit, List<String>)>[];
  for (final u in units) {
    final h = s.units.where((l) => l.id == u.id || arabicKey(l.name) == arabicKey(u.name)).firstOrNull;
    if (h == null) {
      fresh.add(u);
      continue;
    }
    final codes = [for (final c in u.codes) if (!h.codes.any((o) => arabicKey(o) == arabicKey(c))) c];
    if (codes.isNotEmpty) more.add((h, codes));
  }
  if (fresh.isNotEmpty || more.isNotEmpty) {
    final names = [for (final u in fresh) u.name, for (final (u, c) in more) '${u.name} (${c.join('، ')})'];
    out.add(RefItem('units', 'وحدات ورموز ليست عندك: ${names.length}', names.take(6).join('، ') + (names.length > 6 ? '…' : ''), (s, _) async {
      s.units.addAll(fresh);
      for (final (u, c) in more) {
        u.codes.addAll(c);
      }
      return const [];
    }, isNew: true, take: true));
  }
  final own = '${j['ownUnit'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (own.isNotEmpty && arabicKey(own) != arabicKey(s.ownUnit)) {
    out.add(RefItem('ownUnit', 'اسم وحدتي', s.ownUnit.trim().isEmpty ? '«$own»' : 'عندك «${s.ownUnit}»، والوارد «$own». يُغيَّر في كل السجلات', (s, _) async {
      s.changeOwnUnit(own);
      return s.folders;
    }, isNew: s.ownUnit.trim().isEmpty, take: s.ownUnit.trim().isEmpty));
  }
  const learned = {'learnedHeaders', 'ownCodes', 'wordFix', 'vocab', 'aiFixes'};
  bool less(String k) {
    final t = x[k], h = e[k];
    if (t is Map) return t.keys.any((q) => !m(h).containsKey(q));
    return t is List && t.isNotEmpty && (h is! List || h.isEmpty);
  }

  if (learned.any(less)) {
    out.add(RefItem('learned', 'ما تعلّمه البرنامج هناك', 'تصحيحات القراءة والكلمات وعناوين الأعمدة. يُضاف الناقص فقط', (s, _) async {
      await carryFrom(j, entry, s, missing: true, only: learned);
      return const [];
    }, isNew: true, take: true));
  }
  return out;
}

class RefsReport {
  int added = 0, changed = 0, removed = 0, items = 0, folders = 0;

  /// أضابير تغيّرت في السنوات (سجلاتها تُكتب)، وأقسام خرجت منها أضابير.
  final touched = <ArchiveFolder>{};
  final left = <ArchiveSection>{};
  final skipped = <String>[];
  bool get any => added + changed + removed + items + folders > 0;
}

/// يأخذ المحدد: المرجع أولاً، ثم أضابير السنوات المختارة [years] (تُضاف الناقصة، ويتغير اسم أو رقم أو قسم ما اختلف)، ثم النماذج.
/// الحذف من المرجع لا يحذف إضبارة ولا وثيقة.
Future<RefsReport> applyRefs(ArchiveStore s, List<RefRow> rows, List<RefItem> items, {Set<String> years = const {}, TemplateReach reach = TemplateReach.nextYears}) async {
  final rep = RefsReport(), before = folderRefsOf(s), after = mergedRefs(before, rows), picked = [for (final r in rows) if (r.take && r.status != RefDiff.same) r];
  if (picked.isNotEmpty) {
    for (final sec in {...before.keys, ...after.keys}) {
      setFolderRefs(s, sec, after[sec] ?? const []);
    }
  }
  for (final r in picked) {
    r.status == RefDiff.add ? rep.added++ : (r.status == RefDiff.onlyHere ? rep.removed++ : rep.changed++);
  }
  for (final y in s.years.where((y) => years.contains(y.id)).toList()) {
    ArchiveSection home(String name) => s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(name)).firstOrNull ?? s.addSection(y.id, name);
    var todo = [for (final r in picked) if (r.status != RefDiff.onlyHere) r];
    // رقم أخذته إضبارة قبل أن تتركه صاحبته: تُعاد بعدها
    for (var again = true; again && todo.isNotEmpty;) {
      again = false;
      final wait = <RefRow>[];
      for (final r in todo) {
        final f = s.folderByNumber(y.id, r.here?.number ?? r.number);
        try {
          if (f == null) {
            // ليست في هذه السنة: تُضاف الجديدة فقط
            if (r.here != null) continue;
            rep.touched.add(s.addFolder(home(r.section).id, r.name.trim(), indicDigits(r.number)));
            rep.folders++;
          } else {
            if (r.here == null) {
              // موجودة في السنة أصلاً، أو رقمها لإضبارة أخرى ليست في المرجع: لا يُغيَّر اسمها
              if (arabicKey(f.name) != arabicKey(r.name)) wait.add(r);
              continue;
            }
            final to = r.status == RefDiff.section ? home(r.section) : s.sectionOf(f);
            if (f.name == r.name.trim() && numberKey(f.number) == numberKey(r.number) && to.id == f.sectionId) continue;
            final from = s.sectionOf(f);
            await s.renameFolder(f, r.name.trim(), indicDigits(r.number), section: to);
            if (to.id != from.id) rep.left.add(from);
            rep.touched.add(f);
            rep.folders++;
          }
          again = true;
        } on StateError {
          wait.add(r);
        } on FileSystemException {
          rep.skipped.add('«${r.name}» ${showNumber(r.number)} في ${y.year}: مجلدها مفتوح في برنامج آخر، أغلقه ثم أعد المحاولة');
        }
      }
      todo = wait;
    }
    rep.skipped.addAll([for (final r in todo) '«${r.name}» ${showNumber(r.number)} في ${y.year}: الاسم أو الرقم مستخدم لغيرها']);
  }
  for (final x in items) {
    if (!x.take) continue;
    rep.touched.addAll(await x._apply(s, reach));
    rep.items++;
  }
  return rep;
}
