import 'dart:convert';
import 'dart:typed_data';

import '../ai/gemini_client.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'reader.dart';

/// قراءة الكتاب بـ Gemini (اختيار المستخدم 24 ديسمبر 2026: «Gemini تلقائياً لكل كتاب»).
/// - القيم الي يرجعها تتفحص بالكود (أرقام بس، تاريخ صحيح، اضبارة موجودة، جهة بالمرجع)
///   والي ما ينطبق يطلع فارغ أو «مشكوك» — ما ينكتب شي ما متأكدين منه.
/// - يتعلم كل مرة: الي قراه والي صححه المستخدم وقت الاعتماد ينحفظ، ويندز ويا كل قراءة جاية كأمثلة.
/// - بدون نت أو أي خطأ: يرجع null والبرنامج يقرا بالقارئ الداخلي.

/// اسم الحقل بالعربي (بالتعليمات وبالتنبيهات).
const _fieldAr = {
  'number': 'رقم الوثيقة',
  'fileRef': 'رقم الإضبارة',
  'inRef': 'رقم الوارد',
  'date': 'التاريخ',
  'subject': 'الموضوع',
  'unit': 'الجهة',
};

/// الي رجع من Gemini (قبل الفحص).
class AiRead {
  String issue = '', number = '', fileRef = '', inRef = '', date = '', subject = '', sender = '', to = '', gradeWord = '';
  List<String>? attachments;
  final unclear = <String>{};

  /// حقول مكتوبة بخط اليد (ولو رقم واحد منها).
  final handwritten = <String>{};
}

