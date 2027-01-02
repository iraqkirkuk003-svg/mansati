import 'dart:convert';
import 'dart:typed_data';

import 'archive_store.dart';
import 'zip_box.dart';

/// ختم وقت آخر تغيير لكل اسم ونموذج وإعداد في الأرشيف (`extra['at']`): عند المزامنة بين جهازين الأحدث يغلب، وما حُذف
/// نهائياً هنا لا يعود من الجهاز الآخر. يُحدَّث وحده مع كل حفظ بمقارنة القيمة ببصمتها السابقة.
///
/// `at[المفتاح] = [بصمة القيمة، الوقت]`، والمحذوف بصمته فارغة. الوقت الفارغ = موجود من قبل هذه الميزة أو من النماذج
/// الجاهزة (لا يغلب شيئاً).
const _keepGone = Duration(days: 400);

String stampTime([DateTime? t]) => (t ?? DateTime.now()).toUtc().toIso8601String();

String _norm(Object? v) => (v is String ? v : jsonEncode(v)).replaceAll(RegExp(r'\\+'), '/');
String _hash(String v) => ZipBox.crc32(Uint8List.fromList(utf8.encode(v))).toRadixString(16);

Map _m(Object? x) => x is Map ? x : const {};

/// كل ما يُختم بقيمته الحالية. [j] بيانات الأرشيف كما في archive.json.
Map<String, String> trackedOf(Map<String, dynamic> j) {
  final e = _m(j['extra']);
  Iterable<Map> list(String k) => [for (final x in j[k] as List? ?? const []) x as Map];
  final maps = _m(e['indexMaps']);
  return {
    for (final y in list('years')) 'year:${y['id']}': '${y['year']}',
    for (final x in list('sections')) 'sec:${x['id']}': '${x['name']}',
    for (final f in list('folders')) ...{
      'fol:${f['id']}': '${f['name']}|${f['number']}|${f['sectionId']}',
      if ('${_m(f['template'])['file'] ?? ''}'.isNotEmpty) 'ft:${f['id']}': _norm(f['template']),
    },
    for (final u in list('units')) 'unit:${u['id']}': '${u['name']}|${(u['codes'] as List? ?? const []).join('|')}',
    if ('${j['ownUnit'] ?? ''}'.trim().isNotEmpty) 'own': '${j['ownUnit']}',
    if ((j['fileRefParts'] ?? 2) != 2) 'parts': '${j['fileRefParts']}',
    if ('${e['formation'] ?? ''}'.trim().isNotEmpty) 'formation': '${e['formation']}',
    for (final x in _m(e['yearUnits']).entries) 'yu:${x.key}': '${x.value}',
    for (final x in _m(e['oldYears']).entries) 'oy:${x.key}': '${x.value}',
    for (final x in _m(e['sectionKeys']).entries) 'key:${x.key}': '${x.value}',
    for (final x in _m(e['folderRefs']).entries) 'ref:${x.key}': _norm(x.value),
    for (final x in _m(e['gradeTemplates']).entries) 'grade:${x.key}': _norm(x.value),
    for (final y in _m(e['yearGradeTemplates']).entries)
      for (final x in _m(y.value).entries) 'yg:${y.key}:${x.key}': _norm(x.value),
    for (final x in _m(e['bookTemplates']).entries) 'book:${x.key}': _norm(x.value),
    for (final x in _m(e['indexTemplates']).entries) 'index:${x.key}': '${_norm(x.value)}|${_norm(maps[x.key] ?? '')}',
    if ('${e['coverTemplate'] ?? ''}'.isNotEmpty) 'cover': '${_norm(e['coverTemplate'])}|${_norm(e['coverLines'] ?? '')}',
  };
}

Map<String, String> tracked(ArchiveStore s) => trackedOf(s.toJson(docsToo: false));

typedef Stamp = ({String hash, String at});

Map<String, Stamp> stampsOf(Object? extra) => {
      for (final e in _m(_m(extra)['at']).entries)
        if (e.value is List && (e.value as List).length == 2) '${e.key}': (hash: '${(e.value as List)[0]}', at: '${(e.value as List)[1]}'),
    };

Stamp? stampOf(Map extra, String key) {
  final v = _m(extra['at'])[key];
  return v is List && v.length == 2 ? (hash: '${v[0]}', at: '${v[1]}') : null;
}

