import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_move.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('نقل الأرشيف لمجلد عمل بالجهاز: كل الملفات تنتقل ويا الاضابير والوثائق، والقديم ينمسح', () async {
    final base = Directory.systemTemp.createTempSync('mv');
    final from = Directory('${base.path}/داخل البرنامج/أرشيف نيكسا');
    final s = await ArchiveStore.open(from);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'اضبارة الاختبار', '١/٢/١');
    final p = File('${base.path}/p.jpg')..writeAsBytesSync(List.filled(5000, 7));
    final d = await s.addDoc(f, DocKind.outgoing, [p], number: '٩', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await s.save();
    final to = Directory('${base.path}/Documents/${safeFolderName('شغلي: الأرشيف*')}');
    expect(to.path, endsWith('شغلي الأرشيف'));
    final n = await moveArchiveTree(from, to);
    expect(n, greaterThan(1));
    expect(from.existsSync(), isFalse);
    final s2 = await ArchiveStore.open(to);
    expect(s2.folders.single.name, 'اضبارة الاختبار');
    final d2 = s2.docs.single;
    expect((await s2.pageBytes(d2.pages.first))!.length, 5000);
    // المجلد الجديد لازم فارغ
    final other = Directory('${base.path}/x')..createSync();
    File('${other.path}/a.txt').writeAsStringSync('a');
    expect(() => moveArchiveTree(to, other), throwsStateError);
    expect(() => moveArchiveTree(to, Directory('${to.path}/داخل')), throwsStateError);
    expect(await s2.pageExists(d2.pages.first), isTrue, reason: 'ما تضرّر شي');
  });

  test('بعد إعادة التنصيب: يلكى الأرشيف القديم بالمستندات (الأحدث أول) بدون ما يمسح شي', () async {
    final docs = Directory.systemTemp.createTempSync('docs');
    final a = await ArchiveStore.open(Directory('${docs.path}/الأرشفة والترحيل'));
    a.addYear(2026);
    await a.save();
    File('${docs.path}/الأرشفة والترحيل/.nexa_archive/archive.json').setLastModifiedSync(DateTime(2026, 12, 1));
    final b = await ArchiveStore.open(Directory('${docs.path}/أرشيف ثاني'));
    await b.save();
    Directory('${docs.path}/مجلد عادي').createSync();
    String n(String p) => p.replaceAll('\\', '/');
    expect([for (final x in await findExistingArchives([docs, Directory('${docs.path}/ماكو')])) n(x)], [
      n(Directory('${docs.path}/أرشيف ثاني').absolute.path),
      n(Directory('${docs.path}/الأرشفة والترحيل').absolute.path),
    ]);
    expect(Directory('${docs.path}/الأرشفة والترحيل').existsSync(), isTrue);
    expect(await findExistingArchives([Directory('${docs.path}/الأرشفة والترحيل')]), [Directory('${docs.path}/الأرشفة والترحيل').absolute.path],
        reason: 'المجلد نفسه أرشيف');
  });

  Future<(Directory, Map<String, (int, DateTime)>)> project(Directory base, [String name = 'مشروع']) async {
    final root = Directory('${base.path}${Platform.pathSeparator}$name');
    final s = await ArchiveStore.open(root);
    final sec = s.addSection(s.addYear(2026).id, 'الادارة').id;
    final f = s.addFolder(sec, 'اضبارة', '١/٢/١');
    s.addFolder(sec, 'فارغة', '١/٢/٢');
    await s.ensureFolders();
    for (var i = 0; i < 6; i++) {
      final p = File('${base.path}/p$i.jpg')..writeAsBytesSync(List.generate(3 << 19, (x) => (x * 7 + i) % 251));
      await s.addDoc(f, DocKind.outgoing, [p], number: '$i', date: '2026/12/01', subject: 'م', unit: 'و');
    }
    await s.save();
    return (root, _look(root));
  }

  test('النقل إلى قرص آخر: كل ملف بمحتواه ووقته والمجلدات الفارغة، والقديم يُزال بعد اكتمال الجديد فقط', () async {
    final base = Directory.systemTemp.createTempSync('mv2');
    final (from, was) = await project(base);
    final to = Directory('${base.path}/قرص/المشروع');
    final dirs = from.listSync(recursive: true).whereType<Directory>().length;
    var seen = 0;
    final n = await moveArchiveTree(from, to, copyOnly: true, left: () => fail('لم يبق شيء'), progress: (a, b) {
      seen = a;
      expect(_look(from).length, was.length, reason: 'القديم كامل طوال النسخ');
      expect(to.existsSync(), isFalse, reason: 'الاسم النهائي لا يظهر ناقصاً');
    });
    expect((n, seen), (was.length, was.length));
    expect(from.existsSync(), isFalse);
    final now = _look(to);
    expect(now.keys.toSet(), was.keys.toSet());
    for (final e in was.entries) {
      expect(now[e.key]!.$1, e.value.$1, reason: e.key);
      expect(now[e.key]!.$2.difference(e.value.$2).inSeconds.abs(), lessThan(3), reason: 'وقت ${e.key}');
    }
    expect(to.listSync(recursive: true).whereType<Directory>().length, dirs);
    expect(Directory('${base.path}/قرص/$movingDir').existsSync(), isFalse);
    expect((await ArchiveStore.open(to)).docs.length, 6);
  });

  test('انقطاع عند كل ملف: القديم كما هو بالحرف، ولا يبقى ناقص في المكان الجديد، والمحاولة التالية تنجح', () async {
    final base = Directory.systemTemp.createTempSync('mv3');
    final (from, was) = await project(base);
    final to = Directory('${base.path}/قرص/المشروع');
    for (var stop = 1; stop <= was.length; stop++) {
      await expectLater(moveArchiveTree(from, to, copyOnly: true, progress: (a, _) => a == stop ? throw const FileSystemException('امتلأ القرص', '', OSError('', 28)) : null), throwsA(isA<FileSystemException>()));
      expect(_look(from), was, reason: 'عند $stop');
      expect(to.existsSync(), isFalse);
      expect(Directory('${base.path}/قرص/$movingDir').existsSync(), isFalse);
    }
    // انطفأ الجهاز في النصف: بقايا نسخ ناقص لا تُحسب مشروعاً ولا تمنع المحاولة
    final part = Directory('${base.path}/قرص/$movingDir/المشروع/.nexa_archive')..createSync(recursive: true);
    File('${part.path}/archive.json').writeAsStringSync('{"ناقص');
    expect(await findExistingArchives([Directory('${base.path}/قرص')]), isEmpty);
    await moveArchiveTree(from, to, copyOnly: true);
    expect({for (final e in _look(to).entries) e.key: e.value.$1}, {for (final e in was.entries) e.key: e.value.$1});
    expect((await ArchiveStore.open(to)).docs.length, 6);
  });

  test('تغيّر المشروع أثناء النسخ: لا يُعتمد الناقص ولا يُمس القديم', () async {
    final base = Directory.systemTemp.createTempSync('mv4');
    final (from, was) = await project(base);
    final to = Directory('${base.path}/قرص/المشروع');
    await expectLater(moveArchiveTree(from, to, copyOnly: true, progress: (a, _) {
      if (a == 2) File('${from.path}/جديد.txt').writeAsStringSync('كتب برنامج آخر');
    }), throwsStateError);
    expect(_look(from).length, was.length + 1);
    expect(to.existsSync(), isFalse);
  });

  test('ملف من القديم لا يُزال: الجديد كامل، والقديم لا يُحسب مشروعاً ثانياً، ويُقال ذلك', () async {
    final base = Directory.systemTemp.createTempSync('mv5');
    final (from, was) = await project(base);
    final to = Directory('${base.path}/قرص/المشروع');
    final held = from.listSync(recursive: true).whereType<File>().firstWhere((f) => f.path.endsWith('.jpg')).parent;
    Process.runSync('chmod', ['555', held.path]);
    var left = false;
    await moveArchiveTree(from, to, copyOnly: true, left: () => left = true);
    expect(left, isTrue);
    expect(_look(to).length, was.length);
    expect(await findExistingArchives([base]), isEmpty);
    Process.runSync('chmod', ['755', held.path]);
  }, skip: Platform.isWindows);

  test('انطفأ الجهاز بعد النقل وقبل فتحه: يُعرف مكانه الجديد ولو على قرص آخر، ولا يعود نسخة قديمة في مكانه السابق', () async {
    final base = Directory.systemTemp.createTempSync('mv6');
    ArchiveCtx.mirrorBaseOverride = Directory('${base.path}/mirror');
    addTearDown(() {
      ArchiveCtx.close();
      ArchiveCtx.mirrorBaseOverride = null;
    });
    SharedPreferences.setMockInitialValues({});
    final old = '${base.path}${Platform.pathSeparator}القديم', to = '${base.path}${Platform.pathSeparator}قرص${Platform.pathSeparator}بعيد${Platform.pathSeparator}المشروع';
    final c = await ArchiveCtx.open(old);
    c.store.addFolder(c.store.addSection(c.store.addYear(2026).id, 'الادارة').id, 'اضبارة', '١/٢/١');
    await c.commit();
    await c.mirror.stop();
    ArchiveCtx.close();
    await ArchiveCtx.projectMoving(old, to);
    await moveArchiveTree(Directory(old), Directory(to));
    final at = await ArchiveCtx.locate(old);
    expect(Directory(at!).absolute.path, Directory(to).absolute.path);
    final again = await ArchiveCtx.open(at);
    expect(again.store.folders.single.name, 'اضبارة');
    await again.mirror.stop();
  });
}

Map<String, (int, DateTime)> _look(Directory d) => {
      for (final f in d.listSync(recursive: true).whereType<File>()) f.path.substring(d.path.length).replaceAll('\\', '/'): (Object.hashAll(f.readAsBytesSync()), f.lastModifiedSync()),
    };
