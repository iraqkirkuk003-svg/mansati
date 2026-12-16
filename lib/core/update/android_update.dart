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

/// الملف إذا نازل كامل من قبل.
Future<File?> completedAndroidUpdate(String version) async {
  final f = await _target(version);
  return await f.exists() && await File('${f.path}.ok').exists() ? f : null;
}

Future<FileDownloader> _downloader(String version) async {
  final fd = FileDownloader();
  if (!_started) {
    _started = true;
    await fd.configure(androidConfig: [(Config.runInForeground, Config.always)]);
    await fd.start();
  }
  fd.configureNotification(
    running: TaskNotification('تحديث نيكسا {progress}', 'جارٍ تنزيل الإصدار $version'),
    paused: TaskNotification('تحديث نيكسا', 'التنزيل متوقف مؤقتاً، افتح نيكسا للاستئناف'),
    complete: TaskNotification('تحديث نيكسا', 'نزل الإصدار $version، افتح نيكسا للتثبيت'),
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
  final sub = _updatesOf(fd).listen((up) {
    if (up.task.taskId != task.taskId) return;
    lastUpdate = DateTime.now();
    if (up is TaskStatusUpdate && up.status == TaskStatus.paused) pausedSeen?.complete();
    switch (up) {
      case TaskProgressUpdate():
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
        // نستنى لحد ما يتوقف فعلاً، حتى "استئناف" بعدها يلگاه متوقف ويكمل منه
        pausedSeen = Completer<void>();
        await fd.pause(task);
        await Future.any([pausedSeen!.future, result.future, Future<void>.delayed(const Duration(seconds: 15))]);
        return null;
      }
      await Future.any([result.future, Future<void>.delayed(const Duration(milliseconds: 300))]);
      // مراقبة: إذا ما وصل أي خبر عن التنزيل دقيقة كاملة، نفحص حالته ونحركه
      if (!result.isCompleted && DateTime.now().difference(lastUpdate) > const Duration(seconds: 60)) {
        lastUpdate = DateTime.now();
        final rec = await fd.database.recordForId(task.taskId);
        if (rec?.status == TaskStatus.paused) {
          await fd.resume(rec!.task);
        } else if (await fd.taskForId(task.taskId) == null && (rec == null || !rec.status.isFinalState)) {
          await fd.enqueue(task);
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
    await File('${file.path}.ok').writeAsString(version);
    return file;
  } finally {
    await sub.cancel();
  }
}
