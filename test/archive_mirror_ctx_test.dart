import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_transfer.dart';
import 'package:nexa/core/archive/zip_box.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة على مستوى البرنامج: الملف المحذوف من مدير الملفات يرجع وحده ويبين، المجلد الي تغيّر اسمه
/// ينلگه بدل ما ينفتح فارغ، المجلد المحذوف كامل يرجع من نسخة نيكسا، والنسخة المنسوخة إلها نسخة خاصة. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final sep = Platform.pathSeparator;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mirror_ctx');
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}support${sep}archive_mirror');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
  });

  Future<(ArchiveCtx, ArchiveDoc)> make(String path) async {
    final c = await ArchiveCtx.open(path);
    final s = c.store;
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    final p = File('${tmp.path}${sep}p.jpg')..writeAsBytesSync([4, 4, 4, 4]);
    final d = await s.addDoc(f, DocKind.outgoing, [p], number: '812', date: '2026/12/01', subject: 'موضوع تجريبي', unit: 'جهة');
    s.approve(d);
    await c.commit(registers: [f]);
    await c.mirror.now();
    return (c, d);
  }

  test('ملف انمسح من مدير الملفات: يرجع وحده وقت الفتح، والبرنامج يگول شنو رجع', () async {
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final (c, d) = await make(root);
    final zip = File('$root$sep${d.pages.single}');
    expect(zip.existsSync(), isTrue, reason: 'صورة الكتاب ملف عادي بمجلد الكتب');
    await c.mirror.stop();
    zip.deleteSync();
    final c2 = await ArchiveCtx.open(root);
    expect(c2.restored.single, d.pages.single);
    expect(await c2.store.pageBytes(c2.store.docs.single.pages.single), [4, 4, 4, 4]);
    await c2.mirror.stop();
  });

  test('مجلد إضبارة أو قسم لا يقبل التغيير (مفتوح في برنامج آخر): الاسم والرقم ومسار الصور تبقى كما كانت', () async {
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final (c, d) = await make(root);
    final s = c.store, f = s.folders.single, sec = s.sections.single, was = d.pages.single, ref = d.fileRef;
    // ملف بمكان المجلد الأب الجديد يمنع النقل إليه
    final no = File('$root${sep}2026${sep}ممنوع')..writeAsStringSync('x');
    final to = s.addSection(s.years.single.id, 'ممنوع');
    await expectLater(s.renameFolder(f, 'اسم جديد', '45/8', section: to), throwsA(isA<FileSystemException>()));
    expect((f.name, f.number, f.sectionId, d.pages.single, d.fileRef), ('التعاميم', '45/2', sec.id, was, ref));
    no.deleteSync();
    await s.renameFolder(f, 'اسم جديد', '45/8', section: to);
    expect(await s.pageBytes(d.pages.single), [4, 4, 4, 4]);
    expect((f.name, f.sectionId), ('اسم جديد', to.id));
    await c.mirror.stop();
  });

  test('استبدال المشروع بنسخته المنقولة من جهاز آخر: ملفات نسخة نيكسا السابقة لا ترجع إلى المجلد الجديد', () async {
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final (c, d) = await make(root);
    // الجهاز الآخر: المشروع نفسه والإضبارة باسم جديد
    final other = Directory('${tmp.path}${sep}other');
    await copyArchiveTree(Directory(root), other);
    final o = await ArchiveStore.open(other);
    await o.renameFolder(o.folders.single, 'التعاميم الجديدة', '45/9');
    await o.save();
    await c.mirror.stop();
    await backupExisting(Directory(root));
    await copyArchiveTree(other, Directory(root));
    final n = await ArchiveCtx.open(root, replaced: true);
    expect(n.archiveId, c.archiveId);
    expect(n.restored, isEmpty);
    expect(File('$root$sep${d.pages.single}').existsSync(), isFalse, reason: 'مكان الصورة القديم لا يعود');
    expect(await n.store.pageBytes(n.store.docs.single.pages.single), [4, 4, 4, 4]);
    await n.mirror.now();
    expect((await n.mirror.status(deep: true)).same, isTrue);
    await n.mirror.stop();
  });

  test('المجلد تغيّر اسمه من مدير الملفات: ينلگه بمعرّفه (ما ينفتح أرشيف فارغ)', () async {
    final docs = '${tmp.path}${sep}Documents';
    final old = '$docs${sep}أرشيف نيكسا';
    final (c, d) = await make(old);
    final id = c.archiveId;
    await c.mirror.stop();
    Directory(old).renameSync('$docs${sep}أرشيفي الجديد');
    final at = await ArchiveCtx.locate(old, bases: [Directory(docs)]);
    expect(at, Directory('$docs${sep}أرشيفي الجديد').absolute.path);
    expect(Directory(old).existsSync(), isFalse, reason: 'ما انسوى مجلد فارغ بالمكان القديم');
    final c2 = await ArchiveCtx.open(at!);
    expect(c2.archiveId, id);
    expect(c2.restored, isEmpty);
    expect(c2.store.docs.single.id, d.id);
    await c2.mirror.stop();
  });

  test('مجلد الأرشيف انحذف كامل: يرجع كامل من نسخة نيكسا (ويه الصور)', () async {
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final (c, d) = await make(root);
    await c.mirror.stop();
    Directory(root).deleteSync(recursive: true);
    expect(await ArchiveCtx.locate(root), root, reason: 'النسخة موجودة: نفس المكان يرجع');
    final c2 = await ArchiveCtx.open(root);
    expect(c2.restoredAll, greaterThan(2));
    final d2 = c2.store.docs.single;
    expect(d2.id, d.id);
    expect(await c2.store.pageBytes(d2.pages.single), [4, 4, 4, 4]);
    await c2.mirror.stop();
  });

  test('مجلد بلا نسخة ولا أرشيف: ما يتخمن شي (يرجع null)، وبعد المسح بطلبك النسخة تنمسح هم', () async {
    expect(await ArchiveCtx.locate('${tmp.path}${sep}ماكو'), isNull);
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final (c, _) = await make(root);
    await c.mirror.stop();
    expect(c.mirror.base.existsSync(), isTrue);
    Directory(root).deleteSync(recursive: true);
    await ArchiveCtx.forget(dropMirror: true);
    expect(c.mirror.base.existsSync(), isFalse);
    expect(await ArchiveCtx.locate(root), isNull, reason: 'انمسح بطلبك: ما يرجع وحده');
  });

  test('نسخة من المجلد (والأصل لساته موجود): إلها معرّف ونسخة نيكسا خاصة، ما تختلط ويه الأصل', () async {
    final a = '${tmp.path}${sep}A';
    final (c, _) = await make(a);
    await c.mirror.stop();
    final b = '${tmp.path}${sep}B';
    await copyArchiveTree(Directory(a), Directory(b));
    final cb = await ArchiveCtx.open(b);
    expect(cb.archiveId, isNot(c.archiveId));
    await cb.mirror.stop();
    final ca = await ArchiveCtx.open(a);
    expect(ca.archiveId, c.archiveId, reason: 'الأصل يبقى بمعرّفه');
    await ca.mirror.stop();
  });

  test('إصلاح v0.3.90 وقت الفتح: صورة الأصل الضايعة ترجع من محذوفات نسخة نيكسا، والي ما انلگت تبين بالقائمة', () async {
    final root = '${tmp.path}${sep}Documents$sep$archiveFolderName';
    final c = await ArchiveCtx.open(root);
    final s = c.store;
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    File pic(String n, List<int> b) => File('${tmp.path}$sep$n')..writeAsBytesSync(b);
    final a = await s.addDoc(f, DocKind.outgoing, [pic('a0.jpg', [1, 1]), pic('a1.jpg', [2, 2])], number: '1', date: '2026/12/01', subject: 'م', unit: 'و');
    final b = await s.addDoc(f, DocKind.outgoing, [pic('b0.jpg', [3, 3]), pic('b1.jpg', [4, 4])], number: '1', date: '2026/12/02', subject: 'ن', unit: 'و');
    s.approve(a);
    s.approve(b);
    await c.commit(registers: [f]);
    await c.mirror.stop();
    // الضرر مثل النسخة السابقة (v0.3.90، الصور داخل zip): صفحتين بنفس الاسم، والـ zip بيه المرفق بس
    final db = File('$root$sep.nexa_archive${sep}archive.json');
    final j = jsonDecode(db.readAsStringSync()) as Map<String, dynamic>..remove('check');
    final z = '${ArchiveStore.photoSlot(a.pages.first)!.$1}.zip';
    for (final d in (j['docs'] as List)) {
      final id = (d as Map)['id'];
      final base = id == a.id ? '١' : '١ (2)';
      d['pages'] = ['$z::$base/$base.jpg', '$z::$base/$base.jpg'];
    }
    (j['extra'] as Map)['layoutV'] = 5; // نسخة قديمة: الصور داخل zip
    db.writeAsStringSync(jsonEncode(j));
    Directory('$root$sep${ArchiveStore.photoSlot(a.pages.first)!.$1}').deleteSync(recursive: true);
    await ZipBox.update(File('$root$sep$z'), add: {'١/١.jpg': [2, 2], '١ (2)/١ (2).jpg': [4, 4]}, remove: {'١/مرفق ١.jpg', '١ (2)/مرفق ١.jpg'});
    // صورة أصل «a» موجودة بمحذوفات نسخة نيكسا (كانت جديدة قبل الاعتماد)
    final keep = File('${c.mirror.deleted.path}${sep}2026-12-27$sep.nexa_archive${sep}pending$sep${a.id}-0-abc123.jpg');
    keep.parent.createSync(recursive: true);
    keep.writeAsBytesSync([1, 1]);
    final c2 = await ArchiveCtx.open(root);
    final s2 = c2.store;
    final a2 = s2.docs.firstWhere((d) => d.id == a.id), b2 = s2.docs.firstWhere((d) => d.id == b.id);
    expect([for (final p in a2.pages) await s2.pageBytes(p)], [[1, 1], [2, 2]], reason: 'الأصل رجع');
    expect(a2.pages.toSet().length, 2);
    expect(c2.missingImages.map((d) => d.id), [b.id], reason: 'الثاني ما انلگت صورة أصله: يبين');
    expect([for (final p in b2.pages) await s2.pageBytes(p)], [[4, 4]]);
    expect(s2.extra['layoutV'], 6);
    for (final p in [...a2.pages, ...b2.pages]) {
      expect(ArchiveStore.isZipRef(p), isFalse, reason: 'بعد الإصلاح تحولت لمجلد: $p');
    }
    await c2.mirror.stop();
  });
}
