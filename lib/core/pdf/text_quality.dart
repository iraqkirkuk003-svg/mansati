/// نص PDF «مخربط»: ملفات مصوّرة بيها طبقة نص من برنامج قديم (حروف عربية بترميز خط قديم)
/// تنقرا لاتيني ورموز (مثل «i.,r."3S.Jl 4+rll»). هيج نص ما ينفع، والصفحة تنعامل مثل المصوّرة.
/// المعيار مجرّب على ملف عباس (كل الصفحات: عربي ٠٪، رموز داخل الكلمات ٥٠–٦٤٪) وملف إنجليزي
/// وعربي سليمين (رموز ٠٪).
bool looksGarbled(String text) {
  final toks = [for (final t in text.split(RegExp(r'\s+'))) if (t.length >= 2) t];
  if (toks.length < 10) return false;
  final arabic = toks.where((t) => RegExp('[\u0600-\u06FF]').hasMatch(t)).length;
  final weird = toks
      .where((t) =>
          RegExp(r"[A-Za-z][^A-Za-z\s\-'’]+[A-Za-z]").hasMatch(t) ||
          RegExp(r'[A-Za-z]\d|\d[A-Za-z]').hasMatch(t) ||
          RegExp(r'[+!;\\{}|^]').hasMatch(t))
      .length;
  return arabic / toks.length < 0.2 && weird / toks.length >= 0.3;
}
