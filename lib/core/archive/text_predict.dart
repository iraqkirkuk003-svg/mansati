import 'archive_store.dart';
import 'archive_text.dart';

/// اقتراح كلمات وجمل أثناء الكتابة، مثل شريط لوحة المفاتيح، يتعلم من كتبك المرحّلة فقط (المحذوف والمنتظر لا يُحسب).
/// [text]: ما يظهر على الزر، و[full]: نص الخانة كله بعد اختياره.
typedef Suggestion = ({String text, String full});

/// كلمات شائعة في الكتب الرسمية: للأيام الأولى قبل أن يتعلم، وتتراجع أمام كلماتك.
const _start = [
  'نقل', 'تنسيب', 'تعيين', 'إجازة', 'إجازات', 'أمر إداري', 'تعميم', 'تأييد', 'موقف', 'الموقف اليومي', 'استمارة', 'كشف', 'قائمة', 'أسماء', 'طلب', 'تجهيز', 'مواد', 'أرزاق', 'ذخيرة', 'أسلحة', //
  'صيانة', 'عجلات', 'دورة', 'تدريب', 'ترقية', 'رواتب', 'مخصصات', 'تقرير طبي', 'لجنة', 'محضر', 'تحقيق', 'واجب', 'إعادة', 'خدمة', 'الضباط', 'المراتب', 'منتسبين', 'وثائق', 'إتلاف', 'جرد',
];

class TextPredict {
  TextPredict._(this._phrases, this._words, this._next, this._units);

  /// نص الموضوع ← (كم مرة، آخر ترتيب).
  final Map<String, (String, double)> _phrases, _units;
  final Map<String, (String, double)> _words;

  /// كلمتان قبلها أو كلمة قبلها ← الكلمة التالية ووزنها.
  final Map<String, Map<String, (String, double)>> _next;

  static final _cache = Expando<(String, TextPredict)>();

