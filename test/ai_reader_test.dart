import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/features/archive/folder_screen.dart' show applyRead;

/// قراءة الكتب بـ Gemini: كل حقل يتفحص بالكود (ما ينكتب شي غير مؤكد)، والبرنامج يتعلم من تصحيحاتك.
/// كل البيانات هنا تجريبية (أسماء وحدات وهمية).
http.Response _gem(String text) => http.Response(
    jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text},
            ],
          },
          'finishReason': 'STOP',
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  late Directory root;
  late ArchiveStore s;
  late ArchiveFolder f27, f312;
  late File page;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('ai_reader');
    page = File('${root.parent.path}/ai_p_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
    s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    f27 = s.addFolder(sec.id, 'تعاميم', '2/7');
    f312 = s.addFolder(sec.id, 'نقل المنتسبين', '3/12');
    s.ownUnit = 'فوج المثال الأول';
    s.addUnit('السرية الثانية', ['س٢ ف اخ٣']);
  });

  test('فك الجواب: JSON داخل ``` ، الأرقام كنص أو رقم، و«unclear» بأسماء البرنامج', () {
    final a = parseAiRead('```json\n{"issue":"2/7/812","number":812,"file_ref":"2/7","date":"2026/12/20","subject":"تعميم","sender":"فوج المثال الأول",'
        '"grade_word":"محدود","attachments":[],"unclear":["file_ref","sender","date","x"]}\n```')!;
    expect(a.number, '812');
    expect(a.fileRef, '2/7');
    expect(a.attachments, isEmpty);
    expect(a.unclear, {'fileRef', 'unit', 'date'});
    expect(parseAiRead('ما أعرف'), isNull);
    expect(parseAiRead('{"subject": ['), isNull);
    expect(parseAiRead('{"subject":"x","attachments":null}')!.attachments, isNull);
  });

  test('صادرة: الاضبارة تطابق اضابيرك، الأرقام الهندية تتحول، الجهة وحدتي، بدون شك', () {
    final a = parseAiRead('{"issue":"٢/٧/٨١٢","file_ref":"٧/٢","number":"٨١٢","date":"٢٠/١٢/٢٠٢٦","subject":"الموضوع/ تعميم الدوام",'
        '"sender":"فوج المثال الأول","grade_word":"","attachments":[],"unclear":[]}')!;
    final r = aiToResult(s, a, DocKind.outgoing, f27);
    expect(r.fileRef, '2/7', reason: 'المعكوس يطابق الاضبارة الموجودة');
    expect(r.number, '812');
    expect(r.date, '2026/12/20');
    expect(r.subject, 'تعميم الدوام');
    expect(r.unit, 'فوج المثال الأول');
    expect(r.doubts, isEmpty);
    expect(r.byAi, isTrue);
    expect(r.aiVals['number'], '٨١٢');
  });

  test('صادرة: رقم الاضبارة مو من اضابيرك = يبقى مقروء ويطلع شك؛ ومن العدد إذا الحقل فارغ', () {
    var r = aiToResult(s, parseAiRead('{"file_ref":"9/9","number":"5","date":"2026/12/20","subject":"س","sender":"فوج المثال الأول"}')!,
        DocKind.outgoing, f27);
    expect(r.fileRef, '9/9');
    expect(r.doubts, {'fileRef'});
    r = aiToResult(s, parseAiRead('{"issue":"2/7/ ـ٤٥ـ","date":"2026/12/20","subject":"س","sender":"فوج المثال الأول"}')!, DocKind.outgoing, f27);
    expect(r.fileRef, '2/7');
    expect(r.number, '45', reason: 'التطويل حول الرقم ينشال');
    expect(r.doubts, isEmpty);
  });

  test('ما يخمن: رقم بيه حروف/رموز، تاريخ ناقص، أو الذكاء قال «مو واضح» = فارغ أو مشكوك', () {
    final r = aiToResult(
        s,
        parseAiRead('{"issue":"","file_ref":"2/7","number":"?v??","date":"2026/12","subject":"طلب","sender":"فوج المثال الأول","unclear":["subject"]}')!,
        DocKind.outgoing,
        f27);
    expect(r.number, '');
    expect(r.date, '');
    expect(r.doubts, containsAll(['number', 'date', 'subject']));
    expect(r.notes['number'], isNotEmpty);
  });

  test('صادرة: الترويسة ما تشبه وحدتي = شك؛ ووحدتي مو مثبتة = تنكتب المقروءة مع شك', () {
    var r = aiToResult(s, parseAiRead('{"file_ref":"2/7","number":"1","date":"2026/12/20","subject":"س","sender":"لواء آخر تماماً"}')!,
        DocKind.outgoing, f27);
    expect(r.unit, 'فوج المثال الأول');
    expect(r.doubts, {'unit'});
    s.ownUnit = '';
    r = aiToResult(s, parseAiRead('{"file_ref":"2/7","number":"1","date":"2026/12/20","subject":"س","sender":"فوج المثال الأول"}')!,
        DocKind.outgoing, f27);
    expect(r.unit, 'فوج المثال الأول');
    expect(r.doubts, {'unit'});
  });

  test('واردة: بدون رقم اضبارة بخط اليد = الاضبارة الي اخترتها؛ الجهة بشكلها المتعلّم = اسمها بالمرجع', () {
    final r = aiToResult(
        s,
        parseAiRead('{"issue":"3/12/456","number":"456","file_ref":"","in_ref":"","date":"2026/12/15","subject":"طلب نقل منتسب",'
            '"sender":"س٢ ف اخ٣","grade_word":"محدود","attachments":["(١) طلب"],"unclear":[]}')!,
        DocKind.incoming,
        f312);
    expect(r.fileRef, '3/12');
    expect(r.number, '456');
    expect(r.unit, 'السرية الثانية');
    expect(r.attachNames, ['(١) طلب']);
    expect(r.doubts, {'grade'}, reason: 'كلمة «محدود» أول مرة: يسأل عن صنفها');
    s.learnGrade('محدود', 'ج');
    final r2 = aiToResult(s, parseAiRead('{"number":"1","date":"2026/12/15","subject":"س","sender":"السرية الثانية","grade_word":"محدود"}')!,
        DocKind.incoming, f312);
    expect(r2.grade, 'ج');
    expect(r2.doubts, isEmpty);
  });

  test('واردة: جهة مو بالمرجع = تنكتب المقروءة مع شك واقتراحات؛ رقم الوارد بخط اليد', () {
    final r = aiToResult(
        s,
        parseAiRead('{"number":"77","file_ref":"٣/١٢","in_ref":"١٥٠","date":"2026/12/15","subject":"س","sender":"السرية الثانية الجديدة"}')!,
        DocKind.incoming,
        f312);
    expect(r.unit, 'السرية الثانية الجديدة');
    expect(r.doubts, {'unit'});
    expect(r.unitSuggestions.map((u) => u.name), contains('السرية الثانية'));
    expect(r.fileRef, '3/12');
    expect(r.inRef, '150');
  });

  test('التعليمات: اضابير السنة، وحدتي، المرجع، والتصحيحات السابقة من نفس النوع', () async {
    final d = await s.addDoc(f312, DocKind.incoming, [page]);
    await applyRead(
        s,
        d,
        aiToResult(
            s,
            parseAiRead('{"number":"456","date":"2026/12/15","subject":"طلب نقل","sender":"فوج الاختبار الثالث السرية الثانية"}')!,
            DocKind.incoming,
            f312));
    expect(d.readVals['ai.unit'], 'فوج الاختبار الثالث السرية الثانية');
    // المستخدم يصحح الجهة والموضوع ويعتمد
    await s.updateDoc(d, unit: 'السرية الثانية', subject: 'طلب نقل منتسب');
    d.doubts.clear();
    s.approve(d);
    expect(s.aiFixes.map((x) => '${x.field}:${x.read}→${x.value}'),
        containsAll(['unit:فوج الاختبار الثالث السرية الثانية→السرية الثانية', 'subject:طلب نقل→طلب نقل منتسب']));
    expect(s.aiFixes.any((x) => x.field == 'number'), isFalse, reason: 'الرقم ما تغيّر');
    final ins = aiInstructions(s, DocKind.incoming, f312);
    expect(ins, contains('2/7 — تعاميم'));
    expect(ins, contains('3/12 — نقل المنتسبين'));
    expect(ins, contains('OUR UNIT: فوج المثال الأول'));
    expect(ins, contains('السرية الثانية (written as:'));
    expect(ins, contains('sender: «فوج الاختبار الثالث السرية الثانية» → «السرية الثانية»'));
    expect(ins, contains('INCOMING'));
    final out = aiInstructions(s, DocKind.outgoing, f27);
    expect(out, isNot(contains('CORRECTIONS')), reason: 'تصحيحات الواردة ما تخلط بالصادرة');
    expect(out, contains('OUTGOING'));
    // ينحفظ ويرجع بعد فتح الأرشيف من جديد
    await s.save();
    final s2 = await ArchiveStore.open(root);
    expect(s2.aiFixes.length, s.aiFixes.length);
  });

  test('التصحيحات: نفس الغلط يتحدّث (ما يتكرر)، والأحدث يبقى ضمن الحد', () async {
    for (var i = 0; i < aiFixesKept + 5; i++) {
      final d = await s.addDoc(f312, DocKind.incoming, [page], number: '${i + 1}', date: '2026/12/15', subject: 'س', unit: 'السرية الثانية');
      d.readVals['ai.subject'] = 'خطأ $i';
      s.approve(d);
    }
    expect(s.aiFixes.length, aiFixesKept);
    expect(s.aiFixes.last.read, 'خطأ ${aiFixesKept + 4}');
    final d = await s.addDoc(f312, DocKind.incoming, [page], number: '999', date: '2026/12/15', subject: 'صحيح', unit: 'السرية الثانية');
    d.readVals['ai.subject'] = 'خطأ ${aiFixesKept + 4}';
    s.approve(d);
    expect(s.aiFixes.where((x) => x.read == 'خطأ ${aiFixesKept + 4}').length, 1);
    expect(s.aiFixes.last.value, 'صحيح');
  });

  test('applyRead: رقم بيه رموز (مثل «?v?????») ما ينكتب، يبقى فارغ ويطلع شك', () async {
    final d = await s.addDoc(f312, DocKind.incoming, [page]);
    final r = ReadResult()
      ..number = '?v?????'
      ..fileRef = '3/1?'
      ..date = '2026/99/99'
      ..subject = 'طلب';
    await applyRead(s, d, r);
    expect(d.number, isNot(contains('?')));
    expect(d.fileRef, '');
    expect(d.date, '');
    expect(d.doubts, containsAll(['number', 'fileRef', 'date']));
  });

  test('الإرسال: الصورة والتعليمات تنبعث، JSON مطلوب؛ وبدون نت أو جواب غلط = null (يرجع للقارئ الداخلي)', () async {
    late Map<String, dynamic> sent;
    final ok = MockClient((r) async {
      if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/gemini-3.8-flash'}]}), 200);
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return _gem('{"number":"456","date":"2026/12/15","subject":"طلب","sender":"السرية الثانية","unclear":[]}');
    });
    final img = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 9, 9]);
    final r = await aiReadDocument(s, GeminiClient(apiKey: 'k', client: ok), [img], DocKind.incoming, f312);
    expect(r, isNotNull);
    expect(r!.number, '456');
    expect(r.unit, 'السرية الثانية');
    expect(r.doubts, isEmpty);
    expect(sent['generationConfig']['responseMimeType'], 'application/json');
    expect(sent['generationConfig']['temperature'], 0);
    expect((sent['systemInstruction']['parts'][0]['text'] as String), contains('3/12 — نقل المنتسبين'));
    expect(((sent['contents'] as List).first['parts'] as List)[1]['inline_data']['data'], base64Encode(img));

    final offline = MockClient((r) async => throw const SocketException('no net'));
    expect(await aiReadDocument(s, GeminiClient(apiKey: 'k', client: offline), [img], DocKind.incoming, f312), isNull);
    final junk = MockClient((r) async => r.method == 'GET' ? http.Response('{}', 200) : _gem('ما گدرت أقرا'));
    expect(await aiReadDocument(s, GeminiClient(apiKey: 'k', client: junk), [img], DocKind.incoming, f312), isNull);
    expect(await aiReadDocument(s, GeminiClient(apiKey: '', client: ok), [img], DocKind.incoming, f312), isNull, reason: 'بدون مفتاح');
  });

  group('قراءتين + حَكَم', () {
    final img = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 9, 9]);
    // كل نموذج يرجع جوابه، ونعدّ كم مرة انسأل
    GeminiClient model(String name, String? reply, Map<String, int> calls) => GeminiClient(
        apiKey: 'k',
        models: [name],
        thinkingLevel: null,
        client: MockClient((r) async {
          if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/$name'}]}), 200);
          calls[name] = (calls[name] ?? 0) + 1;
          if (reply == null) throw const SocketException('x');
          return _gem(reply);
        }));
    const good = '{"number":"456","date":"2026/12/15","subject":"طلب نقل","sender":"السرية الثانية","unclear":[]}';
    const other = '{"number":"458","date":"2026/12/15","subject":"طلب نقل","sender":"السرية الثانية","unclear":[]}';
    const third = '{"number":"459","date":"2026/12/15","subject":"طلب نقل","sender":"السرية الثانية","unclear":[]}';

    test('متطابقين: بدون حَكَم وبدون شك', () async {
      final calls = <String, int>{};
      final r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', good, calls), judge: model('j', good, calls)))!;
      expect(r.number, '456');
      expect(r.doubts, isEmpty);
      expect(r.verified, isTrue);
      expect(calls['j'], isNull);
    });

    test('مختلفين بالرقم: الحَكَم ويه الأول ← رقمه؛ ويه الثاني ← رقم الثاني؛ ويه ولا وحدة ← شك', () async {
      var calls = <String, int>{};
      var r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', other, calls), judge: model('j', good, calls)))!;
      expect(r.number, '456');
      expect(r.doubts, isEmpty);
      expect(calls['j'], 1);
      calls = {};
      r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', other, calls), judge: model('j', other, calls)))!;
      expect(r.number, '458');
      expect(r.doubts, isEmpty);
      expect(r.aiVals['number'], '458', reason: 'يتعلم من القيمة الي انكتبت');
      r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', other, calls), judge: model('j', third, calls)))!;
      expect(r.doubts, {'number'});
      expect(r.notes['number'], contains('قراءتان مختلفتان'));
      r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', other, calls), judge: model('j', null, calls)))!;
      expect(r.doubts, {'number'}, reason: 'الحَكَم ما رد');
    });

    test('الثاني فشل: الحَكَم يأكد؛ وإذا هم فشل = الأرقام والتاريخ شك؛ والكل فشل = null', () async {
      final calls = <String, int>{};
      var r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', null, calls), judge: model('j', good, calls)))!;
      expect(r.doubts, isEmpty);
      r = (await aiReadDocument(s, model('a', good, calls), [img], DocKind.incoming, f312,
          second: model('b', null, calls), judge: model('j', null, calls)))!;
      expect(r.doubts, {'number', 'date'});
      expect(r.number, '456', reason: 'القيمة تبقى بس تحتاج تأكيد');
      expect(
          await aiReadDocument(s, model('a', null, calls), [img], DocKind.incoming, f312,
              second: model('b', null, calls), judge: model('j', good, calls)),
          isNull);
    });

    test('صادرة: اختلاف شكل الترويسة بس ما يعتبر اختلاف (الجهة وحدتي)', () async {
      final calls = <String, int>{};
      final r = (await aiReadDocument(
          s,
          model('a', '{"file_ref":"2/7","number":"812","date":"2026/12/20","subject":"تعميم","sender":"فوج المثال الأول"}', calls),
          [img],
          DocKind.outgoing,
          f27,
          second: model('b', '{"file_ref":"2/7","number":"812","date":"2026/12/20","subject":"تعميم","sender":"فوج المثال الاول"}', calls),
          judge: model('j', null, calls)))!;
      expect(r.doubts, isEmpty);
      expect(r.unit, 'فوج المثال الأول');
      expect(calls['j'], isNull);
    });
  });

  test('واردة: انقرى اسم وحدتي بدل المرسل = فارغ + شك (ما ينكتب غلط)', () {
    final r = aiToResult(s, parseAiRead('{"number":"5","date":"2026/12/02","subject":"طلب","sender":"فوج المثال الأول"}')!, DocKind.incoming, f312);
    expect(r.unit, '');
    expect(r.doubts, {'unit'});
    expect(r.notes['unit'], contains('اسم وحدتك'));
  });

  test('التعليمات تشرح الاسم الكامل للجهة (من الأسفل للفرقة) بمثال وهمي', () {
    final ins = aiInstructions(s, DocKind.incoming, f312);
    expect(ins, contains('FULL name'));
    expect(ins, contains('«السرية م فوج ل لواء ع قيادة الفرقة ص»'));
  });

  test('رقم بخط اليد: ينكتب بس يحتاج تأكيد ✓ حتى لو القراءة واضحة', () {
    final r = aiToResult(
        s,
        parseAiRead('{"file_ref":"2/7","number":"813","date":"2026/12/20","subject":"س","sender":"فوج المثال الأول","handwritten":["number"],"unclear":[]}')!,
        DocKind.outgoing,
        f27);
    expect(r.number, '813');
    expect(r.doubts, {'number'});
    expect(r.notes['number'], contains('بخط اليد'));
  });

  test('شكل كتبنا: رقم من اليسار، وعدد الجهة المرسلة اقتراح، والتاريخ «ك١»', () {
    final keys = s; // القانونية ٧ والميرة ٤ معروفة
    ReadResult r(String j) => aiToResult(keys, parseAiRead(j)!, DocKind.incoming, null, picked: false);
    final a = r('{"issue":"23/7/1352","number":"1352","file_ref":"23/7","in_ref":"7612","date":"٥ / ك١ / ٢٠٢٦","subject":"موقف","sender":"لواء آخر"}');
    expect((a.fileRef, a.senderRef, a.inRef, a.number, a.date), ('7/23', '7/23', '7612', '1352', '2026/12/05'));
    final b = r('{"issue":"7/23/1352","number":"1352","file_ref":"","date":"2026/12/05","subject":"موقف","sender":"لواء آخر"}');
    expect((b.fileRef, b.senderRef, b.doubts.contains('fileRef')), ('', '7/23', true), reason: 'اقتراح لا أكثر');
    expect({for (final x in ['5/ك2/2026', '9 تشرين الثاني 2026', '٣/ت١/٢٠٢٦', '2026/آب/7', '1/كانون الأول/2026', '12/أيلول/2026', '5/1/2026', 'كتاب 5']) x: normalizeDate(x)}, {
      '5/ك2/2026': '2026/01/05', '9 تشرين الثاني 2026': '2026/11/09', '٣/ت١/٢٠٢٦': '2026/10/03', '2026/آب/7': '2026/08/07', //
      '1/كانون الأول/2026': '2026/12/01', '12/أيلول/2026': '2026/09/12', '5/1/2026': '2026/01/05', 'كتاب 5': '',
    });
  });

  test('السرعة: أول قراءة تُعرض حالاً، والثانية المتأخرة لا توقف، والاختلاف المعروف يُحسم بلا نموذج ثالث', () async {
    GeminiClient model(String json, [Duration wait = Duration.zero]) => GeminiClient(
        apiKey: 'k',
        direct: true,
        client: MockClient((r) async {
          expect(r.method, 'POST', reason: 'بلا طلب قائمة النماذج');
          await Future<void>.delayed(wait);
          return _gem(json);
        }));
    String j(String ref, String sender) => '{"issue":"7/23/1352","number":"1352","file_ref":"$ref","in_ref":"7612","date":"2026/12/05","subject":"موقف","sender":"$sender"}';
    final pages = [Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2])];
    final sw = Stopwatch()..start();
    var first = -1;
    final slow = await aiReadDocument(s, model(j('7/23', 'لواء آخر')), pages, DocKind.incoming, null,
        picked: false, year: s.years.single.id, second: model(j('7/23', 'لواء آخر'), const Duration(seconds: 6)), after: const Duration(milliseconds: 500), onFirst: (x) {
      first = sw.elapsedMilliseconds;
      expect((x.number, x.fileRef), ('1352', '7/23'));
    });
    expect(first, inInclusiveRange(0, 2000));
    expect(sw.elapsedMilliseconds, lessThan(4000));
    expect(slow!.doubts, containsAll(['number', 'date']), reason: 'قراءة واحدة: تحتاج نظرتك');

    var judged = 0;
    final judge = GeminiClient(
        apiKey: 'k',
        direct: true,
        client: MockClient((r) async {
          judged++;
          return http.Response('{}', 429);
        }));
    final r = await aiReadDocument(s, model(j('7/3', '(المشاور القانوني) لواء آخر')), pages, DocKind.incoming, null,
        picked: false, year: s.years.single.id, second: model(j('7/23', 'لواء آخر')), judge: judge);
    expect((r!.fileRef, r.readUnit, judged), ('7/23', 'لواء آخر', 0));
  });

  test('نموذج خلص حده المجاني: البديل فوراً بلا إعادة، ولا يُسأل ثانية', () async {
    GeminiClient.resetSlow();
    addTearDown(GeminiClient.resetSlow);
    final asked = <String>[];
    final c = GeminiClient(
        apiKey: 'k',
        direct: true,
        models: const ['a', 'b'],
        client: MockClient((r) async {
          asked.add(RegExp(r'models/(\w)').firstMatch(r.url.path)![1]!);
          return asked.last == 'a' ? http.Response('{}', 429) : _gem('تمام');
        }));
    final sw = Stopwatch()..start();
    expect(await c.ask('؟'), 'تمام');
    expect(await c.ask('؟'), 'تمام');
    expect(asked, ['a', 'b', 'b']);
    expect(sw.elapsedMilliseconds, lessThan(1500));
  });
}
