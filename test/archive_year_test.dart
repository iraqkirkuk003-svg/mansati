@Timeout(Duration(minutes: 20))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_mirror.dart';
import 'package:nexa/core/archive/zip_box.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// سنة شغل كاملة (٣٦٥ يوم) بيوم بيوم، مثل الدائرة: كل يوم كتب صادرة وواردة بصور ومرفقات، اعتماد،
/// تصحيح أرقام، نقل، حذف واسترجاع، والبرنامج ينسكر وينفتح، ونسخة نيكسا تتزامن بتاريخ اليوم.
/// بالأخير: ولا كتاب ولا صورة ضاعت، كل zip بيه صور كتبه بالضبط، السلة تفرغ بعد ٣٠ يوم بس،
/// النسخ اليومية آخر ٣٠ يوم بس (المساحة ما تكبر بلا حد)، وسرعة الشغل اليومي بآخر السنة. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sep = Platform.pathSeparator;
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
  });

  test('سنة كاملة يوم بيوم: ولا شي يضيع، والمساحة والسرعة ثابتة', () async {
    final tmp = Directory.systemTemp.createTempSync('year');
    SharedPreferences.setMockInitialValues({});
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}mirror');
    final root = '${tmp.path}$sep${'الأرشفة والترحيل'}';
    final rnd = Random(365);
    var c = await ArchiveCtx.open(root);
    var s = c.store;
    await c.mirror.stop();
    final y = s.addYear(2026);
    final folders = <String>[];
    for (var k = 0; k < 3; k++) {
      final sec = s.addSection(y.id, 'القسم $k');
      for (var i = 0; i < 6; i++) {
        folders.add(s.addFolder(sec.id, 'اضبارة $k-$i', '${40 + k}/${i + 1}').id);
      }
    }
    await c.commit(registers: s.folders);
    var imgN = 0;
    File img() {
      imgN++;
      return File('${tmp.path}${sep}p.jpg')..writeAsBytesSync(Uint8List.fromList([imgN % 251, imgN ~/ 251 % 251, imgN ~/ 63001, ...List.filled(300, imgN % 13)]));
    }

    // المتوقع: معرّف الكتاب ← بايتات صوره
    final want = <String, List<List<int>>>{};
    final day0 = DateTime(2026, 1, 1, 8);
    final batchMs = <int>[];
    var n = 0;
    for (var day = 0; day < 365; day++) {
      final today = day0.add(Duration(days: day));
      ArchiveFolder f() {
        final id = folders[rnd.nextInt(folders.length)];
        return s.folders.firstWhere((x) => x.id == id);
      }
      // الشغل اليومي: ٤-١٠ كتب
      final sw = Stopwatch()..start();
      final added = <ArchiveDoc>[];
      for (var i = 4 + rnd.nextInt(7); i > 0; i--) {
        n++;
        // كل صفحة محتواها خاص (img() يكتب فوق نفس الملف، فنقرا كل وحدة بوقتها)
        final bytes = [img().readAsBytesSync(), for (var a = rnd.nextInt(10) < 3 ? 1 + rnd.nextInt(3) : 0; a > 0; a--) img().readAsBytesSync()];
        final files = <File>[];
        for (var j = 0; j < bytes.length; j++) {
          files.add(File('${tmp.path}${sep}d${n}_$j.jpg')..writeAsBytesSync(bytes[j]));
        }
        final d = await s.addDoc(f(), rnd.nextBool() ? DocKind.outgoing : DocKind.incoming, files,
            number: '${1 + n % 400}', date: '2026/${today.month}/${today.day}', subject: 'كتاب $n', unit: 'جهة ${n % 9}');
        for (final x in files) {
          x.deleteSync();
        }
        want[d.id] = bytes;
        added.add(d);
      }
      for (final d in added) {
        if (rnd.nextInt(10) < 9) s.approve(d);
      }
      await c.commit(registers: {for (final d in added) s.folderOf(d)});
      batchMs.add(sw.elapsedMilliseconds);
      // تصحيحات اليوم (الاضابير الي تغيّرت تنكتب نماذجها)
      final touched = <ArchiveFolder>{};
      final live = s.docs.where((d) => !d.isDeleted).toList();
      if (live.isNotEmpty && rnd.nextInt(3) == 0) {
        final d = live[rnd.nextInt(live.length)];
        await s.updateDoc(d, number: '${1 + rnd.nextInt(400)}');
        touched.add(s.folderOf(d));
      }
      if (live.isNotEmpty && rnd.nextInt(5) == 0) {
        final d = live[rnd.nextInt(live.length)];
        touched.add(s.folderOf(d));
        await s.updateDoc(d, folder: f());
        touched.add(s.folderOf(d));
      }
      if (live.isNotEmpty && rnd.nextInt(4) == 0) {
        final d = live[rnd.nextInt(live.length)];
        final a = img();
        final ab = a.readAsBytesSync();
        await s.addAttachments(d, [a]);
        want[d.id] = [...want[d.id]!, ab];
      }
      if (live.isNotEmpty && rnd.nextInt(4) == 0) {
        final d = live[rnd.nextInt(live.length)];
        s.trash(d);
        touched.add(s.folderOf(d));
        d.deletedAt = today; // ساعة اليوم المحاكى (حتى عدّاد الـ ٣٠ يوم يمشي ويه السنة)
      }
      final del = s.trashed;
      if (del.isNotEmpty && rnd.nextInt(3) == 0) {
        final d = del[rnd.nextInt(del.length)];
        s.restore(d);
        touched.add(s.folderOf(d));
      }
      // السلة: الي مر عليه ٣٠ يوم ينحذف نهائياً (بتاريخ اليوم)
      final gone = s.trashed.where((d) => today.difference(d.deletedAt!).inDays >= ArchiveStore.trashDays).map((d) => d.id).toList();
      await s.purge(now: today);
      for (final id in gone) {
        expect(s.docs.any((d) => d.id == id), isFalse, reason: 'يوم $day: المحذوف من ٣٠ يوم انحذف');
        want.remove(id);
      }
      await c.commit(registers: touched);
      // نسخة نيكسا بتاريخ اليوم (التزامن التلقائي موقف حتى التاريخ يكون تاريخ اليوم المحاكى)
      await c.mirror.stop();
      await c.mirror.sync(now: today);
      // البرنامج ينسكر وينفتح كل أسبوع
      if (day % 7 == 6) {
        final trashedAt = {for (final d in s.trashed) d.id: d.deletedAt!};
        final before = s.docs.map((d) => d.id).toSet();
        ArchiveCtx.close();
        c = await ArchiveCtx.open(root);
        s = c.store;
        await c.mirror.stop();
        // الفتح يفرّغ السلة بساعة الجهاز الحقيقية: الي انحذف قبل ٣٠ يوم بس (والباقي كله يبقى)
        final real = DateTime.now();
        final now = s.docs.map((d) => d.id).toSet();
        for (final id in before.difference(now)) {
          final at = trashedAt[id];
          expect(at, isNotNull, reason: 'يوم $day: كتاب مو بالسلة ضاع بالفتح');
          expect(real.difference(at!).inDays, greaterThanOrEqualTo(ArchiveStore.trashDays), reason: 'يوم $day: انحذف قبل ٣٠ يوم');
          want.remove(id);
        }
        for (final e in trashedAt.entries) {
          if (real.difference(e.value).inDays >= ArchiveStore.trashDays) expect(now.contains(e.key), isFalse, reason: 'يوم $day: محذوف قديم بقى');
        }
      }
      // كل شهر: فحص كامل
      if (day % 30 == 29 || day == 364) {
        final inZips = <String, Set<String>>{};
        for (final d in s.docs) {
          final w = want[d.id];
          expect(w, isNotNull, reason: 'يوم $day: كتاب ما معروف ${d.id}');
          expect(d.pages.length, w!.length, reason: 'يوم $day: عدد صور ${d.subject}');
          for (var i = 0; i < w.length; i++) {
            expect(await s.pageBytes(d.pages[i], heal: false), w[i], reason: 'يوم $day: صورة ${i + 1} لـ ${d.subject} (${d.pages[i]})');
          }
          for (final p in d.pages) {
            if (ArchiveStore.isZipRef(p)) {
              final (z, e) = ArchiveStore.splitZipRef(p);
              expect(z, s.photosZipOf(d));
              inZips.putIfAbsent(z, () => {}).add(e);
            }
          }
        }
        expect(want.keys.toSet(), s.docs.map((d) => d.id).toSet(), reason: 'يوم $day: نفس الكتب');
        for (final f in s.folders) {
          final fd = Directory('${s.root.path}$sep${s.folderPath(f)}');
          for (final e in fd.listSync().whereType<File>()) {
            final name = e.uri.pathSegments.last;
            if (!ArchiveStore.photosZipPattern.hasMatch(name)) continue;
            expect({for (final x in await ZipBox.list(e)) x.name}, inZips['${s.folderPath(f)}$sep$name'] ?? <String>{}, reason: 'يوم $day: محتوى $name');
          }
        }
        // النسخ اليومية آخر ٣٠ يوم بس، والمحذوف من النسخة ما يبقى أكثر من ٣٠ يوم
        final vs = c.mirror.listVersions();
        expect(vs.length, lessThanOrEqualTo(ArchiveMirror.keepDays + 2), reason: 'يوم $day: النسخ اليومية ${vs.length}');
        final del = ArchiveCtx.mirrorBaseOverride!.listSync(recursive: true).whereType<Directory>().where((d) => d.parent.path.endsWith('${sep}deleted'));
        for (final dd in del) {
          final dt = DateTime.tryParse(dd.uri.pathSegments.where((x) => x.isNotEmpty).last);
          if (dt != null) {
            expect(today.difference(dt).inDays, lessThanOrEqualTo(31), reason: 'يوم $day: محذوف قديم بالنسخة ${dd.path}');
          }
        }
      }
    }
    // السرعة بآخر السنة مو أبطأ من أولها بكثير (دفعة اليوم)
    final first = batchMs.take(30).reduce(max), last = batchMs.skip(335).reduce(max);
    final photos = s.docs.fold<int>(0, (a, d) => a + d.pages.length);
    // ignore: avoid_print
    print('سنة كاملة: ${s.docs.length} كتاب • $photos صورة • دفعة اليوم: أول شهر ≤ $first ms، آخر شهر ≤ $last ms');
    expect(last, lessThan(15000), reason: 'دفعة اليوم بآخر السنة');
    await c.mirror.stop();
  });
}
