import '../normalize.dart';
import '../tables/table_source.dart';

enum RowStatus {
  /// كل الحقول مطابقة للمرجع.
  match,

  /// موجود بالمرجع بس بيه حقول مختلفة.
  diff,

  /// ما موجود بالمرجع.
  missing,

  /// حالة تحتاج قرارك (الاسم موجود برقم مختلف، أو مكرر بالمرجع).
  conflict,
}

class CellDiff {
  CellDiff({
    required this.col,
    required this.field,
    required this.label,
    required this.target,
    required this.reference,
    this.spellingOnly = false,
  });

  /// رقم العمود بالملف المدقق.
  final int col;
  final String field;
  final String label;
  final String target;
  final String reference;

  /// الفرق كتابة بس (حمزه/حمزة) والمعنى نفسه.
  final bool spellingOnly;
}

class RowResult {
  RowResult({
    required this.row,
    required this.status,
    required this.key,
    this.diffs = const [],
    this.note = '',
    this.refRecord,
  });

  /// رقم الصف بالجدول (يبدأ من 0).
  final int row;
  final RowStatus status;
  final String key;
  final List<CellDiff> diffs;
  final String note;
  final RefRecord? refRecord;
}

/// سجل من المرجع.
class RefRecord {
  RefRecord(this.values, this.source);

  /// الحقل الموحد -> القيمة.
  final Map<String, String> values;

  /// من وين جا (اسم الملف/الورقة/الصف) حتى تعرف أصله.
  final String source;
}

class SheetResult {
  SheetResult({
    required this.file,
    required this.sheet,
    required this.keyField,
    required this.rows,
    required this.comparedFields,
  });

  final TableFile file;
  final TableSheet sheet;

  /// الحقل الي تمت عليه المطابقة (stat / name ...)، أو فارغ إذا ما ينفع يتدقق.
  final String keyField;
  final List<RowResult> rows;
  final List<String> comparedFields;

  int count(RowStatus s) => rows.where((r) => r.status == s).length;
}

class CheckReport {
  CheckReport(this.sheets, this.refNotFound, this.refCount);
  final List<SheetResult> sheets;

  /// سجلات بالمرجع ما لگيناها بأي ملف.
  final List<RefRecord> refNotFound;
  final int refCount;
}

/// ترتيب الحقول المفضلة كمفتاح للمطابقة.
const keyPriority = ['stat', 'jobno', 'idno', 'chassis', 'plate', 'weapon', 'name'];

/// يجمع سجلات المرجع من كل الملفات المرجعية.
List<RefRecord> collectReference(List<TableFile> refs) {
  final out = <RefRecord>[];
  for (final f in refs) {
    for (final s in f.sheets) {
      final fr = s.frame;
      if (fr.headerRow < 0) continue;
      for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
        final row = s.rows[r];
        if (row.every((c) => c.trim().isEmpty)) continue;
        final m = <String, String>{};
        for (var c = 0; c < row.length && c < fr.fields.length; c++) {
          final f2 = fr.fields[c];
          if (f2.isEmpty || f2 == 'seq') continue;
          final v = row[c].trim();
          if (v.isEmpty) continue;
          m.putIfAbsent(f2, () => v);
        }
        if (m.isNotEmpty) out.add(RefRecord(m, '${f.name} / ${s.name} / صف ${r + 1}'));
      }
    }
  }
  return out;
}

