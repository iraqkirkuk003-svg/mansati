import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/zip_box.dart';

/// محاكاة شغل طويل عشوائي بالأرشفة (أرقام عشوائية ثابتة، بيانات وهمية): ٤٠٠ عملية من إضافة واعتماد
/// ونقل وتغيير رقم وحذف واسترجاع وتراجع وتعديل اسم اضبارة وحذف نهائي. بعد كل خطوات نتأكد:
/// كل صورة موجودة بمكانها الصحيح بمجلد اضبارتها، ماكو صورتين بنفس المسار، التسلسل مرتب،
/// سجلات أرقام الكتب بعدد المرحّلة بالضبط، والحفظ ثم الفتح يرجّع نفس الشي.
void main() {
  test('٤٠٠ عملية عشوائية: الملفات والسجلات والتسلسل يبقون صحيحين، والفتح من جديد نفس الشي', () async {
    final rnd = Random(2512);
    final root = Directory.systemTemp.createTempSync('afuzz');
    final page = File('${root.parent.path}/af_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3, 4]);
    var s = await ArchiveStore.open(root);
    await installBuiltinTemplates(s, File('assets/templates/register_c.xlsx').readAsBytesSync(), File('assets/templates/index.docx').readAsBytesSync());
    s.ownUnit = 'الوحدة التجريبية';
    final y = s.addYear(2026);
    final folders = <ArchiveFolder>[];
    for (var sec = 0; sec < 2; sec++) {
      final section = s.addSection(y.id, 'قسم $sec');
      for (var i = 0; i < 3; i++) {
        folders.add(s.addFolder(section.id, 'اضبارة $sec-$i', '${sec + 1}/${i + 1}'));
      }
    }
    var n = 0;
    final counts = <String, int>{};

    Future<void> check(String at) async {
      await s.save(); // الصور تنتقل لمكانها وقت الحفظ
      final seen = <String>{};
      final sep = Platform.pathSeparator;
      final inZips = <String, Set<String>>{};
      for (final d in s.docs) {
        final f = s.folderOf(d);
        for (final p in d.pages) {
          expect(await s.pageExists(p), isTrue, reason: '$at: صورة ناقصة $p');
          expect(seen.add(p), isTrue, reason: '$at: صورتين بنفس المسار $p');
          if (d.isDeleted) {
            expect(p, startsWith('${s.trashDir}$sep'), reason: '$at: المحذوفة بالسلة');
          } else if (d.status == DocStatus.pending) {
            expect(p, startsWith('${s.pendingDir}$sep'), reason: '$at: الجديدة بمجلد نيكسا');
          } else {
            expect(p, startsWith('${s.photosZipOf(d)}${ArchiveStore.zipMark}'), reason: '$at: الصورة $p مو بـ zip اضبارتها ${f.name}');
            final (z, e) = ArchiveStore.splitZipRef(p);
            inZips.putIfAbsent(z, () => {}).add(e);
          }
        }
      }
      // كل zip بالاضابير: بيه بالضبط صور كتبه (ماكو زايد ولا ناقص)
      for (final f in s.folders) {
        final fd = Directory('${root.path}$sep${s.folderPath(f)}');
        if (!fd.existsSync()) continue;
        for (final e in fd.listSync().whereType<File>()) {
          final name = e.uri.pathSegments.last;
          if (!ArchiveStore.photosZipPattern.hasMatch(name)) continue;
          final rel = '${s.folderPath(f)}$sep$name';
          final names = {for (final x in await ZipBox.list(e)) x.name};
          expect(names, inZips[rel] ?? <String>{}, reason: '$at: محتوى $rel');
        }
      }
      for (final f in s.folders) {
        final ap = s.approvedOf(f);
        for (var i = 1; i < ap.length; i++) {
          expect(ap[i].approvedAt!.isAfter(ap[i - 1].approvedAt!) || ap[i].approvedAt == ap[i - 1].approvedAt, isTrue, reason: '$at: التسلسل');
        }
        for (var i = 0; i < ap.length; i++) {
          expect(s.seqOf(ap[i]), i + 1);
        }
      }
      for (final sec in s.sections) {
        for (final k in DocKind.values) {
          final want = s.docs.where((d) => !d.isDeleted && d.status == DocStatus.approved && d.kind == k && s.sectionOf(s.folderOf(d)).id == sec.id).length;
          expect(sectionBookRows(s, sec, k).length - 1, want, reason: '$at: سجل أرقام ${sec.name} ${k.name}');
        }
      }
    }

    ArchiveDoc? pick(bool Function(ArchiveDoc) w) {
      final l = s.docs.where(w).toList();
      return l.isEmpty ? null : l[rnd.nextInt(l.length)];
    }

    for (var step = 0; step < 400; step++) {
      final op = rnd.nextInt(10);
      String name;
      switch (op) {
        case 0 || 1 || 2:
          name = 'إضافة';
          final f = folders[rnd.nextInt(folders.length)];
          final kind = rnd.nextBool() ? DocKind.outgoing : DocKind.incoming;
          n++;
          await s.addDoc(f, kind, [page, if (rnd.nextInt(4) == 0) page],
              number: '$n', fileRef: f.number, date: '2026/${1 + n % 12}/${1 + n % 27}', subject: 'موضوع $n', unit: kind == DocKind.incoming ? 'جهة ${n % 5}' : '');
        case 3 || 4:
          name = 'اعتماد';
          final d = pick((d) => !d.isDeleted && d.status != DocStatus.approved && s.missingFields(d).isEmpty);
          if (d != null) s.approve(d);
        case 5:
          name = 'نقل';
          final d = pick((d) => !d.isDeleted);
          if (d != null) {
            final to = folders[rnd.nextInt(folders.length)];
            await s.updateDoc(d, folder: to, fileRef: to.number);
          }
        case 6:
          name = 'تغيير رقم';
          final d = pick((d) => !d.isDeleted);
          if (d != null) {
            n++;
            await s.updateDoc(d, number: '$n');
            // ومرات الصنف والنوع يتغيرون: الصورة تنتقل لـ zip نوعها وصنفها
            if (rnd.nextInt(3) == 0) s.setGrade(d, ArchiveStore.grades[rnd.nextInt(3)]);
            if (rnd.nextInt(4) == 0) await s.updateDoc(d, kind: d.kind == DocKind.outgoing ? DocKind.incoming : DocKind.outgoing);
          }
        case 7:
          name = 'حذف/استرجاع/تراجع';
          final d = pick((d) => true);
          if (d != null) {
            if (d.isDeleted) {
              s.restore(d);
            } else if (rnd.nextBool() && d.status == DocStatus.approved) {
              s.unapprove(d);
            } else {
              s.trash(d);
            }
          }
        case 8:
          name = 'تعديل اضبارة';
          final f = folders[rnd.nextInt(folders.length)];
          await s.renameFolder(f, 'اضبارة معدلة $step', f.number);
        default:
          name = 'حذف نهائي';
          final d = pick((d) => d.isDeleted);
          if (d != null) await s.purge(only: d);
      }
      counts[name] = (counts[name] ?? 0) + 1;
      if (step % 25 == 24) await check('خطوة ${step + 1} ($name)');
    }
    await check('النهاية');

    // الحفظ والفتح من جديد: نفس الوثائق والحالات والصور والتسلسل
    await s.save();
    final again = await ArchiveStore.open(root);
    expect(again.docs.length, s.docs.length);
    for (final d in s.docs) {
      final e = again.docs.firstWhere((x) => x.id == d.id);
      expect(e.status, d.status);
      expect(e.pages, d.pages);
      expect(e.folderId, d.folderId);
      expect(e.isDeleted, d.isDeleted);
    }
    for (final f in s.folders) {
      expect(again.approvedOf(again.folders.firstWhere((x) => x.id == f.id)).map((d) => d.id).toList(), s.approvedOf(f).map((d) => d.id).toList());
    }
    s = again;
    // السجلات تنكتب لكل اضبارة بدون خطأ
    for (final f in s.folders) {
      await writeRegisters(s, f);
    }
    // ignore: avoid_print
    print('عمليات: $counts • وثائق ${s.docs.length}');
    expect(s.docs.where((d) => d.status == DocStatus.approved).length, greaterThan(20));
  });
}
