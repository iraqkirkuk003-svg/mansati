import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../long_dir.dart';
import '../ooxml/package.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'form_names.dart';
import 'template_transfer.dart';
import '../safe_zip.dart';

/// «واجهة الاضبارة»: ورقة وورد لكل اضبارة (من نموذج المستخدم) بمجلدها، تنملي وحدها وتتحدّث ويا كل حفظ:
/// اسم الدائرة (وحدتي من المرجع)، القسم، اسم الاضبارة ورقمها، عدد الوثائق، وعددها حسب كل صنف.
/// الباقي بالنموذج (الترويسة، الإطار، الخطوط) يبقى مثل ما هو.

String? coverTemplate(ArchiveStore s) {
  final v = s.extra['coverTemplate'];
  return v is String && v.isNotEmpty ? v : null;
}

/// يعتمد نموذج الواجهة (وورد .docx). السابق ينحفظ بنفس المجلد باسم «.قديم».
Future<void> attachCoverTemplate(ArchiveStore s, String name, Uint8List bytes, {Map<String, String>? lines}) async {
  if (OoxmlPackage(bytes).xml('word/document.xml') == null) throw StateError('يجب أن يكون النموذج ملف وورد ‎.docx (احفظه من وورد: «حفظ باسم» ← Word Document)');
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
  lines == null ? s.extra.remove('coverLines') : s.extra['coverLines'] = lines;
}

void detachCoverTemplate(ArchiveStore s) => s.extra
  ..remove('coverTemplate')
  ..remove('coverLines');

/// نموذج الواجهة الجاهز (بالبرنامج): ينضاف مرة وحدة إذا ما مضاف نموذج، حتى كل اضبارة إلها واجهة من أول يوم.
/// ترويسته تنكتب من اسم وحدتي (سطر لكل مستوى). نموذج المستخدم (ويه الشعار) يتبدّل من «النماذج».
///
/// الإصدار 2: مربع البيانات جان طالع عن حافة الورقة اليمين وآخر سطر مقصوص. الأرشيف الي بيه النموذج الجاهز القديم
/// يتبدّل نموذجه، ونموذج المستخدم ما ينلمس. true = الواجهات لازم تنكتب من جديد.
Future<bool> installBuiltinCover(ArchiveStore s, Uint8List bytes) async {
  if (s.extra['builtinCover'] == builtinCoverVersion) return false;
  final first = s.extra['builtinCover'] == null, rel = coverTemplate(s);
  if (first) {
    if (rel == null) await attachCoverTemplate(s, 'نموذج واجهة الاضبارة.docx', bytes);
  } else if (rel != null) {
    final f = File('${s.root.path}${Platform.pathSeparator}$rel');
    if (await f.exists() && getCrc32(await f.readAsBytes()) == _oldCoverCrc) await writeFileAtomic(f, bytes);
  }
  s.extra['builtinCover'] = builtinCoverVersion;
  return true;
}

const builtinCoverVersion = 2, _oldCoverCrc = 1429017640;

/// اسم الوحدة الكامل ← أسطر الترويسة من الأكبر للأصغر: «فوج … لواء … قيادة فرقة …» = [قيادة فرقة …، لواء …، فوج …].
List<String> unitLines(String unit) {
  final words = unit.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const ['', '', ''];
  final parts = <List<String>>[[]];
  final seen = <String>{};
  for (final w in words) {
    final k = arabicKey(w.replaceAll('ـ', ''));
    final lvl = k.startsWith(arabicKey('لواء')) || k.startsWith(arabicKey('اللواء'))
        ? 'l'
        : (k.startsWith(arabicKey('قيادة')) || k.startsWith(arabicKey('فرقة')) || k.startsWith(arabicKey('الفرقة'))) ? 'q' : null;
    // مستوى جديد يبدي سطر (أول مرة بس: «قيادة فرقة» سطر واحد، وكلمة بالبداية ما تقسم)
    if (lvl != null && seen.add(lvl) && parts.last.isNotEmpty && parts.length < 3) parts.add([]);
    parts.last.add(w);
  }
  final lines = [for (final p in parts.reversed) p.join(' ')];
  return [...lines, '', ''].take(3).toList();
}

/// zip الواجهة بالإصدارات القبلها (v0.3.9x): ينشال وحده، والواجهة صارت ملف وورد عادي مثل السجل.
const coverZipName = 'واجهة الاضبارة.zip';

/// بداية اسم ملف الواجهة بمجلد الاضبارة (مثل السجل): «واجهة اضبارة <الاسم> <١-٤٧>.docx».
const coverPrefix = 'واجهة اضبارة ';

String coverName(ArchiveFolder f) => '${safeName('$coverPrefix${f.name} ${indicDigits(plainNumber(f.number).replaceAll('/', '-'))}')}.docx';

