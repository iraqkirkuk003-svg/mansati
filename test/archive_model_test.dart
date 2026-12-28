@Timeout(Duration(minutes: 12))
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_store.dart';

import 'helpers/layout_check.dart';

/// فحص بطريقة ثانية: «نموذج» بسيط بالذاكرة يعرف شنو لازم يكون (صور كل كتاب بالترتيب)، وعمليات
/// عشوائية متداخلة بترتيب ما يتوقعه أحد (إضافة، مرفق، اعتماد، تراجع، رقم، نوع، صنف، نقل لاضبارة
/// أو قسم ثاني، اسم اضبارة وقسم، حذف واسترجاع، إعادة فتح وسط الشغل). بعد كل كم خطوة: شكل المجلدات
/// بالضبط، وكل صورة بايتاتها نفس النموذج، وماكو صورة زايدة ولا ناقصة. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  for (final seed in [11, 29, 47]) {
    test('عمليات عشوائية (بذرة $seed): النموذج والقرص يتطابقون بكل خطوة', () async {
      final tmp = Directory.systemTemp.createTempSync('model$seed');
      final rnd = Random(seed);
      var s = await ArchiveStore.open(Directory('${tmp.path}${sep}root'));
      s.ownUnit = 'الفوج التجريبي لواء التجربة قيادة فرقة التجربة';
      await attachCoverTemplate(s, 'واجهة.docx', File('assets/templates/cover.docx').readAsBytesSync());
      final y = s.addYear(2026);
      final secIds = [for (final n in ['الإدارة', 'الحسابات', 'الأفراد']) s.addSection(y.id, n).id];
      var fn = 0;
      for (final id in secIds) {
        for (var i = 0; i < 2; i++) {
          fn++;
          s.addFolder(id, const ['التعاميم', 'الإجازات', 'الرواتب', 'السلف', 'النقل', 'التعيين'][fn - 1], '${secIds.indexOf(id) + 1}/$fn');
        }
      }
      // النموذج: معرّف الكتاب ← بايتات صوره بالترتيب
      final want = <String, List<List<int>>>{};
      var pn = 0, subj = 0;
      File pic() {
        final b = [pn % 251, (pn ~/ 251) % 251, 7, 9, pn % 13];
        pn++;
        return File('${tmp.path}${sep}p$pn.jpg')..writeAsBytesSync(b);
      }

      // موضوع فريد بحروف (مو أرقام: «١» جزء من «١٢» بالبحث)
      String code(int n) {
        const l = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';
        var t = '';
        do {
          t = l[n % l.length] + t;
          n ~/= l.length;
        } while (n > 0);
        return t;
      }

      ArchiveDoc? any({bool live = true}) {
        final l = s.docs.where((d) => !live || !d.isDeleted).toList();
        return l.isEmpty ? null : l[rnd.nextInt(l.length)];
      }

      ArchiveFolder folder() => s.folders[rnd.nextInt(s.folders.length)];

      Future<void> verify(String step) async {
        await writeAll(s);
        await checkLayout(s, step);
        for (final d in s.docs) {
          final w = want[d.id]!;
          expect(d.pages.length, w.length, reason: '$step: عدد صور ${d.subject}');
          for (var i = 0; i < w.length; i++) {
            expect(await s.pageBytes(d.pages[i]), w[i], reason: '$step: صورة ${i + 1} لـ ${d.subject}');
          }
        }
        // ماكو بقايا: مكان نيكسا الوسطي فارغ بعد الحفظ
        final moving = Directory('${s.root.path}$sep.nexa_archive${sep}moving');
        expect(!moving.existsSync() || moving.listSync(recursive: true).whereType<File>().isEmpty, isTrue, reason: '$step: بقايا نقل');
      }

      for (var step = 0; step < 70; step++) {
        final op = rnd.nextInt(14);
        final at = 'خطوة $step (عملية $op)';
        switch (op) {
          case 0 || 1 || 2:
            final pics = [for (var i = 0; i < 1 + rnd.nextInt(3); i++) pic()];
            final kind = rnd.nextBool() ? DocKind.outgoing : DocKind.incoming;
            subj++;
            final d = await s.addDoc(folder(), kind, pics,
                number: '${1 + rnd.nextInt(30)}', date: '2026/12/${1 + rnd.nextInt(28)}', subject: 'كتابنا ${code(subj)} ختام', unit: kind == DocKind.incoming ? 'جهة ${rnd.nextInt(3)}' : '');
            want[d.id] = [for (final f in pics) f.readAsBytesSync()];
            if (rnd.nextInt(3) > 0) s.approve(d);
          case 3:
            final d = any();
            if (d == null) break;
            final f = pic();
            await s.addAttachments(d, [f]);
            want[d.id]!.add(f.readAsBytesSync());
          case 4:
            final d = any();
            if (d != null && d.status != DocStatus.approved) s.approve(d);
          case 5:
            final d = any();
            if (d != null && d.status == DocStatus.approved) s.unapprove(d);
          case 6:
            final d = any();
            // رقم ما يتكرر بالقصد وأحياناً يتكرر (الاسم «(2)»)
            if (d != null) await s.updateDoc(d, number: '${1 + rnd.nextInt(30)}');
          case 7:
            final d = any();
            if (d != null) await s.updateDoc(d, kind: d.kind == DocKind.outgoing ? DocKind.incoming : DocKind.outgoing, unit: 'جهة 9');
          case 8:
            final d = any();
            if (d != null) s.setGrade(d, ['أ', 'ب', 'ج'][rnd.nextInt(3)]);
          case 9:
            final d = any();
            if (d != null) await s.updateDoc(d, folder: folder());
          case 10:
            final d = any();
            if (d != null && rnd.nextBool()) {
              s.trash(d);
            } else {
              final t = s.docs.where((x) => x.isDeleted).toList();
              if (t.isNotEmpty) s.restore(t[rnd.nextInt(t.length)]);
            }
          case 11:
            final f = folder();
            await s.renameFolder(f, '${f.name.split(' (').first} (${rnd.nextInt(9)})', f.number);
          case 12:
            final sec = s.sections[rnd.nextInt(s.sections.length)];
            await s.renameSection(sec, '${sec.name.split(' ').first} ${rnd.nextInt(9)}');
          default:
            // إعادة فتح وسط الشغل (بعد حفظ)
            await s.save();
            s = await ArchiveStore.open(s.root);
        }
        if (step % 7 == 6) await verify(at);
      }
      await verify('النهاية');
      final again = await ArchiveStore.open(s.root);
      await checkLayout(again, 'إعادة فتح أخيرة');
      expect(await again.cleanOrphans(), 0, reason: 'ماكو صورة بدون كتاب');
    });
  }
}
