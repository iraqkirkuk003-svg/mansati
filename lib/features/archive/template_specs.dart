import 'dart:io';
import 'dart:typed_data';

import '../../core/archive/archive_cover.dart';
import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/template_transfer.dart';
import '../../core/ooxml/package.dart';
import '../../core/tables/table_source.dart';
import 'template_transfer_screen.dart';

/// ما تعرضه شاشة النقل لكل نموذج مرجعي (السجل، سجل أرقام الكتب، الفهرس، الواجهة)، وما يُحفظ من اختيار المستخدم.
/// المعاينة بنفس الدوال التي تكتب الملفات، من وثائق الأرشيف نفسها.

Future<Uint8List?> templateBytes(ArchiveStore s, String rel) async {
  final f = File('${s.root.path}${Platform.pathSeparator}$rel');
  return rel.isNotEmpty && await f.exists() ? f.readAsBytes() : null;
}

const _bookHeads = {
  'h.unit': 'اسم الوحدة الكامل (من المرجع) مع القسم',
  'h.ownUnit': 'اسم الوحدة الكامل وحده',
  'h.section': 'القسم',
  'h.formation': 'التشكيل',
  'h.year': 'السنة',
  'h.kind': 'صادرة / واردة',
};
const _indexHeads = {
  'h.unit': 'اسم الوحدة الكامل (من المرجع) مع القسم',
  'h.ownUnit': 'اسم الوحدة الكامل وحده',
  'h.section': 'القسم',
  'h.formation': 'التشكيل',
  'h.year': 'السنة',
  'h.grade': 'الصنف',
};
final _registerHeads = {...headLabels}..remove('h.kind');

String _one(String t) => t.replaceAll(RegExp(r'\s+'), ' ').trim();

/// الإضبارة التي تُعرض وثائقها في المثال: المطلوبة، وإلا أكثرها وثائق.
ArchiveFolder? _sampleFolder(ArchiveStore s, [ArchiveFolder? folder]) {
  if (folder != null) return folder;
  ArchiveFolder? best;
  var most = -1;
  final n = <String, int>{};
  for (final d in s.docs) {
    if (!d.isDeleted && d.status == DocStatus.approved) n[d.folderId] = (n[d.folderId] ?? 0) + 1;
  }
  for (final f in s.folders) {
    if ((n[f.id] ?? 0) > most) {
      most = n[f.id] ?? 0;
      best = f;
    }
  }
  return best;
}

ArchiveDoc _example(ArchiveFolder f, DocKind k) => ArchiveDoc(
    id: '_', folderId: f.id, kind: k, number: '1/2/345', date: '2027/1/5', subject: 'موضوع للمثال', unit: 'اسم الدائرة', grade: 'ج', createdAt: DateTime(2027));

/// صفوف الجدول في الملف المكتوب من صف عناوينه.
List<List<String>> _rows(String name, Uint8List bytes, int sheet, int header, {int max = 8}) {
  final sh = loadTableFile(name, bytes).sheets.where((x) => x.index == sheet).firstOrNull;
  return sh == null ? const [] : [for (final r in sh.rows.skip(header).take(max)) [for (final v in r) _one(v)]];
}

List<String> _texts(List<TplLine> l) => [for (final x in l) if (_one(x.text).isNotEmpty) x.text];

/// أسطر أعلى الورقة في النموذج الحالي: الحقل ← نص سطره.
Map<String, String> _nowLines(List<TplLine> lines, Map<String, String> fields, String? Function(String f) at) {
  final text = {for (final l in lines) l.key: showLine(l.text)};
  return {for (final f in fields.keys) if (text.containsKey(at(f))) f: 'سطر «${text[at(f)]}»'};
}

String? _registerAuto(String f, List<TplLine> lines) => autoLine(f, lines);

