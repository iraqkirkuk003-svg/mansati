import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../ooxml/package.dart';
import 'archive_store.dart';
import 'archive_text.dart';

/// «واجهة الاضبارة»: ورقة وورد لكل اضبارة (من نموذج المستخدم) بمجلدها، تنملي وحدها وتتحدّث ويا كل حفظ:
/// اسم الدائرة (وحدتي من المرجع)، القسم، اسم الاضبارة ورقمها، عدد الوثائق، وعددها حسب كل صنف.
/// الباقي بالنموذج (الترويسة، الإطار، الخطوط) يبقى مثل ما هو.

String? coverTemplate(ArchiveStore s) {
  final v = s.extra['coverTemplate'];
  return v is String && v.isNotEmpty ? v : null;
}

/// يعتمد نموذج الواجهة (وورد .docx). السابق ينحفظ بنفس المجلد باسم «.قديم».
Future<void> attachCoverTemplate(ArchiveStore s, String name, Uint8List bytes) async {
  if (OoxmlPackage(bytes).xml('word/document.xml') == null) throw StateError('النموذج لازم يكون وورد .docx (احفظه بالوورد «حفظ باسم» ← Word Document)');
  final sep = Platform.pathSeparator;
  final rel = 'نماذج${sep}واجهة الاضبارة$sep${safeName(name)}';
  final file = File('${s.root.path}$sep$rel');
  await file.parent.create(recursive: true);
  if (await file.exists()) {
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    await file.rename('${file.path}.$stamp.قديم');
  }
  await file.writeAsBytes(bytes, flush: true);
  s.extra['coverTemplate'] = rel;
}

void detachCoverTemplate(ArchiveStore s) => s.extra.remove('coverTemplate');

/// اسم ملف الواجهة بمجلد الاضبارة.
String coverPath(ArchiveStore s, ArchiveFolder f) =>
    '${s.folderPath(f)}${Platform.pathSeparator}${safeName('واجهة اضبارة ${f.name} ${plainNumber(f.number).replaceAll('/', '-')}')}.docx';

String _k(String t) => arabicKey(t.replaceAll('ـ', '')).replaceAll(RegExp(r'[\s()]'), '');

/// يملي سطر «العنوان : القيمة»: العنوان يبقى بتنسيقه، والقيمة تنكتب بأول قطعة بعد «:» والباقي ينمسح.
bool _setValue(List<XmlElement> ts, String value) {
  var colonRun = -1;
  for (var i = 0; i < ts.length; i++) {
    if (ts[i].innerText.contains(':') || ts[i].innerText.contains('：')) {
      colonRun = i;
      break;
    }
  }
  if (colonRun < 0) return false;
  final t = ts[colonRun].innerText;
  final c = t.contains(':') ? t.indexOf(':') : t.indexOf('：');
  final head = t.substring(0, c + 1);
  String now() => ts.skip(colonRun).map((e) => e.innerText).join();
  final before = now();
  void put(XmlElement e, String v) {
    e.children
      ..clear()
      ..add(XmlText(v));
    e.setAttribute('xml:space', 'preserve');
  }

  if (colonRun + 1 < ts.length) {
    put(ts[colonRun], head);
    put(ts[colonRun + 1], ' $value');
    for (final e in ts.skip(colonRun + 2)) {
      e.children.clear();
    }
  } else {
    put(ts[colonRun], '$head $value');
  }
  return now() != before;
}

/// يملي نموذج الواجهة. [byGrade]: الصنف ← عدد الوثائق المرحّلة.
Uint8List fillCover(Uint8List tpl,
    {required String unit, required String section, required String name, required String number, required Map<String, int> byGrade}) {
  final pkg = OoxmlPackage(tpl);
  const path = 'word/document.xml';
  final doc = pkg.xml(path);
  if (doc == null) return tpl;
  final total = byGrade.values.fold<int>(0, (a, b) => a + b);
  String gradeOf(String text) {
    final m = RegExp(r'صن[ـ]*ف\s*\(?\s*([أابج])').firstMatch(text.replaceAll('ـ', ''));
    final g = m?[1];
    return g == 'ا' ? 'أ' : (g ?? '');
  }

  for (final p in descendantsNamed(doc, 'p').toList()) {
    final ts = descendantsNamed(p, 't').toList();
    if (ts.isEmpty) continue;
    final text = ts.map((t) => t.innerText).join();
    final colon = text.indexOf(':');
    if (colon < 0) continue;
    final label = _k(text.substring(0, colon));
    String? v;
    if (label.contains(_k('اسمالدائره'))) {
      if (unit.trim().isNotEmpty) v = unit.trim();
    } else if (label.startsWith(_k('القسم'))) {
      v = section;
    } else if (label.contains(_k('اسمالاضباره'))) {
      v = name;
    } else if (label.contains(_k('رقمالاضباره'))) {
      v = number;
    } else if (label.contains(_k('عددالوثائقصنف'))) {
      final g = gradeOf(text.substring(0, colon));
      if (g.isNotEmpty) {
        final n = byGrade[g] ?? 0;
        v = n > 0 ? '($n)' : 'ــــــــــــ';
      }
    } else if (label.contains(_k('عددالوثائق'))) {
      v = '$total';
    }
    if (v != null) _setValue(ts, v);
  }
  final archive = ZipDecoder().decodeBytes(tpl);
  final out = Archive();
  for (final f in archive.files) {
    out.add(f.name == path ? ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())) : f);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

/// يكتب واجهة الاضبارة بمجلدها (إذا موجود نموذج)، والواجهات القديمة (باسم/رقم سابق) تنشال.
Future<File?> writeCover(ArchiveStore s, ArchiveFolder f) async {
  final sep = Platform.pathSeparator;
  final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
  final rel = coverTemplate(s);
  final tf = rel == null ? null : File('${s.root.path}$sep$rel');
  File? out;
  if (tf != null && await tf.exists()) {
    final byGrade = <String, int>{};
    for (final d in s.approvedOf(f)) {
      final g = d.grade.isEmpty ? 'ج' : d.grade;
      byGrade[g] = (byGrade[g] ?? 0) + 1;
    }
    final bytes = fillCover(await tf.readAsBytes(),
        unit: s.ownUnit, section: s.sectionOf(f).name, name: stripNumberFromName(f.name, f.number), number: plainNumber(f.number), byGrade: byGrade);
    out = File('${s.root.path}$sep${coverPath(s, f)}');
    await out.parent.create(recursive: true);
    await writeFileAtomic(out, bytes);
  }
  if (await dir.exists()) {
    await for (final e in dir.list()) {
      final n = e.uri.pathSegments.last;
      if (e is File && n.startsWith('واجهة اضبارة ') && n.endsWith('.docx') && e.path != out?.path) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }
  return out;
}
