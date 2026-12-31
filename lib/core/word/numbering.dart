import 'package:xml/xml.dart';

import 'docx_pkg.dart';

/// ترقيم وورد الحقيقي (numbering.xml): نص علامة كل فقرة كما يظهر في وورد. يستعمله المحرر والطباعة معاً.
class WNumbering {
  WNumbering(DocxPkg pkg) : this.of(pkg.has('word/numbering.xml') ? pkg.xml('word/numbering.xml')!.rootElement : null);

  /// من جذر numbering.xml مباشرة (null: مستند بلا قوائم).
  WNumbering.of(XmlElement? n) {
    if (n == null) return;
    final abs = <String, Map<int, XmlElement>>{};
    for (final a in n.childElements.where((e) => e.localName == 'abstractNum')) {
      abs[wAttr(a, 'abstractNumId') ?? ''] = {for (final l in a.childElements.where((e) => e.localName == 'lvl')) int.tryParse(wAttr(l, 'ilvl') ?? '') ?? 0: l};
    }
    for (final x in n.childElements.where((e) => e.localName == 'num')) {
      final id = wAttr(x, 'numId') ?? '', a = child(x, 'abstractNumId'), aid = a == null ? '' : wAttr(a, 'val') ?? '';
      final lv = {...?abs[aid]}, start = <int, int>{};
      for (final o in x.childElements.where((e) => e.localName == 'lvlOverride')) {
        final i = int.tryParse(wAttr(o, 'ilvl') ?? '') ?? 0;
        if (child(o, 'lvl') case final l?) lv[i] = l;
        if (child(o, 'startOverride') case final s?) start[i] = int.tryParse(wAttr(s, 'val') ?? '') ?? 1;
      }
      _nums[id] = (lv, start, start.isEmpty ? 'a$aid' : 'n$id');
    }
  }

  final _nums = <String, (Map<int, XmlElement>, Map<int, int>, String)>{};
  final _counters = <String, List<int>>{};

  XmlElement? level(String? num, int lvl) => num == null ? null : _nums[num]?.$1[lvl];

  /// يبدأ العدّ من جديد.
  void reset() => _counters.clear();

  /// علامة الفقرة التالية في القائمة، ويعدّها: (النص، المستوى، ما بعد العلامة: tab/space/nothing، نقطي).
  ({String text, XmlElement lvl, String suff, bool bullet})? next(String? num, int level) {
    final def = num == null ? null : _nums[num];
    final l = def?.$1[level];
    if (def == null || l == null) return null;
    final c = _counters[def.$3] ??= List.filled(9, 0);
    int startOf(int i) {
      final s = def.$1[i] == null ? null : child(def.$1[i]!, 'start');
      return def.$2[i] ?? (s == null ? 1 : int.tryParse(wAttr(s, 'val') ?? '') ?? 1);
    }

    final lvl = level.clamp(0, 8);
    c[lvl] = c[lvl] == 0 ? startOf(lvl) : c[lvl] + 1;
    for (var i = lvl + 1; i < 9; i++) {
      c[i] = 0;
    }
    final fmtEl = child(l, 'numFmt'), textEl = child(l, 'lvlText'), sf = child(l, 'suff');
    final fmt = fmtEl == null ? 'decimal' : wAttr(fmtEl, 'val') ?? 'decimal', text = textEl == null ? '' : wAttr(textEl, 'val') ?? '';
    final suff = sf == null ? 'tab' : wAttr(sf, 'val') ?? 'tab';
    if (fmt == 'bullet') return (text: bulletText(text), lvl: l, suff: suff, bullet: true);
    final legal = child(l, 'isLgl') != null;
    final shown = text.replaceAllMapped(RegExp('%([1-9])'), (m) {
      final i = int.parse(m[1]!) - 1;
      final f = def.$1[i] == null ? null : child(def.$1[i]!, 'numFmt');
      return numberText(c[i] == 0 ? startOf(i) : c[i], i == lvl ? fmt : (legal || f == null ? 'decimal' : wAttr(f, 'val') ?? 'decimal'));
    });
    return (text: shown, lvl: l, suff: suff, bullet: false);
  }
}

const _roman = [(1000, 'm'), (900, 'cm'), (500, 'd'), (400, 'cd'), (100, 'c'), (90, 'xc'), (50, 'l'), (40, 'xl'), (10, 'x'), (9, 'ix'), (5, 'v'), (4, 'iv'), (1, 'i')];

/// رقم بصيغة وورد المحددة (1، أ، i، A…).
String numberText(int n, String fmt) {
  String letters(String abc, {bool repeat = true}) {
    if (n < 1) return '$n';
    final l = abc.split(' ');
    return l[(n - 1) % l.length] * (repeat ? (n - 1) ~/ l.length + 1 : 1);
  }

  String roman() {
    var v = n;
    final b = StringBuffer();
    for (final (k, s) in _roman) {
      while (v >= k) {
        b.write(s);
        v -= k;
      }
    }
    return '$b';
  }

  return switch (fmt) {
    'lowerLetter' => letters('a b c d e f g h i j k l m n o p q r s t u v w x y z'),
    'upperLetter' => letters('A B C D E F G H I J K L M N O P Q R S T U V W X Y Z'),
    'lowerRoman' => roman(),
    'upperRoman' => roman().toUpperCase(),
    'arabicAlpha' => letters('أ ب ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ي', repeat: false),
    'arabicAbjad' => letters('أ ب ج د ه و ز ح ط ي ك ل م ن س ع ف ص ق ر ش ت ث خ ذ ض ظ غ', repeat: false),
    'hindiNumbers' => '$n'.replaceAllMapped(RegExp('[0-9]'), (m) => String.fromCharCode(0x660 + int.parse(m[0]!))),
    'decimalZero' => n < 10 ? '0$n' : '$n',
    'none' => '',
    _ => '$n',
  };
}

/// علامة نقطية من خطوط الرموز (Symbol، Wingdings) بحرف عادي يظهر بأي خط.
String bulletText(String t) => switch (t.runes.isEmpty ? 0 : t.runes.first) {
      0xF0B7 || 0xB7 || 0x2022 => '•',
      0xF0A7 || 0x25AA || 0xA7 => '▪',
      0xF0D8 || 0xF0E8 => '›',
      0xF0FC => '✓',
      0xF076 => '❖',
      0x6F => 'o',
      final u when u >= 0xF000 && u <= 0xF0FF => '•',
      _ => t,
    };
