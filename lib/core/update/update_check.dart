import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// مكان الإصدارات على GitHub.
const updateRepo = 'iraqkirkuk003-svg/mansati';
const releasesPage = 'https://github.com/$updateRepo/releases/latest';

/// مفتاح قراءة اختياري (وقت البناء) حتى يشتغل الفحص والمستودع خاص.
const _token = String.fromEnvironment('UPDATE_TOKEN');

class UpdateInfo {
  UpdateInfo({required this.version, required this.page, this.apk, this.windowsZip, this.notes = ''});
  final String version;
  final String page;
  final String? apk;
  final String? windowsZip;
  final String notes;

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
Future<UpdateInfo?> checkForUpdate(String current, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c.get(
      Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'),
      headers: {
        'Accept': 'application/vnd.github+json',
        if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
      },
    ).timeout(const Duration(seconds: 15));
    if (r.statusCode == 404) {
      throw UpdateUnavailable('لا يمكن قراءة الإصدارات تلقائياً (المستودع خاص أو لا يوجد إصدار منشور). '
          'افتح صفحة الإصدارات بالمتصفح للتحقق.');
    }
    if (r.statusCode != 200) throw UpdateUnavailable('تعذّر التحقق من التحديث الآن (رمز ${r.statusCode}).');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final tag = (j['tag_name'] as String? ?? '').replaceFirst(RegExp(r'^[vV]'), '');
    if (tag.isEmpty) return null;
    // نسخة تجريبية (بدون رقم) تعتبر أقدم من أي إصدار
    final known = RegExp(r'^\d').hasMatch(current);
    if (known && compareVersions(tag, current) <= 0) return null;
    String? asset(bool Function(String) ok) {
      for (final a in (j['assets'] as List? ?? const [])) {
        final name = (a as Map)['name'] as String? ?? '';
        if (ok(name.toLowerCase())) return a['browser_download_url'] as String?;
      }
      return null;
    }

    return UpdateInfo(
      version: tag,
      page: j['html_url'] as String? ?? releasesPage,
      apk: asset((n) => n.endsWith('.apk')),
      windowsZip: asset((n) => n.endsWith('.zip') && n.contains('windows')),
      notes: j['body'] as String? ?? '',
    );
  } finally {
    if (client == null) c.close();
  }
}
