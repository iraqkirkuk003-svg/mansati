import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// نقل الملفات بين الهاتف واللابتوب على نفس الواي فاي (بدون نت خارجي).
/// المستقبل يشغل خادم صغير برمز سري، والمرسل يكتب العنوان والرمز.
class LanReceiver {
  LanReceiver({required this.onFile});

  /// يستدعى لكل ملف يوصل (الاسم، البايتات، والمسار داخل المجلد إذا انرسل مجلد كامل).
  final Future<void> Function(String name, Uint8List bytes, String? folderPath) onFile;

  HttpServer? _server;
  final String pin = (Random.secure().nextInt(9000) + 1000).toString();
  int received = 0;

  int? get port => _server?.port;

  Future<void> start({int port = 8787}) async {
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server!.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.uri.path == '/ping') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'app': 'mansati'}));
      } else if (req.uri.path == '/upload' && req.method == 'POST') {
        if (req.uri.queryParameters['pin'] != pin) {
          res.statusCode = HttpStatus.forbidden;
          res.write('wrong pin');
        } else {
          final name = req.uri.queryParameters['name'] ?? 'ملف';
          final builder = BytesBuilder(copy: false);
          await for (final chunk in req) {
            builder.add(chunk);
          }
          final path = safeRelativePath(req.uri.queryParameters['path']);
          await onFile(name, builder.takeBytes(), path);
          received++;
          res.write('ok');
        }
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      res.write('$e');
    } finally {
      await res.close();
    }
  }

  Future<void> stop() async => _server?.close(force: true);
}

/// عناوين الجهاز على الشبكة المحلية (حتى تكتبها بالجهاز الثاني).
Future<List<String>> localAddresses() async {
  final out = <String>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      if (!a.isLoopback && !a.address.startsWith('169.254')) out.add(a.address);
    }
  }
  return out;
}

/// مسار نسبي آمن داخل مجلد (يشيل .. والمسارات المطلقة) أو null.
String? safeRelativePath(String? p) {
  if (p == null) return null;
  final parts = p.replaceAll('\\', '/').split('/').map((e) => e.trim()).where((e) => e.isNotEmpty && e != '.' && e != '..').map(
        (e) => e.replaceAll(RegExp(r'[<>:"|?*\x00-\x1F]'), '_'),
      ).toList();
  return parts.isEmpty ? null : parts.join('/');
}

/// كل ملفات مجلد (وكل المجلدات الي بداخله) مع مسارها النسبي، مبدوءة باسم المجلد نفسه.
Future<List<(String relPath, File file)>> listFolder(String dir) async {
  final root = Directory(dir);
  final base = root.path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final top = base.split('/').last;
  final out = <(String, File)>[];
  await for (final e in root.list(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final rel = e.path.replaceAll('\\', '/').substring(base.length).replaceAll(RegExp(r'^/+'), '');
    out.add(('$top/$rel', e));
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return out;
}

/// إرسال ملف لجهاز ثاني. [folderPath] = مساره داخل مجلد (مثل "الأوراق/2026/كشف.xlsx").
Future<void> sendFile(String hostPort, String pin, String name, Uint8List bytes, {String? folderPath}) async {
  final hp = hostPort.contains(':') ? hostPort : '$hostPort:8787';
  final uri = Uri.parse('http://$hp/upload').replace(queryParameters: {
    'pin': pin,
    'name': name,
    if (folderPath != null) 'path': folderPath,
  });
  final r = await http.post(uri, body: bytes).timeout(const Duration(minutes: 5));
  if (r.statusCode == 403) throw 'الرمز غلط';
  if (r.statusCode != 200) throw 'فشل الإرسال (${r.statusCode})';
}

/// يتأكد إن الجهاز الثاني شغال.
Future<bool> ping(String hostPort) async {
  final hp = hostPort.contains(':') ? hostPort : '$hostPort:8787';
  try {
    final r = await http.get(Uri.parse('http://$hp/ping')).timeout(const Duration(seconds: 5));
    return r.statusCode == 200 && r.body.contains('mansati');
  } catch (_) {
    return false;
  }
}
