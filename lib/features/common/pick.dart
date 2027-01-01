import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_text.dart' show arabicKey;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/cancel.dart';
import '../../core/errors.dart';
import '../../core/temp_files.dart';
import '../../core/work/background_work.dart';
import 'pick_files.dart' show debugPickFiles;
import 'search_box.dart';
import 'task_hub.dart';

export 'task_hub.dart' show TaskHub, appMessengerKey, appNavigatorKey, messengerOf;

String _wanted(Set<FileKind> kinds) => [for (final k in FileKind.values) if (kinds.contains(k)) k.examples].join('، ');

/// لماذا لم يُقبل الملف، وما الذي يُختار بدله.
Future<void> _explainWrong(BuildContext context, List<StoredFile> wrong, Set<FileKind> kinds, int ok) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(wrong.length == 1 ? 'هذا الملف لا يناسب الأداة' : '${counted(wrong.length, 'ملف')} لا تناسب الأداة'),
        content: SingleChildScrollView(
          child: Text(
            [
              for (final f in wrong.take(5)) '• ${prettyName(f.name)}: ${f.kind == FileKind.unknown ? 'نوع غير معروف' : f.kind.label}',
              if (wrong.length > 5) 'و${counted(wrong.length - 5, 'ملف')} غيرها',
              '',
              'هذه الأداة تعمل على: ${_wanted(kinds)}.',
              if (ok > 0) 'تكمل الآن بالملفات المناسبة (${counted(ok, 'ملف', gen: true)}).',
            ].join('\n'),
            style: const TextStyle(height: 1.7),
          ),
        ),
        actions: [TextButton(key: const Key('pick_wrong_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );

/// اختيار ملفات: من الجهاز (تنضاف نسخة لنيكسا) أو من ملفات نيكسا نفسها.
Future<List<StoredFile>> pickStoredFiles(
  BuildContext context, {
  Set<FileKind>? kinds,
  bool multiple = true,
  String title = 'اختر الملفات',
}) async {
  final store0 = await FileStore.instance();
  final inStore = store0.files.where((f) => kinds == null || kinds.contains(f.kind)).length;
  final imagesOnly = kinds != null && kinds.length == 1 && kinds.first == FileKind.image;
  final android = !kIsWeb && Platform.isAndroid;
  final videosOnly = kinds != null && kinds.length == 1 && kinds.first == FileKind.video;
  if (!context.mounted) return [];
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          // المطلوب واضح قبل الاختيار: لا يختار المستخدم ملفاً لا تعمل عليه الأداة
          if (kinds != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('المطلوب: ${_wanted(kinds)}', key: const Key('pick_wanted'), textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.bodySmall?.copyWith(height: 1.6)),
            ),
          if (imagesOnly && android)
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('الكاميرا'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
          if ((imagesOnly || videosOnly) && android)
            ListTile(
              leading: Icon(videosOnly ? Icons.video_library_rounded : Icons.photo_library_rounded),
              title: Text(videosOnly ? 'المعرض (الفيديوهات فقط)' : 'المعرض'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: Text((imagesOnly || videosOnly) && android ? 'من ملفات الجهاز' : 'من الجهاز'),
            // مدير ملفات الهاتف يرجع بملف واحد من أول ضغطة: الأكثر بضغطة مطولة
            subtitle: Text('أي مجلد، التنزيلات، واتساب…${android && multiple ? '\nلأكثر من ملف: اضغط مطولاً على الأول ثم اختر الباقي' : ''}'),
            onTap: () => Navigator.pop(ctx, 'device'),
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_rounded),
            title: const Text('من ملفاتي في نيكسا'),
            subtitle: Text(inStore == 0 ? 'لا توجد ملفات مناسبة محفوظة بعد' : countAr(inStore, one: 'ملف واحد مناسب', two: 'ملفان مناسبان', few: 'ملفات مناسبة', many: 'ملفاً مناسباً')),
            key: const Key('pick_store'),
            enabled: inStore > 0,
            onTap: () => Navigator.pop(ctx, 'store'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return [];
  final store = store0;

  if (source == 'camera' || source == 'gallery') {
    try {
      final picker = ImagePicker();
      if (videosOnly) {
        // من مساره مباشرة: الفيديو الكبير لا يُحمَّل بالذاكرة
        final vs = multiple ? await picker.pickMultiVideo() : [if (await picker.pickVideo(source: ImageSource.gallery) case final x?) x];
        return [for (final x in vs) await store.addAny(x.name, File(x.path))];
      }
      final xs = source == 'camera'
          ? [if (await picker.pickImage(source: ImageSource.camera, imageQuality: 95) case final x?) x]
          : (multiple ? await picker.pickMultiImage(imageQuality: 95) : [if (await picker.pickImage(source: ImageSource.gallery) case final x?) x]);
      return [for (final x in xs) await store.add(x.name, await x.readAsBytes())];
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر جلب ${videosOnly ? 'الفيديو' : 'الصورة'}: ${friendlyError(e)}')));
      }
      return [];
    }
  }

  if (source == 'device') {
    final picked = await FilePicker.pickFiles(dialogTitle: title);
    final out = <StoredFile>[];
    for (final pf in picked) {
      // من مساره إذا كان متاحاً: الكبير (فيديو، PDF ضخم) يُنسخ بدون تحميله بالذاكرة
      final path = pf.path ?? '';
      final local = path.isNotEmpty && await File(path).exists();
      out.add(local ? await store.addAny(pf.name, File(path)) : await store.add(pf.name, await pf.readAsBytes()));
      if (!multiple) break;
    }
    final filtered = kinds == null ? out : out.where((f) => kinds.contains(f.kind)).toList();
    final wrong = [for (final f in out) if (!filtered.contains(f)) f];
    if (wrong.isNotEmpty) {
      // غير المناسب لا يبقى نسخة زائدة في «ملفاتي» (ملفك الأصلي في الجهاز لا يُلمس)
      for (final f in wrong) {
        await store.remove(f);
      }
      if (context.mounted) await _explainWrong(context, wrong, kinds!, filtered.length);
    }
    return filtered;
  }

  final files = store.files.where((f) => kinds == null || kinds.contains(f.kind)).toList();
  if (!context.mounted) return [];
  if (files.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('لا توجد ملفات مناسبة في نيكسا بعد')));
    return [];
  }
  final selected = <StoredFile>{};
  final find = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
      final q = arabicKey(find.text), shown = q.isEmpty ? files : [for (final f in files) if (arabicKey(f.name).contains(q)) f];
      final all = shown.isNotEmpty && shown.every(selected.contains);
      return AlertDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        content: SizedBox(
          width: 460,
          height: math.min(560, MediaQuery.sizeOf(ctx).height * 0.62),
          child: Column(children: [
            if (files.length > 6)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SearchBox(compact: true, fieldKey: const Key('pick_search'), controller: find, hint: 'ابحث باسم الملف', count: q.isEmpty ? null : '${shown.length}', onChanged: (_) => setD(() {})),
              ),
            if (multiple && shown.length > 1)
              CheckboxListTile(
                key: const Key('pick_all'),
                dense: true,
                value: all,
                title: Text(q.isEmpty ? 'تحديد الكل' : 'تحديد نتائج البحث', style: const TextStyle(fontWeight: FontWeight.w700)),
                onChanged: (_) => setD(() => all ? selected.removeAll(shown) : selected.addAll(shown)),
              ),
            Expanded(
              child: shown.isEmpty
                  ? const Center(child: Text('لا يوجد ملف بهذا الاسم'))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final f = shown[i];
                        return CheckboxListTile(
                          value: selected.contains(f),
                          key: Key('pick_${f.id}'),
                          secondary: multiple && selected.contains(f)
                              ? CircleAvatar(radius: 14, child: Text('${selected.toList().indexOf(f) + 1}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)))
                              : Icon(f.kind.icon, color: f.kind.color),
                          title: Text(prettyName(f.name), maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${f.kind.label} · ${formatSize(f.size)}'),
                          onChanged: (v) => setD(() {
                            if (!multiple) selected.clear();
                            v == true ? selected.add(f) : selected.remove(f);
                          }),
                        );
                      },
                    ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('pick_ok'),
            onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, true),
            child: Text(selected.length < 2 ? 'اختيار' : 'اختيار (${selected.length})'),
          ),
        ],
      );
    }),
  );
  disposeSoon(find);
  // بترتيب الاختيار (الدمج يعتمد عليه)، مو بترتيب القائمة
  return ok == true ? selected.toList() : [];
}

/// يتخلص من خانة كتابة استُعملت في نافذة أُغلقت الآن. النافذة تبقى مرسومة لحظات أثناء الإغلاق،
/// والتخلص الفوري كان يسبب خطأ لأن الخانة ما زالت معروضة.
void disposeSoon(TextEditingController c) => Timer(const Duration(seconds: 1), c.dispose);

/// اسم الملف بدون الامتداد.
String baseName(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? name : name.substring(0, i);
}

/// اسم النسخة المعدّلة بلا امتداد: «كشف (معدّل)»، وتعديل المعدّل «كشف (معدّل 2)» لا «(معدّل) (معدّل)».
String editedName(String name, {String word = 'معدّل'}) {
  final base = baseName(name), m = RegExp('^(.*) \\($word(?: (\\d+))?\\)\$').firstMatch(base);
  return m == null ? '$base ($word)' : '${m[1]} ($word ${(int.tryParse(m[2] ?? '') ?? 1) + 1})';
}

/// نافذة انتظار بسيطة أثناء شغل طويل.
Future<T?> runWithProgress<T>(BuildContext context, String message, Future<T> Function() job, {ValueNotifier<String>? status}) async {
  // نافذة الانتظار تُغلق هي نفسها عند الانتهاء، ولو فُتحت فوقها نافذة أخرى (إغلاق «الأعلى» كان يغلق الأخرى ويُبقيها معلّقة)
  final nav = Navigator.of(context, rootNavigator: true);
  final wait = DialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: nav.context),
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(child: status == null ? Text(message) : ValueListenableBuilder<String>(valueListenable: status, builder: (_, v, __) => Text(v, style: const TextStyle(height: 1.5)))),
        ]),
      ),
    ),
  );
  void done() {
    if (!wait.isActive || !nav.mounted) return;
    wait.isCurrent ? nav.pop() : nav.removeRoute(wait);
  }

  unawaited(nav.push(wait));
  await BackgroundWork.start(message);
  try {
    try {
      return await job();
    } finally {
      await BackgroundWork.stop();
    }
  } catch (e) {
    done();
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('حدث خطأ'),
          content: Text(friendlyError(e)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    return null;
  } finally {
    done();
  }
}

