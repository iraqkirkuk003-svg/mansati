import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// سجل الفتح: كل خطوة ومدتها، وأي خطأ غير متوقع أثناء العمل. ملف صغير بجانب الإعدادات (`startup.log`)
/// يبيّن سبب التعطل على جهاز المستخدم. لا يُكتب فيه أي محتوى من ملفاته.
class BootLog {
  static File? _f;
  static final _wait = <String>[];

  static Future<void> open(String version) async {
    try {
      final d = await getApplicationSupportDirectory().timeout(const Duration(seconds: 5));
      await d.create(recursive: true);
      final f = File('${d.path}${Platform.pathSeparator}startup.log');
      if (await f.exists() && await f.length() > 200 * 1024) await f.rename('${f.path}.old');
      _f = f;
      add('===== $version ${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    } catch (_) {}
  }

  static String get path => _f?.path ?? '';

  static void add(String line) {
    _wait.add('${DateTime.now().toIso8601String()} $line');
    final f = _f;
    if (f == null) return;
    try {
      f.writeAsStringSync('${_wait.join('\n')}\n', mode: FileMode.append);
      _wait.clear();
    } catch (_) {}
  }
}

/// خطوة من خطوات الفتح. [must] = لا يعمل البرنامج بدونها؛ غيرها إذا تأخر أو فشل يُكمل الفتح بدونه.
class BootStep {
  const BootStep(this.name, this.run, {this.limit = const Duration(seconds: 8), this.must = false});
  final String name;
  final Future<void> Function() run;
  final Duration limit;
  final bool must;
}

/// أول ما يُرسم: لا تبقى النافذة فارغة أبداً. يشغّل الخطوات ثم يعرض البرنامج؛ وإذا توقفت خطوة ضرورية
/// يعرض اسمها والسبب وزر إعادة المحاولة.
class BootScreen extends StatefulWidget {
  const BootScreen({super.key, required this.steps, required this.app, this.quiet = const Duration(milliseconds: 500)});
  final List<BootStep> steps;
  final Widget Function() app;

  /// الفتح السريع لا يعرض شيئاً (بلا وميض).
  final Duration quiet;

  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> {
  Widget? _app;
  String _step = '';
  String? _error;
  bool _show = false;
  Timer? _quiet;
  final _finished = <int>{};

  @override
  void initState() {
    super.initState();
    _quiet = Timer(widget.quiet, () {
      if (mounted) setState(() => _show = true);
    });
    _run();
  }

  @override
  void dispose() {
    _quiet?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    for (final (i, s) in widget.steps.indexed) {
      if (_finished.contains(i)) continue;
      if (mounted) setState(() => _step = s.name);
      final sw = Stopwatch()..start();
      try {
        await s.run().timeout(s.limit);
        BootLog.add('${s.name}: ${sw.elapsedMilliseconds}ms');
      } catch (e, st) {
        BootLog.add('${s.name}: تعثرت بعد ${sw.elapsedMilliseconds}ms: $e\n${'$st'.split('\n').take(8).join('\n')}');
        if (s.must) {
          if (mounted) setState(() => _error = e is TimeoutException ? 'تأخرت أكثر من ${s.limit.inSeconds} ثانية' : '$e');
          return;
        }
      }
      _finished.add(i);
    }
    try {
      final app = widget.app();
      BootLog.add('فُتح البرنامج');
      if (mounted) setState(() => _app = app);
    } catch (e, st) {
      BootLog.add('فتح البرنامج: $e\n${'$st'.split('\n').take(12).join('\n')}');
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) return app;
    const gold = Color(0xFFE9B949);
    final err = _error;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: ColoredBox(
        color: const Color(0xFF17191D),
        child: !_show && err == null
            ? const SizedBox.expand()
            : Theme(
                data: ThemeData(brightness: Brightness.dark, colorScheme: ColorScheme.fromSeed(seedColor: gold, brightness: Brightness.dark)),
                child: Material(
                  type: MaterialType.transparency,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text('NEXA نيكسا', style: TextStyle(color: gold, fontSize: 30, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 22),
                          if (err == null) ...[
                            const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3, color: gold)),
                            const SizedBox(height: 16),
                            Text('يُفتح البرنامج… ($_step)', key: const Key('boot_step'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.7)),
                          ] else ...[
                            Text('توقف الفتح عند: $_step', key: const Key('boot_error'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            Text(err, maxLines: 6, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.6)),
                            const SizedBox(height: 8),
                            Text('ملفاتك وأرشيفك في مكانها ولم تتغير.${BootLog.path.isEmpty ? '' : '\nالتفاصيل: ${BootLog.path}'}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, height: 1.6)),
                            const SizedBox(height: 18),
                            FilledButton(
                              key: const Key('boot_retry'),
                              onPressed: () {
                                setState(() => _error = null);
                                _run();
                              },
                              child: const Text('إعادة المحاولة'),
                            ),
                          ],
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// أي خطأ غير متوقع في النسخة المنشورة يُكتب في السجل بدل أن يضيع.
void watchErrors() {
  if (!kReleaseMode) return;
  final before = FlutterError.onError;
  FlutterError.onError = (d) {
    BootLog.add('خطأ عرض: ${d.exceptionAsString()}\n${'${d.stack}'.split('\n').take(8).join('\n')}');
    before?.call(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    BootLog.add('خطأ: $e\n${'$st'.split('\n').take(8).join('\n')}');
    return true;
  };
}

/// إغلاق فوري (قبل التحديث). على ويندوز: بلا تفريغ مكتبات الفيديو، فهي أحياناً تعلّق الإغلاق وتبقي نسخة قديمة في الخلفية.
void quitNow() {
  if (Platform.isWindows) Process.killPid(pid);
  exit(0);
}
