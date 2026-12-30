import 'package:nexa/core/license/backend.dart';
import 'package:nexa/core/license/license.dart';

/// سيرفر وهمي بقواعد مثل قواعد Firestore المقترحة.
class FakeBackend implements LicenseBackend {
  final docs = <String, Map<String, Object?>>{};
  final tokens = <String, String>{}; // token -> uid
  final admins = <String>{'admin-uid'};
  bool offline = false;
  var _n = 0;
  final users = {'dev@example.com': ('سر المطور', 'admin-uid')};

  void _net() {
    if (offline) throw OfflineError();
  }

  AuthSession _s(String uid) {
    final t = 't${_n++}';
    tokens[t] = uid;
    return AuthSession(t, 'r:$uid', uid);
  }

  String _uid(String token) => tokens[token] ?? (throw DeniedError('غير مسموح'));
  bool _admin(String token) => admins.contains(_uid(token));

  @override
  Future<AuthSession> signUpAnon() async {
    _net();
    return _s('anon${_n++}');
  }

  @override
  Future<AuthSession> refresh(String r) async {
    _net();
    return _s(r.substring(2));
  }

  @override
  Future<AuthSession> signIn(String email, String password) async {
    _net();
    final u = users[email];
    if (u == null || u.$1 != password) throw DeniedError('البريد الإلكتروني أو كلمة المرور خاطئة');
    return _s(u.$2);
  }

  @override
  Future<Map<String, Object?>?> get(String path, String token) async {
    _net();
    final uid = _uid(token);
    if (path.startsWith('devices/') && !_admin(token) && path != 'devices/$uid') throw DeniedError('غير مسموح');
    final d = docs[path];
    return d == null ? null : Map.of(d);
  }

  @override
  Future<void> create(String collection, String id, Map<String, Object?> data, String token) async {
    _net();
    final uid = _uid(token);
    if (docs.containsKey('$collection/$id')) throw DeniedError('موجود');
    if (!_admin(token) && (id != uid || data['status'] != 'active')) throw DeniedError('غير مسموح');
    docs['$collection/$id'] = Map.of(data);
  }

  @override
  Future<void> update(String path, Map<String, Object?> data, String token) async {
    _net();
    final uid = _uid(token);
    final cur = docs[path];
    if (cur == null) throw DeniedError('ما موجود');
    if (!_admin(token)) {
      const allowed = {'lastSeen', 'version', 'name', 'model', 'passVer'};
      if (path != 'devices/$uid' || cur['status'] != 'active' || !allowed.containsAll(data.keys)) throw DeniedError('غير مسموح');
    }
    cur.addAll(data);
  }

  @override
  Future<void> put(String path, Map<String, Object?> data, String token) async {
    _net();
    if (!_admin(token)) throw DeniedError('غير مسموح');
    docs[path] = Map.of(data);
  }

  @override
  Future<List<(String, Map<String, Object?>)>> list(String collection, String token) async {
    _net();
    if (!_admin(token)) throw DeniedError('غير مسموح');
    return [
      for (final e in docs.entries)
        if (e.key.startsWith('$collection/')) (e.key.split('/').last, e.value)
    ];
  }

  @override
  Future<void> delete(String path, String token) async {
    _net();
    if (!_admin(token)) throw DeniedError('غير مسموح');
    docs.remove(path);
  }
}

class MapStore implements KeyStore {
  final m = <String, Object>{};
  @override
  String? getString(String k) => m[k] as String?;
  @override
  int? getInt(String k) => m[k] as int?;
  @override
  Future<void> setString(String k, String v) async => m[k] = v;
  @override
  Future<void> setInt(String k, int v) async => m[k] = v;
  @override
  Future<void> remove(String k) async => m.remove(k);
}

