import 'dart:io';

import 'archive_store.dart';
import 'archive_text.dart';
import 'folder_refs.dart';
import 'section_keys.dart';

/// وين تروح وثيقة حسب رقم اضبارتها بسنة:
/// - [folder]: الاضبارة موجودة.
/// - [refSection]/[refName]: مو موجودة بس رقمها بمرجع أي قسم، أو بسنة ثانية (تنعمل بقسمها وباسمها).
/// - كلها null: لا بالأرشيف ولا بالمرجع (لازم اسم وقسم من المستخدم).
/// [refNumber]: رقمها كما هو مكتوب في المرجع.
typedef FolderTarget = ({ArchiveFolder? folder, String? refSection, String? refName, String? refNumber});

FolderTarget folderTargetFor(ArchiveStore s, String yearId, String number) {
  final n = folderNumberOnly(plainNumber(number));
  if (numberKey(n).isEmpty) return (folder: null, refSection: null, refName: null, refNumber: null);
  // رقم كُتب من اليسار بلا لبس («2/45»): نفس الإضبارة الموجودة، ولا تُنشأ ثانية بالعكس
  final m = matchFolderNumber(n, [for (final f in s.foldersOfYear(yearId)) f.number]);
  final have = m == null ? null : s.folderByNumber(yearId, m);
  if (have != null) return (folder: have, refSection: null, refName: null, refNumber: null);
  for (final e in folderRefsOf(s).entries) {
    for (final r in e.value) {
      if (matchFolderNumber(n, [r.number]) != null) return (folder: null, refSection: e.key, refName: r.name, refNumber: r.number);
    }
  }
  // ليست في المرجع: اسمها وقسمها من أقرب سنة فيها إضبارة بهذا الرقم
  for (final y in s.years.toList()..sort((a, b) => b.year.compareTo(a.year))) {
    final f = s.folderByNumber(y.id, n);
    if (f != null) return (folder: null, refSection: s.sectionOf(f).name, refName: f.name, refNumber: f.number);
  }
  return (folder: null, refSection: null, refName: null, refNumber: null);
}

/// اسم مقترح لإضبارة غير معروفة من أختها بالتخصيص الآخر: «٢/١٩/١ الاجازات للمراتب» ← «١/١٩/١ الاجازات للضباط».
String? siblingName(ArchiveStore s, String yearId, String number) {
  final keys = SectionKeys.of(s), p = keys.read(folderNumberOnly(plainNumber(number)));
  if (p == null || !folderSpecs.containsKey(p.spec)) return null;
  for (final other in folderSpecs.keys) {
    if (other == p.spec) continue;
    final t = folderTargetFor(s, yearId, keys.write(p.key, p.folder, other)), name = t.folder?.name ?? t.refName;
    final out = name == null ? null : nameForSpec(name, p.spec);
    if (out != null) return out;
  }
  return null;
}

/// اسم إضبارة أُنشئت برقمها فقط؛ يسمّيها المستخدم متى شاء فتتغير في كل النماذج.
const unnamedFolder = 'غير مسماة';

/// الاضبارة برقمها بالسنة: موجودة ترجع، وإلا تنعمل بالقسم (القسم ينعمل إذا ما موجود، يطابق حتى لو اختلف الهمز).
ArchiveFolder ensureFolder(ArchiveStore s, String yearId, String number, {required String section, required String name}) {
  final have = s.folderByNumber(yearId, number);
  if (have != null) return have;
  if (section.trim().isEmpty) throw StateError('اختر قسم الإضبارة');
  // «الميرة» و«ميرة» و«٤» قسم واحد
  final want = SectionKeys.of(s).resolve(section);
  if (want == null) throw StateError('لا يوجد قسم مفتاحه «${section.trim()}»: اكتب اسم القسم');
  final sec = s.sectionsOf(yearId).where((x) => arabicKey(x.name) == arabicKey(want)).firstOrNull ??
      s.sectionsOf(yearId).where((x) => sectionNameKey(x.name) == sectionNameKey(want)).firstOrNull ??
      s.addSection(yearId, want);
  return s.addFolder(sec.id, name.trim().isEmpty ? unnamedFolder : name.trim(), indicDigits(number)); // اسم المجلد بأرقام عربية مثل بقية الأضابير: «عام - ١-٤٧»
}

