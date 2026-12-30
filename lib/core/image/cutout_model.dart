import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import 'cutout.dart';

/// نموذج عزل الشخص أو الشيء (U²-Net الصغير، رخصة Apache 2.0، 4.5 ميغابايت داخل البرنامج).
/// يعمل على الجهاز نفسه بلا إنترنت: الصورة لا تغادر الجهاز.
class CutoutModel {
  CutoutModel._();
  static const asset = 'assets/models/u2netp.onnx';

  static OrtSession? _session;
  static Future<void> _tail = Future.value();

  /// بدل النموذج في الاختبارات التي بلا مكتبة أصلية.
  @visibleForTesting
  static Future<List<double>> Function(Float32List input)? debugRun;

  /// قناع الشخص أو الشيء الرئيسي في الصورة.
  static Future<CutMask> find(Uint8List bytes) async {
    final input = await compute(cutoutInput, bytes);
    final out = await _run(input);
    return compute(cutoutMask, (bytes: bytes, out: out));
  }

  static Future<List<double>> _run(Float32List input) {
    final d = debugRun;
    if (d != null) return d(input);
    // صورة واحدة بالوقت: طلبان معاً لا يتداخلان على الجلسة نفسها
    final prev = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      await prev;
      OrtValue? x;
      Map<String, OrtValue>? res;
      try {
        final s = _session ??= await OnnxRuntime().createSessionFromAsset(asset);
        x = await OrtValue.fromList(input, const [1, 3, cutoutSide, cutoutSide]);
        res = await s.run({s.inputNames.first: x});
        final v = res[s.outputNames.first] ?? res.values.first;
        return [for (final n in await v.asFlattenedList()) (n as num).toDouble()];
      } catch (e) {
        debugPrint('CutoutModel: $e');
        throw StateError('تعذّر تشغيل نموذج عزل الخلفية على هذا الجهاز. جرّب «خلفية بلون واحد».');
      } finally {
        await x?.dispose();
        for (final v in res?.values ?? const <OrtValue>[]) {
          await v.dispose();
        }
        done.complete();
      }
    }();
  }
}
