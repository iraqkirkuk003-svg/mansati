import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../normalize.dart';
import 'groq_client.dart';

/// تصغير الصورة قبل الإرسال (أسرع وأرخص، وما تتجاوز حد الحجم).
Uint8List prepareImage(Uint8List bytes, {int maxSide = 1800}) {
  final im = img.decodeImage(bytes);
  if (im == null) return bytes;
  var oriented = img.bakeOrientation(im);
  // الشفاف (لقطات شاشة PNG) يصير أسود بالـ JPG: نحطه على خلفية بيضاء حتى الكتابة تبين
  if (oriented.hasAlpha) {
    final bg = img.Image(width: oriented.width, height: oriented.height);
    img.fill(bg, color: img.ColorRgb8(255, 255, 255));
    img.compositeImage(bg, oriented);
    oriented = bg;
  }
  final big = oriented.width > maxSide || oriented.height > maxSide;
  final resized = !big
      ? oriented
      : (oriented.width >= oriented.height
          ? img.copyResize(oriented, width: maxSide)
          : img.copyResize(oriented, height: maxSide));
  return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
}

List<List<String>> _rowsFromJson(Map<String, dynamic> j) {
  final headers = [for (final h in (j['headers'] as List? ?? const [])) '$h'.trim()];
  final rows = <List<String>>[
    if (headers.isNotEmpty) headers,
    for (final r in (j['rows'] as List? ?? const []))
      [for (final c in (r as List)) c == null ? '' : '$c'.trim()],
  ];
  var n = 0;
  for (final r in rows) {
    if (r.length > n) n = r.length;
  }
  for (final r in rows) {
    while (r.length < n) {
      r.add('');
    }
  }
  return rows;
}

const _tableRules = '''
- انقل النص حرفياً كما مكتوب بالصورة (لا تصحح ولا تترجم الأسماء).
- الأسماء عراقية: اقرأ كل حرف بعناية وانتبه للنقاط (ظ/ط، ث/ت/ن، ذ/د، ز/ر، ض/ص، غ/ع، ق/ف، ج/ح/خ)، ولا تستبدل اسماً أو لقباً باسم مشهور يشبهه؛ إذا الحرف مو واضح حط (؟) بعد الكلمة.
- النص داخل الخلية ممكن يكون ملفوف على سطرين أو ثلاثة: اجمع أسطر الخلية الوحدة من الأعلى للأسفل بقيمة وحدة، ولا تاخذ سطر من خلية جارتها.
- عناوين الأعمدة الشائعة: الرقم الإحصائي، الرقم الوظيفي، الاسم الكامل، الرتبة، الشهادة، الراتب الاسمي، المخصصات، الاستقطاعات، صافي الراتب؛ اقرأ العنوان كما مكتوب.
- بعض الكشوفات (مثل قوائم الرواتب) كل شخص بيها «بلوك» من عدة أسطر بين خطين أعرض: رقم التسلسل (ت) والرقم الإحصائي بأول سطر، والاسم بسطر، و«الرقم الوظيفي» بآخر سطر من نفس البلوك (تحته كلمة صغيرة «الرقم الوظيفي»). كل بلوك = صف واحد بالنتيجة، والرقم الوظيفي يرجع لنفس الشخص الي فوقه بالبلوك، مو للشخص الي بعده حتى لو أقرب لرقمه الإحصائي. الكلمات الصغيرة تحت الأرقام (اسم المصرف، «الرقم الوظيفي»، «الملاحظات») عناوين مو قيم.
- الرتب العسكرية تُكتب مثل: ن ض/6، ن ض/ممتازة، ر ع، ن ع، عريف، نائب عريف، جندي؛ انقلها كما هي.
- الأرقام اكتبها بالأرقام الإنجليزية 0-9 وبدون فواصل آلاف، وبدون تقريب.
- إذا خلية فارغة اكتبها "".
- إذا كلمة غير واضحة اكتبها كما تبين وحط بعدها (؟).
- رتب الأعمدة مثل ما بالصورة من اليمين لليسار إذا الجدول عربي (العمود الأول = أقصى اليمين).
''';

