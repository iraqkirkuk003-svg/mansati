import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/cloud/drive_client.dart';

class FakeItem {
  FakeItem(this.id, this.name, this.parent, {this.folder = false, this.bytes, this.description = '', DateTime? at}) : modified = at ?? DateTime(2026, 12, 31, 12);
  final String id;
  String name, description;
  final String? parent;
  final bool folder;
  Uint8List? bytes;
  DateTime modified;
  bool trashed = false;
}

/// Google Drive في الذاكرة: مجلدات، ورفع بقطع، وقائمة، وتنزيل، وتسمية، وسلة محذوفات.
class FakeDrive {
  final items = <FakeItem>[];
  final log = <String>[];

  /// يُستدعى قبل كل طلب (لإلغاء أو قطع الاتصال في الاختبار).
  Future<void> Function(http.Request r)? before;
  final _open = <String, (FakeItem, BytesBuilder)>{};
  var _n = 0;

  List<FakeItem> get live => [for (final i in items) if (!i.folder && !i.trashed) i];

  late final client = DriveClient(({bool force = false}) async => 'T', client: MockClient(_handle), retryWait: Duration.zero, chunkSize: 256 << 10);

  Map<String, Object?> _json(FakeItem i) => {'id': i.id, 'name': i.name, 'size': '${i.bytes?.length ?? 0}', 'modifiedTime': i.modified.toUtc().toIso8601String(), 'description': i.description};

  Future<http.Response> _handle(http.Request r) async {
    await before?.call(r);
    log.add('${r.method} ${r.url.path}');
    http.Response json(Object o, [int code = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), code, headers: {'content-type': 'application/json; charset=utf-8'});
    final p = r.url.path, q = r.url.queryParameters;
    if (p == '/upload/drive/v3/files' && r.method == 'POST') {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map, id = 'F${++_n}';
      _open[id] = (FakeItem(id, '${j['name']}', (j['parents'] as List).first as String, description: '${j['description'] ?? ''}', at: DateTime(2026, 12, 31, 12, _n)), BytesBuilder());
      return http.Response('', 200, headers: {'location': 'https://www.googleapis.com/upload/drive/v3/files?upload_id=$id'});
    }
    if (r.method == 'PUT') {
      final (item, b) = _open[q['upload_id']]!;
      b.add(r.bodyBytes);
      final total = int.parse(r.headers['Content-Range']!.split('/').last);
      if (b.length < total) return http.Response('', 308, headers: {'range': 'bytes=0-${b.length - 1}'});
      item.bytes = b.takeBytes();
      items.add(item);
      return json(_json(item));
    }
    if (p == '/drive/v3/files' && r.method == 'GET') {
      final s = q['q']!, name = RegExp("name = '([^']+)'").firstMatch(s)?[1], parent = RegExp("'([^']+)' in parents").firstMatch(s)?[1];
      final l = [for (final i in items) if (!i.trashed && (name != null ? i.folder && i.name == name : i.parent == parent)) i]..sort((a, b) => b.modified.compareTo(a.modified));
      return json({'files': [for (final i in l) _json(i)]});
    }
    if (p == '/drive/v3/files' && r.method == 'POST') {
      final f = FakeItem('D${++_n}', '${(jsonDecode(utf8.decode(r.bodyBytes)) as Map)['name']}', null, folder: true);
      items.add(f);
      return json({'id': f.id});
    }
    final i = items.where((x) => x.id == p.split('/').last && (r.method != 'GET' || !x.trashed)).firstOrNull;
    if (i == null) return json({'error': {'message': 'not found'}}, 404);
    if (r.method == 'GET') return http.Response.bytes(i.bytes!, 200);
    if (r.method == 'PATCH') {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      if (j['name'] != null) i.name = '${j['name']}';
      if (j['trashed'] == true) i.trashed = true;
      return json(_json(i));
    }
    if (r.method == 'DELETE') {
      items.remove(i);
      return http.Response('', 204);
    }
    return http.Response('?', 500);
  }
}
