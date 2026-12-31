import 'dart:io';

import 'package:google_sign_in/google_sign_in.dart';

import '../net/http_client.dart';
import '../secure_text.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'desktop_oauth.dart';
import 'drive_client.dart';
import 'google_config.dart';

/// حساب Google واحد لنيكسا (هاتف: مكتبة Google الرسمية، لابتوب: المتصفح).
class GoogleAccount {
  GoogleAccount._();
  static final GoogleAccount instance = GoogleAccount._();

  /// حساب نيكسا الشغّال: كل حساب درايفه الخاص (حساب Google مالته)، حتى نسخ شخص ما تروح لدرايف شخص ثاني.
  static String? scope;
  static String get _kEmail => scope == null ? 'google_email' : 'google_email_$scope';
  static String get _kRefresh => scope == null ? 'google_refresh_token' : 'google_refresh_token_$scope';

  /// بدّل حساب نيكسا: جلسة Google السابقة ما تنستخدم للحساب الجديد.
  void setScope(String? uid) {
    if (scope == uid) return;
    scope = uid;
    _android = null;
    _desktop = null;
    _lastAndroidToken = null;
  }

  final _http = NexaHttpClient();
  bool _inited = false;
  GoogleSignInAccount? _android;
  OAuthTokens? _desktop;
  String? _lastAndroidToken;

  static bool get supported => debugDrive != null || Platform.isAndroid || Platform.isWindows;

  /// للاختبار: Drive وهمي بدل الحقيقي.
  static DriveClient Function()? debugDrive;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// الإيميل المسجل (null = ما مسجل).
  Future<String?> email() async => (await _prefs).getString(_kEmail);

  Future<void> _initAndroid() async {
    if (_inited) return;
    await GoogleSignIn.instance.initialize(serverClientId: GoogleConfig.webClientId);
    _inited = true;
  }

  /// تسجيل الدخول (يفتح اختيار الحساب أو المتصفح). يرجع الإيميل.
  Future<String> signIn() async {
    final prefs = await _prefs;
    if (Platform.isAndroid) {
      await _initAndroid();
      try {
        _android = await GoogleSignIn.instance.authenticate(scopeHint: const [GoogleConfig.driveScope]);
        final authz = await _android!.authorizationClient.authorizeScopes(const [GoogleConfig.driveScope]);
        _lastAndroidToken = authz.accessToken;
      } on GoogleSignInException catch (e) {
        throw OAuthError(_androidError(e));
      }
      await prefs.setString(_kEmail, _android!.email);
      return _android!.email;
    }
    if (Platform.isWindows) {
      final rx = await LoopbackReceiver.start();
      final verifier = randomVerifier();
      final state = randomVerifier().substring(0, 16);
      final url = buildAuthUrl(
        clientId: GoogleConfig.desktopClientId,
        redirectUri: rx.redirectUri,
        scopes: GoogleConfig.scopes,
        state: state,
        challenge: codeChallenge(verifier),
      );
      var opened = false;
      try {
        opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      } catch (_) {}
      if (!opened) {
        await rx.close();
        throw OAuthError('تعذّر فتح المتصفح');
      }
      final code = await rx.waitForCode(state);
      final t = await exchangeCode(_http,
          code: code,
          verifier: verifier,
          redirectUri: rx.redirectUri,
          clientId: GoogleConfig.desktopClientId,
          clientSecret: GoogleConfig.desktopClientSecret);
      if (t.refreshToken == null) throw OAuthError('لم يُرجع Google مفتاحاً دائماً، حاول مرة أخرى');
      _desktop = t;
      await prefs.setString(_kRefresh, protectText(t.refreshToken!));
      final mail = t.email ?? 'حساب Google';
      await prefs.setString(_kEmail, mail);
      return mail;
    }
    throw OAuthError('تسجيل الدخول متاح على أندرويد وويندوز فقط');
  }

