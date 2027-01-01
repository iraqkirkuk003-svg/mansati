import 'archive_store.dart';
import 'archive_text.dart';
import 'folder_refs.dart';

/// «مفتاح القسم»: أول رقم من يمين رقم الإضبارة يدل على قسمها (٤ = الميرة: ١/٤، ٢/٤، ٣/٤).
/// الترتيب: ما كتبه المستخدم، ثم ما يتعلمه من أضابير كل قسم ومرجعه، ثم المعروف من قائمة عباس (31 ديسمبر 2026).
const knownSectionKeys = {
  'الإدارة': '1', 'الاستخبارات': '2', 'الحركات': '3', 'الميرة': '4', 'التدريب': '5', //
  'الاتصالات': '6', 'القانونية': '7', 'المالية': '8', 'الإعلام': '12',
};

/// اسم القسم للمقارنة: بلا كلمة «قسم/شعبة» وبلا «ال».
String sectionNameKey(String name) => arabicKey(name).replaceFirst(RegExp(r'^(قسم|شعبه|شعبة)\s*'), '').replaceFirst(RegExp(r'^ال'), '').replaceAll(' ', '');

List<String> _parts(String number) => [for (final p in numberKey(folderNumberOnly(number)).split('/')) if (p.isNotEmpty) p];

/// الجزء الثالث من رقم الإضبارة (التخصيص) معناه من مرجعك وأضابيرك وحدها، لا قائمة ثابتة (طلب عباس 1 يناير 2027):
/// «نقل وتعيين الضباط ١/٢/١» و«نقل وتعيين المراتب ٢/٢/١» ← ١ = الضباط، ٢ = المراتب؛ وفي أرشيف آخر قد تكون الأفواج أو الأشهر أو لا شيء.

/// كل اسم ورقم في المرجع والأضابير: المفتاح/الإضبارة ← التخصيص ← الاسم.
Map<String, Map<String, String>> _variants(ArchiveStore s, SectionKeys keys, {String? yearId, String? only}) {
  final out = <String, Map<String, String>>{};
  void add(String name, String number) {
    final p = keys.read(number);
    if (p == null || name.trim().isEmpty) return;
    final at = '${p.key}/${p.folder}';
    if (only != null && at != only) return;
    (out[at] ??= {})[p.spec] = name.trim();
  }

  for (final l in folderRefsOf(s).values) {
    for (final r in l) {
      add(r.name, r.number);
    }
  }
  for (final f in yearId == null ? s.folders : s.foldersOfYear(yearId)) {
    add(f.name, f.number);
  }
  return out;
}

String _label(String words) => words.startsWith('لل') && words.length > 4 ? 'ال${words.substring(2)}' : words;

/// ما يميّز كل اسم عن أخواته: تُحذف الكلمات المشتركة من أوله وآخره. لا فرق بينها = الاسم كاملاً.
Map<String, String> _differences(Map<String, String> names) {
  final w = {for (final e in names.entries) e.key: e.value.split(RegExp(r'\s+'))};
  if (w.length < 2) return names;
  final short = w.values.map((x) => x.length).reduce((a, b) => a < b ? a : b), first = w.values.first;
  var a = 0, z = 0;
  while (a < short && w.values.every((x) => arabicKey(x[a]) == arabicKey(first[a]))) {
    a++;
  }
  while (z < short - a && w.values.every((x) => arabicKey(x[x.length - 1 - z]) == arabicKey(first[first.length - 1 - z]))) {
    z++;
  }
  return {for (final e in w.entries) e.key: a + z >= e.value.length ? names[e.key]! : _label(e.value.sublist(a, e.value.length - z).join(' '))};
}

/// تفرعات إضبارة في المرجع أو في السنة: (التخصيص، ما يميّزه، اسم الإضبارة). فارغة = لا تفرعات لها فلا يُعرض شيء.
/// التخصيص الفارغ يظهر فقط إذا كان للإضبارة نفسها رقم بلا تخصيص.
List<({String spec, String label, String name})> folderVariants(ArchiveStore s, String yearId, String key, String folder) {
  if (key.isEmpty || folder.isEmpty) return const [];
  final names = _variants(s, SectionKeys.of(s), yearId: yearId, only: '$key/$folder')['$key/$folder'] ?? const <String, String>{};
  if (!names.keys.any((x) => x.isNotEmpty)) return const [];
  final d = _differences(names);
  final l = [for (final e in names.entries) (spec: e.key, label: d[e.key]!, name: e.value)];
  return l..sort((a, b) => (int.tryParse(a.spec) ?? -1).compareTo(int.tryParse(b.spec) ?? -1));
}

