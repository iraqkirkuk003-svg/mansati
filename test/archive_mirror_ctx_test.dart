import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_transfer.dart';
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
    final zip = File('$root$sep${ArchiveStore.splitZipRef(d.pages.single).$1}');
    expect(zip.existsSync(), isTrue);
    await c.mirror.stop();
    zip.deleteSync();
    final c2 = await ArchiveCtx.open(root);
    expect(c2.restored.single, ArchiveStore.splitZipRef(d.pages.single).$1);
    expect(await c2.store.pageBytes(c2.store.docs.single.pages.single), [4, 4, 4, 4]);
    await c2.mirror.stop();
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
}
