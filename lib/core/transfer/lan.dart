import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../long_dir.dart';

/// نقل الملفات بين الهاتف واللابتوب على نفس الواي فاي أو نقطة اتصال الهاتف (بدون نت خارجي).
/// المستقبل يشغل خادم صغير برمز سري، والمرسل يلگاه بالبحث أو يكتب رقمه القصير، ويكتب الرمز.
class LanReceiver {
  LanReceiver({required this.onFile, this.tempDir, this.idle = const Duration(minutes: 15), this.onIdle});

  /// بدون أي إرسال لهذي المدة: الاستقبال يتوقف وحده (ما يبقى الجهاز مفتوح على الشبكة).
  final Duration idle;
  final void Function()? onIdle;
  Timer? _idleTimer;

  /// أكبر ملف بالإرسال الواحد (حماية من ملف ضخم يخلّص ذاكرة الجهاز).
  static const maxBytes = 1536 << 20;

  /// يستدعى لكل ملف يوصل (الاسم، ملف مؤقت بمحتواه، والمسار داخل المجلد إذا انرسل مجلد كامل).
  /// الملف المؤقت يُحذف بعدها إذا بقي في مكانه.
  final Future<void> Function(String name, File file, String? folderPath) onFile;

  /// مكان الملفات المؤقتة أثناء الاستلام.
  final Directory? tempDir;

  /// أكثر ما يُستلم في الوقت نفسه (حماية من إغراق الجهاز بالطلبات).
  static const maxParallel = 4;
  int _active = 0, _seq = 0;

  HttpServer? _server;
  /// رمز من ٦ أرقام (عشوائي آمن) لكل جلسة استقبال.
  final String pin = (Random.secure().nextInt(900000) + 100000).toString();
  int received = 0;

  /// محاولات برمز غلط: بعد 5 يتوقف الاستلام لهذي الجلسة (حتى محد يجرب الرموز).
  int wrongPins = 0;
  static const maxWrongPins = 5;

  /// مقارنة بوقت ثابت (ما تكشف كم رقم صح من سرعة الرد).
  bool _pinOk(String? got) {
    final g = _western(got ?? '');
    if (g.length != pin.length) return false;
    var d = 0;
    for (var i = 0; i < pin.length; i++) {
      d |= g.codeUnitAt(i) ^ pin.codeUnitAt(i);
    }
    return d == 0;
  }

  void _armIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(idle, () async {
      await stop();
      onIdle?.call();
    });
  }

  int? get port => _server?.port;

  Future<void> start({int port = defaultPort}) async {
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server!.listen(_handle);
    _armIdle();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.uri.path == '/ping') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'app': 'mansati', 'name': deviceName()}));
      } else if (req.uri.path == '/upload' && req.method == 'POST') {
        if (wrongPins >= maxWrongPins) {
          res.statusCode = HttpStatus.tooManyRequests;
          res.write('locked');
        } else if (!_pinOk(req.headers.value('x-nexa-pin') ?? req.uri.queryParameters['pin'])) {
          wrongPins++;
          res.statusCode = HttpStatus.forbidden;
          res.write('wrong pin');
        } else {
          _armIdle();
          final name = safeFileName(req.uri.queryParameters['name']);
          if (req.contentLength > maxBytes) {
            res.statusCode = HttpStatus.requestEntityTooLarge;
            res.write('too large');
            return;
          }
          if (_active >= maxParallel) {
            res.statusCode = HttpStatus.serviceUnavailable;
            res.write('busy');
            return;
          }
          _active++;
          // يُكتب على القرص مباشرة أثناء الاستلام: ملف كبير لا يملأ ذاكرة الجهاز
          final tmp = File('${(tempDir ?? Directory.systemTemp).path}${Platform.pathSeparator}nexa_rx_${DateTime.now().microsecondsSinceEpoch}_${_seq++}');
          try {
            var got = 0;
            final sink = tmp.openWrite();
            try {
              await sink.addStream(req.map((chunk) {
                got += chunk.length;
                if (got > maxBytes) throw const _TooLarge();
                _armIdle();
                return chunk;
              }));
            } finally {
              await sink.close();
            }
            if (req.contentLength >= 0 && got != req.contentLength) throw const HttpException('انقطع الإرسال');
            final path = safeRelativePath(req.uri.queryParameters['path']);
            await onFile(name, tmp, path);
            received++;
            res.write('ok');
          } on _TooLarge {
            res.statusCode = HttpStatus.requestEntityTooLarge;
            res.write('too large');
          } finally {
            _active--;
            if (await tmp.exists()) await tmp.delete();
          }
        }
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      res.statusCode = HttpStatus.internalServerError;
      res.write('error'); // بلا تفاصيل: الرسالة قد تحوي مسارات هذا الجهاز
    } finally {
      await res.close();
    }
  }

  Future<void> stop() async {
    _idleTimer?.cancel();
    await _server?.close(force: true);
  }
}

