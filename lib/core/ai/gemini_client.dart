import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';
import 'groq_client.dart' show GroqException, stripThinking;

/// المفتاح ينضاف وقت البناء من سر GitHub (GEMINI_API_KEY)، وما ينكتب بالكود.
const _builtInKey = String.fromEnvironment('GEMINI_API_KEY');

/// اتصال بـ Gemini من Google. بتجربة بودرة الرواتب (18 ديسمبر 2026) قرا كل الخلايا صح،
/// حتى الأسماء الملفوفة على 3 أسطر الي Groq غلط بيها، فصار هو الأساس لقراءة الصور.
class GeminiClient {
  GeminiClient({String? apiKey, http.Client? client, this.thinkingLevel = defaultThinking, List<String>? models})
      : _key = (apiKey == null || apiKey.isEmpty) ? _builtInKey : apiKey,
        _http = client ?? NexaHttpClient(),
        order = models ?? GeminiClient.models;

  /// قارئ ثاني سريع (نموذج خفيف) للتحقق: إذا اختلف عن القراءة الأولى بخلية، الخلية «مشكوك بيها».
  /// بالتجربة: الخفيف ثانيتين للصورة وأحياناً يغلط باسم، والأساسي أدق بس أبطأ.
  factory GeminiClient.lite({String? apiKey, http.Client? client}) =>
      GeminiClient(apiKey: apiKey, client: client, thinkingLevel: null, models: liteModels);

  final List<String> order;

  final String _key;
  final http.Client _http;

  /// درجة التفكير (minimal/low/medium/high). الأقل أسرع؛ اختيرت بالتجربة.
  final String? thinkingLevel;
  static const defaultThinking = 'low';

  static const _base = 'https://generativelanguage.googleapis.com/v1beta';

