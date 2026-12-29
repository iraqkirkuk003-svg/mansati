import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/pdf/pdf_edit.dart' show parsePageRange, looksGarbled;

void main() {
  test('مدى صفحات الطباعة: أرقام إنكليزية وعربية، فواصل، مدى، تكرار، وخطأ', () {
    expect(parsePageRange('1-3, 5', 10), [0, 1, 2, 4]);
    expect(parsePageRange('١-٣،٥', 10), [0, 1, 2, 4]);
    expect(parsePageRange(' 2 ', 3), [1]);
    expect(parsePageRange('3-1', 5), [2, 1, 0]);
    expect(parsePageRange('1,1,2', 5), [0, 1]);
    expect(parsePageRange('2 – 4', 5), [1, 2, 3]);
    expect(parsePageRange('', 5), isNull);
    expect(parsePageRange('0', 5), isNull);
    expect(parsePageRange('6', 5), isNull);
    expect(parsePageRange('1-9', 5), isNull);
    expect(parsePageRange('أ', 5), isNull);
  });

  test('نص PDF غير مقروء (طبقة تعرف ضوئي خاطئة) ينكشف، والنص الصحيح لا', () {
    expect(looksGarbled(r'i(Ji.,rrs."ll3lS .IJl IIII4+(rr)ll I (4it-,.#oa)..r al 3I|.lt (Errr\Irlt-l1llltIlot 1Yor.ooo.-o.YEJo .,.l!\ )I'), isTrue);
    expect(looksGarbled('مجمل أسس تفتيش (الفحصي) لفوج مشاة'), isFalse);
    expect(looksGarbled('Invoice number 2026 for Ali Hassan'), isFalse);
    expect(looksGarbled('Phone: 07701234567'), isFalse);
    expect(looksGarbled('Total'), isFalse);
    expect(looksGarbled('.............. 12'), isFalse);
    expect(looksGarbled('www.example.com/docs'), isFalse);
    expect(looksGarbled('ab\uFFFDcd efgh ijk'), isTrue);
  });
}
