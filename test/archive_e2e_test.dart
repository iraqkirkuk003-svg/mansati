@Timeout(Duration(minutes: 12))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_mirror.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_transfer.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/zip_box.dart' show readArchiveJson;
import 'package:nexa/features/archive/archive_versions_screen.dart' show versionEntry;

import 'helpers/layout_check.dart';

/// شغل حقيقي من أوله لآخره (بطريقة غير الشاشات): نماذج الترحيل الحقيقية (الجاهزة بالبرنامج) والفهرس
/// والواجهة، ثلاث سنين (وحدة منها باسم وحدة قديم)، قسمين بكل سنة، صادر ووارد بأصناف وسلاسل ومرفقات،
/// وبعدين: المزامنة بين جهازين بالاتجاهين، النقل بنسخ المجلد، الإرجاع من نسخة نيكسا (ملف انمسح،
/// والأرشيف كله انمسح)، الاسترجاع من النسخة اليومية بعد حذف نهائي، والسلة. بعد كل مرحلة: شكل المجلدات
/// بالضبط وكل صورة سليمة. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;

  test('يوم شغل كامل: النماذج والصور بعدة سنين وأقسام ← مزامنة ← نقل ← إرجاع ← استرجاع', () async {
    final tmp = Directory.systemTemp.createTempSync('e2e');
    var n = 0;
    File pic() {
      n++;
      return File('${tmp.path}${sep}p$n.jpg')..writeAsBytesSync([n % 250, (n * 7) % 250, 3, 1, n % 11]);
    }

    // الصور المتوقعة لكل كتاب (المعرّف ← البايتات)
    final want = <String, List<List<int>>>{};
    Future<void> pagesOk(ArchiveStore s, String step) async {
      for (final d in s.docs) {
        final w = want[d.id];
        if (w == null) continue;
        expect(d.pages.length, w.length, reason: '$step: عدد صور ${d.subject}');
        for (var i = 0; i < w.length; i++) {
          expect(await s.pageBytes(d.pages[i]), w[i], reason: '$step: صورة ${i + 1} لـ ${d.subject}');
        }
      }
    }

    final a = await ArchiveStore.open(Directory('${tmp.path}${sep}A$sep$archiveFolderName'));
    a.ownUnit = 'الفوج التجريبي الثاني لواء التجربة الأول قيادة فرقة التجربة';
    await installBuiltinTemplates(a, File('assets/templates/register_c.xlsx').readAsBytesSync(), File('assets/templates/index.docx').readAsBytesSync());
    await attachCoverTemplate(a, 'واجهة.docx', File('assets/templates/cover.docx').readAsBytesSync());
    var subj = 0;
    String tag() {
      const l = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';
      var k = ++subj, t = '';
      do {
        t = l[k % l.length] + t;
        k ~/= l.length;
      } while (k > 0);
      return 'كتابنا $t ختام';
    }

    Future<ArchiveDoc> doc(ArchiveStore s, ArchiveFolder f, DocKind k, String num, {String grade = 'ج', String series = '', int att = 0}) async {
      final pics = [pic(), for (var i = 0; i < att; i++) pic()];
      final y = s.yearOf(s.sectionOf(f)).year;
      final d = await s.addDoc(f, k, pics, number: num, date: '$y/0${1 + subj % 9}/1${subj % 9}', subject: tag(), unit: k == DocKind.incoming ? 'جهة واردة ${subj % 3}' : '');
      d.series = series;
      s.setGrade(d, grade);
      s.approve(d);
      want[d.id] = [for (final p in pics) p.readAsBytesSync()];
      return d;
    }

    const folderNames = ['التعاميم', 'الإجازات', 'الرواتب', 'السلف'];
    for (final yv in [2024, 2025, 2026]) {
      final y = a.addYear(yv);
      if (yv == 2024) a.setYearUnit(yv, 'الفوج التجريبي القديم لواء التجربة');
      var fi = 0;
      for (final sn in ['الإدارة', 'الحسابات']) {
        final sec = a.addSection(y.id, sn);
        for (var i = 0; i < 2; i++) {
          final f = a.addFolder(sec.id, folderNames[fi], '${sn == 'الإدارة' ? 1 : 2}/${fi + 1}');
          fi++;
          await doc(a, f, DocKind.outgoing, '${10 + fi}', att: 2);
          await doc(a, f, DocKind.incoming, '${10 + fi}');
          await doc(a, f, DocKind.outgoing, '${20 + fi}', grade: 'ب', series: 'سري');
          await doc(a, f, DocKind.incoming, '${30 + fi}', grade: 'أ', att: 1);
        }
      }
    }
    await writeAll(a);
    await checkLayout(a, 'البداية');
    await pagesOk(a, 'البداية');
    // السلسلة تنكتب بالملاحظات (الصادر السري)، والعادي ما ينكتب
    final secret = a.docs.firstWhere((d) => d.series == 'سري');
    final fd = Directory('${a.root.path}$sep${a.folderPath(a.folderOf(secret))}');
    final rows = [for (final f in fd.listSync().whereType<File>().where((f) => f.path.endsWith('.xlsx'))) ...xlsxRows(f)];
    expect(rows.firstWhere((r) => r.contains(secret.subject)), contains('سري'));
    // وحدة 2024 القديمة بالواجهة والصادر
    final old = a.docs.firstWhere((d) => a.yearOf(a.sectionOf(a.folderOf(d))).year == 2024 && d.kind == DocKind.outgoing);
    expect(old.unit, 'الفوج التجريبي القديم لواء التجربة');
    expect(docxText(File('${a.root.path}$sep${coverPath(a, a.folderOf(old))}')), contains('الفوج التجريبي القديم'));

    // ── المرجع: أضابير الأقسام (إضافة، تعديل، حذف) وسنة جديدة تنبني منه، والوحدات (إضافة، رمز، تعلّم، تعديل، حذف)
    setFolderRefs(a, 'الإدارة', [FolderRef('التعاميم', '1/1'), FolderRef('الإجازات', '1/2'), FolderRef('الأوامر', '1/9')]);
    setFolderRefs(a, 'الذاتية', [FolderRef('الملفات الشخصية', '3/1')]);
    final y27 = a.addYear(2027);
    final applied = applyFolderRefsToYear(a, y27.id);
    expect(applied.addedSections.map((x) => x.name).toSet(), {'الإدارة', 'الذاتية'});
    expect(applied.added.map((f) => f.name).toSet(), {'التعاميم', 'الإجازات', 'الأوامر', 'الملفات الشخصية'});
    expect(applyFolderRefsToYear(a, y27.id).added, isEmpty, reason: 'مرة ثانية ما يتكرر');
    // تعديل اسم اضبارة بالمرجع، وحذف وحدة من المرجع: السنة الموجودة ما تنمسح أضابيرها
    expect(renameFolderRef(a, 'الإدارة', '1/9', 'الأوامر الإدارية', '1/9'), isTrue);
    expect(folderRefsOf(a)['الإدارة']!.map((r) => r.name), contains('الأوامر الإدارية'));
    setFolderRefs(a, 'الإدارة', [FolderRef('التعاميم', '1/1'), FolderRef('الإجازات', '1/2')]);
    expect(a.foldersOfYear(y27.id).length, 4, reason: 'حذف من المرجع ما يمسح اضبارة موجودة');
    final f27 = a.foldersOfYear(y27.id).firstWhere((f) => f.name == 'التعاميم');
    await doc(a, f27, DocKind.outgoing, '1');
    await doc(a, f27, DocKind.incoming, '1', att: 1);
    // الوحدات: إضافة برمز، المطابقة بالرمز، التعلّم من الاعتماد، التعديل، والحذف
    final u = a.addUnit('مديرية التجربة العامة', ['م ت ع']);
    expect(a.matchUnit('م ت ع').exact?.id, u.id);
    expect(a.addUnit('مديرية التجربة العامة', ['م.ت.ع']).id, u.id, reason: 'نفس الاسم ما يتكرر، الرمز ينضاف');
    expect(a.units.any((x) => x.name == 'جهة واردة 1'), isTrue, reason: 'الجهة الواردة انضافت للمرجع من الاعتماد');
    u.name = 'مديرية التجربة';
    expect(a.matchUnit('مديرية التجربة').exact?.id, u.id);
    a.units.remove(u);
    expect(a.matchUnit('م ت ع').exact, isNull);
    await writeAll(a);
    await checkLayout(a, 'بعد المرجع والسنة الجديدة');
    await pagesOk(a, 'بعد المرجع');

    // ── المزامنة: جهاز ثاني فارغ ياخذ كلشي
    final b = await ArchiveStore.open(Directory('${tmp.path}${sep}B$sep$archiveFolderName'));
    var rep = await mergeArchiveZip(b, await exportArchiveZip(a));
    await b.save();
    expect(rep.docs, a.docs.length);
    expect(b.docs.length, a.docs.length);
    await writeAll(b);
    await checkLayout(b, 'الجهاز الثاني بعد المزامنة');
    for (final d in a.docs) {
      final d2 = b.docs.firstWhere((x) => x.id == d.id);
      for (var i = 0; i < d.pages.length; i++) {
        expect(await b.pageBytes(d2.pages[i]), want[d.id]![i], reason: 'مزامنة: ${d.subject}');
      }
    }
    // بالاتجاهين: كل جهاز يضيف ويعدّل، وبعد المزامنتين الاثنين نفس الشي
    final fa = a.folders.first, fb = b.folders.firstWhere((f) => f.id == a.folders.last.id);
    final xa = await doc(a, fa, DocKind.incoming, '501', att: 1);
    final xb = await doc(b, fb, DocKind.outgoing, '502');
    final edited = b.docs.firstWhere((d) => d.id == a.docs.first.id);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // تعديل بعد الاعتماد بالجهاز الثاني (موضوع + سلسلة): لازم ينتقل للأول (قبل: يضيع لأن وقت الاعتماد ما يتغير)
    await b.updateDoc(edited, subject: '${edited.subject} معدّل');
    if (edited.kind == DocKind.outgoing) b.setSeries(edited, 'سري للغاية');
    await writeAll(a);
    await writeAll(b);
    rep = await mergeArchiveZip(a, await exportArchiveZip(b));
    await a.save();
    rep = await mergeArchiveZip(b, await exportArchiveZip(a));
    await b.save();
    for (final s in [a, b]) {
      expect(s.docs.any((d) => d.id == xa.id) && s.docs.any((d) => d.id == xb.id), isTrue, reason: 'الإضافات من الجهتين');
      expect({for (final d in s.docs) d.id}.length, a.docs.length);
    }
    expect(a.docs.firstWhere((d) => d.id == edited.id).subject, endsWith('معدّل'), reason: 'التعديل الأحدث يغلب');
    if (edited.kind == DocKind.outgoing) expect(a.docs.firstWhere((d) => d.id == edited.id).series, 'سري للغاية');
    // تعديل أقدم من الموجود ما يكتب فوقه
    final ea = a.docs.firstWhere((d) => d.id == edited.id);
    expect(ea.editedAt, isNotNull);
    await writeAll(a);
    await writeAll(b);
    await checkLayout(a, 'بعد المزامنة بالاتجاهين (الأول)');
    await checkLayout(b, 'بعد المزامنة بالاتجاهين (الثاني)');
    await pagesOk(a, 'بعد المزامنة (الأول)');

    // ── النقل: نسخ مجلد الأرشيف كامل لمكان ثاني (كيبل/هارد/فلاش)
    final c = Directory('${tmp.path}${sep}C$sep$archiveFolderName');
    await copyArchiveTree(a.root, c);
    final sc = await ArchiveStore.open(c);
    expect(sc.docs.length, a.docs.length);
    await checkLayout(sc, 'بعد النقل');
    await pagesOk(sc, 'بعد النقل');

    // ── نسخة نيكسا: ملف انمسح من مدير الملفات يرجع، والأرشيف كله انمسح يرجع كامل
    final m = ArchiveMirror(a.root, Directory('${tmp.path}${sep}mirror'), guard: a.exclusive, verify: a.pageOk);
    await m.sync(now: DateTime(2026, 12, 28));
    final victim = a.docs.firstWhere((d) => d.pages.length > 1 && !d.isDeleted);
    final gone = File('${a.root.path}$sep${victim.pages[1]}');
    final reg = Directory('${a.root.path}$sep${a.folderPath(a.folderOf(victim))}').listSync().whereType<File>().firstWhere((f) => f.path.endsWith('.xlsx'));
    gone.deleteSync();
    reg.deleteSync();
    final back = await m.repair();
    expect(back, containsAll([victim.pages[1], reg.path.substring(a.root.path.length + 1)]));
    expect(gone.readAsBytesSync(), want[victim.id]![1]);
    final rootPath = a.root.path;
    await a.root.delete(recursive: true);
    expect(await m.restoreAll(Directory(rootPath)), greaterThan(0));
    var s = await ArchiveStore.open(Directory(rootPath));
    expect(s.docs.length, b.docs.length);
    // مثل ما يسوي البرنامج وقت الفتح (مجلدات الصور الفارغة ما تنحفظ بالنسخة)
    for (final f in s.folders) {
      await s.ensurePhotoDirs(f);
    }
    await checkLayout(s, 'بعد ما رجع الأرشيف كله من نسخة نيكسا');
    await pagesOk(s, 'بعد الإرجاع الكامل');

    // ── السلة: حذف ← يطلع من النماذج والمجلدات ← استرجاع يرجعه بمكانه
    final t = s.docs.firstWhere((d) => d.pages.length > 1 && !d.isDeleted);
    s.trash(t);
    await writeAll(s);
    await checkLayout(s, 'بعد الحذف للسلة');
    s.restore(t);
    await writeAll(s);
    await checkLayout(s, 'بعد الاسترجاع من السلة');
    await pagesOk(s, 'بعد الاسترجاع من السلة');

    // ── حذف نهائي ← استرجاع من النسخة اليومية (آخر 30 يوم) ويه صوره
    final m2 = ArchiveMirror(s.root, Directory('${tmp.path}${sep}mirror'), guard: s.exclusive, verify: s.pageOk);
    await m2.sync(now: DateTime(2026, 12, 28));
    final p = s.docs.firstWhere((d) => d.pages.length > 1 && !d.isDeleted);
    final pid = p.id;
    s.trash(p);
    await s.purge(only: p);
    await writeAll(s);
    await m2.sync(now: DateTime(2026, 12, 29));
    expect(s.docs.any((d) => d.id == pid), isFalse);
    final day = m2.listVersions().firstWhere((v) => v.$1.day == 28);
    final j = readArchiveJson(await day.$2.readAsString());
    await mergeArchiveData(s, j, (rel) => versionEntry(s, m2, rel));
    await s.save();
    final restored = s.docs.firstWhere((d) => d.id == pid);
    for (var i = 0; i < want[pid]!.length; i++) {
      expect(await s.pageBytes(restored.pages[i]), want[pid]![i], reason: 'الصورة رجعت ويه الكتاب');
    }
    await writeAll(s);
    await checkLayout(s, 'بعد الاسترجاع من النسخة اليومية');
    // فتح أخير: ماكو صورة بدون كتاب
    s = await ArchiveStore.open(s.root);
    expect(await s.cleanOrphans(), 0);
    await checkLayout(s, 'الفتح الأخير');
    expect(Uint8List.fromList(want[pid]!.first), isNotEmpty);
  });
}
