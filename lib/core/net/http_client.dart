import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// شهادات الجذر الموثوقة (قائمة موزيلا الرسمية، نفس الي يستخدمها فايرفوكس) مضمّنة بالبرنامج.
/// بعض أجهزة ويندوز ما بيها كل الشهادات الجذرية: المتصفح ينزّلها بروحه وقت الحاجة،
/// بس البرامج الثانية ما تكدر، فيطلع "CERTIFICATE_VERIFY_FAILED" ويفشل التحديث.
const trustedRootsAsset = 'assets/certs/cacert.pem';

Uint8List? _roots;

Future<Uint8List> _loadRoots() async => _roots ??= (await rootBundle.load(trustedRootsAsset)).buffer.asUint8List();

/// سياق اتصال آمن بالشهادات المضمّنة بس.
SecurityContext bundledSecurityContext(Uint8List pem) => SecurityContext(withTrustedRoots: false)..setTrustedCertificatesBytes(pem);

bool isCertificateError(Object e) =>
    e is HandshakeException || e is TlsException || e.toString().contains('CERTIFICATE_VERIFY_FAILED');

/// عميل HTTP: يجرب اتصال النظام العادي، وإذا فشل التحقق من الشهادة يعيد نفس الطلب
/// بالشهادات المضمّنة (التحقق يبقى كامل وآمن، بس من قائمة موثوقة ثانية).
class NexaHttpClient extends http.BaseClient {
  NexaHttpClient({http.Client? primary, Future<http.Client> Function()? fallback})
      : _primary = primary ?? http.Client(),
        _fallbackFactory = fallback ?? (() async => IOClient(HttpClient(context: bundledSecurityContext(await _loadRoots()))));

  final http.Client _primary;
  final Future<http.Client> Function() _fallbackFactory;
  http.Client? _fallback;
  bool _useFallback = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_useFallback) return (_fallback ??= await _fallbackFactory()).send(request);
    final first = request is http.MultipartRequest ? await _whole(request) : request, copy = _copy(first);
    try {
      return await _primary.send(first);
    } catch (e) {
      if (copy == null || !isCertificateError(e)) rethrow;
      _useFallback = true;
      return (_fallback ??= await _fallbackFactory()).send(copy);
    }
  }

  /// طلب برفع ملف: محتواه كاملاً، حتى يمكن إعادته.
  static Future<http.Request> _whole(http.MultipartRequest r) async {
    final body = await r.finalize().toBytes();
    return http.Request(r.method, r.url)
      ..headers.addAll(r.headers)
      ..followRedirects = r.followRedirects
      ..maxRedirects = r.maxRedirects
      ..persistentConnection = r.persistentConnection
      ..bodyBytes = body;
  }

  /// نسخة من الطلب (الطلب ينبعث مرة وحدة بس).
  static http.Request? _copy(http.BaseRequest r) {
    if (r is! http.Request) return null;
    return http.Request(r.method, r.url)
      ..headers.addAll(r.headers)
      ..followRedirects = r.followRedirects
      ..maxRedirects = r.maxRedirects
      ..persistentConnection = r.persistentConnection
      ..bodyBytes = r.bodyBytes;
  }

  @override
  void close() {
    _primary.close();
    _fallback?.close();
  }
}
