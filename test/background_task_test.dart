import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/common/pick.dart';
import 'package:nexa/features/common/task_hub.dart';

/// بطاقة التقدّم: الإلغاء يسكرها فوراً حتى لو الخطوة الحالية بعدها شغالة،
/// و«بالخلفية» تخلي العملية تكمل وتگدر تروح لقسم ثاني (شريط صغير بالنسبة، تضغطه ترجع البطاقة).
void main() {
  Widget app(void Function(BuildContext) onRun) => MaterialApp(
        navigatorKey: appNavigatorKey,
        scaffoldMessengerKey: appMessengerKey,
        builder: (context, child) => Stack(children: [
          Positioned.fill(child: child!),
          const Positioned(left: 0, right: 0, bottom: 0, child: BackgroundTasksBar()),
        ]),
        home: Builder(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('المحوّل')),
            body: Center(child: FilledButton(key: const Key('run'), onPressed: () => onRun(context), child: const Text('حوّل'))),
          ),
        ),
      );

  testWidgets('الإلغاء فوري: البطاقة تنسكر بنفس اللحظة والخطوة الطويلة ناتجها ينرمى', (t) async {
    final step = Completer<String>(); // خطوة ذكاء طويلة ما خلصت
    Future<String?>? result;
    var after = false;
    await t.pumpWidget(app((ctx) {
      result = runTask<String>(ctx, 'جارٍ التحويل...', (task) async {
        task.fraction(0.1, 'قراءة الصفحة 1 من 23 بالذكاء');
        final r = await step.future;
        task.check();
        after = true;
        return r;
      });
    }));
    await t.tap(find.byKey(const Key('run')));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('قراءة الصفحة 1 من 23 بالذكاء'), findsOneWidget);

    await t.tap(find.byKey(const Key('task_cancel')));
    await t.pump(); // نفس اللحظة
    await t.pump(const Duration(milliseconds: 400)); // أنيميشن السكر
    expect(find.byType(AlertDialog), findsNothing, reason: 'ما ننتظر الخطوة تخلص');
    expect(await result, isNull);
    expect(TaskHub.instance.tasks, isEmpty);
    expect(find.text('أُلغيت العملية، ولم يتغيّر شيء.'), findsOneWidget);

    // الخطوة خلصت بعدين: ناتجها ما يوصل لشي وما يطلع خطأ
    step.complete('ناتج');
    await t.pump();
    expect(after, isFalse);
    await _drain(t);
  });

  testWidgets('«بالخلفية»: تروح لقسم ثاني والعملية تكمل؛ الشريط يبين النسبة، ترجع البطاقة منه، وتلغي منه', (t) async {
    final step = Completer<String>();
    ProgressTask? task;
    Future<String?>? result;
    await t.pumpWidget(app((ctx) {
      result = runTask<String>(ctx, 'جارٍ التحويل...', (tk) async {
        task = tk;
        tk.fraction(0.25, 'قراءة الصفحة 6 من 23 بالذكاء');
        return step.future;
      });
    }));
    await t.tap(find.byKey(const Key('run')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('task_background')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const Key('bg_task')), findsOneWidget);
    expect(find.text('جارٍ التحويل...  25٪'), findsOneWidget);

    // قسم ثاني (شاشة جديدة) والشريط بعده يبين، والنسبة تتحدث
    appNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('الأرشفة'))));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('الأرشفة'), findsOneWidget);
    task!.fraction(0.5, 'قراءة الصفحة 12 من 23 بالذكاء');
    await t.pump();
    expect(find.text('جارٍ التحويل...  50٪'), findsOneWidget);
    expect(find.text('قراءة الصفحة 12 من 23 بالذكاء'), findsOneWidget);

    // تضغط الشريط: البطاقة ترجع (فوك القسم الثاني) والشريط يختفي
    await t.tap(find.byKey(const Key('bg_task')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byKey(const Key('bg_task')), findsNothing);

    // مرة ثانية بالخلفية، وتخلص: النتيجة ترجع، والتسليم يعرف إنها خلصت بالخلفية (رسالة «عرض» مو نافذة)
    await t.tap(find.byKey(const Key('task_background')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    step.complete('ملف.docx');
    expect(await result, 'ملف.docx');
    await t.pump();
    expect(find.byKey(const Key('bg_task')), findsNothing);
    expect(TaskHub.instance.takeBackgroundDone(), isTrue);
    expect(TaskHub.instance.takeBackgroundDone(), isFalse, reason: 'مرة وحدة بس');
    await _drain(t);
  });

  testWidgets('البطاقة ترجع بسرعة من الشريط (قبل ما يخلص سكر الأولى): «بالخلفية» و«إيقاف» يشتغلن كل مرة (مشكلة عباس 27 ديسمبر)', (t) async {
    final step = Completer<String>();
    Future<String?>? result;
    await t.pumpWidget(app((ctx) {
      result = runTask<String>(ctx, 'جارٍ تنزيل التحديث 0.3.92', cancelLabel: 'إيقاف', quietCancel: true, (tk) async {
        tk.fraction(1, '120.4 من 120.5 ميغابايت');
        return step.future;
      });
    }));
    await t.tap(find.byKey(const Key('run')));
    await t.pump(const Duration(milliseconds: 400));
    for (var round = 0; round < 3; round++) {
      await t.tap(find.byKey(const Key('task_background')));
      await t.pump(); // البطاقة بنص أنيميشن السكر
      await t.tap(find.byKey(const Key('bg_task'))); // يرجعها فوراً من الشريط
      await t.pump(const Duration(milliseconds: 500)); // خبر سكر الأولى يوصل متأخر
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'جولة $round: البطاقة رجعت');
    }
    // «بالخلفية» على البطاقة الراجعة يسكرها
    await t.tap(find.byKey(const Key('task_background')));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(AlertDialog), findsNothing, reason: '«بالخلفية» يشتغل');
    // ترجع، و«إيقاف» يسكرها بنفس الضغطة
    await t.tap(find.byKey(const Key('bg_task')));
    await t.pump();
    await t.tap(find.byKey(const Key('task_background')));
    await t.pump();
    await t.tap(find.byKey(const Key('bg_task')));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const Key('task_cancel')));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(AlertDialog), findsNothing, reason: '«إيقاف» يشتغل');
    expect(await result, isNull);
    expect(TaskHub.instance.tasks, isEmpty);
    step.complete('x');
    await _drain(t);
  });

  testWidgets('إلغاء من الشريط وانت بقسم ثاني', (t) async {
    final step = Completer<String>();
    Future<String?>? result;
    await t.pumpWidget(app((ctx) {
      result = runTask<String>(ctx, 'جارٍ الترجمة', (tk) async {
        tk.fraction(0.4, 'دفعة 4 من 10');
        return step.future;
      });
    }));
    await t.tap(find.byKey(const Key('run')));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const Key('task_background')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    appNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('القارئ'))));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const Key('bg_task_cancel')));
    await t.pump();
    expect(await result, isNull);
    await t.pump();
    expect(find.byKey(const Key('bg_task')), findsNothing);
    expect(find.text('القارئ'), findsOneWidget, reason: 'تبقى بالقسم الي انت بي');
    expect(TaskHub.instance.takeBackgroundDone(), isFalse);
    step.complete('x');
    await _drain(t);
  });
}

/// الرسائل (SnackBar) تطلع ورا بعض: نخليها تخلص كلها حتى ما يبقى مؤقت معلّق.
Future<void> _drain(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(seconds: 1));
  }
}
