import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/boot.dart';

/// فتح البرنامج: لا نافذة فارغة. خطوة ثانوية معلّقة لا توقف الفتح، والضرورية تُعرض باسمها مع إعادة المحاولة.
void main() {
  Widget app() => const Directionality(textDirection: TextDirection.rtl, child: Text('البرنامج'));

  testWidgets('خطوة ثانوية لا تنتهي أو تفشل: يظهر الانتظار باسمها ثم يُفتح البرنامج بدونها', (t) async {
    final never = Completer<void>();
    await t.pumpWidget(BootScreen(app: app, steps: [
      BootStep('قارئ', () => never.future, limit: const Duration(seconds: 3)),
      BootStep('فاشلة', () async => throw StateError('خطأ')),
      BootStep('الإعدادات', () async {}, must: true),
    ]));
    expect(find.byType(Text), findsNothing, reason: 'بلا وميض في الفتح السريع');
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('قارئ'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('البرنامج'), findsOneWidget);
  });

  testWidgets('خطوة ضرورية معلّقة: السبب وزر إعادة المحاولة، وما نجح لا يُعاد', (t) async {
    var first = 0, tries = 0;
    await t.pumpWidget(BootScreen(app: app, steps: [
      BootStep('أولى', () async => first++),
      BootStep('الإعدادات', () => ++tries == 1 ? Completer<void>().future : Future.value(), limit: const Duration(seconds: 2), must: true),
    ]));
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.textContaining('توقف الفتح عند: الإعدادات'), findsOneWidget);
    await t.tap(find.byKey(const Key('boot_retry')));
    await t.pump();
    await t.pump();
    expect(find.text('البرنامج'), findsOneWidget);
    expect((first, tries), (1, 2));
  });

  testWidgets('خطأ في بناء البرنامج نفسه يُعرض ولا تبقى الشاشة فارغة', (t) async {
    await t.pumpWidget(BootScreen(app: () => throw StateError('إعداد غير مفهوم'), steps: const []));
    await t.pump();
    expect(find.byKey(const Key('boot_error')), findsOneWidget);
    expect(find.textContaining('إعداد غير مفهوم'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
