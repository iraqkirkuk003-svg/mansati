import '../ar_text.dart';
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
    this.fileMore = false,
  });

  /// الملف أكمل من المرجع (مثل اسم الأم ثلاثي بالملف وثنائي بالمرجع): نفس الشي بس الملف بيه زيادة،
  /// فما يتصحح (حتى ما نقصّر الاسم) إلا إذا المستخدم اختار.
  final bool fileMore;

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
    this.keyFix = false,
  });

  /// انلگى بالاسم الكامل (مطابق حرفياً وما يتكرر بالمرجع) ورقم المطابقة مختلف أو فارغ:
  /// نفس الشخص، فيتصحح إذا اخترت الرقم من حقول الملف.
  final bool keyFix;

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
  RefRecord(this.values, this.source, {this.fromImage = false, this.uncertain = const {}, this.sheets = const {}});

  /// جداول المرجع الي جا منها (sheetId)، حتى نربط جدول بجدول.
  final Set<String> sheets;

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
    this.fixFields,
  });

  /// الحقول الي اخترتها تتصحح بهذا الملف (null = كل الي تقارنت).
  final Set<String>? fixFields;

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
    this.fileFields = const {},
    this.targetSheets,
    this.sheetPairs = const {},
  });

  /// حقول التصحيح لكل ملف (اسم الملف ← الحقول). ملف ما إله اختيار ياخذ [compareFields].
  final Map<String, Set<String>> fileFields;

  /// جداول الملفات الي تتدقق (sheetId). null = كلها.
  final Set<String>? targetSheets;

  /// ربط جدول بجدول: جدول الملف (sheetId) ← جداول المرجع الي يتدقق عليها بس. فارغ = كل المرجع.
  final Map<String, Set<String>> sheetPairs;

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

/// قيمة متساوية حسب نوع الحقل (الرتبة والمحافظة بأشكال كتابتها).
bool sameFieldValue(String field, String a, String b) {
  if (sameValue(a, b)) return true;
  if (field == 'rank' || field == 'rank_est') return rankKey(a) == rankKey(b);
  if (field == 'gov') return govKey(a) == govKey(b);
  return false;
}

/// سجلات نفس الشخص من أكثر من مرجع (أو ورقة) بدون تعارض: سجل واحد بكل حقولهم.
RefRecord mergeRecords(List<RefRecord> recs) {
  if (recs.length == 1) return recs.first;
  final v = <String, String>{};
  for (final r in recs) {
    for (final e in r.values.entries) {
      if (isBlankValue(e.value)) continue;
      v.putIfAbsent(e.key, () => e.value);
    }
  }
  return RefRecord(v, recs.map((r) => r.source).join(' + '),
      fromImage: recs.any((r) => r.fromImage),
      uncertain: {for (final r in recs) ...r.uncertain},
      sheets: {for (final r in recs) ...r.sheets});
}

