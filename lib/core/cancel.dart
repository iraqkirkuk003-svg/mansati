/// إيقاف طلبه المستخدم: لا يُعامل كانقطاع إنترنت (لا إعادة محاولة) ولا كخطأ.
abstract class CancelSignal implements Exception {}
