@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/zip_box.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// فحص غير تقليدي: عمليات بنفس اللحظة، تخريب ملفات عشوائي، أسماء غريبة، ساعة ترجع لورا،
/// ومقارنة الـ zip ويه مكتبة ثانية. كل البيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sep = Platform.pathSeparator;
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chaos');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
  });

  var picN = 0;
  File pic(List<int> b) => File('${tmp.path}${sep}pic_${picN++}.jpg')..writeAsBytesSync(b);

  /// كل صورة بالأرشيف موجودة ومحتواها هو المتوقع، وكل zip بيه صور كتبه بالضبط (ماكو زايد ولا ناقص).
  Future<void> invariants(ArchiveStore s, Map<String, List<List<int>>> want, String at, {bool zips = true}) async {
    final inZips = <String, Set<String>>{};
    final seen = <String>{};
    for (final d in s.docs) {
      final w = want[d.id];
      if (w != null) expect(d.pages.length, w.length, reason: '$at: عدد صفحات ${d.number}');
      for (var i = 0; i < d.pages.length; i++) {
        final p = d.pages[i];
        expect(seen.add(p), isTrue, reason: '$at: مكان مكرر $p');
        final b = await s.pageBytes(p);
        expect(b, isNotNull, reason: '$at: صورة ناقصة $p');
        if (w != null) expect(b, w[i], reason: '$at: صورة غلط $p');
        if (ArchiveStore.isZipRef(p)) {
          final (z, e) = ArchiveStore.splitZipRef(p);
          inZips.putIfAbsent(z, () => {}).add(e);
        }
      }
    }
    if (!zips) return;
    for (final f in s.folders) {
      final fd = Directory('${s.root.path}$sep${s.folderPath(f)}');
      if (!fd.existsSync()) continue;
      for (final e in fd.listSync().whereType<File>()) {
        final name = e.uri.pathSegments.last;
        if (!ArchiveStore.photosZipPattern.hasMatch(name)) continue;
        expect({for (final x in await ZipBox.list(e)) x.name}, inZips['${s.folderPath(f)}$sep$name'] ?? <String>{}, reason: '$at: محتوى $name');
      }
    }
  }

  test('عمليات بنفس اللحظة (إضافة، اعتماد، رقم، مرفق، نقل، حفظ، قراءة): ولا وحدة تمسح شغل الثانية', () async {
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}root'));
    final sec = s.addSection(s.addYear(2026).id, 'الإدارة');
    final f1 = s.addFolder(sec.id, 'التعاميم', '45/2'), f2 = s.addFolder(sec.id, 'الإجازات', '45/3');
    final want = <String, List<List<int>>>{};
    final rnd = Random(7);
    // ٣٠ كتاب ينضافون كلهم بنفس الوقت
    final docs = await Future.wait([
      for (var i = 0; i < 30; i++)
        () async {
          final b = [i, 1, 1], c = [i, 2, 2];
          final d = await s.addDoc(i.isEven ? f1 : f2, i % 3 == 0 ? DocKind.incoming : DocKind.outgoing, [pic(b), if (i % 4 == 0) pic(c)],
              number: '${100 + i}', date: '2026/12/01', subject: 'موضوع $i', unit: 'جهة');
          want[d.id] = [b, if (i % 4 == 0) c];
          return d;
        }(),
    ]);
    for (final d in docs) {
      s.approve(d);
    }
    // جولات: كل جولة عمليات متداخلة ويه حفظ وقراءات
    for (var round = 0; round < 6; round++) {
      await Future.wait([
        s.save(),
        for (final d in docs.where((_) => rnd.nextInt(4) == 0)) s.updateDoc(d, number: '${200 + rnd.nextInt(500)}'),
        for (final d in docs.where((_) => rnd.nextInt(6) == 0))
          () async {
            final x = [round, 9, docs.indexOf(d)];
            await s.addAttachments(d, [pic(x)]);
            want[d.id]!.add(x);
          }(),
        for (final d in docs.where((_) => rnd.nextInt(6) == 0)) s.updateDoc(d, folder: s.folderOf(d) == f1 ? f2 : f1),
        s.save(),
        for (final d in docs.take(10)) s.pageBytes(d.pages.first),
        if (round == 3) s.renameFolder(f1, 'التعاميم الجديدة', '45/2'),
        s.save(),
      ]);
    }
    await s.save();
    await invariants(s, want, 'بعد التداخل');
    final again = await ArchiveStore.open(s.root);
    await invariants(again, want, 'بعد إعادة الفتح');
  });

  test('القفل: الشغل الي يبدي بالخلفية من داخل عملية مقفولة ينتظر دوره (ما يعبر القفل)', () async {
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}lock'));
    final order = <String>[];
    var bgStarted = false;
    s.onSaved = () {
      bgStarted = true;
      unawaited(s.exclusive(() async => order.add('خلفية')));
    };
    await s.exclusive(() async {
      await s.save(); // ينادي onSaved من داخل القفل
      expect(bgStarted, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      order.add('العملية');
    });
    await s.exclusive(() async {});
    expect(order, ['العملية', 'خلفية'], reason: 'الخلفية بعد ما تخلص العملية المقفولة');
  });

  test('تخريب عشوائي لملفات الأرشيف (٢٥ جولة): يفتح بدون انهيار، والصور ترجع سليمة من نسخة نيكسا', () async {
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}mirror');
    final root = '${tmp.path}${sep}الأرشفة والترحيل';
    var c = await ArchiveCtx.open(root);
    final s = c.store;
    final sec = s.addSection(s.addYear(2026).id, 'الإدارة');
    final fs = [for (var i = 0; i < 3; i++) s.addFolder(sec.id, 'اضبارة $i', '45/${i + 1}')];
    final want = <String, List<List<int>>>{};
    for (var i = 0; i < 18; i++) {
      final b = List<int>.generate(300 + i, (k) => (k * 7 + i) % 256), a = [i, 0xAA];
      final d = await s.addDoc(fs[i % 3], i.isEven ? DocKind.outgoing : DocKind.incoming, [pic(b), if (i % 3 == 0) pic(a)],
          number: '${500 + i}', date: '2026/12/01', subject: 'موضوع $i', unit: 'جهة');
      s.approve(d);
      want[d.id] = [b, if (i % 3 == 0) a];
    }
    await c.commit(registers: fs);
    await c.mirror.now();
    await c.mirror.stop();
    final rnd = Random(99);
    for (var round = 0; round < 25; round++) {
      final files = [
        for (final e in Directory(root).listSync(recursive: true).whereType<File>())
          if (!e.path.contains('${sep}orphans$sep') && !e.path.contains('${sep}damaged$sep') && !e.path.endsWith('.bak')) e,
      ];
      final victim = files[rnd.nextInt(files.length)];
      final b = victim.readAsBytesSync();
      switch (rnd.nextInt(4)) {
        case 0:
          victim.deleteSync(); // انمسح من مدير الملفات
        case 1:
          if (b.length > 40) victim.writeAsBytesSync(b.sublist(0, b.length ~/ 2)); // انقص (كارت خربان)
        case 2:
          if (b.isNotEmpty) {
            final x = Uint8List.fromList(b);
            x[rnd.nextInt(x.length)] ^= 0x5A; // بايت تغيّر بمكانه (نفس الحجم)
            victim.writeAsBytesSync(x);
          }
        default:
          victim.writeAsBytesSync(List.filled(b.length, 0)); // صار أصفار
      }
      ArchiveCtx.close();
      c = await ArchiveCtx.open(root); // ما ينهار
      await invariants(c.store, want, 'جولة $round (${victim.uri.pathSegments.last})', zips: false);
      // الصور الي انصلحت ترجع لمكانها بالجهاز: نخلّي الإصلاح يكمل ونرجع نفحص بدون نسخة نيكسا
      await c.store.save();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.store.exclusive(() async {});
      final plain = await ArchiveStore.open(Directory(root));
      await plain.cleanOrphans(); // نفس الي يصير بالفتح الجاي (صورة اسمها تخرّب بالفهرس)
      await invariants(plain, want, 'جولة $round بالجهاز نفسه');
      await c.mirror.now();
      await c.mirror.stop();
    }
  });

  test('أسماء غريبة (نقطة بالآخر، / و\\، أسماء محجوزة بالويندوز، طويلة جداً، رموز ومسافات): كلشي يشتغل وماكو تداخل', () async {
    expect(safeName('التعاميم.'), 'التعاميم');
    expect(safeName('con'), 'con_');
    expect(safeName('NUL.txt'), 'NUL_.txt');
    expect(safeName('a/b\\c:d*e?"<>|'), 'a-b-cde');
    expect(safeName('  ...  '), 'بدون اسم');
    expect(safeName('م' * 300).runes.length, 100);
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}names'));
    final y = s.addYear(2026);
    final weird = ['الإدارة.', 'con', 'أ/ب\\ج', 'قسم ${'طويل ' * 40}', 'رموز :*?"<>| 🙂', '   مسافات   '];
    final want = <String, List<List<int>>>{};
    var n = 0;
    for (final w in weird) {
      final sec = s.addSection(y.id, w);
      for (final fn in ['اضبارة.', 'NUL', 'تعاميم ${'ـ' * 120}', '١/٢ - ٣']) {
        n++;
        final f = s.addFolder(sec.id, fn, '$n/1');
        final b = [n, 3];
        final d = await s.addDoc(f, DocKind.outgoing, [pic(b), pic([n, 4])], number: '$n.', date: '2026/12/01', subject: 'م', unit: 'و');
        s.approve(d);
        want[d.id] = [b, [n, 4]];
      }
    }
    // اسم يختلف بس بالنقطة بالآخر = نفس المجلد بالويندوز: يرفض بدل ما يختلطون
    expect(() => s.addSection(y.id, 'الإدارة'), throwsStateError);
    final sec0 = s.sections.first;
    expect(() => s.addFolder(sec0.id, 'اضبارة', '1/1'), throwsStateError, reason: 'نفس الرقم');
    await s.save();
    for (final f in s.folders) {
      await writeRegisters(s, f);
    }
    final dirs = {for (final f in s.folders) s.folderPath(f).toLowerCase()};
    expect(dirs.length, s.folders.length, reason: 'كل اضبارة مجلدها الخاص');
    for (final f in s.folders) {
      final segs = s.folderPath(f).split(sep);
      for (final g in segs) {
        expect(g.endsWith('.') || g.endsWith(' '), isFalse, reason: 'ماكو نقطة/مسافة بآخر اسم مجلد: $g');
        expect(g.runes.length <= 100, isTrue);
      }
    }
    await invariants(s, want, 'أسماء غريبة');
    final again = await ArchiveStore.open(s.root);
    await invariants(again, want, 'أسماء غريبة بعد الفتح');
  });

  test('ساعة الجهاز رجعت لورا (أو أرشيف من جهاز ساعته متقدمة): الكتاب الجديد يبقى آخر التسلسل', () async {
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}clock'));
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    final a = await s.addDoc(f, DocKind.outgoing, [pic([1])], number: '1', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(a);
    a.approvedAt = DateTime.now().add(const Duration(days: 3)); // انعتمد بجهاز ساعته قدّام
    await s.save();
    final s2 = await ArchiveStore.open(s.root);
    final f2 = s2.folders.single;
    final b = await s2.addDoc(f2, DocKind.outgoing, [pic([2])], number: '2', date: '2026/12/02', subject: 'م', unit: 'و');
    s2.approve(b);
    expect(s2.approvedOf(f2).map((d) => d.number), ['1', '2']);
    expect(s2.seqOf(b), 2);
    // الاسترجاع من السلة هم بآخر التسلسل
    final a2 = s2.docs.firstWhere((d) => d.number == '1');
    s2.trash(a2);
    s2.restore(a2);
    expect(s2.approvedOf(f2).map((d) => d.number), ['2', '1']);
  });

  test('الـ zip مقارنة ويه مكتبة ثانية: ٢٠٠ تعديل عشوائي (إضافة/شيل/تبديل، أسماء عربية ومجلدات، صفر بايت، ملفات كبيرة)', () async {
    final rnd = Random(3);
    final z = File('${tmp.path}${sep}diff.zip');
    final model = <String, List<int>>{};
    String name() => [
          ['٨١٢', 'كتاب', 'a b', 'مرفق ٢', 'x.y'][rnd.nextInt(5)],
          if (rnd.nextBool()) ['١', 'الأصل', 'ص'][rnd.nextInt(3)],
        ].join('/') + ['.jpg', '.png', ''][rnd.nextInt(3)];
    for (var step = 0; step < 200; step++) {
      final add = <String, Object>{};
      final remove = <String>{};
      for (var k = rnd.nextInt(3); k >= 0; k--) {
        final size = [0, 1, 10, 5000, 70000][rnd.nextInt(5)];
        add[name()] = List<int>.generate(size, (i) => (i * 13 + step) % 256);
      }
      if (model.isNotEmpty && rnd.nextInt(3) == 0) remove.add(model.keys.elementAt(rnd.nextInt(model.length)));
      add.removeWhere((k, _) => remove.contains(k));
      await ZipBox.update(z, add: add, remove: remove);
      for (final r in remove) {
        model.remove(r);
      }
      model.addAll({for (final e in add.entries) e.key: e.value as List<int>});
      final other = ZipDecoder().decodeBytes(z.readAsBytesSync());
      final names = {for (final f in other.files) if (f.isFile) f.name};
      expect(names, model.keys.toSet(), reason: 'خطوة $step: الأسماء');
      for (final e in model.entries) {
        expect(other.findFile(e.key)!.readBytes() ?? <int>[], e.value, reason: 'خطوة $step: ${e.key} (المكتبة الثانية)');
        expect(await ZipBox.read(z, e.key), e.value, reason: 'خطوة $step: ${e.key}');
      }
    }
  });
}
