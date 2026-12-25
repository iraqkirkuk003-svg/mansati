import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/convert/conversions.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/pdf/text_quality.dart';
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/translate/doc_translate.dart' show translateNetWait;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

http.Response _ok(String text) => http.Response.bytes(
    utf8.encode(jsonEncode({
      'choices': [
        {'message': {'content': text}}
      ]
    })),
    200);

/// PDF مصوّر بطبقة نص مخربطة (ترميز خط قديم، مثل ملف «أسس فوج» الي جرّبه عباس):
/// التحويل لوورد ينقراه بالذكاء صفحة صفحة ويطلع نص وجداول قابلة للتعديل، مو صور.
void main() {
  // نص مخربط من نفس النوع (مو من ملف عباس)
  const garbled = r'''i.,r."3S.Jl 4+rll i,a.a3.lt rr-trJ! +lrdl t. OJlt-ll +r.!3J13 otS..;sJt cft \Ll 5.lril3 6_;lrYl !.lt d.e
otJli.iisll (it -JL -ll lo Jlr.Sll J^L.l! J&.ll 4r.. jllJ yl ,.!i1-1r!! .LrLiill tp.!,dl tprill d.JJll Yl CrlJl+.ll''';

  test('كشف النص المخربط: المخربط يتعرف، والعربي والإنجليزي السليم لا', () {
    expect(looksGarbled(garbled), isTrue);
    expect(looksGarbled('The organic solvents that are usually chosen for extracting are less polar than water, '
        'such as H2O and m/z 151.165 in the TLC and HPLC methods of separation.'), isFalse);
    expect(looksGarbled('يقوم الفوج بتنفيذ الواجبات المكلف بها وفق الخطة الموضوعة من قبل القيادة '
        'ويتم التنسيق مع الوحدات المجاورة والجهات الساندة في جميع المراحل'), isFalse);
    expect(looksGarbled('١٢ ٣٤'), isFalse, reason: 'نص قليل ما يحكم عليه');
  });

  late Directory tmp;
  late String pdfPath;
  setUpAll(() async {
    await pdfrxInitialize();
    tmp = Directory.systemTemp.createTempSync('ocr');
    final d = pw.Document();
    for (var i = 0; i < 3; i++) {
      d.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (_) => pw.Text(garbled, style: pw.TextStyle(font: pw.Font.helvetica(), fontSize: 12)),
      ));
    }
    pdfPath = '${tmp.path}/مصور.pdf';
    File(pdfPath).writeAsBytesSync(await d.save());
  });

  test('الذكاء يقرا كل صفحة: فقرات + جدول وورد حقيقي، والصفحة الي تفشل ملاحظة والباقي يكمل، والنسبة تتحرك', () async {
    translateNetWait = (_) => Duration.zero;
    var page = 0, verifies = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[{"id":"${GroqClient.visionModels.first}"}]}', 200);
      // التدقيق الثاني (صفحة بيها جدول): يرجّع نفس القراءة
      final body = utf8.decode(req.bodyBytes);
      if (body.contains('قراءة أولى')) {
        verifies++;
        return _ok('أسس تنظيم الفوج التجريبي\nيقوم الفوج بتنفيذ واجباته.\n| ت | الواجب | الملاحظات |\n| --- | --- | --- |\n| ١ | الحراسة | يومي |\n| ٢ | التدريب |  |');
      }
      page++;
      if (page == 2) return http.Response('bad request', 400); // الصفحة الثانية تفشل (مو نت)
      return _ok('أسس تنظيم الفوج التجريبي\nيقوم الفوج بتنفيذ واجباته.\n| ت | الواجب | الملاحظات |\n| --- | --- | --- |\n| ١ | الحراسة | يومي |\n| ٢ | التدريب |  |');
    });
    final progress = <String>[];
    conversionProgress = (f, t) => progress.add(t);
    final docx = await pdfOcrToDocx(GroqClient(apiKey: 'x', client: client), pdfPath, 3);
    conversionProgress = null;
    final d = parseDocx(docx);
    final text = d.plainText;
    expect(text, contains('أسس تنظيم الفوج التجريبي'));
    expect(text, contains('تعذّرت قراءة الصفحة 2'));
    expect(text, contains('ملاحظة: الصفحات 2'));
    final tables = d.blocks.whereType<DocTable>().toList();
    expect(tables.length, 2, reason: 'جدول بكل صفحة انقرت');
    expect(tables.first.rows.length, 3);
    expect(tables.first.rows[1].map((c) => c.plainText.trim()).toList(), ['١', 'الحراسة', 'يومي']);
    expect(tables.first.rows[2].last.plainText.trim(), '', reason: 'الخلية الفارغة تبقى فارغة');
    expect(progress.where((p) => p.startsWith('قراءة الصفحة')).length, 3);
    expect(verifies, 2, reason: 'كل صفحة بيها جدول تندقق مرة ثانية');
    expect(text.contains('⚠'), isFalse, reason: 'التدقيق ما غيّر شي');
  });

  test('صفحة بجدول درجات: القراءة المركّزة للبنود تصلّح الدرجة المنزاحة بالوورد وتعلّم الصفحة للمراجعة', () async {
    translateNetWait = (_) => Duration.zero;
    const shifted = '| ت | التفاصيل | الدرجة المخصصة |\n| --- | --- | --- |\n| | رابعا. بند تجريبي | ٥ |\n| | خامسا. بند ثاني | |\n| | تكملة البند | ١٠ |';
    var itemCalls = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[{"id":"${GroqClient.visionModels.first}"}]}', 200);
      final body = utf8.decode(req.bodyBytes);
      if (body.contains('وأول كلمتين')) {
        itemCalls++;
        return _ok('{"items":[{"marker":"رابعا","start":"بند تجريبي","grade":"١٠"},{"marker":"خامسا","start":"بند ثاني","grade":"٥"}]}');
      }
      return _ok(shifted); // القراءة الأولى والتدقيق نفس الشي
    });
    final docx = await pdfOcrToDocx(GroqClient(apiKey: 'x', client: client), pdfPath, 1);
    final d = parseDocx(docx);
    final rows = d.blocks.whereType<DocTable>().first.rows.map((r) => r.map((c) => c.plainText.trim()).toList()).toList();
    expect(itemCalls, 1);
    expect(rows[1], ['', 'رابعا. بند تجريبي', '١٠']);
    expect(rows[2], ['', 'خامسا. بند ثاني', '٥']);
    expect(rows[3], ['', 'تكملة البند', '']);
    expect(d.plainText, contains('⚠ راجع درجات جدول هذه الصفحة (1)'));
  });

  test('تحويل «PDF ← وورد» على PDF مخربط: ما يطلع صور ونص مخربط (يروح للذكاء، وبدونه رسالة واضحة)', () async {
    final c = conversionsFor({FileKind.pdf}).firstWhere((c) => c.id == 'pdf_docx');
    if (GroqClient().hasKey) return; // بالـCI ماكو مفتاح بهالخطوة
    await expectLater(c.run([(name: 'مصور.pdf', path: pdfPath)]),
        throwsA(predicate((e) => '$e'.contains('مصوّر') && '$e'.contains('الذكاء'))));
  });

  test('جدول من الذكاء: عمود التفاصيل الطويلة عريض والأرقام ضيقة، ** تصير غامق، والأرقام الفارسية تتوحد', () async {
    final rows = [
      for (var i = 1; i <= 12; i++) '| ${'$i'} | البند التجريبي رقم $i: متابعة تنفيذ الواجبات اليومية وإدامة السجلات والوثائق الخاصة بالوحدة | ۱۰ |  |',
    ];
    final text = '**تصنيف تجريبي**\n**أسس تقييم تجريبية لوحدة (۵۰۰) درجة**\n| ت | التفاصيل | الدرجة المخصصة | الملاحظات |\n| --- | --- | --- | --- |\n${rows.join('\n')}\n( ۲۳ - ۱ )';
    final secs = aiTextToSections(text);
    final docx = buildDocx(sections: secs);
    Directory('build/test_out/pdf_layout').createSync(recursive: true);
    File('build/test_out/pdf_layout/ocr_table.docx').writeAsBytesSync(docx);
    final d = parseDocx(docx);
    final all = d.plainText;
    expect(all.contains('**'), isFalse, reason: 'النجوم تنشال');
    expect(all.contains(RegExp('[۰-۹]')), isFalse, reason: 'ماكو أرقام فارسية');
    expect(all, contains('٥٠٠'));
    final firstPara = d.blocks.whereType<DocParagraph>().first;
    expect(firstPara.plainText.trim(), 'تصنيف تجريبي');
    expect(firstPara.runs.first.bold, isTrue);
    final w = tableWidths(secs.firstWhere((s) => s.table.isNotEmpty).table, 4);
    expect(w.reduce((a, b) => a + b), 9638);
    expect(w[1], greaterThan(w[0] * 3), reason: 'التفاصيل أعرض بهواية من التسلسل');
    expect(w[1], greaterThan(w[2] * 2));
    expect(w.every((x) => x >= 900), isTrue, reason: "أرقام مثل ٢٥٠٠ ما تنقص");
  });

  test('الدرجة بصف لحالها فوك كلامها (الخلية عالية): تندمج بنفس الصف، و«سرى» تحت خط ← «سري»', () {
    const text = 'سرى | | |\n| التفاصيل | الدرجة | الملاحظات |\n| --- | --- | --- |\n'
        '| تكملة بند سابق بدون درجة |  |  |\n| | ١٠ | |\n| رابعا. بند تجريبي طويل على عدة أسطر |  |  |\n'
        '| | ٥ | |\n| خامسا. بند ثاني |  |  |\n| سادسا. بند بدرجته | ٣ | |\n**سرى**';
    final secs = aiTextToSections(text);
    final paras = [for (final s in secs) ...s.paragraphs];
    expect(paras.first, 'سري');
    expect(paras.last, '**سري**');
    final table = secs.firstWhere((s) => s.table.isNotEmpty).table;
    expect(table.map((r) => r.join('|')).toList(), [
      'التفاصيل|الدرجة|الملاحظات',
      'تكملة بند سابق بدون درجة||',
      'رابعا. بند تجريبي طويل على عدة أسطر|١٠|',
      'خامسا. بند ثاني|٥|',
      'سادسا. بند بدرجته|٣|',
    ]);
    // كلمة «سرى» بنص جملة ما تتغير
    expect(aiTextToSections('المصادر سرى والوكالات').first.paragraphs.first, 'المصادر سرى والوكالات');
  });

  test('الرقم بنفس عمود الكلام بصف لحاله: يروح لعمود الدرجة بصف كلامه، وتنحسب التصليحات', () {
    const text = '| ت | التفاصيل | الدرجة المخصصة | الملاحظات |\n| --- | --- | --- | --- |\n'
        '| | تكملة بند سابق | | |\n| | ١٠ | | |\n| | رابعا. بند طويل | | |\n| | ٥ | | |\n| | خامسا. بند ثاني | | |';
    var fixes = -1;
    final table = aiTextToSections(text, onTableFixes: (n) => fixes = n).firstWhere((s) => s.table.isNotEmpty).table;
    expect(fixes, 2);
    expect(table.map((r) => r.join('|')).toList(), [
      'ت|التفاصيل|الدرجة المخصصة|الملاحظات',
      '|تكملة بند سابق||',
      '|رابعا. بند طويل|١٠|',
      '|خامسا. بند ثاني|٥|',
    ]);
  });

  test('سطور كلام الخلية الي انكتبت صفوف: تنضم لبندها، والبنود الجديدة تبقى', () {
    const text = '| التفاصيل | الدرجة |\n| --- | --- |\n| رابعا. بند أول طويل | ١٠ |\n| تكملة البند الأول | |\n| على سطر ثالث | |\n'
        '| خامسا. بند ثاني | ٥ |\n| (١) فرع أول | ٢ |\n| أ. فرع حرفي | ٢ |\n| البديلة. | |';
    final table = aiTextToSections(text).firstWhere((s) => s.table.isNotEmpty).table;
    expect(table.map((r) => r.join('|')).toList(), [
      'التفاصيل|الدرجة',
      'رابعا. بند أول طويل تكملة البند الأول على سطر ثالث|١٠',
      'خامسا. بند ثاني|٥',
      '(١) فرع أول|٢',
      'أ. فرع حرفي البديلة.|٢',
    ]);
  });

  test('القراءة المركّزة للبنود تصلّح الدرجات المنزاحة (مثل الصفحة ٣): كل بند ياخذ درجته والتكملة تنشال منها', () {
    const text = '| ت | التفاصيل | الدرجة المخصصة | الملاحظات |\n| --- | --- | --- | --- |\n'
        '| | ثالثا. بند تجريبي | | |\n| | الزيارات والمتابعة | ١٠ | |\n| | رابعاً . بند الحركة | ٥ | |\n'
        '| | خامسا. بند ثاني | | |\n| | تكملة البند الثاني | ١٠ | |\n| | سادسا. بند ثالث | ١٠ | |\n| | احد عشر. بند أخير | ١٠ | |';
    final secs = aiTextToSections(text);
    final fixes = applyItemGrades(secs, [('ثالثا. بند', '5'), ('رابعا. بند', '10'), ('خامسا. بند', '٥'), ('سادسا. بند', '10'), ('احد عشر. بند', '10')]);
    final table = secs.firstWhere((s) => s.table.isNotEmpty).table;
    String gradeOf(String start) => table.firstWhere((r) => r[1].startsWith(start))[2].replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');
    expect(gradeOf('ثالثا'), '5');
    expect(gradeOf('الزيارات'), '', reason: 'تكملة ثالثا ما إلها درجة');
    expect(gradeOf('رابعاً'), '10');
    expect(gradeOf('خامسا'), '5');
    expect(gradeOf('تكملة'), '');
    expect(gradeOf('سادسا'), '10');
    expect(gradeOf('احد عشر'), '10');
    expect(fixes, greaterThanOrEqualTo(5));
    // القراءة الثانية ما بيها بنود (أو فشلت): الجدول ما يتغير
    final again = aiTextToSections(text);
    expect(applyItemGrades(again, const []), 0);
    // القراءة الثانية غلطت بالرقم نفسه (٥ انقرت ٠، مثل الي صار بالفحص الحقيقي): ما نغيّر، بس الصفحة تنعلّم
    const right = '| التفاصيل | الدرجة |\n| --- | --- |\n| ثالثا. بند | ٥ |\n| رابعا. بند | ١٠ |\n| خامسا. بند | ٥ |';
    final r = aiTextToSections(right);
    final doubt = applyItemGrades(r, [('ثالثا. بند', '٠'), ('رابعا. بند', '١٠'), ('خامسا. بند', '٠')]);
    expect(r.firstWhere((s) => s.table.isNotEmpty).table.map((x) => x[1]).toList(), ['الدرجة', '٥', '١٠', '٥']);
    expect(doubt, 2, reason: 'اختلافين ينحسبون حتى الصفحة تنعلّم للمراجعة');
  });
}
