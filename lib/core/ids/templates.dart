import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum TemplateKind { card, document, photo }

/// قالب مستمسك أو صورة بقياس حقيقي بالمليمتر.
class IdTemplate {
  const IdTemplate({
    required this.id,
    required this.name,
    required this.widthMm,
    required this.heightMm,
    this.twoSided = false,
    this.kind = TemplateKind.card,
    this.builtIn = true,
    this.note,
  });

  final String id;
  final String name;
  final double widthMm;
  final double heightMm;
  final bool twoSided;
  final TemplateKind kind;
  final bool builtIn;
  final String? note;

  double get aspect => widthMm / heightMm;

  String get sizeLabel => '\u2066${_fmt(widthMm)} × ${_fmt(heightMm)}\u2069 ملم';

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'w': widthMm,
        'h': heightMm,
        'two': twoSided,
        'kind': kind.name,
      };

  static IdTemplate fromJson(Map<String, dynamic> j) => IdTemplate(
        id: j['id'] as String,
        name: j['name'] as String,
        widthMm: (j['w'] as num).toDouble(),
        heightMm: (j['h'] as num).toDouble(),
        twoSided: j['two'] as bool? ?? false,
        kind: TemplateKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => TemplateKind.card),
        builtIn: false,
      );

  IdTemplate copyWith({String? name, double? widthMm, double? heightMm, bool? twoSided}) => IdTemplate(
        id: id,
        name: name ?? this.name,
        widthMm: widthMm ?? this.widthMm,
        heightMm: heightMm ?? this.heightMm,
        twoSided: twoSided ?? this.twoSided,
        kind: kind,
        builtIn: false,
      );
}

/// القوالب الجاهزة. البطاقات البلاستيكية بالقياس العالمي ID-1 (85.6 × 54 ملم).
/// القياسات المعلّمة "تحقق" تختلف حسب إصدار البطاقة، فقيسها بالمسطرة وعدّلها مرة وحدة.
const builtInTemplates = <IdTemplate>[
  IdTemplate(id: 'national', name: 'البطاقة الوطنية', widthMm: 85.6, heightMm: 54, twoSided: true),
  IdTemplate(id: 'residence', name: 'بطاقة السكن', widthMm: 85.6, heightMm: 54, twoSided: true,
      note: 'تحقق: قياس بطاقات السكن الورقية القديمة مختلف'),
  IdTemplate(id: 'military', name: 'الهوية العسكرية', widthMm: 85.6, heightMm: 54, twoSided: true),
  IdTemplate(id: 'ration', name: 'البطاقة التموينية', widthMm: 150, heightMm: 105, twoSided: true,
      kind: TemplateKind.document, note: 'تحقق: قِس بطاقتك بالمسطرة وعدّل القياس'),
  IdTemplate(id: 'residence_cert', name: 'تأييد السكن', widthMm: 210, heightMm: 297,
      kind: TemplateKind.document),
  IdTemplate(id: 'a4', name: 'ورقة A4', widthMm: 210, heightMm: 297, kind: TemplateKind.document),
  IdTemplate(id: 'photo_3x4', name: 'صورة شخصية 3\u200E×\u200E4', widthMm: 30, heightMm: 40, kind: TemplateKind.photo),
  IdTemplate(id: 'photo_35x45', name: 'صورة جواز 3.5\u200E×\u200E4.5', widthMm: 35, heightMm: 45, kind: TemplateKind.photo),
  IdTemplate(id: 'photo_4x6', name: 'صورة شخصية 4\u200E×\u200E6', widthMm: 40, heightMm: 60, kind: TemplateKind.photo),
  IdTemplate(id: 'photo_2x3', name: 'صورة صغيرة 2\u200E×\u200E3', widthMm: 20, heightMm: 30, kind: TemplateKind.photo),
];

/// القوالب: الجاهزة (مع تعديلاتك عليها) + الي تضيفها.
class TemplateStore {
  TemplateStore(this._prefs);
  final SharedPreferences _prefs;
  static const _k = 'id_templates_v1';

  List<IdTemplate> all() {
    final custom = <String, IdTemplate>{};
    final raw = _prefs.getString(_k);
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          final t = IdTemplate.fromJson(j as Map<String, dynamic>);
          custom[t.id] = t;
        }
      } catch (_) {}
    }
    return [
      for (final b in builtInTemplates) custom.remove(b.id) ?? b,
      ...custom.values,
    ];
  }

  Future<void> save(IdTemplate t) async {
    final list = all().where((x) => !x.builtIn || x.id == t.id).toList();
    final i = list.indexWhere((x) => x.id == t.id);
    final saved = t.builtIn ? t.copyWith() : t;
    if (i >= 0) {
      list[i] = saved;
    } else {
      list.add(saved);
    }
    await _prefs.setString(_k, jsonEncode([for (final x in list) if (!x.builtIn) x.toJson()]));
  }

  Future<void> remove(String id) async {
    final list = all().where((x) => !x.builtIn && x.id != id).toList();
    await _prefs.setString(_k, jsonEncode([for (final x in list) x.toJson()]));
  }
}
