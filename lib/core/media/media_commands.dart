/// أوامر FFmpeg لأدوات الفيديو والصوت: كل دالة تبني قائمة معاملات فقط (بدون تشغيل)،
/// حتى تنفحص بالاختبارات بدقة، وتشتغل بعدها بـ [runFfmpeg] على الهاتف والحاسوب.
library;

import 'dart:math' as math;

/// صيغ الفيديو المدعومة للحفظ.
enum VideoFormat { mp4, mkv, mov, avi, webm }

extension VideoFormatText on VideoFormat {
  String get ext => name;
  String get label => name.toUpperCase();
}

/// صيغ الصوت المدعومة للحفظ.
enum AudioFormat { mp3, m4a, aac, wav, flac, ogg, opus }

extension AudioFormatText on AudioFormat {
  String get ext => name;
  String get label => name.toUpperCase();
}

/// أبعاد زوجية: ترميز H.264 يرفض العرض أو الارتفاع الفردي (تسجيلات الشاشة ومقاطع بعض البرامج).
const evenSize = 'scale=trunc(iw/2)*2:trunc(ih/2)*2';

const _x264 = ['-c:v', 'libx264', '-preset', 'veryfast', '-pix_fmt', 'yuv420p'];

/// ترميز الفيديو والصوت المناسب لكل صيغة. [crf] أقل = جودة أعلى وحجم أكبر.
List<String> videoCodecs(VideoFormat f, {int crf = 23, int audioKbps = 128, bool audio = true}) => switch (f) {
      VideoFormat.mp4 || VideoFormat.mov || VideoFormat.mkv => [
          ..._x264,
          '-crf',
          '$crf',
          if (audio) ...['-c:a', 'aac', '-b:a', '${audioKbps}k'] else '-an',
          if (f != VideoFormat.mkv) ...['-movflags', '+faststart'],
        ],
      VideoFormat.webm => [
          '-c:v',
          'libvpx-vp9',
          '-b:v',
          '0',
          '-crf',
          '${(crf + 10).clamp(15, 50)}',
          '-row-mt',
          '1',
          '-deadline',
          'realtime',
          '-cpu-used',
          '8',
          if (audio) ...['-c:a', 'libopus', '-b:a', '${audioKbps}k'] else '-an',
        ],
      VideoFormat.avi => [
          '-c:v',
          'mpeg4',
          '-q:v',
          '${(crf / 5).round().clamp(2, 10)}',
          if (audio) ...['-c:a', 'libmp3lame', '-b:a', '${audioKbps}k'] else '-an',
        ],
    };

List<String> audioCodec(AudioFormat f, {int kbps = 192}) => switch (f) {
      AudioFormat.mp3 => ['-c:a', 'libmp3lame', '-b:a', '${kbps}k'],
      AudioFormat.m4a || AudioFormat.aac => ['-c:a', 'aac', '-b:a', '${kbps}k'],
      AudioFormat.wav => ['-c:a', 'pcm_s16le'],
      AudioFormat.flac => ['-c:a', 'flac'],
      AudioFormat.ogg => ['-c:a', 'libvorbis', '-q:a', '5'],
      AudioFormat.opus => ['-c:a', 'libopus', '-b:a', '${(kbps * 0.7).round()}k'],
    };

/// وقت بصيغة FFmpeg (ثوانٍ بثلاث مراتب عشرية).
String secs(double s) => (s < 0 ? 0 : s).toStringAsFixed(3);

List<String> _io(String input, String output, List<String> mid) => ['-y', '-hide_banner', '-i', input, ...mid, output];

// ── الفيديو ──
List<String> convertVideo(String input, String output, VideoFormat f, {bool hasAudio = true}) =>
    _io(input, output, ['-vf', evenSize, ...videoCodecs(f, audio: hasAudio)]);

/// قص من [start] إلى [end] (بالثواني) بإعادة ترميز حتى يكون القص دقيقاً على الإطار.
List<String> trimVideo(String input, String output, double start, double end, VideoFormat f, {bool hasAudio = true}) {
  if (end <= start) throw ArgumentError('نهاية القص يجب أن تكون بعد بدايته');
  return ['-y', '-hide_banner', '-ss', secs(start), '-to', secs(end), '-i', input, '-vf', evenSize, ...videoCodecs(f, audio: hasAudio), output];
}

