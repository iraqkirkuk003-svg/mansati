import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';

/// معلومات ملف فيديو أو صوت (من FFprobe).
class MediaInfo {
  const MediaInfo({
    required this.duration,
    required this.hasVideo,
    required this.hasAudio,
    this.width = 0,
    this.height = 0,
    this.videoCodec,
    this.audioCodec,
    this.format,
    this.bitrate,
    this.fps,
    this.size = 0,
  });
  final double duration;
  final bool hasVideo, hasAudio;
  final int width, height, size;
  final String? videoCodec, audioCodec, format;
  final int? bitrate;
  final double? fps;
}

/// خطأ مفهوم للمستخدم من تشغيل FFmpeg.
class MediaError implements Exception {
  const MediaError(this.message, [this.log = '']);
  final String message;
  final String log;
  @override
  String toString() => message;
}

double? _num(Object? v) => v == null ? null : double.tryParse('$v');

/// زاوية عرض المسار (من side_data_list أو الوسم القديم rotate). 0 إذا غير موجودة.
int streamRotation(Map<dynamic, dynamic>? props) {
  if (props == null) return 0;
  final side = props['side_data_list'];
  if (side is List) {
    for (final d in side) {
      if (d is Map && d['rotation'] != null) return (_num(d['rotation']) ?? 0).round().abs();
    }
  }
  final tags = props['tags'];
  return tags is Map ? (_num(tags['rotate']) ?? 0).round().abs() : 0;
}

/// يقرأ مدة الملف وأبعاده ومساراته.
Future<MediaInfo> probeMedia(String path) async {
  final session = await FFprobeKit.getMediaInformation(path);
  final info = session.getMediaInformation();
  if (info == null) throw const MediaError('تعذّرت قراءة الملف: ليس فيديو أو صوتاً، أو أنه تالف');
  var hasV = false, hasA = false, w = 0, h = 0;
  String? vc, ac;
  double? fps;
  for (final s in info.getStreams()) {
    final t = s.getType();
    if (t == 'video' && !hasV) {
      // صورة الغلاف داخل ملف الصوت (attached_pic) ليست فيديو
      final disp = s.getAllProperties()?['disposition'];
      if (disp is Map && disp['attached_pic'] == 1) continue;
      hasV = true;
      w = s.getWidth() ?? 0;
      h = s.getHeight() ?? 0;
      // مقطع الهاتف العمودي: الصورة مخزّنة بالعرض ومعها «تدوير 90»، فالأبعاد الظاهرة معكوسة
      if (streamRotation(s.getAllProperties()) % 180 != 0) (w, h) = (h, w);
      vc = s.getCodec();
      final r = s.getAverageFrameRate();
      if (r != null && r.contains('/')) {
        final p = r.split('/');
        final a = double.tryParse(p[0]), b = double.tryParse(p[1]);
        if (a != null && b != null && b > 0) fps = a / b;
      }
    } else if (t == 'audio' && !hasA) {
      hasA = true;
      ac = s.getCodec();
    }
  }
  return MediaInfo(
    duration: _num(info.getDuration()) ?? 0,
    hasVideo: hasV,
    hasAudio: hasA,
    width: w,
    height: h,
    videoCodec: vc,
    audioCodec: ac,
    format: info.getFormat(),
    bitrate: _num(info.getBitrate())?.round(),
    fps: fps,
    size: File(path).existsSync() ? File(path).lengthSync() : 0,
  );
}

/// تشغيل FFmpeg واحد: يرجع عند الانتهاء، و[onProgress] من 0 إلى 1 إذا عُرفت المدة [total].
/// [cancel] إذا اكتمل يوقف العملية (والملف الناقص يُحذف).
Future<void> runFfmpeg(List<String> args, {double total = 0, void Function(double)? onProgress, Future<void>? cancel, String? output}) async {
  final done = Completer<void>();
  int? id;
  final session = await FFmpegKit.executeWithArgumentsAsync(
    args,
    (s) async {
      final rc = await s.getReturnCode();
      if (ReturnCode.isSuccess(rc)) {
        done.complete();
      } else if (ReturnCode.isCancel(rc)) {
        done.completeError(const MediaError('أُلغيت العملية'));
      } else {
        final log = await s.getAllLogsAsString() ?? '';
        done.completeError(MediaError(_explain(log), log));
      }
    },
    null,
    (st) {
      if (total > 0 && onProgress != null) onProgress((st.getTime() / 1000 / total).clamp(0.0, 1.0));
    },
  );
  id = session.getSessionId();
  unawaited(cancel?.then((_) {
    if (!done.isCompleted && id != null) FFmpegKit.cancel(id);
  }));
  try {
    await done.future;
    // العمليات السريعة (مثل WAV) تنتهي قبل أول تقرير تقدّم: نكمل الشريط
    if (total > 0) onProgress?.call(1);
  } catch (_) {
    if (output != null && !output.contains('%')) {
      try {
        File(output).deleteSync();
      } catch (_) {}
    }
    rethrow;
  }
}

/// سبب الفشل بكلام مفهوم (من سجل FFmpeg).
String _explain(String log) {
  final l = log.toLowerCase();
  if (l.contains('no such file') || l.contains('does not exist')) return 'الملف غير موجود (ربما نُقل أو حُذف)';
  if (l.contains('invalid data found') || l.contains('moov atom not found')) return 'الملف تالف أو صيغته غير مدعومة';
  if (l.contains('does not contain any stream') || l.contains('matches no streams')) return 'الملف لا يحتوي على المسار المطلوب (صوت أو فيديو)';
  if (l.contains('no space left')) return 'لا توجد مساحة كافية في الجهاز';
  if (l.contains('permission denied')) return 'لا توجد صلاحية للوصول إلى الملف';
  if (l.contains('subtitle') && l.contains('codec')) return 'ملف الترجمة غير مدعوم: استخدم ملف SRT';
  return 'تعذّرت المعالجة. جرّب صيغة أخرى أو ملفاً آخر';
}
