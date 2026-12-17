import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../net/http_client.dart';

/// ملف بالدرايف.
class DriveFile {
  DriveFile({required this.id, required this.name, this.size, this.modified});
  final String id;
  final String name;
  final int? size;
  final DateTime? modified;

  factory DriveFile.fromJson(Map<String, dynamic> j) => DriveFile(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        size: int.tryParse('${j['size'] ?? ''}'),
        modified: DateTime.tryParse('${j['modifiedTime'] ?? ''}')?.toLocal(),
      );
}

class DriveError implements Exception {
  DriveError(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// يجيب مفتاح وصول صالح. force=true يعني جدده (بعد رفض 401).
typedef TokenProvider = Future<String> Function({bool force});

/// تعامل مباشر ويه Google Drive API v3 (رفع، قائمة، تنزيل، حذف) داخل مجلد نيكسا.
class DriveClient {
  DriveClient(this._token, {http.Client? client}) : _http = client ?? NexaHttpClient();
  final TokenProvider _token;
  final http.Client _http;

  static const _folderMime = 'application/vnd.google-apps.folder';
  static const _fields = 'id,name,size,modifiedTime';

  Future<http.Response> _send(String method, Uri url,
      {Map<String, String>? headers, Object? body, bool retried = false}) async {
    final token = await _token(force: retried);
    final req = http.Request(method, url)..headers['Authorization'] = 'Bearer $token';
    if (headers != null) req.headers.addAll(headers);
    if (body is String) req.body = body;
    if (body is List<int>) req.bodyBytes = body;
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode == 401 && !retried) {
      return _send(method, url, headers: headers, body: body, retried: true);
    }
    if (res.statusCode >= 400) throw DriveError(_explain(res), res.statusCode);
    return res;
  }

  String _explain(http.Response r) {
    String msg = '';
    try {
      final j = jsonDecode(r.body);
      msg = (j['error']?['message'] ?? '') as String;
    } catch (_) {}
    return switch (r.statusCode) {
      401 => 'انتهت صلاحية الدخول، سجّل الدخول إلى Google من جديد',
      403 when msg.contains('storage') || msg.contains('quota') => 'مساحة Google Drive ممتلئة',
      403 => 'Google رفض الطلب: $msg',
      404 => 'الملف غير موجود في Google Drive',
      _ => 'خطأ في Google Drive (${r.statusCode}) $msg'.trim(),
    };
  }

  static String _q(String s) => s.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  /// يدور على مجلد بالاسم بدون ما يسويه (null إذا ما موجود).
  Future<String?> findFolder(String name) async {
    final r = await _send('GET', Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': "name = '${_q(name)}' and mimeType = '$_folderMime' and trashed = false",
      'fields': 'files(id)',
      'spaces': 'drive',
    }));
    final files = (jsonDecode(r.body)['files'] as List?) ?? const [];
    return files.isEmpty ? null : files.first['id'] as String;
  }

  /// يرجع مجلد نيكسا بالدرايف، ويسويه إذا ما موجود.
  Future<String> ensureFolder(String name) async {
    final r = await _send('GET', Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': "name = '${_q(name)}' and mimeType = '$_folderMime' and trashed = false",
      'fields': 'files(id)',
      'spaces': 'drive',
    }));
    final files = (jsonDecode(r.body)['files'] as List?) ?? const [];
    if (files.isNotEmpty) return files.first['id'] as String;
    final c = await _send('POST', Uri.https('www.googleapis.com', '/drive/v3/files', {'fields': 'id'}),
        headers: {'Content-Type': 'application/json; charset=utf-8'},
        body: jsonEncode({'name': name, 'mimeType': _folderMime}));
    return jsonDecode(c.body)['id'] as String;
  }

  /// رفع (Resumable حتى يتحمل الملفات الكبيرة).
  Future<DriveFile> upload(String folderId, String name, Uint8List bytes,
      {String mime = 'application/zip'}) async {
    final start = await _send(
      'POST',
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {'uploadType': 'resumable', 'fields': _fields}),
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'X-Upload-Content-Type': mime,
        'X-Upload-Content-Length': '${bytes.length}',
      },
      body: jsonEncode({'name': name, 'parents': [folderId]}),
    );
    final loc = start.headers['location'];
    if (loc == null) throw DriveError('لم يُرجع Google Drive رابط الرفع');
    final put = await _send('PUT', Uri.parse(loc), headers: {'Content-Type': mime}, body: bytes);
    return DriveFile.fromJson(jsonDecode(put.body) as Map<String, dynamic>);
  }

  /// ملفات المجلد، الأحدث أول.
  Future<List<DriveFile>> list(String folderId) async {
    final out = <DriveFile>[];
    String? page;
    // كل الصفحات (أكثر من 100 نسخة ما تختفي القديمة)
    for (var i = 0; i < 50; i++) {
      final r = await _send('GET', Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q': "'${_q(folderId)}' in parents and trashed = false",
        'orderBy': 'modifiedTime desc',
        'fields': 'nextPageToken,files($_fields)',
        'pageSize': '100',
        if (page != null) 'pageToken': page,
      }));
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      for (final f in (j['files'] as List? ?? const [])) {
        out.add(DriveFile.fromJson(f as Map<String, dynamic>));
      }
      page = j['nextPageToken'] as String?;
      if (page == null || page.isEmpty) break;
    }
    return out;
  }

  Future<Uint8List> download(String fileId) async {
    final r = await _send('GET', Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {'alt': 'media'}));
    return r.bodyBytes;
  }

  Future<void> delete(String fileId) async {
    await _send('DELETE', Uri.https('www.googleapis.com', '/drive/v3/files/$fileId'));
  }
}