/// نتيجة الوثيقة اليدوية: انعتمدت (وترحّلت للنماذج) لو بقت جديدة وليش.
typedef ManualResult = ({ArchiveDoc doc, bool approved, String why});

/// وثيقة من شاشة الإضافة، مكتوبة أو مع صورها [pages] (الأولى الكتاب والباقي مرفقات): الحقول تنحفظ مثل ما انكتبت، ورقم الاضبارة = رقم اضبارتها.
/// إذا كاملة وما مكررة تنعتمد فوراً (وتترحّل للنماذج بعد [ArchiveCtx.commit])؛ المكررة توكف وتنذكر.
Future<ManualResult> addManualDoc(ArchiveStore s, ArchiveFolder folder, DocKind kind,
    {required String number, required String date, required String subject, String unit = '', String inRef = '', List<File> pages = const [], Future<void> Function(ArchiveDoc d)? withRead}) async {
  final day = normalizeDate(date);
  if (day.isEmpty) throw StateError('التاريخ «$date» غير مفهوم: اكتبه سنة/شهر/يوم');
  var u = unit.trim();
  if (u.isNotEmpty) u = s.matchUnit(u).exact?.name ?? u;
  final d = await s.addDoc(folder, kind, pages, number: number.trim(), fileRef: folder.number, date: day, subject: subject.trim(), unit: u);
  if (withRead != null) {
    // ما قُرئ من الصورة (الصنف، المرفقات، والقراءة التي يتعلم منها)، ثم الحقول كما راجعها المستخدم
    await withRead(d);
    await s.updateDoc(d, number: number.trim(), fileRef: folder.number, date: day, subject: subject.trim(), unit: u.isEmpty ? d.unit : u);
    d.doubts.clear();
  }
  d.inRef = plainNumber(inRef.trim());
  final miss = s.missingFields(d);
  if (miss.isNotEmpty) return (doc: d, approved: false, why: 'ناقص: ${miss.join('، ')}');
  final dup = s.blockingDuplicatesOf(d);
  if (dup.isNotEmpty) {
    final o = dup.first.doc;
    return (
      doc: d,
      approved: false,
      why: 'مكررة: الوثيقة ${showNumber(o.number)} نفسها بتاريخ ${o.date} موجودة في إضبارة «${s.folderOf(o).name}». بقيت جديدة: راجعها',
    );
  }
  s.approve(d);
  return (doc: d, approved: true, why: '');
}

/// وثائق التفريغ (الي بالأرشيف مو بالسلة): سنة كاملة، أو قسم، أو اضبارة؛ و[manualOnly] = الي بالكتابة بس (بدون صورة).
/// [kind]: صادرة أو واردة بس (سجل أرقام الكتب الصادرة/الواردة)، و[grade]: صنف وحده (سجل ترحيل الصنف).
List<ArchiveDoc> docsToClear(ArchiveStore s,
    {required String yearId, String? sectionId, String? folderId, bool manualOnly = false, DocKind? kind, String? grade}) {
  final ids = {
    for (final f in s.foldersOfYear(yearId))
      if ((folderId == null || f.id == folderId) && (sectionId == null || f.sectionId == sectionId)) f.id,
  };
  return [
    for (final d in s.docs)
      if (!d.isDeleted &&
          ids.contains(d.folderId) &&
          (!manualOnly || d.pages.isEmpty) &&
          (kind == null || d.kind == kind) &&
          (grade == null || (d.grade.isEmpty ? 'ج' : d.grade) == grade))
        d,
  ];
}

/// تفريغ النماذج: الوثائق تروح للسلة (ترجع خلال 30 يوم) وتطلع من كل النماذج بعد [ArchiveCtx.commit]
/// للاضابير الي يرجعها. التراجع: [ArchiveStore.restore] لكل وحدة.
Set<ArchiveFolder> clearDocs(ArchiveStore s, List<ArchiveDoc> docs) {
  final touched = <ArchiveFolder>{};
  for (final d in docs) {
    touched.add(s.folderOf(d));
    s.trash(d);
  }
  return touched;
}
