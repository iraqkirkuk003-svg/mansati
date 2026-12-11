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
    this.doubtful = false,
  });

  /// المرجع مقروء من صورة والفرق صغير (حرف أو حرفين): ممكن غلط بقراءة الصورة مو بالملف،
  /// فما يتصحح تلقائياً إلا إذا المستخدم اختار.
  final bool doubtful;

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
  RefRecord(this.values, this.source, {this.fromImage = false, this.uncertain = const {}});

  /// مقروء من صورة بالذكاء (ممكن بيه غلط قراءة).
  final bool fromImage;

  /// حقول اختلفت بين قراءتين للصورة: أي تصحيح منها مشكوك فيه.
  final Set<String> uncertain;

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

/// اختياراتك للتدقيق.
class CheckOptions {
  const CheckOptions({
    this.keyFields = const [],
    this.compareFields,
    this.refSheets,
    this.columnMap = const {},
  });

  /// حقول المطابقة (حقل واحد أو أكثر سوة، مثل الاسم + رقم الهوية). فارغة = تلقائي.
  final List<String> keyFields;

  /// الحقول الي تتقارن. null = كل الحقول المشتركة.
  final Set<String>? compareFields;

  /// أوراق المرجع المستخدمة: "اسم الملف#رقم الورقة". null = كلها.
  final Set<String>? refSheets;

  /// ربط يدوي: عمود بالملف (بعد توحيد اسمه) ← حقل بالمرجع.
  final Map<String, String> columnMap;
}

String sheetId(TableFile f, TableSheet s) => '${f.name}#${s.index}@${s.colOffset}';

/// حقول ورقة بعد تطبيق الربط اليدوي.
List<String> effectiveFields(TableSheet s, Map<String, String> columnMap) {
  final fr = s.frame;
  return [
    for (var i = 0; i < fr.fields.length; i++) columnMap[compareKey(fr.headers[i])] ?? fr.fields[i],
  ];
}

/// سطر مجموع/إجمالي بآخر الجدول (مو شخص).
bool _isTotalsRow(Map<String, String> m) {
  if (m.keys.any((k) => const {'stat', 'jobno', 'idno', 'chassis', 'plate', 'weapon'}.contains(k))) return false;
  const words = ['المجموع', 'مجموع', 'الاجمالي', 'اجمالي', 'المجموعالكلي', 'total', 'sum'];
  return m.values.any((v) {
    final k = compareKey(v);
    return words.contains(k);
  });
}

/// اسم حقل المطابقة (يدعم المركب مثل stat+name).
String keyLabel(String key) => key.split('+').map((k) => fieldLabel(k)).join(' + ');

/// حقول أرقام تعريفية: تتقارن كأرقام (81158813 = 81158813.0 = ٨١١٥٨٨١٣ = 0081158813 = 8.1158813E7).
const _idFields = {'stat', 'jobno', 'idno', 'phone'};

/// مفتاح مطابقة لقيمة حسب نوع الحقل.
String matchKey(String field, String value) {
  final k = compareKey(value);
  if (!_idFields.contains(field)) return k;
  final n = normalizeText(value).replaceAll(RegExp(r'[\s,،]'), '');
  if (RegExp(r'^\d+(\.\d+)?e[+-]?\d+$').hasMatch(n)) {
    final d = double.tryParse(n);
    if (d != null && d == d.roundToDouble() && d.abs() < 1e18) return d.toInt().toString();
  }
  final m = RegExp(r'^0*(\d+?)(\.0+)?$').firstMatch(n);
  if (m != null) return m.group(1)!;
  return k;
}

/// كلمات الاسم بعد التوحيد (عبد + اسم تنحسب كلمة وحدة).
List<String> nameTokens(String name) {
  final words = normalizeText(name).replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ').split(' ')
    ..removeWhere((w) => w.isEmpty);
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if ((w == 'عبد' || w == 'ابو' || w == 'ام') && i + 1 < words.length) {
      out.add(w + words[++i]);
    } else {
      out.add(w);
    }
  }
  return out;
}

