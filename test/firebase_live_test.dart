import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexa/core/license/backend.dart';

/// فحص حقيقي على مشروع Firebase مال المطور (بالـ CI بس، من الأسرار): المفتاح والمشروع صح،
/// الدخول المجهول والبريد مفعّلين، والقواعد المنشورة تمنع الجهاز العادي. ما يكتب أي بيانات.
void main() {
  final key = Platform.environment['FIREBASE_API_KEY'] ?? '';
  final project = Platform.environment['FIREBASE_PROJECT_ID'] ?? '';
  test('Firebase الحقيقي: المفتاح، الدخول المجهول، البريد، والقواعد', () async {
    final be = FirebaseBackend(key, project);
    final s = await be.signUpAnon();
    expect(s.uid, isNotEmpty);
    // يقرا الإعداد (ممكن فارغ إذا المطور ما حدد كلمة بعد)
    await be.get('nexa/config', s.idToken);
    // يقرا وثيقته (ما موجودة)
    expect(await be.get('devices/${s.uid}', s.idToken), isNull);
    // القواعد: ما يشوف الأجهزة، وما يكتب جهاز غيره، وما يغيّر الكلمة
    await expectLater(be.list('devices', s.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be.create('devices', 'not-${s.uid}', {'status': 'active'}, s.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be.put('nexa/config', {'passHash': 'x'}, s.idToken), throwsA(isA<DeniedError>()));
    // البريد/كلمة المرور مفعّل (حساب غلط = «غلط» مو «مو مفعّل»)
    await expectLater(
        be.signIn('nobody-${DateTime.now().millisecondsSinceEpoch}@example.com', 'wrong-pass-123'),
        throwsA(isA<DeniedError>().having((e) => e.message, 'message', 'البريد الإلكتروني أو كلمة المرور خاطئة')));
    // تنظيف: حساب الفحص المجهول ينمسح
    final r = await http.post(Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:delete?key=$key'),
        headers: {'content-type': 'application/json'}, body: jsonEncode({'idToken': s.idToken}));
    expect(r.statusCode, 200, reason: r.body);
  }, skip: key.isEmpty || project.isEmpty ? 'بدون أسرار Firebase' : false);
}
