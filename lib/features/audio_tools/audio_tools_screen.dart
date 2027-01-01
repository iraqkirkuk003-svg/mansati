import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/ai/speech.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/media/media_commands.dart';
import '../../core/media/media_runner.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/tools_page.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';

class AudioTool {
  const AudioTool(this.id, this.icon, this.title, this.help, {this.batch = true, this.online = false});
  final String id;
  final IconData icon;
  final String title, help;
  final bool batch, online;
}

const audioTools = <AudioTool>[
  AudioTool('convert', Icons.swap_horiz_rounded, 'تحويل الصيغة', 'إلى MP3 أو WAV أو AAC أو FLAC أو M4A أو OGG أو OPUS، لملف واحد أو عدة ملفات.'),
  AudioTool('trim', Icons.content_cut_rounded, 'قص وتقسيم', 'يأخذ جزءاً بين وقتين، أو يقسم الملف إلى أجزاء متساوية.', batch: false),
  AudioTool('merge', Icons.queue_music_rounded, 'دمج الملفات', 'يجمع عدة ملفات صوتية بالترتيب في ملف واحد.'),
  AudioTool('compress', Icons.compress_rounded, 'ضغط الصوت', 'يقلّل الحجم بمعدل تختاره، وأحادي للكلام لحجم أصغر.'),
  AudioTool('extract', Icons.movie_filter_rounded, 'استخراج الصوت من الفيديو', 'يحفظ صوت المقطع ملفاً مستقلاً.'),
  AudioTool('volume', Icons.volume_up_rounded, 'رفع وخفض الصوت', 'يرفع أو يخفض بالديسيبل، أو يوحّد العلو لمستوى مريح.'),
  AudioTool('denoise', Icons.noise_aware_rounded, 'إزالة الضوضاء', 'يخفّف الوشيش والضجيج الثابت ويحسّن وضوح الكلام.'),
  AudioTool('speed', Icons.speed_rounded, 'تغيير السرعة', 'أسرع أو أبطأ دون أن تتغير النبرة.'),
  AudioTool('record', Icons.mic_rounded, 'تسجيل صوتي', 'يسجّل من الميكروفون بإيقاف مؤقت واستئناف، ويحفظ في نيكسا.', batch: false),
  AudioTool('stt', Icons.record_voice_over_rounded, 'الصوت إلى نص', 'يكتب الكلام العربي أو الإنكليزي نصاً، مع التوقيت اختيارياً (يحتاج إنترنت).', batch: false, online: true),
  AudioTool('tts', Icons.campaign_rounded, 'النص إلى صوت', 'يقرأ النص العربي أو الإنكليزي بصوت طبيعي ويحفظه ملفاً (يحتاج إنترنت).', batch: false, online: true),
  AudioTool('pitch', Icons.graphic_eq_rounded, 'تعديل النبرة', 'أحدّ أو أغلظ بأنصاف الدرجات دون تغيير السرعة.'),
  AudioTool('silence', Icons.space_bar_rounded, 'إزالة الصمت', 'يحذف فترات السكوت الطويلة من التسجيل.'),
  AudioTool('vocals', Icons.mic_external_on_rounded, 'فصل الصوت البشري', 'تقريبي للتسجيلات الستيريو: يُبقي الصوت في الوسط، أو يحذفه ليبقى اللحن.'),
];

void _snack(BuildContext context, String t) => messengerOf(context)?.showSnackBar(SnackBar(content: Text(t)));

/// مجموعات الأدوات بالترتيب الظاهر في الشاشة.
const audioToolGroups = <(String, List<String>)>[
  ('القص والصيغة', ['convert', 'trim', 'merge', 'compress', 'extract']),
  ('تحسين الصوت', ['volume', 'denoise', 'silence', 'speed', 'pitch', 'vocals']),
  ('التسجيل والنص', ['record', 'stt', 'tts']),
];