/// سجل الترحيل ([folder] أو [grade])، أو سجل أرقام الكتب ([book]).
Future<TransferSpec> registerSpec(ArchiveStore s, String name, Uint8List bytes, TemplateMap m,
    {ArchiveFolder? folder, String? grade, DocKind? book, bool editing = false}) async {
  final f = _sampleFolder(s, folder), fields = {...templateFields}, heads = book == null ? _registerHeads : _bookHeads;
  final sec = f == null ? null : s.sectionOf(f);
  var docs = f == null
      ? <ArchiveDoc>[]
      : book != null
          ? sectionBookDocs(s, sec!, book)
          : s.approvedOf(f);
  final any = docs.isNotEmpty;
  if (!any && f != null) docs = [_example(f, book ?? DocKind.outgoing)];
  docs = docs.take(5).toList();
  final lines = templateLines(name, bytes, sheet: m.sheet, headerRow: m.headerRow);
  final saved = m.lines;

  // النموذج الحالي: أين كل حقل فيه
  final now = <String, String>{};
  if (!editing) {
    var cur = book != null ? bookTemplate(s, book) : (folder != null ? templateFor(s, folder, grade ?? 'ج') : gradeTemplates(s)[grade ?? 'ج']);
    var b = cur == null ? null : await templateBytes(s, cur.file);
    List<String> h;
    if (cur != null && b != null) {
      h = templateHeaders(cur.file, b, cur);
      final l = templateLines(cur.file, b, sheet: cur.sheet, headerRow: cur.headerRow), c = cur;
      now.addAll(_nowLines(l, heads, (f) => c.lines != null ? c.lines![f] : (book == null ? _registerAuto(f, l) : null)));
    } else if (book != null) {
      cur = TemplateMap(cols: {'seq': 0, 'unit': 1, 'number': 2, 'date': 3, 'subject': 4, 'folderName': 5, 'fileRef': 6, 'kind': 7});
      h = sectionBookHeader;
    } else {
      b = defaultTemplate();
      cur = defaultTemplateMap('');
      h = templateHeaders('سجل.xlsx', b, cur);
    }
    for (final e in cur.cols.entries) {
      if (e.value >= 0 && e.value < h.length && _one(h[e.value]).isNotEmpty) now[e.key] = 'عمود «${_one(h[e.value])}»';
    }
  }
  final hv = f == null ? const <String, String>{} : headValues(s, folder: book == null ? f : null, section: sec, grade: grade ?? 'ج', kind: book);
  return TransferSpec(
    name: name,
    fields: fields,
    heads: templateHeaders(name, bytes, m),
    cols: m.cols,
    headFields: heads,
    lines: lines,
    lineMap: {
      for (final h in heads.keys)
        h: saved != null ? saved[h] ?? '' : (editing ? (book == null ? _registerAuto(h, lines) : null) : suggestLine(h, lines)) ?? '',
    },
    now: now,
    samples: {
      if (any) for (final k in fields.keys) k: [for (final d in docs) fieldValue(s, d, k, docs.indexOf(d) + 1)].firstWhere((v) => v.trim().isNotEmpty, orElse: () => ''),
      ...hv,
    },
    canKeep: s.folders.isNotEmpty,
    editing: editing,
    preview: (cols, to) {
      final map = registerChoice(name, bytes, m, (cols: cols, lines: to, keepOld: false), book: book != null)..file = name;
      final out = renderRegister(s, docs, map, bytes, folder: book == null ? f : null, section: sec, grade: grade ?? 'ج', kind: book);
      return (
        file: 'معاينة - ${safeName(name)}',
        bytes: out,
        lines: _texts(templateLines(name, out, sheet: m.sheet, headerRow: m.headerRow)),
        rows: _rows(name, out, m.sheet, m.headerRow, max: docs.length + 1),
      );
    },
  );
}

/// اختيار المستخدم كما يُحفظ. الأسطر التي تركها كما يعرفها البرنامج لا تُحفظ (فيبقى الملء بالطريقة المعتادة).
TemplateMap registerChoice(String name, Uint8List bytes, TemplateMap m, TransferChoice c, {bool book = false}) {
  final lines = templateLines(name, bytes, sheet: m.sheet, headerRow: m.headerRow);
  final heads = book ? _bookHeads : _registerHeads;
  final same = heads.keys.every((f) => (c.lines[f] ?? '') == ((book ? null : _registerAuto(f, lines)) ?? ''));
  return TemplateMap(sheet: m.sheet, headerRow: m.headerRow, cols: {...c.cols}, lines: same ? null : {...c.lines});
}