/// تقسيم إلى أجزاء كل [every] ثانية: [pattern] مثل «.../جزء %03d.mp4».
List<String> splitVideo(String input, String pattern, double every, VideoFormat f, {bool hasAudio = true}) {
  if (every < 1) throw ArgumentError('طول الجزء ثانية واحدة على الأقل');
  return _io(input, pattern, [
    '-vf',
    evenSize,
    ...videoCodecs(f, audio: hasAudio),
    '-force_key_frames',
    'expr:gte(t,n_forced*${secs(every)})',
    '-f',
    'segment',
    '-segment_time',
    secs(every),
    '-reset_timestamps',
    '1',
  ]);
}

/// دمج عدة مقاطع بالترتيب: كلها تُحوَّل لنفس الأبعاد ([w]×[h]) و30 إطاراً، والمقطع بلا صوت يأخذ صمتاً بطوله ([durations]).
List<String> mergeVideos(List<String> inputs, List<bool> hasAudio, List<double> durations, String output, int w, int h, VideoFormat f) {
  if (inputs.length < 2) throw ArgumentError('اختر مقطعين أو أكثر للدمج');
  final args = <String>['-y', '-hide_banner'];
  for (final i in inputs) {
    args.addAll(['-i', i]);
  }
  final fc = StringBuffer();
  for (var i = 0; i < inputs.length; i++) {
    fc.write('[$i:v]scale=$w:$h:force_original_aspect_ratio=decrease,pad=$w:$h:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p[v$i];');
    fc.write(hasAudio[i]
        ? '[$i:a]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo[a$i];'
        : 'aevalsrc=0:c=stereo:s=44100:d=${secs(durations[i])},aformat=sample_fmts=fltp[a$i];');
  }
  for (var i = 0; i < inputs.length; i++) {
    fc.write('[v$i][a$i]');
  }
  fc.write('concat=n=${inputs.length}:v=1:a=1[v][a]');
  args.addAll(['-filter_complex', fc.toString(), '-map', '[v]', '-map', '[a]', ...videoCodecs(f), output]);
  return args;
}

/// ضغط: [level] 1 خفيف، 2 متوسط، 3 قوي. [maxHeight] لتصغير الدقة (0 = كما هي).
List<String> compressVideo(String input, String output, int level, {int maxHeight = 0, bool hasAudio = true}) {
  final crf = switch (level) { 1 => 26, 2 => 30, _ => 34 };
  return _io(input, output, [
    '-vf',
    if (maxHeight > 0) "scale=-2:'trunc(min($maxHeight,ih)/2)*2'" else evenSize,
    ...videoCodecs(VideoFormat.mp4, crf: crf, audioKbps: level >= 3 ? 64 : 96, audio: hasAudio),
  ]);
}

/// تغيير الدقة إلى ارتفاع [height] (العرض يُحسب)، وجودة [crf].
List<String> resizeVideo(String input, String output, int height, {int crf = 23, bool hasAudio = true}) =>
    _io(input, output, ['-vf', 'scale=-2:$height', ...videoCodecs(VideoFormat.mp4, crf: crf, audio: hasAudio)]);

/// استخراج الصوت.
List<String> extractAudio(String input, String output, AudioFormat f) => _io(input, output, ['-vn', ...audioCodec(f)]);

/// كتم الصوت (الفيديو بدون إعادة ترميز).
List<String> muteVideo(String input, String output) => _io(input, output, ['-an', '-c:v', 'copy']);

/// استبدال الصوت بملف صوتي (الفيديو بدون إعادة ترميز، والأقصر يحدد الطول).
List<String> replaceAudio(String video, String audio, String output) =>
    ['-y', '-hide_banner', '-i', video, '-i', audio, '-map', '0:v:0', '-map', '1:a:0', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '192k', '-shortest', output];

/// سلسلة atempo (كل حلقة بين 0.5 و2) لسرعة [f].
String atempo(double f) {
  final parts = <String>[];
  var r = f;
  while (r > 2.0) {
    parts.add('atempo=2.0');
    r /= 2.0;
  }
  while (r < 0.5) {
    parts.add('atempo=0.5');
    r /= 0.5;
  }
  parts.add('atempo=${r.toStringAsFixed(4)}');
  return parts.join(',');
}

