import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';
import 'gemini_client.dart';

/// المفتاح ينضاف وقت البناء من سر GitHub (GROQ_API_KEY)، وما ينكتب بالكود.
const _builtInKey = String.fromEnvironment('GROQ_API_KEY');

class GroqException implements Exception {
  GroqException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// ذكاء نيكسا: الصور (المدقق، استخراج الجداول، التحويل) تنقرا بـ Gemini أولاً لأنه الأدق بالأسماء،
/// والنص (الترجمة) بـ Groq لأنه أسرع؛ وإذا وحدة فشلت (حد استخدام، خطأ، ماكو مفتاح) تشتغل الثانية.
class GroqClient {
  GroqClient({String? apiKey, http.Client? client, GeminiClient? gemini})
      : _key = (apiKey == null || apiKey.isEmpty) ? _builtInKey : apiKey,
        _http = client ?? NexaHttpClient(),
        // بالاختبارات (مفتاح أو اتصال وهمي) ما نتصل بـ Gemini إلا إذا انطى صراحة
        _gemini = gemini ??
            ((apiKey == null && client == null && GeminiClient.hasBuiltInKey) ? GeminiClient() : null);

  final String _key;
  final http.Client _http;
  final GeminiClient? _gemini;

  /// منو جاوب آخر طلب ('Gemini' أو 'Groq').
  String? lastProvider;

  /// قارئ التحقق (القراءة الثانية للصورة): نموذج Gemini خفيف ومختلف، حتى الاختلاف بين الاثنين يكشف الغلط.
  /// بدون مفتاح Gemini: نفس القارئ.
  GroqClient verifier() => _gemini == null ? this : GroqClient(gemini: GeminiClient.lite());

  static const _base = 'https://api.groq.com/openai/v1';

  /// النماذج الي تفهم الصور، بالترتيب المفضل (حسب وثائق Groq، ديسمبر 2026).
  static const visionModels = ['qwen/qwen3.8-27b', 'qwen/qwen3.6-27b'];

  bool get hasKey => _key.isNotEmpty || (_gemini?.hasKey ?? false);

  static bool get hasBuiltInKey => _builtInKey.isNotEmpty;
  static bool get hasGemini => GeminiClient.hasBuiltInKey;

  String? _model;

  /// يختار أول نموذج صور متاح فعلياً بحسابك.
  Future<String> _pickModel() async {
    if (_model != null) return _model!;
    try {
      final r = await _http.get(Uri.parse('$_base/models'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        final ids = [
          for (final m in (jsonDecode(r.body)['data'] as List)) (m as Map)['id'] as String,
        ];
        for (final v in visionModels) {
          if (ids.contains(v)) return _model = v;
        }
      } else if (r.statusCode == 401) {
        throw GroqException('مفتاح Groq غير صالح (401)', status: 401);
      }
    } on GroqException {
      rethrow;
    } catch (_) {
      // إذا فشل جلب القائمة نجرب الأول مباشرة
    }
    return _model = visionModels.first;
  }

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $_key',
        'Content-Type': 'application/json',
      };

  /// يرسل تعليمات + صور (اختياري) ويرجع نص الجواب.
  /// [json] = يطلب جواب JSON صالح.
  Future<String> ask(
    String prompt, {
    List<Uint8List> images = const [],
    String? system,
    bool json = false,
    double temperature = 0.1,
  }) async {
    final g = _gemini;
    final geminiOk = g != null && g.hasKey;
    if (geminiOk && (images.isNotEmpty || _key.isEmpty)) {
      try {
        final t = await g.ask(prompt, images: images, system: system, json: json, temperature: temperature);
        lastProvider = 'Gemini';
        return t;
      } on GroqException {
        if (_key.isEmpty) rethrow;
        // Gemini فشل: Groq يكمّل
      }
      return _askGroq(prompt, images: images, system: system, json: json, temperature: temperature);
    }
    try {
      return await _askGroq(prompt, images: images, system: system, json: json, temperature: temperature);
    } on GroqException catch (e) {
      // النص: إذا Groq فشل لسبب مو من الطلب نفسه، Gemini يكمّل
      if (!geminiOk || e.status == 413) rethrow;
      final t = await g.ask(prompt, images: images, system: system, json: json, temperature: temperature);
      lastProvider = 'Gemini';
      return t;
    }
  }

