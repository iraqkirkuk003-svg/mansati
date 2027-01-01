import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart';

import '../test/helpers/crawl.dart';

/// الأرشفة وفيها شغل حقيقي (سنتان، أقسام، أضابير، كتب معتمدة وغير معتمدة ومكررة، وحدات): كل زر وقائمة وشاشة فرعية.
/// كل البيانات وهمية.
void main() {
  Crawler.setUp();
  tearDown(ArchiveCtx.close);
  final sep = Platform.pathSeparator;
  for (final (tag, size, direct) in const [('هاتف', Size(412, 915), false), ('لابتوب', Size(1366, 768), false), ('هاتف2', Size(412, 915), true)]) {
    testWidgets('الأرشفة بعمل حقيقي ($tag)', timeout: const Timeout(Duration(minutes: 35)), (t) async {
      final root = [Directory.systemTemp.createTempSync('sweep_arch').path, 'الأرشفة والترحيل'].join(sep);
      final c = Crawler(t, tag);
      await c.start(size, prefs: {'archive_root': root}, before: () async {
        final s = (await ArchiveCtx.open(root)).store;
        for (final year in const [2025, 2026]) {
          final y = s.addYear(year);
          final a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'الميرة');
          final folders = [s.addFolder(a.id, 'التعاميم التجريبية', '45/2'), s.addFolder(a.id, 'الإجازات للمراتب', '٢/١٩/١'), s.addFolder(b.id, 'التجهيزات', '٣/١٠٥')];
          var n = 0;
          File page() {
            final src = File('test/fixtures/photos/${n % 2 == 0 ? 'cat' : 'coffee'}.jpg');
            return src.copySync('${Directory.systemTemp.createTempSync('pg').path}${sep}p${n++}.jpg');
          }

          for (final f in folders) {
            for (var i = 0; i < 4; i++) {
              final out = i.isEven;
              final d = await s.addDoc(f, out ? DocKind.outgoing : DocKind.incoming, [page(), if (i == 0) page()],
                  number: '${810 + i ~/ 3 * 3}', date: '$year/12/0${i + 1}', subject: 'كتاب تجريبي ${i + 1}', unit: 'وحدة تجريبية ${i ~/ 2 + 1}', fileRef: f.number, doubts: i == 3 ? {'number'} : null);
              if (i < 2) s.approve(d);
            }
          }
        }
        await s.save();
      });
      if (direct) {
        final x = ArchiveCtx.current!, f = x.store.folders.last;
        await c.page('إضبارة بعمل', () => FolderScreen(ctx: x, folder: f), limit: 1200);
        final left = x.store.docs.where((d) => !d.isDeleted).toList();
        // الزاحف قد يحذف كل الوثائق أو يتراجع عن إضافتها
        if (left.isNotEmpty) await c.page('وثيقة بعمل', () => DocScreen(ctx: x, doc: left.first), limit: 1500);
      } else {
        await c.page('الأرشفة بعمل', () => const ArchiveScreen(), limit: 1500);
      }
      c.report();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
      await c.drain();
    });
  }
}
