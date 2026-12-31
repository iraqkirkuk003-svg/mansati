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

/// الجزء الثالث من رقم الإضبارة: ١/٢/١ نقل وتعيين الضباط، ٢/٢/١ نقل وتعيين المراتب.
const folderSpecs = {'1': 'الضباط', '2': 'المراتب'};

/// أسماء التخصيص: المعروفة، وما يتعلمه من أسماء أضابيرك: «إجازات للموظفين ٣/٥/١» ← ٣ = الموظفين.
Map<String, String> specNames(ArchiveStore s) {
  final keys = SectionKeys.of(s), seen = <String, Map<String, int>>{};
  for (final f in s.folders) {
    final spec = keys.read(f.number)?.spec ?? '';
    if (spec.isEmpty || folderSpecs.containsKey(spec)) continue;
    final last = f.name.trim().split(RegExp(r'\s+')).last;
    if (!last.startsWith('لل') || last.length < 5) continue;
    final n = seen[spec] ??= {}, w = 'ال${last.substring(2)}';
    n[w] = (n[w] ?? 0) + 1;
  }
  return {
    ...folderSpecs,
    for (final k in seen.keys.toList()..sort()) k: (seen[k]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key,
  };
}

/// اسم الإضبارة نفسها بتخصيص آخر: «الاجازات للمراتب» ← «الاجازات للضباط». null إذا لم يُذكر التخصيص في الاسم.
String? nameForSpec(String name, String spec) {
  final to = folderSpecs[spec];
  if (to == null) return null;
  // الاسم للاثنين («الضباط والمراتب»)، أو هو أصلاً بهذا التخصيص: لا اقتراح
  if (RegExp('(?<![\\u0621-\\u064A])و?(لل|ال)?${to.substring(2)}(?![\\u0621-\\u064A])').hasMatch(name)) return null;
  var hit = false;
  final out = name.replaceAllMapped(RegExp(r'(?<![\u0621-\u064A])(و?)(لل|ال)?(ضباط|مراتب)(?![\u0621-\u064A])'), (m) {
    hit = true;
    return '${m[1]}${m[2] ?? ''}${to.substring(2)}';
  });
  return hit ? out : null;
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

  /// أجزاء الرقم: المفتاح، ثم الإضبارة، ثم التخصيص (١ ضباط، ٢ مراتب).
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
