import 'package:flutter/material.dart';

/// مفاتيح عامة: أي شاشة تگدر تعرض رسالة أو نافذة حتى لو الشاشة الي بدت العملية انسكرت.
final appNavigatorKey = GlobalKey<NavigatorState>();
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// رسائل الشاشة، وإن أُغلقت قبل انتهاء العمل (رجوع أثناء الحفظ) تظهر الرسالة فوق الشاشة الحالية بدل أن تضيع أو توقف البرنامج.
ScaffoldMessengerState? messengerOf(BuildContext? context) =>
    context != null && context.mounted ? ScaffoldMessenger.maybeOf(context) : appMessengerKey.currentState;

/// سياق حي للعرض: سياق الشاشة إذا بعدها مفتوحة، وإلا سياق البرنامج.
BuildContext? liveContext(BuildContext context) => context.mounted ? context : appNavigatorKey.currentContext;

/// عملية طويلة شغالة (تحويل، ترجمة، تعبئة…): عنوانها وتقدّمها، وهل هي بالخلفية.
class HubTask {
  HubTask(this.title, this.value, this.text, this.cancel, this.reopen);
  final String title;
  final ValueNotifier<double?> value;
  final ValueNotifier<String> text;

  /// يلغي فوراً (البطاقة تنسكر بنفس اللحظة)
  final VoidCallback cancel;

  /// يرجّع بطاقة التقدّم
  final VoidCallback reopen;
  bool background = false;
}

/// العمليات الشغالة. الي بالخلفية تبين بشريط صغير جوه البرنامج بكل الأقسام.
class TaskHub extends ChangeNotifier {
  TaskHub._();
  static final instance = TaskHub._();

  final List<HubTask> _tasks = [];
  List<HubTask> get tasks => List.unmodifiable(_tasks);
  List<HubTask> get background => [for (final t in _tasks) if (t.background) t];

  void add(HubTask t) {
    _tasks.add(t);
    notifyListeners();
  }

  void remove(HubTask t) {
    _tasks.remove(t);
    notifyListeners();
  }

  void changed() => notifyListeners();

  DateTime? _bgDoneAt;

  /// عملية بالخلفية خلصت هسه: النتيجة تنحفظ وتطلع رسالة «عرض» بدل ما تنفتح نافذة فوك شغلك.
  void markBackgroundDone() => _bgDoneAt = DateTime.now();

  /// يرجع true مرة وحدة إذا آخر عملية خلصت بالخلفية (خلال ثواني).
  bool takeBackgroundDone() {
    final t = _bgDoneAt;
    _bgDoneAt = null;
    return t != null && DateTime.now().difference(t).inSeconds < 5;
  }
}

/// الشريط الصغير بأسفل البرنامج: كل عملية بالخلفية بنسبتها، تضغط عليها ترجع البطاقة، و✕ يلغيها.
class BackgroundTasksBar extends StatelessWidget {
  const BackgroundTasksBar({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: TaskHub.instance,
        builder: (context, _) {
          final bg = TaskHub.instance.background;
          if (bg.isEmpty) return const SizedBox.shrink();
          final cs = Theme.of(context).colorScheme;
          // صغير بزاوية (يمين بالعربي) فوك شريط الأقسام، حتى ما يغطي الأزرار
          return Align(
            alignment: AlignmentDirectional.bottomStart,
            child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 84),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final t in bg)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Material(
                    key: ValueKey(t),
                    color: cs.secondaryContainer,
                    elevation: 4,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      key: const Key('bg_task'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: t.reopen,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 8),
                        child: ListenableBuilder(
                          listenable: Listenable.merge([t.value, t.text]),
                          builder: (context, _) {
                            final v = t.value.value;
                            return Row(children: [
                              SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(value: v, strokeWidth: 3),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                  Text('${t.title}${v == null ? '' : '  ${(v * 100).round()}٪'}',
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.w600)),
                                  if (t.text.value.isNotEmpty)
                                    Text(t.text.value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSecondaryContainer, fontSize: 12)),
                                ]),
                              ),
                              IconButton(
                                key: const Key('bg_task_cancel'),
                                // بلا tooltip: الشريط فوك الشاشات (ماكو Overlay فوكه)
                                icon: Icon(Icons.close_rounded, color: cs.onSecondaryContainer, semanticLabel: 'إلغاء'),
                                onPressed: t.cancel,
                              ),
                            ]);
                          },
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
            ),
            ),
          );
        },
      );
}
