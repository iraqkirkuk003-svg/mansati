import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:xml/xml.dart';

/// دقة التحرير: تعديل كلمة لا يغيّر أي شيء آخر (الدمج، القوائم، الروابط، الحقول، الخطوط، حدود الأقسام).
void main() {
  final src = File('test/fixtures/word_real.docx').readAsBytesSync();
  EPara para(WordDoc d, String start) => d.blocks.whereType<EPara>().firstWhere((p) => p.text.startsWith(start));
  XmlElement outPara(DocxPkg k, String has) => elems(k.body, 'p').firstWhere((p) => paraText(p).contains(has));

  test('وورد: تعديل خلية في جدول مدموج يبقي الدمج والعروض والحدود والارتفاع', () {
    final d = WordDoc.parse(src);
    final t = d.blocks.whereType<ETable>().single;
    expect((t.cols, t.rows[0].length, t.rows[0][0].span, t.rows[1][0].vMerge, t.rows[2][0].vMerge), (3, 1, 3, 'restart', 'continue'));
    final p = t.rows[1][1].paras.single;
    applyTextChange(p, p.text, 'أحمد علي');
    t.dirty = true;
    final k = DocxPkg(d.save());
    final a = elems(DocxPkg(src).body, 'tbl').single, b = elems(k.body, 'tbl').single;
    expect(elems(b, 't').map((e) => e.innerText), ['عنوان مدموج', 'القسم', 'أحمد علي', '15', 'سارة', '22']);
    for (final n in ['gridSpan', 'vMerge', 'gridCol', 'tcW', 'tcBorders', 'trHeight', 'tblStyle', 'tblW', 'jc']) {
      expect(elems(b, n).map((e) => e.toXmlString()).toList(), elems(a, n).map((e) => e.toXmlString()).toList(), reason: n);
    }
  });

  test('وورد: إدراج وحذف صفوف وأعمدة في جدول مدموج', () {
    final d = WordDoc.parse(src);
    final t = d.blocks.whereType<ETable>().single;
    tableInsertRow(t, 2, 1); // وسط الدمج العمودي
    expect(t.rows[2].map((c) => c.vMerge), ['continue', null, null]);
    tableInsertCol(t, 1, 1); // يمر من وسط العنوان المدموج
    expect((t.cols, t.rows[0][0].span, t.rows[1].length), (4, 4, 4));
    expect(t.widths.fold(0, (a, b) => a + b), closeTo(9000, 4), reason: 'عرض الجدول ثابت');
    tableDeleteRow(t, 1);
    expect(t.rows[1][0].vMerge, 'restart', reason: 'بداية الدمج انتقلت');
    tableDeleteCol(t, 0);
    expect((t.cols, t.rows[0][0].span), (3, 3));
    final b = d.save();
    File('build/test_out/word_editor').parent.createSync(recursive: true);
    final again = WordDoc.parse(b).blocks.whereType<ETable>().single;
    expect((again.cols, again.rows.length), (3, 3));
    for (final r in again.rows) {
      expect(r.fold(0, (a, c) => a + c.span), 3);
    }
    expect(elems(DocxPkg(b).body, 'tblStyle').single.getAttribute('w:val'), 'TableGrid');
  });

  test('وورد: تعديل بند قائمة يبقى في قائمته ومستواه، وEnter يكمل نفس القائمة', () {
    final d = WordDoc.parse(src);
    final p = para(d, 'البند الأول');
    applyTextChange(p, p.text, 'البند الأول المعدّل');
    final (a, b) = splitPara(p, 6);
    final i = d.blocks.indexOf(p);
    d.blocks
      ..[i] = a
      ..insert(i + 1, b);
    final k = DocxPkg(d.save());
    final ids = elems(k.body, 'numPr').map((e) => e.toXmlString()).toList();
    expect(ids.length, 3);
    expect(ids.toSet().length, 1, reason: 'نفس الترقيم الأصلي');
    expect(ids.first, contains('w:val="1"'), reason: 'المستوى الثاني يبقى');
  });

  test('وورد: الخط اللاتيني ونوع التسطير والحجم والتباعد الثابت تبقى بعد تعديل النص', () {
    final d = WordDoc.parse(src);
    final p = para(d, 'نص بخطين');
    applyTextChange(p, p.text, '${p.text} وزيادة');
    var x = outPara(DocxPkg(d.save()), 'وزيادة').toXmlString();
    for (final s in ['w:ascii="Calibri"', 'w:cs="Simplified Arabic"', '<w:sz w:val="22"/>', '<w:szCs w:val="28"/>', 'w:val="double"', 'w:line="300"', 'w:lineRule="exact"']) {
      expect(x, contains(s));
    }
    // تغيير الحجم فقط يغيّر الحجم فقط
    styleRange(p, 0, p.text.length, (s) => s.copyWith(size: 20));
    x = outPara(DocxPkg(d.save()), 'وزيادة').toXmlString();
    expect(x, contains('<w:sz w:val="40"/>'));
    expect(x, contains('w:ascii="Calibri"'));
    expect(x, contains('w:val="double"'));
  });

  test('وورد: الرابط ورقم الصفحة والإشارة المرجعية تبقى بعد التعديل', () {
    final d = WordDoc.parse(src);
    final p = para(d, 'زر ');
    expect(p.segs.where((s) => s.obj != null).length, 1, reason: 'الحقل كائن واحد');
    applyTextChange(p, p.text, p.text.replaceFirst('الموقع', 'الموقع الرسمي'));
    final h = para(d, 'كشف');
    applyTextChange(h, h.text, 'كشف تجريبي جديد');
    final k = DocxPkg(d.save());
    final x = outPara(k, 'الرسمي');
    final link = elems(x, 'hyperlink').single;
    expect(paraText(link), 'الموقع الرسمي التجريبي');
    expect(elems(x, 'fldChar').length, 3);
    expect(elems(x, 'instrText').single.innerText, ' PAGE ');
    expect(x.toXmlString(), isNot(contains('nexaGroup')));
    expect(elems(k.body, 'bookmarkStart').length, 1);
    expect(elems(k.body, 'bookmarkEnd').length, 1);
  });

  test('وورد: حد القسم لا يضيع عند القسمة أو الدمج', () {
    final d = WordDoc.parse(src);
    final p = para(d, 'نهاية القسم');
    final (a, b) = splitPara(p, 5);
    final i = d.blocks.indexOf(p);
    d.blocks
      ..[i] = a
      ..insert(i + 1, b);
    expect(elems(DocxPkg(d.save()).body, 'sectPr').length, 2);
    d.blocks
      ..[i] = joinParas(a, b)
      ..removeAt(i + 1);
    final k = DocxPkg(d.save());
    expect(elems(k.body, 'sectPr').length, 2);
    expect(child(child(outPara(k, 'نهاية القسم'), 'pPr')!, 'sectPr'), isNotNull);
  });

  test('إكسل: النص المنسّق داخل الخلية ومعادلة الصفيف يبقيان بعد تعديل خلية أخرى', () {
    final k = XlsxPkg(File('test/fixtures/excel_rich.xlsx').readAsBytesSync());
    final s = k.sheet(0);
    expect(s.text(4, 0), 'عادي عريض');
    s.set(2, 1, XCell.ofNum(9));
    s.write();
    final b = k.save();
    final x = XlsxPkg(b).sheet(0);
    expect(x.cell(4, 0)!.rich, isNotNull);
    expect(x.cell(2, 3)!.array, (1, 1));
    expect(x.doc.toXmlString(), contains('t="array" ref="D3"'));
    Directory('build/test_out/excel_editor').createSync(recursive: true);
    // تغيير نص الخلية المنسقة يكتب النص الجديد
    x.cell(4, 0)!.text = 'جديد';
    x.write();
    expect(x.pkg.sheet(0).text(4, 0), 'جديد');
  });
}