/// فهرس الأضابير. null = لا جدول في الملف.
Future<TransferSpec?> indexSpec(ArchiveStore s, String scope, String name, Uint8List bytes, {bool editing = false}) async {
  final doc = OoxmlPackage(bytes).xml('word/document.xml'), t = doc == null ? null : indexTable(doc);
  if (t == null) return null;
  final (sheet, tbl) = t;
  final lay = detectIndexLayout(tbl, atLeast: 1), lines = templateLines(name, bytes, sheet: sheet, tables: false);
  final f = _sampleFolder(s), sec = f == null ? null : s.sectionOf(f);
  final year = sec == null ? ArchiveYear(id: '_', year: DateTime.now().year) : s.yearOf(sec);
  final grade = scope == 'all' ? null : scope;
  final rows = sec == null ? <IndexRow>[] : indexRows(s, year, grade: grade, section: sec).take(6).toList();
  final hv = sec == null ? const <String, String>{} : headValues(s, section: sec, grade: grade ?? '');
  final saved = editing ? indexMapOf(s, scope) : null;

  final now = <String, String>{};
  final rel = indexTemplates(s)[scope], b = rel == null || editing ? null : await templateBytes(s, rel);
  if (b != null) {
    final d = OoxmlPackage(b).xml('word/document.xml'), ct = d == null ? null : indexTable(d);
    if (ct != null) {
      final cm = indexMapOf(s, scope), h = indexHeads(b), l = templateLines(name, b, sheet: ct.$1, tables: false);
      for (final e in (cm?.cols ?? detectIndexLayout(ct.$2, atLeast: 1).cols).entries) {
        if (indexFields.containsKey(e.key) && e.value < h.length) now[e.key] = 'عمود «${h[e.value]}»';
      }
      now.addAll(_nowLines(l, _indexHeads, (f) => cm != null ? cm.lines[f] : autoIndexLine(f, l)));
    }
  }
  String cell(String k, IndexRow r) => switch (k) {
        'seq' => '1',
        'name' => stripNumberFromName(r.folder.name, r.folder.number),
        'number' => rtlNumber(westernDigits(folderNumberOnly(r.folder.number))),
        'date' => '${year.year}',
        'count' => '${r.total}',
        'أ' || 'ب' || 'ج' => '${r.byGrade[k] ?? 0}',
        _ => indexExtra(s, r, k, grade: grade),
      };
  final big = rows.isEmpty ? null : rows.reduce((a, b) => b.total > a.total ? b : a);
  return TransferSpec(
    name: name,
    fields: indexFields,
    heads: indexHeads(bytes),
    cols: saved?.cols ?? lay.cols,
    headFields: _indexHeads,
    lines: lines,
    lineMap: {
      for (final h in _indexHeads.keys) h: saved != null ? saved.lines[h] ?? '' : (autoIndexLine(h, lines) ?? (editing || h == 'h.grade' && grade == null ? null : suggestLine(h, lines))) ?? '',
    },
    now: now,
    samples: {if (big != null) for (final k in indexFields.keys) k: cell(k, big), ...hv},
    canKeep: s.folders.isNotEmpty && (scope == 'all' || rel != null),
    editing: editing,
    preview: (cols, to) {
      final out = fillIndexTemplate(bytes, year, rows,
          unit: hv['h.unit'] ?? '',
          formation: formationOf(s),
          map: indexChoice(bytes, (cols: cols, lines: to, keepOld: false)),
          extra: (r, f) => indexExtra(s, r, f, grade: grade),
          head: hv);
      if (out == null) throw StateError('تعذّر ملء الجدول');
      final head = detectIndexLayout(indexTable(OoxmlPackage(out).xml('word/document.xml')!)!.$2, atLeast: 1).headerRows;
      return (
        file: 'معاينة - ${safeName(name)}',
        bytes: out,
        lines: _texts(templateLines(name, out, sheet: sheet, tables: false)),
        rows: [indexHeads(out), ..._rows(name, out, sheet, head)],
      );
    },
  );
}