/// التدقيق الكامل: كل ورقة بكل ملف تتطابق ويه المرجع.
/// [forcedKey] إذا تريد تحدد حقل المطابقة بنفسك.
CheckReport runCheck(List<TableFile> refs, List<TableFile> targets, {String? forcedKey}) {
  final records = collectReference(refs);
  final usedRefs = <RefRecord>{};
  final results = <SheetResult>[];

  for (final f in targets) {
    for (final s in f.sheets) {
      final fr = s.frame;
      if (fr.headerRow < 0) {
        results.add(SheetResult(file: f, sheet: s, keyField: '', rows: [], comparedFields: []));
        continue;
      }
      final key = forcedKey != null && fr.has(forcedKey)
          ? forcedKey
          : keyPriority.firstWhere(
              (k) => fr.has(k) && records.any((r) => r.values.containsKey(k)),
              orElse: () => '',
            );
      if (key.isEmpty) {
        results.add(SheetResult(file: f, sheet: s, keyField: '', rows: [], comparedFields: []));
        continue;
      }

      // فهارس المرجع
      final byKey = <String, List<RefRecord>>{};
      final byName = <String, List<RefRecord>>{};
      for (final rec in records) {
        final kv = rec.values[key];
        if (kv != null) (byKey[compareKey(kv)] ??= []).add(rec);
        final nv = rec.values['name'];
        if (nv != null) (byName[compareKey(nv)] ??= []).add(rec);
      }

      final keyCol = fr.col(key);
      final nameCol = fr.col('name');
      final compared = <String>{};
      final rows = <RowResult>[];

      for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
        final row = s.rows[r];
        if (row.every((c) => c.trim().isEmpty)) continue;
        final kRaw = keyCol < row.length ? row[keyCol].trim() : '';
        if (kRaw.isEmpty) continue;
        final k = compareKey(kRaw);
        final hits = byKey[k] ?? const [];

        if (hits.length > 1 && !_allSame(hits)) {
          rows.add(RowResult(
            row: r,
            status: RowStatus.conflict,
            key: kRaw,
            note: 'مكرر بالمرجع ${hits.length} مرات بمعلومات مختلفة',
          ));
          usedRefs.addAll(hits);
          continue;
        }

        if (hits.isNotEmpty) {
          final rec = hits.first;
          usedRefs.add(rec);
          final diffs = _compare(row, fr, rec, compared);
          final real = diffs.where((d) => !d.spellingOnly).isNotEmpty;
          rows.add(RowResult(
            row: r,
            status: real ? RowStatus.diff : RowStatus.match,
            key: kRaw,
            diffs: diffs,
            refRecord: rec,
          ));
          continue;
        }

        // ما لگيناه بالمفتاح: نجرب بالاسم حتى نكشف رقم غلط
        if (key != 'name' && nameCol >= 0 && nameCol < row.length && row[nameCol].trim().isNotEmpty) {
          final byN = byName[compareKey(row[nameCol])] ?? const [];
          if (byN.length == 1) {
            final rec = byN.first;
            usedRefs.add(rec);
            final diffs = _compare(row, fr, rec, compared);
            rows.add(RowResult(
              row: r,
              status: RowStatus.conflict,
              key: kRaw,
              diffs: diffs,
              refRecord: rec,
              note: 'الاسم موجود بالمرجع بس ${fieldLabel(key)} مختلف',
            ));
            continue;
          }
        }
        rows.add(RowResult(row: r, status: RowStatus.missing, key: kRaw, note: 'ما موجود بالمرجع'));
      }
      results.add(SheetResult(
        file: f,
        sheet: s,
        keyField: key,
        rows: rows,
        comparedFields: compared.toList(),
      ));
    }
  }

  final notFound = records.where((r) => !usedRefs.contains(r)).toList();
  return CheckReport(results, notFound, records.length);
}

bool _allSame(List<RefRecord> recs) {
  final a = recs.first.values;
  for (final b in recs.skip(1)) {
    for (final e in a.entries) {
      final v = b.values[e.key];
      if (v != null && !sameValue(v, e.value)) return false;
    }
  }
  return true;
}

/// الحقول النصية الي نصحح كتابتها حسب المرجع حتى لو المعنى نفسه.
const _textual = {'name', 'mother', 'rank', 'unit', 'class', 'gov', 'cert', 'address'};

List<CellDiff> _compare(List<String> row, TableFrame fr, RefRecord rec, Set<String> compared) {
  final out = <CellDiff>[];
  for (var c = 0; c < fr.fields.length && c < row.length; c++) {
    final field = fr.fields[c];
    if (field.isEmpty || field == 'seq') continue;
    final rv = rec.values[field];
    if (rv == null || rv.trim().isEmpty) continue;
    compared.add(field);
    final tv = row[c].trim();
    if (!sameValue(tv, rv)) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.headers[c]),
        target: tv,
        reference: rv.trim(),
      ));
    } else if (tv != rv.trim() && _textual.contains(field)) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.headers[c]),
        target: tv,
        reference: rv.trim(),
        spellingOnly: true,
      ));
    }
  }
  return out;
}

/// تعديل خلية واحدة.
class CellEdit {
  CellEdit({required this.sheetIndex, required this.row, required this.col, required this.value});
  final int sheetIndex;
  final int row;
  final int col;
  final String value;
}

/// يبني التصحيحات من التقرير: يغير الحقول المختارة بقيم المرجع.
/// [fields] = الحقول الي تريد تصححها (فارغة = كلها).
/// [includeSpelling] = يصحح الكتابة حتى لو المعنى نفسه.
/// [includeConflicts] = يطبق حتى على الحالات المتعارضة (افتراضياً لا).
Map<TableFile, List<CellEdit>> buildCorrections(
  CheckReport report, {
  Set<String> fields = const {},
  bool includeSpelling = true,
  bool includeConflicts = false,
}) {
  final out = <TableFile, List<CellEdit>>{};
  for (final s in report.sheets) {
    for (final r in s.rows) {
      if (r.status == RowStatus.conflict && !includeConflicts) continue;
      for (final d in r.diffs) {
        if (d.spellingOnly && !includeSpelling) continue;
        if (fields.isNotEmpty && !fields.contains(d.field)) continue;
        (out[s.file] ??= []).add(
          CellEdit(sheetIndex: s.sheet.index, row: r.row, col: d.col, value: d.reference),
        );
      }
    }
  }
  return out;
}
