/// توحيد الكتابة العربية حتى المقارنة تكون دقيقة:
/// حمزة = حمزه، أحمد = احمد، عبد الأمير = عبدالامير، علی = علي، گاطع = كاطع، ١٢٣ = 123، بدون تشكيل أو تطويل.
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
      case 0x06A9 || 0x06AA: // ک ڪ
        c = 0x0643; // ك
      case 0x06AF || 0x06B3 || 0x06B1: // گ (گاطع = كاطع)
        c = 0x0643; // ك
      case 0x0686: // چ (چاسب = جاسب)
        c = 0x062C; // ج
      case 0x067E: // پ
        c = 0x0628; // ب
      case 0x06A4 || 0x06A5: // ڤ
        c = 0x0641; // ف
      case 0x0698: // ژ
        c = 0x0632; // ز
      case 0x06D5 || 0x06BE || 0x06C1: // ە ھ ہ (كردي/فارسي)
        c = 0x0647; // ه
      case 0x06C6 || 0x06C7 || 0x06C8 || 0x06CB: // ۆ ۇ ۈ ۋ
        c = 0x0648; // و
      case 0x06CE || 0x06D0 || 0x06D2: // ێ ې ے
        c = 0x064A; // ي
      case 0x0695: // ڕ
        c = 0x0631; // ر
      case 0x06B5: // ڵ
        c = 0x0644; // ل
      case 0x00A0: // مسافة غير قابلة للكسر
        c = 0x20;
      case 0x066B: // ٫ فاصلة عشرية عربية
        c = 0x2E;
      case 0x066C: // ٬ فاصل آلاف عربي
        c = 0x2C;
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

final _dateRe = RegExp(r'^(\d{1,4})[/\-.](\d{1,2})[/\-.](\d{1,4})(?:\s+0{1,2}:00(?::00)?)?$');

/// يقرا تاريخ بأي صيغة شائعة: سنة-شهر-يوم، أو يوم/شهر/سنة (الصيغة العراقية).
/// إذا الرقم الثاني أكبر من 12 يعني الصيغة أمريكية (شهر/يوم/سنة).
(int, int, int)? parseDateKey(String s) {
  final t = normalizeText(s).trim();
  final m = _dateRe.firstMatch(t);
  if (m == null) return null;
  final g1 = m.group(1)!, g3 = m.group(3)!;
  final a = int.parse(g1), b = int.parse(m.group(2)!), c = int.parse(g3);
  int y, mo, d;
  if (g1.length == 4) {
    y = a; mo = b; d = c;
  } else if (g3.length == 4) {
    y = c;
    if (b > 12 && a <= 12) {
      mo = a; d = b;
    } else {
      d = a; mo = b;
    }
  } else {
    return null;
  }
  if (mo < 1 || mo > 12 || d < 1 || d > 31 || y < 1000) return null;
  return (y, mo, d);
}

/// رقم من نص (أرقام عربية/هندية، فواصل آلاف، مسافات) أو null.
double? numberValue(String s) {
  final t = normalizeText(s).replaceAll(RegExp(r'[,\s]'), '');
  if (!RegExp(r'^[-+]?(\d+\.?\d*|\.\d+)(e[-+]?\d+)?$').hasMatch(t)) return null;
  return double.tryParse(t);
}

/// يقارن قيمتين: أرقام بالقيمة (1001 = 1001.0)، تواريخ بالتاريخ، ونصوص بعد التوحيد.
/// إذا القيمتين أرقام أو تواريخ، النتيجة تنحسم بالقيمة نفسها (1.5 ≠ 15 حتى لو حروفها نفس الشي).
bool sameValue(String a, String b) {
  final na = numberValue(a), nb = numberValue(b);
  if (na != null && nb != null) return na == nb;
  // التواريخ: 1990-05-03 (من إكسل) = 3/5/1990 = 03.05.1990
  final da = parseDateKey(a), db = parseDateKey(b);
  if (da != null && db != null) return da == db;
  // تاريخ مقابل شي مو تاريخ: مختلفين (1/5/1990 ≠ 15/1990 حتى لو أرقامها نفس الترتيب)
  if ((da != null) != (db != null)) return normalizeText(a) == normalizeText(b);
  return compareKey(a) == compareKey(b);
}