/// يقرأ جدول من صورة (كشف، ورقة راتب، قائمة...).
/// [onlyFields] إذا تريد أعمدة معينة بس (مثل الرقم الإحصائي والرتبة والاسم).
/// [verifyPass] = قراءة ثانية للتحقق (دقة أعلى وطريقة قراءة مختلفة: صف صف وخلية خلية).
Future<List<List<String>>> extractTableFromImage(GroqClient ai, Uint8List image,
    {List<String> onlyFields = const [], bool verifyPass = false}) async {
  final only = onlyFields.isEmpty
      ? 'استخرج كل الأعمدة.'
      : 'استخرج بس هذي الأعمدة وبهذا الترتيب: ${onlyFields.join('، ')}.';
  final how = verifyPass
      ? 'اقرأ الجدول صفاً صفاً من الأعلى للأسفل، وكل صف خلية خلية، وتأكد أن كل قيمة بنفس صف رقمها الإحصائي. إذا كل شخص بعدة أسطر: الرقم الوظيفي بآخر سطر من بلوكه يرجع إله.'
      : 'اقرأ الجدول بهذي الصورة بدقة تامة.';
  final j = await ai.askJson(
    '$how $only\n$_tableRules\n'
    'أرجع JSON بالشكل: {"headers": ["..."], "rows": [["...", "..."]]}',
    images: [prepareImage(image, maxSide: verifyPass ? 2400 : 1800)],
    system: 'أنت قارئ مستندات دقيق جداً. ترجع JSON فقط.',
  );
  return _rowsFromJson(j);
}

/// يفهم الورقة قبل قراءة الجدول: عنوانها، المكتوب بيها (ملاحظات أو طلب مثل "يرجى تصحيح الرتب")،
/// أعمدة الجدول، والحقول الي الورقة تطلب تصحيحها إذا مذكورة.
Future<({String title, String notes, List<String> columns, List<String> requested})> describePaper(
    GroqClient ai, Uint8List image) async {
  final j = await ai.askJson(
    'هاي صورة ورقة رسمية بيها جدول (كشف أسماء أو قائمة). اقرأها وأرجع:\n'
    '- title: عنوان الورقة كما مكتوب (أو فارغ)\n'
    '- notes: أي كلام مكتوب خارج الجدول (ملاحظات، طلب، توجيه، تاريخ، جهة) حرفياً ومختصر، أو فارغ\n'
    '- columns: عناوين أعمدة الجدول بالترتيب من اليمين لليسار كما مكتوبة (العنوان ممكن يكون على سطرين، اجمعه)\n'
    '- requested: إذا الورقة تطلب تصحيح أو تحديث حقول معينة (مثل "تصحيح الرتب" أو "تحديث العناوين") اكتب أسماء هذي الحقول كما بعناوين الأعمدة، وإلا قائمة فارغة\n'
    'لا تخترع شي مو مكتوب. أرجع JSON: {"title": "", "notes": "", "columns": [], "requested": []}',
    images: [prepareImage(image)],
    system: 'أنت قارئ مستندات دقيق جداً. ترجع JSON فقط.',
  );
  List<String> list(Object? v) => [for (final x in (v as List? ?? const [])) '$x'.trim()]..removeWhere((e) => e.isEmpty);
  String str(Object? v) => v == null || '$v' == 'null' ? '' : '$v'.trim();
  return (title: str(j['title']), notes: str(j['notes']), columns: list(j['columns']), requested: list(j['requested']));
}

/// "يسوي مثله": يفهم شكل جدول أو نموذج من صورة ويرجع هيكله + محتواه
/// حتى نبني ملف وورد أو إكسل بنفس الأعمدة والترتيب.
Future<({String title, List<List<String>> rows})> replicateFromImage(GroqClient ai, Uint8List image) async {
  final j = await ai.askJson(
    'هاي صورة لنموذج أو جدول. أريد أسوي ملف بنفس الشكل بالضبط.\n'
    'استخرج: العنوان (إذا موجود)، وأسماء الأعمدة بنفس الترتيب، وكل الصفوف بنفس محتواها.\n$_tableRules\n'
    'أرجع JSON: {"title": "...", "headers": ["..."], "rows": [["..."]]}',
    images: [prepareImage(image)],
    system: 'أنت قارئ مستندات دقيق جداً. ترجع JSON فقط.',
  );
  return (title: '${j['title'] ?? ''}'.trim(), rows: _rowsFromJson(j));
}

