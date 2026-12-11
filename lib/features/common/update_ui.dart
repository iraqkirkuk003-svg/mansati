import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/update/update_check.dart';

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// نافذة "يتوفر تحديث" مع زر تنزيل للجهاز الحالي.
Future<void> showUpdateAvailable(BuildContext context, UpdateInfo u, String current) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('يتوفر إصدار جديد ${u.version}'),
        content: Text('إصدارك الحالي: $current.\n'
            'اضغط "تنزيل" فيُفتح المتصفح وينزل الملف (قد يطلب تسجيل الدخول إلى GitHub إن كان المستودع خاصاً).\n'
            'الهاتف: افتح ملف APK واختر "تحديث". اللابتوب: فك الضغط وانسخ الملفات فوق مجلد NEXA.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لاحقاً')),
          FilledButton.icon(
            icon: const Icon(Icons.download_rounded),
            label: const Text('تنزيل'),
            onPressed: () {
              Navigator.pop(ctx);
              _open(u.download);
            },
          ),
        ],
      ),
    );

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
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(err == null ? 'البرنامج محدّث ✅' : 'تعذّر التحقق'),
      content: Text(err == null
          ? 'لديك آخر إصدار ($current).'
          : err is UpdateUnavailable
              ? err.message
              : friendlyError(err)),
      actions: [
        if (err != null)
          TextButton(onPressed: () => _open(releasesPage), child: const Text('فتح صفحة الإصدارات')),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
      ],
    ),
  );
}
