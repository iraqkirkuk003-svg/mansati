/// نص عربي بملفات PDF (مكتبة pdf): الاتجاه يتحدد من أول حرف قوي بكل سطر وقطعة.
/// علامة الاتجاه من اليمين بأول كل سطر (بعد كل سطر جديد) إذا النص بيه عربي.
/// وقبل كل كلمة إنجليزية/رقم/قوس تجي ورا كلمة عربية: حتى السطر الي يلتف ويبدي بيها يبقى يمين ← يسار.
String rtlMark(String s) {
  if (!RegExp('[\u0600-\u06FF•]').hasMatch(s)) return s;
  final marked = s.replaceAllMapped(RegExp('([\u0600-\u06FF][^\\sA-Za-z0-9]*) (?=[A-Za-z0-9(\\[])'), (m) => '${m[1]} \u200F');
  return marked.split('\n').map((l) => l.startsWith('\u200F') ? l : '\u200F$l').join('\n');
}

