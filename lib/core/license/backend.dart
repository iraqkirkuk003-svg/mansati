import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';

/// جلسة دخول (Firebase Auth).
class AuthSession {
  AuthSession(this.idToken, this.refreshToken, this.uid, {this.name = ''});
  final String idToken, refreshToken, uid;

  /// الاسم المحفوظ مع الحساب على النت (يرجع مع الدخول من أي جهاز).
  final String name;
}

/// ما يوصل للنت (أو السيرفر ما يرد): الجهاز يكمل بدون نت لمدة محددة.
class OfflineError implements Exception {
  OfflineError([this.message = 'لا يوجد اتصال بالإنترنت']);
  final String message;
  @override
  String toString() => message;
}

/// السيرفر رفض (مو مسموح، أو حساب/كلمة غلط).
class DeniedError implements Exception {
  DeniedError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// مكان الأجهزة وكلمة السر على النت.
abstract class LicenseBackend {
  Future<AuthSession> signUpAnon();
  Future<AuthSession> refresh(String refreshToken);
  Future<AuthSession> signIn(String email, String password);

  /// null = الوثيقة ما موجودة.
  Future<Map<String, Object?>?> get(String path, String token);
  Future<void> create(String collection, String id, Map<String, Object?> data, String token);

  /// يعدّل الحقول المذكورة بس (والوثيقة لازم موجودة).
  Future<void> update(String path, Map<String, Object?> data, String token);

  /// يكتب الوثيقة كاملة (ينشئها إذا ما موجودة).
  Future<void> put(String path, Map<String, Object?> data, String token);
  Future<List<(String, Map<String, Object?>)>> list(String collection, String token);
  Future<void> delete(String path, String token);
}

/// حسابات نيكسا (كل شخص بحسابه): إيميل وكلمة سر، أو حساب Google.
abstract class AccountBackend {
  /// حساب جديد بإيميل وكلمة سر. يرجع الجلسة.
  Future<AuthSession> signUpEmail(String email, String password);
  Future<AuthSession> signIn(String email, String password);

  /// «نسيت كلمة السر»: يوصل رابط تغييرها للإيميل.
  Future<void> sendPasswordReset(String email);

  /// الدخول بحساب Google (هوية الحساب من Google). يرجع الجلسة والإيميل.
  Future<(AuthSession, String)> signInGoogle(String idToken);

  Future<AuthSession> refresh(String refreshToken);

  /// يغيّر كلمة السر لحساب داخل ([idToken] من دخول جديد بالكلمة الحالية)، ويرجع جلسة جديدة.
  Future<AuthSession> changePassword(String idToken, String newPassword);

  /// الاسم الظاهر للحساب، حتى يرجع مع الدخول من جهاز آخر.
  Future<void> setDisplayName(String idToken, String name);
}

/// Firebase (Auth + Firestore) عن طريق REST: نفس الكود للأندرويد والويندوز، بدون مكتبات Firebase.
class FirebaseBackend implements LicenseBackend, AccountBackend {
  /// [authBase]/[tokenBase]/[firestoreBase]: للمحاكي المحلي بالاختبار (Firebase Emulator).
  FirebaseBackend(this.apiKey, this.projectId,
      {http.Client? client,
      this.authBase = 'https://identitytoolkit.googleapis.com',
      this.tokenBase = 'https://securetoken.googleapis.com',
      this.firestoreBase = 'https://firestore.googleapis.com'})
      // شهادات نيكسا المضمّنة إذا نقصت ويندوز شهادة: وإلا يُقال «لا إنترنت» والإنترنت يعمل
      : _http = client ?? NexaHttpClient();
  final String apiKey, projectId, authBase, tokenBase, firestoreBase;
  final http.Client _http;
  static const _timeout = Duration(seconds: 20);

  String get _docs => '$firestoreBase/v1/projects/$projectId/databases/(default)/documents';

  Future<http.Response> _send(Future<http.Response> Function() f) async {
    try {
      return await f().timeout(_timeout);
    } on TimeoutException {
      throw OfflineError('الإنترنت بطيء أو مقطوع');
    } on IOException catch (e) {
      throw OfflineError(offlineReason(e));
    } on http.ClientException catch (e) {
      throw OfflineError(offlineReason(e));
    }
  }

