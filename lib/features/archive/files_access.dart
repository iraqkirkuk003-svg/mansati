import 'package:flutter/material.dart';

import 'device_folder.dart';

/// إذن الوصول إلى الملفات في الهاتف قبل قراءة مجلد أو قرص (مرة واحدة). الحاسوب: true دائماً.
Future<bool> askFilesAccess(BuildContext context) async {
  var info = await DeviceFolder.info();
  if (info == null || info.granted) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('إذن الوصول إلى الملفات'),
      content: const Text('ليقرأ نيكسا المجلد الذي تختاره، فعّل «السماح بإدارة كل الملفات» في الشاشة التالية، ثم عُد واضغط «تم».'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('access_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('فتح الإعدادات')),
      ],
    ),
  );
  if (go != true) return false;
  await DeviceFolder.request();
  if (!context.mounted) return false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: const Text('بعد تفعيل الإذن عُد إلى هنا واضغط «تم».'),
      actions: [FilledButton(key: const Key('access_done'), onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
    ),
  );
  info = await DeviceFolder.info();
  if (info != null && info.granted) return true;
  if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('لم يُفعَّل الإذن: لا يمكن قراءة المجلد')));
  return false;
}
