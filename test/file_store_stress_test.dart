import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/file_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('فهرس الملفات: التالف لا يضيّع أي ملف، و200 إضافة معاً تُحفظ كلها', () async {
    final tmp = Directory.systemTemp.createTempSync('nexa_stress');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp.path);
    final dir = Directory('${tmp.path}/files')..createSync();
    File('${dir.path}/1_a.txt').writeAsStringSync('أول');
    File('${dir.path}/2_b.pdf').writeAsStringSync('%PDF-1.4 تجربة');
    File('${dir.path}/index.json').writeAsStringSync('[{"id":"1_a","na');
    final store = await FileStore.instance();
    expect(store.files.length, 2, reason: 'الملفات نفسها باقية رغم تلف الفهرس');
    expect(File('${dir.path}/index.json.bad').existsSync(), isTrue);

    await Future.wait([for (var i = 0; i < 200; i++) store.add('ملف $i.txt', Uint8List.fromList(utf8.encode('محتوى $i')))]);
    expect(store.files.length, 202);
    final idx = jsonDecode(File('${dir.path}/index.json').readAsStringSync()) as List;
    expect(idx.length, 202, reason: 'كل الإضافات محفوظة على القرص');
    expect({for (final f in store.files) f.path}.length, 202);

    await Future.wait([for (final f in store.files.take(100)) store.remove(f)]);
    expect((jsonDecode(File('${dir.path}/index.json').readAsStringSync()) as List).length, 102);
    tmp.deleteSync(recursive: true);
  });
}