  /// لماذا لم يصل الطلب: لا إنترنت، أو تاريخ الجهاز، أو برنامج حماية يعترض الاتصال، أو شبكة تمنعه.
  static String offlineReason(Object e) {
    final t = '$e'.toLowerCase();
    if (t.contains('not yet valid') || t.contains('has expired')) return 'تاريخ هذا الجهاز أو ساعته غير صحيح: اضبطهما ثم أعد المحاولة';
    if (isCertificateError(e) || t.contains('handshake')) return 'برنامج حماية أو شبكة يعترض الاتصال الآمن: أوقف فحص الاتصال في برنامج الحماية، أو جرّب شبكة أخرى';
    if (t.contains('failed host lookup')) return 'لا يوجد اتصال بالإنترنت، أو الشبكة لا تصل إلى خوادم Google';
    if (t.contains('refused') || t.contains('denied') || t.contains('10013')) return 'جدار الحماية يمنع نيكسا من الإنترنت: اسمح له به، أو جرّب شبكة أخرى';
    return 'لا يوجد اتصال بالإنترنت';
  }

  Map<String, dynamic> _json(http.Response r) {
    if (r.statusCode >= 500) throw OfflineError('الخادم لا يستجيب الآن');
    final Map<String, dynamic> body;
    try {
      body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      throw OfflineError('الشبكة أعادت صفحة أخرى بدل الخادم: سجّل الدخول إلى الشبكة أو جرّب غيرها');
    }
    if (r.statusCode >= 400) {
      final msg = (body['error'] is Map ? (body['error'] as Map)['message'] : null)?.toString() ?? 'HTTP ${r.statusCode}';
      throw DeniedError(_friendly(msg));
    }
    return body;
  }

  static String _friendly(String m) {
    if (m.contains('INVALID_PASSWORD') || m.contains('INVALID_LOGIN_CREDENTIALS') || m.contains('EMAIL_NOT_FOUND')) return 'البريد الإلكتروني أو كلمة المرور خاطئة';
    if (m.contains('TOO_MANY_ATTEMPTS')) return 'محاولات كثيرة: انتظر قليلاً';
    if (m.contains('PERMISSION_DENIED') || m.contains('Missing or insufficient permissions')) return 'غير مسموح';
    if (m.contains('ADMIN_ONLY_OPERATION') || m.contains('OPERATION_NOT_ALLOWED')) return 'الدخول المجهول غير مفعّل في مشروع Firebase';
    if (m.contains('API key not valid')) return 'مفتاح Firebase خاطئ';
    if (m.contains('EMAIL_EXISTS')) return 'لهذا البريد الإلكتروني حساب مسبقاً: سجّل الدخول، أو اختر «نسيت كلمة السر»';
    if (m.contains('INVALID_EMAIL')) return 'البريد الإلكتروني مكتوب بشكل خاطئ';
    if (m.contains('WEAK_PASSWORD')) return 'كلمة السر ضعيفة: يجب أن تكون 8 أحرف أو أكثر';
    if (m.contains('USER_DISABLED')) return 'هذا الحساب موقوف';
    if (m.contains('INVALID_IDP_RESPONSE') || m.contains('INVALID_ID_TOKEN')) return 'رفض Google الدخول، حاول مرة أخرى';
    return m;
  }

  AuthSession _session(Map<String, dynamic> j) {
    final token = '${j['idToken'] ?? j['id_token']}';
    final name = '${j['displayName'] ?? ''}';
    return AuthSession(token, '${j['refreshToken'] ?? j['refresh_token']}', '${j['localId'] ?? j['user_id']}', name: name.isEmpty ? nameInToken(token) : name);
  }