/// تسريع أو إبطاء: [factor] 2 = أسرع مرتين، 0.5 = أبطأ مرتين.
List<String> speedVideo(String input, String output, double factor, {bool hasAudio = true}) {
  if (factor < 0.25 || factor > 4) throw ArgumentError('السرعة بين ×0.25 و×4');
  return _io(input, output, [
    '-filter:v',
    'setpts=${(1 / factor).toStringAsFixed(4)}*PTS,$evenSize',
    if (hasAudio) ...['-filter:a', atempo(factor)],
    ...videoCodecs(VideoFormat.mp4, audio: hasAudio),
  ]);
}

/// تدوير ربع دورة ([quarters] باتجاه عقارب الساعة) وقلب.
List<String> rotateVideo(String input, String output, int quarters, {bool flipH = false, bool flipV = false, bool hasAudio = true}) {
  final q = ((quarters % 4) + 4) % 4;
  final f = <String>[
    if (q == 1) 'transpose=1',
    if (q == 2) ...['transpose=1', 'transpose=1'],
    if (q == 3) 'transpose=2',
    if (flipH) 'hflip',
    if (flipV) 'vflip',
  ];
  if (f.isEmpty) throw ArgumentError('اختر تدويراً أو قلباً');
  return _io(input, output, ['-vf', [...f, evenSize].join(','), ...videoCodecs(VideoFormat.mp4, audio: hasAudio)]);
}

/// صور من الفيديو: صورة كل [every] ثانية، بنمط [pattern] مثل «.../إطار %03d.jpg».
List<String> extractFrames(String input, String pattern, double every) =>
    _io(input, pattern, ['-vf', 'fps=1/${secs(every)}', '-q:v', '2']);

/// صورة واحدة عند الثانية [at].
List<String> frameAt(String input, String output, double at) =>
    ['-y', '-hide_banner', '-ss', secs(at), '-i', input, '-frames:v', '1', '-q:v', '2', output];

/// صورة شفافة (نص أو شعار) بنفس أبعاد الفيديو فوقه كله.
List<String> overlayVideo(String input, String overlayPng, String output, {bool hasAudio = true}) => [
      '-y', '-hide_banner', '-i', input, '-i', overlayPng,
      '-filter_complex', '[0:v][1:v]overlay=0:0:format=auto,$evenSize',
      ...videoCodecs(VideoFormat.mp4, audio: hasAudio), output,
    ];

/// ترجمة (ملف SRT) مضافة كمسار يُشغَّل ويُطفأ من المشغّل.
List<String> addSubtitles(String input, String srt, String output) => [
      '-y', '-hide_banner', '-i', input, '-i', srt,
      // الصورة والصوت فقط: مقاطع الهاتف فيها مسارات بيانات لا يقبلها MP4
      '-map', '0:v:0', '-map', '0:a?', '-map', '1:0', '-c', 'copy', '-c:s', output.toLowerCase().endsWith('.mkv') ? 'srt' : 'mov_text',
      '-metadata:s:s:0', 'language=ara', output,
    ];

/// تحويل إلى GIF بلوحة ألوان محسوبة (أوضح وأصغر).
List<String> videoToGif(String input, String output, {double start = 0, double? duration, int fps = 12, int width = 480}) => [
      '-y', '-hide_banner',
      if (start > 0) ...['-ss', secs(start)],
      if (duration != null) ...['-t', secs(duration)],
      '-i', input,
      '-vf', 'fps=$fps,scale=$width:-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5',
      '-loop', '0', output,
    ];

/// السطوع والتباين والتشبع (1 = بدون تغيير، والسطوع 0 = بدون تغيير).
List<String> colorVideo(String input, String output, {double brightness = 0, double contrast = 1, double saturation = 1, bool hasAudio = true}) =>
    _io(input, output, [
      '-vf',
      'eq=brightness=${brightness.toStringAsFixed(3)}:contrast=${contrast.toStringAsFixed(3)}:saturation=${saturation.toStringAsFixed(3)},$evenSize',
      ...videoCodecs(VideoFormat.mp4, audio: hasAudio),
    ]);

