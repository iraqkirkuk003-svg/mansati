/// توحيد الكتابة العربية حتى المقارنة تكون دقيقة:
/// حمزة = حمزه، أحمد = احمد، عبد الأمير = عبدالامير، علی = علي، ١٢٣ = 123، بدون تشكيل أو تطويل.
String normalizeText(String s) {
  final sb = StringBuffer();
  for (final r in s.runes) {
    // التشكيل والتطويل وعلامات الاتجاه
    if ((r >= 0x064B && r <= 0x065F) || r == 0x0670 || r == 0x0640 || r == 0x200E || r == 0x200F ||
        r == 0x200C || r == 0x200D || r == 0xFEFF) {
      continue;
    }
    int c = r;
    switch (r) {
      case 0x0623 || 0x0625 || 0x0622 || 0x0671: // أ إ آ ٱ
        c = 0x0627; // ا
      case 0x0629: // ة
        c = 0x0647; // ه
      case 0x0649 || 0x06CC || 0x064A: // ى ی ي
        c = 0x064A;
      case 0x0626: // ئ
        c = 0x064A;
      case 0x0624: // ؤ
        c = 0x0648; // و
      case 0x06A9: // ک
        c = 0x0643; // ك
      case 0x00A0: // مسافة غير قابلة للكسر
        c = 0x20;
    }
    // الأرقام الهندية والفارسية
    if (c >= 0x0660 && c <= 0x0669) c = 0x30 + (c - 0x0660);
    if (c >= 0x06F0 && c <= 0x06F9) c = 0x30 + (c - 0x06F0);
    sb.writeCharCode(c);
  }
  return sb.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// مفتاح مقارنة صارم: بعد التوحيد وبدون مسافات أو رموز
/// (حتى "عبد الأمير" = "عبدالامير"، و "123-45" = "12345").
String compareKey(String s) {
  final n = normalizeText(s);
  return n.replaceAll(RegExp(r'[\s\-_/\\.,،:;"' "'" r'()\[\]{}]'), '');
}

/// يقارن قيمتين: أرقام بالقيمة (1001 = 1001.0)، ونصوص بعد التوحيد.
bool sameValue(String a, String b) {
  final ka = compareKey(a), kb = compareKey(b);
  if (ka == kb) return true;
  final na = double.tryParse(normalizeText(a).replaceAll(',', ''));
  final nb = double.tryParse(normalizeText(b).replaceAll(',', ''));
  return na != null && nb != null && na == nb;
}

/// أعمدة معروفة بشغل الملفات العراقية، حتى نربط "الرقم الإحصائي" = "رقم احصائي" = "الاحصائي".
const knownFields = <String, String>{
  'stat': 'الرقم الإحصائي',
  'jobno': 'الرقم الوظيفي',
  'name': 'الاسم',
  'rank': 'الرتبة',
  'unit': 'الوحدة',
  'class': 'الصنف',
  'gov': 'المحافظة',
  'cert': 'الشهادة',
  'birth': 'التولد',
  'chassis': 'رقم الهيكل',
  'plate': 'رقم اللوحة',
  'weapon': 'رقم السلاح',
  'mother': 'اسم الأم',
  'phone': 'الهاتف',
  'address': 'العنوان',
  'salary': 'الراتب',
  'idno': 'رقم الهوية',
  'seq': 'التسلسل',
};

/// عمود مصدر (مثلاً اسم الصورة الي انقرا منها الصف): ينعرض كمصدر وما يتقارن.
const sourceColumnHeader = 'المصدر (الصورة)';

/// يحول عنوان عمود لاسم موحد.
String canonicalField(String header) {
  final h = compareKey(header);
  if (h.isEmpty || h == compareKey(sourceColumnHeader)) return '';
  bool has(String k) => h.contains(compareKey(k));
  if (has('احصائ')) return 'stat';
  if (has('وظيف')) return 'jobno';
  if (has('هيكل') || has('شاصي') || has('chassis') || has('vin')) return 'chassis';
  if (has('لوحه') || has('رقمالعجله') || has('plate')) return 'plate';
  if (has('سلاح') || has('بندقيه') || has('مسدس')) return 'weapon';
  if (has('اسمالام') || h == 'الام' || h == 'ام') return 'mother';
  if (has('رتب') || has('rank')) return 'rank';
  if (has('محافظ')) return 'gov';
  if (has('شهاد') || has('تحصيل')) return 'cert';
  if (has('تولد') || has('مواليد') || has('الميلاد')) return 'birth';
  if (has('هاتف') || has('موبايل') || has('جوال') || has('phone')) return 'phone';
  if (has('هويه') || has('بطاقه') || has('وطنيه')) return 'idno';
  if (has('عنوان') || has('سكن') || has('مكان')) return 'address';
  if (has('راتب') || has('salary')) return 'salary';
  if (h == 'ت' || h == 'تسلسل' || h == 'التسلسل' || h == 'no' || h == '#' || has('تسلسل')) return 'seq';
  if (has('صنف')) return 'class';
  if (has('وحده') || has('القسم') || has('الشعبه')) return 'unit';
  if (has('اسم') || has('name')) return 'name';
  return 'h:$h';
}

/// اسم عربي واضح للعمود الموحد.
String fieldLabel(String canonical, {String? fallback}) {
  if (canonical.startsWith('h:')) return fallback ?? canonical.substring(2);
  return knownFields[canonical] ?? fallback ?? canonical;
}
