import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// حماية مفاتيح الدخول المحفوظة على ويندوز: تُشفَّر بحساب ويندوز نفسه (DPAPI)، فلا يقرؤها
/// مستخدم آخر للحاسبة ولا من ينسخ ملف الإعدادات إلى جهاز ثانٍ.
/// في أندرويد كل تطبيق معزول عن غيره، والنسخ الاحتياطي التلقائي للنظام مغلق، فتبقى كما هي.
const _mark = 'dpapi1:';

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _CryptC = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptD = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

bool isProtected(String v) => v.startsWith(_mark);

String protectText(String v) {
  if (!Platform.isWindows || v.isEmpty || isProtected(v)) return v;
  try {
    final out = _run('CryptProtectData', utf8.encode(v));
    return out == null ? v : '$_mark${base64Encode(out)}';
  } catch (_) {
    return v; // لا نمنع الدخول إذا تعذّر التشفير
  }
}

/// القيمة الأصلية، أو null إذا كانت مشفّرة بجهاز أو مستخدم آخر (يُطلب تسجيل الدخول من جديد).
String? unprotectText(String? v) {
  if (v == null || !isProtected(v)) return v;
  if (!Platform.isWindows) return null;
  try {
    final out = _run('CryptUnprotectData', base64Decode(v.substring(_mark.length)));
    return out == null ? null : utf8.decode(out);
  } catch (_) {
    return null;
  }
}

Uint8List? _run(String fn, List<int> input) {
  final crypt = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptC, _CryptD>(fn);
  final free = DynamicLibrary.open('kernel32.dll').lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  final a = calloc<_Blob>(), b = calloc<_Blob>();
  final data = calloc<Uint8>(input.length);
  try {
    data.asTypedList(input.length).setAll(0, input);
    a.ref
      ..size = input.length
      ..data = data;
    // 1 = بلا أي نافذة من ويندوز
    if (crypt(a, nullptr, nullptr, nullptr, nullptr, 1, b) == 0) return null;
    final out = Uint8List.fromList(b.ref.data.asTypedList(b.ref.size));
    free(b.ref.data.cast());
    return out;
  } finally {
    data.asTypedList(input.length).fillRange(0, input.length, 0);
    calloc.free(data);
    calloc.free(a);
    calloc.free(b);
  }
}
