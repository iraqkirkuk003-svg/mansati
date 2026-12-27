import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/zip_box.dart';

/// محاكاة إطفاء الجهاز بنص الحفظ: ٣٠٠ عملية عشوائية (إضافة، اعتماد، رقم، صنف، نوع، نقل، حذف/استرجاع،
/// حذف نهائي، مرفق، تغيير اسم اضبارة)، وبكل حفظ احتمال انقطاع بأي مرحلة (بعد نقل الصور لـ zip، بعد حفظ
/// البيانات، بنص شيل القديم). بعد كل انقطاع الأرشيف ينفتح من القرص: لازم ولا كتاب يضيع، ولا صورة ناقصة
/// أو تالفة، وكل zip بيه بالضبط صور كتبه. بيانات وهمية.
void main() {
  tearDown(() => ArchiveStore.debugCrash = null);

  test('٣٠٠ عملية ويه انقطاع عشوائي بنص الحفظ: ماكو ضياع ولا تلف', () async {
    final root = Directory.systemTemp.createTempSync('crash');
    final sep = Platform.pathSeparator;
    final rnd = Random(20261227);
    var s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    for (var sec = 0; sec < 2; sec++) {
      final section = s.addSection(y.id, 'قسم $sec');
      for (var i = 0; i < 3; i++) {
        s.addFolder(section.id, 'اضبارة $sec-$i', '${sec + 1}/${i + 1}');
      }
    }
    await s.save();
    // كل صورة إلها محتوى مميز: نعرف إذا انبدلت صورة بصورة
    var imgN = 0;
    File img() {
      imgN++;
      return File('${root.parent.path}${sep}cr_${root.uri.pathSegments.where((x) => x.isNotEmpty).last}_$imgN.jpg')
        ..writeAsBytesSync([imgN % 256, imgN ~/ 256, 7, 7]);
    }

    // المحتوى المتوقع لكل كتاب (معرّف ← بايتات صوره بالترتيب) حسب آخر حفظ وصل للقرص
    var durable = <String, List<List<int>>>{};
    Future<Map<String, List<List<int>>>> snapshot(ArchiveStore st) async => {
          for (final d in st.docs) d.id: [for (final p in d.pages) (await st.pageBytes(p))!],
        };

    var n = 0, crashes = 0;
    final stages = ['relocated', 'placed', 'saved', 'drop'];

    Future<void> check(String at) async {
      final refs = <String>{};
      final inZips = <String, Set<String>>{};
      for (final d in s.docs) {
        for (final p in d.pages) {
          expect(refs.add(p), isTrue, reason: '$at: صورتين بنفس المكان $p');
          final b = await s.pageBytes(p);
          expect(b, isNotNull, reason: '$at: صورة ناقصة $p');
          if (ArchiveStore.isZipRef(p)) {
            final (z, e) = ArchiveStore.splitZipRef(p);
            inZips.putIfAbsent(z, () => {}).add(e);
            expect(d.status == DocStatus.approved && !d.isDeleted, isTrue, reason: '$at: بالـ zip بس المعتمدة');
            expect(z, s.photosZipOf(d), reason: '$at: zip نوعه وصنفه واضبارته');
          }
        }
      }
      for (final f in s.folders) {
        final fd = Directory('${root.path}$sep${s.folderPath(f)}');
        if (!fd.existsSync()) continue;
        for (final e in fd.listSync().whereType<File>()) {
          final name = e.uri.pathSegments.last;
          expect(name.endsWith('.nexa_tmp'), isFalse, reason: '$at: بقايا ملف مؤقت $name');
          if (!ArchiveStore.photosZipPattern.hasMatch(name)) continue;
          expect(await ZipBox.verifyAll(e), greaterThanOrEqualTo(0), reason: '$at: zip سليم');
          final names = {for (final x in await ZipBox.list(e)) x.name};
          expect(names, inZips['${s.folderPath(f)}$sep$name'] ?? <String>{}, reason: '$at: محتوى $name');
        }
      }
    }

    ArchiveDoc? pick(bool Function(ArchiveDoc) w) {
      final l = s.docs.where(w).toList();
      return l.isEmpty ? null : l[rnd.nextInt(l.length)];
    }

    for (var step = 0; step < 300; step++) {
      final folders = s.folders;
      switch (rnd.nextInt(11)) {
        case 0 || 1 || 2:
          final f = folders[rnd.nextInt(folders.length)];
          final kind = rnd.nextBool() ? DocKind.outgoing : DocKind.incoming;
          n++;
          await s.addDoc(f, kind, [img(), if (rnd.nextInt(3) == 0) img()],
              number: '${n % 40}', fileRef: f.number, date: '2026/${1 + n % 12}/${1 + n % 27}', subject: 'موضوع $n', unit: 'جهة ${n % 5}');
        case 3 || 4:
          final d = pick((d) => !d.isDeleted && d.status != DocStatus.approved && s.missingFields(d).isEmpty);
          if (d != null) s.approve(d);
        case 5:
          final d = pick((d) => !d.isDeleted);
          if (d != null) await s.updateDoc(d, number: '${rnd.nextInt(40)}');
        case 6:
          final d = pick((d) => !d.isDeleted);
          if (d != null) {
            s.setGrade(d, ArchiveStore.grades[rnd.nextInt(3)]);
            if (rnd.nextBool()) await s.updateDoc(d, kind: d.kind == DocKind.outgoing ? DocKind.incoming : DocKind.outgoing);
          }
        case 7:
          final d = pick((d) => !d.isDeleted);
          if (d != null) await s.updateDoc(d, folder: folders[rnd.nextInt(folders.length)]);
        case 8:
          final d = pick((_) => true);
          if (d != null) {
            if (d.isDeleted) {
              if (rnd.nextInt(3) == 0) {
                await s.purge(only: d); // الحذف النهائي يحفظ بنفسه
                durable = await snapshot(s);
              } else {
                s.restore(d);
              }
            } else if (rnd.nextBool() && d.status == DocStatus.approved) {
              s.unapprove(d);
            } else {
              s.trash(d);
            }
          }
        case 9:
          final d = pick((d) => !d.isDeleted);
          if (d != null) await s.addAttachments(d, [img()]);
        default:
          final f = folders[rnd.nextInt(folders.length)];
          await s.renameFolder(f, 'اضبارة $step', f.number); // تغيير اسم المجلد يحفظ البيانات وياه
          durable = await snapshot(s);
      }
      // الحفظ: ٣٠٪ ينقطع بمرحلة عشوائية
      final crashAt = rnd.nextInt(10) < 3 ? stages[rnd.nextInt(stages.length)] : null;
      var reached = <String>{};
      ArchiveStore.debugCrash = (stage) {
        reached.add(stage);
        if (stage == crashAt) throw ArchiveCrash();
      };
      var crashed = false;
      try {
        await s.save();
      } on ArchiveCrash {
        crashed = true;
      }
      ArchiveStore.debugCrash = null;
      if (crashed) {
        crashes++;
        final dbWritten = reached.contains('saved');
        final expected = dbWritten ? await snapshot(s) : durable;
        // الجهاز طفى: البرنامج ينفتح من جديد من القرص
        s = await ArchiveStore.open(root);
        await s.cleanOrphans();
        final got = await snapshot(s);
        expect(got.keys.toSet(), expected.keys.toSet(), reason: 'خطوة $step ($crashAt): نفس الكتب');
        for (final e in expected.entries) {
          expect(got[e.key], e.value, reason: 'خطوة $step ($crashAt): صور الكتاب ${e.key} نفسها بالترتيب');
        }
        await s.save();
        await check('بعد انقطاع خطوة $step ($crashAt)');
      }
      durable = await snapshot(s);
      if (step % 30 == 29) await check('خطوة ${step + 1}');
    }
    await check('النهاية');
    final again = await ArchiveStore.open(root);
    expect(await snapshot(again), await snapshot(s));
    for (final f in again.folders) {
      await writeRegisters(again, f);
    }
    // ignore: avoid_print
    print('انقطاعات: $crashes • كتب ${s.docs.length}');
    expect(crashes, greaterThan(40));
  });
}