/// يفهم أمر مكتوب للمدقق، مثل: "خذ الرقم الإحصائي والرتبة والاسم من المرجع وطبقها على كل الملفات".
/// يرجع الحقول الموحدة المطلوبة (stat, rank, name...) وحقل المطابقة إذا ذكره.
Future<({Set<String> fields, String? key, bool spelling})> parseCheckerCommand(
    GroqClient ai, String command, List<String> availableFields) async {
  final options = [for (final f in availableFields) '$f = ${fieldLabel(f)}'].join('\n');
  final j = await ai.askJson(
    'المستخدم يدقق ملفات على ملف مرجعي ويريد يصحح حقول. أمره:\n"$command"\n\n'
    'الحقول المتاحة (الرمز = الاسم):\n$options\n\n'
    'أرجع JSON: {"fields": ["رموز الحقول الي يريد يصححها من المرجع"], '
    '"key": "رمز الحقل الي يطابق عليه إذا ذكره وإلا null", '
    '"spelling": true إذا يريد تصحيح كتابة الأسماء حسب المرجع وإلا false}. '
    'استخدم الرموز المتاحة بس.',
    system: 'ترجع JSON فقط.',
  );
  final fields = {
    for (final f in (j['fields'] as List? ?? const [])) '$f',
  }.where(availableFields.contains).toSet();
  final key = j['key'] is String && availableFields.contains(j['key']) ? j['key'] as String : null;
  return (fields: fields, key: key, spelling: j['spelling'] != false);
}

/// ترجمة نص (عربي ↔ إنجليزي). [toArabic]=null يعني يكتشف تلقائياً.
Future<String> translateText(GroqClient ai, String text, {bool? toArabic}) async {
  final target = toArabic == null
      ? 'إذا النص عربي ترجمه للإنجليزي، وإذا إنجليزي ترجمه للعربي الفصيح'
      : (toArabic ? 'ترجمه للعربي الفصيح' : 'ترجمه للإنجليزي');
  return ai.ask(
    '$target. حافظ على الأسطر والترقيم والأرقام والأسماء العلم كما هي. أرجع الترجمة بس بدون أي شرح.\n\n$text',
    system: 'أنت مترجم محترف دقيق.',
    temperature: 0.2,
  );
}

/// قراءة كل النص من صورة (OCR) بالترتيب.
Future<String> readTextFromImage(GroqClient ai, Uint8List image, {int maxSide = 1800}) => ai.ask(
      'اقرأ كل النص الموجود بالصورة حرفياً وبنفس ترتيب الأسطر. لا تضيف أي شرح.\n'
      '- إذا بالصورة جدول: اكتبه جدول بخطوط | (سطر لكل صف، وكل خلية بمكانها، والخلية الفارغة فارغة)، '
      'والنص الملفوف داخل الخلية على أكثر من سطر اجمعه بنفس الخلية.\n'
      '- انتبه للنقاط بالحروف (ض/ص، ظ/ط، ث/ت/ن، ذ/د، ز/ر، غ/ع، ق/ف، ج/ح/خ). الرتب العسكرية مثل: ن ض/6، ر ع، نائب عريف؛ انقلها كما هي.\n'
      '- لا تستبدل اسماً أو لقباً باسم مشهور يشبهه، والأرقام كما مكتوبة.\n'
      '- انقل الياء (ي) والألف المقصورة (ى) والتاء المربوطة (ة) والهاء (ه) مثل ما مكتوبة بالضبط (مثلاً «سري» تبقى «سري» مو «سرى»).\n'
      '- الخلايا المدموجة بالجدول: اكتب الكلام بأول خلية واترك الباقي فارغ. لا تكتب ** ولا # ولا أي تنسيق ماركداون إلا ** حول السطر الغامق كله.\n'
      '- كل صف بالجدول سطر واحد |...|: الكلام الي على عدة أسطر بالخلية ورقمه (الدرجة المكتوبة بنص ارتفاع الخلية) بنفس السطر، لا تكتب الرقم بصف لحاله.',
      images: [prepareImage(image, maxSide: maxSide)],
      system: 'أنت قارئ نصوص دقيق جداً.',
    );

