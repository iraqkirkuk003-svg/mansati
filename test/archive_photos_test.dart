import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_mirror.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/zip_box.dart';

/// الكتب المصورة داخل zip لكل نوع وصنف بالاضبارة، والنسخة المتزامنة داخل نيكسا (بيانات اختبار فقط).
/// ملفات مجلد (مع المجلدات الفرعية) بأسماء «٨١٢/١.jpg».
Set<String> filesIn(String abs) {
  final d = Directory(abs);
  if (!d.existsSync()) return {};
  return {
    for (final e in d.listSync(recursive: true).whereType<File>())
      e.path.substring(d.path.length).replaceFirst(RegExp(r'^[\\/]+'), '').replaceAll(RegExp(r'[\\/]+'), '/'),
  };
}

void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;

  setUp(() => tmp = Directory.systemTemp.createTempSync('photos'));
  tearDown(() => ArchiveStore.debugCrash = null);

  File img(String name, List<int> bytes) => File('${tmp.path}$sep$name')..writeAsBytesSync(bytes);

  Future<(ArchiveStore, ArchiveFolder)> fresh([String name = 'root']) async {
    final s = await ArchiveStore.open(Directory('${tmp.path}$sep$name'));
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    return (s, f);
  }

  Future<ArchiveDoc> approved(ArchiveStore s, ArchiveFolder f, DocKind k, String n, List<File> pages, {String grade = 'ج'}) async {
    final d = await s.addDoc(f, k, pages, number: n, date: '2026/12/01', subject: 'موضوع $n', unit: 'جهة');
    s.setGrade(d, grade);
    s.approve(d);
    return d;
  }

  group('ZipBox', () {
    test('يكتب ويقرا بأسماء عربية، ومكتبة zip ثانية تقراه نفس الشي', () async {
      final z = File('${tmp.path}${sep}t.zip');
      final big = Uint8List.fromList(List.generate(300000, (i) => (i * 7) % 256));
      await ZipBox.update(z, add: {'٨١٢.jpg': [1, 2, 3], '٨١٣/٨١٣.jpg': big, '٨١٣/١.jpg': [9]});
      expect({for (final e in await ZipBox.list(z)) e.name}, {'٨١٢.jpg', '٨١٣/٨١٣.jpg', '٨١٣/١.jpg'});
      expect(await ZipBox.read(z, '٨١٣/٨١٣.jpg'), big);
      expect(await ZipBox.verifyAll(z), 3);
      // قارئ مستقل (مكتبة archive): نفس الأسماء والمحتوى
      final other = ZipDecoder().decodeBytes(z.readAsBytesSync());
      expect(other.findFile('٨١٢.jpg')!.readBytes(), [1, 2, 3]);
      expect(other.findFile('٨١٣/٨١٣.jpg')!.readBytes(), big);
      // إضافة وشيل وتبديل بنفس المرة
      await ZipBox.update(z, add: {'٨١٢.jpg': [4], '٩٠٠.jpg': [5, 5]}, remove: {'٨١٣/١.jpg'});
      expect({for (final e in await ZipBox.list(z)) e.name}, {'٨١٢.jpg', '٨١٣/٨١٣.jpg', '٩٠٠.jpg'});
      expect(await ZipBox.read(z, '٨١٢.jpg'), [4]);
      expect(await ZipBox.read(z, '٨١٣/٨١٣.jpg'), big, reason: 'القديم انسخ بدون ما يتغير');
      expect(ZipBox.readSync(z, '٩٠٠.jpg'), [5, 5]);
      expect(ZipBox.readBytesSync(z.readAsBytesSync(), '٨١٢.jpg'), [4]);
      expect(File('${z.path}.nexa_tmp').existsSync(), isFalse);
      // zip مسوّي بمكتبة ثانية (مضغوط) ينقرا هم
      final a = Archive()..add(ArchiveFile.bytes('ص/١.jpg', utf8.encode('نص مكرر ' * 200)));
      final z2 = File('${tmp.path}${sep}t2.zip')..writeAsBytesSync(ZipEncoder().encodeBytes(a));
      expect(utf8.decode((await ZipBox.read(z2, 'ص/١.jpg'))!), 'نص مكرر ' * 200);
      // zip فارغ
      final e = File('${tmp.path}${sep}e.zip');
      await ZipBox.createEmpty(e);
      expect(await ZipBox.list(e), isEmpty);
      expect(ZipDecoder().decodeBytes(e.readAsBytesSync()).files, isEmpty);
    });

    test('الإضافة بالنهاية: القديم ما ينكتب من جديد، والانقطاع بالنص يرجعه سليم، والنسخة تنسخ الزيادة بس', () async {
      final z = File('${tmp.path}${sep}app.zip');
      final big = Uint8List.fromList(List.generate(200000, (i) => i % 251));
      await ZipBox.update(z, add: {'١.jpg': big});
      final gen = ZipBox.generationSync(z);
      expect(gen, isNotNull);
      final before = z.readAsBytesSync();
      await ZipBox.update(z, add: {'٢.jpg': [2, 2], '٣/٣.jpg': [3]});
      final after = z.readAsBytesSync();
      expect(ZipBox.generationSync(z), gen, reason: 'إضافة = نفس الجيل');
      expect(after.sublist(0, before.length - 22 - 17), before.sublist(0, before.length - 22 - 17), reason: 'الصور القديمة بمكانها ما انكتبت');
      expect({for (final e in await ZipBox.list(z)) e.name}, {'١.jpg', '٢.jpg', '٣/٣.jpg'});
      expect(await ZipBox.read(z, '١.jpg'), big);
      expect(await ZipBox.verifyAll(z), 3);
      final other = ZipDecoder().decodeBytes(after);
      expect(other.findFile('٣/٣.jpg')!.readBytes(), [3], reason: 'برامج zip الثانية تقراه');
      // انقطاع بنص إضافة: «الطول السليم» موجود والملف بيه نص كتابة
      final good = z.lengthSync();
      File('${z.path}.nexa_len').writeAsStringSync('$good');
      z.writeAsBytesSync([...after, ...List.filled(70000, 9)]);
      expect({for (final e in await ZipBox.list(z)) e.name}, {'١.jpg', '٢.jpg', '٣/٣.jpg'}, reason: 'رجع لطوله السليم');
      expect(z.lengthSync(), good);
      expect(File('${z.path}.nexa_len').existsSync(), isFalse);
      // النسخة داخل نيكسا: نفس الجيل = تنسخ الزيادة بس، وجيل جديد (شيل صورة) = تنسخ كله
      final root = Directory('${tmp.path}${sep}mroot')..createSync();
      File('${root.path}$sep.nexa_archive${sep}archive.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      final mz = File('${root.path}${sep}k.zip');
      await ZipBox.update(mz, add: {'a.jpg': big});
      final m = ArchiveMirror(root, Directory('${tmp.path}${sep}mm'));
      await m.sync();
      await ZipBox.update(mz, add: {'b.jpg': [7]});
      await m.sync();
      expect(m.fileAt('k.zip').readAsBytesSync(), mz.readAsBytesSync());
      await ZipBox.update(mz, remove: {'a.jpg'});
      expect(ZipBox.generationSync(mz), isNot(ZipBox.generationSync(m.fileAt('k.zip'))));
      await m.sync();
      expect(m.fileAt('k.zip').readAsBytesSync(), mz.readAsBytesSync());
      expect(m.findZipEntry('k.zip', 'a.jpg')!.readAsBytesSync(), big, reason: 'الي طلعت تنحفظ 30 يوم');
      // كثرت الإضافات: البايتات الميتة تنضغط بمرة (الملف ما يكبر بلا حد)
      for (var i = 0; i < 40; i++) {
        await ZipBox.update(mz, add: {'x$i.jpg': [i]});
      }
      expect(await ZipBox.verifyAll(mz), 41);
    });

    test('ملفات xlsx/docx (النماذج والسجلات) تنقرا بقارئ الـ zip نفسه (التأكد قبل نسخها لنسخة نيكسا)', () async {
      for (final (name, bytes) in [
        ('النموذج الجاهز', defaultTemplate()),
        ('نموذج ترحيل صنف ج', File('assets/templates/register_c.xlsx').readAsBytesSync()),
        ('فهرس الأضابير', File('assets/templates/index.docx').readAsBytesSync()),
      ]) {
        final f = File('${tmp.path}$sep$name.zip')..writeAsBytesSync(bytes);
        final list = await ZipBox.list(f);
        expect(list, isNotEmpty, reason: name);
        expect(await ZipBox.verifyAll(f), list.length, reason: '$name: كل جزء ينقرا ويطابق بصمته');
      }
      final (s, fo) = await fresh();
      await approved(s, fo, DocKind.outgoing, '1', [img('r.jpg', [1])]);
      await s.save();
      final reg = (await writeRegisters(s, fo)).single;
      expect(await ZipBox.verifyAll(reg), greaterThan(0), reason: 'سجل الترحيل المكتوب');
    });

    test('التلف ينكشف، والكتابة الفاشلة ما تخرّب القديم', () async {
      final z = File('${tmp.path}${sep}t.zip');
      await ZipBox.update(z, add: {'a.jpg': List.filled(1000, 3)});
      final good = z.readAsBytesSync();
      // صورة تالفة داخل الـ zip: القراءة ترفض (ما ترجع صورة غلط)
      final bad = Uint8List.fromList(good);
      bad[100] ^= 0xFF;
      final zb = File('${tmp.path}${sep}bad.zip')..writeAsBytesSync(bad);
      await expectLater(ZipBox.read(zb, 'a.jpg'), throwsA(isA<FormatException>()));
      expect(ZipBox.readSync(zb, 'a.jpg'), isNull);
      // ملف مقطوع (انطفى الجهاز بنص نسخه)
      final cut = File('${tmp.path}${sep}cut.zip')..writeAsBytesSync(good.sublist(0, good.length - 50));
      await expectLater(ZipBox.list(cut), throwsA(isA<FormatException>()));
      // الإضافة تفشل (الملف المضاف مو موجود): القديم يبقى مثل ما هو وماكو ملف مؤقت
      await expectLater(ZipBox.update(z, add: {'b.jpg': File('${tmp.path}${sep}ماكو.jpg')}), throwsA(anything));
      expect(z.readAsBytesSync(), good);
      expect(File('${z.path}.nexa_tmp').existsSync(), isFalse);
      // بقايا ملف مؤقت من انطفاء سابق ما تأثر
      File('${z.path}.nexa_tmp').writeAsBytesSync([1, 2]);
      await ZipBox.update(z, add: {'c.jpg': [1]});
      expect({for (final e in await ZipBox.list(z)) e.name}, {'a.jpg', 'c.jpg'});
    });
  });

  group('الكتب المصورة بالاضبارة', () {
    test('داخل الاضبارة: نموذج الترحيل ومجلدين صنف ج بس؛ صنف جديد إله نموذج ينسوي مجلديه ونموذجه بكل الاضابير', () async {
      final (s, f) = await fresh();
      final g = s.addFolder(s.sectionOf(f).id, 'الإجازات', '45/3');
      await approved(s, f, DocKind.outgoing, '812', [img('a.jpg', [1])]);
      await approved(s, f, DocKind.incoming, '530', [img('b.jpg', [2]), img('c.jpg', [3])]);
      await s.save();
      for (final x in [f, g]) {
        await writeRegisters(s, x);
      }
      List<String> inside(ArchiveFolder x) =>
          [for (final e in Directory('${s.root.path}$sep${s.folderPath(x)}').listSync()) e.uri.pathSegments.where((p) => p.isNotEmpty).last]..sort();
      expect(inside(f), ['اضبارة التعاميم ٤٥-٢.xlsx', 'كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج']);
      expect(inside(g), ['اضبارة الإجازات ٤٥-٣.xlsx', 'كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج'], reason: 'حتى الفارغة');
      expect(Directory('${s.root.path}$sep${s.folderPath(g)}${sep}كتب مصورة صادرة صنف ج').existsSync(), isTrue, reason: 'مجلد مو zip');
      // نموذج صنف أ انضاف: بكل الاضابير نموذجه وزيبينه، يمّ ج
      final tpl = defaultTemplate();
      await attachGradeTemplate(s, 'أ', 'نموذج صنف أ.xlsx', tpl, defaultTemplateMap('نموذج صنف أ.xlsx'));
      for (final x in [f, g]) {
        await writeRegisters(s, x);
      }
      for (final x in [f, g]) {
        final n = inside(x);
        expect(n.where((e) => e.startsWith('كتب مصورة')).toSet(),
            {'كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج', 'كتب مصورة صادرة صنف أ', 'كتب مصورة واردة صنف أ'});
        expect(n.where((e) => e.endsWith('.xlsx')).length, 2, reason: 'نموذج لكل صنف');
        expect(n.where((e) => e.endsWith('.xlsx')).any((e) => e.contains('صنف أ')), isTrue);
      }
    });

    test('عدة كتب ويه مرفقات وبدون: كل كتاب ويه مرفقاته بمجلد برقم الأصل داخل مجلد نوعه، والبدون مرفق ملف برقمه', () async {
      final (s, f) = await fresh();
      final a = await approved(s, f, DocKind.outgoing, '812', [img('1.jpg', [1]), img('2.jpg', [2]), img('3.jpg', [3])]);
      final b = await approved(s, f, DocKind.outgoing, '813', [img('4.jpg', [4]), img('5.jpg', [5])]);
      final c = await approved(s, f, DocKind.outgoing, '814', [img('6.jpg', [6])]);
      final d = await approved(s, f, DocKind.incoming, '812', [img('7.jpg', [7]), img('8.jpg', [8])]);
      final e = await approved(s, f, DocKind.incoming, '900', [img('9.jpg', [9])]);
      await s.save();
      // مرفق انضاف بعدين لكتاب بدون مرفق: يصير مجلد برقمه
      await s.addAttachments(c, [img('10.jpg', [10])]);
      await s.save();
      final fd = '${s.root.path}$sep${s.folderPath(f)}';
      final out = filesIn('$fd${sep}كتب مصورة صادرة صنف ج');
      final inc = filesIn('$fd${sep}كتب مصورة واردة صنف ج');
      expect(out, {'٨١٢/٨١٢.jpg', '٨١٢/١.jpg', '٨١٢/٢.jpg', '٨١٣/٨١٣.jpg', '٨١٣/١.jpg', '٨١٤/٨١٤.jpg', '٨١٤/١.jpg'});
      expect(inc, {'٨١٢/٨١٢.jpg', '٨١٢/١.jpg', '٩٠٠.jpg'});
      final want = {a: [1, 2, 3], b: [4, 5], c: [6, 10], d: [7, 8], e: [9]};
      for (final x in want.entries) {
        expect([for (final p in x.key.pages) (await s.pageBytes(p))!.single], x.value, reason: 'كتاب ${x.key.number}: كل صورة بمكانها الصحيح');
      }
      // الصور ملفات عادية تنفتح من مدير الملفات بنفس الأسماء والمجلدات
      expect(File('$fd${sep}كتب مصورة صادرة صنف ج$sep٨١٣$sep١.jpg').readAsBytesSync(), [5]);
      final shown = await s.pageFile(b.pages[1]);
      expect(shown.readAsBytesSync(), [5]);
      expect(Directory(fd).listSync().whereType<File>().where((x) => x.path.endsWith('.zip')), isEmpty, reason: 'ماكو zip');
    });

    test('كتاب رقمه صغير ويه مرفقات بقدر رقمه: الأصل والمرفق ما ياخذون نفس الاسم («مرفق ٢»)', () async {
      final (s, f) = await fresh();
      final one = await approved(s, f, DocKind.outgoing, '1', [img('o1.jpg', [11]), img('a1.jpg', [12])]);
      final two = await approved(s, f, DocKind.outgoing, '2', [img('o2.jpg', [21]), img('a21.jpg', [22]), img('a22.jpg', [23])]);
      await s.save();
      final z = '${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج';
      expect(one.pages, ['$z$sep١$sep١.jpg', '$z$sep١${sep}مرفق ١.jpg']);
      expect(two.pages, ['$z$sep٢$sep٢.jpg', '$z$sep٢$sep١.jpg', '$z$sep٢${sep}مرفق ٢.jpg']);
      expect([for (final p in one.pages) (await s.pageBytes(p))!.single], [11, 12]);
      expect([for (final p in two.pages) (await s.pageBytes(p))!.single], [21, 22, 23]);
    });

    test('إصلاح خطأ v0.3.90 (صفحتين بنفس الاسم): الضايعة ترجع إذا انلگت، والباقي ينبّه وما تنسخ صورة وحدة مرتين', () async {
      final (s, f) = await fresh();
      final a = await approved(s, f, DocKind.outgoing, '1', [img('x.jpg', [1]), img('y.jpg', [2])]);
      final b = await approved(s, f, DocKind.incoming, '2', [img('p.jpg', [3]), img('q.jpg', [4]), img('r.jpg', [5])]);
      await s.save();
      // نسوي الضرر مثل النسخة السابقة: الصفحتين بنفس الاسم، والمجلد بيه آخر وحدة بس
      final za = ArchiveStore.photoSlot(a.pages[0])!.$1, zb = ArchiveStore.photoSlot(b.pages[0])!.$1;
      final ra = '${s.root.path}$sep$za', rb = '${s.root.path}$sep$zb';
      File('$ra$sep١$sep١.jpg').writeAsBytesSync([2]);
      File('$ra$sep١${sep}مرفق ١.jpg').deleteSync();
      File('$rb$sep٢$sep٢.jpg').writeAsBytesSync([5]);
      File('$rb$sep٢${sep}مرفق ٢.jpg').deleteSync();
      a.pages
        ..clear()
        ..addAll(['$za$sep١$sep١.jpg', '$za$sep١$sep١.jpg']);
      b.pages
        ..clear()
        ..addAll(['$zb$sep٢$sep٢.jpg', '$zb$sep٢$sep١.jpg', '$zb$sep٢$sep٢.jpg']);
      // الحفظ ما يلمس الصفحات المكررة (ما ينسخ الصورة الباقية مرتين)
      await s.save();
      expect(a.pages, ['$za$sep١$sep١.jpg', '$za$sep١$sep١.jpg']);
      // الإصلاح: صورة أصل «١» انلگت (بنسخة نيكسا)، وصورة أصل «٢» ما انلگت
      final hurt = await s.repairDuplicatePages((d, i) async => d.id == a.id && i == 0 ? [1] : null);
      await s.save();
      expect(hurt.map((d) => d.id), [b.id]);
      expect([for (final p in a.pages) (await s.pageBytes(p))!.single], [1, 2], reason: 'الأصل رجع بمكانه والمرفق باقي');
      expect(a.pages.toSet().length, 2);
      expect([for (final p in b.pages) (await s.pageBytes(p))!.single], [4, 5], reason: 'الضايعة انشالت؛ الباقيات سليمة');
      expect(b.pages.toSet().length, b.pages.length);
    });

    test('تغيير الصنف أو النوع ينقل الكتاب لمجلده الصحيح، والحذف للسلة، والاسترجاع يرجعه', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '77', [img('a.jpg', [1, 1]), img('b.jpg', [2, 2])]);
      await s.save();
      final fd = s.folderPath(f);
      expect(d.pages.first, '$fd${sep}كتب مصورة صادرة صنف ج$sep٧٧$sep٧٧.jpg');
      s.setGrade(d, 'ب');
      await s.save();
      expect(d.pages.first, '$fd${sep}كتب مصورة صادرة صنف ب$sep٧٧$sep٧٧.jpg');
      expect(filesIn('${s.root.path}$sep$fd${sep}كتب مصورة صادرة صنف ج'), isEmpty);
      expect(Directory('${s.root.path}$sep$fd${sep}كتب مصورة صادرة صنف ج').existsSync(), isTrue, reason: 'صنف ج يبقى (فارغ)');
      await s.updateDoc(d, kind: DocKind.incoming);
      await s.save();
      expect(d.pages.first, '$fd${sep}كتب مصورة واردة صنف ب$sep٧٧$sep٧٧.jpg');
      expect(filesIn('${s.root.path}$sep$fd${sep}كتب مصورة صادرة صنف ب'), isEmpty, reason: 'الصادر فرغ');
      s.trash(d);
      await s.save();
      expect(d.pages.every((p) => p.startsWith('${s.trashDir}$sep')), isTrue);
      expect(filesIn('${s.root.path}$sep$fd${sep}كتب مصورة واردة صنف ب'), isEmpty, reason: 'طلع للسلة');
      s.restore(d);
      await s.save();
      expect(d.pages, ['$fd${sep}كتب مصورة واردة صنف ب$sep٧٧$sep٧٧.jpg', '$fd${sep}كتب مصورة واردة صنف ب$sep٧٧$sep١.jpg']);
      expect(await s.pageBytes(d.pages[0]), [1, 1]);
      expect(await s.pageBytes(d.pages[1]), [2, 2]);
      s.unapprove(d);
      await s.save();
      expect(d.pages.every((p) => p.startsWith('${s.pendingDir}$sep')), isTrue, reason: 'رجعت للمراجعة: تطلع من مجلد الكتب');
      expect(await s.pageBytes(d.pages[1]), [2, 2]);
    });

    test('الإطفاء بنص النقل: البيانات القديمة تبقى صحيحة، والزايد ينحفظ جانباً (ما ينمسح)', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '5', [img('a.jpg', [5, 5, 5])]);
      await s.save();
      final before = d.pages.single;
      // تغيير الرقم والصورة انسخت لاسمها الجديد بالمجلد، بس البرنامج انسكر قبل حفظ البيانات
      d.number = '6';
      await s.place(d);
      expect(d.pages.single, endsWith('$sep٦.jpg'));
      // الفتح من جديد = آخر بيانات محفوظة (الرقم القديم وصورته موجودة)
      final again = await ArchiveStore.open(s.root);
      final d2 = again.docs.single;
      expect(d2.number, '5');
      expect(d2.pages.single, before);
      expect(await again.pageBytes(before), [5, 5, 5]);
      // الصورة الزايدة («٦.jpg» بالمجلد بدون كتاب) تنحفظ بمجلد orphans وتطلع من مجلد الكتب
      expect(await again.cleanOrphans(), 1);
      expect(filesIn('${s.root.path}$sep${ArchiveStore.photoSlot(before)!.$1}'), {'٥.jpg'});
      final kept = Directory('${s.root.path}$sep${again.orphansDir}').listSync(recursive: true).whereType<File>().toList();
      expect(kept.single.readAsBytesSync(), [5, 5, 5]);
      // بيانات انفتحت من النسخة السابقة (الأساسي تالف): ما ينظّف شي
      final db = File('${s.root.path}$sep.nexa_archive${sep}archive.json');
      await again.save();
      db.writeAsStringSync('{تالف');
      final rec = await ArchiveStore.open(s.root);
      expect(rec.recovered, isTrue);
      expect(await rec.cleanOrphans(), 0);
    });

    test('انطفاء بين تغيير اسم مجلد الاضبارة وحفظ البيانات: وقت الفتح يرجع المجلد للمكان المعروف', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '4', [img('a.jpg', [4, 4])]);
      await s.save();
      final from = s.folderPath(f);
      final to = '$from - جديد';
      // نفس الي يسويه تغيير الاسم: سجل الحركة ← تغيير الاسم بالقرص… والجهاز طفى قبل حفظ البيانات
      File('${s.root.path}$sep.nexa_archive${sep}rename.json').writeAsStringSync(jsonEncode({'from': from, 'to': to}));
      Directory('${s.root.path}$sep$from').renameSync('${s.root.path}$sep$to');
      final again = await ArchiveStore.open(s.root);
      expect(Directory('${s.root.path}$sep$from').existsSync(), isTrue, reason: 'رجع لمكانه');
      expect(await again.pageBytes(again.docs.single.pages.single), [4, 4]);
      expect(File('${s.root.path}$sep.nexa_archive${sep}rename.json').existsSync(), isFalse);
      // تغيير الاسم الكامل (مو منقطع): البيانات والمجلد بالجديد
      await again.renameFolder(again.folders.single, 'اسم جديد', '45/2');
      final third = await ArchiveStore.open(s.root);
      expect(third.folders.single.name, 'اسم جديد', reason: 'البيانات انحفظت ويه تغيير الاسم');
      expect(await third.pageBytes(third.docs.single.pages.single), [4, 4]);
      expect(third.docs.single.id, d.id);
    });

    test('اسم قديم بانتظار الشيل ما ياخذه كتاب ثاني (لو انطفى الجهاز قبل الحفظ، الكتاب ما يطلع بصورة غيره)', () async {
      final (s, f) = await fresh();
      final a = await approved(s, f, DocKind.outgoing, '5', [img('a.jpg', [1, 1])]);
      await s.save();
      await s.updateDoc(a, number: '6'); // صورة أ: انسخت لـ «٦» و«٥» بانتظار الشيل
      final b = await approved(s, f, DocKind.outgoing, '5', [img('b.jpg', [2, 2])]);
      ArchiveStore.debugCrash = (st) {
        if (st == 'relocated') throw ArchiveCrash();
      };
      await expectLater(s.save(), throwsA(isA<ArchiveCrash>()));
      ArchiveStore.debugCrash = null;
      expect(b.pages.single, isNot(endsWith('$sep٥.jpg')), reason: 'ب ما اخذ «٥»');
      final again = await ArchiveStore.open(s.root);
      final a2 = again.docs.firstWhere((d) => d.id == a.id);
      expect(await again.pageBytes(a2.pages.single), [1, 1], reason: 'أ بصورته هو');
      await again.save();
      expect(await again.pageBytes(a2.pages.single), [1, 1]);
    });

    test('فشل الكتابة بمجلد الكتب: الكتاب يبقى بمكانه القديم سليم', () async {
      final (s, f) = await fresh();
      final d = await s.addDoc(f, DocKind.outgoing, [img('a.jpg', [8])], number: '9', date: '2026/12/01', subject: 'م', unit: 'و');
      final pend = d.pages.single;
      // مكان صورة الكتاب محجوز بمجلد (مثل قرص ممتلي/مقفول): الكتابة تفشل
      final blocker = Directory('${s.root.path}$sep${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج$sep٩.jpg')..createSync(recursive: true);
      s.approve(d);
      await s.save(); // الحفظ ما يفشل: البيانات تنحفظ والصورة تبقى بمكانها، والسبب يبين
      expect(s.placeIssue, isNotNull);
      expect(d.pages.single, pend);
      expect(await s.pageBytes(pend), [8]);
      final again = await ArchiveStore.open(s.root);
      expect(again.docs.single.status, DocStatus.approved, reason: 'البيانات انحفظت');
      expect(await again.pageBytes(again.docs.single.pages.single), [8]);
      // المانع انشال: الحفظ الجاي ينقلها وحده، والتنبيه يروح
      if (blocker.existsSync()) blocker.deleteSync();
      await again.save();
      expect(again.placeIssue, isNull);
      expect(again.docs.single.pages.single, endsWith('كتب مصورة صادرة صنف ج$sep٩.jpg'));
      expect(await again.pageBytes(again.docs.single.pages.single), [8]);
    });
  });

  group('تحويل zip الإصدارات القديمة لمجلدات', () {
    test('أرشيف من v0.3.96 (كتب داخل zip): أول فتح ينقلها لمجلدات بنفس الأسماء، والـ zip ينشال، وبدون ضياع ولا تكرار', () async {
      final (s, f) = await fresh();
      final a = await approved(s, f, DocKind.outgoing, '812', [img('a.jpg', [1]), img('b.jpg', [2])]);
      final b = await approved(s, f, DocKind.outgoing, '813', [img('c.jpg', [3])]);
      final c = await approved(s, f, DocKind.incoming, '530', [img('d.jpg', [4])]);
      await s.save();
      // نرجّع الأرشيف لشكل الإصدار القديم: الصور داخل zip والمراجع «zip::الاسم»، ومجلد فارغ ما يبقى
      final fd = s.folderPath(f);
      final abs = '${s.root.path}$sep$fd';
      for (final d in [a, b, c]) {
        final old = <String>[];
        for (final p in d.pages) {
          final (dir, e) = ArchiveStore.photoSlot(p)!;
          final zip = '$dir.zip';
          await ZipBox.update(File('${s.root.path}$sep$zip'), add: {e: File('${s.root.path}$sep$p').readAsBytesSync()});
          old.add('$zip${ArchiveStore.zipMark}$e');
        }
        d.pages
          ..clear()
          ..addAll(old);
      }
      for (final n in ['كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج']) {
        Directory('$abs$sep$n').deleteSync(recursive: true);
      }
      // zip فارغ (الإصدار القديم يسويه من أول يوم) لصنف ما بيه كتب
      await ZipBox.createEmpty(File('$abs${sep}كتب مصورة صادرة صنف أ.zip'));
      s.extra['layoutV'] = 5;
      final db = File('${s.root.path}$sep.nexa_archive${sep}archive.json');
      final j = jsonDecode(db.readAsStringSync()) as Map<String, dynamic>
        ..remove('check') // الإصدار القديم ويه تعديلنا: بدون بصمة البيانات
        ..remove('sums');
      for (final x in (j['docs'] as List).cast<Map<String, dynamic>>()) {
        x['pages'] = [for (final d in [a, b, c]) if (d.id == x['id']) ...d.pages];
      }
      (j['extra'] as Map)['layoutV'] = 5;
      db.writeAsStringSync(jsonEncode(j));
      // الفتح بالإصدار الجديد
      final again = await ArchiveStore.open(s.root);
      expect(again.docs.every((d) => d.pages.every(ArchiveStore.isZipRef)), isTrue, reason: 'البيانات القديمة انقرت');
      await again.relayoutAll();
      for (final d in again.docs) {
        expect(d.pages.any(ArchiveStore.isZipRef), isFalse, reason: 'كل الصفحات صارت بمجلدات');
      }
      final a2 = again.docs.firstWhere((d) => d.id == a.id), c2 = again.docs.firstWhere((d) => d.id == c.id);
      expect([for (final p in a2.pages) (await again.pageBytes(p))!.single], [1, 2]);
      expect((await again.pageBytes(c2.pages.single))!.single, 4);
      expect(filesIn('$abs${sep}كتب مصورة صادرة صنف ج'), {'٨١٢/٨١٢.jpg', '٨١٢/١.jpg', '٨١٣.jpg'});
      expect(filesIn('$abs${sep}كتب مصورة واردة صنف ج'), {'٥٣٠.jpg'});
      expect(Directory(abs).listSync().whereType<File>().where((x) => x.path.endsWith('.zip')), isEmpty, reason: 'zip القديم كله انشال');
      // فتح ثاني: ما يتغير شي ولا يتكرر
      final third = await ArchiveStore.open(s.root);
      await third.relayoutAll();
      expect(third.docs.firstWhere((d) => d.id == a.id).pages, a2.pages);
      expect(await third.cleanOrphans(), 0, reason: 'ماكو صورة بدون كتاب');
    });
  });

  group('النسخة المتزامنة داخل نيكسا', () {
    test('صورة تلفت بمكانها (بايت تغيّر، نفس الحجم): تنعرف بالبصمة، النسخة ما ينكتب فوقها التالف، وترجع سليمة', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '61', [img('a.jpg', [1, 2, 3, 4]), img('b.jpg', [5, 6])]);
      await s.save();
      final m = ArchiveMirror(s.root, Directory('${tmp.path}${sep}mirror_sum'), guard: s.exclusive, verify: s.pageOk);
      await m.sync();
      final file = File('${s.root.path}$sep${d.pages.first}');
      file.writeAsBytesSync([1, 2, 9, 4]); // نفس الحجم، بايت تغيّر
      expect(s.pageOk(d.pages.first, file.readAsBytesSync()), isFalse);
      await m.sync(); // التالف ما ينسخ فوق السليم
      expect(m.fileAt(d.pages.first).readAsBytesSync(), [1, 2, 3, 4]);
      // بدون نسخة: التالفة أحسن من ولا شي
      expect(await s.pageBytes(d.pages.first), [1, 2, 9, 4]);
      s.recover = (ref) => m.pageFromCopy(ref, mark: ArchiveStore.zipMark);
      expect(await s.pageBytes(d.pages.first), [1, 2, 3, 4]);
      final shown = await s.pageFile(d.pages.first);
      expect(shown.readAsBytesSync(), [1, 2, 3, 4], reason: 'رجعت لمكانها قبل العرض');
      // البصمة تنحفظ ويه البيانات وتبقى بعد الفتح، وتمشي ويه تغيير اسم الاضبارة
      await s.save();
      final again = await ArchiveStore.open(s.root);
      expect(again.pageOk(d.pages.first, [1, 2, 3, 4]), isTrue);
      await again.renameFolder(again.folders.single, 'اسم جديد للاضبارة', again.folders.single.number);
      await again.save();
      final p2 = again.docs.single.pages.first;
      expect(p2, contains('اسم جديد للاضبارة'));
      expect(again.pageOk(p2, File('${s.root.path}$sep$p2').readAsBytesSync()), isTrue);
    });

    test('تبديل أسماء صور نفس الكتاب (تزحيف): ولا صورة تنكتب فوق صورة بأي لحظة', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '70', [img('a.jpg', [1]), img('b.jpg', [2]), img('c.jpg', [3])]);
      await s.save();
      // الأصل ينشال من أول: المرفقات تتزحف (١ يصير أصل، ٢ يصير ١)
      final keep = [d.pages[1], d.pages[2]];
      d.pages
        ..clear()
        ..addAll(keep);
      await s.save();
      expect([for (final p in d.pages) (await s.pageBytes(p))!.single], [2, 3]);
      expect(d.pages.toSet().length, 2);
      expect(d.pages.every((p) => ArchiveStore.photoSlot(p) != null), isTrue, reason: 'وصلت لمكانها بنفس الحفظ');
      expect(filesIn('${s.root.path}$sep${ArchiveStore.photoSlot(d.pages.first)!.$1}').length, 2);
    });

    test('تتزامن، ترجّع المحذوف من مجلد الجهاز، وتبني نفسها إذا انمسحت', () async {
      final (s, f) = await fresh();
      await approved(s, f, DocKind.outgoing, '1', [img('a.jpg', [1])]);
      await s.save();
      await writeRegisters(s, f);
      final m = ArchiveMirror(s.root, Directory('${tmp.path}${sep}mirror'));
      final r1 = await m.sync(now: DateTime(2026, 12, 27));
      expect(r1.copied, greaterThan(2));
      expect(m.hasData, isTrue);
      expect((await m.sync()).copied, 0, reason: 'ماكو تغيير');
      // ملف انمسح من مدير الملفات (صورة الكتاب + النموذج)
      final zip = File('${s.root.path}$sep${s.docs.single.pages.single}');
      final reg = File('${s.root.path}$sep${registerPath(s, f)}');
      final zipBytes = zip.readAsBytesSync();
      zip.deleteSync();
      reg.deleteSync();
      final back = await m.repair();
      expect(back.length, 2);
      expect(zip.readAsBytesSync(), zipBytes);
      expect(reg.existsSync(), isTrue);
      // ملف سليم تغيّر (مو تالف) ما ينكتب فوقه
      reg.writeAsBytesSync([...reg.readAsBytesSync(), 0]);
      expect(await m.repair(), isEmpty);
      await writeRegisters(s, f);
      await m.sync();
      // النسخة نفسها انمسحت: التزامن الجاي يبنيها كاملة
      m.files.deleteSync(recursive: true);
      expect((await m.sync()).copied, greaterThan(2));
      expect(m.fileAt(s.docs.single.pages.single).readAsBytesSync(), zipBytes);
      // الي انمسح بالبرنامج نفسه يطلع من النسخة (ما يرجع بالغلط)، ويبقى بالمحذوف 30 يوم
      reg.deleteSync();
      await m.sync(now: DateTime(2026, 12, 27));
      expect(await m.repair(), isEmpty);
      expect(m.findAny(registerPath(s, f)), isNotNull);
      await m.sync(now: DateTime(2027, 2, 1));
      expect(m.findAny(registerPath(s, f)), isNull, reason: 'بعد 30 يوم ينمسح');
    });

    test('مجلد الأرشيف انحذف كامل: يرجع كله من النسخة، وبدون بيانات أرشيف التزامن ما يمسح النسخة', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.incoming, '3', [img('a.jpg', [3, 3])]);
      await s.save();
      final m = ArchiveMirror(s.root, Directory('${tmp.path}${sep}mirror'));
      await m.sync();
      s.root.deleteSync(recursive: true);
      expect((await m.sync()).removed, 0, reason: 'المجلد راح: النسخة ما تنمس');
      expect(m.hasData, isTrue);
      final n = await m.restoreAll(s.root);
      expect(n, greaterThan(1));
      final back = await ArchiveStore.open(s.root);
      expect(await back.pageBytes(back.docs.single.pages.single), [3, 3]);
      expect(back.docs.single.id, d.id);
    });

    test('نسخة يومية لآخر 30 يوم بس', () async {
      final (s, _) = await fresh();
      await s.save();
      final m = ArchiveMirror(s.root, Directory('${tmp.path}${sep}mirror'));
      await m.sync(now: DateTime(2026, 11, 1));
      await m.sync(now: DateTime(2026, 11, 20));
      s.addSection(s.years.single.id, 'قسم جديد');
      await s.save();
      await m.sync(now: DateTime(2026, 12, 5));
      final v = m.listVersions();
      expect(v.map((e) => e.$1), [DateTime(2026, 12, 5), DateTime(2026, 11, 20)], reason: 'الأقدم من 30 يوم انمسح');
      final j = jsonDecode(v.first.$2.readAsStringSync()) as Map;
      expect((j['sections'] as List).length, 2);
    });
  });
}
