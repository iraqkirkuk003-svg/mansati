/// ترتيب سطر مختلط الاتجاه حسب قواعد يونيكود (مختصرة لسطر واحد): ترجع القطع بترتيب العرض من اليسار لليمين،
/// كل قطعة بمستواها (الفردي = من اليمين). حدود القطع [cuts] (تغيّر التنسيق) تبقى فواصل.
List<({int start, int end, bool rtl})> bidiRuns(String s, {required bool rtl, Set<int> cuts = const {}}) {
  final n = s.length;
  if (n == 0) return const [];
  final base = rtl ? 1 : 0;
  // 0 L، 1 R، 2 EN، 3 AN، 4 ES، 5 CS، 6 ET، 7 محايد، 8 علامة تشكيل
  final t = List.filled(n, 7);
  for (var i = 0; i < n; i++) {
    final u = s.codeUnitAt(i);
    t[i] = (u >= 0x30 && u <= 0x39) || (u >= 0x06F0 && u <= 0x06F9)
        ? 2
        : (u >= 0x0660 && u <= 0x0669)
            ? 3
            : (u >= 0x064B && u <= 0x065F) || u == 0x0670 || (u >= 0x0300 && u <= 0x036F)
                ? 8
                : (u >= 0x0590 && u <= 0x08FF && u != 0x060C && u != 0x066A && u != 0x066B && u != 0x066C) || (u >= 0xFB1D && u <= 0xFEFC) || u == 0x200F
                    ? 1
                    : (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || (u >= 0xC0 && u <= 0x24F && u != 0xD7 && u != 0xF7) || (u >= 0x370 && u <= 0x52F) || u == 0x200E || (u >= 0xD800 && u <= 0xDFFF)
                        ? 0
                        : (u == 0x2B || u == 0x2D)
                            ? 4
                            : (u == 0x2C || u == 0x2E || u == 0x3A || u == 0x2F || u == 0xA0 || u == 0x060C || u == 0x066B || u == 0x066C)
                                ? 5
                                : (u == 0x25 || u == 0x23 || u == 0x24 || u == 0x20AC || u == 0xA3 || u == 0xB0 || u == 0x066A)
                                    ? 6
                                    : 7;
  }
  for (var i = 0; i < n; i++) {
    if (t[i] == 8) t[i] = i == 0 ? base : t[i - 1];
  }
  // رقم بعد عربي = رقم عربي (W2)، ثم الفواصل بين رقمين (W4)، والرموز الملاصقة لرقم (W5)
  // بداية السطر ليست حرفاً عربياً: «92%» وحدها تبقى كما هي
  var strong = 0;
  final arabic = List.filled(n, false);
  for (var i = 0; i < n; i++) {
    if (t[i] == 0 || t[i] == 1) strong = t[i];
    if (t[i] == 2 && strong == 1) arabic[i] = true;
  }
  int num(int i) => t[i] == 3 || (t[i] == 2 && arabic[i]) ? 3 : t[i];
  final w = [for (var i = 0; i < n; i++) num(i)];
  for (var i = 1; i < n - 1; i++) {
    if (w[i] == 4 && w[i - 1] == 2 && w[i + 1] == 2) w[i] = 2;
    if (w[i] == 5 && (w[i - 1] == 2 || w[i - 1] == 3) && w[i - 1] == w[i + 1]) w[i] = w[i - 1];
  }
  for (var i = 0; i < n; i++) {
    if (w[i] != 6) continue;
    var j = i;
    while (j < n && w[j] == 6) {
      j++;
    }
    final v = (i > 0 && w[i - 1] == 2) || (j < n && w[j] == 2) ? 2 : 7;
    for (var k = i; k < j; k++) {
      w[k] = v;
    }
    i = j - 1;
  }
  // W7: رقم بعد لاتيني = لاتيني
  strong = base;
  for (var i = 0; i < n; i++) {
    if (w[i] == 0 || w[i] == 1) strong = w[i];
    if (w[i] == 2 && strong == 0) w[i] = 0;
    if (w[i] == 4 || w[i] == 5) w[i] = 7;
  }
  // المحايد بين جهتين متفقتين يتبعهما، وإلا اتجاه السطر (N1، N2)
  int side(int v) => v == 0 ? 0 : 1;
  for (var i = 0; i < n; i++) {
    if (w[i] != 7) continue;
    var j = i;
    while (j < n && w[j] == 7) {
      j++;
    }
    final a = i == 0 ? base : side(w[i - 1]), b = j == n ? base : side(w[j]);
    for (var k = i; k < j; k++) {
      w[k] = a == b ? a : base;
    }
    i = j - 1;
  }
  final lv = [for (final v in w) base == 0 ? (v == 0 ? 0 : (v == 1 ? 1 : 2)) : (v == 1 ? 1 : 2)];
  for (var i = n - 1; i >= 0 && s.codeUnitAt(i) == 0x20; i--) {
    lv[i] = base;
  }
  final runs = <({int start, int end, int level})>[];
  var a = 0;
  for (var i = 1; i <= n; i++) {
    if (i == n || lv[i] != lv[a] || cuts.contains(i)) {
      runs.add((start: a, end: i, level: lv[a]));
      a = i;
    }
  }
  final top = runs.fold(0, (m, r) => r.level > m ? r.level : m);
  for (var l = top; l >= 1; l--) {
    for (var i = 0; i < runs.length; i++) {
      if (runs[i].level < l) continue;
      var j = i;
      while (j < runs.length && runs[j].level >= l) {
        j++;
      }
      final part = runs.sublist(i, j).reversed.toList();
      runs.setRange(i, j, part);
      i = j - 1;
    }
  }
  return [for (final r in runs) (start: r.start, end: r.end, rtl: r.level.isOdd)];
}
