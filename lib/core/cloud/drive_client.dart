import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../cancel.dart';
import '../net/http_client.dart';

/// ملف بالدرايف.
class DriveFile {
  DriveFile({required this.id, required this.name, this.size, this.modified, this.description = ''});
  final String id;
  final String name;
  final int? size;
  final DateTime? modified;

  /// ملخص محتوى النسخة (يُكتب عند الرفع): يُعرض قبل التنزيل.
  final String description;

  factory DriveFile.fromJson(Map<String, dynamic> j) => DriveFile(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        size: int.tryParse('${j['size'] ?? ''}'),
        modified: DateTime.tryParse('${j['modifiedTime'] ?? ''}')?.toLocal(),
        description: '${j['description'] ?? ''}',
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
  DriveClient(this._token, {http.Client? client, this.chunkSize = 8 << 20, this.retryWait = const Duration(seconds: 1)}) : _http = client ?? NexaHttpClient();

  /// قطعة الرفع (من مضاعفات 256 كيلوبايت كما يطلب Google)، وأول انتظار قبل إعادة المحاولة (يتضاعف).
  final int chunkSize;
  final Duration retryWait;
  static const _maxRetries = 6;
  final TokenProvider _token;
  final http.Client _http;

  static const _folderMime = 'application/vnd.google-apps.folder';
  static const _fields = 'id,name,size,modifiedTime,description';

  Future<http.Response> _send(String method, Uri url,
      {Map<String, String>? headers, Object? body, bool retried = false, Duration timeout = const Duration(seconds: 90)}) async {
    final token = await _token(force: retried);
    final req = http.Request(method, url)
      ..followRedirects = method == 'GET'
      ..headers['Authorization'] = 'Bearer $token';
    if (headers != null) req.headers.addAll(headers);
    if (body is String) req.body = body;
    if (body is List<int>) req.bodyBytes = body;
    // اتصال معلّق لا ينتظر للأبد
    final res = await _http.send(req).then(http.Response.fromStream).timeout(timeout);
    if (res.statusCode == 401 && !retried) {
      return _send(method, url, headers: headers, body: body, retried: true, timeout: timeout);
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

  /// رفع ملف من القرص قطعةً قطعة: لا يُحمَّل بالذاكرة، وانقطاع الإنترنت يكمل من حيث توقف.
  Future<DriveFile> uploadFile(String folderId, String name, File file, {String mime = 'application/zip', String description = '', void Function(int sent, int total)? progress}) async {
    final total = await file.length();
    if (total == 0) throw DriveError('الملف فارغ');
    final start = await _send(
      'POST',
      Uri.https('www.googleapis.com', '/upload/drive/v3/files', {'uploadType': 'resumable', 'fields': _fields}),
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'X-Upload-Content-Type': mime,
        'X-Upload-Content-Length': '$total',
      },
      body: jsonEncode({'name': name, 'parents': [folderId], if (description.isNotEmpty) 'description': description}),
    );
    final loc = start.headers['location'];
    if (loc == null) throw DriveError('لم يُرجع Google Drive رابط الرفع');
    final url = Uri.parse(loc);
    final raf = await file.open();
    try {
      var at = 0, fails = 0;
      var ask = false; // بعد انقطاع: يُسأل Google كم وصل
      while (true) {
        final http.Response r;
        try {
          if (ask) {
            r = await _send('PUT', url, headers: {'Content-Range': 'bytes */$total'}, body: const <int>[]);
          } else {
            await raf.setPosition(at);
            final chunk = await raf.read(total - at < chunkSize ? total - at : chunkSize);
            if (chunk.isEmpty) throw DriveError('تغيّر الملف أثناء الرفع');
            r = await _send('PUT', url,
                headers: {'Content-Type': mime, 'Content-Range': 'bytes $at-${at + chunk.length - 1}/$total'}, body: chunk, timeout: const Duration(minutes: 10));
          }
        } catch (e) {
          final fatal = e is CancelSignal || e is DriveError && (e.status == null || (e.status! < 500 && e.status != 429 && e.status != 408));
          if (fatal || ++fails > _maxRetries) rethrow;
          await Future<void>.delayed(retryWait * (1 << (fails - 1)));
          ask = true;
          continue;
        }
        if (r.statusCode == 200 || r.statusCode == 201) {
          progress?.call(total, total);
          return DriveFile.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
        }
        // 308: وصل إلى هنا
        final m = RegExp(r'-(\d+)$').firstMatch(r.headers['range'] ?? '');
        final next = m == null ? 0 : int.parse(m[1]!) + 1;
        if (next > at) fails = 0;
        if (!ask && next <= at && ++fails > _maxRetries) throw DriveError('توقف الرفع إلى Google Drive، أعد المحاولة');
        at = next;
        ask = false;
        progress?.call(at, total);
      }
    } finally {
      await raf.close();
    }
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

  /// تنزيل إلى ملف مباشرة، والانقطاع يكمل من حيث توقف. لا يبقى ملف ناقص إذا فشل.
  Future<void> downloadTo(String fileId, File dest, {void Function(int got)? progress}) async {
    final url = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {'alt': 'media'});
    final part = File('${dest.path}.part');
    var got = 0, fails = 0;
    var fresh = false;
    int? total;
    try {
      if (await part.exists()) await part.delete();
      while (true) {
        try {
          final req = http.Request('GET', url)..headers['Authorization'] = 'Bearer ${await _token(force: fresh)}';
          if (got > 0) req.headers['Range'] = 'bytes=$got-';
          final res = await _http.send(req).timeout(const Duration(seconds: 90));
          if (res.statusCode == 401 && !fresh) {
            unawaited(res.stream.drain<void>().catchError((_) {}));
            fresh = true;
            continue;
          }
          if (res.statusCode >= 400) {
            final full = await http.Response.fromStream(res);
            throw DriveError(_explain(full), full.statusCode);
          }
          if (got > 0 && res.statusCode != 206) got = 0; // الخادم أعاد الملف من أوله
          final len = res.contentLength;
          if (len != null) total = got + len;
          final out = await part.open(mode: got > 0 ? FileMode.append : FileMode.write);
          try {
            await for (final b in res.stream.timeout(const Duration(seconds: 60))) {
              await out.writeFrom(b);
              got += b.length;
              progress?.call(got);
            }
          } finally {
            await out.close();
          }
          if (total != null && got < total) throw const SocketException('انقطع التنزيل');
          break;
        } catch (e) {
          final fatal = e is CancelSignal || e is FileSystemException || (e is DriveError && (e.status == null || (e.status! < 500 && e.status != 429 && e.status != 408)));
          if (fatal || ++fails > _maxRetries) rethrow;
          got = await part.exists() ? await part.length() : 0;
          await Future<void>.delayed(retryWait * (1 << (fails - 1)));
        }
      }
      if (await dest.exists()) await dest.delete();
      await part.rename(dest.path);
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// إلى سلة Google Drive: تبقى 30 يوماً ويمكن إرجاعها من هناك.
  Future<void> trash(String fileId) async {
    await _patch(fileId, {'trashed': true});
  }

  Future<DriveFile> rename(String fileId, String name) async => DriveFile.fromJson(jsonDecode((await _patch(fileId, {'name': name})).body) as Map<String, dynamic>);

  Future<http.Response> _patch(String fileId, Map<String, Object?> body) => _send('PATCH', Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {'fields': _fields}),
      headers: {'Content-Type': 'application/json; charset=utf-8'}, body: jsonEncode(body));

  Future<void> delete(String fileId) async {
    await _send('DELETE', Uri.https('www.googleapis.com', '/drive/v3/files/$fileId'));
  }
}
