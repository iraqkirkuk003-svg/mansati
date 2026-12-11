import '../ai/groq_client.dart';
import '../normalize.dart';
import 'checker.dart';

/// تعليمات المستخدم للمدقق الذكي (يكتبها بكلامه): شنو يصحح، شنو يترك، وبأي شروط.
/// الذكاء يحولها لقواعد، والقواعد تنطبق بدقة على كل خلية قبل التصحيح.

/// قاعدة وحدة: "صحّح" أو "اترك" لحقول معينة، بملفات/أوراق معينة، بشرط اختياري.
class CheckRule {
  CheckRule({
    required this.skip,
    this.fields = const {},
    this.files = const [],
    this.sheets = const [],
    this.condSource = 'file',
    this.condField,
    this.condOp = '',
    this.condValue = '',
    this.diff = 'any',
    this.explain = '',
  });

  /// true = اترك (لا تصحح)، false = صحّح.
  final bool skip;

  /// الحقول (فارغة = كل الحقول).
  final Set<String> fields;

  /// جزء من اسم الملف / الورقة (فارغة = الكل).
  final List<String> files;
  final List<String> sheets;

  /// شرط على قيمة بالصف: من الملف أو من المرجع.
  final String condSource;
  final String? condField;

  /// eq / contains / starts / empty / notEmpty
  final String condOp;
  final String condValue;

  /// نوع الاختلاف: any / spelling / real / fileEmpty / fileLonger / fileShorter
  final String diff;

  /// شرح القاعدة بالعربي (يطلع للمستخدم حتى يتأكد).
  final String explain;

  bool matches(SheetResult s, RowResult r, CellDiff d) {
    if (fields.isNotEmpty && !fields.contains(d.field)) return false;
    if (files.isNotEmpty && !files.any((f) => compareKey(s.file.name).contains(compareKey(f)))) return false;
    if (sheets.isNotEmpty && !sheets.any((f) => compareKey(s.sheet.name).contains(compareKey(f)))) return false;
    if (!_diffMatches(d)) return false;
    if (condField != null && condOp.isNotEmpty) {
      final v = condSource == 'ref' ? (r.refRecord?.values[condField] ?? '') : fileValue(s, r, condField!);
      final a = compareKey(v), b = compareKey(condValue);
      final ok = switch (condOp) {
        'eq' => a == b || (condField!.startsWith('rank') && rankKey(v) == rankKey(condValue)),
        'contains' => b.isNotEmpty && a.contains(b),
        'starts' => b.isNotEmpty && a.startsWith(b),
        'empty' => v.trim().isEmpty,
        'notEmpty' => v.trim().isNotEmpty,
        _ => true,
      };
      if (!ok) return false;
    }
    return true;
  }

  bool _diffMatches(CellDiff d) {
    switch (diff) {
      case 'spelling':
        return d.spellingOnly;
      case 'real':
        return !d.spellingOnly;
      case 'fileEmpty':
        return d.target.trim().isEmpty;
      case 'fileLonger':
      case 'fileShorter':
        final t = nameTokens(d.target), rf = nameTokens(d.reference);
        final (big, small) = diff == 'fileLonger' ? (t, rf) : (rf, t);
        return small.isNotEmpty && big.length > small.length && small.every(big.contains);
      default:
        return true;
    }
  }
}

/// قيمة حقل بنفس الصف من الملف المدقق.
String fileValue(SheetResult s, RowResult r, String field) {
  final c = s.sheet.frame.col(field);
  if (c < 0 || r.row >= s.sheet.rows.length) return '';
  final row = s.sheet.rows[r.row];
  return c < row.length ? row[c] : '';
}

class CheckInstructions {
  CheckInstructions({
    this.fields,
    this.spelling,
    this.conflicts,
    this.mode,
    this.rules = const [],
    this.unclear = '',
  });

  /// إذا ذكر حقول معينة: هي الي تتصحح بس.
  final Set<String>? fields;
  final bool? spelling;
  final bool? conflicts;

  /// 0 صحح وظلل، 1 صحح بدون تظليل، 2 ظلل بس.
  final int? mode;
  final List<CheckRule> rules;

  /// شي ما فهمه الذكاء (يطلع للمستخدم).
  final String unclear;

  /// هل الخلية تتصحح حسب القواعد؟ آخر قاعدة تنطبق هي الي تقرر؛ وإذا ولا قاعدة: نعم.
  bool allow(SheetResult s, RowResult r, CellDiff d) {
    bool? decision;
    for (final rule in rules) {
      if (rule.matches(s, r, d)) decision = !rule.skip;
    }
    return decision ?? true;
  }

  bool get isEmpty =>
      fields == null && spelling == null && conflicts == null && mode == null && rules.isEmpty;