/// فيديو اختبار قصير (للفحص على الأجهزة فقط).
List<String> testClip(String output, {double seconds = 2, bool withAudio = true}) => [
      '-y', '-hide_banner', '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=25:duration=${secs(seconds)}',
      if (withAudio) ...['-f', 'lavfi', '-i', 'sine=frequency=440:duration=${secs(seconds)}'],
      ...videoCodecs(VideoFormat.mp4, audio: withAudio), output,
    ];

/// يقرأ «الوقت» من سطر تقدّم FFmpeg (time=00:01:02.50) بالثواني.
double? parseFfmpegTime(String line) {
  final m = RegExp(r'time=(\d+):(\d{2}):(\d{2}(?:\.\d+)?)').firstMatch(line);
  if (m == null) return null;
  return int.parse(m[1]!) * 3600 + int.parse(m[2]!) * 60 + double.parse(m[3]!);
}

/// «1:02:03» أو «2:05» إلى ثوانٍ، أو رقم ثوانٍ مباشرة. null إذا غير مفهوم.
double? parseClock(String s) {
  // يقبل الأرقام العربية ١٢٣ والفارسية
  final t = s.trim().replaceAll('٫', '.').replaceAllMapped(RegExp('[\u0660-\u0669\u06F0-\u06F9]'), (m) {
    final c = m[0]!.codeUnitAt(0);
    return String.fromCharCode(0x30 + (c >= 0x06F0 ? c - 0x06F0 : c - 0x0660));
  });
  if (t.isEmpty) return null;
  final parts = t.split(':');
  if (parts.length > 3) return null;
  var total = 0.0;
  for (final p in parts) {
    final v = double.tryParse(p);
    if (v == null || v < 0) return null;
    total = total * 60 + v;
  }
  return total;
}