/// يفك جواب Gemini (JSON، وأحياناً داخل ``` ). null إذا مو JSON مفهوم.
AiRead? parseAiRead(String text) {
  final a = text.indexOf('{'), b = text.lastIndexOf('}');
  if (a < 0 || b <= a) return null;
  Object? j;
  try {
    j = jsonDecode(text.substring(a, b + 1));
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final m = j;
  String str(String k) {
    final v = m[k];
    if (v == null) return '';
    if (v is String) return v.trim();
    if (v is num) return '$v';
    return '';
  }

  final r = AiRead()
    ..issue = str('issue')
    ..number = str('number')
    ..fileRef = str('file_ref')
    ..inRef = str('in_ref')
    ..date = str('date')
    ..subject = str('subject')
    ..sender = str('sender')
    ..to = str('to')
    ..gradeWord = str('grade_word');
  final att = m['attachments'];
  if (att is List) r.attachments = [for (final x in att) if ('$x'.trim().isNotEmpty) '$x'.trim()];
  String key(Object? x) => switch ('$x'.trim()) {
        'file_ref' => 'fileRef',
        'in_ref' => 'inRef',
        'sender' => 'unit',
        final o => o,
      };
  final u = m['unclear'];
  if (u is List) {
    for (final x in u) {
      final k = key(x);
      if (aiFields.contains(k)) r.unclear.add(k);
    }
  }
  final h = m['handwritten'];
  if (h is List) {
    for (final x in h) {
      final k = key(x);
      if (aiFields.contains(k)) r.handwritten.add(k);
    }
  }
  return r;
}

/// تعليمات القراءة: شرح الحقول + الي يعرفه البرنامج عن أرشيفك (الاضابير، المرجع، وحدتك) + تصحيحاتك السابقة.
/// [folder] = null: أرشيف بلا أضابير بعد، والسنة [year] وحدها معروفة.
String aiInstructions(ArchiveStore s, DocKind kind, ArchiveFolder? folder, {String? year}) {
  final b = StringBuffer()
    ..writeln('You read scanned Iraqi official letters (كتب رسمية عسكرية) in Arabic and return ONLY one JSON object.')
    ..writeln('Absolute rule: never guess. If a value is not printed/written clearly, return "" for it and put its key in "unclear".')
    ..writeln('Digits: always output western digits 0-9. Arabic-Indic digits map exactly: ٠=0 ١=1 ٢=2 ٣=3 ٤=4 ٥=5 ٦=6 ٧=7 ٨=8 ٩=9.')
    ..writeln('Ignore decorative dashes/tatweel (ـــ) around numbers: «ـ٥٠ـ» is 50.')
    ..writeln('Keys:')
    ..writeln('- issue: everything written after «العدد/» (folder number and document number), parts joined with "/", in Arabic reading order (right to left).');
  if (kind == DocKind.outgoing) {
    b
      ..writeln('This letter is OUTGOING (صادرة): issued by our own unit.')
      ..writeln('- file_ref: the folder (اضبارة) number = all parts of العدد except the last one. It should be one of OUR FOLDERS below when it matches.')
      ..writeln('- number: the document number = the last part of العدد (often handwritten in pen).')
      ..writeln('- in_ref: "".');
  } else {
    b
      ..writeln('This letter is INCOMING (واردة): issued by another unit and received by us.')
      ..writeln('- number: the sender\'s document number = the last part of العدد.')
      ..writeln('- file_ref: OUR folder number written by hand by our clerk on the page (usually at the top, near the receipt stamp or the margin note), NOT the sender\'s folder part of العدد. "" if there is none.')
      ..writeln('- in_ref: our handwritten incoming registration number (رقم الوارد) if written next to it, else "".');
  }
  b
    ..writeln('- date: the date next to «التاريخ» as YYYY/MM/DD. If day or month is missing or unreadable, return "".')
    ..writeln('- subject: the complete text after «الموضوع/», exactly as written, no summary, no added words.')
    ..writeln('- sender: the FULL name of the issuing unit, built from the header block at the top right (above العدد/التاريخ): '
        'take the header lines from the LOWEST line upward to the division (فرقة) line inclusive, joined with single spaces; '
        'write the division line as «قيادة فرقة ...» (add «قيادة» if it is not written); do NOT include lines above the division '
        '(such as «قيادة عمليات ...»), the bismillah, the stamp word, or a section in parentheses. '
        'Example (fictional): header «قيادة عمليات س / الفرقة ص / لواء ع / فوج ل / السرية م» → «السرية م فوج ل لواء ع قيادة الفرقة ص». '
        'If there is no division line, join all header lines except «قيادة عمليات ...» from the lowest upward. Copy each line exactly as written.')
    ..writeln('- to: the text after «إلى/» or «الى/».')
    ..writeln('- grade_word: the classification stamp word at the top (محدود، سري، سري جداً، سري للغاية، مكتوم، شخصي) or "".')
    ..writeln('- attachments: list of the items under «المرفقات» ([] if the heading exists without items, null if there is no المرفقات heading).')
    ..writeln('- handwritten: list of keys among number, file_ref, in_ref, date whose value (or ANY digit of it) is written by hand in pen rather than printed.')
    ..writeln('- unclear: list of keys among number, file_ref, in_ref, date, subject, sender that you are not fully sure of (handwriting, blur, stamp or signature over it).');
  // اضابير نفس السنة (أرقامها تتكرر كل سنة)
  final yearId = folder == null ? year! : s.yearOf(s.sectionOf(folder)).id;
  final folders = s.foldersOfYear(yearId).where((f) => f.number.trim().isNotEmpty).toList();
  if (folders.isNotEmpty) {
    b.writeln('OUR FOLDERS (number — name):');
    for (final f in folders.take(120)) {
      b.writeln('  ${f.number} — ${f.name}');
    }
  }
  // سنة قديمة إلها اسم وحدتها (مثل ٢٠١٦): هو اسم وحدتنا بكتب ذيك السنة
  final yearOwn = s.ownUnitOfYear(s.years.firstWhere((y) => y.id == yearId).year);
  final ownForms = [if (yearOwn.trim().isNotEmpty && yearOwn != s.ownUnit) s.ownUnit, ...s.ownCodes]..removeWhere((x) => x.trim().isEmpty);
  if (yearOwn.trim().isNotEmpty) {
    b.writeln('OUR UNIT: $yearOwn${ownForms.isEmpty ? '' : ' (also written as: ${ownForms.join(' | ')})'}');
  }
  if (kind == DocKind.incoming && s.units.isNotEmpty) {
    b.writeln('KNOWN SENDER UNITS (if the sender is one of them or one of its written forms, return its official name exactly):');
    for (final u in s.units.take(150)) {
      b.writeln('  ${u.name}${u.codes.isEmpty ? '' : ' (written as: ${u.codes.join(' | ')})'}');
    }
  }
  final fixes = s.aiFixes.where((x) => x.kind == kind.name).toList();
  if (fixes.isNotEmpty) {
    b.writeln('CORRECTIONS the user made to your previous readings of this kind of letter (learn the pattern; apply it when the same case appears):');
    for (final x in fixes.skip(fixes.length > aiFixesSent ? fixes.length - aiFixesSent : 0)) {
      b.writeln('  ${x.field == 'unit' ? 'sender' : x.field == 'fileRef' ? 'file_ref' : x.field == 'inRef' ? 'in_ref' : x.field}: «${x.read}» → «${x.value}»');
    }
  }
  b.writeln('Output format: {"issue":"","file_ref":"","number":"","in_ref":"","date":"","subject":"","sender":"","to":"","grade_word":"","attachments":null,"handwritten":[],"unclear":[]}');
  return b.toString();
}

/// رقم من أرقام بس (بدون حروف ولا رموز غريبة)، أو ''.
String _digits(String s) {
  final t = westernDigits(s).replaceAll(RegExp(r'[\sـ\-–.]'), '');
  return RegExp(r'^\d+$').hasMatch(t) ? t : '';
}

/// رقم مثل 45/2 أو 1/2/1 (أرقام وخطوط مائلة بس)، أو ''.
String _ref(String s) {
  final p = issueParts(s);
  if (p.isEmpty) return '';
  final w = [for (final x in p) westernDigits(x)];
  return w.every((x) => RegExp(r'^\d+$').hasMatch(x)) ? w.join('/') : '';
}

/// يحوّل قراءة الذكاء لنتيجة قراءة البرنامج، ويفحص كل حقل. [folder] الاضبارة الي انضاف بيها الكتاب.
/// [picked] = false: لم يختر المستخدم إضبارة، فالوارد بلا رقم إضبارة مكتوب عليه يبقى مجهولاً (يُسأل عنه).
ReadResult aiToResult(ArchiveStore s, AiRead a, DocKind kind, ArchiveFolder? folder, {bool picked = true}) {
  final r = ReadResult();
  final folders = [for (final f in s.folders) f.number];
  r.aiVals = {
    'number': a.number,
    'fileRef': a.fileRef,
    'inRef': a.inRef,
    'date': a.date,
    'subject': a.subject,
    'unit': a.sender,
  };
  void doubt(String f, String note) {
    r.doubts.add(f);
    r.notes[f] = note;
  }

  // رقم الوثيقة
  var number = _digits(a.number);
  if (number.isEmpty && a.number.isEmpty) {
    final p = issueParts(a.issue);
    if (p.length > 1) number = _digits(p.last);
  }
  r.number = number;
  if (number.isEmpty) {
    doubt('number', 'لم يُقرأ رقم الوثيقة بوضوح: اكتبه من العدد');
  } else if (a.unclear.contains('number')) {
    doubt('number', 'رقم الوثيقة غير واضح في الصورة (قد يكون بخط اليد): تأكد منه');
  }

  // رقم الاضبارة
  if (kind == DocKind.outgoing) {
    var ref = _ref(a.fileRef);
    var m = ref.isEmpty ? null : matchFolderNumber(ref, folders);
    if (m == null && a.issue.isNotEmpty) {
      final sp = splitIssueNumber(a.issue, fileParts: s.fileRefParts, folders: folders);
      final m2 = matchFolderNumber(sp.fileRef, folders);
      if (m2 != null) {
        m = m2;
        if (r.number.isEmpty) r.number = _digits(sp.docNumber);
      }
    }
    r.fileRef = m ?? ref;
    if (r.fileRef.isEmpty) {
      doubt('fileRef', 'لم يُقرأ رقم الإضبارة من العدد: اكتبه');
    } else if (m == null) {
      doubt('fileRef', 'رقم الإضبارة المقروء «${showNumber(r.fileRef)}» ليس من أضابيرك: صحّحه');
    } else if (a.unclear.contains('fileRef')) {
      doubt('fileRef', 'رقم الإضبارة غير واضح في الصورة: تأكد منه');
    }
  } else {
    final ref = _ref(a.fileRef);
    if (ref.isEmpty) {
      // ماكو رقم مكتوب باليد: الاضبارة هي الي اخترتها وانت تضيف الكتاب (معلومة، مو تخمين)
      if (picked && folder != null) {
        r.fileRef = folderNumberOnly(folder.number);
      } else {
        doubt('fileRef', 'لا يوجد رقم إضبارة مكتوب على الكتاب: اختر إضبارته');
      }
    } else {
      r.fileRef = matchFolderNumber(ref, folders) ?? ref;
      if (a.unclear.contains('fileRef')) doubt('fileRef', 'رقم الإضبارة المكتوب بخط اليد غير واضح: تأكد منه');
    }
    final inRef = _ref(a.inRef);
    r.inRef = inRef;
    if (inRef.isNotEmpty && a.unclear.contains('inRef')) doubt('inRef', 'رقم الوارد المكتوب بخط اليد غير واضح: تأكد منه');
  }

  // نفس الرقم الغلط صحّحته من قبل: يُكتب تصحيحك ويحتاج نظرتك
  if (r.fileRef.isNotEmpty && matchFolderNumber(r.fileRef, folders) == null) {
    final v = s.correctedRead(kind, 'fileRef', r.fileRef);
    if (v != null && matchFolderNumber(v, folders) != null) {
      final read = r.fileRef;
      r.fileRef = matchFolderNumber(v, folders)!;
      doubt('fileRef', 'قُرئ «${showNumber(read)}» وكُتب «${showNumber(r.fileRef)}» مثل تصحيحك السابق: تأكد منه');
    }
  }

  // التاريخ
  r.date = normalizeDate(a.date);
  if (r.date.isEmpty) {
    doubt('date', 'لم يُقرأ التاريخ كاملاً (يوم/شهر/سنة): اكتبه');
  } else if (a.unclear.contains('date')) {
    doubt('date', 'التاريخ غير واضح في الصورة: تأكد منه');
  }

  // الموضوع
  r.subject = cleanSubject(a.subject);
  r.readSubject = r.subject;
  final better = s.correctSubject(kind, r.subject);
  if (r.subject.isEmpty) {
    doubt('subject', 'لم يُقرأ الموضوع: اكتبه كاملاً');
  } else if (better != r.subject) {
    r.subject = better;
    doubt('subject', 'صُحّح مثل تصحيحك السابق (قُرئ «${r.readSubject}»): تأكد منه');
  } else if (a.unclear.contains('subject')) {
    doubt('subject', 'بعض كلمات الموضوع غير واضحة: راجعه');
  }

  // الجهة
  final sender = cleanUnit(a.sender);
  r.readUnit = sender;
  if (kind == DocKind.incoming) {
    final m = s.matchUnit(sender);
    if (sender.isNotEmpty && s.ownUnit.trim().isNotEmpty && arabicKey(sender) == arabicKey(s.ownUnit)) {
      // الوارد ما يكون من وحدتي نفسها: غالباً انقرى «إلى» بدل الترويسة
      r.unit = '';
      r.unitSuggestions = m.suggestions;
      doubt('unit', 'قُرئ اسم وحدتك بدل الجهة المرسلة: اكتب الجهة المذكورة في الترويسة');
    } else if (m.exact != null) {
      r.unit = m.exact!.name;
      if (a.unclear.contains('unit')) doubt('unit', 'اسم الجهة غير واضح في الصورة: تأكد منه');
    } else {
      r.unit = sender;
      r.unitSuggestions = sender.isEmpty ? const [] : m.suggestions;
      doubt(
          'unit',
          sender.isEmpty
              ? 'لم تُقرأ الجهة: اكتبها (أو اخترها من الاقتراحات)'
              : 'الجهة «$sender» غير موجودة في المرجع: إذا كانت صحيحة فاضغط ✓، وإلا فصحّحها. بعد الاعتماد تُحفظ ويتعرّف عليها البرنامج في المرة القادمة');
    }
  } else {
    r.unit = s.ownUnit;
    if (s.ownUnit.trim().isEmpty) {
      r.unit = sender;
      doubt('unit', 'اكتب اسم وحدتك واضغط «ثبّته اسم وحدتي»: يبقى ثابتاً لكل الصادرة');
    } else if (sender.isNotEmpty && !s.isOwnUnitText(sender)) {
      doubt('unit', 'مكتوب في الترويسة «$sender» ولا يشبه اسم وحدتك: إذا كان الكتاب من وحدتك فاضغط ✓ (ويتعلم البرنامج هذا الشكل)، وإلا فصحّحه');
    }
  }

  // الصنف
  r.gradeText = a.gradeWord;
  if (a.gradeWord.isNotEmpty) {
    final g = s.gradeFromText(a.gradeWord);
    if (g != null) {
      r.grade = g;
    } else {
      r.doubts.add('grade');
      r.notes['grade'] = 'كلمة تصنيف جديدة «${a.gradeWord}»: اختر صنفها (أ/ب/ج) وسيتعلمها البرنامج';
    }
  }
  // الأرقام بخط اليد: حتى لو القراءات اتفقت ممكن تغلط (بالقياس: «٨١٢» انقرى 813 من نموذجين)،
  // فتنكتب بس تحتاج تأكيدك بضغطة ✓
  for (final f in a.handwritten) {
    final v = switch (f) {
      'number' => r.number,
      'fileRef' => r.fileRef,
      'inRef' => r.inRef,
      'date' => r.date,
      _ => '',
    };
    if (v.isNotEmpty && !r.doubts.contains(f)) doubt(f, '${aiFieldName(f)} مكتوب بخط اليد: تأكد منه في الصورة واضغط ✓ (أو صحّحه وسيتعلم البرنامج)');
  }
  r.attachNames = a.attachments;
  r.byAi = true;
  return r;
}

/// النماذج: أول وثاني (مختلفين، سريعين) يقرون سوا، وحَكَم أقوى للحقل المختلف.
class AiReaders {
  const AiReaders(this.first, {this.second, this.judge});
  final GeminiClient first;
  final GeminiClient? second, judge;

  /// المبنية بالتطبيق (المفتاح من سر GitHub). الاختيار بالقياس على كتب تجريبية (24 ديسمبر 2026).
  static AiReaders? builtIn() => GeminiClient.hasBuiltInKey
      ? AiReaders(reader(firstModels), second: reader(secondModels), judge: reader(judgeModels, thinking: 'minimal'))
      : null;

  /// قارئ من نماذج [models]: إذا تأخر الأول (زحمة) يُسأل الذي بعده بالتوازي، فتبقى القراءتان ولا يصير الكتاب «مشكوكاً» بلا داعٍ.
  static GeminiClient reader(List<String> models, {String? thinking, String? apiKey}) =>
      GeminiClient(apiKey: apiKey, models: models, thinkingLevel: thinking, hedge: Duration(seconds: thinking == null ? 10 : 20));

  // بالقياس: 3.5-lite و flash-lite-latest نفس النموذج (نفس الأجوبة)، وقروا رقم خط يد «٨١٢» = 813،
  // و3.1-lite قراه صح؛ فالاثنين المختلفين يكشفون الغلط والحَكَم يحسم (والا يبقى «مشكوك»).
  static const firstModels = ['gemini-3.5-flash-lite', 'gemini-flash-lite-latest'];
  static const secondModels = ['gemini-3.1-flash-lite', 'gemini-3.8-flash']; // البديل غير نموذج الحَكَم حتى يبقى الحسم مستقلاً
  static const judgeModels = ['gemini-3.5-flash', 'gemini-3.8-flash', 'gemini-flash-latest'];
}

/// قراءة وحدة خام. null = خطأ (نت/مفتاح/زحمة) أو جواب مو مفهوم.
Future<AiRead?> _raw(GeminiClient ai, Uint8List page, String system, DocKind kind, Duration timeout, void Function(Object)? onError) async {
  if (!ai.hasKey) return null;
  try {
    final text = await ai.ask('اقرأ هذا الكتاب (${kind.label}) وارجع JSON بس.', images: [page], system: system, json: true, temperature: 0).timeout(timeout);
    return parseAiRead(text);
  } catch (e) {
    onError?.call(e);
    return null;
  }
}

/// قيم الحقول بعد الفحص (للمقارنة بين قراءتين).
Map<String, String> _compareKeys(ReadResult r) => {
      'number': r.number,
      'fileRef': r.fileRef,
      'inRef': r.inRef,
      'date': r.date,
      'subject': arabicKey(r.subject),
      'unit': arabicKey(r.readUnit),
      'grade': arabicKey(r.gradeText),
    };

/// ينقل حقل [f] من قراءة [from] إلى [to].
void _take(AiRead to, AiRead from, String f) {
  switch (f) {
    case 'number':
      to.number = from.number;
      to.issue = from.issue;
    case 'fileRef':
      to.fileRef = from.fileRef;
      to.issue = from.issue;
    case 'inRef':
      to.inRef = from.inRef;
    case 'date':
      to.date = from.date;
    case 'subject':
      to.subject = from.subject;
    case 'unit':
      to.sender = from.sender;
    case 'grade':
      to.gradeWord = from.gradeWord;
  }
}

/// صورة الصفحة الأولى ← قراءة مؤكدة:
/// - نموذجين مختلفين يقرون الكتاب بنفس الوقت، وكل حقل يتقارن.
/// - الحقل المختلف يحسمه نموذج ثالث أقوى: إذا اتفق ويه وحدة منهن تنكتب، والا تبقى «مشكوك».
/// - قراءة وحدة بس (الثاني فشل) والحَكَم ما أكدها = الأرقام والتاريخ «مشكوك».
/// يرجع null إذا ماكو نت/مفتاح أو كل القراءات فشلت (البرنامج يقرا بالقارئ الداخلي).
Future<ReadResult?> aiReadDocument(ArchiveStore s, GeminiClient first, Uint8List page, DocKind kind, ArchiveFolder? folder,
    {bool picked = true,
    String? year,
    GeminiClient? second,
    GeminiClient? judge,
    Duration timeout = const Duration(seconds: 40),
    Duration? judgeTimeout,
    void Function(Object error)? onError}) async {
  // الخدمة المجانية أحياناً مزحومة: القراءة الي تتأخر تنترك (والحقل يطلع «مشكوك» بدل الانتظار دقايق)
  final jt = judgeTimeout ?? timeout * 1.5;
  if (!first.hasKey) return null;
  final system = aiInstructions(s, kind, folder, year: year);
  final reads = await Future.wait([
    _raw(first, page, system, kind, timeout, onError),
    if (second != null) _raw(second, page, system, kind, timeout, onError),
  ]);
  final a = reads[0];
  final b = reads.length > 1 ? reads[1] : null;
  if (a == null && b == null) return null;
  if (second == null) return aiToResult(s, a!, kind, folder, picked: picked);
  final base = a ?? b!;
  final other = a == null ? null : b;
  final ra = aiToResult(s, base, kind, folder, picked: picked);
  final ka = _compareKeys(ra);
  final unsure = <String>{};
  var diff = <String>{};
  if (other != null) {
    final kb = _compareKeys(aiToResult(s, other, kind, folder, picked: picked));
    diff = {for (final f in ka.keys) if (ka[f] != kb[f]) f};
    // الصادرة: الجهة هي وحدتي المثبّتة (شكل الترويسة يتفحص بكل قراءة لحاله)
    if (kind == DocKind.outgoing && s.ownUnit.trim().isNotEmpty) diff.remove('unit');
    base.unclear.addAll(other.unclear);
    base.handwritten.addAll(other.handwritten);
    if (diff.isNotEmpty) {
      final c = judge == null ? null : await _raw(judge, page, system, kind, jt, onError);
      final kc = c == null ? null : _compareKeys(aiToResult(s, c, kind, folder, picked: picked));
      for (final f in diff) {
        if (kc != null && kc[f] == ka[f]) continue; // الحَكَم ويه الأول
        if (kc != null && kc[f] == kb[f]) {
          _take(base, other, f); // الحَكَم ويه الثاني
        } else {
          unsure.add(f);
        }
      }
    }
  } else {
    // قراءة وحدة: الحَكَم يأكدها
    final c = judge == null ? null : await _raw(judge, page, system, kind, jt, onError);
    if (c == null) {
      unsure.addAll(['number', 'date', if (kind == DocKind.outgoing) 'fileRef']);
    } else {
      final kc = _compareKeys(aiToResult(s, c, kind, folder, picked: picked));
      unsure.addAll([
        for (final f in ka.keys)
          if (ka[f] != kc[f] && !(f == 'unit' && kind == DocKind.outgoing && s.ownUnit.trim().isNotEmpty)) f
      ]);
    }
  }
  base.unclear.addAll(unsure.where(aiFields.contains));
  final r = aiToResult(s, base, kind, folder, picked: picked);
  // الصنف المختلف: يسأل (ما يختار)
  if (unsure.contains('grade') && r.gradeText.isNotEmpty) {
    r.doubts.add('grade');
    r.notes['grade'] = 'كلمة التصنيف غير واضحة: اختر الصنف';
  }
  // حقل مختلف بين القراءتين وما انحسم: تنبيه واضح حتى لو القيمة فارغة
  for (final f in unsure.where(aiFields.contains)) {
    r.doubts.add(f);
    r.notes[f] = 'توجد قراءتان مختلفتان لـ«${aiFieldName(f)}» ولم يُحسم الأمر: تأكد منها في الصورة';
  }
  r.verified = other != null || unsure.isEmpty;
  return r;
}

/// اسم الحقل بالعربي.
String aiFieldName(String f) => _fieldAr[f] ?? f;
