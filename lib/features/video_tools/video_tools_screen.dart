import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../core/ar_text.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/media/media_commands.dart';
import '../../core/media/media_runner.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/tools_page.dart';
import '../image_tools/watermark.dart';

/// أداة فيديو: اسمها وشرحها، وهل تعمل على عدة مقاطع مرة واحدة.
class VideoTool {
  const VideoTool(this.id, this.icon, this.title, this.help, {this.batch = true});
  final String id;
  final IconData icon;
  final String title;
  final String help;
  final bool batch;
}

const videoTools = <VideoTool>[
  VideoTool('convert', Icons.swap_horiz_rounded, 'تحويل الصيغة', 'إلى MP4 أو MKV أو MOV أو AVI أو WEBM، لمقطع واحد أو عدة مقاطع.'),
  VideoTool('trim', Icons.content_cut_rounded, 'قص الفيديو', 'يأخذ جزءاً من المقطع بين وقت البداية ووقت النهاية بدقة.', batch: false),
  VideoTool('split', Icons.splitscreen_rounded, 'تقسيم إلى أجزاء', 'يقسم المقطع إلى أجزاء متساوية الطول (كل دقيقة مثلاً).', batch: false),
  VideoTool('merge', Icons.video_library_rounded, 'دمج المقاطع', 'يجمع عدة مقاطع بالترتيب في فيديو واحد بأبعاد موحّدة.'),
  VideoTool('compress', Icons.compress_rounded, 'ضغط الفيديو', 'يقلّل حجم الملف بثلاثة مستويات، مع تصغير الدقة اختيارياً.'),
  VideoTool('resize', Icons.high_quality_rounded, 'تغيير الدقة والجودة', 'إلى 1080 أو 720 أو 480 أو 360 بكسل، بجودة تختارها.'),
  VideoTool('audio', Icons.music_note_rounded, 'استخراج الصوت', 'يحفظ صوت المقطع ملفاً مستقلاً بصيغة MP3 أو M4A أو WAV وغيرها.'),
  VideoTool('mute', Icons.volume_off_rounded, 'كتم الصوت أو استبداله', 'يزيل الصوت من المقطع، أو يضع بدله ملفاً صوتياً تختاره.'),
  VideoTool('speed', Icons.speed_rounded, 'تسريع وإبطاء', 'من ×0.25 إلى ×4، والصوت يتبع السرعة دون أن تتغير نبرته.'),
  VideoTool('rotate', Icons.rotate_90_degrees_cw_rounded, 'تدوير وقلب', 'تدوير ربع دورة، وقلب أفقي أو عمودي.'),
  VideoTool('frames', Icons.photo_camera_rounded, 'استخراج صور', 'صورة واحدة من وقت تحدده، أو صورة كل عدد من الثواني.', batch: false),
  VideoTool('mark', Icons.subtitles_rounded, 'نص وترجمة وعلامة مائية', 'يكتب نصاً (بالعربية أيضاً) أو شعاراً أو علامة مائية، أو يضيف ملف ترجمة SRT.'),
  VideoTool('gif', Icons.gif_box_rounded, 'تحويل إلى GIF', 'صورة متحركة من المقطع كله أو من جزء منه، بعرض تختاره.', batch: false),
  VideoTool('color', Icons.tune_rounded, 'السطوع والألوان', 'السطوع والتباين وتشبّع الألوان.'),
];

void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

/// مجموعات الأدوات بالترتيب الظاهر في الشاشة.
const videoToolGroups = <(String, List<String>)>[
  ('القص والدمج', ['trim', 'split', 'merge', 'speed', 'rotate']),
  ('الصيغة والحجم', ['convert', 'compress', 'resize']),
  ('الصوت والصورة', ['audio', 'mute', 'mark', 'color', 'frames', 'gif']),
];