/// اسمين لنفس الشخص إذا واحد بداية الثاني (ثلاثي ويه رباعي)، بشرط 3 كلمات على الأقل.
bool namePrefixMatch(String a, String b) {
  final x = nameTokens(a), y = nameTokens(b);
  final n = x.length < y.length ? x.length : y.length;
  if (n < 3) return false;
  for (var i = 0; i < n; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

/// ترتيب الحقول المفضلة كمفتاح للمطابقة.
const keyPriority = ['stat', 'jobno', 'idno', 'chassis', 'plate', 'weapon', 'name'];

/// يجمع سجلات المرجع من كل الملفات المرجعية.
List<RefRecord> collectReference(List<TableFile> refs, [CheckOptions opt = const CheckOptions()]) {
  final out = <RefRecord>[];
  for (final f in refs) {
    for (final s in [for (final sh in f.sheets) ...sheetBlocks(sh)]) {
      final fr = s.frame;
      if (fr.headerRow < 0 || s.hidden) continue;
      if (opt.refSheets != null && !opt.refSheets!.contains(sheetId(f, s))) continue;
      final fields = effectiveFields(s, opt.columnMap);
      final srcCol = fr.headers.indexWhere((h) => compareKey(h) == compareKey(sourceColumnHeader));
      final doubtCol = fr.headers.indexWhere((h) => compareKey(h) == compareKey(doubtColumnHeader));
      for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
        final row = s.rows[r];
        if (row.every((c) => c.trim().isEmpty)) continue;
        final m = <String, String>{};
        for (var c = 0; c < row.length && c < fields.length; c++) {
          final f2 = fields[c];
          if (f2.isEmpty || f2 == 'seq') continue;
          final v = row[c].trim();
          if (v.isEmpty) continue;
          m.putIfAbsent(f2, () => v);
        }
        final src = srcCol >= 0 && srcCol < row.length && row[srcCol].trim().isNotEmpty ? ' / ${row[srcCol].trim()}' : '';
        if (m.isNotEmpty && !_isTotalsRow(m)) {
          final unsure = <String>{};
          if (doubtCol >= 0 && doubtCol < row.length) {
            for (final name in row[doubtCol].split(RegExp(r'[،,]'))) {
              final i = fr.headers.indexWhere((h) => compareKey(h) == compareKey(name));
              if (i >= 0 && i < fields.length && fields[i].isNotEmpty) unsure.add(fields[i]);
            }
          }
          out.add(RefRecord(m, '${f.name} / ${s.name} / صف ${r + 1}$src',
              fromImage: srcCol >= 0 || doubtCol >= 0, uncertain: unsure));
        }
      }
    }
  }
  return out;
}

/// التدقيق الكامل: كل ورقة بكل ملف تتطابق ويه المرجع.
/// [forcedKey] إذا تريد تحدد حقل المطابقة بنفسك.
CheckReport runCheck(List<TableFile> refs, List<TableFile> targets,
    {String? forcedKey, CheckOptions options = const CheckOptions()}) {
  final records = collectReference(refs, options);
  final usedRefs = <RefRecord>{};
  final results = <SheetResult>[];

  for (final f in targets) {
    // جداول جنب بعض بنفس الورقة تتدقق كل وحدة لوحدها
    for (final s in [for (final sh in f.sheets) ...sheetBlocks(sh)]) {
      if (s.hidden) continue;
      final fr = s.frame;
      if (fr.headerRow < 0) {
        results.add(SheetResult(file: f, sheet: s, keyField: '', rows: [], comparedFields: []));
        continue;
      }
      final fields = effectiveFields(s, options.columnMap);
      bool has(String x) => fields.contains(x);
      // حقول المطابقة
      List<String> keys;
      if (options.keyFields.isNotEmpty) {
        keys = options.keyFields.where(has).toList();
        if (keys.length != options.keyFields.length) keys = [];
      } else if (forcedKey != null && has(forcedKey)) {
        keys = [forcedKey];
      } else {
        final k = keyPriority.firstWhere(
          (k) => has(k) && records.any((r) => r.values.containsKey(k)),
          orElse: () => '',
        );
        keys = k.isEmpty ? [] : [k];
      }
      if (keys.isEmpty) {
        results.add(SheetResult(file: f, sheet: s, keyField: '', rows: [], comparedFields: []));
        continue;
      }
      final key = keys.join('+');
      String? recKey(RefRecord r) {
        final parts = <String>[];
        for (final k in keys) {
          final v = r.values[k];
          if (v == null || v.trim().isEmpty) return null;
          parts.add(matchKey(k, v));
        }
        return parts.join('|');
      }

      // فهارس المرجع
      final byKey = <String, List<RefRecord>>{};
      final byName = <String, List<RefRecord>>{};
      for (final rec in records) {
        final kv = recKey(rec);
        if (kv != null) (byKey[kv] ??= []).add(rec);
        final nv = rec.values['name'];
        if (nv != null) (byName[compareKey(nv)] ??= []).add(rec);
      }

      final keyCols = [for (final k in keys) fields.indexOf(k)];
      final nameCol = fields.indexOf('name');
      final compared = <String>{};
      final rows = <RowResult>[];
      final frx = TableFrame(fr.headerRow, fr.headers, fields);

      for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
        final row = s.rows[r];
        if (row.every((c) => c.trim().isEmpty)) continue;
        final kParts = [for (final c in keyCols) c < row.length ? row[c].trim() : ''];
        if (kParts.any((p) => p.isEmpty)) continue;
        final kRaw = kParts.join(' + ');
        final k = [for (var i = 0; i < keys.length; i++) matchKey(keys[i], kParts[i])].join('|');
        final hits = byKey[k] ?? const [];

        if (hits.length > 1 && !_allSame(hits)) {
          rows.add(RowResult(
            row: r,
            status: RowStatus.conflict,
            key: kRaw,
            note: 'مكرر في المرجع ${hits.length} مرات بمعلومات مختلفة',
          ));
          usedRefs.addAll(hits);
          continue;
        }

        if (hits.isNotEmpty) {
          final rec = hits.first;
          // نفس الشخص مكرر بالمرجع بنفس المعلومات (مثلاً بورقتين): كلهم انلگوا
          usedRefs.addAll(hits);
          final diffs = _compare(row, frx, rec, compared, options.compareFields);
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

        // المطابقة بالاسم: إذا ما انلگى حرفياً، نجرب الاسم الثلاثي ويه الرباعي
        if (keys.length == 1 && key == 'name') {
          final near = records.where((rc) {
            final v = rc.values['name'];
            return v != null && namePrefixMatch(v, kParts.first);
          }).toList();
          if (near.length == 1) {
            final rec = near.first;
            usedRefs.add(rec);
            final diffs = _compare(row, frx, rec, compared, options.compareFields, forceInclude: {'name'});
            rows.add(RowResult(
              row: r,
              status: RowStatus.conflict,
              key: kRaw,
              diffs: diffs,
              refRecord: rec,
              note: 'الاسم في المرجع: ${rec.values['name']} (ناقص أو زائد، تأكد أنه الشخص نفسه)',
            ));
            continue;
          }
        }

        // ما لگيناه بالمفتاح: نجرب بالاسم حتى نكشف رقم غلط
        if (keys.length == 1 && key != 'name' && nameCol >= 0 && nameCol < row.length && row[nameCol].trim().isNotEmpty) {
          var byN = byName[compareKey(row[nameCol])] ?? const <RefRecord>[];
          if (byN.isEmpty) {
            byN = records.where((rc) {
              final v = rc.values['name'];
              return v != null && namePrefixMatch(v, row[nameCol]);
            }).toList();
          }
          if (byN.length == 1) {
            final rec = byN.first;
            usedRefs.add(rec);
            final diffs = _compare(row, frx, rec, compared, options.compareFields, forceInclude: keys.toSet());
            rows.add(RowResult(
              row: r,
              status: RowStatus.conflict,
              key: kRaw,
              diffs: diffs,
              refRecord: rec,
              note: 'الاسم موجود في المرجع لكن ${fieldLabel(key)} مختلف',
            ));
            continue;
          }
        }
        rows.add(RowResult(row: r, status: RowStatus.missing, key: kRaw, note: 'غير موجود في المرجع'));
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

List<CellDiff> _compare(List<String> row, TableFrame fr, RefRecord rec, Set<String> compared, Set<String>? only,
    {Set<String> forceInclude = const {}}) {
  final out = <CellDiff>[];
  for (var c = 0; c < fr.fields.length && c < row.length; c++) {
    final field = fr.fields[c];
    if (field.isEmpty || field == 'seq') continue;
    if (only != null && !only.contains(field) && !forceInclude.contains(field)) continue;
    final rv = rec.values[field];
    if (rv == null || isBlankValue(rv)) continue;
    compared.add(field);
    final raw = row[c];
    final tv = raw.trim();
    // الرتب: "ن ض/ممتازة" = "نائب ضابط / د ممتازة" (اختلاف كتابة بس)
    // والمحافظات: "الديوانية" = "القادسية"، "كربلاء المقدسة" = "كربلاء"، "محافظة بغداد" = "بغداد"
    final rankSame = ((field == 'rank' || field == 'rank_est') && rankKey(tv) == rankKey(rv)) ||
        (field == 'gov' && tv.isNotEmpty && govKey(tv) == govKey(rv));
    if (!sameValue(tv, rv) && !rankSame) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.headers[c]),
        target: tv,
        reference: rv.trim(),
        doubtful: rec.fromImage &&
            (rec.uncertain.contains(field) ||
                (tv.isNotEmpty && likelyMisread(tv, rv)) ||
                // قراءة صورة طلعت بعمود المحافظة شي مو محافظة (لقب، اسم…) = صف مزحوم
                (field == 'gov' && !isKnownGov(rv))),
      ));
    } else if (raw != rv.trim() && (_textual.contains(field) || rankSame)) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.headers[c]),
        target: tv,
        reference: rv.trim(),
        spellingOnly: true,
        // من صورة: الفرق بالهمزات أو ة/ه أو ى/ي ممكن يكون من القراءة مو من الملف
        doubtful: rec.fromImage &&
            !rankSame &&
            raw.replaceAll(RegExp(r'\s+'), ' ').trim() != rv.replaceAll(RegExp(r'\s+'), ' ').trim(),
      ));
    }
  }
  return out;
}

