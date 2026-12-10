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

  /// يستدعى لكل ملف يوصل (الاسم، البايتات).
  final Future<void> Function(String name, Uint8List bytes) onFile;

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
          await onFile(name, builder.takeBytes());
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

/// إرسال ملف لجهاز ثاني.
Future<void> sendFile(String hostPort, String pin, String name, Uint8List bytes) async {
  final hp = hostPort.contains(':') ? hostPort : '$hostPort:8787';
  final uri = Uri.parse('http://$hp/upload').replace(queryParameters: {'pin': pin, 'name': name});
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