/// تدقيق ثاني لقراءة صفحة فيها جدول: نفس الصورة ويه القراءة الأولى، والذكاء يقارن بند بند
/// (خصوصاً كل درجة ويه بندها بنفس الارتفاع، والأعمدة بترتيبها) ويرجع الصفحة مصححة بنفس الشكل.
Future<String> verifyTextFromImage(GroqClient ai, Uint8List image, String firstRead, {int maxSide = 1800}) => ai.ask(
      'هذي قراءة أولى لصفحة الصورة. قارنها بالصورة سطر سطر وصحّح أي خطأ، وأرجع الصفحة كاملة بنفس الشكل '
      '(النص سطور عادية، والجداول بخطوط |، بلا شرح):\n'
      '- كل بند بالجدول صف واحد |...| حتى لو كلامه على عدة أسطر، ودرجته (الرقم المقابل إله بنفس الارتفاع، غالباً بنص الخلية) بنفس صفه وبعموده الصحيح.\n'
      '- الأعمدة بنفس عددها وترتيبها بالصورة (من اليمين لليسار)، والخلية الفارغة تبقى فارغة.\n'
      '- الحروف والأرقام والأسماء كما مكتوبة بالضبط (ي/ى، ة/ه).\n\n'
      'القراءة الأولى:\n$firstRead',
      images: [prepareImage(image, maxSide: maxSide)],
      system: 'أنت مدقق دقيق جداً لقراءة الجداول من الصور.',
    );

/// تدقيق ثاني للجداول بصفحة: كل بند (أولاً، ثانياً، (١)، (أ)، أ. …) ورقمه بعمود الدرجة، بالترتيب.
/// سؤال مركّز على ربط البند بدرجته بس (الدرجة تكون بنص ارتفاع خلية البند).
Future<List<(String, String)>> readItemGrades(GroqClient ai, Uint8List image, {int maxSide = 2600}) async {
  final j = await ai.askJson(
    'بهاي الصفحة جدول بيه بنود (تبدي بـ: أ. ب. ج. أو أولا ثانيا ثالثا… أو (١) (٢)… أو (أ) (ب)…) وعمود درجة.\n'
    'لكل بند بالجدول من فوك لجوه، اكتب علامته كما هي مكتوبة وأول كلمتين من كلامه، والرقم المكتوب بعمود الدرجة المخصصة بنفس صفه.\n'
    '- صف البند = المسافة بين الخطين الأفقيين الي فوكه وجوه؛ الرقم يكون بنص ارتفاع هالصف حتى لو كلام البند عدة أسطر.\n'
    '- إذا البند ما إله رقم اكتب "". لا تخمّن ولا تجمع.\n'
    'أرجع JSON: {"items": [{"marker": "رابعا", "start": "سياق الحركة", "grade": "١٠"}]}',
    images: [prepareImage(image, maxSide: maxSide)],
    system: 'أنت قارئ جداول دقيق جداً. ترجع JSON فقط.',
  );
  return [
    for (final x in (j['items'] as List? ?? const []))
      if (x is Map) ('${_markerDot('${x['marker'] ?? ''}')} ${x['start'] ?? ''}'.trim(), '${x['grade'] ?? ''}'.trim()),
  ];
}

/// علامة البند تنتهي بنقطة («رابعا» ← «رابعا.»، «أ» ← «أ.»)، و«(١)» تبقى.
String _markerDot(String m) {
  final s = m.trim();
  return s.isEmpty || RegExp(r'[.\-):]$').hasMatch(s) ? s : '$s.';
}

/// يقرا النص من صورة ويترجمه (عربي ↔ إنجليزي) بنفس ترتيب الأسطر.
Future<String> translateImageText(GroqClient ai, Uint8List image, {bool? toArabic}) => ai.ask(
      '${toArabic == null ? 'اقرأ كل النص بالصورة؛ إذا عربي ترجمه للإنجليزي وإذا إنجليزي ترجمه للعربي الفصيح' : toArabic ? 'اقرأ كل النص بالصورة وترجمه للعربي الفصيح' : 'Read all the text in the image and translate it into English'}. '
      'حافظ على ترتيب الأسطر والعناوين والقوائم والأرقام. أرجع الترجمة بس بدون شرح.',
      images: [prepareImage(image)],
      system: 'أنت مترجم دقيق يقرأ الصور.',
      temperature: 0.2,
    );
