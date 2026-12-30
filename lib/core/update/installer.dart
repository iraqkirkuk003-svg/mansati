import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../net/http_client.dart';
import '../safe_path.dart';
import '../safe_zip.dart';

/// ينزّل ملف التحديث مع التقدّم وإمكانية الإلغاء.
/// إذا انقطع الاتصال (مثلاً طلعت من البرنامج والهاتف وگّف الشبكة عنه، أو النت ضعيف)
/// يعيد المحاولة بروحه ويكمل من حيث وقف (بدون ما يبدي من الصفر).
Future<File> downloadUpdate(
  String url,
  File target, {
  void Function(int got, int total)? onProgress,
  bool Function()? cancelled,
  http.Client? client,
  int maxAttempts = 8,
  Duration retryDelay = const Duration(seconds: 2),
  Duration stallTimeout = const Duration(seconds: 30),
}) async {
  final c = client ?? NexaHttpClient();
  await target.parent.create(recursive: true);
  // جزء نازل من قبل (انقطع أو وگّفه المستخدم): نكمل منه بدل ما نبدي من الصفر
  var got = await target.exists() ? await target.length() : 0, total = 0;
  Object? lastError;
  try {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (cancelled?.call() == true) throw const _Cancelled();
      if (attempt > 0) await Future<void>.delayed(retryDelay);
      try {
        final req = http.Request('GET', Uri.parse(url));
        if (got > 0) req.headers['Range'] = 'bytes=$got-';
        final res = await c.send(req).timeout(stallTimeout);
        if (res.statusCode == 200) {
          // السيرفر ما يدعم الإكمال: نبدي من جديد
          got = 0;
          total = res.contentLength ?? 0;
          if (await target.exists()) await target.delete();
        } else if (res.statusCode == 206) {
          final range = res.headers['content-range'] ?? '';
          final m = RegExp(r'/(\d+)$').firstMatch(range);
          if (m != null) total = int.parse(m.group(1)!);
        } else if (res.statusCode == 416 && total > 0 && got >= total) {
          break; // نازل كامل
        } else if (res.statusCode == 416 && got > 0) {
          // ملف من محاولة سابقة (كامل أو ما يطابق الإصدار الحالي) والسيرفر رفض الإكمال (416):
          // نمسحه وننزّل من البداية بدل ما نوقف بخطأ
          await res.stream.drain<void>();
          if (await target.exists()) await target.delete();
          got = 0;
          total = 0;
          lastError = const HttpException('إعادة التنزيل من البداية');
          continue;
        } else {
          throw HttpException('تعذّر تنزيل التحديث (رمز ${res.statusCode}). جرّب التنزيل من المتصفح.');
        }
        final sink = target.openWrite(mode: FileMode.append);
        try {
          await for (final chunk in res.stream.timeout(stallTimeout)) {
            if (cancelled?.call() == true) throw const _Cancelled();
            sink.add(chunk);
            got += chunk.length;
            onProgress?.call(got, total);
          }
        } finally {
          await sink.close();
        }
        if (total == 0 || got >= total) {
          lastError = null;
          break;
        }
        lastError = const HttpException('انقطع التنزيل قبل اكتماله');
      } on _Cancelled {
        rethrow;
      } on HttpException catch (e) {
        if (e.message.contains('رمز')) rethrow; // خطأ من السيرفر (مو انقطاع): ما نعيد
        lastError = e;
      } catch (e) {
        lastError = e; // انقطاع/مهلة: نعيد ونكمل
      }
    }
    if (lastError != null || (total > 0 && got < total)) {
      throw HttpException('انقطع التنزيل أكثر من مرة. تأكد من الإنترنت وابقَ داخل البرنامج أثناء التنزيل، ثم أعد المحاولة.');
    }
    return target;
  } finally {
    // عند الإيقاف أو الانقطاع يبقى الجزء النازل محفوظ حتى "استئناف" يكمل منه
    if (client == null) c.close();
  }
}