/// ثوانٍ إلى «د:ث» أو «س:د:ث».
String clock(double s) {
  final t = s.round();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, sec = t % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

// ── الصوت ──
/// تحويل صيغة الصوت (الفيديو والغلاف يُتجاهلان).
List<String> convertAudio(String input, String output, AudioFormat f, {int kbps = 192}) => _io(input, output, ['-vn', ...audioCodec(f, kbps: kbps)]);

/// قص الصوت من [start] إلى [end].
List<String> trimAudio(String input, String output, double start, double end, AudioFormat f) {
  if (end <= start) throw ArgumentError('نهاية القص يجب أن تكون بعد بدايته');
  return ['-y', '-hide_banner', '-ss', secs(start), '-to', secs(end), '-i', input, '-vn', ...audioCodec(f), output];
}

/// تقسيم الصوت إلى أجزاء كل [every] ثانية.
List<String> splitAudio(String input, String pattern, double every, AudioFormat f) {
  if (every < 1) throw ArgumentError('طول الجزء ثانية واحدة على الأقل');
  return _io(input, pattern, ['-vn', ...audioCodec(f), '-f', 'segment', '-segment_time', secs(every), '-reset_timestamps', '1']);
}

/// دمج ملفات صوتية بالترتيب (كلها تتحول لنفس المعدل والقنوات).
List<String> mergeAudio(List<String> inputs, String output, AudioFormat f) {
  if (inputs.length < 2) throw ArgumentError('اختر ملفين أو أكثر للدمج');
  final args = <String>['-y', '-hide_banner'];
  for (final i in inputs) {
    args.addAll(['-i', i]);
  }
  final fc = StringBuffer();
  for (var i = 0; i < inputs.length; i++) {
    fc.write('[$i:a]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo[a$i];');
  }
  for (var i = 0; i < inputs.length; i++) {
    fc.write('[a$i]');
  }
  fc.write('concat=n=${inputs.length}:v=0:a=1[a]');
  return [...args, '-filter_complex', fc.toString(), '-map', '[a]', ...audioCodec(f), output];
}

/// ضغط الصوت بمعدل [kbps] (MP3 افتراضياً، أو M4A)، وأحادي اختيارياً (للكلام).
List<String> compressAudio(String input, String output, int kbps, {bool mono = false, AudioFormat f = AudioFormat.mp3}) =>
    _io(input, output, ['-vn', if (mono) ...['-ac', '1'], ...audioCodec(f, kbps: kbps)]);

/// رفع أو خفض الصوت بـ [db] ديسيبل، أو توحيد العلو ([normalize]) لمستوى مريح للأذن.
List<String> volumeAudio(String input, String output, AudioFormat f, {double db = 0, bool normalize = false}) =>
    _io(input, output, ['-vn', '-af', normalize ? 'loudnorm=I=-16:TP=-1.5:LRA=11' : 'volume=${db.toStringAsFixed(1)}dB', ...audioCodec(f)]);

/// إزالة الضوضاء: [strength] 1 خفيف، 2 متوسط، 3 قوي (مع تنقية الترددات المنخفضة والعالية جداً).
List<String> denoiseAudio(String input, String output, AudioFormat f, int strength) {
  final nr = switch (strength) { 1 => 12, 2 => 20, _ => 30 };
  return _io(input, output, ['-vn', '-af', 'highpass=f=80,lowpass=f=12000,afftdn=nr=$nr:nf=-30', ...audioCodec(f)]);
}

/// تغيير سرعة الصوت دون تغيير النبرة.
List<String> speedAudio(String input, String output, double factor, AudioFormat f) {
  if (factor < 0.25 || factor > 4) throw ArgumentError('السرعة بين ×0.25 و×4');
  return _io(input, output, ['-vn', '-af', atempo(factor), ...audioCodec(f)]);
}

/// تغيير النبرة بـ [semitones] نصف درجة (+ أحدّ، − أغلظ) دون تغيير السرعة.
List<String> pitchAudio(String input, String output, double semitones, AudioFormat f, {int sampleRate = 44100}) {
  if (semitones.abs() > 12) throw ArgumentError('النبرة بين −12 و+12');
  final ratio = math.pow(2, semitones / 12).toDouble();
  // نرفع المعدل (يتغير الطبقة والسرعة معاً) ثم نصحح السرعة بـ atempo
  return _io(input, output, ['-vn', '-af', 'aresample=$sampleRate,asetrate=${(sampleRate * ratio).round()},aresample=$sampleRate,${atempo(1 / ratio)}', ...audioCodec(f)]);
}

/// إزالة الصمت: المقاطع الأهدأ من [threshold] ديسيبل والأطول من [minSilence] ثانية تُحذف.
List<String> removeSilence(String input, String output, AudioFormat f, {double threshold = -40, double minSilence = 0.6}) => _io(input, output, [
      '-vn',
      '-af',
      'silenceremove=start_periods=1:start_threshold=${threshold.toStringAsFixed(0)}dB:start_silence=0.1:'
          'stop_periods=-1:stop_duration=${minSilence.toStringAsFixed(2)}:stop_threshold=${threshold.toStringAsFixed(0)}dB',
      ...audioCodec(f),
    ]);

/// فصل الصوت البشري تقريبياً (للتسجيلات الستيريو التي يكون فيها الصوت في الوسط):
/// [vocals] = يبقي الوسط (الصوت)، وإلا يحذف الوسط (موسيقى بلا صوت تقريباً).
List<String> separateVocals(String input, String output, AudioFormat f, {required bool vocals}) => _io(input, output, [
      '-vn',
      '-af',
      vocals ? 'pan=mono|c0=0.5*c0+0.5*c1,highpass=f=120,lowpass=f=7000' : 'pan=stereo|c0=c0-c1|c1=c1-c0',
      ...audioCodec(f),
    ]);

/// نغمة اختبار (للفحص على الأجهزة فقط): [seconds] ثانية، ومع [silenceGap] صمت بالنص.
List<String> testTone(String output, {double seconds = 3, double silenceGap = 0}) => silenceGap <= 0
    ? ['-y', '-hide_banner', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=${secs(seconds)}', '-ac', '2', output]
    : [
        '-y', '-hide_banner',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=${secs(seconds / 2)}',
        '-f', 'lavfi', '-i', 'anullsrc=r=44100:cl=mono:d=${secs(silenceGap)}',
        '-f', 'lavfi', '-i', 'sine=frequency=660:duration=${secs(seconds / 2)}',
        '-filter_complex', '[0:a]aresample=44100[a];[1:a]aresample=44100[b];[2:a]aresample=44100[c];[a][b][c]concat=n=3:v=0:a=1,pan=stereo|c0=c0|c1=c0[o]',
        '-map', '[o]', output,
      ];
