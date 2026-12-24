import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// جلسة دخول (Firebase Auth).
class AuthSession {
  AuthSession(this.idToken, this.refreshToken, this.uid);
  final String idToken, refreshToken, uid;
}

/// ما يوصل للنت (أو السيرفر ما يرد): الجهاز يكمل بدون نت لمدة محددة.
class OfflineError implements Exception {
  OfflineError([this.message = 'ما كو اتصال بالنت']);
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

/// Firebase (Auth + Firestore) عن طريق REST: نفس الكود للأندرويد والويندوز، بدون مكتبات Firebase.
class FirebaseBackend implements LicenseBackend {
  /// [authBase]/[tokenBase]/[firestoreBase]: للمحاكي المحلي بالاختبار (Firebase Emulator).
  FirebaseBackend(this.apiKey, this.projectId,
      {http.Client? client,
      this.authBase = 'https://identitytoolkit.googleapis.com',
      this.tokenBase = 'https://securetoken.googleapis.com',
      this.firestoreBase = 'https://firestore.googleapis.com'})
      : _http = client ?? http.Client();
  final String apiKey, projectId, authBase, tokenBase, firestoreBase;
  final http.Client _http;
  static const _timeout = Duration(seconds: 20);

  String get _docs => '$firestoreBase/v1/projects/$projectId/databases/(default)/documents';

  Future<http.Response> _send(Future<http.Response> Function() f) async {
    try {
      return await f().timeout(_timeout);
    } on SocketException {
      throw OfflineError();
    } on TimeoutException {
      throw OfflineError('النت بطيء أو مقطوع');
    } on http.ClientException {
      throw OfflineError();
    } on HandshakeException {
      throw OfflineError();
    }
  }

  Map<String, dynamic> _json(http.Response r) {
    if (r.statusCode >= 500) throw OfflineError('السيرفر ما يرد هسه');
    final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode >= 400) {
      final msg = (body['error'] is Map ? (body['error'] as Map)['message'] : null)?.toString() ?? 'HTTP ${r.statusCode}';
      throw DeniedError(_friendly(msg));
    }
    return body;
  }

  static String _friendly(String m) {
    if (m.contains('INVALID_PASSWORD') || m.contains('INVALID_LOGIN_CREDENTIALS') || m.contains('EMAIL_NOT_FOUND')) return 'الإيميل أو كلمة المرور غلط';
    if (m.contains('TOO_MANY_ATTEMPTS')) return 'محاولات كثيرة: انتظر شوية';
    if (m.contains('PERMISSION_DENIED') || m.contains('Missing or insufficient permissions')) return 'مو مسموح';
    if (m.contains('ADMIN_ONLY_OPERATION') || m.contains('OPERATION_NOT_ALLOWED')) return 'الدخول المجهول مو مفعّل بمشروع Firebase';
    if (m.contains('API key not valid')) return 'مفتاح Firebase غلط';
    return m;
  }

  AuthSession _session(Map<String, dynamic> j) => AuthSession(
      '${j['idToken'] ?? j['id_token']}', '${j['refreshToken'] ?? j['refresh_token']}', '${j['localId'] ?? j['user_id']}');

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