String coverPath(ArchiveStore s, ArchiveFolder f) => '${s.folderPath(f)}${Platform.pathSeparator}${coverName(f)}';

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
    {required String unit, required String section, required String name, required String number, required Map<String, int> byGrade, Map<String, String>? lines, int? year}) {
  final pkg = OoxmlPackage(tpl);
  const path = 'word/document.xml';
  final doc = pkg.xml(path);
  if (doc == null) return tpl;
  final total = byGrade.values.fold<int>(0, (a, b) => a + b);
  // ترويسة النموذج الجاهز: [[وحدة١]]، [[وحدة٢]]، [[وحدة٣]]
  final heads = unitLines(unit);
  for (final t in descendantsNamed(doc, 't').toList()) {
    var v = t.innerText;
    if (!v.contains('[[وحدة')) continue;
    for (var i = 0; i < 3; i++) {
      v = v.replaceAll('[[وحدة${['١', '٢', '٣'][i]}]]', heads[i]);
    }
    t.children
      ..clear()
      ..add(XmlText(v));
  }
  String? valueOf(String field) => switch (field) {
        'unit' => unit.trim().isEmpty ? null : unit.trim(),
        'section' => section,
        'name' => name,
        'number' => number,
        'total' => '$total',
        'year' => year == null ? null : indicDigits('$year'),
        _ => (byGrade[field] ?? 0) > 0 ? '(${byGrade[field]})' : 'ــــــــــــ',
      };
  for (final p in descendantsNamed(doc, 'p').toList()) {
    // الفقرة الي جوّاها مربع نص بفقرات: نملي الفقرات الداخلية بس (حتى سطر ما يمسح الي بعده)
    if (descendantsNamed(p, 'p').any((x) => !identical(x, p))) continue;
    final ts = descendantsNamed(p, 't').toList();
    if (ts.isEmpty) continue;
    final text = ts.map((t) => t.innerText).join();
    if (lines == null) {
      final f = coverFieldOf(text), v = f == null ? null : valueOf(f);
      if (v != null) _setValue(ts, v);
      continue;
    }
    // ما اختاره المستخدم عند نقل المحتوى: حقل واحد لسطره المعتاد كالمعتاد، وغيره يُركّب في مكانه
    final k = lineKey(text);
    final mine = [for (final f in coverLabels.keys) if (lines[f] == k) (f, valueOf(f) ?? '')]..removeWhere((x) => x.$2.isEmpty);
    if (mine.isEmpty) continue;
    if (mine.length == 1 && mine.single.$1 != 'year' && !yearTail.hasMatch(text) && _setValue(ts, mine.single.$2)) continue;
    final next = composeLine(text, mine);
    if (next == text) continue;
    ts.first.children
      ..clear()
      ..add(XmlText(next));
    ts.first.setAttribute('xml:space', 'preserve');
    for (final t in ts.skip(1)) {
      t.children.clear();
    }
  }
  final archive = openZip(tpl);
  final out = Archive();
  for (final f in archive.files) {
    out.add(f.name == path ? ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())) : f);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

/// يكتب واجهة الاضبارة بمجلدها ملف وورد عادي (إذا موجود نموذج)، مثل السجل. الواجهة القديمة (باسم/رقم سابق،
/// أو zip الإصدار القديم) تنشال، وإذا الورقة ما تغيّرت ما ينكتب شي. بدون نموذج: الواجهة تنشال.
Future<File?> writeCover(ArchiveStore s, ArchiveFolder f) async {
  final sep = Platform.pathSeparator;
  final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
  final file = File('${s.root.path}$sep${coverPath(s, f)}');
  final rel = coverTemplate(s);
  final tf = rel == null ? null : File('${s.root.path}$sep$rel');
  final keep = tf != null && await tf.exists();
  // القديمة: zip الإصدار القبله، وواجهات كتبها نيكسا باسم الاضبارة القديم
  if (keep) await keepUserFile(s, f.id, coverBase(f), file);
  if (keep) noteForms(s, f.id, [coverBase(f)]);
  final mine = [for (final b in notedForms(s, f.id)) if (b.startsWith(coverPrefix)) b];
  if (await dir.exists()) {
    await for (final e in dir.entries()) {
      if (e is! File) continue;
      final n = e.uri.pathSegments.last;
      final old = n == coverZipName || (isFormFile(n, mine) && (!keep || e.path != file.path));
      if (!old) continue;
      try {
        await e.delete();
      } catch (_) {}
    }
  }
  if (!keep) return null;
  final byGrade = <String, int>{};
  for (final d in s.approvedOf(f)) {
    final g = d.grade.isEmpty ? 'ج' : d.grade;
    byGrade[g] = (byGrade[g] ?? 0) + 1;
  }
  final bytes = fillCover(await tf.readAsBytes(),
      unit: s.ownUnitFor(f), section: s.sectionOf(f).name, name: stripNumberFromName(f.name, f.number), number: rtlNumber(plainNumber(f.number)), byGrade: byGrade, lines: coverLinesOf(s), year: s.yearOf(s.sectionOf(f)).year);
  await dir.create(recursive: true);
  // نفس المحتوى (نص الورقة) = ما ينكتب (الضغط يحط وقت بكل مرة فالبايتات تختلف)
  List<int>? now;
  try {
    if (await file.exists()) now = await file.readAsBytes();
  } catch (_) {}
  if (!_sameDoc(now, bytes)) await writeFileAtomic(file, bytes);
  return file;
}

bool _sameDoc(List<int>? a, List<int> b) {
  if (a == null) return false;
  try {
    List<int>? doc(List<int> z) => openZip(z).findFile('word/document.xml')?.content as List<int>?;
    final x = doc(a), y = doc(b);
    if (x == null || y == null || x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}
