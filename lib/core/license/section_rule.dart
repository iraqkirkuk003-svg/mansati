/// أي أقسام نيكسا تظهر على جهاز. يحددها المطور لكل جهاز وحده، وتُحفظ نصاً في وثيقة الجهاز:
/// فارغ = كل الأقسام، «=archive» = هذه فقط (والأقسام التي تُضاف لاحقاً مغلقة)، «-word,excel» = الكل ما عدا هذه.
class SectionRule {
  const SectionRule._(this.only, this.ids);
  const SectionRule.all() : this._(false, const {});
  SectionRule.only(Iterable<String> ids) : this._(true, {...ids});
  SectionRule.without(Iterable<String> ids) : this._(false, {...ids});

  /// من اختيار المطور: القليل المفتوح يُحفظ «هذه فقط»، فلا يظهر قسم جديد على جهاز مخصص لقسم أو قسمين.
  factory SectionRule.pick(Iterable<String> every, Set<String> open) {
    final shut = [for (final i in every) if (!open.contains(i)) i];
    if (shut.isEmpty) return const SectionRule.all();
    return open.length <= shut.length ? SectionRule.only([for (final i in every) if (open.contains(i)) i]) : SectionRule.without(shut);
  }

  factory SectionRule.parse(String? v) {
    final t = (v ?? '').trim();
    if (t.length < 2) return const SectionRule.all();
    final ids = {for (final i in t.substring(1).split(',')) if (i.trim().isNotEmpty) i.trim()};
    if (ids.isEmpty) return const SectionRule.all();
    return switch (t[0]) { '=' => SectionRule.only(ids), '-' => SectionRule.without(ids), _ => const SectionRule.all() };
  }

  final bool only;
  final Set<String> ids;

  bool get isAll => !only && ids.isEmpty;
  bool shows(String id) => only ? ids.contains(id) : !ids.contains(id);
  String encode() => isAll ? '' : '${only ? '=' : '-'}${ids.join(',')}';
}
