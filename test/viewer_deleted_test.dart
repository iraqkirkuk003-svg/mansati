import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/errors.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/features/reader/reader_screen.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'helpers/fake_paths.dart';

/// ملف حُذف وهو مفتوح في القارئ (تراجع عن العملية التي أنشأته): رسالة واضحة، ولا أوامر على ملف غير موجود.
void main() {
  testWidgets('حذف الملف المفتوح', (t) async {
    PathProviderPlatform.instance = FakePaths(Directory.systemTemp.createTempSync('gone').path);
    final (store, f) = (await t.runAsync(() async {
      final s = await FileStore.instance();
      return (s, await s.add('ملاحظة.txt', File('test/fixtures/matrix_source.txt').readAsBytesSync()));
    }))!;
    await t.pumpWidget(MaterialApp(home: ViewerScreen(file: f)));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    expect(find.byKey(const Key('viewer_print')), findsOneWidget);
    expect(find.byTooltip('مشاركة'), findsOneWidget);
    await t.runAsync(() => store.remove(f));
    await t.pump();
    expect(find.textContaining('لم يعد الملف موجوداً'), findsOneWidget);
    expect(find.byKey(const Key('viewer_print')), findsNothing);
    expect(find.byTooltip('مشاركة'), findsNothing);
    expect(t.takeException(), isNull);
  });

  test('أخطاء PDF بلا نص برمجي', () {
    expect(friendlyError(Exception('x: FPDF_ERR_FILE: 2')), contains('غير موجود'));
    for (final s in ['PdfException: Failed to load PDF document (FPDF_ERR_FILE: 2).', 'PdfException: Failed (FPDF_ERR_FORMAT: 3).', 'PdfException: FPDF_ERR_PASSWORD']) {
      expect(friendlyError(s), isNot(contains('Pdf')));
    }
  });
}
