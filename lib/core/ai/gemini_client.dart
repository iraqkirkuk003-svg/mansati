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
  GeminiClient({String? apiKey, http.Client? client, this.thinkingLevel = defaultThinking, List<String>? models, this.hedge, this.direct = false})
      : _key = (apiKey == null || apiKey.isEmpty) ? _builtInKey : apiKey,
        _http = client ?? NexaHttpClient(),
        order = models ?? GeminiClient.models;

  /// قارئ ثاني سريع (نموذج خفيف) للتحقق: إذا اختلف عن القراءة الأولى بخلية، الخلية «مشكوك بيها».
  /// بالتجربة: الخفيف ثانيتين للصورة وأحياناً يغلط باسم، والأساسي أدق بس أبطأ.
  factory GeminiClient.lite({String? apiKey, http.Client? client}) =>
      GeminiClient(apiKey: apiKey, client: client, thinkingLevel: null, models: liteModels, hedge: const Duration(seconds: 20));

  final List<String> order;

  /// يسأل الأول مباشرة بلا طلب قائمة النماذج قبله (رحلة نت كاملة قبل أول قراءة)؛ المشطوب يرجع 404 فينتقل للبديل.
  final bool direct;

  /// متى نسأل البديل بالتوازي لهذا القارئ (النماذج الخفيفة ترد بثانيتين، فتأخرها زحمة). null = [hedgeAfter].
  final Duration? hedge;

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
    if (direct) return _model = order.first;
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

  /// إذا النموذج ما ردّ بهالمدة نسأل الذي بعده بالتوازي (الأول يبقى ينتظر جوابه).
  static Duration hedgeAfter = const Duration(seconds: 60);

  /// أطول انتظار للكل سوة، وبعده [GroqClient] ينتقل إلى Groq.
  static Duration totalTimeout = const Duration(seconds: 180);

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
    if (direct && order.every(_avoided)) throw GroqException('تجاوزت حد Gemini المجاني مؤقتاً، انتظر دقيقة وحاول مجدداً', status: 429);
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

    // المتاح بعد الأول بالترتيب (إذا انشال الأول، أو انزحم، أو تأخر)
    final chain = [model, ...order.where((m) => m != model && !_avoided(m) && (_available == null || _available!.contains(m)))];
    final r = await _firstAnswer(chain, body);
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

  static bool _busy(int code) => code == 429 || code == 503 || code == 500 || code == 504;

  /// يسأل الأول، وإذا فشل ينتقل للذي بعده فوراً. وإذا تأخر ولم يفشل ([hedgeAfter]) يسأل الذي بعده بالتوازي
  /// ويأخذ أول جواب: الأول يبقى يعمل وله الأسبقية بالوقت، فلا يعلق المستخدم على خدمة بطيئة.
  /// إذا لم يصل شيء خلال [totalTimeout] يرجع 504.
  Future<http.Response> _firstAnswer(List<String> chain, Map<String, dynamic> Function({required bool thinking}) body) {
    final done = Completer<http.Response>();
    var next = 0, pending = 0;
    var firstGone = false; // الأول انشال (مو مزحوم): البديل يصير الأساس
    http.Response? bad;
    Object? error;
    Timer? timer, limit;
    final after = hedge ?? hedgeAfter;

    void finish(http.Response r) {
      if (!done.isCompleted) done.complete(r);
    }

    late void Function() start;
    void settle() {
      if (done.isCompleted || pending > 0) return;
      if (error != null) {
        done.completeError(error!);
      } else {
        finish(bad!);
      }
    }

    Future<void> run(int i) async {
      final m = chain[i];
      try {
        var r = await _post(m, body(thinking: i == 0));
        // النموذج ما يقبل درجة التفكير: نعيد بدونها
        if (i == 0 && r.statusCode == 400 && r.body.toLowerCase().contains('think')) r = await _post(m, body(thinking: false));
        pending--;
        if (done.isCompleted) return;
        if (r.statusCode == 200) {
          // المزحوم يرجع للأول بالطلب الجاي؛ المنشال ما يرجعله؛ والي سبقه البديل يتجنّبه شوية
          if (i > 0 && firstGone) _model = m;
          if (i > 0 && pending > 0) _avoidUntil[chain.first] = DateTime.now().add(avoidSlowFor);
          return finish(r);
        }
        if (i == 0) {
          bad = r;
          firstGone = r.statusCode == 404 || (r.statusCode == 400 && r.body.contains('model'));
          // خطأ من الطلب نفسه (مفتاح، صورة كبيرة): البديل ما يفيد
          if (!firstGone && !_busy(r.statusCode)) return finish(r);
        } else if (r.statusCode != 404 || bad == null) {
          bad = r;
        }
        start();
      } catch (e) {
        pending--;
        error = e; // النت انقطع: البديل ما يفيد
      }
      settle();
    }

    start = () {
      if (done.isCompleted || next >= chain.length) return;
      final i = next++;
      pending++;
      timer?.cancel();
      if (next < chain.length) timer = Timer(i == 0 ? after : after ~/ 2, start);
      unawaited(run(i));
    };

    limit = Timer(totalTimeout, () => finish(http.Response('timeout', 504)));
    start();
    return done.future.whenComplete(() {
      timer?.cancel();
      limit?.cancel();
    });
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
        // القراءة السريعة: نموذج خلص حده المجاني ما نعيد عليه (جان ينتظر ٨ ثواني لكل نموذج)، البديل فوراً وهو يتجنّبه شوية
        if (direct && (r.statusCode == 429 || r.statusCode == 503)) {
          _avoidUntil[model] = DateTime.now().add(r.statusCode == 429 ? avoidSlowFor : const Duration(minutes: 1));
          return r;
        }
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