({Map<String, int> cols, Map<String, String> lines})? indexChoice(Uint8List bytes, TransferChoice c) {
  final t = indexTable(OoxmlPackage(bytes).xml('word/document.xml')!)!;
  final lay = detectIndexLayout(t.$2), lines = templateLines('فهرس.docx', bytes, sheet: t.$1, tables: false);
  final same = lay.usable &&
      lay.headerRows > 0 &&
      indexFields.keys.every((f) => (c.cols[f] ?? -1) == (lay.cols[f] ?? -1)) &&
      _indexHeads.keys.every((f) => (c.lines[f] ?? '') == (autoIndexLine(f, lines) ?? ''));
  return same ? null : (cols: {...c.cols}, lines: {...c.lines});
}

String? _coverAuto(String f, List<TplLine> lines) => lines.where((l) => coverFieldOf(l.text) == f).firstOrNull?.key;

/// واجهة الإضبارة: أسطر فقط.
Future<TransferSpec> coverSpec(ArchiveStore s, String name, Uint8List bytes, {bool editing = false}) async {
  if (OoxmlPackage(bytes).xml('word/document.xml') == null) throw StateError('يجب أن يكون النموذج ملف وورد ‎.docx (احفظه من وورد: «حفظ باسم» ← Word Document)');
  final lines = templateLines(name, bytes), f = _sampleFolder(s), saved = editing ? coverLinesOf(s) : null;
  final by = <String, int>{};
  if (f != null) {
    for (final d in s.approvedOf(f)) {
      final g = d.grade.isEmpty ? 'ج' : d.grade;
      by[g] = (by[g] ?? 0) + 1;
    }
  }
  final v = {
    if (f != null) ...{
      'unit': s.ownUnitFor(f),
      'section': s.sectionOf(f).name,
      'name': stripNumberFromName(f.name, f.number),
      'number': rtlNumber(plainNumber(f.number)),
      'year': indicDigits('${s.yearOf(s.sectionOf(f)).year}'),
      'total': '${by.values.fold(0, (a, b) => a + b)}',
      for (final g in ArchiveStore.grades) g: '${by[g] ?? 0}',
    }
  };
  final rel = editing ? null : coverTemplate(s), b = rel == null ? null : await templateBytes(s, rel), cl = b == null ? const <TplLine>[] : templateLines(name, b);
  final cm = coverLinesOf(s);
  return TransferSpec(
    name: name,
    headFields: coverLabels,
    lines: lines,
    lineMap: {for (final k in coverLabels.keys) k: saved != null ? saved[k] ?? '' : _coverAuto(k, lines) ?? (k == 'year' && !editing ? suggestLine('h.year', lines) : null) ?? ''},
    now: _nowLines(cl, coverLabels, (f) => cm != null ? cm[f] : _coverAuto(f, cl)),
    samples: v,
    canKeep: s.folders.isNotEmpty && (editing || rel != null),
    editing: editing,
    preview: (_, to) {
      final out = fillCover(bytes,
          unit: v['unit'] ?? '',
          section: v['section'] ?? '',
          name: v['name'] ?? '',
          number: v['number'] ?? '',
          byGrade: by,
          lines: coverChoice(name, bytes, (cols: const {}, lines: to, keepOld: false)),
          year: f == null ? null : s.yearOf(s.sectionOf(f)).year);
      return (file: 'معاينة - ${safeName(name)}', bytes: out, lines: _texts(templateLines(name, out)), rows: const []);
    },
  );
}

Map<String, String>? coverChoice(String name, Uint8List bytes, TransferChoice c) {
  final lines = templateLines(name, bytes);
  return coverLabels.keys.every((f) => (c.lines[f] ?? '') == (_coverAuto(f, lines) ?? '')) ? null : {...c.lines};
}