  Future<String> _askGroq(
    String prompt, {
    List<Uint8List> images = const [],
    String? system,
    bool json = false,
    double temperature = 0.1,
  }) async {
    if (_key.isEmpty) throw GroqException('لا يوجد مفتاح Groq في التطبيق');
    final model = await _pickModel();
    final content = <Map<String, dynamic>>[
      {'type': 'text', 'text': prompt},
      for (final img in images)
        {
          'type': 'image_url',
          'image_url': {'url': 'data:${_mime(img)};base64,${base64Encode(img)}'},
        },
    ];
    Map<String, dynamic> body({required bool withReasoning}) => {
          'model': model,
          'temperature': temperature,
          'messages': [
            if (system != null) {'role': 'system', 'content': system},
            {'role': 'user', 'content': images.isEmpty ? prompt : content},
          ],
          if (json) 'response_format': {'type': 'json_object'},
          if (withReasoning) 'reasoning_effort': 'none',
        };

    var r = await _post(body(withReasoning: true));
    // إذا النموذج ما يقبل reasoning_effort نعيد بدونه
    if (r.statusCode == 400 && r.body.contains('reasoning')) {
      r = await _post(body(withReasoning: false));
    }
    // النموذج انشال أو ما متاح بحسابك: نجرب الي بعده بالقائمة
    if ((r.statusCode == 404 || r.statusCode == 400) && RegExp('model', caseSensitive: false).hasMatch(r.body)) {
      for (final alt in visionModels.where((m) => m != model)) {
        _model = alt;
        final b = body(withReasoning: false)..['model'] = alt;
        r = await _post(b);
        if (r.statusCode == 200) break;
      }
    }
    if (r.statusCode != 200) {
      final msg = switch (r.statusCode) {
        401 => 'مفتاح Groq غير صالح',
        413 => 'الصورة كبيرة على الخدمة، صغّرها وحاول مجدداً',
        429 => 'تجاوزت حد الاستخدام المجاني مؤقتاً، انتظر دقيقة وحاول مجدداً',
        _ => 'خطأ من Groq (${r.statusCode})',
      };
      throw GroqException(msg, status: r.statusCode);
    }
    final data = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final text = ((data['choices'] as List).first as Map)['message']['content'] as String? ?? '';
    lastProvider = 'Groq';
    return stripThinking(text);
  }

  /// يرسل الطلب، وإذا الخدمة مزحومة (429) أو عطلانة مؤقتاً (5xx) أو انقطع الاتصال يعيد بعد انتظار
  /// (حسب retry-after إذا موجود، وأقصى 20 ثانية)، 3 محاولات.
  Future<http.Response> _post(Map<String, dynamic> body) async {
    const tries = 3, netTries = 3;
    for (var i = 1;; i++) {
      try {
        final r = await _http
            .post(Uri.parse('$_base/chat/completions'), headers: _headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 120));
        final retry = r.statusCode == 429 || (r.statusCode >= 500 && r.statusCode <= 504);
        if (!retry || i >= tries) return r;
        final after = double.tryParse(r.headers['retry-after'] ?? '');
        final wait = after != null ? (after * 1000).round().clamp(500, 20000) : 1500 * i * i;
        await Future<void>.delayed(Duration(milliseconds: wait));
      } on TimeoutException {
        if (i >= tries) throw GroqException('لم تردّ الخدمة (انتهى الوقت)، تأكد من الإنترنت وحاول مجدداً');
      } on SocketException {
        // النت انقطع لحظة (تبديل واي فاي/بيانات، أو طلعت من البرنامج): ننتظر أطول ونعيد قبل ما نستسلم
        if (i >= netTries) throw GroqException('لا يوجد اتصال بالإنترنت ');
        await Future<void>.delayed(_netWait(i));
      } on HandshakeException {
        if (i >= netTries) throw GroqException('لا يوجد اتصال بالإنترنت');
        await Future<void>.delayed(_netWait(i));
      } on http.ClientException {
        if (i >= netTries) throw GroqException('انقطع الاتصال بالخدمة، تأكد من الإنترنت وحاول مجدداً');
        await Future<void>.delayed(_netWait(i));
      }
    }
  }

  /// يطلب JSON ويفكه.
  Future<Map<String, dynamic>> askJson(String prompt,
      {List<Uint8List> images = const [], String? system}) async {
    final text = await ask(prompt, images: images, system: system, json: true);
    return decodeJsonLoose(text);
  }

  static String _mime(Uint8List b) {
    if (b.length > 3 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
    if (b.length > 12 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
    return 'image/jpeg';
  }
}

/// يشيل <think>...</think> إذا النموذج رجعها.
String stripThinking(String s) => s.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();

/// يفك JSON حتى لو محاط بنص أو ```json.
Map<String, dynamic> decodeJsonLoose(String text) {
  var t = text.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  final start = t.indexOf('{');
  final end = t.lastIndexOf('}');
  if (start < 0 || end <= start) throw GroqException('الرد ليس بصيغة JSON');
  final decoded = jsonDecode(t.substring(start, end + 1));
  if (decoded is! Map<String, dynamic>) throw GroqException('الرد ليس بصيغة JSON');
  return decoded;
}

/// انتظار بين محاولات انقطاع النت: ٢، ٤، ٨، ١٥، ٢٥ ثانية.
Duration _netWait(int i) => Duration(seconds: const [2, 4, 8, 15, 25, 30][(i - 1).clamp(0, 5)]);
