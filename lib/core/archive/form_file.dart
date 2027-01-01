import 'dart:io';
import 'dart:typed_data';

import 'archive_store.dart';

/// مسار لنموذج وارد من مشروع آخر: [rel] نفسه إذا كان خالياً أو فيه المحتوى نفسه، وإلا اسم بجانبه.
/// نموذجان باسم واحد ومحتوى مختلف: الموجود هنا لا يُكتب فوقه، ولا يُربط الوارد بملف غيره.
Future<String> freeFormPath(ArchiveStore s, String rel, Uint8List bytes) async {
  final dot = rel.lastIndexOf('.'), base = dot < 0 ? rel : rel.substring(0, dot), ext = dot < 0 ? '' : rel.substring(dot);
  for (var i = 1;; i++) {
    final at = i == 1 ? rel : '$base ($i)$ext', f = File('${s.root.path}${Platform.pathSeparator}$at');
    if (!await f.exists() || ArchiveStore.sumOf(await f.readAsBytes()) == ArchiveStore.sumOf(bytes)) return at;
  }
}

/// يكتبه في المسار الخالي ويرجعه.
Future<String> keepForm(ArchiveStore s, String rel, Uint8List bytes) async {
  final at = await freeFormPath(s, rel, bytes), f = File('${s.root.path}${Platform.pathSeparator}$at');
  if (!await f.exists()) {
    await f.parent.create(recursive: true);
    await writeFileAtomic(f, bytes);
  }
  return at;
}
