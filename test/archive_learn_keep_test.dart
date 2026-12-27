import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// الي يتعلمه البرنامج ما يضيع: كلمات المواضيع المعتمدة، كلمات الصنف، شلون تنكتب وحدتي، الجهات ورموزها.
/// يبقى بعد السكر والفتح، يرجع من نسخة نيكسا إذا انمسح ملف البيانات، وينتقل ويه الأرشيف لجهاز ثاني. بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sep = Platform.pathSeparator;
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
  });

  void learned(ArchiveStore s, String at) {
    expect(s.vocab, containsAll(['تعميم', 'الدوام']), reason: '$at: كلمات المواضيع المعتمدة');
    expect(s.gradeWords.values, contains('ب'), reason: '$at: كلمة الصنف');
    expect(s.ownCodes, contains('ف مش٢ ل مش٣٧'), reason: '$at: شلون تنكتب وحدتي');
    expect(s.units.map((u) => u.name), contains('اللواء التجريبي'), reason: '$at: الجهة');
    expect(s.units.firstWhere((u) => u.name == 'اللواء التجريبي').codes, contains('ل ت'), reason: '$at: رمز الجهة');
  }

  test('التعلم ينحفظ: بعد الفتح، من نسخة نيكسا، وبالنقل لجهاز ثاني', () async {
    final tmp = Directory.systemTemp.createTempSync('learn');
    SharedPreferences.setMockInitialValues({});
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}mirror');
    final root = '${tmp.path}${sep}الأرشفة والترحيل';
    var c = await ArchiveCtx.open(root);
    var s = c.store;
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    s.ownUnit = 'الفوج التجريبي الأول';
    s.addUnit('اللواء التجريبي', ['ل ت']);
    s.learnOwnCode('ف مش٢ ل مش٣٧');
    s.learnGrade('سري للغاية', 'ب');
    final d = await s.addDoc(f, DocKind.incoming, const [], number: '7', date: '2026/12/01', subject: 'تعميم الدوام الرسمي', unit: 'اللواء التجريبي');
    s.approve(d);
    await c.commit(registers: [f]);
    learned(s, 'بنفس الجلسة');
    await c.mirror.now();
    await c.mirror.stop();
    // ١) سكر وفتح
    ArchiveCtx.close();
    c = await ArchiveCtx.open(root);
    s = c.store;
    learned(s, 'بعد الفتح');
    await c.mirror.now();
    await c.mirror.stop();
    // ٢) ملف البيانات انمسح من الجهاز: يرجع من نسخة نيكسا ويه كل التعلم
    ArchiveCtx.close();
    File('$root$sep.nexa_archive${sep}archive.json').deleteSync();
    c = await ArchiveCtx.open(root);
    s = c.store;
    expect(s.docs.length, 1, reason: 'البيانات رجعت');
    learned(s, 'بعد الاسترجاع من نسخة نيكسا');
    await c.mirror.stop();
    // ٣) النقل لجهاز ثاني (حزمة ← دمج بأرشيف فارغ)
    final pkg = await exportArchiveZip(s);
    final other = await ArchiveStore.open(Directory('${tmp.path}${sep}جهاز ثاني'));
    await mergeArchiveZip(other, pkg);
    await other.save();
    learned(other, 'بالجهاز الثاني');
    learned(await ArchiveStore.open(other.root), 'بالجهاز الثاني بعد الفتح');
  });
}
