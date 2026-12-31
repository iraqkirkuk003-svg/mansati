import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ar_text.dart';
import 'package:nexa/core/errors.dart';
import 'package:nexa/features/common/pick.dart' show editedName;

void main() {
  test('العدد والمعدود بصيغة عربية صحيحة', () {
    expect([for (final n in [0, 1, 2, 3, 10, 11, 100, 103, 111]) counted(n, 'ملف')], ['0 ملف', 'ملف واحد', 'ملفان', '3 ملفات', '10 ملفات', '11 ملفاً', '100 ملف', '103 ملفات', '111 ملفاً']);
    expect([for (final n in [1, 2, 5, 40, 200]) counted(n, 'صورة', gen: true)], ['صورة واحدة', 'صورتين', '5 صور', '40 صورة', '200 صورة']);
    expect([for (final n in [1, 2, 5, 40]) counted(n, 'خلية', adj: 'مختلف')], ['خلية واحدة مختلفة', 'خليتان مختلفتان', '5 خلايا مختلفة', '40 خلية مختلفة']);
    expect([counted(0, 'كتاب', adj: 'مرحّل'), counted(102, 'كتاب', adj: 'مرحّل')], ['0 كتاب مرحّل', '102 كتاب مرحّل']);
    expect([for (final n in [1, 2, 5, 40]) counted(n, 'عمود', adj: 'جديد', gen: true)], ['عمود واحد جديد', 'عمودين جديدين', '5 أعمدة جديدة', '40 عموداً جديداً']);
  });

  test('اسم النسخة المعدّلة لا يتكرر', () {
    expect(editedName('كشف.xlsx'), 'كشف (معدّل)');
    expect(editedName('كشف (معدّل).xlsx'), 'كشف (معدّل 2)');
    expect(editedName('كشف (معدّل 9).xlsx'), 'كشف (معدّل 10)');
    expect(editedName('صورة (معدّلة).jpg', word: 'معدّلة'), 'صورة (معدّلة 2)');
  });

  test('رسائل الأخطاء العربية بلا بادئة برمجية', () {
    expect(friendlyError(StateError('تعذّر تشغيل النموذج')), 'تعذّر تشغيل النموذج');
    expect(friendlyError(ArgumentError('قيمة غير صحيحة')), 'قيمة غير صحيحة');
    expect(friendlyError(Exception('ملف تالف')), 'ملف تالف');
    for (final e in [const FormatException('bad zip'), StateError('No element'), RangeError.index(3, const [])]) {
      expect(friendlyError(e), 'تعذّرت قراءة الملف: صيغته غير مدعومة أو الملف تالف.');
    }
  });
}