/// قبل كل حفظ: ما تغيّر يأخذ الوقت الآن.
void stampChanges(ArchiveStore s, {DateTime? now}) {
  final had = s.extra['at'] is Map, at = stampsOf(s.extra), t = stampTime(now), cur = tracked(s), out = <String, List<String>>{};
  for (final e in cur.entries) {
    final h = _hash(e.value), was = at.remove(e.key);
    // أول ظهور: جاهز مع البرنامج أو موجود من قبل = بلا وقت
    out[e.key] = was == null ? [h, had && !isBuiltinForm(e.value) ? t : ''] : [h, was.hash == h ? was.at : t];
  }
  final cut = stampTime((now ?? DateTime.now()).subtract(_keepGone));
  for (final e in at.entries) {
    final when = e.value.hash.isEmpty ? e.value.at : t;
    if (when.compareTo(cut) >= 0) out[e.key] = ['', when];
  }
  s.extra['at'] = out;
  final docs = goneDocsOf(s.extra);
  if (docs.isNotEmpty) s.extra['goneDocs'] = {for (final e in docs.entries) if (e.value.compareTo(cut) >= 0) e.key: e.value};
}

bool isBuiltinForm(String v) => v.contains('نموذج ترحيل صنف ج.xlsx') || v.contains('نموذج فهرس الأضابير.docx') || v.contains('نموذج واجهة الاضبارة.docx');

/// وثائق حُذفت نهائياً هنا: المعرّف ← وقت حذفها.
Map<String, String> goneDocsOf(Object? extra) => {for (final e in _m(_m(extra)['goneDocs']).entries) '${e.key}': '${e.value}'};

/// كتاب واحد كُتب في جهازين: معرّفه هناك ← معرّفه هنا.
Map<String, String> sameDocsOf(Object? extra) => {for (final e in _m(_m(extra)['sameDocs']).entries) '${e.key}': '${e.value}'};

void noteGoneDocs(ArchiveStore s, Iterable<ArchiveDoc> docs) {
  if (docs.isEmpty) return;
  final t = stampTime();
  // ومعرّفاتها في الأجهزة الأخرى (كتاب واحد كُتب في جهازين)
  final ids = {for (final d in docs) d.id}, same = sameDocsOf(s.extra);
  s.extra['goneDocs'] = {...goneDocsOf(s.extra), for (final i in ids) i: t, for (final e in same.entries) if (ids.contains(e.value)) e.key: t};
}

/// آخر شيء حصل للوثيقة: إضافة أو ترحيل أو تعديل أو حذف.
DateTime lastOf(ArchiveDoc x) => [x.deletedAt, x.approvedAt, x.editedAt, x.returnedAt].whereType<DateTime>().fold(x.createdAt, (a, b) => b.isAfter(a) ? b : a);

/// بعد أخذ قيمة من الجهاز الآخر: ختمها هو ختمه (حتى لا ترجع إليه كأنها أحدث).
void adoptStamp(ArchiveStore s, String key, String at) {
  final v = tracked(s)[key];
  s.extra['at'] = {..._m(s.extra['at']), key: [v == null ? '' : _hash(v), at]};
}

/// قيمتان متطابقتان في الجهازين تأخذان أحدث الختمين، وما أُضيف بالدمج يأخذ ختم مصدره.
void alignStamps(ArchiveStore s, Map<String, Stamp> incoming, Set<String> before) {
  final now = tracked(s), mine = stampsOf(s.extra), out = {..._m(s.extra['at'])};
  for (final e in incoming.entries) {
    final v = now[e.key];
    if (v == null || e.value.hash != _hash(v)) continue;
    final m = mine[e.key];
    if (m == null || !before.contains(e.key) || (m.hash == e.value.hash && e.value.at.compareTo(m.at) > 0)) out[e.key] = [e.value.hash, e.value.at];
  }
  s.extra['at'] = out;
}

/// هوية المشروع عند المزامنة: مشتركة بين كل أجهزته (حتى لو بدأ كل جهاز مشروعه وحده ثم دُمجا).
String syncIdOf(ArchiveStore s) => syncIdIn(s.extra);
String syncIdIn(Object? extra) => '${_m(extra)['syncId'] ?? _m(extra)['archiveId'] ?? ''}';
