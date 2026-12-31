import 'dart:io';

import '../long_dir.dart';
import 'archive_store.dart';
import 'archive_text.dart';

/// أسماء نماذج نيكسا داخل مجلدات الأرشيف. عند تعديل اسم أو رقم تُشال النماذج بالاسم القديم، وأي ملف آخر وضعه
/// المستخدم يبقى ولو بدأ بكلمة «اضبارة» (سجلاته القديمة أسماؤها هكذا): لا يُمسح إلا اسم كتبه نيكسا بنفسه.

String registerBase(ArchiveFolder f) => safeName('اضبارة ${f.name} ${indicDigits(plainNumber(f.number).replaceAll('/', '-'))}');
String coverBase(ArchiveFolder f) => safeName('واجهة اضبارة ${f.name} ${indicDigits(plainNumber(f.number).replaceAll('/', '-'))}');
String bookBase(ArchiveSection sec, DocKind k) => safeName('سجل أرقام الكتب ${k == DocKind.outgoing ? 'الصادرة' : 'الواردة'} - ${sec.name}');
String indexBase(ArchiveSection sec, int year) => safeName('فهرس أضابير ${sec.name} $year');

List<String> folderForms(ArchiveFolder f) => [registerBase(f), coverBase(f)];
List<String> sectionForms(ArchiveStore s, ArchiveSection sec) => [for (final k in DocKind.values) bookBase(sec, k), indexBase(sec, s.yearOf(sec).year)];

/// كل الأسماء التي كتبها نيكسا لصاحب المعرّف (إضبارة أو قسم).
List<String> notedForms(ArchiveStore s, String id) => [for (final x in ((s.extra['formNames'] as Map?)?[id] as List?) ?? const []) '$x'];

/// يتذكر أسماء كُتبت (أو كانت قبل التعديل).
void noteForms(ArchiveStore s, String id, Iterable<String> bases) {
  final had = notedForms(s, id), now = [...had, for (final b in bases) if (!had.contains(b)) b];
  if (now.length == had.length) return;
  s.extra['formNames'] = {...((s.extra['formNames'] as Map?) ?? const {}), id: now.length > 24 ? now.sublist(now.length - 24) : now};
}

/// اسم ملف نموذج من هذه الأسماء (إكسل أو وورد، ومعه الصنف إن قُسّم).
bool isFormFile(String file, Iterable<String> bases) =>
    bases.any((b) => file.startsWith(b) && RegExp(r'^( - صنف [أبج،]+)?\.(xlsx|docx)$').hasMatch(file.substring(b.length)));

/// يمسح نماذج [bases] من المجلد عدا [keep]. ملف مفتوح في برنامج آخر يبقى ويُمسح في الكتابة القادمة.
Future<void> dropForms(Directory dir, Iterable<String> bases, {Set<String> keep = const {}}) async {
  if (!await dir.exists()) return;
  await for (final e in dir.entries(followLinks: true)) {
    if (e is! File || keep.contains(e.path) || !isFormFile(e.uri.pathSegments.last, bases)) continue;
    try {
      await e.delete();
    } catch (_) {}
  }
}

/// قبل أول كتابة لنموذج [base] في [f]: ملف موجود بهذا الاسم وضعه المستخدم (سجله القديم مثلاً) يُسمّى «… (ملفي السابق)»
/// ولا يُكتب فوقه.
Future<void> keepUserFile(ArchiveStore s, String id, String base, File f) async {
  if (notedForms(s, id).contains(base) || !await f.exists()) return;
  final dot = f.path.lastIndexOf('.'), stem = f.path.substring(0, dot), ext = f.path.substring(dot);
  for (var i = 1;; i++) {
    final to = File('$stem (ملفي السابق${i == 1 ? '' : ' $i'})$ext');
    if (await to.exists()) continue;
    await f.rename(to.path);
    return;
  }
}

/// أرشيف من إصدار سابق: نماذجه الموجودة كتبها نيكسا.
void seedFormNames(ArchiveStore s) {
  if (s.extra['formNames'] is Map) return;
  s.extra['formNames'] = <String, dynamic>{};
  for (final f in s.folders) {
    noteForms(s, f.id, folderForms(f));
  }
  for (final x in s.sections) {
    noteForms(s, x.id, sectionForms(s, x));
  }
}

/// يمسح المجلدات الفارغة داخل [d] ثم [d] نفسه إذا فرغ.
Future<bool> dropEmptyDirs(Directory d) async {
  var empty = true;
  for (final e in await d.entries().toList()) {
    if (e is! Directory || !await dropEmptyDirs(e)) empty = false;
  }
  if (empty) await d.delete();
  return empty;
}
