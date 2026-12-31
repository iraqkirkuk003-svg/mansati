import '../safe_path.dart';
import 'archive_store.dart';

/// محتوى أرشيف (المفتوح هنا أو داخل حزمة) للعرض والاختيار: سنة ← قسم ← إضبارة، وعدد وثائق وصور كل إضبارة.
class ArchiveFolderInfo {
  ArchiveFolderInfo(this.id, this.name, this.number);
  final String id, name, number;
  int outgoing = 0, incoming = 0, images = 0, bytes = 0;

  /// معرّفات وثائقها (بلا المحذوفة).
  final docs = <String>[];
}

class ArchiveSectionInfo {
  ArchiveSectionInfo(this.id, this.name);
  final String id, name;
  final folders = <ArchiveFolderInfo>[];
}

class ArchiveYearInfo {
  ArchiveYearInfo(this.id, this.year);
  final String id;
  final int year;
  final sections = <ArchiveSectionInfo>[];
}

class ArchiveContents {
  final years = <ArchiveYearInfo>[];

  /// الجهات في المرجع.
  int units = 0;
  Iterable<ArchiveFolderInfo> get folders => years.expand((y) => y.sections).expand((s) => s.folders);
}

List<Map<String, dynamic>> _list(Map<String, dynamic> j, String k) => [for (final x in j[k] as List? ?? const []) if (x is Map) Map<String, dynamic>.from(x)];

/// [j] مثل archive.json. حجم الصور من بصماتها ([ArchiveStore.sums]) بلا قراءة أي صورة.
ArchiveContents archiveContents(Map<String, dynamic> j) {
  final out = ArchiveContents()..units = (j['units'] as List? ?? const []).length;
  final sums = {for (final e in ((j['sums'] as Map?) ?? const {}).entries) _norm('${e.key}'): '${e.value}'};
  final years = {for (final y in _list(j, 'years')) '${y['id']}': ArchiveYearInfo('${y['id']}', int.tryParse('${y['year']}') ?? 0)};
  final secs = <String, ArchiveSectionInfo>{}, folders = <String, ArchiveFolderInfo>{};
  for (final s in _list(j, 'sections')) {
    final i = secs['${s['id']}'] = ArchiveSectionInfo('${s['id']}', '${s['name'] ?? ''}');
    years['${s['yearId']}']?.sections.add(i);
  }
  for (final f in _list(j, 'folders')) {
    final i = folders['${f['id']}'] = ArchiveFolderInfo('${f['id']}', '${f['name'] ?? ''}', '${f['number'] ?? ''}');
    secs['${f['sectionId']}']?.folders.add(i);
  }
  for (final x in _list(j, 'docs')) {
    final d = ArchiveDoc.fromJson(x), f = folders[d.folderId];
    if (f == null || d.isDeleted) continue;
    f.docs.add(d.id);
    d.kind == DocKind.outgoing ? f.outgoing++ : f.incoming++;
    f.images += d.pages.length;
    for (final p in d.pages) {
      f.bytes += int.tryParse((sums[_norm(p)] ?? '').split(':').first) ?? 0;
    }
  }
  out.years.addAll(years.values.toList()..sort((a, b) => b.year.compareTo(a.year)));
  return out;
}

String _norm(String p) => p.replaceAll(RegExp(r'[\\/]+'), '/');

/// بيانات الأرشيف للأضابير [folders] فقط، بسنواتها وأقسامها. المرجع والنماذج وما تعلّمه القارئ تبقى كلها.
/// سجل العمليات لا يدخل (فيه أسماء ما لم يُختر).
Map<String, dynamic> pickArchiveJson(Map<String, dynamic> j, Set<String> folders) {
  final fs = [for (final f in _list(j, 'folders')) if (folders.contains('${f['id']}')) f], secIds = {for (final f in fs) '${f['sectionId']}'};
  final ss = [for (final s in _list(j, 'sections')) if (secIds.contains('${s['id']}')) s], yearIds = {for (final s in ss) '${s['yearId']}'};
  final docs = [for (final d in _list(j, 'docs')) if (folders.contains('${d['folderId']}')) d];
  final pages = {for (final d in docs) for (final p in d['pages'] as List? ?? const []) _norm('$p')};
  return {
    ...j,
    'years': [for (final y in _list(j, 'years')) if (yearIds.contains('${y['id']}')) y],
    'sections': ss,
    'folders': fs,
    'docs': docs,
    'log': const [],
    if (j['sums'] is Map) 'sums': {for (final e in (j['sums'] as Map).entries) if (pages.contains(_norm('${e.key}'))) '${e.key}': e.value},
  };
}

/// ملفات الأرشيف التي تشير إليها [j]: الصور والنماذج. كل نص هو مسار ملف [exists] فعلاً داخل الأرشيف.
Set<String> archiveFilesOf(Map<String, dynamic> j, bool Function(String rel) exists) {
  final out = <String>{};
  void walk(Object? x) {
    if (x is Map) return x.values.forEach(walk);
    if (x is List) return x.forEach(walk);
    if (x is! String || x.isEmpty || x.length > 400 || !x.contains('.')) return;
    final p = ArchiveStore.isZipRef(x) ? ArchiveStore.splitZipRef(x).$1 : x;
    if (!isInsidePath(p) || out.contains(p)) return;
    try {
      if (exists(p)) out.add(p);
    } catch (_) {}
  }

  for (final k in ['folders', 'docs', 'extra']) {
    walk(j[k]);
  }
  return out;
}