  /// النماذج بالترتيب المفضل (حسب قائمة النماذج المتاحة للمفتاح، ديسمبر 2026).
  static const models = ['gemini-3.8-flash', 'gemini-flash-latest', 'gemini-3.5-flash', 'gemini-flash-lite-latest'];
  static const liteModels = ['gemini-flash-lite-latest', 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite'];

  bool get hasKey => _key.isNotEmpty;
  static bool get hasBuiltInKey => _builtInKey.isNotEmpty;

  String? _model;
  String? get model => _model;

  Map<String, String> get _headers => {'x-goog-api-key': _key, 'Content-Type': 'application/json'};

  Future<String> _pickModel() async {
    if (_model != null) return _model!;
    try {
      final r = await _http
          .get(Uri.parse('$_base/models?pageSize=200'), headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        final names = {
          for (final m in (jsonDecode(r.body)['models'] as List? ?? const []))
            ('${(m as Map)['name']}').split('/').last,
        };
        _available = names.isEmpty ? null : names;
        for (final m in order) {
          if (names.contains(m)) return _model = m;
        }
      } else if (r.statusCode == 400 || r.statusCode == 401 || r.statusCode == 403) {
        throw GroqException('مفتاح Gemini غير صالح (${r.statusCode})', status: r.statusCode);
      }
    } on GroqException {
      rethrow;
    } catch (_) {
      // القائمة ما وصلت: نجرب الأول مباشرة
    }
    return _model = order.first;
  }

  Set<String>? _available;

  /// أطول وقت ننتظر رد نموذج واحد (صفحة مصوّرة كثيفة تاخذ دقيقة أو أكثر).
  static Duration requestTimeout = const Duration(seconds: 180);

  /// النموذج الي ما ردّ بالوقت يتجنّب هالمدة (الطلبات الجاية تروح للي بعده مباشرة).
  static Duration avoidSlowFor = const Duration(minutes: 10);
  static final _avoidUntil = <String, DateTime>{};
  static bool _avoided(String m) => _avoidUntil[m]?.isAfter(DateTime.now()) ?? false;

  /// للاختبارات
  static void resetSlow() => _avoidUntil.clear();

  Future<String> ask(
    String prompt, {
    List<Uint8List> images = const [],
    String? system,
    bool json = false,
    double temperature = 0.1,
  }) async {
    if (!hasKey) throw GroqException('لا يوجد مفتاح Gemini في التطبيق');
    var model = await _pickModel();
    if (_avoided(model)) {
      model = order.where((m) => !_avoided(m) && (_available == null || _available!.contains(m))).firstOrNull ?? model;
    }
    Map<String, dynamic> body({required bool thinking}) => {
          if (system != null)
            'systemInstruction': {
              'parts': [
                {'text': system},
              ],
            },
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': prompt},
                for (final img in images)
                  {
                    'inline_data': {'mime_type': _mime(img), 'data': base64Encode(img)},
                  },
              ],
            },
          ],
          'generationConfig': {
            'temperature': temperature,
            if (json) 'responseMimeType': 'application/json',
            if (thinking && thinkingLevel != null) 'thinkingConfig': {'thinkingLevel': thinkingLevel},
          },
        };

    var r = await _post(model, body(thinking: true));
    // النموذج ما يقبل درجة التفكير: نعيد بدونها
    if (r.statusCode == 400 && r.body.toLowerCase().contains('think')) {
      r = await _post(model, body(thinking: false));
    }
    // النموذج انشال، أو مو متاح للمفتاح، أو مزحوم (503/429 حتى بعد الإعادة): الي بعده بالقائمة
    final busy = r.statusCode == 429 || r.statusCode == 503 || r.statusCode == 500 || r.statusCode == 504;
    if (r.statusCode == 404 || (r.statusCode == 400 && r.body.contains('model')) || busy) {
      final tried = model;
      for (final alt in order.where((m) => m != tried && !_avoided(m) && (_available == null || _available!.contains(m)))) {
        final r2 = await _post(alt, body(thinking: false));
        if (r2.statusCode == 200) {
          r = r2;
          // المزحوم يرجع للأول بالطلب الجاي؛ المنشال ما يرجعله
          if (!busy) _model = alt;
          break;
        }
        if (r2.statusCode != 404) r = r2;
      }
    }
    if (r.statusCode != 200) {
      final msg = switch (r.statusCode) {
        400 when r.body.contains('API_KEY') => 'مفتاح Gemini غير صالح',
        401 || 403 => 'مفتاح Gemini غير صالح أو غير مسموح به في هذا البلد',
        413 => 'الصورة كبيرة على الخدمة، صغّرها وحاول مجدداً',
        429 => 'تجاوزت حد Gemini المجاني مؤقتاً، انتظر دقيقة وحاول مجدداً',
        504 => 'لم يردّ Gemini (انتهى الوقت)، تأكد من الإنترنت وحاول مجدداً',
        _ => 'خطأ من Gemini (${r.statusCode})',
      };
      throw GroqException(msg, status: r.statusCode);
    }
    return textOf(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  /// نص الجواب من رد Gemini (بدون أجزاء التفكير). إذا انحجب الرد أو فارغ: خطأ.
  static String textOf(Map<String, dynamic> data) {
    final cands = data['candidates'] as List? ?? const [];
    if (cands.isEmpty) {
      final why = (data['promptFeedback'] as Map?)?['blockReason'];
      throw GroqException('لم يُرجع Gemini جواباً${why == null ? '' : ' ($why)'}');
    }
    final c = cands.first as Map;
    final parts = ((c['content'] as Map?)?['parts'] as List?) ?? const [];
    final text = [
      for (final p in parts)
        if ((p as Map)['thought'] != true && p['text'] is String) p['text'] as String,
    ].join();
    if (text.trim().isEmpty) {
      throw GroqException('لم يُرجع Gemini نصاً (${c['finishReason'] ?? 'فارغ'})');
    }
    return stripThinking(text);
  }

  Future<http.Response> _post(String model, Map<String, dynamic> body) async {
    const tries = 3, netTries = 3;
    final uri = Uri.parse('$_base/models/$model:generateContent');
    for (var i = 1;; i++) {
      try {
        final r = await _http
            .post(uri, headers: _headers, body: jsonEncode(body))
            .timeout(requestTimeout);
        final retry = r.statusCode == 429 || (r.statusCode >= 500 && r.statusCode <= 504);
        if (!retry || i >= tries) return r;
        final after = double.tryParse(r.headers['retry-after'] ?? '');
        final wait = after != null ? (after * 1000).round().clamp(500, 20000) : 1500 * i * i;
        await Future<void>.delayed(Duration(milliseconds: wait));
      } on TimeoutException {
        // نموذج ما ردّ بالوقت (مزحوم/عالق): ما نعيد عليه نفسه (كان ينتظر ٣ مرات)، نرجع «504» حتى
        // [ask] يجرب النموذج الي بعده فوراً، والبطيء يتجنّبه شوية
        _avoidUntil[model] = DateTime.now().add(avoidSlowFor);
        return http.Response('timeout', 504);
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

  static String _mime(Uint8List b) {
    if (b.length > 3 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
    if (b.length > 12 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
    return 'image/jpeg';
  }
}

/// انتظار بين محاولات انقطاع النت: ٢، ٤، ٨، ١٥، ٢٥ ثانية.
Duration _netWait(int i) => Duration(seconds: const [2, 4, 8, 15, 25, 30][(i - 1).clamp(0, 5)]);
