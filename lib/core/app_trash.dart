import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:path_provider/path_provider.dart';

/// شيء محذوف من نيكسا: ملف من «ملفاتي»، أو شخص، أو عمليات من السجل.
class TrashItem {
  TrashItem({required this.id, required this.type, required this.title, this.note = '', this.size = 0, required this.at, required this.data, this.file});
  final String id, type, title, note;
  final int size;
  final DateTime at;

  /// بياناته كاملة كما كانت، ليرجع نفسه.
  final Map<String, dynamic> data;

  /// اسم ملفه داخل السلة (للملفات فقط).
  final String? file;

  Map<String, dynamic> toJson() => {'id': id, 'type': type, 'title': title, 'note': note, 'size': size, 'at': at.toIso8601String(), 'data': data, if (file != null) 'file': file};
  static TrashItem fromJson(Map<String, dynamic> j) => TrashItem(
        id: '${j['id']}',
        type: '${j['type']}',
        title: '${j['title']}',
        note: '${j['note'] ?? ''}',
        size: (j['size'] as num? ?? 0).toInt(),
        at: DateTime.parse('${j['at']}'),
        data: (j['data'] as Map? ?? const {}).cast<String, dynamic>(),
        file: j['file'] as String?,
      );

  int daysLeft([DateTime? now]) => (AppTrash.keepDays - (now ?? DateTime.now()).difference(at).inDays).clamp(0, AppTrash.keepDays);
}

/// سلة مهملات نيكسا (طلب عباس 1 يناير 2027): كل ما يُحذف من البرنامج يبقى فيها 30 يوماً ويُسترجع، ولو أُغلق البرنامج.
/// سلة الأرشفة منفصلة عنها تماماً وتبقى داخل مشروعها.
class AppTrash {
  AppTrash(this.dir);
  final Directory dir;
  static const keepDays = 30;

  /// يزيد مع كل تغيير، فتتحدث الشاشات.
  static final changes = ValueNotifier<int>(0);
  static Future<AppTrash> instance() async => AppTrash(Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}app_trash'));

  File get _index => File('${dir.path}${Platform.pathSeparator}index.json');
  File fileOf(TrashItem i) => File('${dir.path}${Platform.pathSeparator}${i.file}');

  /// عملية واحدة في كل مرة على السلة نفسها: حذفان معاً لا يمسح أحدهما ما كتبه الآخر.
  static final _locks = <String, Future<void>>{};
  static var _running = 0;

  /// عملية على السلة شغالة الآن.
  static bool get busy => _running > 0;

  /// للاختبارات: كل اختبار يبدأ بلا عملية بقيت معلّقة من الذي قبله.
  static void resetForTest() {
    _locks.clear();
    _running = 0;
  }
  Future<T> _alone<T>(Future<T> Function() f) {
    final before = _locks[dir.path] ?? Future<void>.value();
    final now = before.then((_) => f());
    _running++;
    _locks[dir.path] = now.then<void>((_) {}, onError: (_) {}).whenComplete(() => _running--);
    return now;
  }

  Future<List<TrashItem>> _read() async {
    for (final f in [_index, File('${_index.path}.bak')]) {
      try {
        return [for (final e in jsonDecode(await f.readAsString()) as List) TrashItem.fromJson((e as Map).cast<String, dynamic>())];
      } catch (_) {
        // مفقود أو تالف: نسخته السابقة
      }
    }
    return [];
  }

  Future<void> _write(List<TrashItem> l) async {
    await dir.create(recursive: true);
    final t = File('${_index.path}.tmp');
    await t.writeAsString(jsonEncode([for (final i in l) i.toJson()]), flush: true);
    try {
      if (await _index.exists()) await _index.copy('${_index.path}.bak');
    } catch (_) {}
    await t.rename(_index.path);
    changes.value++;
  }

  /// الأحدث حذفاً أولاً. الملف الذي لم يصل إلى السلة (انقطع الحذف) ما زال في مكانه، فلا يُحسب محذوفاً.
  Future<List<TrashItem>> items() async {
    final out = [
      for (final i in await _read())
        if (i.file == null || await fileOf(i).exists()) i
    ];
    return out..sort((a, b) => b.at.compareTo(a.at));
  }

  /// يسجّل [l] ثم ينقل ملفاتها ([from]: رقم العنصر ← مكان ملفه). التسجيل أولاً: انقطاع بعده لا يُضيّع ملفاً.
  Future<void> put(List<TrashItem> l, {Map<String, File> from = const {}}) => _alone(() async {
        if (l.isEmpty) return;
        final ids = {for (final i in l) i.id};
        await _write([for (final x in await _read()) if (!ids.contains(x.id)) x, ...l]);
        for (final i in l) {
          final f = from[i.id];
          if (f == null || !await f.exists()) continue;
          final to = fileOf(i);
          try {
            await f.rename(to.path);
          } on FileSystemException {
            await f.copy(to.path);
            if (await to.length() != await f.length()) {
              await to.delete();
              throw const FileSystemException('لم يكتمل النقل إلى السلة');
            }
            await f.delete();
          }
        }
        changes.value++;
      });

  /// يخرجها من السلة بعد أن رجعت ([back] يعيد كل واحد إلى مكانه). يرجع ما رجع وما تعذّر.
  Future<(List<TrashItem>, int)> takeBack(Iterable<TrashItem> l, Future<void> Function(TrashItem) back) => _alone(() async {
        final ok = <TrashItem>[];
        var bad = 0;
        for (final i in l) {
          try {
            await back(i);
            ok.add(i);
          } catch (_) {
            bad++;
          }
        }
        final ids = {for (final i in ok) i.id};
        if (ids.isNotEmpty) await _write([for (final x in await _read()) if (!ids.contains(x.id)) x]);
        return (ok, bad);
      });

  /// حذف نهائي. يرجع العدد.
  Future<int> purge(Iterable<TrashItem> l) => _alone(() async {
        final ids = {for (final i in l) i.id};
        for (final i in l) {
          if (i.file == null) continue;
          try {
            await fileOf(i).delete();
          } on FileSystemException {
            // محذوف من قبل
          }
        }
        await _write([for (final x in await _read()) if (!ids.contains(x.id)) x]);
        return ids.length;
      });

  /// ما مضى عليه 30 يوماً يُحذف نهائياً وحده.
  Future<int> sweep([DateTime? now]) async {
    final cut = (now ?? DateTime.now()).subtract(const Duration(days: keepDays));
    final old = [for (final i in await _read()) if (i.at.isBefore(cut)) i];
    return old.isEmpty ? 0 : purge(old);
  }
}