/// أدوات الصوت: كل المعالجة على الجهاز، عدا «الصوت إلى نص» و«النص إلى صوت»، والأصل لا يتغير أبداً.
class AudioToolsScreen extends StatelessWidget {
  const AudioToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => ToolsPage(
        section: 'الصوت',
        title: 'أدوات الصوت',
        kinds: const {FileKind.audio},
        sets: [
          for (final (name, ids) in audioToolGroups)
            ToolSet(name, [
              for (final id in ids)
                if (audioTools.where((t) => t.id == id).firstOrNull case final t?)
                  ToolItem(key: Key('audtool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, online: t.online, onTap: (c) => runAudioTool(c, t)),
            ]),
        ],
      );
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

AudioFormat _keep(String name) => AudioFormat.values.where((f) => f.ext == _ext(name)).firstOrNull ?? AudioFormat.mp3;

Future<Directory> _work() async {
  final d = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_audio_${DateTime.now().microsecondsSinceEpoch}');
  await d.create(recursive: true);
  return d;
}

Future<void> runAudioTool(BuildContext context, AudioTool t) async {
  if (t.id == 'record') {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const RecorderScreen()));
    return;
  }
  if (t.id == 'tts') {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TtsScreen()));
    return;
  }
  final kinds = t.id == 'extract' ? {FileKind.video} : {FileKind.audio, FileKind.video};
  final files = await pickStoredFiles(context, kinds: kinds, multiple: t.batch,
      title: t.id == 'merge' ? 'اختر الملفات المراد دمجها (بالترتيب)' : (t.id == 'extract' ? 'اختر مقطع الفيديو' : 'اختر الملف الصوتي'));
  if (files.isEmpty || !context.mounted) return;
  if (t.id == 'merge' && files.length < 2) return _snack(context, 'اختر ملفين أو أكثر للدمج');
  final List<MediaInfo> infos;
  try {
    infos = [for (final f in files) await probeMedia(f.path)];
  } catch (e) {
    if (context.mounted) _snack(context, friendlyError(e));
    return;
  }
  final silent = [for (var i = 0; i < files.length; i++) if (!infos[i].hasAudio) files[i].name];
  if (silent.isNotEmpty) {
    if (context.mounted) _snack(context, 'لا يحتوي على صوت: ${silent.join('، ')}');
    return;
  }
  if (!context.mounted) return;
  if (t.id == 'stt') return _transcribe(context, files.first, infos.first);
  final opts = await showModalBottomSheet<Map<String, Object?>>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _AudioOptions(tool: t, files: files, infos: infos),
  );
  if (opts == null || !context.mounted) return;

  final outs = await runTask<List<(String, String)>>(context, 'جارٍ تنفيذ «${t.title}»…', (task) async {
    final work = await _work();
    final cancel = Completer<void>();
    final watch = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (task.cancelled && !cancel.isCompleted) cancel.complete();
    });
    String p(String n) => '${work.path}${Platform.pathSeparator}$n';
    final out = <(String, String)>[];
    try {
      Future<void> run(List<String> args, double total, int i, int n, String what, String? o) => runFfmpeg(args,
          total: total, cancel: cancel.future, output: o, onProgress: (v) => task.update(((i + v) * 1000).round(), n * 1000, what));
      if (t.id == 'merge') {
        final f = opts['to'] as AudioFormat;
        final name = 'صوت مدموج (${files.length}).${f.ext}';
        await run(mergeAudio([for (final x in files) x.path], p(name), f), infos.fold<double>(0, (s, e) => s + e.duration), 0, 1, 'جارٍ الدمج…', p(name));
        return [(name, p(name))];
      }
      for (var i = 0; i < files.length; i++) {
        if (task.cancelled) break;
        final f = files[i], info = infos[i], b = _base(f.name), n = files.length, dur = info.duration;
        final what = n > 1 ? '${i + 1} من $n: ${f.name}' : f.name;
        final keep = _keep(f.name);
        switch (t.id) {
          case 'convert':
            final to = opts['to'] as AudioFormat;
            final name = '$b.${to.ext}';
            await run(convertAudio(f.path, p(name), to, kbps: opts['kbps'] as int), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'trim':
            if (opts['every'] != null) {
              final sub = Directory(p('أجزاء'))..createSync();
              await run(splitAudio(f.path, '${sub.path}${Platform.pathSeparator}$b - جزء %03d.${keep.ext}', opts['every'] as double, keep), dur, i, n, what, null);
              final parts = sub.listSync().whereType<File>().toList()..sort((a, c) => a.path.compareTo(c.path));
              for (final x in parts) {
                out.add((x.uri.pathSegments.last, x.path));
              }
            } else {
              final s = opts['start'] as double, e = opts['end'] as double;
              final name = '$b - مقصوص.${keep.ext}';
              await run(trimAudio(f.path, p(name), s, e, keep), e - s, i, n, what, p(name));
              out.add((name, p(name)));
            }
          case 'compress':
            final to = opts['to'] as AudioFormat;
            final name = '$b - مضغوط.${to.ext}';
            await run(compressAudio(f.path, p(name), opts['kbps'] as int, mono: opts['mono'] as bool, f: to), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'extract':
            final to = opts['to'] as AudioFormat;
            final name = '$b - الصوت.${to.ext}';
            await run(extractAudio(f.path, p(name), to), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'volume':
            final norm = opts['norm'] as bool, db = opts['db'] as double;
            final name = '$b - ${norm ? 'موحّد العلو' : (db >= 0 ? 'أعلى' : 'أخفض')}.${keep.ext}';
            await run(volumeAudio(f.path, p(name), keep, db: db, normalize: norm), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'denoise':
            final name = '$b - بدون ضوضاء.${keep.ext}';
            await run(denoiseAudio(f.path, p(name), keep, opts['level'] as int), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'speed':
            final k = opts['k'] as double;
            final name = '$b - سرعة ×${k.toString().replaceAll(RegExp(r'\.0$'), '')}.${keep.ext}';
            await run(speedAudio(f.path, p(name), k, keep), dur / k, i, n, what, p(name));
            out.add((name, p(name)));
          case 'pitch':
            final st = opts['st'] as double;
            final name = '$b - نبرة ${st > 0 ? '+' : ''}${st.round()}.${keep.ext}';
            await run(pitchAudio(f.path, p(name), st, keep), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'silence':
            final name = '$b - بدون صمت.${keep.ext}';
            await run(removeSilence(f.path, p(name), keep, threshold: opts['db'] as double, minSilence: opts['min'] as double), dur, i, n, what, p(name));
            out.add((name, p(name)));
          case 'vocals':
            final v = opts['vocals'] as bool;
            final name = '$b - ${v ? 'الصوت البشري' : 'اللحن بدون صوت'}.${keep.ext}';
            await run(separateVocals(f.path, p(name), keep, vocals: v), dur, i, n, what, p(name));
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
  await deliverOutputFiles(context, outs, op: t.title, changes: ['${counted(files.length, 'ملف')}']);
}

/// الصوت ← نص: يضغط الملف لصوت كلام أحادي (حتى يدخل بحد الخدمة) ويقسمه إذا طويل، ثم يكتبه.
Future<void> _transcribe(BuildContext context, StoredFile f, MediaInfo info) async {
  if (!speechToTextAvailable) return _snack(context, 'خدمة تحويل الصوت إلى نص غير مفعّلة في هذه النسخة');
  final lang = await showModalBottomSheet<(String?, bool)>(
    context: context,
    builder: (ctx) => _SttOptions(name: f.name, duration: info.duration),
  );
  if (lang == null || !context.mounted) return;
  final text = await runTask<String>(context, 'جارٍ تحويل الكلام إلى نص…', (task) async {
    final work = await _work();
    const chunk = 600.0; // 10 دقائق لكل طلب
    final n = (info.duration / chunk).ceil().clamp(1, 1000);
    final parts = <String>[];
    for (var i = 0; i < n; i++) {
      if (task.cancelled) break;
      task.update(i, n, n > 1 ? 'الجزء ${i + 1} من $n' : f.name);
      final part = '${work.path}${Platform.pathSeparator}part_$i.mp3';
      final start = i * chunk, end = ((i + 1) * chunk).clamp(0, info.duration).toDouble();
      // أحادي 16 كيلوهرتز 48 ك.ب/ث: عشر دقائق ≈ 3.6 ميغابايت (أقل بكثير من حد 24)
      await runFfmpeg(['-y', '-hide_banner', '-ss', secs(start), '-to', secs(end), '-i', f.path, '-vn', '-ac', '1', '-ar', '16000', '-c:a', 'libmp3lame', '-b:a', '48k', part], output: part);
      final t = await transcribe(part, language: lang.$1, timestamps: lang.$2);
      if (lang.$2 && n > 1) {
        parts.add('— ${clock(start)} —\n$t');
      } else {
        parts.add(t);
      }
    }
    task.update(n, n);
    return parts.where((x) => x.trim().isNotEmpty).join('\n\n');
  });
  if (text == null || !context.mounted) return;
  if (text.trim().isEmpty) return _snack(context, 'لم يُعثر على كلام في التسجيل');
  await Navigator.push(context, MaterialPageRoute(builder: (_) => _TextResult(title: 'النص من «${f.name}»', text: text, base: _base(f.name))));
}

class _SttOptions extends StatefulWidget {
  const _SttOptions({required this.name, required this.duration});
  final String name;
  final double duration;
  @override
  State<_SttOptions> createState() => _SttOptionsState();
}

class _SttOptionsState extends State<_SttOptions> {
  String? _lang = 'ar';
  bool _times = false;
  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الصوت إلى نص', style: Theme.of(context).textTheme.titleLarge),
            Text('${widget.name} • ${clock(widget.duration)}'),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final (v, l) in const [('ar', 'العربية'), ('en', 'الإنكليزية'), (null, 'تعرّف تلقائي')])
                ChoiceChip(label: Text(l), selected: _lang == v, onSelected: (_) => setState(() => _lang = v)),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _times, onChanged: (v) => setState(() => _times = v), title: const Text('مع توقيت كل جملة')),
            Text('يُرسل الصوت إلى خدمة التعرّف على الكلام (Groq) ولا يُحفظ عندها. الدقة أعلى مع التسجيل الواضح.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5)),
            const SizedBox(height: 12),
            FilledButton.icon(key: const Key('stt_go'), onPressed: () => Navigator.pop(context, (_lang, _times)), icon: const Icon(Icons.check_rounded), label: const Text('ابدأ')),
          ]),
        ),
      );
}

/// النص الناتج: نسخ، أو حفظ ملفاً نصياً أو وورد.
class _TextResult extends StatelessWidget {
  const _TextResult({required this.title, required this.text, required this.base});
  final String title, text, base;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis), actions: [
          IconButton(
            tooltip: 'نسخ النص',
            icon: const Icon(Icons.copy_rounded),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) _snack(context, 'نُسخ النص');
            },
          ),
          IconButton(
            tooltip: 'حفظ ملفاً نصياً في نيكسا',
            icon: const Icon(Icons.save_rounded),
            onPressed: () => deliverOutputs(context, [('$base - نص.txt', Uint8List.fromList(utf8.encode(text)))], op: 'الصوت إلى نص'),
          ),
        ]),
        body: ListView(padding: const EdgeInsets.all(18), children: [SelectableText(text, key: const Key('stt_text'), style: const TextStyle(fontSize: 16, height: 1.8))]),
      );
}

