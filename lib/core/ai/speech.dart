import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';

/// الصوت ← نص (Groq Whisper) والنص ← صوت (Gemini). كلاهما يحتاج إنترنت ومفتاحاً مضمّناً بالنسخة.
const _groqKey = String.fromEnvironment('GROQ_API_KEY');
const _geminiKey = String.fromEnvironment('GEMINI_API_KEY');

class SpeechError implements Exception {
  const SpeechError(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

bool get speechToTextAvailable => _groqKey.isNotEmpty;
bool get textToSpeechAvailable => _geminiKey.isNotEmpty;

/// أقصى حجم للملف بطلب واحد (حد Groq المجاني 25 ميغابايت).
const sttMaxBytes = 24 * 1024 * 1024;

String _why(int code, String body) => switch (code) {
      401 || 403 => 'مفتاح الخدمة غير صالح. حدّث البرنامج.',
      413 => 'الملف أكبر من الحد المسموح للخدمة.',
      429 => 'وصلنا إلى حد الاستخدام مؤقتاً. انتظر دقيقة ثم أعد المحاولة.',
      >= 500 => 'الخدمة لا تستجيب الآن. أعد المحاولة بعد قليل.',
      _ => 'تعذّرت المعالجة ($code).',
    };

/// يحوّل ملفاً صوتياً (mp3، wav، m4a، ogg، flac، webm) إلى نص. [language] مثل 'ar' أو 'en' أو null للتعرف التلقائي.
/// يرجع النص، ومع [timestamps] يرجع أسطراً بتوقيت كل جملة.
Future<String> transcribe(String path, {String? language, bool timestamps = false, http.Client? client, String? key}) async {
  final k = key ?? _groqKey;
  if (k.isEmpty) throw const SpeechError('خدمة تحويل الصوت إلى نص غير مفعّلة في هذه النسخة');
  final f = File(path);
  if (await f.length() > sttMaxBytes) throw const SpeechError('الملف أكبر من 24 ميغابايت: اضغطه أو قسّمه أولاً');
  final req = http.MultipartRequest('POST', Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions'))
    ..headers['Authorization'] = 'Bearer $k'
    ..fields['model'] = 'whisper-large-v3'
    ..fields['response_format'] = timestamps ? 'verbose_json' : 'json'
    ..fields['temperature'] = '0';
  if (language != null && language.isNotEmpty) req.fields['language'] = language;
  req.files.add(await http.MultipartFile.fromPath('file', path, filename: 'audio${_dot(path)}'));
  final c = client ?? NexaHttpClient();
  try {
    final r = await http.Response.fromStream(await c.send(req).timeout(const Duration(minutes: 5)));
    if (r.statusCode != 200) throw SpeechError(_why(r.statusCode, r.body), status: r.statusCode);
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (!timestamps) return (j['text'] as String? ?? '').trim();
    final segs = (j['segments'] as List?) ?? const [];
    String t(num s) {
      final x = s.round();
      return '${(x ~/ 60).toString().padLeft(2, '0')}:${(x % 60).toString().padLeft(2, '0')}';
    }

    return [for (final s in segs.cast<Map>()) '[${t(s['start'] as num)}] ${(s['text'] as String).trim()}'].join('\n');
  } on SocketException {
    throw const SpeechError('لا يوجد اتصال بالإنترنت');
  } finally {
    if (client == null) c.close();
  }
}

String _dot(String p) {
  final i = p.lastIndexOf('.');
  return i < 0 ? '.mp3' : p.substring(i).toLowerCase();
}

/// أصوات Gemini الجاهزة (رجالية ونسائية).
const ttsVoices = <(String, String)>[('Kore', 'صوت نسائي هادئ'), ('Zephyr', 'صوت نسائي مشرق'), ('Charon', 'صوت رجالي هادئ'), ('Fenrir', 'صوت رجالي قوي'), ('Puck', 'صوت رجالي مرح')];

/// نماذج الصوت بالترتيب: لكل واحد حد مجاني مستقل، فإذا وصل الأول حده يكمل الذي بعده بالصوت المختار نفسه.
/// (المتاح للمفتاح ويرجع صوتاً عربياً بالتجربة، 30 ديسمبر 2026.)
const ttsModels = ['gemini-3.8-flash-tts', 'gemini-3.8-flash-lite-tts', 'gemini-3.1-flash-tts-preview', 'gemini-2.5-flash-preview-tts'];

/// الانتظار عند الوصول إلى حد الدقيقة (يُبدَّل بالاختبارات).
Future<void> Function(Duration d) ttsWait = Future<void>.delayed;

/// يقرأ جزءاً واحداً ويرجع الصوت ورقم النموذج الذي نجح. كل النماذج على الحد: ننتظر حسب ما تطلبه الخدمة ونعيد مرتين.
Future<(Uint8List, int)> _speakPart(http.Client c, String k, String text, String voice, int first) async {
  for (var round = 0;; round++) {
    SpeechError? last;
    var wait = 1 << 30; // أقصر انتظار طلبته الخدمة بالثواني
    for (var n = 0; n < ttsModels.length; n++) {
      final i = (first + n) % ttsModels.length;
      final http.Response r;
      try {
        r = await c
            .post(Uri.parse('https://generativelanguage.googleapis.com/v1beta/interactions'),
                headers: {'x-goog-api-key': k, 'Content-Type': 'application/json'},
                body: jsonEncode({
                  'model': ttsModels[i],
                  'input': [
                    {
                      'type': 'user_input',
                      'content': [
                        {'type': 'text', 'text': text}
                      ]
                    }
                  ],
                  'response_format': {'type': 'audio'},
                  'generation_config': {
                    'speech_config': [
                      {'voice': voice}
                    ]
                  },
                }))
            .timeout(const Duration(seconds: 90));
      } on TimeoutException {
        last ??= const SpeechError('الخدمة لا تستجيب الآن. أعد المحاولة بعد قليل.', status: 504);
        continue;
      }
      if (r.statusCode == 200) {
        final wav = audioFromInteraction(jsonDecode(utf8.decode(r.bodyBytes)));
        if (wav != null && wavPcm(wav).isNotEmpty) return (wav, i);
        last ??= const SpeechError('لم تُرجع الخدمة صوتاً. أعد المحاولة.');
        continue;
      }
      final e = SpeechError(_why(r.statusCode, r.body), status: r.statusCode);
      if (r.statusCode == 401 || r.statusCode == 403) throw e;
      if (r.statusCode == 429) {
        final s = double.tryParse(r.headers['retry-after'] ?? '')?.ceil() ?? 30;
        if (s < wait) wait = s;
      }
      // رسالة الحد أوضح للمستخدم من غيرها
      if (last == null || r.statusCode == 429) last = e;
    }
    final limited = wait < 1 << 30;
    if (limited && wait > 600) throw const SpeechError('وصلنا إلى الحد المجاني لتحويل النص إلى صوت لهذا اليوم. أعد المحاولة غداً.', status: 429);
    if (round >= 2) throw last!;
    await ttsWait(Duration(seconds: limited ? wait.clamp(3, 65) : 5));
  }
}

/// يحوّل النص إلى كلام ويرجع ملف WAV (24 كيلوهرتز، أحادي). النص الطويل يُقسَّم إلى فقرات ويُجمع.
Future<Uint8List> synthesize(String text, {String voice = 'Kore', http.Client? client, String? key}) async {
  final k = key ?? _geminiKey;
  if (k.isEmpty) throw const SpeechError('خدمة تحويل النص إلى صوت غير مفعّلة في هذه النسخة');
  final parts = splitForTts(text.trim());
  if (parts.isEmpty) throw const SpeechError('اكتب النص أولاً');
  final c = client ?? NexaHttpClient();
  final pcm = BytesBuilder();
  var model = 0; // النموذج الذي نجح يكمل باقي الأجزاء، فيبقى الصوت واحداً
  try {
    for (final p in parts) {
      final Uint8List wav;
      (wav, model) = await _speakPart(c, k, p, voice, model);
      pcm.add(wavPcm(wav));
    }
  } on SocketException {
    throw const SpeechError('لا يوجد اتصال بالإنترنت');
  } finally {
    if (client == null) c.close();
  }
  return pcmToWav(pcm.takeBytes(), 24000);
}

/// آخر مقطع صوتي بجواب Interactions: steps[] (model_output) ← content[] (audio) ← data (base64).
Uint8List? audioFromInteraction(Object? j) {
  if (j is! Map) return null;
  String? data;
  for (final s in (j['steps'] as List? ?? const [])) {
    if (s is! Map || s['type'] != 'model_output') continue;
    for (final c in (s['content'] as List? ?? const [])) {
      if (c is Map && c['type'] == 'audio' && c['data'] is String) data = c['data'] as String;
    }
  }
  return data == null ? null : base64Decode(data);
}

/// بيانات PCM من ملف WAV (أو البايتات كما هي إذا بلا ترويسة RIFF).
Uint8List wavPcm(Uint8List b) {
  if (b.length < 12 || String.fromCharCodes(b.sublist(0, 4)) != 'RIFF') return b;
  var i = 12;
  while (i + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(i, i + 4));
    final len = ByteData.sublistView(b, i + 4, i + 8).getUint32(0, Endian.little);
    if (id == 'data') return Uint8List.sublistView(b, i + 8, (i + 8 + len).clamp(0, b.length));
    i += 8 + len + (len.isOdd ? 1 : 0);
  }
  return Uint8List(0);
}

/// ملف WAV من PCM 16 بت أحادي.
Uint8List pcmToWav(Uint8List pcm, int rate) {
  final h = ByteData(44);
  void s(int o, String t) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, t.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  s(8, 'WAVE');
  s(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  s(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...h.buffer.asUint8List(), ...pcm]);
}

/// يقسم النص الطويل على حدود الجمل (كل جزء حتى [max] حرف).
List<String> splitForTts(String text, {int max = 1500}) {
  if (text.isEmpty) return const [];
  final out = <String>[];
  var cur = StringBuffer();
  for (final sentence in text.split(RegExp(r'(?<=[.!؟?\n،;])\s+'))) {
    if (cur.length + sentence.length + 1 > max && cur.isNotEmpty) {
      out.add(cur.toString().trim());
      cur = StringBuffer();
    }
    if (sentence.length > max) {
      for (var i = 0; i < sentence.length; i += max) {
        out.add(sentence.substring(i, (i + max).clamp(0, sentence.length)));
      }
      continue;
    }
    cur.write('$sentence ');
  }
  if (cur.toString().trim().isNotEmpty) out.add(cur.toString().trim());
  return out;
}
