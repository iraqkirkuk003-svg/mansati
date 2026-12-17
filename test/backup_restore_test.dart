import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/file_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('nexa_store');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });

  test('استرجاع نسخة: الملف السليم ينضاف، واسم بي .. أو مجلد ما يكتب برة مجلد نيكسا', () async {
    final store = await FileStore.instance();
    final a = Archive()
      ..add(ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode({'app': 'nexa', 'format': 1}))))
      ..add(ArchiveFile.bytes('files/index.json', utf8.encode(jsonEncode([
            {'id': 'good1', 'name': 'جيد.txt', 'kind': 'text', 'size': 2, 'added': '2026-12-17T10:00:00', 'file': 'good1.txt'},
            {'id': 'evil1', 'name': 'x.txt', 'kind': 'text', 'size': 2, 'added': '2026-12-17T10:00:00', 'file': '../evil.txt'},
          ]))))
      ..add(ArchiveFile.bytes('files/good1.txt', utf8.encode('ok')))
      ..add(ArchiveFile.bytes('files/../evil.txt', utf8.encode('no')));
    final (added, _) = await store.importZip(ZipEncoder().encodeBytes(a));
    expect(added, 1);
    expect(store.files.any((f) => f.name == 'جيد.txt'), isTrue);
    expect(File('${tmp.path}${Platform.pathSeparator}evil.txt').existsSync(), isFalse);
    // اسم بامتداد غريب ما يصير مجلد
    final f = await store.add('تقرير.x/y', Uint8List.fromList([1, 2]));
    expect(File(f.path).parent.path, store.baseDir);
  });
}
