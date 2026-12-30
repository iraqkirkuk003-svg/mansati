import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// مكان مجلد العمل الظاهر بالجهاز: الهاتف = «المستندات» بذاكرة الجهاز (يبين بمدير الملفات)،
/// اللابتوب = مجلد المستندات.
class DeviceFolder {
  static const _ch = MethodChannel('nexa/storage');

  /// (مكان المستندات، الإذن موجود). null = ما يعرف (مثلاً بدون القناة).
  static Future<({String docs, bool granted})?> info() async {
    if (Platform.isAndroid) {
      try {
        final m = await _ch.invokeMapMethod<String, dynamic>('info');
        if (m == null) return null;
        return (docs: '${m['docs']}', granted: m['granted'] == true);
      } catch (_) {
        return null;
      }
    }
    return (docs: (await getApplicationDocumentsDirectory()).path, granted: true);
  }

  /// يخبر معرض الهاتف بصور حُذفت أو رجعت.
  static Future<void> scan(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return;
    try {
      await _ch.invokeMethod('scan', {'paths': paths});
    } catch (_) {}
  }

  /// يفتح شاشة إذن «الوصول لكل الملفات» بالهاتف.
  static Future<void> request() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('request');
    } catch (_) {}
  }
}