/// تعديل خلية واحدة.
class CellEdit {
  CellEdit({required this.sheetIndex, required this.row, required this.col, required this.value, this.keepValue = false});
  final int sheetIndex;
  final int row;
  final int col;
  final String value;

  /// تظليل بس: الخلية تبقى بقيمتها الأصلية وتتلون.
  final bool keepValue;
}

/// فرق صغير بين قيمتين (حرف أو حرفين، أو نفس الأرقام) = يشبه غلط قراءة صورة.
bool likelyMisread(String a, String b) {
  final x = compareKey(a), y = compareKey(b);
  if (x.isEmpty || y.isEmpty) return false;
  final d = _lev(x, y);
  final len = x.length > y.length ? x.length : y.length;
  return d <= 2 || d / len <= 0.25;
}

int _lev(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      final del = prev[j] + 1, ins = cur[j - 1] + 1, sub = prev[j - 1] + cost;
      cur[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// يبني التصحيحات من التقرير: يغير الحقول المختارة بقيم المرجع.
/// [fields] = الحقول الي تريد تصححها (فارغة = كلها).
/// [includeSpelling] = يصحح الكتابة حتى لو المعنى نفسه.
/// [includeConflicts] = يطبق حتى على الحالات المتعارضة (افتراضياً لا).
/// [markOnly] = يظلل الخلايا المختلفة بس، بدون ما يغير قيمها.
/// [allow] = تعليمات المستخدم: ترجع false للخلية الي لازم تبقى مثل ما هي.
Map<TableFile, List<CellEdit>> buildCorrections(
  CheckReport report, {
  Set<String> fields = const {},
  bool includeSpelling = true,
  bool includeConflicts = false,
  bool markOnly = false,
  bool includeDoubtful = false,
  bool Function(SheetResult s, RowResult r, CellDiff d)? allow,
}) {
  final out = <TableFile, List<CellEdit>>{};
  for (final s in report.sheets) {
    for (final r in s.rows) {
      if (r.status == RowStatus.conflict && !includeConflicts) continue;
      for (final d in r.diffs) {
        if (d.spellingOnly && !includeSpelling) continue;
        if (d.doubtful && !includeDoubtful) continue;
        if (fields.isNotEmpty && !fields.contains(d.field)) continue;
        if (allow != null && !allow(s, r, d)) continue;
        (out[s.file] ??= []).add(
          CellEdit(sheetIndex: s.sheet.index, row: r.row, col: s.sheet.colOffset + d.col, value: markOnly ? d.target : d.reference, keepValue: markOnly),
        );
      }
    }
  }
  return out;
}
