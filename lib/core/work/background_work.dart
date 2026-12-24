import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// الشغل الطويل (ترجمة، تعبئة، تدقيق…) يكمل لو طلعت من البرنامج أو طفت الشاشة:
/// بالهاتف خدمة أمامية بإشعار «نيكسا يشتغل» بالنسبة، وقفل يخلي المعالج صاحي.
/// باللابتوب البرنامج أصلاً يكمل بالخلفية فهذا ما يسوي شي.
class BackgroundWork {
  static const _ch = MethodChannel('nexa/work');
  static int _depth = 0;
  static DateTime _last = DateTime(2000);
  static String _title = '';

  static bool get _on => Platform.isAndroid;

  /// يرجع false إذا الخدمة ما اشتغلت (الشغل يكمل بس ممكن يوكف بالخلفية).
  static Future<bool> start(String title) async {
    _depth++;
    _title = title;
    if (!_on || _depth > 1) return true;
    try {
      await _ch.invokeMethod('start', {'title': title, 'text': 'جارٍ العمل…', 'percent': -1});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// يحدّث الإشعار (مرة كل نص ثانية بالأكثر). [fraction] = null ما معروفة.
  static void update(double? fraction, String text) {
    if (!_on || _depth == 0) return;
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 500 && fraction != 1) return;
    _last = now;
    unawaited(_ch
        .invokeMethod('update', {'title': _title, 'text': text, 'percent': fraction == null ? -1 : (fraction * 100).round()})
        .catchError((_) => null));
  }

  static Future<void> stop() async {
    if (_depth > 0) _depth--;
    if (!_on || _depth > 0) return;
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }
}
