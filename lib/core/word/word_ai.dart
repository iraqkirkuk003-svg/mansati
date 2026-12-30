import 'dart:convert';

import '../ai/groq_client.dart';

/// تدقيق إملائي ونحوي بالذكاء الاصطناعي: يرجع التصحيحات فقط (رقم الفقرة ← النص المصحح)،
/// والمستخدم يراجعها ويختار ما يطبّقه.
class Proofread {
  const Proofread(this.index, this.before, this.after);
  final int index;
  final String before, after;
}

/// يجمّع الفقرات في دفعات حتى لا يتجاوز الطلب الحد.
List<List<int>> proofBatches(List<String> paras, {int maxChars = 6000, int maxParas = 60}) {
  final out = <List<int>>[];
  var cur = <int>[];
  var len = 0;
  for (var i = 0; i < paras.length; i++) {
    final t = paras[i].trim();
    if (t.length < 2) continue;
    if (cur.isNotEmpty && (len + t.length > maxChars || cur.length >= maxParas)) {
      out.add(cur);
      cur = [];
      len = 0;
    }
    cur.add(i);
    len += t.length;
  }
  if (cur.isNotEmpty) out.add(cur);
  return out;
}

/// يقرأ جواب الذكاء: {"fixes":[{"i":3,"text":"..."}]}، ويتجاهل ما لم يتغير أو رقمه خارج الدفعة.
List<Proofread> parseProofreading(String json, List<String> paras, Set<int> allowed) {
  var s = json.trim();
  final a = s.indexOf('{'), b = s.lastIndexOf('}');
  if (a < 0 || b <= a) return const [];
  s = s.substring(a, b + 1);
  final Object? j;
  try {
    j = jsonDecode(s);
  } catch (_) {
    return const [];
  }
  final list = j is Map ? j['fixes'] : null;
  if (list is! List) return const [];
  final out = <Proofread>[];
  for (final f in list) {
    if (f is! Map) continue;
    final i = f['i'] is int ? f['i'] as int : int.tryParse('${f['i']}');
    final t = f['text'];
    if (i == null || t is! String || !allowed.contains(i) || i >= paras.length) continue;
    final before = paras[i];
    final after = t.trim();
    if (after.isEmpty || after == before.trim()) continue;
    // تصحيح يغيّر أكثر من نصف الفقرة ليس تصحيحاً إملائياً: يُترك
    if (after.length < before.trim().length * 0.5 || after.length > before.trim().length * 1.6 + 10) continue;
    out.add(Proofread(i, before, after));
  }
  return out;
}

Future<List<Proofread>> proofreadParagraphs(GroqClient ai, List<String> paras, {void Function(int done, int total)? onProgress}) async {
  final batches = proofBatches(paras);
  final out = <Proofread>[];
  for (var k = 0; k < batches.length; k++) {
    onProgress?.call(k, batches.length);
    final ids = batches[k];
    final items = [for (final i in ids) {'i': i, 'text': paras[i]}];
    final prompt = '''
You are a careful proofreader for Arabic (Modern Standard Arabic) and English.
For each paragraph below, fix ONLY spelling mistakes, typos, wrong hamza/taa marbuta/alef maqsura, missing or wrong punctuation, and clear grammar errors.
Do NOT rephrase, do NOT change style, word choice, names, numbers or dates, and do NOT add or remove sentences.
Return JSON exactly as {"fixes":[{"i":<number>,"text":"<the whole corrected paragraph>"}]} containing ONLY the paragraphs that needed a correction. If nothing needs fixing return {"fixes":[]}.

PARAGRAPHS:
${jsonEncode(items)}''';
    final r = await ai.ask(prompt, json: true, temperature: 0);
    out.addAll(parseProofreading(r, paras, ids.toSet()));
  }
  onProgress?.call(batches.length, batches.length);
  return out;
}
