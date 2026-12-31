import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_delete.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/form_names.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'screens_test.dart' show loadFonts;

/// أمان ملفات المستخدم داخل مجلدات الأرشيف، ودقة ما يدخل السجل بعد التعديل والاسترجاع. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    ArchiveCtx.aiFactory = AiReaders.builtIn;
    ArchiveCtx.close();
  });

  List<String> files() => [
        for (final e in st().root.listSync(recursive: true).whereType<File>())
          if (!e.path.contains('.nexa_archive') && !e.path.contains('نماذج')) e.path.substring(st().root.path.length + 1),
      ]..sort();
  File put(String rel) => File('${st().root.path}$sep$rel')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('ملف عباس $rel');
  int mine() => st().root.listSync(recursive: true).whereType<File>().where((f) => (f.path.endsWith('.xlsx') || f.path.endsWith('.docx')) && f.lengthSync() < 400 && f.readAsStringSync().startsWith('ملف عباس')).length;

  testWidgets('ملفات المستخدم تبدأ بـ«اضبارة» و«فهرس» و«سجل»: الترحيل والتعديل والحذف لا تمسها، ونماذج نيكسا القديمة تُشال', (t) async {
    await t.runAsync(() async {
      c = await openCorner();
      final f = byNum(c, '1/47'), sec = st().sectionOf(f), y = st().yearOf(sec), one = byNum(c, '1/2/1');
      final dir = st().folderPath(one);
      put('$dir${sep}اضبارة نقل وتعيين الضباط قديمة.xlsx');
      put('$dir${sep}اضبارة نقل وتعيين الضباط ١-٢-١ نسختي.xlsx');
      put('$dir${sep}واجهة اضبارة قديمة.docx');
      put('2027${sep}الإدارة${sep}فهرس أضابير 2015.docx');
      put('2027${sep}الإدارة${sep}سجل أرقام الكتب القديمة.xlsx');
      put('2027${sep}فهرس الأضابير 2027.docx');
      expect(mine(), 6);
      Future<void> check(String step) async {
        await c.commit(registers: st().folders);
        expect(mine(), 6, reason: '$step\n${files().join('\n')}');
        for (final x in st().folders) {
          final names = [for (final e in Directory('${st().root.path}$sep${st().folderPath(x)}').listSync().whereType<File>()) e.uri.pathSegments.last];
          expect(names.where((n) => isFormFile(n, [registerBase(x)])), hasLength(1), reason: '$step: $names');
          expect(names.where((n) => isFormFile(n, [coverBase(x)])), hasLength(1), reason: '$step: $names');
          final other = [for (final n in names) if (!isFormFile(n, folderForms(x)) && !n.contains('قديم') && !n.contains('نسختي')) n];
          expect(other, isEmpty, reason: '$step: نموذج قديم باقٍ $other');
        }
        for (final x in st().sections) {
          final names = [for (final e in Directory('${st().root.path}$sep${st().yearOf(x).year}$sep${safeName(x.name)}').listSync().whereType<File>()) e.uri.pathSegments.last];
          expect([for (final n in names) if (!n.contains('القديمة') && !n.contains('2015')) n], hasLength(3), reason: '$step: $names');
        }
      }

      await check('ترحيل');
      await st().renameFolder(one, 'تنقلات الضباط', '١/٢/١');
      await check('اسم الإضبارة');
      await st().renameFolder(one, 'تنقلات الضباط', '١/٣/١');
      await check('رقم الإضبارة');
      await st().renameSection(sec, 'الإدارة العامة');
      await check('اسم القسم');
      await st().renameYear(y, 2028);
      await check('السنة');
      // مجلد بالاسم الجديد موجود وفيه ملف: ينتقل إليه العمل ولا تبقى نماذج في المجلد القديم
      put('2028${sep}الإدارة العامة${sep}عام جديد - ١-٤٧${sep}ورقتي.xlsx');
      final old = st().folderPath(f);
      await st().renameFolder(f, 'عام جديد', '١/٤٧');
      await c.commit(registers: st().folders);
      expect(Directory('${st().root.path}$sep$old').existsSync(), isFalse, reason: 'المجلد القديم فارغ فينشال');
      expect(mine(), 7);
      // حذف الإضبارة: ملفات المستخدم باقية
      await removeFromArchive(st(), folders: [one]);
      expect(mine(), 7, reason: files().join('\n'));
      expect(files().where((x) => x.contains('تنقلات الضباط') && !File('${st().root.path}$sep$x').readAsBytesSync().take(4).contains(0xD9)), isEmpty, reason: 'نماذج المحذوفة انشالت');
    });
  });

  testWidgets('سجل قديم للمستخدم بنفس اسم نموذج نيكسا يُحفظ جانباً ولا يُكتب فوقه، والتحديث من إصدار سابق لا يكرر شيئاً', (t) async {
    await t.runAsync(() async {
      c = await openCorner();
      final sec = st().sectionOf(byNum(c, '1/47'));
      put('2027${sep}الإدارة${sep}الإجازات - ١-١٩${sep}اضبارة الإجازات ١-١٩.xlsx');
      put('2027${sep}الإدارة${sep}الإجازات - ١-١٩${sep}واجهة اضبارة الإجازات ١-١٩.docx');
      final f = st().addFolder(sec.id, 'الإجازات', '١/١٩');
      await c.commit(registers: [f]);
      await c.commit(registers: [f]);
      final names = [for (final e in Directory('${st().root.path}$sep${st().folderPath(f)}').listSync().whereType<File>()) e.uri.pathSegments.last]..sort();
      expect(names, ['اضبارة الإجازات ١-١٩ (ملفي السابق).xlsx', 'اضبارة الإجازات ١-١٩.xlsx', 'واجهة اضبارة الإجازات ١-١٩ (ملفي السابق).docx', 'واجهة اضبارة الإجازات ١-١٩.docx']);
      expect(mine(), 2);
      // إصدار سابق: لا قائمة أسماء محفوظة ← الموجود كله كتبه نيكسا
      final before = files();
      st().extra.remove('formNames');
      await st().save();
      await c.mirror.stop();
      final root = st().root.path;
      ArchiveCtx.close();
      c = await ArchiveCtx.open(root);
      await c.commit(registers: st().folders);
      expect(files(), before);
      await st().renameFolder(byNum(c, '1/47'), 'العام', '١/٤٧');
      await c.commit(registers: st().folders);
      expect(files().where((x) => x.contains('اضبارة عام')), isEmpty, reason: 'أول تعديل بعد التحديث: القديم انشال');
    });
  });

  Future<void> start(WidgetTester t, Widget Function() w, {Future<void> Function()? before}) async {
    size(t, const Size(412, 1700));
    await t.runAsync(() async {
      c = await openCorner();
      if (before != null) await before();
    });
    await t.pumpWidget(app(w()));
    await t.pump(const Duration(milliseconds: 400));
  }

  String coverText(ArchiveFolder f) {
    final z = ZipDecoder().decodeBytes(File('${st().root.path}$sep${st().folderPath(f)}$sep${coverBase(f)}.docx').readAsBytesSync());
    return RegExp(r'<w:t[^>]*>([^<]*)</w:t>').allMatches(utf8.decode(z.findFile('word/document.xml')!.content as List<int>)).map((m) => m[1]).join();
  }

  testWidgets('وثيقة مرحّلة: تاريخ إلى سنة أخرى يُسأل عنه، والتاريخ غير الموجود لا يُؤكَّد، و«ثبّته اسم وحدتي» يكتب كل النماذج', (t) async {
    await start(t, () => DocScreen(ctx: c, doc: doc(c, '13')), before: () async {
      final y = st().addYear(2028);
      st().addFolder(st().addSection(y.id, 'الإدارة').id, 'نقل وتعيين الضباط', '١/٢/١');
      await c.commit(registers: st().folders);
    });
    final d = doc(c, '13'), from = byNum(c, '1/2/1');
    await type(t, 'archive_field_date', '2028/01/05');
    await tap(t, 'archive_approve');
    await tap(t, 'later_year_back');
    expect((d.date, d.folderId), ('2027/01/04', from.id), reason: 'رجوع: لم يُحفظ شيء');
    await tap(t, 'archive_approve');
    await tap(t, 'later_year_move');
    await until(t, () => d.date == '2028/01/05' && d.folderId != from.id, 'النقل إلى سنتها');
    await settle(t, c);
    final to = st().folderOf(d);
    expect(st().yearOf(st().sectionOf(to)).year, 2028);
    expect((inRegister(c, from, 'كتاب ثالث'), inRegister(c, to, 'كتاب ثالث')), (false, true));
    // اسم الوحدة
    await type(t, 'archive_field_unit', 'فوج المثال الجديد');
    await tap(t, 'archive_unit_set_own');
    await tapText(t, 'تغيير');
    await until(t, () => st().ownUnit == 'فوج المثال الجديد', 'الاسم');
    await settle(t, c);
    for (final f in st().folders) {
      expect(coverText(f), contains('فوج المثال الجديد'), reason: 'واجهة ${f.name}');
    }
    expect(inRegister(c, to, 'فوج المثال الجديد'), isTrue, reason: 'سطر الوثيقة نفسها');
    expect(doc(c, '10').unit, 'الفوج التجريبي', reason: 'الصادرة السابقة كما هي');

    // جديدة بتاريخ مشكوك وغير موجود
    late ArchiveDoc p;
    await t.runAsync(() async => p = await st().addDoc(from, DocKind.incoming, const [], number: '70', date: '', subject: 'م', unit: 'ج', doubts: {'date'}));
    await t.pumpWidget(app(DocScreen(key: UniqueKey(), ctx: c, doc: p)));
    await t.pump(const Duration(milliseconds: 400));
    await type(t, 'archive_field_date', '2027/02/30');
    await tap(t, 'archive_confirm_date');
    expect(p.doubts, contains('date'));
    expect(find.textContaining('غير موجود في التقويم'), findsOneWidget);
    await type(t, 'archive_field_date', '2027/02/27');
    await tap(t, 'archive_confirm_date');
    await until(t, () => p.doubts.isEmpty && p.date == '2027/02/27', 'التأكيد');
    await close(t);
  });

  testWidgets('السلة: استرجاع وثيقة أُعطي رقمها لغيرها ← للمراجعة ولا يتكرر الرقم في السجل، وغيرها ترجع إلى السجل', (t) async {
    await start(t, () => TrashScreen(ctx: c), before: () async {
      final f = byNum(c, '1/2/1');
      st()
        ..trash(doc(c, '10'))
        ..trash(doc(c, '11'));
      await addManualDoc(st(), f, DocKind.outgoing, number: '10', date: '2027/1/9', subject: 'أخذ رقم عشرة');
      await c.commit(registers: st().folders);
    });
    final f = byNum(c, '1/2/1'), a = st().docs.firstWhere((d) => d.subject == 'كتاب مصور عشرة'), b = doc(c, '11');
    await tap(t, 'trash_restore_${a.id}');
    await until(t, () => !a.isDeleted, 'الاسترجاع');
    await settle(t, c);
    expect(a.status, DocStatus.pending);
    expect((inRegister(c, f, 'كتاب مصور عشرة'), inRegister(c, f, 'أخذ رقم عشرة')), (false, true));
    await tap(t, 'trash_restore_${b.id}');
    await until(t, () => !b.isDeleted, 'الثانية');
    await settle(t, c);
    expect((b.status, inRegister(c, f, 'كتاب مكتوب')), (DocStatus.approved, true));
    expect(find.text('السلة فارغة'), findsOneWidget);
    await close(t);
  });

  testWidgets('«اقرأ من جديد» على وثيقة مرحّلة: تملأ الخانات فقط، والسجل لا يتغير إلا بعد «حفظ التعديل»', (t) async {
    ArchiveCtx.aiFactory = () => AiReaders(GeminiClient(
          apiKey: 'k',
          client: MockClient((r) async {
            if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/gemini-3.8-flash'}]}), 200);
            const a = '{"number":"612","folderFromIssue":"1/2/1","date":"2027/01/06","subject":"موضوع قُرئ من الصورة","sender":"الفوج التجريبي","unclear":[]}';
            return http.Response.bytes(utf8.encode(jsonEncode({'candidates': [{'content': {'parts': [{'text': a}]}}]})), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }),
        ));
    await start(t, () => DocScreen(ctx: c, doc: doc(c, '10')));
    final d = doc(c, '10'), f = byNum(c, '1/2/1');
    String field(String x) => t.widget<TextField>(k('archive_field_$x')).controller!.text;
    await tap(t, 'archive_read');
    await until(t, () => field('subject') == 'موضوع قُرئ من الصورة', 'الخانات');
    await settle(t, c);
    expect((westernDigits(field('number')), field('date')), ('612', '2027/01/06'));
    expect((d.number, d.subject, d.doubts.length, d.status), ('10', 'كتاب مصور عشرة', 0, DocStatus.approved), reason: 'المرحّلة لم تتغير');
    expect(inRegister(c, f, 'كتاب مصور عشرة'), isTrue);
    await tap(t, 'archive_approve');
    await until(t, () => d.subject == 'موضوع قُرئ من الصورة', 'الحفظ');
    await settle(t, c);
    expect((inRegister(c, f, 'كتاب مصور عشرة'), inRegister(c, f, 'موضوع قُرئ من الصورة'), d.pages.first.contains('٦١٢')), (false, true, true));
    await close(t);
  });

  testWidgets('صور وضعها المستخدم بيده في مجلد الكتب المصورة: لا تُمسح ولا يُكتب فوقها، ويُخبر بها عند الفتح', (t) async {
    size(t, const Size(412, 915));
    late String root, dirPath;
    final a = <int>[], b = <int>[];
    await t.runAsync(() async {
      c = await openCorner();
      root = st().root.path;
      final f = byNum(c, '1/47');
      dirPath = '$root$sep${st().photoDirsOf(f).firstWhere((x) => x.contains('واردة'))}';
      a.addAll(page(31).readAsBytesSync());
      b.addAll(page(32).readAsBytesSync());
      File('$dirPath${sep}IMG_2027.jpg').writeAsBytesSync(a);
      File('$dirPath$sep٥٥.jpg').writeAsBytesSync(b); // نفس اسم الكتاب القادم رقم ٥٥
      final r = await addManualDoc(st(), f, DocKind.incoming, number: '55', date: '2027/1/8', subject: 'كتاب خمسة وخمسون', unit: 'اللواء التجريبي', pages: [page(33)]);
      await c.commit(registers: [f]);
      expect(r.doc.pages.single, endsWith('$sep٥٥.jpg'));
      expect(await st().pageBytes(r.doc.pages.single), page(33).readAsBytesSync());
      await c.mirror.stop();
      ArchiveCtx.close();
    });
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('archive_strays')), 'التنبيه');
    expect(find.textContaining('IMG_2027'), findsOneWidget);
    await shot(t, 'strays');
    await tap(t, 'archive_strays_ok');
    final kept = [for (final e in Directory('$root$sep${ArchiveStore.strayDir}').listSync(recursive: true).whereType<File>()) e];
    expect([for (final e in kept) e.uri.pathSegments.last]..sort(), ['IMG_2027.jpg', '٥٥.jpg']);
    expect(kept.firstWhere((e) => e.path.contains('IMG')).readAsBytesSync(), a);
    expect(kept.firstWhere((e) => e.path.contains('٥٥')).readAsBytesSync(), b);
    expect([for (final e in Directory(dirPath).listSync().whereType<File>()) e.uri.pathSegments.last], ['٥٥.jpg']);
    await settle(t, ArchiveCtx.current!);
    await close(t);
  });
}
