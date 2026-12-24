import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// بصمة كلمة مرور صاحب نيكسا: تنحط وقت البناء من سر GitHub «NEXA_OWNER_PASS»
/// (الكلمة نفسها ما تنحط بالبرنامج ولا بالكود). فارغة = بناء تجريبي بدون قفل التفعيل.
const ownerHash = String.fromEnvironment('NEXA_OWNER_HASH');

const ownerSalt = 'nexa-owner-v1';
const ownerIterations = 120000;

/// PBKDF2-HMAC-SHA256 (32 بايت) مثل `hashlib.pbkdf2_hmac` بالبناء.
String pbkdf2Sha256Hex(String password, String salt, int iterations) {
  final mac = Hmac(sha256, utf8.encode(password));
  final s = utf8.encode(salt);
  final block = Uint8List(s.length + 4)
    ..setAll(0, s)
    ..setAll(s.length, [0, 0, 0, 1]);
  var u = mac.convert(block).bytes;
  final out = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = mac.convert(u).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= u[j];
    }
  }
  return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// تطابق كلمة المرور ويا البصمة (يتحمّل المسافات بالأطراف). [hash] فارغ = ما بيه قفل.
bool checkOwnerPassword(String password, [String hash = ownerHash]) =>
    hash.isNotEmpty && pbkdf2Sha256Hex(password.trim(), ownerSalt, ownerIterations) == hash;

/// للتشغيل بخيط ثاني (`compute`): [args] = [الكلمة، البصمة].
bool checkOwnerPasswordArgs(List<String> args) => checkOwnerPassword(args[0], args[1]);