/// أدوات الفيديو: كل المعالجة على الجهاز بدون إنترنت، والأصل لا يتغير أبداً.
class VideoToolsScreen extends StatelessWidget {
  const VideoToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => ToolsPage(
        section: 'الفيديو',
        title: 'أدوات الفيديو',
        kinds: const {FileKind.video},
        sets: [
          for (final (name, ids) in videoToolGroups)
            ToolSet(name, [
              for (final id in ids)
                if (videoTools.where((t) => t.id == id).firstOrNull case final t?)
                  ToolItem(key: Key('vidtool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, onTap: (c) => runVideoTool(c, t)),
            ]),
        ],
      );
}

Future<Directory> _work() async {
  final d = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_media_${DateTime.now().microsecondsSinceEpoch}');
  await d.create(recursive: true);
  return d;
}

/// اسم صالح لملف على القرص في كل الأنظمة (و% له معنى خاص في أنماط FFmpeg).
String _base(String name) {
  final i = name.lastIndexOf('.');
  final b = (i > 0 ? name.substring(0, i) : name).replaceAll(RegExp(r'[\\/:*?"<>|%\x00-\x1F]'), '-').trim();
  return b.isEmpty ? 'ملف' : (b.length > 120 ? b.substring(0, 120).trim() : b);
}

String _ext(String name) {
  final i = name.lastIndexOf('.');
  return i > 0 ? name.substring(i + 1).toLowerCase() : '';
}

/// صيغة الحفظ للأدوات التي تعيد الترميز: نفس صيغة الأصل إن كانت مدعومة، وإلا MP4.
VideoFormat _keepVideo(String name) => VideoFormat.values.where((f) => f.ext == _ext(name)).firstOrNull ?? VideoFormat.mp4;

Future<void> runVideoTool(BuildContext context, VideoTool t) async {
  final files = await pickStoredFiles(context, kinds: {FileKind.video}, multiple: t.batch || t.id == 'merge',
      title: t.id == 'merge' ? 'اختر المقاطع المراد دمجها (بالترتيب)' : 'اختر مقطع الفيديو');
  if (files.isEmpty || !context.mounted) return;
  if (t.id == 'merge' && files.length < 2) return _snack(context, 'اختر مقطعين أو أكثر للدمج');
  final List<MediaInfo> infos;
  try {
    infos = [for (final f in files) await probeMedia(f.path)];
  } catch (e) {
    if (context.mounted) _snack(context, friendlyError(e));
    return;
  }
  final noVideo = [for (var i = 0; i < files.length; i++) if (!infos[i].hasVideo) files[i].name];
  if (noVideo.isNotEmpty) {
    if (context.mounted) _snack(context, 'لا يحتوي على فيديو: ${noVideo.join('، ')}');
    return;
  }
  if (!context.mounted) return;
  final opts = await showModalBottomSheet<Map<String, Object?>>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _VideoOptions(tool: t, files: files, infos: infos),
  );
  if (opts == null || !context.mounted) return;

  final outs = await runTask<List<(String, String)>>(context, 'جارٍ تنفيذ «${t.title}»…', (task) async {
    final work = await _work();
    final cancel = Completer<void>();
    final watch = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (task.cancelled && !cancel.isCompleted) cancel.complete();
    });
    final out = <(String, String)>[];
    String p(String name) => '${work.path}${Platform.pathSeparator}$name';
    try {
      Future<void> run(List<String> args, double total, int i, int n, String what, String? output) => runFfmpeg(args,
          total: total,
          cancel: cancel.future,
          output: output,
          onProgress: (v) => task.update(((i + v) * 1000).round(), n * 1000, what));

      if (t.id == 'merge') {
        final first = infos.first;
        final w = (first.width ~/ 2) * 2, h = (first.height ~/ 2) * 2;
        final total = infos.fold<double>(0, (s, e) => s + e.duration);
        final name = 'مقاطع مدموجة (${files.length}).mp4';
        await run(mergeVideos([for (final f in files) f.path], [for (final i in infos) i.hasAudio], [for (final i in infos) i.duration], p(name), w, h, VideoFormat.mp4),
            total, 0, 1, 'جارٍ الدمج…', p(name));
        out.add((name, p(name)));
        return out;
      }
      for (var i = 0; i < files.length; i++) {
        if (task.cancelled) break;
        final f = files[i], info = infos[i], b = _base(f.name), n = files.length;
        final what = n > 1 ? '${i + 1} من $n: ${f.name}' : f.name;
        final dur = info.duration;
        switch (t.id) {
          case 'convert':
            final to = opts['to'] as VideoFormat;
            final name = '$b.${to.ext}';
            await run(convertVideo(f.path, p(name), to, hasAudio: info.hasAudio), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'trim':
            final s = opts['start'] as double, e = opts['end'] as double, to = _keepVideo(f.name);
            final name = '$b - مقصوص ${clock(s).replaceAll(':', '.')}-${clock(e).replaceAll(':', '.')}.${to.ext}';
            await run(trimVideo(f.path, p(name), s, e, to, hasAudio: info.hasAudio), e - s, i, n, what, p(name));
            out.add((name, p(name)));
          case 'split':
            final every = opts['every'] as double, to = _keepVideo(f.name);
            final sub = Directory(p('أجزاء'))..createSync();
            await run(splitVideo(f.path, '${sub.path}${Platform.pathSeparator}$b - جزء %03d.${to.ext}', every, to, hasAudio: info.hasAudio), dur, i, n, what, null);
            final parts = sub.listSync().whereType<File>().toList()..sort((a, c) => a.path.compareTo(c.path));
            for (final x in parts) {
              out.add((x.uri.pathSegments.last, x.path));
            }
          case 'compress':
            final name = '$b - مضغوط.mp4';
            await run(compressVideo(f.path, p(name), opts['level'] as int, maxHeight: opts['max'] as int, hasAudio: info.hasAudio), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'resize':
            final h = opts['h'] as int;
            final name = '$b - ${h}p.mp4';
            await run(resizeVideo(f.path, p(name), h, crf: opts['crf'] as int, hasAudio: info.hasAudio), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'audio':
            if (!info.hasAudio) throw MediaError('«${f.name}» لا يحتوي على صوت');
            final to = opts['to'] as AudioFormat;
            final name = '$b - الصوت.${to.ext}';
            await run(extractAudio(f.path, p(name), to), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'mute':
            final rep = opts['audio'] as String?;
            final name = rep == null ? '$b - بدون صوت.${_keepVideo(f.name).ext}' : '$b - صوت جديد.mp4';
            // الكتم بلا إعادة ترميز سريع، لكنه يحتاج بقاء الصيغة نفسها (WMV أو 3GP تُحوَّل إلى MP4)
            final same = _ext(f.name) == _keepVideo(f.name).ext;
            await run(
                rep != null
                    ? replaceAudio(f.path, rep, p(name))
                    : same
                        ? muteVideo(f.path, p(name))
                        : convertVideo(f.path, p(name), _keepVideo(f.name), hasAudio: false),
                dur,
                i,
                n,
                what,
                p(name));
            out.add((name, p(name)));
          case 'speed':
            final k = opts['k'] as double;
            final name = '$b - سرعة ×${k.toStringAsFixed(k == k.roundToDouble() ? 0 : 2)}.mp4';
            await run(speedVideo(f.path, p(name), k, hasAudio: info.hasAudio), dur / k, i, n, what, p(name));
            out.add((name, p(name)));
          case 'rotate':
            final name = '$b - مدوّر.mp4';
            await run(rotateVideo(f.path, p(name), opts['q'] as int, flipH: opts['fh'] as bool, flipV: opts['fv'] as bool, hasAudio: info.hasAudio), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'frames':
            final at = opts['at'] as double?;
            if (at != null) {
              final name = '$b - صورة ${clock(at).replaceAll(':', '.')}.jpg';
              await run(frameAt(f.path, p(name), at), 0, i, n, what, p(name));
              out.add((name, p(name)));
            } else {
              final sub = Directory(p('صور'))..createSync();
              await run(extractFrames(f.path, '${sub.path}${Platform.pathSeparator}$b - صورة %03d.jpg', opts['every'] as double), dur, i, n, what, null);
              final parts = sub.listSync().whereType<File>().toList()..sort((a, c) => a.path.compareTo(c.path));
              for (final x in parts) {
                out.add((x.uri.pathSegments.last, x.path));
              }
            }
          case 'mark':
            final srt = opts['srt'] as String?;
            if (srt != null) {
              final to = _ext(f.name) == 'mkv' ? 'mkv' : 'mp4';
              final name = '$b - مترجم.$to';
              // الترجمة ما تحتاج إعادة ترميز: سريعة
              // ملفات الترجمة العربية القديمة بترميز ويندوز: تُحوَّل إلى UTF-8 أولاً
              final utf = p('subs_$i.srt');
              await File(utf).writeAsString(decodeText(await File(srt).readAsBytes()), flush: true);
              await run(addSubtitles(f.path, utf, p(name)), 0, i, n, what, p(name));
              out.add((name, p(name)));
            } else {
              final w = info.width > 0 ? info.width : 1280, h = info.height > 0 ? info.height : 720;
              final blank = img.encodePng(img.Image(width: w, height: h, numChannels: 4));
              final logoPath = opts['logo'] as String?;
              final png = await addMark(blank,
                  text: opts['text'] as String,
                  logo: logoPath == null ? null : await File(logoPath).readAsBytes(),
                  place: opts['place'] as MarkPlace,
                  opacity: opts['op'] as double,
                  sizePct: opts['size'] as double,
                  color: opts['color'] as int);
              final ov = p('overlay_$i.png');
              await File(ov).writeAsBytes(png, flush: true);
              final name = '$b - بعلامة.mp4';
              await run(overlayVideo(f.path, ov, p(name), hasAudio: info.hasAudio), dur, i, n, what, p(name));
              out.add((name, p(name)));
            }
          case 'gif':
            final s = opts['start'] as double, e = opts['end'] as double;
            final name = '$b.gif';
            await run(videoToGif(f.path, p(name), start: s, duration: e - s, width: opts['w'] as int, fps: opts['fps'] as int), e - s, i, n, what, p(name));
            out.add((name, p(name)));
          case 'color':
            final name = '$b - ألوان معدّلة.mp4';
            await run(colorVideo(f.path, p(name), brightness: opts['b'] as double, contrast: opts['c'] as double, saturation: opts['s'] as double, hasAudio: info.hasAudio),
                dur, i, n, what, p(name));
            out.add((name, p(name)));
        }
      }
      return out;
    } finally {
      watch.cancel();
    }
  });
  if (outs == null || !context.mounted) return;
  if (t.id == 'compress') {
    final before = files.fold<int>(0, (s, f) => s + f.size);
    final after = outs.fold<int>(0, (s, o) => s + (File(o.$2).existsSync() ? File(o.$2).lengthSync() : 0));
    _snack(context, 'الحجم قبل الضغط ${formatSize(before)} ← بعده ${formatSize(after)}');
  }
  await deliverOutputFiles(context, outs, op: t.title, changes: ['${counted(files.length, 'مقطع')}']);
}

/// خيارات أداة الفيديو.
class _VideoOptions extends StatefulWidget {
  const _VideoOptions({required this.tool, required this.files, required this.infos});
  final VideoTool tool;
  final List<StoredFile> files;
  final List<MediaInfo> infos;
  @override
  State<_VideoOptions> createState() => _VideoOptionsState();
}

class _VideoOptionsState extends State<_VideoOptions> {
  VideoFormat _vf = VideoFormat.mp4;
  AudioFormat _af = AudioFormat.mp3;
  final _start = TextEditingController(text: '0:00'), _end = TextEditingController(), _every = TextEditingController(text: '60');
  final _at = TextEditingController(text: '0:01');
  bool _single = true;
  int _level = 2, _max = 0, _h = 720, _crf = 23, _q = 1, _gifW = 480, _fps = 12;
  bool _fh = false, _fv = false;
  double _k = 2, _b = 0, _c = 1, _s = 1;
  String? _audio, _audioName, _srt, _srtName, _logo, _logoName;
  final _text = TextEditingController();
  MarkPlace _place = MarkPlace.bottomRight;
  double _op = 0.7, _size = 5;
  int _color = 0xFFFFFFFF;
  bool _sub = false;
  String? _err;

  double get _dur => widget.infos.first.duration;

  @override
  void initState() {
    super.initState();
    _end.text = clock(_dur);
    if (widget.tool.id == 'gif') _end.text = clock(_dur > 6 ? 6 : _dur);
  }

  @override
  void dispose() {
    for (final c in [_start, _end, _every, _at, _text]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _row(String label, double v, double min, double max, ValueChanged<double> on, String shown) => Row(children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(child: Slider(min: min, max: max, value: v.clamp(min, max), onChanged: on)),
        SizedBox(width: 56, child: Text(shown, textAlign: TextAlign.center)),
      ]);

  Map<String, Object?>? _collect() {
    String? bad;
    Map<String, Object?>? res;
    switch (widget.tool.id) {
      case 'convert':
        res = {'to': _vf};
      case 'trim' || 'gif':
        // النهاية المكتوبة تلقائياً مقرّبة لأقرب ثانية: إذا لم تُغيَّر تعني آخر المقطع بالضبط
        final s = parseClock(_start.text), e = _end.text.trim() == clock(_dur) ? _dur : parseClock(_end.text);
        if (s == null || e == null) {
          bad = 'اكتب الوقت مثل 1:30 (دقيقة وثلاثون ثانية) أو 90';
        } else if (e <= s) {
          bad = 'وقت النهاية يجب أن يكون بعد البداية';
        } else if (s >= _dur) {
          bad = 'البداية بعد نهاية المقطع (${clock(_dur)})';
        } else {
          res = {'start': s, 'end': e > _dur ? _dur : e, 'w': _gifW, 'fps': _fps};
        }
      case 'split':
        final v = parseClock(_every.text);
        if (v == null || v < 1) {
          bad = 'اكتب طول الجزء بالثواني (مثل 60) أو بالدقائق (مثل 1:00)';
        } else if (v >= _dur) {
          bad = 'طول الجزء أطول من المقطع (${clock(_dur)})';
        } else {
          res = {'every': v};
        }
      case 'compress':
        res = {'level': _level, 'max': _max};
      case 'resize':
        res = {'h': _h, 'crf': _crf};
      case 'audio':
        res = {'to': _af};
      case 'mute':
        res = {'audio': _audio};
      case 'speed':
        res = {'k': _k};
      case 'rotate':
        if (_q == 0 && !_fh && !_fv) {
          bad = 'اختر تدويراً أو قلباً';
        } else {
          res = {'q': _q, 'fh': _fh, 'fv': _fv};
        }
      case 'frames':
        if (_single) {
          final a = parseClock(_at.text);
          if (a == null || a > _dur + 0.5) {
            bad = 'اكتب وقتاً داخل المقطع (حتى ${clock(_dur)})';
          } else {
            // آخر لحظة في المقطع بعد آخر إطار: نأخذ آخر إطار فعلي
            res = {'at': a > _dur - 0.1 ? (_dur - 0.1).clamp(0.0, _dur) : a};
          }
        } else {
          final v = parseClock(_every.text);
          if (v == null || v <= 0) {
            bad = 'اكتب كل كم ثانية تؤخذ صورة';
          } else if (_dur / v > 500) {
            bad = 'ستنتج صور كثيرة جداً (${(_dur / v).round()}): زِد المدة بين الصور';
          } else {
            res = {'every': v, 'at': null};
          }
        }
      case 'mark':
        if (_sub) {
          if (_srt == null) {
            bad = 'اختر ملف الترجمة (SRT)';
          } else {
            res = {'srt': _srt};
          }
        } else if (_text.text.trim().isEmpty && _logo == null) {
          bad = 'اكتب نصاً أو اختر شعاراً';
        } else {
          res = {'srt': null, 'text': _text.text, 'logo': _logo, 'place': _place, 'op': _op, 'size': _size, 'color': _color};
        }
      case 'color':
        res = {'b': _b, 'c': _c, 's': _s};
      default:
        // الدمج بلا خيارات: يبدأ مباشرة
        res = const {};
    }
    if (bad != null) setState(() => _err = bad);
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tool;
    final cs = Theme.of(context).colorScheme;
    final i0 = widget.infos.first;
    final colors = <(int, String)>[(0xFFFFFFFF, 'أبيض'), (0xFFFFD54F, 'أصفر'), (0xFF000000, 'أسود'), (0xFFD32F2F, 'أحمر')];
    Widget note(String s) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.5)));
    final body = <Widget>[
      Text(t.title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 4),
      Text(
          widget.files.length > 1
              ? '${counted(widget.files.length, 'مقطع')} • ستُطبَّق الخيارات على الكل'
              : '${widget.files.first.name}\n${clock(i0.duration)} • ${ltr('${i0.width}×${i0.height}')} • ${formatSize(widget.files.first.size)}${i0.hasAudio ? '' : ' • بلا صوت'}',
          style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
      const SizedBox(height: 12),
      ...switch (t.id) {
        'convert' => [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in VideoFormat.values) ChoiceChip(key: Key('vidfmt_${f.ext}'), label: Text(f.label), selected: _vf == f, onSelected: (_) => setState(() => _vf = f)),
            ]),
            note('MP4 يعمل على كل الأجهزة. WEBM للمواقع، وAVI للأجهزة القديمة.'),
          ],
        'trim' || 'gif' => [
            Row(children: [
              Expanded(child: TextField(key: const Key('vid_start'), controller: _start, decoration: const InputDecoration(labelText: 'من (د:ث)'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(key: const Key('vid_end'), controller: _end, decoration: InputDecoration(labelText: 'إلى (د:ث)', helperText: 'المدة ${clock(_dur)}'))),
            ]),
            if (t.id == 'gif') ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final w in const [320, 480, 640]) ChoiceChip(label: Text('عرض $w'), selected: _gifW == w, onSelected: (_) => setState(() => _gifW = w)),
              ]),
              Wrap(spacing: 8, children: [
                for (final f in const [8, 12, 15]) ChoiceChip(label: Text('$f إطاراً/ث'), selected: _fps == f, onSelected: (_) => setState(() => _fps = f)),
              ]),
              note('الأقصر والأصغر عرضاً = ملف أخف. ست ثوانٍ بعرض 480 تكفي غالباً.'),
            ],
          ],
        'split' => [
            TextField(key: const Key('vid_every'), controller: _every, decoration: const InputDecoration(labelText: 'طول كل جزء (ثوانٍ، أو د:ث)')),
            note('مثال: 60 = جزء كل دقيقة. الجزء الأخير بالمتبقي.'),
          ],
        'compress' => [
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 1, label: Text('خفيف')), ButtonSegment(value: 2, label: Text('متوسط')), ButtonSegment(value: 3, label: Text('قوي'))],
              selected: {_level},
              onSelectionChanged: (v) => setState(() => _level = v.first),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (v, l) in const [(0, 'الدقة كما هي'), (1080, 'حتى 1080'), (720, 'حتى 720'), (480, 'حتى 480')])
                ChoiceChip(label: Text(l), selected: _max == v, onSelected: (_) => setState(() => _max = v)),
            ]),
            note('المتوسط مع 720 مناسب للإرسال عبر واتساب دون فرق واضح.'),
          ],
        'resize' => [
            Wrap(spacing: 8, children: [
              for (final h in const [1080, 720, 480, 360]) ChoiceChip(label: Text('${h}p'), selected: _h == h, onSelected: (_) => setState(() => _h = h)),
            ]),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 18, label: Text('جودة عالية')), ButtonSegment(value: 23, label: Text('متوازنة')), ButtonSegment(value: 28, label: Text('حجم أصغر'))],
              selected: {_crf},
              onSelectionChanged: (v) => setState(() => _crf = v.first),
            ),
          ],
        'audio' => [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in AudioFormat.values) ChoiceChip(label: Text(f.label), selected: _af == f, onSelected: (_) => setState(() => _af = f)),
            ]),
            note('MP3 يعمل في كل مكان. WAV وFLAC بلا فقدان في الجودة (حجم أكبر).'),
          ],
        'mute' => [
            RadioListTile<bool>(value: true, groupValue: _audio == null, onChanged: (_) => setState(() {
                  _audio = null;
                  _audioName = null;
                }), title: const Text('كتم الصوت (بدون صوت)')),
            RadioListTile<bool>(
              key: const Key('vid_new_audio'),
              value: false,
              groupValue: _audio == null,
              onChanged: (_) async {
                final f = await pickStoredFiles(context, kinds: {FileKind.audio}, multiple: false, title: 'اختر الملف الصوتي الجديد');
                if (f.isNotEmpty && mounted) {
                  setState(() {
                    _audio = f.first.path;
                    _audioName = f.first.name;
                  });
                }
              },
              title: Text(_audioName == null ? 'استبدال الصوت بملف…' : 'الصوت الجديد: $_audioName'),
            ),
            note('عند الاستبدال يأخذ الفيديو طول الأقصر منهما.'),
          ],
        'speed' => [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in const [0.25, 0.5, 0.75, 1.25, 1.5, 2.0, 3.0, 4.0])
                ChoiceChip(label: Text('×${k.toString().replaceAll(RegExp(r'\.0$'), '')}'), selected: _k == k, onSelected: (_) => setState(() => _k = k)),
            ]),
            note('أقل من 1 = إبطاء، وأكثر من 1 = تسريع. المدة الجديدة: ${clock(_dur / _k)}.'),
          ],
        'rotate' => [
            Wrap(spacing: 8, children: [
              for (final (v, l) in const [(0, 'بدون'), (1, '90° يميناً'), (2, '180°'), (3, '90° يساراً')]) ChoiceChip(label: Text(l), selected: _q == v, onSelected: (_) => setState(() => _q = v)),
            ]),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: _fh, onChanged: (v) => setState(() => _fh = v!), title: const Text('قلب أفقي (مرآة)')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: _fv, onChanged: (v) => setState(() => _fv = v!), title: const Text('قلب عمودي')),
          ],
        'frames' => [
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: true, label: Text('صورة واحدة')), ButtonSegment(value: false, label: Text('صورة كل مدة'))],
              selected: {_single},
              onSelectionChanged: (v) => setState(() => _single = v.first),
            ),
            const SizedBox(height: 8),
            if (_single)
              TextField(key: const Key('vid_at'), controller: _at, decoration: InputDecoration(labelText: 'الوقت (د:ث)', helperText: 'المدة ${clock(_dur)}'))
            else
              TextField(key: const Key('vid_every'), controller: _every, decoration: const InputDecoration(labelText: 'صورة كل (ثانية)')),
          ],
        'mark' => [
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: false, label: Text('نص أو شعار')), ButtonSegment(value: true, label: Text('ملف ترجمة SRT'))],
              selected: {_sub},
              onSelectionChanged: (v) => setState(() => _sub = v.first),
            ),
            const SizedBox(height: 8),
            if (_sub) ...[
              OutlinedButton.icon(
                key: const Key('vid_srt'),
                icon: const Icon(Icons.subtitles_rounded),
                label: Text(_srtName ?? 'اختر ملف الترجمة (SRT)'),
                onPressed: () async {
                  final f = await pickStoredFiles(context, kinds: {FileKind.text}, multiple: false, title: 'اختر ملف الترجمة (SRT)');
                  if (f.isEmpty || !mounted) return;
                  final ok = f.first.name.toLowerCase().endsWith('.srt');
                  setState(() {
                    _err = ok ? null : 'هذا ليس ملف ترجمة: اختر ملفاً ينتهي بـ .srt';
                    if (ok) {
                      _srt = f.first.path;
                      _srtName = f.first.name;
                    }
                  });
                },
              ),
              note('تُضاف الترجمة مساراً يمكن إظهاره أو إخفاؤه من المشغّل، دون إعادة ترميز الفيديو.'),
            ] else ...[
              TextField(key: const Key('vid_mark_text'), controller: _text, decoration: const InputDecoration(labelText: 'النص (اختياري)')),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.image_rounded),
                label: Text(_logoName == null ? 'إضافة شعار (اختياري)' : 'الشعار: $_logoName'),
                onPressed: () async {
                  final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر الشعار');
                  if (f.isNotEmpty && mounted) {
                    setState(() {
                      _logo = f.first.path;
                      _logoName = f.first.name;
                    });
                  }
                },
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<MarkPlace>(
                initialValue: _place,
                decoration: const InputDecoration(labelText: 'المكان'),
                items: [for (final p in MarkPlace.values) DropdownMenuItem(value: p, child: Text(p.label))],
                onChanged: (v) => setState(() => _place = v!),
              ),
              _row('الشفافية', _op, 0.1, 1, (v) => setState(() => _op = v), '${(_op * 100).round()}٪'),
              _row('الحجم', _size, 2, 15, (v) => setState(() => _size = v), _size.toStringAsFixed(0)),
              Wrap(spacing: 8, children: [
                for (final (c, l) in colors)
                  ChoiceChip(avatar: CircleAvatar(backgroundColor: Color(c), radius: 8), label: Text(l), selected: _color == c, onSelected: (_) => setState(() => _color = c)),
              ]),
            ],
          ],
        'color' => [
            _row('السطوع', _b, -0.4, 0.4, (v) => setState(() => _b = v), (_b * 100).round().toString()),
            _row('التباين', _c, 0.5, 2, (v) => setState(() => _c = v), '${(_c * 100).round()}٪'),
            _row('الألوان', _s, 0, 2.5, (v) => setState(() => _s = v), '${(_s * 100).round()}٪'),
          ],
        'merge' => [note('الترتيب حسب اختيارك. تأخذ كل المقاطع أبعاد المقطع الأول (${ltr('${i0.width}×${i0.height}')}) بإطار أسود عند اختلاف النسبة.')],
        _ => const <Widget>[],
      },
      if (_err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_err!, style: TextStyle(color: cs.error))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء'))),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: FilledButton.icon(
            key: const Key('vidtool_go'),
            icon: const Icon(Icons.check_rounded),
            label: Text(widget.files.length > 1 && t.id != 'merge' ? 'تطبيق على ${counted(widget.files.length, 'مقطع', gen: true)}' : 'تطبيق'),
            onPressed: () {
              final o = _collect();
              if (o != null) Navigator.pop(context, o);
            },
          ),
        ),
      ]),
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
      ),
    );
  }
}

/// للاختبار: صورة فارغة شفافة بالأبعاد.
Uint8List blankOverlay(int w, int h) => img.encodePng(img.Image(width: w, height: h, numChannels: 4));
