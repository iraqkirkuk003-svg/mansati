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
void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;

  setUp(() => tmp = Directory.systemTemp.createTempSync('photos'));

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
      final cut = File('${tmp.path}${sep}cut.zip')..writeAsBytesSync(good.sublist(0, good.length - 10));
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
    test('داخل الاضبارة: نموذج الترحيل وزيبين صنف ج بس؛ صنف جديد إله نموذج ينسوي زيبينه ونموذجه بكل الاضابير', () async {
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
      expect(inside(f), ['اضبارة التعاميم 45-2.xlsx', 'كتب مصورة صادرة صنف ج.zip', 'كتب مصورة واردة صنف ج.zip']);
      expect(inside(g), ['اضبارة الإجازات 45-3.xlsx', 'كتب مصورة صادرة صنف ج.zip', 'كتب مصورة واردة صنف ج.zip'], reason: 'حتى الفارغة');
      // نموذج صنف أ انضاف: بكل الاضابير نموذجه وزيبينه، يمّ ج
      final tpl = defaultTemplate();
      await attachGradeTemplate(s, 'أ', 'نموذج صنف أ.xlsx', tpl, defaultTemplateMap('نموذج صنف أ.xlsx'));
      for (final x in [f, g]) {
        await writeRegisters(s, x);
      }
      for (final x in [f, g]) {
        final n = inside(x);
        expect(n.where((e) => e.startsWith('كتب مصورة')).toSet(),
            {'كتب مصورة صادرة صنف ج.zip', 'كتب مصورة واردة صنف ج.zip', 'كتب مصورة صادرة صنف أ.zip', 'كتب مصورة واردة صنف أ.zip'});
        expect(n.where((e) => e.endsWith('.xlsx')).length, 2, reason: 'نموذج لكل صنف');
        expect(n.where((e) => e.endsWith('.xlsx')).any((e) => e.contains('صنف أ')), isTrue);
      }
    });

    test('تغيير الصنف أو النوع ينقل الكتاب لـ zip الصحيح، والحذف للسلة، والاسترجاع يرجعه', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '77', [img('a.jpg', [1, 1]), img('b.jpg', [2, 2])]);
      await s.save();
      final fd = s.folderPath(f);
      expect(d.pages.first, '$fd${sep}كتب مصورة صادرة صنف ج.zip::٧٧/٧٧.jpg');
      s.setGrade(d, 'ب');
      await s.save();
      expect(d.pages.first, '$fd${sep}كتب مصورة صادرة صنف ب.zip::٧٧/٧٧.jpg');
      expect(await ZipBox.list(File('${s.root.path}$sep$fd${sep}كتب مصورة صادرة صنف ج.zip')), isEmpty);
      await s.updateDoc(d, kind: DocKind.incoming);
      await s.save();
      expect(d.pages.first, '$fd${sep}كتب مصورة واردة صنف ب.zip::٧٧/٧٧.jpg');
      expect(File('${s.root.path}$sep$fd${sep}كتب مصورة صادرة صنف ب.zip').existsSync(), isFalse,
          reason: 'zip صنف ب الصادر فرغ وماكو نموذج لصنف ب: ينشال');
      s.trash(d);
      await s.save();
      expect(d.pages.every((p) => p.startsWith('${s.trashDir}$sep')), isTrue);
      s.restore(d);
      await s.save();
      expect(d.pages, ['$fd${sep}كتب مصورة واردة صنف ب.zip::٧٧/٧٧.jpg', '$fd${sep}كتب مصورة واردة صنف ب.zip::٧٧/١.jpg']);
      expect(await s.pageBytes(d.pages[0]), [1, 1]);
      expect(await s.pageBytes(d.pages[1]), [2, 2]);
      s.unapprove(d);
      await s.save();
      expect(d.pages.every((p) => p.startsWith('${s.pendingDir}$sep')), isTrue, reason: 'رجعت للمراجعة: تطلع من الـ zip');
      expect(await s.pageBytes(d.pages[1]), [2, 2]);
    });

    test('الإطفاء بنص النقل: البيانات القديمة تبقى صحيحة، والزايد ينحفظ جانباً (ما ينمسح)', () async {
      final (s, f) = await fresh();
      final d = await approved(s, f, DocKind.outgoing, '5', [img('a.jpg', [5, 5, 5])]);
      await s.save();
      final before = d.pages.single;
      // تغيير الرقم والصورة انسخت لاسمها الجديد داخل الـ zip، بس البرنامج انسكر قبل حفظ البيانات
      d.number = '6';
      await s.place(d);
      expect(d.pages.single, endsWith('::٦.jpg'));
      // الفتح من جديد = آخر بيانات محفوظة (الرقم القديم وصورته موجودة)
      final again = await ArchiveStore.open(s.root);
      final d2 = again.docs.single;
      expect(d2.number, '5');
      expect(d2.pages.single, before);
      expect(await again.pageBytes(before), [5, 5, 5]);
      // الصورة الزايدة («٦.jpg» بالـ zip بدون كتاب) تنحفظ بمجلد orphans وتطلع من الـ zip
      expect(await again.cleanOrphans(), 1);
      final z = File('${s.root.path}$sep${ArchiveStore.splitZipRef(before).$1}');
      expect({for (final e in await ZipBox.list(z)) e.name}, {'٥.jpg'});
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

    test('فشل الكتابة بالـ zip: الكتاب يبقى بمكانه القديم سليم', () async {
      final (s, f) = await fresh();
      final d = await s.addDoc(f, DocKind.outgoing, [img('a.jpg', [8])], number: '9', date: '2026/12/01', subject: 'م', unit: 'و');
      final pend = d.pages.single;
      // مكان الـ zip محجوز بمجلد (مثل قرص ممتلي/مقفول): الكتابة تفشل
      Directory('${s.root.path}$sep${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج.zip').createSync(recursive: true);
      s.approve(d);
      await expectLater(s.save(), throwsA(anything));
      expect(d.pages.single, pend);
      expect(await s.pageBytes(pend), [8]);
      final again = await ArchiveStore.open(s.root);
      expect(again.docs.single.status, DocStatus.approved, reason: 'البيانات انحفظت');
      expect(await again.pageBytes(again.docs.single.pages.single), [8]);
    });
  });

  group('النسخة المتزامنة داخل نيكسا', () {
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
      // ملف انمسح من مدير الملفات (zip الكتب + النموذج + بيانات الأرشيف)
      final zip = File('${s.root.path}$sep${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج.zip');
      final reg = File('${s.root.path}$sep${registerPath(s, f)}');
      final zipBytes = zip.readAsBytesSync();
      zip.deleteSync();
      reg.deleteSync();
      final back = await m.repair();
      expect(back.length, 2);
      expect(zip.readAsBytesSync(), zipBytes);
      expect(reg.existsSync(), isTrue);
      // النسخة نفسها انمسحت: التزامن الجاي يبنيها كاملة
      m.files.deleteSync(recursive: true);
      expect((await m.sync()).copied, greaterThan(2));
      expect(m.fileAt('${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج.zip').readAsBytesSync(), zipBytes);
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