/// المرجع مقسوم على أكثر من ملف أو ورقة (مثلاً ملف بيه المنصب والرتبة وملف بيه التولد واسم الأم):
/// نفس الشخص (نفس الرقم الإحصائي/الوظيفي/الهوية) من جداول مختلفة يصير سجل واحد بكل الحقول،
/// بشرط ما يتعارضون. التكرار داخل نفس الجدول يبقى مثل ما هو (حتى ينكشف).
List<RefRecord> mergeAcrossSheets(List<RefRecord> recs) {
  const ids = ['stat', 'jobno', 'idno'];
  final idField = ids.firstWhere((f) => recs.where((r) => r.values.containsKey(f)).length > recs.length / 2, orElse: () => '');
  if (idField.isEmpty) return recs;
  final groups = <String, List<RefRecord>>{};
  final out = <RefRecord>[];
  final order = <Object>[];
  for (final r in recs) {
    final v = r.values[idField];
    if (v == null || isBlankValue(v)) {
      order.add(r);
      continue;
    }
    final k = matchKey(idField, v);
    final g = groups[k];
    if (g == null) {
      groups[k] = [r];
      order.add(k);
    } else {
      g.add(r);
    }
  }
  for (final o in order) {
    if (o is RefRecord) {
      out.add(o);
      continue;
    }
    final g = groups[o]!;
    // من جداول مختلفة وكل جدول مرة وحدة وبدون تعارض ← سجل واحد
    final sheets = [for (final r in g) ...r.sheets];
    if (g.length > 1 && sheets.toSet().length == sheets.length && _allSame(g)) {
      out.add(mergeRecords(g));
    } else {
      out.addAll(g);
    }
  }
  return out;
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

/// صف يعيد عناوين الجدول (ملفات تنطبع صفحات وكل صفحة بيها العناوين من جديد).
bool _isHeaderRepeat(List<String> row, TableFrame fr) {
  var same = 0, filled = 0;
  for (var c = 0; c < row.length && c < fr.headers.length; c++) {
    if (row[c].trim().isEmpty || fr.headers[c].trim().isEmpty) continue;
    filled++;
    if (compareKey(row[c]) == compareKey(fr.headers[c])) same++;
  }
  return filled > 0 && same >= 2 && same * 2 >= filled;
}

/// قيم الصف حسب الحقول (حتى نعرف إذا سطر مجموع).
Map<String, String> _rowMap(List<String> row, List<String> fields) => {
      for (var c = 0; c < row.length && c < fields.length; c++)
        if (fields[c].isNotEmpty && fields[c] != 'seq' && row[c].trim().isNotEmpty) fields[c]: row[c].trim(),
    };

/// عدد صفوف البيانات بجدول (بدون الفارغة والعناوين المتكررة وسطر المجموع).
int dataRowCount(TableSheet s) {
  final fr = s.frame;
  if (fr.headerRow < 0) return 0;
  var n = 0;
  for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
    final row = s.rows[r];
    if (row.every((c) => c.trim().isEmpty) || _isHeaderRepeat(row, fr) || _isTotalsRow(_rowMap(row, fr.fields))) continue;
    n++;
  }
  return n;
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
        if (_isHeaderRepeat(row, fr)) continue;
        final m = <String, String>{};
        for (var c = 0; c < row.length && c < fields.length; c++) {
          final f2 = fields[c];
          if (f2.isEmpty || f2 == 'seq') continue;
          final v = row[c].trim();
          if (v.isEmpty) continue;
          m.putIfAbsent(f2, () => v);
        }
        final src = srcCol >= 0 && srcCol < row.length && row[srcCol].trim().isNotEmpty ? ' / ${row[srcCol].trim()}' : '';
        // عنوان مدموج فوك عمودين بيهم بيانات (مثل المنصب + المكان): القيمة الكاملة = الأجزاء مجموعة
        for (final g in fr.groups.entries) {
          final parts = [for (final c in g.value) if (c < row.length && row[c].trim().isNotEmpty) row[c].trim()];
          if (parts.isNotEmpty) m.putIfAbsent(g.key, () => parts.join(' '));
        }
        if (m.isNotEmpty && !_isTotalsRow(m)) {
          final unsure = <String>{};
          if (doubtCol >= 0 && doubtCol < row.length) {
            for (final name in row[doubtCol].split(RegExp(r'[،,]'))) {
              final i = fr.headers.indexWhere((h) => compareKey(h) == compareKey(name));
              if (i >= 0 && i < fields.length && fields[i].isNotEmpty) unsure.add(fields[i]);
            }
          }
          out.add(RefRecord(m, '${f.name} / ${s.name} / صف ${r + 1}$src',
              fromImage: srcCol >= 0 || doubtCol >= 0, uncertain: unsure, sheets: {sheetId(f, s)}));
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
  final allRecords = mergeAcrossSheets(collectReference(refs, options));
  var records = allRecords;
  final usedRefs = <RefRecord>{};
  // فهرس أول 3 كلمات من الاسم: الثلاثي والرباعي يشتركون بيها، فما نمر على كل المرجع لكل صف
  Map<String, List<RefRecord>> prefixIndex(List<RefRecord> recs) {
    final out = <String, List<RefRecord>>{};
    for (final rec in recs) {
      final v = rec.values['name'];
      if (v == null) continue;
      final t = nameTokens(v);
      if (t.length >= 3) (out[t.take(3).join(' ')] ??= []).add(rec);
    }
    return out;
  }
  final allPrefix = prefixIndex(allRecords);
  var byPrefix = allPrefix;
  List<RefRecord> prefixMatches(String name) {
    final t = nameTokens(name);
    if (t.length < 3) return const [];
    return [
      for (final rc in byPrefix[t.take(3).join(' ')] ?? const <RefRecord>[])
        if (namePrefixMatch(rc.values['name']!, name)) rc,
    ];
  }
  final results = <SheetResult>[];

  for (final f in targets) {
    // جداول جنب بعض بنفس الورقة تتدقق كل وحدة لوحدها
    for (final s in [for (final sh in f.sheets) ...sheetBlocks(sh)]) {
      if (s.hidden) continue;
      final tid = sheetId(f, s);
      if (options.targetSheets != null && !options.targetSheets!.contains(tid)) continue;
      final fr = s.frame;
      if (fr.headerRow < 0) {
        results.add(SheetResult(file: f, sheet: s, keyField: '', rows: [], comparedFields: []));
        continue;
      }
      // جدول مربوط بجداول معينة من المرجع: يتدقق عليها بس
      final pair = options.sheetPairs[tid];
      if (pair == null || pair.isEmpty) {
        records = allRecords;
        byPrefix = allPrefix;
      } else {
        records = [for (final r in allRecords) if (r.sheets.any(pair.contains)) r];
        byPrefix = prefixIndex(records);
      }
      // الحقول الي تتقارن وتتصحح بهذا الملف
      final only = options.fileFields[f.name] ?? options.compareFields;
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
      final frx = TableFrame(fr.headerRow, fr.headers, fields, labels: fr.labels);

      // صفوف نفس المفتاح بالملف نفسه (شخص منكتب مرتين)
      final seen = <String, List<int>>{};
      final dataRows = <int>[];
      for (var r = fr.headerRow + 1; r < s.rows.length; r++) {
        final row = s.rows[r];
        if (row.every((c) => c.trim().isEmpty)) continue;
        if (_isHeaderRepeat(row, fr)) continue;
        if (_isTotalsRow(_rowMap(row, fields))) continue;
        dataRows.add(r);
        final kParts = [for (final c in keyCols) c < row.length ? row[c].trim() : ''];
        if (kParts.any((p) => p.isEmpty)) continue;
        final k = [for (var i = 0; i < keys.length; i++) matchKey(keys[i], kParts[i])].join('|');
        (seen[k] ??= []).add(r);
      }

      for (final r in dataRows) {
        final row = s.rows[r];
        final kParts = [for (final c in keyCols) c < row.length ? row[c].trim() : ''];
        final emptyKey = kParts.any((p) => p.isEmpty);
        final kRaw = emptyKey ? '(${keyLabel(key)} فارغ)' : kParts.join(' + ');
        final k = emptyKey ? '' : [for (var i = 0; i < keys.length; i++) matchKey(keys[i], kParts[i])].join('|');
        final hits = emptyKey ? const <RefRecord>[] : (byKey[k] ?? const <RefRecord>[]);
        final dup = emptyKey ? const <int>[] : (seen[k] ?? const <int>[]);
        final dupNote = dup.length > 1
            ? 'مكرر في هذا الملف ${_times(dup.length)} (الصفوف ${dup.map((x) => x + 1).join('، ')})'
            : '';

        if (hits.length > 1 && !_allSame(hits)) {
          rows.add(RowResult(
            row: r,
            status: RowStatus.conflict,
            key: kRaw,
            note: [
              'مكرر في المرجع ${_times(hits.length)} بمعلومات مختلفة',
              if (dupNote.isNotEmpty) dupNote,
            ].join('، '),
          ));
          usedRefs.addAll(hits);
          continue;
        }

        if (hits.isNotEmpty) {
          final rec = hits.first;
          // نفس الشخص مكرر بالمرجع بنفس المعلومات (مثلاً بورقتين): كلهم انلگوا
          usedRefs.addAll(hits);
          final diffs = _compare(row, frx, rec, compared, only);
          final real = diffs.where((d) => !d.spellingOnly && !d.fileMore).isNotEmpty;
          rows.add(RowResult(
            row: r,
            // شخص منكتب مرتين بنفس الملف: نبين الفروقات بس ما نصحح تلقائياً، القرار إلك
            status: dupNote.isNotEmpty ? RowStatus.conflict : (real ? RowStatus.diff : RowStatus.match),
            key: kRaw,
            diffs: diffs,
            refRecord: rec,
            note: dupNote,
          ));
          continue;
        }

        // المطابقة بالاسم: إذا ما انلگى حرفياً، نجرب الاسم الثلاثي ويه الرباعي
        if (!emptyKey && keys.length == 1 && key == 'name') {
          final near = prefixMatches(kParts.first);
          if (near.length == 1) {
            final rec = near.first;
            usedRefs.add(rec);
            final diffs = _compare(row, frx, rec, compared, only, forceInclude: {'name'});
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

        // ما لگيناه بالمفتاح (أو المفتاح فارغ): نجرب بالاسم حتى نكشف رقم غلط أو ناقص
        if (keys.length == 1 && key != 'name' && nameCol >= 0 && nameCol < row.length && row[nameCol].trim().isNotEmpty) {
          var byN = byName[compareKey(row[nameCol])] ?? const <RefRecord>[];
          // الاسم الكامل مطابق حرفياً ووحيد بالمرجع = نفس الشخص أكيد
          final exact = byN.length == 1;
          if (byN.isEmpty) {
            byN = prefixMatches(row[nameCol]);
          }
          if (byN.length == 1) {
            final rec = byN.first;
            usedRefs.add(rec);
            final diffs = _compare(row, frx, rec, compared, only,
                forceInclude: keys.toSet(), keyDoubt: rec.fromImage ? keys.toSet() : const {});
            rows.add(RowResult(
              row: r,
              status: RowStatus.conflict,
              key: emptyKey ? row[nameCol].trim() : kRaw,
              diffs: diffs,
              refRecord: rec,
              keyFix: exact && dupNote.isEmpty && !rec.fromImage,
              note: [
                emptyKey
                    ? 'عُثر عليه بالاسم الكامل، و${fieldLabel(key)} فارغ في الملف'
                    : 'عُثر عليه بالاسم الكامل، لكن ${fieldLabel(key)} مختلف عن المرجع',
                if (!exact) 'الاسم غير مطابق حرفياً (ناقص أو زائد)، تأكد أنه الشخص نفسه',
              ].join('، '),
            ));
            continue;
          }
          if (byN.length > 1) {
            rows.add(RowResult(
              row: r,
              status: RowStatus.conflict,
              key: emptyKey ? row[nameCol].trim() : kRaw,
              note: '${emptyKey ? '${fieldLabel(key)} فارغ، و' : '${fieldLabel(key)} غير موجود في المرجع، و'}الاسم مكرر في المرجع ${_times(byN.length)}',
            ));
            continue;
          }
        }
        rows.add(RowResult(
          row: r,
          status: RowStatus.missing,
          key: kRaw,
          note: emptyKey ? '${keyLabel(key)} فارغ، ولم يُعثر عليه في المرجع' : 'غير موجود في المرجع',
        ));
      }
      results.add(SheetResult(
        file: f,
        sheet: s,
        keyField: key,
        rows: rows,
        comparedFields: compared.toList(),
        fixFields: only,
      ));
    }
  }

  final notFound = allRecords.where((r) => !usedRefs.contains(r)).toList();
  return CheckReport(results, notFound, allRecords.length);
}
bool _allSame(List<RefRecord> recs) {
  for (var i = 0; i < recs.length; i++) {
    for (var j = i + 1; j < recs.length; j++) {
      for (final e in recs[i].values.entries) {
        final v = recs[j].values[e.key];
        if (v == null || isBlankValue(v) || isBlankValue(e.value)) continue;
        if (!sameFieldValue(e.key, v, e.value)) return false;
      }
    }
  }
  return true;
}

/// الحقول النصية الي نصحح كتابتها حسب المرجع حتى لو المعنى نفسه.
const _textual = {'name', 'mother', 'rank', 'unit', 'class', 'gov', 'cert', 'address'};

List<CellDiff> _compare(List<String> row, TableFrame fr, RefRecord rec, Set<String> compared, Set<String>? only,
    {Set<String> forceInclude = const {}, Set<String> keyDoubt = const {}}) {
  final out = <CellDiff>[];
  // نمشي على كل الأعمدة حتى لو الصف أقصر (خلايا فارغة بآخره ما تنقرا): الفارغ يتقارن ويه المرجع
  final done = <String>{};
  for (var c = 0; c < fr.fields.length; c++) {
    final field = fr.fields[c];
    if (field.isEmpty || field == 'seq') continue;
    if (only != null && !only.contains(field) && !forceInclude.contains(field)) continue;
    // عمودين لنفس الحقل: الأول بس يتقارن (مثل الثاني بالمرجع)
    if (!done.add(field)) continue;
    final rv = rec.values[field];
    if (rv == null || isBlankValue(rv)) continue;
    compared.add(field);
    final raw = c < row.length ? row[c] : '';
    final tv = raw.trim();
    // الرتب: "ن ض/ممتازة" = "نائب ضابط / د ممتازة" (اختلاف كتابة بس)
    // والمحافظات: "الديوانية" = "القادسية"، "كربلاء المقدسة" = "كربلاء"، "محافظة بغداد" = "بغداد"
    final rankSame = ((field == 'rank' || field == 'rank_est') && rankKey(tv) == rankKey(rv)) ||
        (field == 'gov' && tv.isNotEmpty && govKey(tv) == govKey(rv));
    // الملف أطول وبدايته نفس المرجع (اسم رباعي/ثلاثي مقابل ثنائي): الملف أكمل، ما نقصّره
    if ((field == 'name' || field == 'mother') && _fileLonger(tv, rv)) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.labels[c]),
        target: tv,
        reference: rv.trim(),
        fileMore: true,
      ));
      continue;
    }
    // الملف أطول، والكلمات المشتركة بيها فرق حرف أو حرفين (جنان محمود كريم ← حنان محمود):
    // نصحح الكلمات المشتركة من المرجع ونبقي الزيادة الي بالملف (حنان محمود كريم)، حتى ما يضيع الاسم الثالث
    if ((field == 'name' || field == 'mother') && !sameValue(tv, rv)) {
      final merged = _mergeLonger(tv, rv);
      if (merged != null) {
        out.add(CellDiff(
          col: c,
          field: field,
          label: fieldLabel(field, fallback: fr.labels[c]),
          target: tv,
          reference: merged,
          doubtful: rec.fromImage,
        ));
        continue;
      }
    }
    if (!sameValue(tv, rv) && !rankSame) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.labels[c]),
        target: tv,
        reference: _likeTarget(tv, rv.trim()),
        doubtful: rec.fromImage &&
            (rec.uncertain.contains(field) ||
                // الرقم الي نطابق عليه وانلگى الشخص بالاسم: من صورة ما نعتمده (رقم مقروء غلط يخرب الملف)
                keyDoubt.contains(field) ||
                (tv.isNotEmpty && _imageMisread(tv, rv)) ||
                // قراءة صورة طلعت بعمود المحافظة شي مو محافظة (لقب، اسم…) = صف مزحوم
                (field == 'gov' && !isKnownGov(rv))),
      ));
    } else if (_ws(raw) != _ws(rv) &&
        (_textual.contains(field) || rankSame) &&
        // الرتبة: "ن ض/6" = "ن ض/ 6" (مسافة بس، مو تصحيح)
        !(rankSame && raw.replaceAll(RegExp(r'\s'), '') == rv.replaceAll(RegExp(r'\s'), ''))) {
      out.add(CellDiff(
        col: c,
        field: field,
        label: fieldLabel(field, fallback: fr.labels[c]),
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

/// المسافات (مسافتين = وحدة، وبالأطراف) مو فرق كتابة.
/// رقم المرجع بشكل أرقام الملف: الملف مكتوب 706000 (بدون فواصل) والمرجع 760,000 ← 760000.
String _likeTarget(String tv, String rv) {
  // "ن ض/ 5" من الصورة والملف مكتوب "ن ض/4": نكتبها "ن ض/5" مثل الملف
  if (tv.contains('/') && !RegExp(r'\s/|/\s').hasMatch(tv)) rv = rv.replaceAll(RegExp(r'\s*/\s*'), '/');
  if (tv.isEmpty || numberValue(tv) == null || numberValue(rv) == null) return rv;
  if (tv.contains(',') || tv.contains('٬') || !RegExp(r'[,٬]').hasMatch(rv)) return rv;
  return rv.replaceAll(RegExp(r'[,٬\s]'), '');
}

String _ws(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// كلمات الاسم ويّا كم كلمة أصلية أخذت كل وحدة (عبد + اسم = كلمة وحدة من كلمتين).
List<(String token, int words)> _tokenSpans(String name) {
  final words = _ws(name).split(' ').where((w) => w.isNotEmpty).toList();
  final out = <(String, int)>[];
  for (var i = 0; i < words.length; i++) {
    final w = normalizeText(words[i]).replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
    if ((w == 'عبد' || w == 'ابو' || w == 'ام') && i + 1 < words.length) {
      out.add((w + normalizeText(words[i + 1]), 2));
      i++;
    } else if (w.isNotEmpty) {
      out.add((w, 1));
    }
  }
  return out;
}

/// الملف أطول من المرجع وكل كلمة مشتركة نفسها أو بيها فرق حرف أو حرفين:
/// يرجع كلمات المرجع + الكلمات الزايدة من الملف. غير هيچ null.
String? _mergeLonger(String file, String ref) {
  final f = _tokenSpans(file), r = _tokenSpans(ref);
  if (r.isEmpty || f.length <= r.length) return null;
  for (var i = 0; i < r.length; i++) {
    final a = f[i].$1, b = r[i].$1;
    if (a == b) continue;
    final d = _lev(a, b);
    if (d > 2 || d > (a.length > b.length ? a.length : b.length) / 3) return null;
  }
  final used = f.take(r.length).fold<int>(0, (n, t) => n + t.$2);
  final words = _ws(file).split(' ');
  return '${_ws(ref)} ${words.skip(used).join(' ')}';
}

/// كلمات المرجع هي بداية كلمات الملف، والملف أطول (امينه محمد عبود ← امينه محمد).
bool _fileLonger(String file, String ref) {
  bool prefix(List<String> f, List<String> r) {
    if (r.isEmpty || f.length <= r.length) return false;
    for (var i = 0; i < r.length; i++) {
      if (f[i] != r[i]) return false;
    }
    return true;
  }
  // بالكلمات الموحدة (عبد + اسم كلمة وحدة)، أو بالكلمات مثل ما مكتوبة (حياة عبد ← حياة عبد وطبان)
  List<String> words(String s) => [
        for (final w in normalizeText(s).replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ').split(' '))
          if (w.isNotEmpty) w,
      ];
  return prefix(nameTokens(file), nameTokens(ref)) || prefix(words(file), words(ref));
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
/// فرق قيمة من صورة يحتمل يكون غلط قراءة:
/// - الفرق بالأرقام بس (ن ض/4 ← ن ض/5، 706000 ← 760000) والقراءتين اتفقت عليه: فرق حقيقي، مو مشكوك
/// - الاسم بالمرجع أطول، وكلماته الأولى تختلف عن الملف بحرف أو حرفين (مطرك ← مطرل الدراجي): مشكوك
bool _imageMisread(String tv, String rv) {
  String noDigits(String s) => compareKey(s).replaceAll(RegExp(r'[0-9٠-٩]'), '');
  if (RegExp(r'[0-9٠-٩]').hasMatch(normalizeText(tv + rv)) && noDigits(tv) == noDigits(rv)) return false;
  if (likelyMisread(tv, rv)) return true;
  final ft = normalizeText(tv).trim().split(RegExp(r'\s+')), rt = normalizeText(rv).trim().split(RegExp(r'\s+'));
  if (ft.length < rt.length && ft.isNotEmpty) {
    final head = rt.take(ft.length).join(' ');
    if (compareKey(head) != compareKey(ft.join(' ')) && likelyMisread(ft.join(' '), head)) return true;
  }
  return false;
}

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
/// رقم ثابت لخلية فرق (الملف، الجدول، الصف، العمود): للمعاينة، وإلغاء أو إضافة تصحيح خلية وحدة.
String cellId(SheetResult s, RowResult r, CellDiff d) => '${s.file.name}|${s.sheet.index}|${s.sheet.colOffset}|${r.row}|${d.col}';

/// الفروقات الي راح تتصحح بالاختيارات الحالية.
/// [excluded]: خلايا المستخدم لغى تصحيحها (تنترك مثل ما هي)، حتى لو باقي الاختيارات تشملها.
/// [forced]: خلايا المستخدم اختار يصححها بنفسه (مشكوك بيها، الملف أكمل، حقل مو مختار...).
List<(SheetResult, RowResult, CellDiff)> selectCorrections(
  CheckReport report, {
  Set<String> fields = const {},
  bool includeSpelling = true,
  bool includeConflicts = false,
  bool includeDoubtful = false,
  bool includeFileMore = false,
  bool Function(SheetResult s, RowResult r, CellDiff d)? allow,
  Set<String> excluded = const {},
  Set<String> forced = const {},
}) {
  final out = <(SheetResult, RowResult, CellDiff)>[];
  for (final s in report.sheets) {
    for (final r in s.rows) {
      // الي انلگى بالاسم الكامل ورقمه غلط: يتصحح بس إذا اخترت حقول هذا الملف بنفسك (من شاشة الإعداد)
      final autoKeyFix = r.keyFix && s.fixFields != null;
      final rowOff = r.status == RowStatus.conflict && !includeConflicts && !autoKeyFix;
      for (final d in r.diffs) {
        final id = cellId(s, r, d);
        if (excluded.contains(id)) continue;
        if (forced.contains(id)) {
          out.add((s, r, d));
          continue;
        }
        if (rowOff) continue;
        // حقول هذا الملف بس (الرقم يتصحح إذا اخترته؛ ينعرض حتى لو ما اخترته)
        if (s.fixFields != null && !s.fixFields!.contains(d.field)) continue;
        if (d.spellingOnly && !includeSpelling) continue;
        if (d.doubtful && !includeDoubtful) continue;
        if (d.fileMore && !includeFileMore) continue;
        if (fields.isNotEmpty && !fields.contains(d.field)) continue;
        if (allow != null && !allow(s, r, d)) continue;
        out.add((s, r, d));
      }
    }
  }
  return out;
}

Map<TableFile, List<CellEdit>> buildCorrections(
  CheckReport report, {
  Set<String> fields = const {},
  bool includeSpelling = true,
  bool includeConflicts = false,
  bool markOnly = false,
  bool includeDoubtful = false,
  bool includeFileMore = false,
  bool Function(SheetResult s, RowResult r, CellDiff d)? allow,
  Set<String> excluded = const {},
  Set<String> forced = const {},
}) {
  final out = <TableFile, List<CellEdit>>{};
  for (final (s, r, d) in selectCorrections(report,
      fields: fields,
      includeSpelling: includeSpelling,
      includeConflicts: includeConflicts,
      includeDoubtful: includeDoubtful,
      includeFileMore: includeFileMore,
      allow: allow,
      excluded: excluded,
      forced: forced)) {
    (out[s.file] ??= []).add(
      CellEdit(sheetIndex: s.sheet.index, row: r.row, col: s.sheet.colOffset + d.col, value: markOnly ? d.target : d.reference, keepValue: markOnly),
    );
  }
  return out;
}

String _times(int n) => countAr(n, one: 'مرة واحدة', two: 'مرتين', few: 'مرات', many: 'مرة');