  /// للدخول لنيكسا بحساب Google: هوية الحساب (id token) والإيميل. ما يحتاج إذن الدرايف.
  Future<(String, String)> loginIdToken() async {
    if (Platform.isAndroid) {
      await _initAndroid();
      try {
        final acc = await GoogleSignIn.instance.authenticate();
        final t = acc.authentication.idToken;
        if (t == null || t.isEmpty) throw OAuthError('لم يُرجع Google هوية الحساب، حاول مرة أخرى');
        return (t, acc.email);
      } on GoogleSignInException catch (e) {
        throw OAuthError(_androidError(e));
      }
    }
    if (Platform.isWindows) {
      final rx = await LoopbackReceiver.start();
      final verifier = randomVerifier();
      final state = randomVerifier().substring(0, 16);
      final url = buildAuthUrl(
        clientId: GoogleConfig.desktopClientId,
        redirectUri: rx.redirectUri,
        scopes: const ['openid', 'email', 'profile'],
        state: state,
        challenge: codeChallenge(verifier),
      );
      var opened = false;
      try {
        opened = await launchUrl(url, mode: LaunchMode.externalApplication);
      } catch (_) {}
      if (!opened) {
        await rx.close();
        throw OAuthError('تعذّر فتح المتصفح');
      }
      final code = await rx.waitForCode(state);
      final t = await exchangeCode(_http,
          code: code,
          verifier: verifier,
          redirectUri: rx.redirectUri,
          clientId: GoogleConfig.desktopClientId,
          clientSecret: GoogleConfig.desktopClientSecret);
      if (t.idToken == null) throw OAuthError('لم يُرجع Google هوية الحساب، حاول مرة أخرى');
      return (t.idToken!, t.email ?? '');
    }
    throw OAuthError('الدخول بحساب Google متاح على أندرويد وويندوز فقط');
  }

  String _androidError(GoogleSignInException e) => switch (e.code) {
        GoogleSignInExceptionCode.canceled => 'أُلغي تسجيل الدخول (إذا لم تلغِه أنت: تأكد أن بريدك مضاف مستخدماً تجريبياً)',
        GoogleSignInExceptionCode.clientConfigurationError => 'إعدادات Google Cloud ناقصة (الحزمة أو SHA-1)',
        GoogleSignInExceptionCode.uiUnavailable => 'لا يمكن فتح نافذة الحساب الآن',
        _ => 'خطأ في تسجيل الدخول: ${e.description ?? e.code.name}',
      };

  /// مفتاح وصول للدرايف. interactive=false للنسخ التلقائي (بدون نوافذ).
  Future<String> accessToken({bool force = false, bool interactive = true}) async {
    if (Platform.isAndroid) {
      await _initAndroid();
      final want = (await _prefs).getString(_kEmail);
      if (want == null) throw OAuthError('سجّل الدخول إلى Google أولاً');
      _android ??= await GoogleSignIn.instance.attemptLightweightAuthentication(reportAllExceptions: false);
      // جلسة Google بالهاتف لحساب ثاني (شخص ثاني بنفس الهاتف): ما تنستخدم أبداً
      if (_android != null && _android!.email.toLowerCase() != want.toLowerCase()) {
        _android = null;
        if (!interactive) throw OAuthError('Drive هذا الحساب يحتاج إلى تسجيل الدخول بحساب Google ($want)');
        await signIn();
      }
      if (_android == null) throw OAuthError('سجّل الدخول إلى Google أولاً');
      if (force && _lastAndroidToken != null) {
        await _android!.authorizationClient.clearAuthorizationToken(accessToken: _lastAndroidToken!);
      }
      var authz = await _android!.authorizationClient.authorizationForScopes(const [GoogleConfig.driveScope]);
      if (authz == null && interactive) {
        authz = await _android!.authorizationClient.authorizeScopes(const [GoogleConfig.driveScope]);
      }
      if (authz == null) throw OAuthError('يلزم السماح بالوصول إلى Google Drive، افتح النسخ الاحتياطي وسجّل الدخول');
      _lastAndroidToken = authz.accessToken;
      return authz.accessToken;
    }
    final prefs = await _prefs;
    final refresh = unprotectText(prefs.getString(_kRefresh));
    if (refresh == null) throw OAuthError('سجّل الدخول إلى Google أولاً');
    if (_desktop == null || _desktop!.expired || force) {
      _desktop = await refreshTokens(_http,
          refreshToken: refresh,
          clientId: GoogleConfig.desktopClientId,
          clientSecret: GoogleConfig.desktopClientSecret,
          email: prefs.getString(_kEmail));
    }
    return _desktop!.accessToken;
  }

  DriveClient drive({bool interactive = true}) =>
      debugDrive?.call() ??
      DriveClient(({bool force = false}) => accessToken(force: force, interactive: interactive), client: _http);

  Future<void> signOut() async {
    final prefs = await _prefs;
    if (Platform.isAndroid) {
      try {
        await _initAndroid();
        await GoogleSignIn.instance.disconnect();
      } catch (_) {}
      _android = null;
    }
    final refresh = unprotectText(prefs.getString(_kRefresh));
    if (refresh != null) {
      try {
        await _http.post(Uri.https('oauth2.googleapis.com', '/revoke'), body: {'token': refresh});
      } catch (_) {}
    }
    _desktop = null;
    await prefs.remove(_kRefresh);
    await prefs.remove(_kEmail);
  }
}
