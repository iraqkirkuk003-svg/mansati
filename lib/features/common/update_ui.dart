import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/update/android_update.dart';
import '../../core/update/installer.dart';
import '../../core/update/update_check.dart';
import 'pick.dart';
import '../../boot.dart' show quitNow;

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// نافذة "يتوفر تحديث": تنزيل وتثبيت من داخل البرنامج بضغطة وحدة.
Future<void> showUpdateAvailable(BuildContext context, UpdateInfo u, String current) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.system_update_rounded, size: 36),
      title: Text('يتوفر إصدار جديد ${u.version}'),
      content: Text('إصدارك الحالي: $current.\n'
          '${Platform.isWindows ? 'يُنزَّل التحديث ويُثبَّت تلقائياً، ثم يُعاد فتح نيكسا.' : 'يُنزَّل التحديث ثم تظهر شاشة التثبيت، فاضغط "تحديث".'}\n'
          'ملفاتك وإعداداتك تبقى كما هي.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لاحقاً')),
        FilledButton.icon(
          key: const Key('update_install'),
          icon: const Icon(Icons.download_rounded),
          label: const Text('تنزيل وتثبيت'),
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  if (go == true && context.mounted) await installUpdate(context, u);
}

/// ينزّل التحديث مع شريط تقدّم، وبعدها:
/// - الأندرويد: يفتح شاشة تثبيت الـ APK.
/// - الويندوز: يفك الملفات، يسكر نيكسا، ينسخها فوق القديمة ويرجع يفتحها.
Future<void> installUpdate(BuildContext context, UpdateInfo u) async {
  final url = Platform.isWindows ? u.windowsZip : u.apk;
  if (url == null) {
    await _open(u.page);
    return;
  }
  final dir = await getTemporaryDirectory();
  if (!context.mounted) return;
  if (Platform.isAndroid) {
    final apk = await _androidDownload(context, u, url);
    if (apk == null || !context.mounted) return;
    try {
      await verifyUpdate(apk, u.apkSha);
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      return;
    }
    if (!context.mounted) return;
    final r = await OpenFilex.open(apk.path, type: 'application/vnd.android.package-archive');
    if (r.type != ResultType.done && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تعذّر فتح شاشة التثبيت (${r.message}). اسمح لنيكسا بتثبيت التطبيقات من الإعدادات ثم أعد المحاولة.'),
      ));
    }
    return;
  }
  final file = await runTask(context, 'جارٍ تنزيل التحديث ${u.version}', cancelLabel: 'إيقاف', quietCancel: true, (task) async {
    final target = File('${dir.path}${Platform.pathSeparator}nexa-update-${u.version}.${Platform.isWindows ? 'zip' : 'apk'}');
    try {
      return await downloadUpdate(url, target, cancelled: () => task.cancelled, onProgress: (got, total) {
        final mb = (got / 1048576).toStringAsFixed(1);
        task.update(got, total, total > 0 ? '$mb من ${(total / 1048576).toStringAsFixed(1)} ميغابايت' : '$mb ميغابايت');
      });
    } catch (e) {
      if (isDownloadCancelled(e)) throw TaskCancelled();
      rethrow;
    }
  });
  if (file == null) {
    // توقف (إيقاف أو انقطاع): الجزء النازل محفوظ، ونعطي زر استئناف يكمل منه
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 12),
        content: const Text('توقّف تنزيل التحديث. ما نُزِّل محفوظ، واضغط "استئناف" ليكمل من حيث توقف.'),
        action: SnackBarAction(label: 'استئناف', onPressed: () => installUpdate(context, u)),
      ));
    }
    return;
  }
  if (!context.mounted) return;
  try {
    await verifyUpdate(file, Platform.isWindows ? u.windowsSha : u.apkSha);
    if (Platform.isWindows) {
      final src = await extractUpdateZip(file, Directory('${dir.path}${Platform.pathSeparator}nexa-update'));
      if (!File('${src.path}${Platform.pathSeparator}NEXA.exe').existsSync()) {
        throw const FileSystemException('ملف التحديث لا يحتوي على NEXA.exe');
      }
      final appDir = File(Platform.resolvedExecutable).parent.path;
      await startWindowsUpdater(File('${dir.path}${Platform.pathSeparator}nexa-update.ps1'),
          windowsUpdaterScript(pid: pid, from: src.path, to: appDir));
      quitNow();
    } else {
      final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      if (r.type != ResultType.done && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذّر فتح شاشة التثبيت (${r.message}). اسمح لنيكسا بتثبيت التطبيقات من الإعدادات ثم أعد المحاولة.'),
        ));
      }
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر تثبيت التحديث: ${friendlyError(e)}')));
    }
  }
}

/// فحص يدوي من الإعدادات.
Future<void> checkUpdateInteractive(BuildContext context, String current) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [CircularProgressIndicator(), SizedBox(width: 16), Text('جارٍ التحقق من التحديث...')]),
    ),
  );
  UpdateInfo? u;
  Object? err;
  try {
    u = await checkForUpdate(current);
  } catch (e) {
    err = e;
  }
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  if (u != null) return showUpdateAvailable(context, u, current);
  final error = err;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(error == null ? 'البرنامج محدّث ✅' : 'تعذّر التحقق'),
      content: Text(error == null
          ? 'لديك آخر إصدار ($current).'
          : error is UpdateUnavailable
              ? error.message
              : friendlyError(error)),
      actions: [
        if (error != null)
          TextButton(onPressed: () => _open(releasesPage), child: const Text('فتح صفحة الإصدارات')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
      ],
    ),
  );
}

/// تنزيل التحديث على الأندرويد بخدمة النظام (WorkManager + إشعار):
/// يكمل حتى لو طلعت من البرنامج أو انطفت الشاشة، وإذا انقطع النت يكمل من حيث وقف.
/// إذا ضغطت "إيقاف" يتوقف مؤقتاً، والمرة الجاية يكمل نفس الملف (ما يعيد من الصفر).
/// وإذا الملف نازل كامل من قبل يروح للتثبيت مباشرة بدون تنزيل ثاني.
/// تنزيل التحديث على الأندرويد بخدمة النظام (نفس [fetchAndroidUpdate]) مع شريط تقدّم.
Future<File?> _androidDownload(BuildContext context, UpdateInfo u, String url) async {
  final cached = await completedAndroidUpdate(u.version);
  if (cached != null) return cached;
  await requestUpdateNotificationPermission();
  if (!context.mounted) return null;
  final file = await runTask<File?>(context, 'جارٍ تنزيل التحديث ${u.version}', cancelLabel: 'إيقاف', quietCancel: true, (t) async {
    final f = await fetchAndroidUpdate(u.version, url, cancelled: () => t.cancelled, onProgress: (got, total) {
      t.update(got, total, '${(got / 1048576).toStringAsFixed(1)} من ${(total / 1048576).toStringAsFixed(1)} ميغابايت');
    });
    if (f == null) throw TaskCancelled();
    return f;
  });
  if (file == null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: const Text('توقّف تنزيل التحديث. ما نُزِّل محفوظ، واضغط "استئناف" ليكمل من حيث توقف.'),
      action: SnackBarAction(label: 'استئناف', onPressed: () => installUpdate(context, u)),
    ));
  }
  return file;
}
