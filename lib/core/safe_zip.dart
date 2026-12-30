import 'package:archive/archive.dart';

/// أكبر حجم بعد الفك نقبله من ملف مضغوط بنسبة غير طبيعية.
const _bigTotal = 400 << 20;
const _maxRatio = 120;

/// يفتح ملفاً مضغوطاً (وورد، إكسل، حزمة) بعد التأكد أنه ليس «قنبلة ضغط»:
/// ملف صغير يتحول عند الفك إلى حجم هائل يملأ الذاكرة ويوقف البرنامج.
Archive openZip(List<int> bytes) {
  final a = ZipDecoder().decodeBytes(bytes);
  var total = 0;
  for (final f in a.files) {
    total += f.size;
  }
  if (isZipBomb(bytes.length, total)) {
    throw const FormatException('الملف غير سليم: حجمه بعد الفك هائل مقارنة بحجمه، ولم يُفتح حمايةً للجهاز');
  }
  return a;
}

bool isZipBomb(int packed, int unpacked) => unpacked > _bigTotal && unpacked > packed * _maxRatio;
