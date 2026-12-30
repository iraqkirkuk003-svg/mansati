import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/speech.dart';

/// فحص حقيقي (CI بالأسرار): نص عربي ← صوت (Gemini) ← نص (Groq) ويرجع الكلام نفسه تقريباً.
void main() {
  final groq = Platform.environment['GROQ_API_KEY'] ?? '';
  final gem = Platform.environment['GEMINI_API_KEY'] ?? '';
  test('النص إلى صوت ثم الصوت إلى نص بالعربي', () async {
    const said = 'مرحباً بكم في برنامج نيكسا لإدارة الملفات';
    final wav = await synthesize(said, key: gem);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    final seconds = (wav.length - 44) / (24000 * 2);
    // ignore: avoid_print
    print('tts: ${wav.length} bytes ≈ ${seconds.toStringAsFixed(1)}s');
    expect(seconds, inInclusiveRange(1.0, 20.0));
    final f = File('${Directory.systemTemp.createTempSync('nexa_tts').path}/كلام.wav')..writeAsBytesSync(wav);
    final text = await transcribe(f.path, language: 'ar', key: groq);
    // ignore: avoid_print
    print('stt: $text');
    expect(text, matches(RegExp('[\u0600-\u06FF]')));
    final norm = text.replaceAll(RegExp('[ًٌٍَُِّْ]'), '');
    expect(norm.contains('نيكسا') || norm.contains('الملفات') || norm.contains('برنامج'), isTrue, reason: 'الكلام المسموع: $text');
    final timed = await transcribe(f.path, language: 'ar', timestamps: true, key: groq);
    expect(timed, contains('00:'));
  }, skip: groq.isEmpty || gem.isEmpty ? 'بدون مفاتيح' : null, timeout: const Timeout(Duration(minutes: 3)));
}
