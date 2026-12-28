import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_store.dart';

import 'helpers/layout_check.dart';

/// شكل مجلدات الأرشيف بالضبط (طلب عباس 28 ديسمبر 2026)، بعد كل عملية (تغيير اسم قسم/اضبارة،
/// نقل كتاب بين أضابير وأقسام، تغيير نوعه وصنفه، حذف):
/// السنة ← الأقسام بس؛ القسم ← سجل أرقام الصادرة + الواردة + فهرس أضابيره + أضابيره؛
/// الاضبارة ← نموذج الترحيل + الواجهة (وورد) + مجلدات الكتب المصورة. ولا كتاب بغير مكانه. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('layout'));

  var n = 0;
  File pic(List<int> b) => File('${tmp.path}${sep}p${n++}.jpg')..writeAsBytesSync(b);

  test('شكل المجلدات بالضبط بعد كل عملية: ولا تداخل بين الأقسام والأضابير والصادرة والواردة', () async {
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}root'));
    s.ownUnit = 'الفوج التجريبي الثاني لواء التجربة الأول قيادة فرقة التجربة';
    await attachCoverTemplate(s, 'واجهة.docx', File('assets/templates/cover.docx').readAsBytesSync());
    final y = s.addYear(2026);
    final adm = s.addSection(y.id, 'الإدارة'), acc = s.addSection(y.id, 'الحسابات'), empty = s.addSection(y.id, 'قسم فارغ');
    final officers = s.addFolder(adm.id, 'نقل الضباط', '1/2/1');
    final ranks = s.addFolder(adm.id, 'نقل المراتب', '1/2/2');
    final pay = s.addFolder(acc.id, 'الرواتب', '3/1');
    Future<ArchiveDoc> doc(ArchiveFolder f, DocKind k, String num, String subj, {int att = 0}) async {
      final d = await s.addDoc(f, k, [pic([num.length, 1]), for (var i = 0; i < att; i++) pic([i, 9])],
          number: num, date: '2026/12/01', subject: subj, unit: k == DocKind.incoming ? 'جهة واردة' : '');
      s.approve(d);
      return d;
    }

    final o1 = await doc(officers, DocKind.outgoing, '812', 'كتابنا صادر ضباط', att: 2);
    final i1 = await doc(officers, DocKind.incoming, '812', 'كتابنا وارد ضباط بنفس الرقم');
    final i2 = await doc(ranks, DocKind.incoming, '40', 'كتابنا وارد مراتب', att: 1);
    final o2 = await doc(pay, DocKind.outgoing, '7', 'كتابنا صادر رواتب');
    await writeAll(s);
    await checkLayout(s, 'البداية');
    expect(o1.pages.first, contains('كتب مصورة صادرة صنف ج'));
    expect(i1.pages.first, contains('كتب مصورة واردة صنف ج'));

    // تغيير اسم القسم: مجلده وسجلاته وفهرسه بالاسم الجديد، والقديم ما يبقى
    await s.renameSection(acc, 'المالية');
    await writeAll(s);
    await checkLayout(s, 'اسم القسم');
    // نقل كتاب لاضبارة بقسم ثاني، وتغيير نوع وصنف
    await s.updateDoc(i2, folder: pay);
    await s.updateDoc(o2, kind: DocKind.incoming, unit: 'جهة واردة');
    s.setGrade(i1, 'ب');
    await writeAll(s);
    await checkLayout(s, 'نقل ونوع وصنف');
    expect(i2.pages.every((p) => p.contains('المالية')), isTrue);
    // تغيير اسم ورقم الاضبارة
    await s.renameFolder(officers, 'نقل وتعيين الضباط', '1/2/5');
    await writeAll(s);
    await checkLayout(s, 'اسم الاضبارة');
    // حذف كتاب (للسلة): يطلع من المجلدات والسجلات
    s.trash(o1);
    await writeAll(s);
    await checkLayout(s, 'حذف');
    // فتح من جديد: نفس الشكل، والصور سليمة
    final again = await ArchiveStore.open(s.root);
    await checkLayout(again, 'إعادة الفتح');
    for (final d in again.docs.where((d) => !d.isDeleted)) {
      for (final p in d.pages) {
        expect(await again.pageBytes(p), isNotNull);
      }
    }
    expect(empty.name, 'قسم فارغ');
  });
}