  /// الاسم المكتوب داخل رمز الدخول (بعض الردود لا ترسل الاسم وحده). للعرض فقط، لا للتحقق.
  static String nameInToken(String token) {
    try {
      final body = utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1])));
      return '${(jsonDecode(body) as Map)['name'] ?? ''}';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<AuthSession> signUpAnon() async => _session(_json(await _send(() => _http.post(
      Uri.parse('$authBase/v1/accounts:signUp?key=$apiKey'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'returnSecureToken': true})))));

  @override
  Future<AuthSession> refresh(String refreshToken) async => _session(_json(await _send(() => _http.post(
      Uri.parse('$tokenBase/v1/token?key=$apiKey'),
      headers: {'content-type': 'application/x-www-form-urlencoded'},
      body: 'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(refreshToken)}'))));

  @override
  Future<AuthSession> signIn(String email, String password) async => _session(_json(await _send(() => _http.post(
      Uri.parse('$authBase/v1/accounts:signInWithPassword?key=$apiKey'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'email': email.trim(), 'password': password, 'returnSecureToken': true})))));

  @override
  Future<AuthSession> signUpEmail(String email, String password) async => _session(_json(await _send(() => _http.post(
      Uri.parse('$authBase/v1/accounts:signUp?key=$apiKey'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'email': email.trim(), 'password': password, 'returnSecureToken': true})))));

  @override
  Future<void> sendPasswordReset(String email) async {
    _json(await _send(() => _http.post(Uri.parse('$authBase/v1/accounts:sendOobCode?key=$apiKey'),
        headers: {'content-type': 'application/json'}, body: jsonEncode({'requestType': 'PASSWORD_RESET', 'email': email.trim()}))));
  }

  Future<Map<String, dynamic>> _update(Map<String, Object?> body) async => _json(await _send(() =>
      _http.post(Uri.parse('$authBase/v1/accounts:update?key=$apiKey'), headers: {'content-type': 'application/json'}, body: jsonEncode({...body, 'returnSecureToken': true}))));

  @override
  Future<AuthSession> changePassword(String idToken, String newPassword) async => _session(await _update({'idToken': idToken, 'password': newPassword}));

  @override
  Future<void> setDisplayName(String idToken, String name) async {
    await _update(name.isEmpty ? {'idToken': idToken, 'deleteAttribute': ['DISPLAY_NAME']} : {'idToken': idToken, 'displayName': name});
  }

  @override
  Future<(AuthSession, String)> signInGoogle(String idToken) async {
    final j = _json(await _send(() => _http.post(Uri.parse('$authBase/v1/accounts:signInWithIdp?key=$apiKey'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'postBody': 'id_token=${Uri.encodeQueryComponent(idToken)}&providerId=google.com',
          'requestUri': 'http://localhost',
          'returnSecureToken': true,
          'returnIdpCredential': true,
        }))));
    return (_session(j), '${j['email'] ?? ''}');
  }

  Map<String, String> _auth(String t) => {'authorization': 'Bearer $t', 'content-type': 'application/json'};

  @override
  Future<Map<String, Object?>?> get(String path, String token) async {
    final r = await _send(() => _http.get(Uri.parse('$_docs/$path'), headers: _auth(token)));
    if (r.statusCode == 404) return null;
    return decodeFields(_json(r)['fields']);
  }

  @override
  Future<void> create(String collection, String id, Map<String, Object?> data, String token) async {
    _json(await _send(() => _http.post(Uri.parse('$_docs/$collection?documentId=${Uri.encodeQueryComponent(id)}'),
        headers: _auth(token), body: jsonEncode({'fields': encodeFields(data)}))));
  }

  @override
  Future<void> update(String path, Map<String, Object?> data, String token) async {
    final mask = data.keys.map((k) => 'updateMask.fieldPaths=${Uri.encodeQueryComponent(k)}').join('&');
    _json(await _send(() => _http.patch(Uri.parse('$_docs/$path?$mask&currentDocument.exists=true'),
        headers: _auth(token), body: jsonEncode({'fields': encodeFields(data)}))));
  }

  @override
  Future<void> put(String path, Map<String, Object?> data, String token) async {
    _json(await _send(() => _http.patch(Uri.parse('$_docs/$path'), headers: _auth(token), body: jsonEncode({'fields': encodeFields(data)}))));
  }

  @override
  Future<List<(String, Map<String, Object?>)>> list(String collection, String token) async {
    final out = <(String, Map<String, Object?>)>[];
    String? page;
    do {
      final q = 'pageSize=300${page == null ? '' : '&pageToken=${Uri.encodeQueryComponent(page)}'}';
      final j = _json(await _send(() => _http.get(Uri.parse('$_docs/$collection?$q'), headers: _auth(token))));
      for (final d in (j['documents'] as List? ?? const [])) {
        final m = d as Map<String, dynamic>;
        out.add(('${m['name']}'.split('/').last, decodeFields(m['fields'])));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null && page.isNotEmpty);
    return out;
  }

  @override
  Future<void> delete(String path, String token) async {
    final r = await _send(() => _http.delete(Uri.parse('$_docs/$path'), headers: _auth(token)));
    if (r.statusCode != 404) _json(r);
  }
}

/// قيم Firestore: نص، رقم، صح/غلط، وقت.
Map<String, Object?> encodeFields(Map<String, Object?> data) => {
      for (final e in data.entries)
        e.key: switch (e.value) {
          null => {'nullValue': null},
          final bool b => {'booleanValue': b},
          final int i => {'integerValue': '$i'},
          final double d => {'doubleValue': d},
          final DateTime t => {'timestampValue': t.toUtc().toIso8601String()},
          final v => {'stringValue': '$v'},
        }
    };

Map<String, Object?> decodeFields(Object? fields) {
  final out = <String, Object?>{};
  if (fields is! Map) return out;
  for (final e in fields.entries) {
    final v = e.value as Map;
    out['${e.key}'] = v.containsKey('stringValue')
        ? v['stringValue']
        : v.containsKey('integerValue')
            ? int.tryParse('${v['integerValue']}')
            : v.containsKey('booleanValue')
                ? v['booleanValue']
                : v.containsKey('doubleValue')
                    ? (v['doubleValue'] as num).toDouble()
                    : v.containsKey('timestampValue')
                        ? DateTime.tryParse('${v['timestampValue']}')
                        : null;
  }
  return out;
}
