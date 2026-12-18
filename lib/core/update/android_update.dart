import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:path_provider/path_provider.dart';

/// تنزيل التحديث على الأندرويد بخدمة النظام (WorkManager + إشعار وخدمة أمامية):
/// - يكمل حتى لو طلعت من البرنامج أو انطفت الشاشة.
/// - إذا انقطع النت يعيد المحاولة ويكمل من حيث وقف.
/// - "إيقاف" = توقف مؤقت، والمرة الجاية يكمل نفس الملف (ما يعيد من الصفر).
/// - إذا الملف نازل كامل من قبل يرجعه مباشرة بدون تنزيل ثاني.

var _started = false;

/// تحديثات التنزيل: المكتبة تعطي مجرى يُسمع مرة وحدة بس، فنحوله لمجرى مشترك
/// (حتى "استئناف" والمحاولة الثانية تشتغل بدون خطأ "Stream has already been listened to").
Stream<TaskUpdate>? _updates;
Stream<TaskUpdate> _updatesOf(FileDownloader fd) => _updates ??= fd.updates.asBroadcastStream();

String _taskId(String version) => 'nexa-update-$version';

Future<File> _target(String version) async {
  final support = await getApplicationSupportDirectory();
  return File('${support.path}/updates/nexa-$version.apk');
}

/// ملف APK صالح (يبدي بـ PK) وبالحجم المتوقع إذا معروف.
Future<bool> _validApk(File f, [int expected = -1]) async {
  if (!await f.exists()) return false;
  final len = await f.length();
  if (len < 1024 || (expected > 0 && len != expected)) return false;
  final raf = await f.open();
  try {
    final h = await raf.read(2);
    return h.length == 2 && h[0] == 0x50 && h[1] == 0x4B;
  } finally {
    await raf.close();
  }
}

/// الملف إذا نازل كامل من قبل. إذا خلص التنزيل بالخلفية والبرنامج ما سمع (طلع من البرنامج وقتها)،
/// نعرفه من سجل التنزيلات أو من الملف نفسه.
Future<File?> completedAndroidUpdate(String version) async {
  final f = await _target(version);
  if (await f.exists() && await File('${f.path}.ok').exists()) return f;
  try {
    final fd = await _downloader(version);
    final rec = await fd.database.recordForId(_taskId(version));
    if (rec != null && rec.status == TaskStatus.complete) {
      final path = await rec.task.filePath();
      final file = File(path);
      if (await _validApk(file)) {
        await File('${file.path}.ok').writeAsString(version);
        return file;
      }
    }
  } catch (_) {}
  return null;
}

Future<FileDownloader> _downloader(String version) async {
  final fd = FileDownloader();
  // نسمع قبل start(): الأخبار الي صارت والبرنامج بالخلفية (مثل "خلص التنزيل") تنبعث وقت start
  _updatesOf(fd);
  if (!_started) {
    _started = true;
    await fd.configure(androidConfig: [(Config.runInForeground, Config.always)]);
    await fd.start();
  }
  fd.configureNotification(
    running: TaskNotification('تحديث نيكسا {progress}', 'جارٍ تنزيل الإصدار $version'),
    paused: TaskNotification('تحديث نيكسا', 'التنزيل متوقف مؤقتاً، افتح نيكسا للاستئناف'),
    complete: TaskNotification('تحديث نيكسا', 'اكتمل تنزيل الإصدار $version، افتح نيكسا للتثبيت'),
    error: TaskNotification('تحديث نيكسا', 'توقف التنزيل، افتح نيكسا للاستئناف'),
    progressBar: true,
  );
  return fd;
}

/// إذن الإشعارات (أندرويد 13+): حتى يظهر تقدّم التنزيل ويبقى شغال بالخلفية.
/// تنطلب من الواجهة قبل التنزيل، وإذا رفضها المستخدم التنزيل يشتغل عادي.
Future<void> requestUpdateNotificationPermission() async {
  try {
    final fd = FileDownloader();
    if (await fd.permissions.status(PermissionType.notifications) != PermissionStatus.granted) {
      await fd.permissions.request(PermissionType.notifications);
    }
  } catch (_) {}
}