  static CheckInstructions fromJson(Map<String, dynamic> j, Set<String> available) {
    Set<String> codes(Object? v) => {
          for (final f in (v as List? ?? const [])) '$f',
        }.where(available.contains).toSet();
    List<String> strs(Object? v) => [for (final f in (v as List? ?? const [])) '$f'.trim()]..removeWhere((e) => e.isEmpty);
    final rules = <CheckRule>[];
    for (final r in (j['rules'] as List? ?? const [])) {
      if (r is! Map) continue;
      final cond = r['if'] is Map ? r['if'] as Map : const {};
      final cf = cond['field'] is String && available.contains(cond['field']) ? cond['field'] as String : null;
      rules.add(CheckRule(
        skip: r['action'] == 'skip',
        fields: codes(r['fields']),
        files: strs(r['files']),
        sheets: strs(r['sheets']),
        condSource: cond['source'] == 'ref' ? 'ref' : 'file',
        condField: cf,
        condOp: cf == null ? '' : '${cond['op'] ?? ''}',
        condValue: '${cond['value'] ?? ''}',
        diff: const {'spelling', 'real', 'fileEmpty', 'fileLonger', 'fileShorter'}.contains(r['diff'])
            ? r['diff'] as String
            : 'any',
        explain: '${r['explain'] ?? ''}',
      ));
    }
    final f = j['fields'] is List ? codes(j['fields']) : null;
    return CheckInstructions(
      fields: f == null || f.isEmpty ? null : f,
      spelling: j['spelling'] is bool ? j['spelling'] as bool : null,
      conflicts: j['conflicts'] is bool ? j['conflicts'] as bool : null,
      mode: switch (j['mode']) { 'fix_highlight' => 0, 'fix' => 1, 'highlight' => 2, _ => null },
      rules: rules,
      unclear: '${j['unclear'] ?? ''}'.trim() == 'null' ? '' : '${j['unclear'] ?? ''}'.trim(),
    );
  }
}

/// يفهم ملاحظات المستخدم ويحولها لقواعد.
Future<CheckInstructions> parseCheckInstructions(
  GroqClient ai,
  String text, {
  required List<String> fields,
  required List<String> files,
  required List<String> sheets,
  Map<String, String> names = const {},
  String sample = '',
}) async {
  final options = [for (final f in fields) '$f = ${names[f] ?? fieldLabel(f)}'].join('\n');
  final j = await ai.askJson(
    'المستخدم يدقق ملفاته على ملف مرجع (المرجع هو الصح)، وكتب ملاحظاته وتعليماته عن شنو يتصحح وشنو يترك:\n'
    '"""$text"""\n\n'
    'الحقول المتاحة (الرمز = الاسم):\n$options\n'
    'الملفات: ${files.join(' | ')}\n'
    'الأوراق: ${sheets.join(' | ')}\n'
    '${sample.isEmpty ? '' : 'عينة من المحتوى حتى تفهم شنو بالمرجع وبالملفات وشنو الاختلافات:\n$sample\n'}\n'
    'حوّل التعليمات إلى JSON بهذا الشكل بالضبط:\n'
    '{"fields": [رموز الحقول الي يريد تتصحح، أو null إذا ما حدد],\n'
    ' "spelling": true/false/null (هل يصحح الكتابة المختلفة لنفس المعنى مثل حمزه/حمزة أو القادسية/الديوانية),\n'
    ' "conflicts": true/false/null (هل يصحح حتى الأشخاص المكررين بالمرجع بمعلومات مختلفة),\n'
    ' "mode": "fix_highlight" أو "fix" (بدون تظليل) أو "highlight" (تظليل بس بدون تغيير) أو null,\n'
    ' "rules": [ {"action": "skip" (اترك) أو "apply" (صحّح),\n'
    '   "fields": [رموز الحقول، فارغة = كل الحقول], "files": [جزء من اسم الملف أو فارغة], "sheets": [جزء من اسم الورقة أو فارغة],\n'
    '   "if": {"source": "file" أو "ref", "field": "رمز", "op": "eq|contains|starts|empty|notEmpty", "value": "نص"} أو null,\n'
    '   "diff": "any|spelling|real|fileEmpty|fileLonger|fileShorter",\n'
    '   "explain": "شرح القاعدة بجملة عربية فصحى قصيرة"} ],\n'
    ' "unclear": "أي جزء ما فهمته أو ما يمكن تطبيقه، أو فارغ"}\n\n'
    'معاني diff: spelling = نفس المعنى بكتابة ثانية، real = اختلاف حقيقي، fileEmpty = الخانة بالملف فارغة (تعبئة الناقص)، '
    'fileLonger = الاسم بالملف أطول من المرجع (مثلاً بيه لقب زايد)، fileShorter = الاسم بالملف أقصر من المرجع.\n'
    'القواعد تنطبق بالترتيب وآخر قاعدة تنطبق هي الي تقرر. أمثلة:\n'
    '- "لا تغير الأسماء إذا الفرق بس لقب" → {"action":"skip","fields":["name"],"diff":"fileLonger"} و {"action":"skip","fields":["name"],"diff":"fileShorter"}\n'
    '- "عبي الفارغ بس بالمحافظة" → {"action":"skip","fields":["gov"]} ثم {"action":"apply","fields":["gov"],"diff":"fileEmpty"}\n'
    '- "لا تلمس الضباط" → {"action":"skip","if":{"source":"file","field":"rank","op":"contains","value":"ضابط"}} (انتبه: نائب ضابط مو ضابط، استخدم الرتب الي يقصدها)\n'
    '- "ملف الجرد لا تصحح بيه المنصب" → {"action":"skip","fields":[رمز حقل المنصب من القائمة],"files":["جرد"]}\n'
    'كن دقيقاً: لا تضيف قاعدة ما طلبها المستخدم، وإذا جملة تحتمل معنيين اكتبها بـ unclear.\n'
    'استخدم الرموز المتاحة بس.',
    system: 'أنت تحول تعليمات المستخدم إلى قواعد دقيقة. ترجع JSON فقط.',
  );
  return CheckInstructions.fromJson(j, fields.toSet());
}
