@Timeout(Duration(minutes: 15))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/zip_box.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ضغط طويل يخلط كلشي: ٦٠٠ عملية عشوائية، وبيناتها: النسخة داخل نيكسا تتزامن، البرنامج ينسكر وينفتح،
/// الجهاز «يطفى» بنص الحفظ، وملف يتخرب. بعد كل مرة: ولا كتاب ضاع، ولا صورة ناقصة أو تالفة أو بغير مكانها،
/// وكل zip بيه صور كتبه بالضبط. وأرشيف ١٠٠٠٠ كتاب: الحفظ والفتح بسرعة. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sep = Platform.pathSeparator;
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
    ArchiveStore.debugCrash = null;
  });

  test('٦٠٠ عملية ويه تزامن وإعادة فتح وانقطاع وتخريب', () async {
    final tmp = Directory.systemTemp.createTempSync('soak');
    SharedPreferences.setMockInitialValues({});
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}mirror');
    final root = '${tmp.path}${sep}الأرشفة والترحيل';
    final rnd = Random(2026);
    var c = await ArchiveCtx.open(root);
    var s = c.store;
    final y = s.addYear(2026);
    for (var k = 0; k < 2; k++) {
      final sec = s.addSection(y.id, 'قسم $k');
      for (var i = 0; i < 3; i++) {
        s.addFolder(sec.id, 'اضبارة $k$i', '${k + 1}/${i + 1}');
      }
    }
    await c.commit();
    var imgN = 0;
    final hist = <String>[];
    File img() {
      imgN++;
      return File('${tmp.path}${sep}s_$imgN.jpg')..writeAsBytesSync(Uint8List.fromList([imgN % 256, imgN ~/ 256, ...List.filled(200, imgN % 7)]));
    }

    // المتوقع حسب آخر حفظ: معرّف الكتاب ← بايتات صوره بالترتيب
    Future<Map<String, List<List<int>>>> snap(ArchiveStore st) async => {
          for (final d in st.docs) d.id: [for (final p in d.pages) (await st.pageBytes(p, heal: false)) ?? const []],
        };

    Future<void> check(String at) async {
      final seen = <String>{};
      final inZips = <String, Set<String>>{};
      for (final d in s.docs) {
        for (final p in d.pages) {
          expect(seen.add(p), isTrue, reason: '$at: مكان مكرر $p');
          if (await s.pageBytes(p) == null) {
            // تشخيص: شنو صار بآخر الخطوات، وشنو بالـ zip وبنسخة نيكسا
            var inZip = '-', inMirror = '-';
            if (ArchiveStore.isZipRef(p)) {
              final (z, _) = ArchiveStore.splitZipRef(p);
              try {
                inZip = [for (final x in await ZipBox.list(File('${s.root.path}$sep$z'))) x.name].join(',');
              } catch (e) {
                inZip = 'تعذّر: $e';
              }
              try {
                inMirror = [for (final x in await ZipBox.list(c.mirror.fileAt(z))) x.name].join(',');
              } catch (e) {
                inMirror = 'تعذّر: $e';
              }
            }
            fail('$at: صورة ناقصة $p\nالكتاب ${d.id} ${d.status} محذوف=${d.isDeleted} صنف=${d.grade} صور=${d.pages}\n'
                'بالـ zip: $inZip\nبالنسخة: $inMirror\nآخر الخطوات: ${hist.skip(hist.length > 30 ? hist.length - 30 : 0).join(' ، ')}');
          }
          if (ArchiveStore.isZipRef(p)) {
            final (z, e) = ArchiveStore.splitZipRef(p);
            expect(z, s.photosZipOf(d), reason: '$at: zip غلط');
            inZips.putIfAbsent(z, () => {}).add(e);
          } else {
            expect(p, startsWith(d.isDeleted ? s.trashDir : s.pendingDir), reason: '$at: مكان الصورة');
          }
        }
      }
      await s.exclusive(() async {}); // الإصلاحات بالخلفية تخلص
      await s.cleanOrphans(); // مثل الفتح الجاي: صورة اسمها تخرّب بالفهرس تطلع جانباً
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

    ArchiveDoc? pick(bool Function(ArchiveDoc) w) {
      final l = s.docs.where(w).toList();
      return l.isEmpty ? null : l[rnd.nextInt(l.length)];
    }

    var n = 0;
    var durable = await snap(s);
    final stats = <String, int>{};
    for (var step = 0; step < 600; step++) {
      final folders = s.folders;
      final op = rnd.nextInt(14);
      String name;
      switch (op) {
        case 0 || 1 || 2:
          name = 'إضافة';
          final f = folders[rnd.nextInt(folders.length)];
          n++;
          await s.addDoc(f, rnd.nextBool() ? DocKind.outgoing : DocKind.incoming, [img(), for (var a = rnd.nextInt(4); a > 0; a--) img()],
              number: '${1 + n % 30}', date: '2026/12/01', subject: 'موضوع $n', unit: 'جهة');
        case 3 || 4:
          name = 'اعتماد';
          final d = pick((d) => !d.isDeleted && d.status != DocStatus.approved);
          if (d != null) s.approve(d);
        case 5:
          name = 'رقم/صنف/نوع';
          final d = pick((d) => !d.isDeleted);
          if (d != null) {
            await s.updateDoc(d, number: '${1 + rnd.nextInt(30)}', kind: rnd.nextInt(3) == 0 ? (d.kind == DocKind.outgoing ? DocKind.incoming : DocKind.outgoing) : null);
            if (rnd.nextBool()) s.setGrade(d, ArchiveStore.grades[rnd.nextInt(3)]);
          }
        case 6:
          name = 'نقل';
          final d = pick((d) => !d.isDeleted);
          if (d != null) await s.updateDoc(d, folder: folders[rnd.nextInt(folders.length)]);
        case 7:
          name = 'مرفق';
          final d = pick((d) => !d.isDeleted);
          if (d != null) await s.addAttachments(d, [img()]);
        case 8:
          name = 'حذف/استرجاع/تراجع';
          final d = pick((_) => true);
          if (d != null) {
            if (d.isDeleted) {
              if (rnd.nextInt(3) == 0) {
                await s.purge(only: d);
              } else {
                s.restore(d);
              }
            } else if (d.status == DocStatus.approved && rnd.nextBool()) {
              s.unapprove(d);
            } else {
              s.trash(d);
            }
          }
        case 9:
          name = 'تغيير اسم';
          final f = folders[rnd.nextInt(folders.length)];
          await s.renameFolder(f, 'اضبارة م$step', f.number);
        case 10:
          name = 'تزامن';
          await c.mirror.now();
        case 11:
          name = 'سكر وفتح';
          await c.commit();
          await c.mirror.now();
          await c.mirror.stop();
          ArchiveCtx.close();
          c = await ArchiveCtx.open(root);
          s = c.store;
        case 12:
          name = 'انقطاع';
          // تغييرات ما انحفظت بعد، وبعدين الجهاز يطفى بنص حفظها
          n++;
          final nd = await s.addDoc(folders[rnd.nextInt(folders.length)], DocKind.outgoing, [img(), img()],
              number: '${1 + n % 30}', date: '2026/12/01', subject: 'م $n', unit: 'جهة');
          s.approve(nd);
          final od = pick((d) => !d.isDeleted && d.id != nd.id);
          if (od != null) await s.updateDoc(od, number: '${1 + rnd.nextInt(30)}');
          final stage = ['relocated', 'placed', 'saved', 'drop'][rnd.nextInt(4)];
          final reached = <String>{};
          ArchiveStore.debugCrash = (st) {
            reached.add(st);
            if (st == stage) throw ArchiveCrash();
          };
          var crashed = false;
          try {
            await s.save();
          } on ArchiveCrash {
            crashed = true;
          }
          ArchiveStore.debugCrash = null;
          if (crashed) {
            final expected = reached.contains('saved') ? await snap(s) : durable;
            await c.mirror.stop();
            ArchiveCtx.close();
            c = await ArchiveCtx.open(root);
            s = c.store;
            final got = await snap(s);
            expect(got.keys.toSet(), expected.keys.toSet(), reason: 'خطوة $step: نفس الكتب بعد الانقطاع ($stage)');
            for (final e in expected.entries) {
              expect(got[e.key], e.value, reason: 'خطوة $step: صور ${e.key}');
            }
          }
        default:
          name = 'تخريب ملف';
          await c.commit();
          await c.mirror.now();
          final zips = [
            for (final e in Directory(root).listSync(recursive: true).whereType<File>())
              if (ArchiveStore.photosZipPattern.hasMatch(e.uri.pathSegments.last) && e.lengthSync() > 100) e,
          ];
          if (zips.isNotEmpty) {
            final v = zips[rnd.nextInt(zips.length)];
            final b = Uint8List.fromList(v.readAsBytesSync());
            if (rnd.nextBool()) {
              v.deleteSync();
            } else {
              b[rnd.nextInt(b.length)] ^= 0x33;
              v.writeAsBytesSync(b);
            }
            await c.mirror.stop();
            ArchiveCtx.close();
            c = await ArchiveCtx.open(root);
            s = c.store;
          }
      }
      stats[name] = (stats[name] ?? 0) + 1;
      hist.add('$step:$name');
      if (op != 12) await s.save();
      durable = await snap(s);
      if (step % 40 == 39) await check('خطوة ${step + 1}');
    }
    await c.commit();
    await check('النهاية');
    // ignore: avoid_print
    print('ضغط طويل: $stats • كتب ${s.docs.length} • صور ${s.docs.fold<int>(0, (a, d) => a + d.pages.length)}');
    await c.mirror.stop();
  });

  test('١٠٠٠٠ كتاب (بدون صور): الحفظ والفتح بسرعة', () async {
    final tmp = Directory.systemTemp.createTempSync('big');
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}root'));
    final y = s.addYear(2026);
    final folders = <ArchiveFolder>[];
    for (var k = 0; k < 10; k++) {
      final sec = s.addSection(y.id, 'قسم $k');
      for (var i = 0; i < 10; i++) {
        folders.add(s.addFolder(sec.id, 'اضبارة $k$i', '${k + 1}/${i + 1}'));
      }
    }
    for (var n = 0; n < 10000; n++) {
      final d = await s.addDoc(folders[n % folders.length], n.isEven ? DocKind.outgoing : DocKind.incoming, const [],
          number: '${n + 1}', date: '2026/12/01', subject: 'موضوع تجريبي طويل شوية رقم $n', unit: 'جهة ${n % 50}');
      s.approve(d);
    }
    final sw = Stopwatch()..start();
    await s.save();
    final save1 = sw.elapsedMilliseconds;
    sw.reset();
    s.approve(await s.addDoc(folders.first, DocKind.outgoing, const [], number: '99999', date: '2026/12/02', subject: 'م', unit: 'و'));
    await s.save();
    final save2 = sw.elapsedMilliseconds;
    sw.reset();
    final again = await ArchiveStore.open(s.root);
    final open = sw.elapsedMilliseconds;
    expect(again.docs.length, 10001);
    sw.reset();
    for (var i = 0; i < 20; i++) {
      again.approvedOf(again.folders[i]);
    }
    final lists = sw.elapsedMilliseconds;
    // ignore: avoid_print
    print('١٠٠٠٠ كتاب: حفظ أول $save1 ms • حفظ بعد تعديل $save2 ms • فتح $open ms • ٢٠ قائمة اضبارة $lists ms');
    expect(save2, lessThan(3000));
    expect(open, lessThan(3000));
    expect(lists, lessThan(1000));
  });
}