/// تسجيل صوتي من الميكروفون: بدء، إيقاف مؤقت، استئناف، إنهاء وحفظ، أو إلغاء.
class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});
  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  final _rec = AudioRecorder();
  RecordState _state = RecordState.stop;
  Duration _t = Duration.zero;
  Timer? _timer;
  double _level = 0;
  StreamSubscription<Amplitude>? _amp;
  String? _path;

  @override
  void dispose() {
    _timer?.cancel();
    _amp?.cancel();
    _rec.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (!await _rec.hasPermission()) {
        if (mounted) _snack(context, 'اسمح لنيكسا باستخدام الميكروفون من إعدادات الجهاز');
        return;
      }
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}${Platform.pathSeparator}nexa_rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100), path: _path!);
      _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 120)).listen((a) {
        if (mounted) setState(() => _level = ((a.current + 50) / 50).clamp(0.0, 1.0));
      });
      _tick();
      if (mounted) setState(() => _state = RecordState.record);
    } catch (e) {
      if (mounted) _snack(context, 'تعذّر بدء التسجيل: ${friendlyError(e)}');
    }
  }

  void _tick() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_state == RecordState.record && mounted) setState(() => _t += const Duration(seconds: 1));
    });
  }

  Future<void> _pause() async {
    if (_state == RecordState.record) {
      await _rec.pause();
      if (mounted) setState(() => _state = RecordState.pause);
    } else if (_state == RecordState.pause) {
      await _rec.resume();
      if (mounted) setState(() => _state = RecordState.record);
    }
  }

  Future<void> _finish() async {
    final p = await _rec.stop();
    _timer?.cancel();
    await _amp?.cancel();
    if (mounted) setState(() => _state = RecordState.stop);
    if (p == null || !File(p).existsSync() || !mounted) return;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name = 'تسجيل ${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}${two(now.minute)}.m4a';
    await deliverOutputFiles(context, [(name, p)], op: 'تسجيل صوتي', changes: ['المدة ${clock(_t.inSeconds.toDouble())}']);
    if (mounted) setState(() => _t = Duration.zero);
  }

  Future<void> _cancel() async {
    await _rec.cancel();
    _timer?.cancel();
    await _amp?.cancel();
    if (mounted) setState(() {
      _state = RecordState.stop;
      _t = Duration.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rec = _state == RecordState.record, paused = _state == RecordState.pause, idle = _state == RecordState.stop;
    return PopScope(
      canPop: idle,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        await _cancel();
        if (context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('تسجيل صوتي')),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(clock(_t.inSeconds.toDouble()), key: const Key('rec_time'), style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(rec ? 'جارٍ التسجيل…' : (paused ? 'متوقف مؤقتاً' : 'اضغط الزر لبدء التسجيل'), style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 18),
            SizedBox(width: 220, child: LinearProgressIndicator(value: rec ? _level : 0, minHeight: 8, borderRadius: BorderRadius.circular(6))),
            const SizedBox(height: 28),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (!idle)
                IconButton.filledTonal(key: const Key('rec_cancel'), tooltip: 'إلغاء التسجيل وحذفه', iconSize: 30, onPressed: () async {
                  if (await confirmDanger(context, title: 'حذف هذا التسجيل؟', note: 'لم يُحفظ بعد، ولا يمكن إرجاعه.') && mounted) await _cancel();
                }, icon: const DangerIcon(Icons.delete_outline_rounded)),
              const SizedBox(width: 18),
              IconButton.filled(
                key: const Key('rec_main'),
                tooltip: idle ? 'بدء التسجيل' : 'إنهاء التسجيل وحفظه',
                iconSize: 46,
                style: IconButton.styleFrom(backgroundColor: idle ? cs.error : cs.primary, foregroundColor: idle ? cs.onError : cs.onPrimary),
                onPressed: idle ? _start : _finish,
                icon: Icon(idle ? Icons.mic_rounded : Icons.stop_rounded),
              ),
              const SizedBox(width: 18),
              if (!idle)
                IconButton.filledTonal(key: const Key('rec_pause'), tooltip: rec ? 'إيقاف مؤقت' : 'استئناف', iconSize: 30, onPressed: _pause, icon: Icon(rec ? Icons.pause_rounded : Icons.play_arrow_rounded)),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// النص إلى صوت (Gemini): نص، صوت، وحفظ WAV أو MP3.
class TtsScreen extends StatefulWidget {
  const TtsScreen({super.key, this.initialText = '', this.title = 'النص إلى صوت', this.fileBase});
  final String initialText, title;

  /// اسم الملف الناتج (مثلاً اسم ملف PDF الذي قُرئ).
  final String? fileBase;
  @override
  State<TtsScreen> createState() => _TtsScreenState();
}

class _TtsScreenState extends State<TtsScreen> {
  late final _text = TextEditingController(text: widget.initialText);
  String _voice = ttsVoices.first.$1;
  bool _mp3 = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final t = _text.text.trim();
    if (t.isEmpty) return _snack(context, 'اكتب النص أولاً');
    if (!textToSpeechAvailable) return _snack(context, 'خدمة تحويل النص إلى صوت غير مفعّلة في هذه النسخة');
    final out = await runTask<(String, String)>(context, 'جارٍ تحويل النص إلى صوت…', (task) async {
      final wav = await synthesize(t, voice: _voice);
      final work = await _work();
      final w = '${work.path}${Platform.pathSeparator}كلام.wav';
      await File(w).writeAsBytes(wav, flush: true);
      final first = _base('${widget.fileBase ?? t.split(RegExp(r'\s+')).take(4).join(' ')}.x');
      if (!_mp3) return ('صوت - $first.wav', w);
      final m = '${work.path}${Platform.pathSeparator}كلام.mp3';
      await runFfmpeg(convertAudio(w, m, AudioFormat.mp3, kbps: 128), output: m);
      return ('صوت - $first.mp3', m);
    });
    if (out == null || !mounted) return;
    await deliverOutputFiles(context, [out], op: 'النص إلى صوت', changes: ['${t.length} حرف']);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(key: const Key('tts_text'), controller: _text, minLines: 6, maxLines: 14, decoration: const InputDecoration(labelText: 'النص', hintText: 'اكتب أو الصق النص العربي أو الإنكليزي')),
          const SizedBox(height: 12),
          const Text('الصوت:', style: TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (v, l) in ttsVoices) ChoiceChip(label: Text(l), selected: _voice == v, onSelected: (_) => setState(() => _voice = v)),
          ]),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: true, label: Text('MP3')), ButtonSegment(value: false, label: Text('WAV'))],
            selected: {_mp3},
            onSelectionChanged: (v) => setState(() => _mp3 = v.first),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(key: const Key('tts_go'), onPressed: _go, icon: const Icon(Icons.campaign_rounded), label: const Text('تحويل وحفظ')),
          const SizedBox(height: 8),
          Text('يُرسل النص إلى خدمة Gemini لتوليد الصوت. النص الطويل يُقسَّم ويُجمع تلقائياً.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5)),
        ]),
      );
}

