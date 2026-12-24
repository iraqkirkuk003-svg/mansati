import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/translate/doc_translate.dart';

/// فحص حقيقي (CI بالأسرار): كلمات الرسمة الكبيرة تترجم والاختصار الحقيقي يبقى.
void main() {
  final groq = Platform.environment['GROQ_API_KEY'] ?? '';
  final gem = Platform.environment['GEMINI_API_KEY'] ?? '';
  test('DATA / IDEAS / READ / PRACTICE ← عربي، و AI يبقى', () async {
    final ai = GroqClient(apiKey: groq, gemini: gem.isEmpty ? null : GeminiClient(apiKey: gem));
    final out = await groqTranslator(ai, toArabic: true)(['DATA', 'IDEAS', 'READ', 'PRACTICE', 'AI', 'Learn new facts']);
    // ignore: avoid_print
    print('translate: $out');
    final arabic = RegExp('[\u0600-\u06FF]');
    for (var i = 0; i < 4; i++) {
      expect(out[i], matches(arabic), reason: 'الكلمة «${['DATA', 'IDEAS', 'READ', 'PRACTICE'][i]}» لازم تترجم');
      expect(out[i], isNot(matches(RegExp('[A-Z]{3,}'))));
    }
    expect(out[4], contains('AI'), reason: 'الاختصار الحقيقي يبقى');
    expect(out[5], matches(arabic));
  }, skip: groq.isEmpty && gem.isEmpty ? 'بدون مفاتيح' : null, timeout: const Timeout(Duration(minutes: 3)));
}
