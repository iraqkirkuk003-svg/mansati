import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// صورة الملف الشخصي: محفوظة داخل نيكسا على هذا الجهاز، لكل حساب صورته.
class AvatarStore {
  AvatarStore._();

  /// يزيد مع كل تغيير، فتتحدث الصورة في كل مكان.
  static final changes = ValueNotifier<int>(0);
  static final _cache = <String, Uint8List?>{};

  static Future<File> _file(String uid) async {
    final d = Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}avatars');
    await d.create(recursive: true);
    return File('${d.path}${Platform.pathSeparator}${uid.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.jpg');
  }

  /// الصورة المحمّلة سابقاً (بلا انتظار)، أو null.
  static Uint8List? cached(String uid) => _cache[uid];
  static bool isLoaded(String uid) => _cache.containsKey(uid);

  static Future<Uint8List?> load(String uid) async {
    if (_cache.containsKey(uid)) return _cache[uid];
    try {
      final f = await _file(uid);
      return _cache[uid] = await f.exists() ? await f.readAsBytes() : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String uid, Uint8List jpg) async {
    final f = await _file(uid), tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(jpg, flush: true);
    await tmp.rename(f.path);
    _cache[uid] = jpg;
    changes.value++;
  }

  /// يحذف الصورة ويعيدها (للتراجع عن الحذف).
  static Future<Uint8List?> remove(String uid) async {
    final old = await load(uid);
    try {
      final f = await _file(uid);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    _cache[uid] = null;
    changes.value++;
    return old;
  }
}
