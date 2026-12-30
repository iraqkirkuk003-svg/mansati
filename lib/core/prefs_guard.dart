import 'dart:convert';
import 'dart:io';

/// ملف إعدادات ويندوز نص JSON يُكتب مباشرة: إذا انقطعت الكهرباء أثناء الكتابة يتلف، فلا يفتح البرنامج
/// أو تضيع الحسابات. قبل كل تشغيل: السليم تُحفظ منه نسخة، والتالف تُعاد مكانه آخر نسخة سليمة.
/// يرجع true إذا أُصلح الملف.
Future<bool> guardPrefsFile(File f) async {
  final bak = File('${f.path}.bak');
  Future<bool> good(File x) async {
    try {
      if (!await x.exists()) return false;
      final t = await x.readAsString();
      return t.trim().isNotEmpty && jsonDecode(t) is Map;
    } catch (_) {
      return false;
    }
  }

  try {
    if (await good(f)) {
      final tmp = File('${bak.path}.tmp');
      await f.copy(tmp.path);
      await tmp.rename(bak.path);
      return false;
    }
    if (await f.exists()) {
      if (await f.length() > 0) await f.copy('${f.path}.bad');
      await f.delete();
    } else if (!await bak.exists()) {
      return false; // أول تشغيل
    }
    if (!await good(bak)) return false;
    await bak.copy(f.path);
    return true;
  } catch (_) {
    return false;
  }
}