/// المستخدم ضغط "إلغاء" بنافذة التقدّم.
class TaskCancelled implements CancelSignal {
  @override
  String toString() => 'أُلغيت العملية';
}

/// تقدّم عملية طويلة: النسبة والنص، وطلب الإلغاء.
class ProgressTask {
  final value = ValueNotifier<double?>(null);
  final text = ValueNotifier<String>('');
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  VoidCallback? _onCancel;

  /// [done] من [total] + سطر يوضح شنو يصير هسه.
  void update(int done, int total, [String? what]) {
    value.value = total <= 0 ? null : (done / total).clamp(0.0, 1.0);
    if (what != null) text.value = what;
  }

  /// نسبة مباشرة (0..1).
  void fraction(double f, [String? what]) {
    value.value = f.clamp(0.0, 1.0);
    if (what != null) text.value = what;
  }

  /// إلغاء: العملية تنتهي هسه (والخطوة الي بنصها توكف بأول فحص وناتجها ينرمى).
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _onCancel?.call();
  }

  /// ينادى بين الخطوات: إذا المستخدم ألغى يوقف الشغل هنا.
  void check() {
    if (_cancelled) throw TaskCancelled();
  }
}

final _cancelMark = Object();

/// مثل [runWithProgress] بس بشريط تقدّم ونسبة وزر إلغاء وزر «بالخلفية».
/// الشغل يحدّث التقدم بـ task.update وينادي task.check بين الخطوات.
/// - الإلغاء فوري: البطاقة تنسكر بنفس اللحظة ويرجع null (الخطوة الي بنصها ناتجها ينرمى).
/// - «بالخلفية»: البطاقة تنسكر والشغل يكمل، وتگدر تروح لأي قسم؛ شريط صغير بأسفل البرنامج يبين النسبة.
Future<T?> runTask<T>(BuildContext context, String message, Future<T> Function(ProgressTask task) job,
    {String cancelLabel = 'إلغاء', bool quietCancel = false, bool allowBackground = true}) async {
  final task = ProgressTask();
  final cancelGate = Completer<Object>();
  task._onCancel = () {
    if (!cancelGate.isCompleted) cancelGate.complete(_cancelMark);
  };
  // البطاقة المفتوحة هسه (نافذتها بالضبط): السكر يشيل هاي النافذة نفسها حتى لو مو فوق،
  // وخبر سكر نافذة قديمة (يوصل متأخر بعد الأنيميشن) ما يأثر على بطاقة انفتحت بعدها.
  NavigatorState? dialogNav;
  Route<void>? card;
  late final HubTask hub;

  void close() {
    final r = card;
    card = null;
    if (r == null) return;
    try {
      if (r.isActive) dialogNav?.removeRoute(r);
    } catch (_) {}
  }

  void toBackground() {
    hub.background = true;
    TaskHub.instance.changed();
    close();
    appMessengerKey.currentState?.showSnackBar(const SnackBar(
        content: Text('تكتمل العملية في الخلفية: يمكنك العمل في أي قسم، وتظهر النسبة في الشريط السفلي. اضغط عليه لتعود البطاقة.')));
  }

  void showCard(BuildContext ctx) {
    if (card != null || !ctx.mounted) return;
    dialogNav = Navigator.of(ctx, rootNavigator: true);
    final route = DialogRoute<void>(
      context: ctx,
      barrierDismissible: false,
      builder: (dctx) => PopScope(
        canPop: false,
        // زر الرجوع مثل «بالخلفية»: لا يوقف الشغل ولا يبقى بلا أثر
        onPopInvokedWithResult: (did, _) {
          if (!did && allowBackground) toBackground();
        },
        child: AlertDialog(
          title: Text(message),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ValueListenableBuilder<double?>(
              valueListenable: task.value,
              builder: (_, v, __) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                LinearProgressIndicator(value: v, minHeight: 6, borderRadius: BorderRadius.circular(4)),
                const SizedBox(height: 6),
                Text(v == null ? 'جارٍ العمل...' : '${(v * 100).round()}٪', textAlign: TextAlign.center),
              ]),
            ),
            ValueListenableBuilder<String>(
              valueListenable: task.text,
              builder: (_, t, __) => t.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(t, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ),
            ),
          ]),
          actions: [
            if (allowBackground)
              TextButton.icon(
                key: const Key('task_background'),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('بالخلفية'),
                onPressed: toBackground,
              ),
            TextButton(
              key: const Key('task_cancel'),
              onPressed: () {
                // الإيقاف فوري: البطاقة تنسكر بنفس الضغطة (الشغل يوقف وراها)
                task.cancel();
                close();
              },
              child: Text(cancelLabel),
            ),
          ],
        ),
      ),
    );
    card = route;
    dialogNav!.push(route).whenComplete(() {
      if (identical(card, route)) card = null;
    });
  }

  hub = HubTask(message, task.value, task.text, task.cancel, () {
    final c = appNavigatorKey.currentContext;
    if (c == null) return;
    hub.background = false;
    TaskHub.instance.changed();
    showCard(c);
  });
  TaskHub.instance.add(hub);
  showCard(context);

  // يكمل بالخلفية (إشعار بالنسبة) لو طلعت من البرنامج أو طفت الشاشة
  void notify() => BackgroundWork.update(task.value.value, [if (task.value.value != null) '${(task.value.value! * 100).round()}٪', task.text.value].where((e) => e.isNotEmpty).join(' • '));
  task.value.addListener(notify);
  task.text.addListener(notify);
  await BackgroundWork.start(message);
  Future<T>? running;
  try {
    final Object? r;
    try {
      running = job(task);
      r = await Future.any<Object?>([running, cancelGate.future]);
    } finally {
      task.value.removeListener(notify);
      task.text.removeListener(notify);
      await BackgroundWork.stop();
    }
    if (identical(r, _cancelMark)) throw TaskCancelled();
    final bg = hub.background;
    close();
    TaskHub.instance.remove(hub);
    if (bg) TaskHub.instance.markBackgroundDone();
    return r as T;
  } on TaskCancelled {
    // الخطوة الي بنصها تكمل لحد أول فحص؛ خطأها أو ناتجها ينرمى
    running?.ignore();
    close();
    TaskHub.instance.remove(hub);
    if (!quietCancel) {
      appMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text('أُلغيت العملية، ولم يتغيّر شيء.')));
    }
    return null;
  } catch (e) {
    close();
    TaskHub.instance.remove(hub);
    final c = liveContext(context);
    if (c != null && c.mounted) {
      await showDialog<void>(
        context: c,
        builder: (ctx) => AlertDialog(
          title: Text(hub.background ? 'حدث خطأ: $message' : 'حدث خطأ'),
          content: Text(friendlyError(e)),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    return null;
  }
  // ملاحظة: ما نسوي dispose للـ ValueNotifier لأن النافذة ممكن بعدها تتسكر (أنيميشن) وتسمعهم.
}

/// حزمة يختارها المستخدم من نافذة الملفات: اسمها، وقراءتها إلى القرص. إلغاء = null.
Future<({String name, Future<File> Function() file})?> pickPackage(String title, {List<String>? ext}) async {
  final o = debugPickFiles;
  if (o != null) {
    final p = (await o(title))?.firstOrNull;
    return p == null ? null : (name: p.split(RegExp(r'[\\/]')).last, file: () async => File(p));
  }
  final p = (ext == null
          ? await FilePicker.pickFiles(dialogTitle: title)
          : await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ext, dialogTitle: title))
      .firstOrNull;
  return p == null ? null : (name: p.name, file: () => pickedToFile(p));
}

/// ملف مختار على القرص: من مساره إذا كان متاحاً، وإلا نسخة مؤقتة ([dropSendFile] يحذف المؤقتة فقط).
Future<File> pickedToFile(PlatformFile p) async {
  final path = p.path ?? '';
  if (path.isNotEmpty && await File(path).exists()) return File(path);
  return writeSendFile('picked.zip', await p.readAsBytes());
}