/// أعمدة معروفة بشغل الملفات العراقية، حتى نربط "الرقم الإحصائي" = "رقم احصائي" = "الاحصائي".
const knownFields = <String, String>{
  'stat': 'الرقم الإحصائي',
  'jobno': 'الرقم الوظيفي',
  'name': 'الاسم',
  'rank': 'الرتبة',
  'rank_est': 'رتبة الملاك',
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

/// عمود الحقول غير المؤكدة: صور المرجع تنقرا مرتين، والخلايا الي اختلفت بين القراءتين تنكتب هنا.
const doubtColumnHeader = 'حقول غير مؤكدة (القراءة)';

/// يحول عنوان عمود لاسم موحد.
String canonicalField(String header) {
  final h = compareKey(header);
  if (h.isEmpty || h == compareKey(sourceColumnHeader) || h == compareKey(doubtColumnHeader)) return '';
  bool has(String k) => h.contains(compareKey(k));
  // التواريخ والقيم السابقة أعمدة بحالها (تاريخ الرتبة ≠ الرتبة، الوحدة السابقة ≠ الوحدة)
  if ((has('تاريخ') || has('date')) && !has('تولد') && !has('ميلاد')) return 'h:$h';
  if (has('سابق')) return 'h:$h';
  // صافي الراتب، المخصصات، الاستقطاعات: أعمدة بحالها، مو "الراتب"
  if (has('صافي') || has('مخصص') || has('استقطاع') || has('اجمالي')) return 'h:$h';
  // اسم الأب/الجد/الزوج ولقب: أعمدة بحالها، مو "الاسم"
  if (has('اسمالاب') || has('اسمالجد') || has('اسمالزوج') || h == 'الاب' || h == 'اللقب' || h == 'لقب') return 'h:$h';
  // "الموقع الجغرافي حسب المحافظة" عنوان مفصل، مو المحافظة
  if (has('موقع') || has('جغراف') || has('عنوان')) return 'address';
  // "الاحواضي"/"الاحصاي" = الإحصائي بقراءة صورة غلط (فرق حرفين بالكلمة)
  if (has('احصائ') || _nearWord(header, 'الاحصائي')) return 'stat';
  // "الوظيفة" = العنوان الوظيفي (منصب)، مو الرقم الوظيفي
  if (has('وظيف') && (has('رقم') || h == 'الوظيفي' || h == 'وظيفي')) return 'jobno';
  if (has('وظيف')) return 'h:$h';
  if (has('هيكل') || has('شاصي') || has('chassis') || has('vin')) return 'chassis';
  if (has('لوحه') || has('رقمالعجله') || has('plate')) return 'plate';
  if (has('سلاح') || has('بندقيه') || has('مسدس')) return 'weapon';
  if (has('اسمالام') || h == 'الام' || h == 'ام') return 'mother';
  if (has('رتب') && has('ملاك')) return 'rank_est';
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

/// كلمة بالعنوان قريبة من [key] بحرفين أو أقل (قراءة صورة: "الاحواضي" ≈ "الاحصائي").
bool _nearWord(String header, String key) {
  final k = compareKey(key);
  for (final w in normalizeText(header).split(RegExp(r'\s+'))) {
    final c = compareKey(w);
    if (c.length < 6 || (c.length - k.length).abs() > 1) continue;
    if (editDistance(c, k) <= 2) return true;
  }
  return false;
}

/// عدد الحروف الي لازم تتغير حتى تصير [a] = [b].
int editDistance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      final del = prev[j] + 1, ins = cur[j - 1] + 1, sub = prev[j - 1] + cost;
      cur[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// اسم عربي واضح للعمود الموحد.
String fieldLabel(String canonical, {String? fallback}) {
  if (canonical.startsWith('h:')) return fallback ?? canonical.substring(2);
  return knownFields[canonical] ?? fallback ?? canonical;
}

/// مفتاح موحد للرتبة: يفك الاختصارات (ن ض = نائب ضابط، ر ع = رئيس عرفاء، ن ع = نائب عريف)
/// ويشيل "د" (درجة) والفواصل، فـ "ن ض/ممتازة" = "نائب ضابط / د ممتازة" = "نائب ضابط/ دممتازة".
String rankKey(String v) {
  var t = normalizeText(v).replaceAll(RegExp(r'[\\/\-_.,،()]'), ' ');
  t = ' ${t.replaceAll(RegExp(r'\s+'), ' ')} ';
  const abbr = {
    ' ن ض ': ' نائب ضابط ',
    ' نض ': ' نائب ضابط ',
    ' ر ع ': ' رئيس عرفاء ',
    ' رع ': ' رئيس عرفاء ',
    ' ن ع ': ' نائب عريف ',
    ' نع ': ' نائب عريف ',
    ' م ا ': ' ملازم اول ',
    ' ج ': ' جندي ',
  };
  for (final e in abbr.entries) {
    while (t.contains(e.key)) {
      t = t.replaceAll(e.key, e.value);
    }
  }
  // "د" أو "درجه" قبل رقم الدرجة أو ممتازه
  t = t.replaceAll(RegExp(r' (درجه|د) ?(?=(\d|ممتاز))'), ' ').replaceAll(RegExp(r' د(?=ممتاز)'), ' ');
  t = t.replaceAll('ممتازه', 'ممتاز');
  return compareKey(t);
}

/// مفتاح موحد للمحافظة: يشيل كلمة "محافظة" والألقاب (المقدسة، الاشرف) و"ال"،
/// ويوحد الأسماء القديمة والجديدة: القادسية = الديوانية، التأميم = كركوك، الموصل = نينوى.
String govKey(String v) {
  var t = compareKey(v).replaceAll(RegExp(r'\s+'), ' ').trim();
  t = t.replaceAll(RegExp(r'^محافظه\s*'), '');
  t = t.replaceAll(RegExp(r'\s*(المقدسه|الاشرف|المنوره)$'), '');
  t = t.replaceAll(' ', '');
  if (t.startsWith('ال') && t.length > 3) t = t.substring(2);
  // الاسم القديم أو اسم مركز المحافظة ← اسم المحافظة
  const same = {
    'قادسيه': 'ديوانيه',
    'تاميم': 'كركوك',
    'موصل': 'نينوي',
    'ذيقار': 'ناصريه',
    'رمادي': 'انبار',
    'حله': 'بابل',
    'كوت': 'واسط',
    'عماره': 'ميسان',
    'سماوه': 'مثني',
    'بعقوبه': 'ديالي',
    'تكريت': 'صلاحالدين',
    'اربيل': 'اربيل',
    'هولير': 'اربيل',
  };
  return same[t] ?? t;
}

const _govs = {
  'بغداد', 'بصره', 'نينوي', 'اربيل', 'سليمانيه', 'دهوك', 'كركوك', 'ديالي', 'انبار', 'صلاحالدين',
  'بابل', 'كربلاء', 'كربلا', 'نجف', 'ديوانيه', 'واسط', 'ميسان', 'مثني', 'ناصريه', 'حلبجه',
};

/// هل القيمة اسم محافظة عراقية (بأي اسم قديم أو جديد)؟
bool isKnownGov(String v) => _govs.contains(govKey(v));

/// قيمة فارغة فعلياً بالمرجع (null أو None أو شرطة) ما تنطبق ع الملفات.
bool isBlankValue(String v) {
  final t = v.trim().toLowerCase();
  return t.isEmpty || t == 'null' || t == 'none' || t == '-' || t == '—' || t == 'nan';
}
