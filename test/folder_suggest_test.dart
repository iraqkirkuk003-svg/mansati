import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/folder_suggest.dart';
import 'package:nexa/core/archive/manual_doc.dart';

/// اقتراح الإضبارة من الموضوع: من اسمها، ومما حفظه المستخدم قبلاً (يتعلم)، ولا اقتراح بلا شبه. بيانات وهمية.
void main() {
  test('الاسم، ثم التعلم من الكتب المرحّلة في سنة سابقة، والمحذوف لا يُحسب', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('sug'));
    final y26 = s.addYear(2026), y27 = s.addYear(2027);
    for (final y in [y26, y27]) {
      final a = s.addSection(y.id, 'الإدارة'), m = s.addSection(y.id, 'الميرة');
      s.addFolder(a.id, 'نقل وتعيين الضباط', '1/2/1');
      s.addFolder(a.id, 'نقل وتعيين المراتب', '1/2/2');
      s.addFolder(a.id, 'الاجازات للمراتب', '1/19/2');
      s.addFolder(m.id, 'العامة', '4/7');
    }
    List<String> near(String subject) => [for (final f in suggestFolders(s, y27.id, subject: subject, kind: DocKind.incoming)) f.number];
    expect(near('نقل المراتب وتعيينهم').first, '1/2/2');
    expect(near('اجازات المراتب لشهر كانون').first, '1/19/2');
    expect(near('صيانة المولدات الكهربائية'), isEmpty, reason: 'لا شبه: لا اقتراح');
    final f = s.folderByNumber(y26.id, '4/7')!;
    final d = await addManualDoc(s, f, DocKind.incoming, number: '1', date: '2026/12/01', subject: 'صيانة المولدات الكهربائية للسرايا', unit: 'اللواء التجريبي');
    expect(near('صيانة المولدات الكهربائية'), ['4/7'], reason: 'تعلّم من كتاب السنة السابقة، والاقتراح إضبارة هذه السنة');
    expect(suggestFolders(s, y27.id, subject: 'صيانة المولدات الكهربائية').single, s.folderByNumber(y27.id, '4/7'));
    s.trash(d.doc);
    expect(near('صيانة المولدات الكهربائية'), isEmpty);
    expect(near(''), isEmpty);
  });

  test('أرشيف بلا أضابير بعد: تعليمات القارئ تعرف السنة والوحدة، والكتاب بلا رقم يبقى مجهولاً', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('sug0'));
    s.ownUnit = 'الفوج التجريبي الأول';
    final y = s.addYear(2027);
    expect(aiInstructions(s, DocKind.incoming, null, year: y.id), contains('OUR UNIT: الفوج التجريبي الأول'));
    final r = aiToResult(s, parseAiRead('{"number":"5","date":"2027/01/02","subject":"طلب","sender":"فوج آخر"}')!, DocKind.incoming, null);
    expect((r.fileRef, r.doubts.contains('fileRef')), ('', true));
  });
}