/// خيارات أداة الصوت.
class _AudioOptions extends StatefulWidget {
  const _AudioOptions({required this.tool, required this.files, required this.infos});
  final AudioTool tool;
  final List<StoredFile> files;
  final List<MediaInfo> infos;
  @override
  State<_AudioOptions> createState() => _AudioOptionsState();
}

class _AudioOptionsState extends State<_AudioOptions> {
  AudioFormat _to = AudioFormat.mp3;
  int _kbps = 192, _level = 2;
  bool _mono = false, _norm = false, _split = false, _vocals = true;
  double _db = 6, _k = 1.5, _st = 2, _silDb = -40, _min = 0.6;
  final _start = TextEditingController(text: '0:00'), _end = TextEditingController(), _every = TextEditingController(text: '60');
  String? _err;

  double get _dur => widget.infos.first.duration;

  @override
  void initState() {
    super.initState();
    _end.text = clock(_dur);
    if (widget.tool.id == 'compress') _kbps = 96;
  }

  @override
  void dispose() {
    for (final c in [_start, _end, _every]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _row(String label, double v, double min, double max, ValueChanged<double> on, String shown, {int? div}) => Row(children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(child: Slider(min: min, max: max, divisions: div, value: v.clamp(min, max), onChanged: on)),
        SizedBox(width: 60, child: Text(shown, textAlign: TextAlign.center)),
      ]);

  Map<String, Object?>? _collect() {
    String? bad;
    Map<String, Object?>? res;
    switch (widget.tool.id) {
      case 'convert' || 'extract' || 'merge':
        res = {'to': _to, 'kbps': _kbps};
      case 'trim':
        if (_split) {
          final v = parseClock(_every.text);
          if (v == null || v < 1) {
            bad = 'اكتب طول الجزء بالثواني أو د:ث';
          } else if (v >= _dur) {
            bad = 'طول الجزء أطول من الملف (${clock(_dur)})';
          } else {
            res = {'every': v};
          }
        } else {
          final s = parseClock(_start.text), e = _end.text.trim() == clock(_dur) ? _dur : parseClock(_end.text);
          if (s == null || e == null) {
            bad = 'اكتب الوقت مثل 1:30 أو 90';
          } else if (e <= s) {
            bad = 'وقت النهاية يجب أن يكون بعد البداية';
          } else if (s >= _dur) {
            bad = 'البداية بعد نهاية الملف (${clock(_dur)})';
          } else {
            res = {'every': null, 'start': s, 'end': e > _dur ? _dur : e};
          }
        }
      case 'compress':
        res = {'kbps': _kbps, 'mono': _mono, 'to': _to == AudioFormat.m4a ? AudioFormat.m4a : AudioFormat.mp3};
      case 'volume':
        res = {'db': _db, 'norm': _norm};
      case 'denoise':
        res = {'level': _level};
      case 'speed':
        res = {'k': _k};
      case 'pitch':
        if (_st == 0) {
          bad = 'اختر نبرة غير صفر';
        } else {
          res = {'st': _st};
        }
      case 'silence':
        res = {'db': _silDb, 'min': _min};
      case 'vocals':
        res = {'vocals': _vocals};
    }
    if (bad != null) setState(() => _err = bad);
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tool;
    final cs = Theme.of(context).colorScheme;
    final i0 = widget.infos.first;
    Widget note(String s) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.5)));
    Widget formats({bool all = true}) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in all ? AudioFormat.values : const [AudioFormat.mp3, AudioFormat.m4a])
            ChoiceChip(key: Key('audfmt_${f.ext}'), label: Text(f.label), selected: _to == f, onSelected: (_) => setState(() => _to = f)),
        ]);
    final body = <Widget>[
      Text(t.title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 4),
      Text(widget.files.length > 1 ? '${counted(widget.files.length, 'ملف')} • ستُطبَّق الخيارات على الكل' : '${widget.files.first.name}\n${clock(i0.duration)} • ${formatSize(widget.files.first.size)}',
          style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
      const SizedBox(height: 12),
      ...switch (t.id) {
        'convert' || 'extract' || 'merge' => [
            formats(),
            if (_to == AudioFormat.mp3 || _to == AudioFormat.m4a || _to == AudioFormat.aac)
              Wrap(spacing: 8, children: [
                for (final k in const [128, 192, 256, 320]) ChoiceChip(label: Text('$k ك.ب/ث'), selected: _kbps == k, onSelected: (_) => setState(() => _kbps = k)),
              ]),
            note('MP3 يعمل في كل مكان. WAV وFLAC بلا فقدان في الجودة.'),
          ],
        'trim' => [
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: false, label: Text('قص جزء')), ButtonSegment(value: true, label: Text('تقسيم إلى أجزاء'))],
              selected: {_split},
              onSelectionChanged: (v) => setState(() => _split = v.first),
            ),
            const SizedBox(height: 8),
            if (_split)
              TextField(key: const Key('aud_every'), controller: _every, decoration: const InputDecoration(labelText: 'طول كل جزء (ثوانٍ، أو د:ث)'))
            else
              Row(children: [
                Expanded(child: TextField(key: const Key('aud_start'), controller: _start, decoration: const InputDecoration(labelText: 'من (د:ث)'))),
                const SizedBox(width: 10),
                Expanded(child: TextField(key: const Key('aud_end'), controller: _end, decoration: InputDecoration(labelText: 'إلى (د:ث)', helperText: 'المدة ${clock(_dur)}'))),
              ]),
          ],
        'compress' => [
            formats(all: false),
            Wrap(spacing: 8, children: [
              for (final k in const [32, 64, 96, 128]) ChoiceChip(label: Text('$k ك.ب/ث'), selected: _kbps == k, onSelected: (_) => setState(() => _kbps = k)),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _mono, onChanged: (v) => setState(() => _mono = v), title: const Text('أحادي (للكلام والمحاضرات)')),
            note('64 ك.ب/ث أحادي كافٍ للكلام الواضح بحجم صغير جداً.'),
          ],
        'volume' => [
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _norm, onChanged: (v) => setState(() => _norm = v), title: const Text('توحيد العلو تلقائياً'), subtitle: const Text('مستوى مريح ومتقارب لكل الملفات')),
            if (!_norm) _row('المقدار', _db, -20, 20, (v) => setState(() => _db = v.roundToDouble()), '${_db > 0 ? '+' : ''}${_db.round()} dB', div: 40),
            note('+6 ديسيبل تقريباً ضعف العلو المسموع. الرفع الكبير قد يسبب تشوّهاً.'),
          ],
        'denoise' => [
            SegmentedButton<int>(
              segments: const [ButtonSegment(value: 1, label: Text('خفيف')), ButtonSegment(value: 2, label: Text('متوسط')), ButtonSegment(value: 3, label: Text('قوي'))],
              selected: {_level},
              onSelectionChanged: (v) => setState(() => _level = v.first),
            ),
            note('القوي يزيل ضجيجاً أكثر لكنه قد يغيّر طبيعة الصوت قليلاً.'),
          ],
        'speed' => [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in const [0.5, 0.75, 1.25, 1.5, 2.0, 3.0])
                ChoiceChip(label: Text('×${k.toString().replaceAll(RegExp(r'\.0$'), '')}'), selected: _k == k, onSelected: (_) => setState(() => _k = k)),
            ]),
            note('المدة الجديدة: ${clock(_dur / _k)}.'),
          ],
        'pitch' => [
            _row('النبرة', _st, -12, 12, (v) => setState(() => _st = v.roundToDouble()), '${_st > 0 ? '+' : ''}${_st.round()}', div: 24),
            note('+12 = أحدّ بطبقة كاملة، −12 = أغلظ بطبقة كاملة.'),
          ],
        'silence' => [
            _row('حد الصمت', _silDb, -60, -20, (v) => setState(() => _silDb = v.roundToDouble()), '${_silDb.round()} dB', div: 40),
            _row('أقل مدة', _min, 0.2, 3, (v) => setState(() => _min = (v * 10).round() / 10), '${_min.toStringAsFixed(1)} ث'),
            note('ما هو أهدأ من الحد ولمدة أطول من «أقل مدة» يُحذف. ارفع الحد إذا بقي ضجيج خلفي.'),
          ],
        'vocals' => [
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: true, label: Text('الصوت البشري فقط')), ButtonSegment(value: false, label: Text('اللحن بدون صوت'))],
              selected: {_vocals},
              onSelectionChanged: (v) => setState(() => _vocals = v.first),
            ),
            note('يعمل على التسجيلات الستيريو التي يكون فيها الصوت في الوسط. النتيجة تقريبية وليست فصلاً كاملاً.'),
          ],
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
            key: const Key('audtool_go'),
            icon: const Icon(Icons.check_rounded),
            label: Text(widget.files.length > 1 && t.id != 'merge' ? 'تطبيق على ${counted(widget.files.length, 'ملف', gen: true)}' : 'تطبيق'),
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
