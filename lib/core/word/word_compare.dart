import 'dart:typed_data';

import 'word_compose.dart';

/// مقارنة مستندين: الفقرات المضافة والمحذوفة والمعدّلة، وداخل المعدّلة الكلمات التي تغيرت.

enum DiffKind { same, added, removed, changed }

class WordOp {
  const WordOp(this.kind, this.text);
  final DiffKind kind; // same / added / removed
  final String text;
}

class ParaDiff {
  const ParaDiff(this.kind, {this.a = '', this.b = '', this.words = const [], this.ia = -1, this.ib = -1});
  final DiffKind kind;
  final String a, b;

  /// للفقرة المعدّلة: الكلمات بالترتيب.
  final List<WordOp> words;

  /// رقم الفقرة في الملف الأول والثاني (من 0)، -1 إذا غير موجودة.
  final int ia, ib;
}

class CompareResult {
  const CompareResult(this.diffs);
  final List<ParaDiff> diffs;
  int count(DiffKind k) => diffs.where((d) => d.kind == k).length;
  bool get identical => diffs.every((d) => d.kind == DiffKind.same);
}

String _norm(String s) => s.replaceAll(RegExp(r'[\s\u200E\u200F]+'), ' ').trim();

/// أطول تسلسل مشترك: يرجع أزواج (i، j) المتطابقة. القوائم الطويلة جداً تُقارن بأجزاء.
List<(int, int)> lcsPairs(List<String> a, List<String> b) {
  // البادئة واللاحقة المشتركتان أولاً (أغلب الحالات: تغيير صغير)
  var s = 0;
  while (s < a.length && s < b.length && a[s] == b[s]) {
    s++;
  }
  var ea = a.length, eb = b.length;
  while (ea > s && eb > s && a[ea - 1] == b[eb - 1]) {
    ea--;
    eb--;
  }
  final out = <(int, int)>[for (var i = 0; i < s; i++) (i, i)];
  final n = ea - s, m = eb - s;
  if (n > 0 && m > 0) {
    if (n * m > 25000000) {
      // كبير جداً: مطابقة بالتجزئة (كل فقرة فريدة)
      final pos = <String, int>{};
      for (var j = s; j < eb; j++) {
        pos.putIfAbsent(b[j], () => j);
      }
      var last = s - 1;
      for (var i = s; i < ea; i++) {
        final j = pos[a[i]];
        if (j != null && j > last) {
          out.add((i, j));
          last = j;
        }
      }
    } else {
      final dp = List.generate(n + 1, (_) => Int32List(m + 1));
      for (var i = n - 1; i >= 0; i--) {
        for (var j = m - 1; j >= 0; j--) {
          dp[i][j] = a[s + i] == b[s + j] ? dp[i + 1][j + 1] + 1 : (dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
        }
      }
      var i = 0, j = 0;
      while (i < n && j < m) {
        if (a[s + i] == b[s + j]) {
          out.add((s + i, s + j));
          i++;
          j++;
        } else if (dp[i + 1][j] >= dp[i][j + 1]) {
          i++;
        } else {
          j++;
        }
      }
    }
  }
  for (var k = 0; k < a.length - ea; k++) {
    out.add((ea + k, eb + k));
  }
  return out;
}

List<WordOp> diffWords(String a, String b) {
  final wa = _norm(a).split(' ').where((w) => w.isNotEmpty).toList(), wb = _norm(b).split(' ').where((w) => w.isNotEmpty).toList();
  final pairs = lcsPairs(wa, wb);
  final out = <WordOp>[];
  var i = 0, j = 0;
  void push(DiffKind k, String t) {
    if (out.isNotEmpty && out.last.kind == k) {
      out[out.length - 1] = WordOp(k, '${out.last.text} $t');
    } else {
      out.add(WordOp(k, t));
    }
  }

  for (final (pi, pj) in [...pairs, (wa.length, wb.length)]) {
    while (i < pi) {
      push(DiffKind.removed, wa[i++]);
    }
    while (j < pj) {
      push(DiffKind.added, wb[j++]);
    }
    if (pi < wa.length && pj < wb.length) {
      push(DiffKind.same, wa[pi]);
      i = pi + 1;
      j = pj + 1;
    }
  }
  return out;
}

/// تشابه فقرتين (0..1) بعدد الكلمات المشتركة.
double _similar(String a, String b) {
  final wa = _norm(a).split(' '), wb = _norm(b).split(' ');
  if (wa.isEmpty || wb.isEmpty) return 0;
  final common = lcsPairs(wa, wb).length;
  return 2 * common / (wa.length + wb.length);
}

/// يقارن فقرات مستندين. الفقرات الفارغة لا تُحسب.
CompareResult compareParagraphs(List<String> a0, List<String> b0) {
  final ia = [for (var i = 0; i < a0.length; i++) if (_norm(a0[i]).isNotEmpty) i];
  final ib = [for (var i = 0; i < b0.length; i++) if (_norm(b0[i]).isNotEmpty) i];
  final a = [for (final i in ia) _norm(a0[i])], b = [for (final i in ib) _norm(b0[i])];
  final pairs = lcsPairs(a, b);
  final out = <ParaDiff>[];
  var i = 0, j = 0;
  void gap(int toI, int toJ) {
    final rem = [for (var k = i; k < toI; k++) k], add = [for (var k = j; k < toJ; k++) k];
    // المحذوف والمضاف المتقابلان والمتشابهان = فقرة معدّلة
    var r = 0, d = 0;
    while (r < rem.length || d < add.length) {
      if (r < rem.length && d < add.length && _similar(a[rem[r]], b[add[d]]) >= 0.4) {
        out.add(ParaDiff(DiffKind.changed, a: a0[ia[rem[r]]], b: b0[ib[add[d]]], words: diffWords(a[rem[r]], b[add[d]]), ia: ia[rem[r]], ib: ib[add[d]]));
        r++;
        d++;
      } else if (r < rem.length && (d >= add.length || rem.length - r >= add.length - d)) {
        out.add(ParaDiff(DiffKind.removed, a: a0[ia[rem[r]]], ia: ia[rem[r]]));
        r++;
      } else {
        out.add(ParaDiff(DiffKind.added, b: b0[ib[add[d]]], ib: ib[add[d]]));
        d++;
      }
    }
  }

  for (final (pi, pj) in pairs) {
    gap(pi, pj);
    out.add(ParaDiff(DiffKind.same, a: a0[ia[pi]], b: b0[ib[pj]], ia: ia[pi], ib: ib[pj]));
    i = pi + 1;
    j = pj + 1;
  }
  gap(a.length, b.length);
  return CompareResult(out);
}

/// تقرير وورد ملوّن: المحذوف أحمر مشطوب، والمضاف أخضر، والمتطابق عادي (أو يُخفى).
Uint8List compareReportDocx(CompareResult r, String nameA, String nameB, {bool onlyChanges = false}) {
  const red = 0xFFC62828, green = 0xFF2E7D32;
  final blocks = <WBlock>[
    WHeading('مقارنة «$nameA» مع «$nameB»'),
    WPara('فقرات مضافة: ${r.count(DiffKind.added)}   •   محذوفة: ${r.count(DiffKind.removed)}   •   معدّلة: ${r.count(DiffKind.changed)}   •   متطابقة: ${r.count(DiffKind.same)}', bold: true),
    const WPara('الأحمر: موجود في الأول وحُذف من الثاني. الأخضر: أضيف في الثاني.', color: 0xFF555555, sizePt: 11),
    const WLine(),
  ];
  if (r.identical) blocks.add(const WBox('الملفان متطابقان في النص.', fill: 0xFFE8F5E9, border: green));
  for (final d in r.diffs) {
    switch (d.kind) {
      case DiffKind.same:
        if (!onlyChanges) blocks.add(WPara(d.a, color: 0xFF333333));
      case DiffKind.removed:
        blocks.add(WPara('− ${d.a}', color: red));
      case DiffKind.added:
        blocks.add(WPara('+ ${d.b}', color: green));
      case DiffKind.changed:
        final old = d.words.where((w) => w.kind != DiffKind.added).map((w) => w.kind == DiffKind.removed ? '[${w.text}]' : w.text).join(' ');
        final now = d.words.where((w) => w.kind != DiffKind.removed).map((w) => w.kind == DiffKind.added ? '[${w.text}]' : w.text).join(' ');
        blocks.add(WPara('قبل: $old', color: red));
        blocks.add(WPara('بعد: $now', color: green));
    }
  }
  return buildComposedDocx(WDocSpec(blocks: blocks, sizePt: 12));
}