/// معنى كل تخصيص كما يتكرر في المرجع والأضابير: يُعتمد إذا ميّز بين أختين، أو تكرر بنفس الكلمة.
Map<String, String> specNames(ArchiveStore s) {
  final seen = <String, Map<String, int>>{};
  void vote(String spec, String label, int n) {
    if (spec.isEmpty || label.length < 3 || label.split(' ').length > 3) return;
    final m = seen[spec] ??= {};
    m[label] = (m[label] ?? 0) + n;
  }

  for (final g in _variants(s, SectionKeys.of(s)).values) {
    final named = {for (final e in g.entries) if (e.key.isNotEmpty) e.key: e.value};
    final d = named.length > 1 ? _differences(named) : const <String, String>{};
    for (final e in named.entries) {
      if (d[e.key] case final x? when x != e.value) {
        vote(e.key, x, 2);
        continue;
      }
      // وحدها: «إجازات للموظفين» واضحة، وغيرها تحتاج أن تتكرر
      final last = e.value.split(RegExp(r'\s+')).last, l = _label(last);
      if (e.value.contains(' ') && l.startsWith('ال')) vote(e.key, l, last != l || _people.contains(arabicKey(l)) ? 2 : 1);
    }
  }
  final out = <String, String>{};
  for (final k in seen.keys.toList()..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0))) {
    final top = (seen[k]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first;
    if (top.value >= 2) out[k] = top.key;
  }
  return out;
}

/// كلمات لا تأتي آخر الاسم إلا تخصيصاً: تكفي مرة واحدة في المرجع.
final _people = {for (final x in ['الضباط', 'المراتب', 'الموظفين', 'المدنيين', 'المتطوعين']) arabicKey(x)};

String _stem(String label) => label.startsWith('ال') ? label.substring(2) : label;
RegExp _word(String label) => RegExp('(?<![\\u0621-\\u064A])(و?)(لل|ال)?${RegExp.escape(_stem(label))}(?![\\u0621-\\u064A])');

/// اسم الإضبارة نفسها بتخصيص آخر من معاني هذا الأرشيف [names]: «الاجازات للمراتب» ← «الاجازات للضباط». null إذا لم يُذكر التخصيص في الاسم.
String? nameForSpec(Map<String, String> names, String name, String spec) {
  final to = names[spec];
  // الاسم للاثنين («الضباط والمراتب»)، أو هو أصلاً بهذا التخصيص: لا اقتراح
  if (to == null || _word(to).hasMatch(name)) return null;
  for (final e in names.entries) {
    if (e.key == spec || !_word(e.value).hasMatch(name)) continue;
    return name.replaceAllMapped(_word(e.value), (m) => '${m[1]}${to.startsWith('ال') ? '${m[2] ?? ''}${_stem(to)}' : to}');
  }
  return null;
}

/// من أين يُؤخذ المفتاح في هذا الأرشيف، ومفتاح كل قسم.
class SectionKeys {
  SectionKeys._(this.fromRight, this._keys, this._names, this._own);

  /// المفتاح أول رقم من اليمين (الأصل). false: أضابير هذا الأرشيف مكتوبة بالعكس، فالمفتاح آخر رقم.
  final bool fromRight;
  final Map<String, String> _keys, _names;
  final Set<String> _own;

