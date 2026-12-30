import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';

/// مكان الإصدارات على GitHub.
const updateRepo = 'iraqkirkuk003-svg/mansati';
const releasesPage = 'https://github.com/$updateRepo/releases/latest';

/// مفتاح قراءة اختياري (وقت البناء) حتى يشتغل الفحص والمستودع خاص.
const _token = String.fromEnvironment('UPDATE_TOKEN');

class UpdateInfo {
  UpdateInfo({required this.version, required this.page, this.apk, this.windowsZip, this.apkSha, this.windowsSha, this.notes = ''});
  final String version;
  final String page;
  final String? apk;
  final String? windowsZip;
  final String notes;

  /// بصمة SHA-256 للملف كما نشرها GitHub (إن وُجدت).
  final String? apkSha, windowsSha;

  /// رابط التنزيل المناسب لهذا الجهاز.
  String get download => (Platform.isWindows ? windowsZip : apk) ?? page;
}

class UpdateUnavailable implements Exception {
  UpdateUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// يقارن أرقام الإصدارات مثل 0.3.24 و 0.3.9: موجب إذا [a] أحدث.
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[.+-]')).map((x) => int.tryParse(x) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// يرجع آخر إصدار إذا أحدث من [current]، أو null إذا البرنامج محدّث.
/// يجرب واجهة GitHub أولاً، وإذا ما وصلها (شبكة تحجبها، حد الطلبات...) يجرب صفحة الإصدارات نفسها.
Future<UpdateInfo?> checkForUpdate(String current, {http.Client? client}) async {
  try {
    return await _checkApi(current, client);
  } on UpdateUnavailable {
    rethrow;
  } catch (e) {
    try {
      return await _checkWeb(current, client);
    } catch (_) {
      throw UpdateUnavailable('تعذّر الوصول إلى GitHub من هذا الجهاز ($e). '
          'تحقق من الإنترنت، أو افتح صفحة الإصدارات بالمتصفح.');
    }
  }
}

/// بدون واجهة GitHub: صفحة "آخر إصدار" تحوّل لرابط بيه رقم الإصدار، وروابط الملفات معروفة.
Future<UpdateInfo?> _checkWeb(String current, http.Client? client) async {
  final c = client ?? NexaHttpClient();
  try {
    final req = http.Request('GET', Uri.parse(releasesPage))..followRedirects = false;
    final res = await c.send(req).timeout(const Duration(seconds: 20));
    final loc = res.headers['location'] ?? '';
    final m = RegExp(r'/releases/tag/v?([0-9][0-9.]*)').firstMatch(loc);
    if (m == null) throw const HttpException('no release tag');
    final tag = m.group(1)!;
    final known = RegExp(r'^\d').hasMatch(current);
    if (known && compareVersions(tag, current) <= 0) return null;
    const base = 'https://github.com/$updateRepo/releases/download';
    return UpdateInfo(
      version: tag,
      page: 'https://github.com/$updateRepo/releases/tag/v$tag',
      apk: '$base/v$tag/nexa-$tag.apk',
      windowsZip: '$base/v$tag/nexa-windows-$tag.zip',
    );
  } finally {
    if (client == null) c.close();
  }
}

Future<UpdateInfo?> _checkApi(String current, http.Client? client) async {
  final c = client ?? NexaHttpClient();
  try {
    final r = await c.get(
      Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'),
      headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'NEXA-app',
        if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
      },
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode == 404) {
      throw UpdateUnavailable('لا يمكن قراءة الإصدارات تلقائياً (المستودع خاص أو لا يوجد إصدار منشور). '
          'افتح صفحة الإصدارات بالمتصفح للتحقق.');
    }
    // حد الطلبات أو خطأ مؤقت بالواجهة: نخلي البحث البديل (صفحة الإصدارات) يجرب
    if (r.statusCode != 200) throw HttpException('GitHub API ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final tag = (j['tag_name'] as String? ?? '').replaceFirst(RegExp(r'^[vV]'), '');
    if (tag.isEmpty) return null;
    // نسخة تجريبية (بدون رقم) تعتبر أقدم من أي إصدار
    final known = RegExp(r'^\d').hasMatch(current);
    if (known && compareVersions(tag, current) <= 0) return null;
    String? asset(bool Function(String) ok, [String field = 'browser_download_url']) {
      for (final a in (j['assets'] as List? ?? const [])) {
        final name = (a as Map)['name'] as String? ?? '';
        if (ok(name.toLowerCase())) return a[field] as String?;
      }
      return null;
    }

    String? sha(bool Function(String) ok) {
      final d = asset(ok, 'digest') ?? '';
      return d.startsWith('sha256:') ? d.substring(7) : null;
    }

    bool isApk(String n) => n.endsWith('.apk');
    bool isWin(String n) => n.endsWith('.zip') && n.contains('windows');
    return UpdateInfo(
      version: tag,
      page: j['html_url'] as String? ?? releasesPage,
      apk: asset(isApk),
      windowsZip: asset(isWin),
      apkSha: sha(isApk),
      windowsSha: sha(isWin),
      notes: j['body'] as String? ?? '',
    );
  } finally {
    if (client == null) c.close();
  }
}