class _TooLarge implements Exception {
  const _TooLarge();
}

/// اسم الجهاز يطلع بقائمة الأجهزة عند المرسل.
String deviceName() {
  if (Platform.isAndroid) return 'الهاتف';
  try {
    return 'اللابتوب (${Platform.localHostname})';
  } catch (_) {
    return 'اللابتوب';
  }
}

/// عناوين الجهاز على الشبكة المحلية: الواي فاي، أو نقطة اتصال الهاتف (هوتسبوت)
/// سواء الجهاز هو المشغّل أو المتصل بيها. الشبكات الخاصة أول.
Future<List<String>> localAddresses() async {
  final out = <String>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      final ip = a.address;
      if (a.isLoopback || ip.startsWith('169.254')) continue;
      // شبكات الهاتف (البيانات) والـ VPN ما تفيد للنقل
      if (Platform.isAndroid && RegExp(r'^(rmnet|ccmni|tun|clat|v4-)').hasMatch(i.name)) continue;
      out.add(ip);
    }
  }
  int rank(String ip) => ip.startsWith('192.168.') ? 0 : (ip.startsWith('10.') ? 1 : (ip.startsWith('172.') ? 2 : 3));
  out.sort((a, b) => rank(a).compareTo(rank(b)));
  return out;
}

/// رمز قصير للاستقبال: آخر رقم من العنوان (مثل 57)، والمرسل يكمل الباقي من شبكته.
/// إذا المنفذ مو الافتراضي ينضاف (57:9000).
String shortCode(String ip, int port) {
  final last = ip.split('.').last;
  return port == defaultPort ? last : '$last:$port';
}

const defaultPort = 8787;

/// يحول الي كتبه المستخدم (رمز قصير مثل 57، أو عنوان كامل) لعناوين نجربها.
Future<List<String>> resolveTargets(String input, {List<String>? mine}) async {
  final t = input.trim().replaceAll('٫', '.').replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty) return const [];
  final western = String.fromCharCodes(t.runes.map((c) => c >= 0x0660 && c <= 0x0669 ? c - 0x0660 + 0x30 : c));
  final host = western.split(':').first;
  final port = western.contains(':') ? western.split(':').last : '$defaultPort';
  if (host.split('.').length == 4) return ['$host:$port'];
  final own = mine ?? await localAddresses();
  final parts = host.split('.');
  return {
    for (final ip in own)
      () {
        final o = ip.split('.');
        return '${[...o.take(4 - parts.length), ...parts].join('.')}:$port';
      }(),
  }.toList();
}

/// جهاز لگيناه بالبحث.
class LanPeer {
  LanPeer(this.hostPort, this.name);
  final String hostPort;
  final String name;
}

/// يدور على أجهزة نيكسا الي فاتحة "استقبال" بنفس الشبكة (كل عنوان بالشبكة يتجرب بسرعة).
Future<List<LanPeer>> discoverPeers({int port = defaultPort}) async {
  // أول مرة بسرعة؛ إذا ما لگينا شي نعيد بوقت أطول (ويندوز على نقطة اتصال الهاتف يتأخر أول اتصال)
  for (final ms in [1200, 3500]) {
    final found = await _scan(port, Duration(milliseconds: ms));
    if (found.isNotEmpty) return found;
  }
  return const [];
}

Future<List<LanPeer>> _scan(int port, Duration timeout) async {
  final own = await localAddresses();
  final targets = <String>[];
  for (final ip in own) {
    final pre = ip.substring(0, ip.lastIndexOf('.'));
    for (var k = 1; k < 255; k++) {
      final t = '$pre.$k';
      if (!own.contains(t)) targets.add(t);
    }
  }
  final found = <LanPeer>[];
  final client = http.Client();
  try {
    for (var i = 0; i < targets.length; i += 48) {
      await Future.wait([
        for (final t in targets.skip(i).take(48))
          () async {
            try {
              final r = await client.get(Uri.parse('http://$t:$port/ping')).timeout(timeout);
              if (r.statusCode == 200 && r.body.contains('mansati')) {
                var name = t;
                try {
                  name = '${(jsonDecode(utf8.decode(r.bodyBytes)) as Map)['name'] ?? t}';
                } catch (_) {}
                found.add(LanPeer('$t:$port', name));
              }
            } catch (_) {}
          }(),
      ]);
    }
  } finally {
    client.close();
  }
  return found;
}

