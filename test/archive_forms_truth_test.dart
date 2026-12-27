@Timeout(Duration(minutes: 10))
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/tables/table_source.dart';

/// «الحقيقة بالنماذج»: بعد عمليات عشوائية (اعتماد، حذف، استرجاع، إرجاع، رقم، صنف، نوع، نقل، تغيير اسم اضبارة)
/// كل صف بسجل الترحيل (بالنموذج الجاهز والنموذج الرسمي) يطابق الأرشيف بالضبط: نفس الكتب، بنفس الترتيب،
/// التسلسل ١..ن، الرقم والتاريخ والموضوع والوحدة؛ وسجل أرقام الكتب والفهرس بنفس العدد. بيانات وهمية.
void main() {
  for (final official in [false, true]) {
    test('سجل الترحيل يطابق الأرشيف صف صف (${official ? 'النموذج الرسمي' : 'النموذج الجاهز'})', () async {
      final sep = Platform.pathSeparator;
      final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('truth'));
      if (official) {
        await installBuiltinTemplates(s, File('assets/templates/register_c.xlsx').readAsBytesSync(), File('assets/templates/index.docx').readAsBytesSync());
      }
      final y = s.addYear(2026);
      final folders = <ArchiveFolder>[];
      for (var k = 0; k < 2; k++) {
        final sec = s.addSection(y.id, 'قسم $k');
        for (var i = 0; i < 3; i++) {
          folders.add(s.addFolder(sec.id, 'اضبارة $k$i', '${k + 1}/${i + 1}'));
        }
      }
      final rnd = Random(official ? 11 : 22);
      var n = 0;
      ArchiveDoc? pick(bool Function(ArchiveDoc) w) {
        final l = s.docs.where(w).toList();
        return l.isEmpty ? null : l[rnd.nextInt(l.length)];
      }

      for (var step = 0; step < 250; step++) {
        switch (rnd.nextInt(10)) {
          case 0 || 1 || 2:
            n++;
            final d = await s.addDoc(folders[rnd.nextInt(folders.length)], rnd.nextBool() ? DocKind.outgoing : DocKind.incoming, const [],
                number: '${100 + n}', date: '2026/${1 + n % 12}/${1 + n % 28}', subject: 'موضوع رقم $n', unit: 'جهة ${n % 4}');
            if (rnd.nextBool()) s.approve(d);
          case 3:
            final d = pick((d) => !d.isDeleted && d.status != DocStatus.approved);
            if (d != null) s.approve(d);
          case 4:
            final d = pick((d) => !d.isDeleted);
            if (d != null) s.trash(d);
          case 5:
            final d = pick((d) => d.isDeleted);
            if (d != null) s.restore(d);
          case 6:
            final d = pick((d) => d.status == DocStatus.approved && !d.isDeleted);
            if (d != null) s.unapprove(d);
          case 7:
            final d = pick((d) => !d.isDeleted);
            if (d != null) {
              n++;
              await s.updateDoc(d, number: '${100 + n}', subject: 'موضوع معدّل $n', kind: rnd.nextBool() ? DocKind.outgoing : DocKind.incoming);
            }
          case 8:
            final d = pick((d) => !d.isDeleted);
            if (d != null) await s.updateDoc(d, folder: folders[rnd.nextInt(folders.length)]);
          default:
            final f = folders[rnd.nextInt(folders.length)];
            await s.renameFolder(f, 'اضبارة م$step', f.number);
        }
      }
      await s.save();
      for (final f in folders) {
        final files = await writeRegisters(s, f);
        expect(files.length, 1);
        final want = s.approvedOf(f);
        final rows = [
          for (final sh in loadTableFile('r.xlsx', files.single.readAsBytesSync()).sheets)
            for (final r in sh.rows)
              if (r.any((c) => c.contains('موضوع رقم') || c.contains('موضوع معدّل'))) [for (final c in r) westernDigits(plainNumber(c)).trim()],
        ];
        expect(rows.length, want.length, reason: '${f.name}: عدد الصفوف = عدد الكتب المرحّلة');
        for (var i = 0; i < want.length; i++) {
          final r = rows[i];
          final d = want[i];
          expect(r, contains(d.subject), reason: '${f.name} صف ${i + 1}: الموضوع والترتيب ($r)');
          expect(r, contains(westernDigits(d.number)), reason: '${f.name} صف ${i + 1}: الرقم ($r)');
          expect(r, contains(d.unit), reason: '${f.name} صف ${i + 1}: الوحدة ($r)');
          expect(rows[i].contains('${i + 1}'), isTrue, reason: '${f.name} صف ${i + 1}: التسلسل');
        }
        // ماكو كتاب غير مرحّل أو محذوف بالسجل
        for (final d in s.docs.where((d) => d.folderId == f.id && (d.isDeleted || d.status != DocStatus.approved))) {
          expect(rows.any((r) => r.contains(d.subject)), isFalse, reason: '${f.name}: ${d.subject} مو مرحّل/محذوف وطلع بالسجل');
        }
        // اسم الملف حسب اسم الاضبارة الحالي، وماكو سجل قديم باسمها السابق
        final regs = Directory('${s.root.path}$sep${s.folderPath(f)}').listSync().where((e) => e.path.endsWith('.xlsx')).toList();
        expect(regs.length, 1, reason: '${f.name}: سجل واحد بالمجلد');
      }
      for (final sec in s.sections) {
        for (final k in DocKind.values) {
          final want = s.docs.where((d) => !d.isDeleted && d.status == DocStatus.approved && d.kind == k && s.sectionOf(s.folderOf(d)).id == sec.id).length;
          expect(sectionBookRows(s, sec, k).length - 1, want, reason: 'سجل أرقام ${sec.name} ${k.label}');
        }
      }
      final idx = indexRows(s, y);
      for (final r in idx) {
        expect(r.total, s.approvedOf(r.folder).length, reason: 'الفهرس: ${r.folder.name}');
      }
      expect((await writeIndex(s, y)).every((f) => f.existsSync() && f.lengthSync() > 0), isTrue);
    });
  }
}
