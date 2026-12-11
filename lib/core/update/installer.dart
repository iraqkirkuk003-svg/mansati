import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

/// ينزّل ملف التحديث مع التقدّم (البايتات النازلة من الكلي) وإمكانية الإلغاء.
Future<File> downloadUpdate(
  String url,
  File target, {
  void Function(int got, int total)? onProgress,
  bool Function()? cancelled,
  http.Client? client,
}) async {
  final c = client ?? http.Client();
  try {
    final res = await c.send(http.Request('GET', Uri.parse(url)));
    if (res.statusCode != 200) {
      throw HttpException('تعذّر تنزيل التحديث (رمز ${res.statusCode}). جرّب التنزيل من المتصفح.');
    }
    final total = res.contentLength ?? 0;
    await target.parent.create(recursive: true);
    final sink = target.openWrite();
    var got = 0;
    try {
      await for (final chunk in res.stream) {
        if (cancelled?.call() == true) throw const _Cancelled();
        sink.add(chunk);
        got += chunk.length;
        onProgress?.call(got, total);
      }
    } finally {
      await sink.close();
    }
    if (total > 0 && got != total) throw const HttpException('انقطع التنزيل قبل اكتماله. أعد المحاولة.');
    return target;
  } on _Cancelled {
    if (await target.exists()) await target.delete();
    rethrow;
  } finally {
    if (client == null) c.close();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// هل الاستثناء إلغاء من المستخدم أثناء التنزيل.
bool isDownloadCancelled(Object e) => e is _Cancelled;

/// يفك ملف التحديث (zip) لمجلد. إذا الملفات داخل مجلد واحد، يرجع ذاك المجلد.
Future<Directory> extractUpdateZip(File zip, Directory out) async {
  if (await out.exists()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final a = ZipDecoder().decodeBytes(await zip.readAsBytes());
  for (final f in a.files) {
    final name = f.name.replaceAll('\\', '/');
    if (name.contains('..')) continue; // حماية من مسارات خارج المجلد
    final path = '${out.path}${Platform.pathSeparator}${name.replaceAll('/', Platform.pathSeparator)}';
    if (f.isFile) {
      await File(path).parent.create(recursive: true);
      await File(path).writeAsBytes(f.readBytes()!);
    } else {
      await Directory(path).create(recursive: true);
    }
  }
  // zip داخل zip (مثل artifacts) أو مجلد واحد بداخله
  final entries = out.listSync();
  if (entries.length == 1 && entries.first is Directory) return entries.first as Directory;
  if (entries.length == 1 && entries.first.path.toLowerCase().endsWith('.zip')) {
    return extractUpdateZip(File(entries.first.path), Directory('${out.path}_inner'));
  }
  return out;
}

/// سكربت ويندوز: ينتظر نيكسا تتسكر، ينسخ الملفات الجديدة فوق القديمة، ويرجع يفتحها.
/// الإعدادات والملفات المحفوظة ما تتأثر (هي بمجلد ثاني بالجهاز).
String windowsUpdaterScript({required int pid, required String from, required String to}) => [
      '@echo off',
      'chcp 65001 >nul',
      ':wait',
      'tasklist /FI "PID eq $pid" 2>nul | find "$pid" >nul && (timeout /t 1 /nobreak >nul & goto wait)',
      'robocopy "$from" "$to" /E /R:5 /W:1 /NFL /NDL /NJH /NJS >nul',
      'start "" "$to\\NEXA.exe"',
      '(goto) 2>nul & del "%~f0"',
    ].join('\r\n');