/// ينزّل ويرجع الملف، أو null إذا انوگف بـ [cancelled] (يتوقف مؤقتاً ويكمل بعدين).
Future<File?> fetchAndroidUpdate(String version, String url,
    {void Function(int got, int total)? onProgress, bool Function()? cancelled}) async {
  final done = await completedAndroidUpdate(version);
  if (done != null) return done;
  final fd = await _downloader(version);
  final task = DownloadTask(
    taskId: _taskId(version),
    url: url,
    filename: 'nexa-$version.apk',
    directory: 'updates',
    baseDirectory: BaseDirectory.applicationSupport,
    updates: Updates.statusAndProgress,
    retries: 10,
    allowPause: true,
    priority: 0,
    displayName: 'NEXA $version',
  );
  final result = Completer<TaskStatusUpdate>();
  Completer<void>? pausedSeen;
  var lastUpdate = DateTime.now();
  var lastPoll = DateTime.now();
  var expected = -1;
  /// الحالة الحقيقية من سجل التنزيلات (حتى لو فاتنا خبرها): إذا خلص أو فشل نكمل منه.
  Future<void> poll() async {
    final rec = await fd.database.recordForId(task.taskId);
    if (rec != null && rec.status.isFinalState && !result.isCompleted) {
      result.complete(TaskStatusUpdate(rec.task, rec.status, rec.exception));
    }
  }
  final sub = _updatesOf(fd).listen((up) {
    if (up.task.taskId != task.taskId) return;
    lastUpdate = DateTime.now();
    if (up is TaskStatusUpdate && up.status == TaskStatus.paused) pausedSeen?.complete();
    switch (up) {
      case TaskProgressUpdate():
        if (up.hasExpectedFileSize && up.expectedFileSize > 0) expected = up.expectedFileSize;
        if (up.progress >= 0 && up.hasExpectedFileSize && up.expectedFileSize > 0) {
          onProgress?.call((up.progress * up.expectedFileSize).round(), up.expectedFileSize);
        }
      case TaskStatusUpdate():
        if (up.status.isFinalState && !result.isCompleted) result.complete(up);
    }
  });
  try {
    // يكمل التنزيل الشغال أو المتوقف بدل ما يبدي واحد جديد
    final record = await fd.database.recordForId(task.taskId);
    final active = await fd.taskForId(task.taskId);
    if (record != null && record.status == TaskStatus.paused) {
      await fd.resume(record.task);
    } else if (active == null) {
      if (!await fd.enqueue(task)) throw const HttpException('تعذّر بدء تنزيل التحديث');
    }
    while (!result.isCompleted) {
      if (cancelled?.call() == true) {
        // إذا خلص فعلاً (وفاتنا خبره) ما نوقف شي: نكمل للتثبيت
        await poll();
        if (result.isCompleted) break;
        // نستنى لحد ما يتوقف فعلاً، حتى "استئناف" بعدها يلگاه متوقف ويكمل منه
        pausedSeen = Completer<void>();
        await fd.pause(task);
        await Future.any([pausedSeen!.future, result.future, Future<void>.delayed(const Duration(seconds: 15))]);
        if (!result.isCompleted) await poll();
        if (result.isCompleted && (await result.future).status == TaskStatus.complete) break;
        return null;
      }
      await Future.any([result.future, Future<void>.delayed(const Duration(milliseconds: 300))]);
      // كل ثانيتين نشوف السجل: إذا خلص التنزيل وخبره ضاع، ما نبقى ننتظر
      if (!result.isCompleted && DateTime.now().difference(lastPoll) > const Duration(seconds: 2)) {
        lastPoll = DateTime.now();
        await poll();
      }
      // مراقبة: إذا ما وصل أي خبر عن التنزيل دقيقة كاملة، نفحص حالته ونحركه
      if (!result.isCompleted && DateTime.now().difference(lastUpdate) > const Duration(seconds: 60)) {
        lastUpdate = DateTime.now();
        final rec = await fd.database.recordForId(task.taskId);
        if (rec?.status == TaskStatus.paused) {
          await fd.resume(rec!.task);
        } else if (await fd.taskForId(task.taskId) == null && (rec == null || !rec.status.isFinalState)) {
          // الملف نازل كامل والخبر ضاع: ما نعيد التنزيل
          if (await _validApk(File(await task.filePath()), expected)) {
            result.complete(TaskStatusUpdate(task, TaskStatus.complete));
          } else {
            await fd.enqueue(task);
          }
        }
      }
    }
    final r = await result.future;
    if (r.status != TaskStatus.complete) {
      throw HttpException('توقف تنزيل التحديث (${r.exception?.description ?? r.status.name}). اضغط "استئناف".');
    }
    final f = await _target(version);
    final path = await task.filePath();
    final file = path == f.path ? f : File(path);
    if (!await _validApk(file)) {
      throw const HttpException('ملف التحديث المنزَّل ناقص أو تالف. اضغط "استئناف" لتنزيله من جديد.');
    }
    await File('${file.path}.ok').writeAsString(version);
    return file;
  } finally {
    await sub.cancel();
  }
}
