import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// تسجيل دخول Google للابتوب (ويندوز) عبر المتصفح:
/// يفتح صفحة Google، وبعد الموافقة يرجع الرمز لخادم محلي على 127.0.0.1،
/// ونبدله بمفاتيح وصول (PKCE + loopback حسب توصيات Google للبرامج المثبتة).
class OAuthTokens {
  OAuthTokens({required this.accessToken, required this.expiry, this.refreshToken, this.email, this.idToken});
  final String accessToken;
  final DateTime expiry;
  final String? refreshToken;
  final String? email;

  /// هوية الحساب (للدخول لنيكسا بحساب Google)
  final String? idToken;

  bool get expired => DateTime.now().isAfter(expiry.subtract(const Duration(minutes: 1)));
}

class OAuthError implements Exception {
  OAuthError(this.message);
  final String message;
  @override
  String toString() => message;
}

String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');

String randomVerifier([Random? r]) {
  final rnd = r ?? Random.secure();
  return _b64url(List<int>.generate(48, (_) => rnd.nextInt(256)));
}

String codeChallenge(String verifier) => _b64url(sha256.convert(ascii.encode(verifier)).bytes);

Uri buildAuthUrl({
  required String clientId,
  required String redirectUri,
  required List<String> scopes,
  required String state,
  required String challenge,
  String? loginHint,
}) =>
    Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': scopes.join(' '),
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'access_type': 'offline',
      'prompt': 'consent',
      if (loginHint != null) 'login_hint': loginHint,
    });

/// يقرأ الإيميل من id_token (بدون تحقق توقيع، لأنه جاي مباشرة من Google عبر https).
String? emailFromIdToken(String? idToken) {
  if (idToken == null) return null;
  final parts = idToken.split('.');
  if (parts.length < 2) return null;
  try {
    final payload = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    final m = jsonDecode(payload);
    return m is Map ? m['email'] as String? : null;
  } catch (_) {
    return null;
  }
}

OAuthTokens _parseTokens(http.Response r, {String? keepRefresh, String? keepEmail}) {
  final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
  if (r.statusCode != 200 || body['access_token'] == null) {
    final err = body['error'] ?? r.statusCode;
    if (err == 'invalid_grant') throw OAuthError('انتهت صلاحية الدخول، سجّل الدخول من جديد');
    throw OAuthError('Google رفض الطلب ($err ${body['error_description'] ?? ''})'.trim());
  }
  return OAuthTokens(
    accessToken: body['access_token'] as String,
    expiry: DateTime.now().add(Duration(seconds: (body['expires_in'] as num?)?.toInt() ?? 3600)),
    refreshToken: (body['refresh_token'] as String?) ?? keepRefresh,
    email: emailFromIdToken(body['id_token'] as String?) ?? keepEmail,
    idToken: body['id_token'] as String?,
  );
}

final _tokenUri = Uri.https('oauth2.googleapis.com', '/token');

Future<OAuthTokens> exchangeCode(
  http.Client client, {
  required String code,
  required String verifier,
  required String redirectUri,
  required String clientId,
  required String clientSecret,
}) async {
  final r = await client.post(_tokenUri, body: {
    'code': code,
    'code_verifier': verifier,
    'redirect_uri': redirectUri,
    'client_id': clientId,
    'client_secret': clientSecret,
    'grant_type': 'authorization_code',
  });
  return _parseTokens(r);
}

Future<OAuthTokens> refreshTokens(
  http.Client client, {
  required String refreshToken,
  required String clientId,
  required String clientSecret,
  String? email,
}) async {
  final r = await client.post(_tokenUri, body: {
    'refresh_token': refreshToken,
    'client_id': clientId,
    'client_secret': clientSecret,
    'grant_type': 'refresh_token',
  });
  return _parseTokens(r, keepRefresh: refreshToken, keepEmail: email);
}

/// خادم محلي ينتظر رجوع المتصفح بالرمز.
class LoopbackReceiver {
  LoopbackReceiver._(this._server);
  final HttpServer _server;

  static Future<LoopbackReceiver> start() async =>
      LoopbackReceiver._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  String get redirectUri => 'http://127.0.0.1:${_server.port}';

  /// يرجع الرمز إذا الحالة (state) مطابقة. يرمي خطأ إذا المستخدم رفض أو انتهى الوقت.
  Future<String> waitForCode(String state, {Duration timeout = const Duration(minutes: 5)}) async {
    try {
      await for (final req in _server.timeout(timeout, onTimeout: (s) => s.close())) {
        final q = req.uri.queryParameters;
        // طلب بدون رمز، أو برمز حالة مو مالتنا (صفحة ثانية بالجهاز): نتجاهله ونبقى ننتظر رد Google الصحيح
        if ((!q.containsKey('code') && !q.containsKey('error')) || q['state'] != state) {
          req.response.statusCode = 404;
          await req.response.close();
          continue;
        }
        final ok = q['code'] != null && q['state'] == state;
        req.response.headers.contentType = ContentType.html;
        req.response.write('<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8">'
            '<body style="font-family:sans-serif;text-align:center;padding-top:80px">'
            '<h2>${ok ? 'تم تسجيل الدخول ✅' : 'لم يتم تسجيل الدخول ❌'}</h2>'
            '<p>${ok ? 'ارجع إلى نيكسا، يمكنك إغلاق هذه الصفحة.' : 'ارجع إلى نيكسا وحاول مرة أخرى.'}</p></body></html>');
        await req.response.close();
        if (q['error'] != null) {
          throw OAuthError(q['error'] == 'access_denied' ? 'أُلغي تسجيل الدخول' : 'خطأ من Google: ${q['error']}');
        }
        return q['code']!;
      }
      throw OAuthError('انتهى وقت تسجيل الدخول');
    } finally {
      await close();
    }
  }

  Future<void> close() => _server.close(force: true);
}