  factory SectionKeys.of(ArchiveStore s) {
    // أرقام أضابير كل قسم، من كل السنين والمرجع
    final numbers = <String, Set<String>>{}, names = <String, String>{};
    void add(String section, String number) {
      final p = _parts(number), k = sectionNameKey(section);
      if (p.length < 2 || k.isEmpty || p.any((x) => int.tryParse(x) == null)) return;
      names.putIfAbsent(k, () => section);
      (numbers[k] ??= {}).add(p.join('/'));
    }

    for (final f in s.folders) {
      add(s.sectionOf(f).name, f.number);
    }
    for (final e in folderRefsOf(s).entries) {
      for (final r in e.value) {
        add(e.key, r.number);
      }
    }
    (Map<String, String>, double) learn(bool right) {
      final out = <String, String>{};
      var same = 0, all = 0;
      for (final e in numbers.entries) {
        final n = <String, int>{};
        for (final x in e.value) {
          final p = x.split('/'), k = right ? p.first : p.last;
          n[k] = (n[k] ?? 0) + 1;
        }
        final top = (n.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first;
        all += e.value.length;
        // قسم أضابيره متفرقة ليس له مفتاح يُعتمد
        if (top.value * 10 >= e.value.length * 6) {
          same += top.value;
          out[e.key] = top.key;
        }
      }
      // مفتاح واحد لقسمين: لا يميز بينهما
      final clash = out.length - out.values.toSet().length;
      return (out, all == 0 ? 0 : same / all - clash * 0.5);
    }

    final (r, rs) = learn(true);
    final (l, ls) = learn(false);
    // إضبارة واحدة أو اثنتان لا تكفيان لعكس الاتجاه
    final enough = numbers.values.fold(0, (a, x) => a + x.length) >= 3, right = !(enough && ls > rs + 0.05);
    final keys = {...(right ? r : l)};
    final own = <String>{};
    for (final e in ((s.extra['sectionKeys'] as Map?) ?? const {}).entries) {
      final k = sectionNameKey('${e.key}');
      names.putIfAbsent(k, () => '${e.key}');
      keys.removeWhere((x, v) => v == '${e.value}' && x != k);
      keys[k] = '${e.value}';
      own.add(k);
    }
    for (final e in knownSectionKeys.entries) {
      final k = sectionNameKey(e.key);
      names.putIfAbsent(k, () => e.key);
      if (!keys.containsKey(k) && !keys.containsValue(e.value)) keys[k] = e.value;
    }
    for (final x in s.sections) {
      names[sectionNameKey(x.name)] = x.name;
    }
    return SectionKeys._(right, keys, names, own);
  }

  String? keyOf(String section) => _keys[sectionNameKey(section)];

  /// كتبه المستخدم بنفسه؟
  bool isOwn(String section) => _own.contains(sectionNameKey(section));

  /// كل قسم معروف ومفتاحه، بترتيب المفاتيح.
  List<(String name, String key)> get all => [for (final e in _keys.entries) (_names[e.key] ?? e.key, e.value)]..sort((a, b) => (int.tryParse(a.$2) ?? 999).compareTo(int.tryParse(b.$2) ?? 999));

  String? _by(String key) {
    final l = [for (final e in _keys.entries) if (e.value == key) e.key];
    return l.length == 1 ? _names[l.single] : null;
  }

  /// قسم الإضبارة من رقمها، أو null إذا لم يكن مفتاحه معروفاً أو كان لأكثر من قسم.
  String? sectionFor(String number) {
    final p = _parts(number);
    return p.length < 2 ? null : _by(fromRight ? p.first : p.last);
  }

  /// ما كتبه المستخدم في خانة القسم: اسم («الميرة»، «ميرة») أو مفتاح وحده («٤»). الاسم الناتج، أو null لمفتاح غير معروف.
  /// قسم غير معروف يبقى كما كُتب (يُنشأ).
  String? resolve(String typed) {
    final t = typed.trim(), d = westernDigits(t);
    if (RegExp(r'^\d+$').hasMatch(d)) return _by('${int.parse(d.length > 6 ? '0' : d)}');
    return _names[sectionNameKey(t)] ?? t;
  }

  /// أجزاء الرقم: المفتاح، ثم الإضبارة، ثم التخصيص إن وُجد.
  ({String key, String folder, String spec})? read(String number) {
    var p = _parts(number);
    if (p.length < 2 || p.length > 3) return null;
    if (!fromRight) p = p.reversed.toList();
    return (key: p[0], folder: p[1], spec: p.length == 3 ? p[2] : '');
  }

  /// عكس [read]: الرقم بترتيب هذا الأرشيف.
  String write(String key, String folder, [String spec = '']) {
    final p = [for (final x in [key, folder, spec]) if (x.isNotEmpty) x];
    return (fromRight ? p : p.reversed).join('/');
  }
}

/// يحفظ مفتاح قسم كتبه المستخدم (فارغ = يرجع إلى التعلم).
void setSectionKey(ArchiveStore s, String section, String key) {
  final m = {for (final e in ((s.extra['sectionKeys'] as Map?) ?? const {}).entries) if (sectionNameKey('${e.key}') != sectionNameKey(section)) '${e.key}': '${e.value}'};
  final k = westernDigits(key).replaceAll(RegExp(r'\D'), '');
  if (k.isNotEmpty) m[section.trim()] = k;
  s.extra['sectionKeys'] = m;
}
