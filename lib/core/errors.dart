import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;

import 'ai/groq_client.dart';

final _arabic = RegExp(r'[؀-ۿ]');

/// يحوّل أي خطأ لرسالة مفهومة بالعربية: شنو صار وشنو يسوي المستخدم.
/// الرسائل الي كتبناها بالعربي بالكود (مثل "الملف مشفّر") تطلع مثل ما هي.
String friendlyError(Object e) {
  if (e is GroqException) {
    switch (e.status) {
      case 429:
        return 'وصلنا إلى حدّ استخدام الذكاء الاصطناعي مؤقتاً. انتظر دقيقة ثم أعد المحاولة.';
      case 401:
      case 403:
        return 'مفتاح الذكاء الاصطناعي غير صالح أو انتهت صلاحيته. حدّث النسخة أو راجع المفتاح.';
      case 413:
        return 'الملف أو الصورة أكبر من الحد المسموح للذكاء الاصطناعي. جرّب صورة أصغر أو قسّم الملف.';
    }
    if (e.status != null && e.status! >= 500) {
      return 'خدمة الذكاء الاصطناعي لا تستجيب الآن. أعد المحاولة بعد قليل.';
    }
    return _arabic.hasMatch(e.message) ? e.message : 'تعذّر الاتصال بالذكاء الاصطناعي. تحقق من الإنترنت وأعد المحاولة.';
  }
  if (e is SocketException || e is HandshakeException || e is TimeoutException || e is ClientException ||
      (e is HttpException && !_arabic.hasMatch(e.message))) {
    return 'لا يوجد اتصال بالإنترنت أو الخادم لا يستجيب. تحقق من الاتصال وأعد المحاولة.';
  }
  if (e is FileSystemException) {
    final code = e.osError?.errorCode;
    if (code == 13 || code == 5 || code == 1) {
      return 'لا توجد صلاحية للوصول إلى الملف. اختر مكاناً آخر أو امنح نيكسا الإذن.';
    }
    if (code == 2 || code == 3) return 'الملف غير موجود (ربما نُقل أو حُذف).';
    if (code == 28 || code == 112) return 'لا توجد مساحة كافية في الجهاز.';
    if (code == 32 || code == 33) return 'الملف مفتوح في برنامج آخر. أغلقه ثم أعد المحاولة.';
    return 'تعذّر الوصول إلى الملف. تأكد أنه موجود وغير مفتوح في برنامج آخر.';
  }
  if (e is OutOfMemoryError) {
    return 'الملف كبير جداً على ذاكرة الجهاز. جرّب ملفاً أصغر أو قسّمه.';
  }
  final text = e is FormatException ? e.message : '$e';
  if (_arabic.hasMatch(text)) {
    // رسالة عربية من الكود: نشيل بادئة اسم الاستثناء إن وجدت
    return text.replaceFirst(RegExp(r'^([A-Za-z]*(Exception|Error)|Bad state|Invalid argument(\(s\))?|Unsupported operation):\s*'), '');
  }
  if (text.contains('FPDF_ERR_FILE')) return 'الملف غير موجود (ربما نُقل أو حُذف).';
  if (text.startsWith('PdfException')) return text.contains('PASSWORD') ? 'الملف محمي بكلمة سر.' : 'تعذّرت قراءة ملف PDF: الملف تالف أو غير مكتمل.';
  if (e is FormatException || RegExp('RangeError|Invalid|^Archive|^Xml|No element').hasMatch(text)) {
    return 'تعذّرت قراءة الملف: صيغته غير مدعومة أو الملف تالف.';
  }
  final short = text.length > 120 ? '${text.substring(0, 120)}…' : text;
  return 'حدث خطأ غير متوقع. أعد المحاولة، وإذا تكرر أرسل هذه التفاصيل: $short';
}