/// يمسح الجزء النازل (إذا المستخدم يريد يبدي من جديد).
Future<void> discardPartial(File target) async {
  if (await target.exists()) await target.delete();
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// يتأكد أن الملف النازل هو نفسه المنشور تماماً (بصمة SHA-256 من صفحة الإصدار).
/// إذا اختلف يُحذف حتى يُنزَّل من جديد، ولا يُثبَّت أبداً. بلا بصمة منشورة: لا تحقق.
Future<void> verifyUpdate(File f, String? sha) async {
  if (sha == null || sha.isEmpty) return;
  final got = (await sha256.bind(f.openRead()).first).toString();
  if (got == sha.toLowerCase()) return;
  await discardPartial(f);
  throw const FormatException('ملف التحديث غير مطابق للمنشور، فلم يُثبَّت. حاول التنزيل مرة أخرى');
}

/// هل الاستثناء إلغاء من المستخدم أثناء التنزيل.
bool isDownloadCancelled(Object e) => e is _Cancelled;

/// يفك ملف التحديث (zip) لمجلد. إذا الملفات داخل مجلد واحد، يرجع ذاك المجلد.
Future<Directory> extractUpdateZip(File zip, Directory out) async {
  if (await out.exists()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final a = openZip(await zip.readAsBytes());
  for (final f in a.files) {
    final name = f.name.replaceAll('\\', '/');
    if (!isInsidePath(name)) continue; // حماية من مسارات خارج المجلد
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
/// سكربت تحديث الويندوز (PowerShell): ينتظر نيكسا يتسكر، ينسخ الملفات الجديدة فوگ القديمة، ويرجع يفتحه.
/// - ينتظر البرنامج بالرقم والاسم سوة (ويندوز يعطي رقم البرنامج المسكّر لبرنامج ثاني بسرعة).
/// - إذا علگ بالإغلاق أكثر من [waitSeconds] يسكّره بالقوة، فالتحديث ما يبقى ينتظر للأبد.
/// - بدون tasklist وأنابيب cmd: هذني كانت تعلگ لما السكربت يشتغل منفصل (بلا نافذة) — ومجرّب على ويندوز حقيقي.
String windowsUpdaterScript({
  required int pid,
  required String from,
  required String to,
  String exe = 'NEXA.exe',
  String image = 'NEXA.exe',
  int waitSeconds = 20,
}) {
  String q(String v) => "'${v.replaceAll("'", "''")}'";
  final name = image.toLowerCase().endsWith('.exe') ? image.substring(0, image.length - 4) : image;
  return [
    r"$ErrorActionPreference = 'SilentlyContinue'",
    '\$p = Get-Process -Id $pid',
    'if (\$p -and \$p.ProcessName -ieq ${q(name)}) {',
    '  if (-not \$p.WaitForExit(${waitSeconds * 1000})) { Stop-Process -Id $pid -Force; Start-Sleep -Milliseconds 800 }',
    '}',
    // /IS /IT: ينسخ كل ملف حتى لو بنفس الحجم والوقت (بدونها robocopy يتجاوزه ويبقى القديم)
    'robocopy ${q(from)} ${q(to)} /E /IS /IT /R:5 /W:1 /NFL /NDL /NJH /NJS | Out-Null',
    'Start-Process -FilePath ${q('$to\\$exe')} -WorkingDirectory ${q(to)}',
    r'Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force',
  ].join('\r\n');
}

/// يكتب السكربت (UTF-8 مع BOM حتى PowerShell يقرا المسارات العربية صح) ويشغّله كبرنامج مستقل بنافذة مخفية.
/// التشغيل "المنفصل" العادي (بلا نافذة طرفية) كان يخلي السكربت يعلگ أو ما يشتغل — مجرّب على ويندوز حقيقي —
/// فنخلي PowerShell نفسه يشغّله بـ Start-Process (برنامج مستقل بنافذته الخاصة، يكمل بعد ما نيكسا يتسكر).
Future<void> startWindowsUpdater(File script, String content) async {
  await script.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(content)]);
  final path = script.path.replaceAll("'", "''");
  final r = await Process.run('powershell', [
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    "Start-Process -FilePath powershell -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"$path\"'",
  ]);
  if (r.exitCode != 0) throw ProcessException('powershell', const [], 'تعذّر تشغيل سكربت التحديث: ${r.stderr}', r.exitCode);
}