  /// [folderNumber]: كتب هذه الإضبارة أقرب. [kind]: وكتب النوع نفسه.
  factory TextPredict.of(ArchiveStore s, {String folderNumber = '', DocKind? kind}) {
    final good = [for (final d in s.docs) if (!d.isDeleted && d.status == DocStatus.approved) d];
    var h = 0; // أي تصحيح لموضوع أو جهة يجدد الاقتراح
    for (final d in good) {
      h = Object.hash(h, d.subject, d.unit, d.folderId);
    }
    final sig = '$h|${good.length}|$folderNumber|$kind|${s.units.length}';
    final old = _cache[s];
    if (old != null && old.$1 == sig) return old.$2;
    final phrases = <String, (String, double)>{}, words = <String, (String, double)>{}, units = <String, (String, double)>{};
    final next = <String, Map<String, (String, double)>>{};
    void add(Map<String, (String, double)> m, String text, double w) {
      final k = arabicKey(text);
      if (k.isEmpty) return;
      m[k] = (text, (m[k]?.$2 ?? 0) + w); // آخر كتابة تغلب (التصحيح الأحدث)
    }

    for (final w in _start) {
      add(words, w, 0.05);
    }
    for (final u in s.units) {
      add(units, u.name, 0.1);
    }
    final want = numberKey(folderNumber), number = {for (final f in s.folders) f.id: numberKey(f.number)};
    for (final (i, d) in good.indexed) {
      // الأحدث أثقل، وكتب الإضبارة نفسها أثقل
      var w = 1 + i / good.length;
      if (want.isNotEmpty && number[d.folderId] == want) w += 2;
      if (kind != null && d.kind == kind) w += 0.5;
      if (d.kind == DocKind.incoming) add(units, d.unit.trim(), w);
      final t = d.subject.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isEmpty) continue;
      add(phrases, t, w);
      final l = t.split(' ');
      for (var j = 0; j < l.length; j++) {
        if (RegExp(r'\d').hasMatch(westernDigits(l[j]))) continue;
        add(words, l[j], w);
        add(next[j == 0 ? '^' : arabicKey(l[j - 1])] ??= {}, l[j], w);
        if (j > 1) add(next['${arabicKey(l[j - 2])} ${arabicKey(l[j - 1])}'] ??= {}, l[j], w * 3);
      }
    }
    final p = TextPredict._(phrases, words, next, units);
    _cache[s] = (sig, p);
    return p;
  }

  static List<String> _top(Iterable<(String, double)> x, int n) => [for (final e in (x.toList()..sort((a, b) => b.$2.compareTo(a.$2))).take(n)) e.$1];

  /// الموضوع: أولاً مواضيع سابقة كاملة تبدأ بما كتبته (أو تحوي كلماته)، ثم إكمال الكلمة، ثم الكلمة التالية.
  List<Suggestion> subject(String typed, {int max = 8}) {
    final out = <Suggestion>[], have = <String>{arabicKey(typed)};
    void put(String text, String full) {
      if (out.length < max && have.add(arabicKey(full))) out.add((text: text, full: full));
    }

    final t = typed.replaceAll(RegExp(r'\s+'), ' ').trimLeft(), k = arabicKey(t);
    if (k.isEmpty) {
      for (final x in _top([for (final e in _phrases.values) if (e.$2 >= 2.4) e], 3)) {
        put(x, x);
      }
      for (final x in _top((_next['^'] ?? const {}).values, 5)) {
        put(x, '$x ');
      }
      if (out.isEmpty) {
        for (final x in _start.take(max)) {
          put(x, '$x ');
        }
      }
      return out;
    }
    final parts = k.split(' ');
    for (final x in _top([for (final e in _phrases.entries) if (e.key.startsWith(k)) e.value], 3)) {
      put(x, x);
    }
    if (parts.length > 1 || k.length >= 3) {
      for (final x in _top([for (final e in _phrases.entries) if (!e.key.startsWith(k) && parts.every(e.key.contains)) e.value], 2)) {
        put(x, x);
      }
    }
    final ended = t.endsWith(' '), words = t.trim().split(' ');
    final done = ended ? words : words.sublist(0, words.length - 1), part = ended ? '' : arabicKey(words.last);
    final before = done.isEmpty ? '' : '${done.join(' ')} ';
    // الكلمة التالية: بعد كلمتين أدق من بعد كلمة
    final after = <String, (String, double)>{};
    void from(String key) {
      for (final e in (_next[key] ?? const <String, (String, double)>{}).entries) {
        after[e.key] = (e.value.$1, (after[e.key]?.$2 ?? 0) + e.value.$2);
      }
    }

    if (done.isEmpty) from('^');
    if (done.isNotEmpty) from(arabicKey(done.last));
    if (done.length > 1) from('${arabicKey(done[done.length - 2])} ${arabicKey(done.last)}');
    for (final x in _top([for (final e in after.entries) if (part.isEmpty || e.key.startsWith(part) && e.key != part) e.value], 5)) {
      put(x, '$before$x ');
    }
    if (part.isNotEmpty) {
      bool fits(String w) => w != part && (w.startsWith(part) || part.length > 1 && w.startsWith('ال$part'));
      for (final x in _top([for (final e in _words.entries) if (fits(e.key)) e.value], 5)) {
        put(x, '$before$x ');
      }
    }
    return out;
  }

  /// الجهة: الأكثر وروداً أولاً، ومع الكتابة ما يبدأ بها ثم ما يحويها.
  List<Suggestion> unit(String typed, {int max = 6}) {
    final k = arabicKey(typed), parts = k.split(' ');
    final a = _top([for (final e in _units.entries) if (e.key != k && (k.isEmpty || e.key.startsWith(k))) e.value], max);
    final b = k.isEmpty ? const <String>[] : _top([for (final e in _units.entries) if (e.key != k && !e.key.startsWith(k) && parts.every(e.key.contains)) e.value], max);
    return [for (final x in [...a, ...b].take(max)) (text: x, full: x)];
  }
}

/// رقم الصادر التالي في السنة (أكبر رقم مرحّل + 1)، أو null إذا لا أرقام بعد.
String? nextOutgoing(ArchiveStore s, String yearId) {
  final ids = {for (final f in s.foldersOfYear(yearId)) f.id};
  var top = 0;
  for (final d in s.docs) {
    if (d.isDeleted || d.kind != DocKind.outgoing || d.status != DocStatus.approved || d.series.isNotEmpty || !ids.contains(d.folderId)) continue;
    final n = int.tryParse(numberKey(d.number)) ?? 0;
    if (n > top) top = n;
  }
  return top == 0 ? null : '${top + 1}';
}