/// اسم ملف آمن: آخر جزء بس (بدون مجلدات أو ..) وبدون حروف ممنوعة بويندوز.
String safeFileName(String? n) {
  final p = safeRelativePath(n);
  return p == null ? 'ملف' : p.split('/').last;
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
  await for (final e in root.entries(recursive: true)) {
    if (e is! File) continue;
    final rel = e.path.replaceAll('\\', '/').substring(base.length).replaceAll(RegExp(r'^/+'), '');
    out.add(('$top/$rel', e));
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return out;
}

/// إرسال ملف لجهاز ثاني. [folderPath] = مساره داخل مجلد (مثل "الأوراق/2026/كشف.xlsx").
Future<void> sendFile(String hostPort, String pin, String name, Uint8List bytes, {String? folderPath}) =>
    _send(hostPort, pin, name, bytes.length, () => Stream.value(bytes), folderPath);

/// مثل [sendFile] لكن يُقرأ من القرص أثناء الإرسال، فلا يُحمَّل الملف الكبير بالذاكرة.
Future<void> sendFilePath(String hostPort, String pin, String name, File file, {String? folderPath}) async =>
    _send(hostPort, pin, name, await file.length(), file.openRead, folderPath);

Future<void> _send(String hostPort, String pin, String name, int length, Stream<List<int>> Function() open, String? folderPath) async {
  final hp = hostPort.contains(':') ? hostPort : '$hostPort:$defaultPort';
  final p = _western(pin.trim());
  final uri = Uri.parse('http://$hp/upload').replace(queryParameters: {
    // الرمز بالرأس (الإصدار الجديد) وبالرابط (حتى الإصدار القديم يستقبل)
    'pin': p,
    'name': name,
    if (folderPath != null) 'path': folderPath,
  });
  // الملفات الكبيرة تاخذ وقت: 5 دقايق أقل شي، ودقيقة لكل 10 ميگا
  final wait = Duration(minutes: max(5, (length / (10 << 20)).ceil()));
  final client = http.Client();
  final int status;
  try {
    final req = http.StreamedRequest('POST', uri)
      ..headers['x-nexa-pin'] = p
      ..contentLength = length;
    // الرد يصل بعد اكتمال الإرسال، أو قبله إذا رُفض الرمز
    final reply = client.send(req);
    unawaited(req.sink.addStream(open()).then((_) => req.sink.close(), onError: (Object e) {
      req.sink.addError(e);
      return req.sink.close();
    }));
    final res = await reply.timeout(wait);
    status = res.statusCode;
    await res.stream.drain<void>();
  } finally {
    client.close();
  }
  if (status == 413) throw 'الملف كبير جداً للإرسال دفعة واحدة (أكثر من 1.5 غيغابايت)';
  if (status == 403) throw 'الرمز خاطئ';
  if (status == 429) throw 'أوقف الجهاز الآخر الاستقبال بعد محاولات برمز خاطئ، أعد فتح "استقبال" فيه';
  if (status == 503) throw 'الجهاز الآخر يستقبل ملفات كثيرة الآن، أعد المحاولة بعد قليل';
  if (status == 500) throw 'لم يستطع الجهاز الآخر حفظ الملف. تأكد من المساحة الفارغة فيه ثم أعد المحاولة';
  if (status != 200) throw 'فشل الإرسال ($status)';
}

/// يتأكد إن الجهاز الثاني شغال.
Future<bool> ping(String hostPort) async {
  final hp = hostPort.contains(':') ? hostPort : '$hostPort:$defaultPort';
  try {
    final r = await http.get(Uri.parse('http://$hp/ping')).timeout(const Duration(seconds: 5));
    return r.statusCode == 200 && r.body.contains('mansati');
  } catch (_) {
    return false;
  }
}

/// أرقام عربية/فارسية ← إنجليزية (الرمز ينكتب بأي لوحة).
String _western(String t) => String.fromCharCodes(t.runes.map((c) => c >= 0x0660 && c <= 0x0669
    ? c - 0x0660 + 0x30
    : c >= 0x06F0 && c <= 0x06F9
        ? c - 0x06F0 + 0x30
        : c));
