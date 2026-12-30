import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// بصمة الرمز السري: ملح عشوائي لكل جهاز وتكرار كثير، حتى لا يُعرف الرمز من ملف الإعدادات بسهولة.
class PinHash {
  PinHash._();
  static const rounds = 20000;

  static Future<String> create(String pin) async {
    final r = Random.secure();
    final salt = base64Encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
    return 'v2:$rounds:$salt:${await _derive(pin, salt, rounds)}';
  }

  static bool isOld(String stored) => !stored.startsWith('v2:');

  static Future<bool> verify(String pin, String stored) async {
    // الإصدارات السابقة: بصمة واحدة بلا ملح
    if (isOld(stored)) return _same(sha256.convert(utf8.encode('mansati::$pin')).toString(), stored);
    final p = stored.split(':');
    if (p.length != 4) return false;
    return _same(await _derive(pin, p[2], int.tryParse(p[1]) ?? rounds), p[3]);
  }

  static Future<String> _derive(String pin, String salt, int n) => Isolate.run(() {
        final h = Hmac(sha256, utf8.encode(pin));
        var u = Uint8List.fromList(h.convert([...base64Decode(salt), 0, 0, 0, 1]).bytes);
        final out = Uint8List.fromList(u);
        for (var i = 1; i < n; i++) {
          u = Uint8List.fromList(h.convert(u).bytes);
          for (var k = 0; k < out.length; k++) {
            out[k] ^= u[k];
          }
        }
        return base64Encode(out);
      });

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return d == 0;
  }
}

/// كم ينتظر بعد [fails] محاولات خاطئة متتالية: 5 محاولات حرة، ثم 30 ثانية تتضاعف حتى ساعة.
Duration pinDelay(int fails) {
  if (fails < 5) return Duration.zero;
  return Duration(seconds: min(3600, 30 * (1 << min(fails - 5, 10))));
}
