import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';

/// أرشيف من جهاز بنسخة قديمة (الصور مفتوحة بمجلد الاضبارة، قبل الـ zip وبدون بصمة البيانات):
/// حزمته تندمج بالنسخة الجديدة، والصور توصل لـ zip نوعها وصنفها بالضبط. بيانات وهمية.
void main() {
  test('حزمة من النسخة القديمة (صور مفتوحة، بدون بصمة) ← دمج بالجديدة: كل صورة بمكانها الصحيح', () async {
    // نبني حزمة مثل ما كانت تطلعها النسخة القديمة
    final old = {
      'version': 1,
      'years': [
        {'id': 'y1', 'year': 2026}
      ],
      'sections': [
        {'id': 's1', 'yearId': 'y1', 'name': 'الإدارة'}
      ],
      'folders': [
        {'id': 'f1', 'sectionId': 's1', 'name': 'التعاميم', 'number': '45/2', 'template': {'file': '', 'sheet': 0, 'headerRow': 0, 'cols': {}}}
      ],
      'docs': [
        {
          'id': 'd1', 'folderId': 'f1', 'kind': 'out', 'number': '812', 'date': '2026/12/01', 'subject': 'موضوع أ', 'unit': 'و', 'grade': 'ج',
          'pages': ['2026\\الإدارة\\التعاميم - 45-2\\٨١٢\\٨١٢.jpg', '2026\\الإدارة\\التعاميم - 45-2\\٨١٢\\١.jpg'],
          'status': 'approved', 'createdAt': '2026-12-01T10:00:00.000', 'approvedAt': '2026-12-01T10:01:00.000',
        },
        {
          'id': 'd2', 'folderId': 'f1', 'kind': 'in', 'number': '5', 'date': '2026/12/02', 'subject': 'موضوع ب', 'unit': 'جهة', 'grade': '',
          'pages': ['2026/الإدارة/التعاميم - 45-2/٥.jpg'],
          'status': 'approved', 'createdAt': '2026-12-02T10:00:00.000', 'approvedAt': '2026-12-02T10:01:00.000',
        },
        {
          'id': 'd3', 'folderId': 'f1', 'kind': 'in', 'number': '', 'date': '', 'subject': '', 'unit': '',
          'pages': ['2026/الإدارة/التعاميم - 45-2/بدون رقم d3/بدون رقم d3.jpg'],
          'status': 'pending', 'createdAt': '2026-12-03T10:00:00.000',
        },
      ],
      'units': [],
      'log': [],
      'ownUnit': 'و',
      'fileRefParts': 2,
      'extra': {'layoutV': 4},
    };
    final pkg = Archive()
      ..add(ArchiveFile.bytes('.nexa_archive/archive.json', utf8.encode(jsonEncode(old))))
      ..add(ArchiveFile.bytes('2026/الإدارة/التعاميم - 45-2/٨١٢/٨١٢.jpg', [1, 1]))
      ..add(ArchiveFile.bytes('2026/الإدارة/التعاميم - 45-2/٨١٢/١.jpg', [2, 2]))
      ..add(ArchiveFile.bytes('2026/الإدارة/التعاميم - 45-2/٥.jpg', [3, 3]))
      ..add(ArchiveFile.bytes('2026/الإدارة/التعاميم - 45-2/بدون رقم d3/بدون رقم d3.jpg', [4, 4]));
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('oldver'));
    final r = await mergeArchiveZip(s, Uint8List.fromList(ZipEncoder().encodeBytes(pkg)));
    await s.save();
    expect(r.docs, 3);
    final sep = Platform.pathSeparator;
    final fd = s.folderPath(s.folders.single);
    final d1 = s.docs.firstWhere((d) => d.id == 'd1'), d2 = s.docs.firstWhere((d) => d.id == 'd2'), d3 = s.docs.firstWhere((d) => d.id == 'd3');
    expect(d1.pages, ['$fd${sep}كتب مصورة صادرة صنف ج$sep٨١٢$sep٨١٢.jpg', '$fd${sep}كتب مصورة صادرة صنف ج$sep٨١٢$sep١.jpg']);
    expect(d2.pages, ['$fd${sep}كتب مصورة واردة صنف ج$sep٥.jpg']);
    expect(d3.pages.single, startsWith('${s.pendingDir}$sep'), reason: 'الجديدة لمجلد نيكسا المخفي');
    expect([for (final d in [d1, d2, d3]) for (final p in d.pages) await s.pageBytes(p)], [[1, 1], [2, 2], [3, 3], [4, 4]]);
    // الحزمة الجديدة منه (بالبصمة) ترجع تندمج بأرشيف فارغ بنفس النتيجة
    final s2 = await ArchiveStore.open(Directory.systemTemp.createTempSync('oldver2'));
    await mergeArchiveZip(s2, await exportArchiveZip(s));
    await s2.save();
    expect([for (final id in ['d1', 'd2', 'd3']) for (final p in s2.docs.firstWhere((d) => d.id == id).pages) await s2.pageBytes(p)],
        [[1, 1], [2, 2], [3, 3], [4, 4]]);
    // وبيانات بدون بصمة (النسخة القديمة) تنفتح عادي
    final s3 = await ArchiveStore.open(s.root);
    expect(s3.docs.length, 3);
  });
}
