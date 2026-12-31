import 'archive_store.dart';
import 'archive_text.dart';

/// كلمات تتكرر في كل كتاب ولا تدل على إضبارة.
const _common = {'كتاب', 'بخصوص', 'حول', 'الي', 'علي', 'في', 'من', 'عن', 'مع', 'بشان', 'رقم', 'لسنه', 'سنه', 'عام', 'طلب', 'ارسال', 'تزويد', 'موضوع', 'اجابه', 'كتابكم', 'كتابنا'};

/// كلمات النص للمقارنة: بلا «ال/لل/و/ب»، وبلا الشائع والأرقام.
Set<String> subjectWords(String text) => {
      for (var w in arabicKey(text).split(RegExp(r'[\s/\-–_:]+')))
        if (w.length > 2 && !RegExp(r'\d').hasMatch(w))
          if ((w = w.replaceFirst(RegExp(r'^(وال|بال|لل|ال)(?=...)'), '')).length > 2 && !_common.contains(w)) w,
    };

/// كلمات موضوع كل وثيقة تُحسب مرة (أرشيف بآلاف الكتب يبقى سريعاً أثناء الكتابة).
final _cache = Expando<(String, Set<String>)>();
Set<String> _wordsOf(ArchiveDoc d) {
  final c = _cache[d];
  if (c != null && c.$1 == d.subject) return c.$2;
  final w = subjectWords(d.subject);
  _cache[d] = (d.subject, w);
  return w;
}

/// أضابير السنة التي يشبه الكتاب ما حُفظ فيها من قبل (موضوعه وجهته)، أو يشبه موضوعه اسمها. الأقرب أولاً.
/// اقتراح يختاره المستخدم بضغطة؛ لا يُحفظ شيء عليه وحده. يتعلم من كل كتاب معتمد في أي سنة (الإضبارة برقمها).
List<ArchiveFolder> suggestFolders(ArchiveStore s, String yearId, {required String subject, String unit = '', DocKind? kind, int max = 3}) {
  final words = subjectWords(subject);
  if (words.isEmpty) return const [];
  final here = {for (final f in s.foldersOfYear(yearId)) numberKey(f.number): f};
  if (here.isEmpty) return const [];
  final score = <String, double>{};
  // اسم الإضبارة: كم كلمة من اسمها وردت في الموضوع
  for (final e in here.entries) {
    final n = subjectWords(e.value.name);
    if (n.isEmpty) continue;
    final hit = n.where(words.contains).length;
    if (hit > 0) score[e.key] = 0.9 * hit / n.length;
  }
  // كتب سابقة مرحّلة: أقرب كتاب في كل إضبارة، وتكراره يقوّيه
  final byId = {for (final f in s.folders) f.id: numberKey(f.number)}, u = arabicKey(unit);
  final best = <String, double>{}, times = <String, int>{};
  for (final d in s.docs) {
    if (d.isDeleted || d.status != DocStatus.approved || d.subject.isEmpty) continue;
    final k = byId[d.folderId];
    if (k == null || !here.containsKey(k)) continue;
    final w = _wordsOf(d);
    if (w.isEmpty) continue;
    final both = w.where(words.contains).length;
    if (both == 0) continue;
    var sim = both / (w.length + words.length - both);
    if (u.isNotEmpty && arabicKey(d.unit) == u) sim += 0.1;
    if (kind != null && d.kind == kind) sim += 0.05;
    if (sim > (best[k] ?? 0)) best[k] = sim;
    if (sim >= 0.4) times[k] = (times[k] ?? 0) + 1;
  }
  for (final e in best.entries) {
    score[e.key] = (score[e.key] ?? 0) + 1.2 * e.value + 0.05 * (times[e.key] ?? 0).clamp(0, 6);
  }
  final l = [for (final e in score.entries) if (e.value >= 0.45) e]..sort((a, b) => b.value.compareTo(a.value));
  return [for (final e in l.take(max)) here[e.key]!];
}
