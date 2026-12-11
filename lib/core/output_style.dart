/// مفتاح الإعداد بالذاكرة.
const kArabicDigits = 'arabic_digits';

/// شكل محتوى الملفات الي يطلعها نيكسا (وورد، PDF، بوربوينت، إكسل، CSV).
class OutputStyle {
  /// الأرقام بالملفات: ١٢٣ (هندية) بدل 123. تنضبط من الإعدادات (الافتراضي: نعم).
  static bool arabicDigits = false;
}

const _ar = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];

/// يحول 0-9 إلى ٠-٩ (والفاصلة العشرية بين رقمين إلى ٫) إذا الإعداد مفعّل.
String outDigits(String s) {
  if (!OutputStyle.arabicDigits || s.isEmpty) return s;
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0x30 && c <= 0x39) {
      b.write(_ar[c - 0x30]);
    } else if (c == 0x2E &&
        i > 0 &&
        i < s.length - 1 &&
        _isDigit(s.codeUnitAt(i - 1)) &&
        _isDigit(s.codeUnitAt(i + 1))) {
      b.write('٫');
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}

bool _isDigit(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x0660 && c <= 0x0669);

/// شكل الأرقام للقيمة الي تنكتب بخلية موجودة: يمشي ويه الملف نفسه.
/// إذا الخلية الأصلية بيها 123 تبقى 123، وإذا بيها ١٢٣ تصير ١٢٣،
/// وإذا ما بيها أرقام ناخذ إعداد البرنامج.
String matchDigits(String value, String original) {
  var hasAr = false, hasEn = false;
  for (final c in original.codeUnits) {
    if (c >= 0x0660 && c <= 0x0669) hasAr = true;
    if (c >= 0x30 && c <= 0x39) hasEn = true;
  }
  if (hasAr) {
    final keep = OutputStyle.arabicDigits;
    OutputStyle.arabicDigits = true;
    try {
      return outDigits(value);
    } finally {
      OutputStyle.arabicDigits = keep;
    }
  }
  if (hasEn) return westernDigits(value);
  return outDigits(value);
}

/// يرجع ٠-٩ إلى 0-9 (و٫ إلى .).
String westernDigits(String s) {
  final b = StringBuffer();
  for (final c in s.codeUnits) {
    if (c >= 0x0660 && c <= 0x0669) {
      b.writeCharCode(0x30 + c - 0x0660);
    } else if (c == 0x066B) {
      b.write('.');
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}
