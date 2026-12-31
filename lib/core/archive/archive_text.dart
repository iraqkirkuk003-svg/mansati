/// أدوات نص الأرشفة: الأرقام بين الخطوط المائلة من اليمين لليسار، التاريخ الموحد، مقارنة الأسماء.
library;

import 'dart:math' as math;

const _rlm = '\u200F';

/// أكبر رقم يُحتمل أن يكون مفتاح قسم (أول رقم من يمين رقم الإضبارة).
const maxSectionKey = 30;

/// أرقام هندية ← إنجليزية (للمقارنة والحساب بس؛ العرض يبقى مثل ما تختاره الإعدادات).
String westernDigits(String s) => s.replaceAllMapped(RegExp('[\u0660-\u0669\u06F0-\u06F9]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      return String.fromCharCode(0x30 + (c >= 0x06F0 ? c - 0x06F0 : c - 0x0660));
    });

/// رقم مثل «٤٥/٢» (الجزء الأول = الملاصق لكلمة العدد، يعني الأيمن بالورقة).
/// الشاشات والإكسل تعرض الأرقام بين الخطوط المائلة من اليسار فتنقلب لـ «٢/٤٥»؛
/// نحط علامة اتجاه يمين حول كل خط مائل حتى يبين مثل الورقة بالضبط.
String rtlNumber(String s) {
  final clean = s.replaceAll(_rlm, '');
  if (!clean.contains('/')) return clean;
  return clean.split('/').map((p) => p.trim()).join('$_rlm/$_rlm');
}

/// شكل الأرقام في شاشات الأرشفة: 123 (الأصل) أو ١٢٣. اختيار المستخدم يُحفظ في الأرشيف (`numerals`).
bool screenIndic = false;

/// الأرقام بالشكل المختار للشاشات.
String screenDigits(String s) => screenIndic ? indicDigits(s) : westernDigits(s);

/// رقم للعرض بالشاشات بالشكل المختار وبترتيب الورقة. النماذج والملفات تبقى على [rtlNumber] و[indicDigits].
String showNumber(String s) => rtlNumber(screenDigits(s));

/// أرقام عربية (هندية) ٠١٢…٩ مثل الوورد والكتب الرسمية.
String indicDigits(String s) => s.replaceAllMapped(RegExp('[0-9\u06F0-\u06F9]'), (m) {
      final c = m[0]!.codeUnitAt(0);
      return String.fromCharCode(0x0660 + (c >= 0x06F0 ? c - 0x06F0 : c - 0x30));
    });

/// رقم الاضبارة بس (أرقام وشرطات) إذا انكتب ويا اسمها مثل «نقل وتعيين الضباط ١/٢/١».
String folderNumberOnly(String number) {
  final p = number.replaceAll(_rlm, '').replaceAll(RegExp(r'\s*/\s*'), '/').trim();
  if (!RegExp(r'[\u0621-\u064A]').hasMatch(p)) return p;
  final ms = RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]+(?:/[0-9\u0660-\u0669\u06F0-\u06F9]+)*').allMatches(p).toList();
  return ms.isEmpty ? p : ms.last[0]!;
}

/// اسم الاضبارة بدون رقمها إذا انكتب وياه بالآخر (حتى ما يتكرر ويا «(الرقم)»).
String stripNumberFromName(String name, String number) {
  final n = name.replaceAll(_rlm, '').replaceAll(RegExp(r'\s*/\s*'), '/').trim();
  final num = westernDigits(folderNumberOnly(number));
  if (num.isEmpty) return name.trim();
  final body = n.replaceAll(RegExp(r'[\s)）]+$'), '');
  if (!westernDigits(body).endsWith(num)) return name.trim();
  final cut = body.substring(0, body.length - num.length).replaceAll(RegExp(r'[\s(（\-–]+$'), '').trim();
  return cut.isEmpty ? name.trim() : cut;
}

/// يشيل علامات الاتجاه (للحفظ والمقارنة).
String plainNumber(String s) => s.replaceAll(_rlm, '').replaceAll(RegExp(r'\s*/\s*'), '/').trim();

/// مفتاح مقارنة رقم (بدون فراغات، أرقام إنجليزية): «٤٥ / ٢» = «45/2».
String numberKey(String s) => westernDigits(plainNumber(s)).replaceAll(RegExp(r'\s'), '');

/// يقرا «العدد» بترتيب الورقة (من اليمين): الأجزاء الأولى = رقم الاضبارة، والأخير = رقم الوثيقة.
/// [fileParts] = كم جزء برقم الاضبارة (مثلاً «٤٥/٢» = جزئين). الشرطات (----) بين الرقمين تنشال.
({String fileRef, String docNumber}) splitIssueNumber(String s, {int fileParts = 2, Iterable<String> folders = const []}) {
  final parts = issueParts(s);
  // أرقام الاضابير تختلف بعدد أجزائها (1/1، 1/2/1، 1/47): الأطول الي يطابق اضبارة موجودة يغلب
  for (var k = parts.length - 1; k >= 1; k--) {
    final m = matchFolderNumber(parts.take(k).join('/'), folders);
    if (m != null) return (fileRef: m, docNumber: parts.skip(k).join('/'));
  }
  if (parts.isEmpty) return (fileRef: '', docNumber: '');
  if (parts.length <= fileParts) return (fileRef: parts.join('/'), docNumber: '');
  return (fileRef: parts.take(fileParts).join('/'), docNumber: parts.skip(fileParts).join('/'));
}

/// أجزاء رقم مكتوب بين خطوط مائلة بترتيب الورقة (بدون «العدد» والشرطات).
List<String> issueParts(String s) => plainNumber(s)
    .replaceAll(RegExp(r'^[\sالعدد:/]*'), '')
    .split('/')
    .map((p) => p.replaceAll(RegExp(r'[-–_.ـ\s]+'), ''))
    .where((p) => p.isNotEmpty)
    .toList();

/// رقم اضبارة موجود يطابق [ref]، أو null. المطابق بالضبط يغلب دائماً.
/// المعكوس (رقم انكتب من اليسار) يُقبل بس إذا طرف منه أكبر من مفاتيح الأقسام: «2/45» هي «45/2»، أما «1/2» و«2/1»
/// فإضبارتان مختلفتان لقسمين مختلفين (أول رقم من اليمين مفتاح القسم) وما تنخلط وحدة بالثانية.
String? matchFolderNumber(String ref, Iterable<String> folders) {
  final k = numberKey(ref);
  if (k.isEmpty) return null;
  for (final f in folders) {
    if (numberKey(f) == k) return f;
  }
  final p = k.split('/');
  if (p.length < 2 || math.max(int.tryParse(p.first) ?? 0, int.tryParse(p.last) ?? 0) <= maxSectionKey) return null;
  final rev = p.reversed.join('/');
  for (final f in folders) {
    if (numberKey(f) == rev) return f;
  }
  return null;
}

/// أسماء الأشهر ورموزها بالكتب الرسمية: «٥ / ك١ / ٢٠٢٦» = كانون الأول (جان ينفهم شهر ١).
String _monthNumbers(String t) {
  var x = t.replaceAll('ـ', '').replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ى', 'ي');
  const names = {
    'كانون الاول': 12, 'كانون الثاني': 1, 'تشرين الاول': 10, 'تشرين الثاني': 11, //
    'شباط': 2, 'اذار': 3, 'نيسان': 4, 'مايس': 5, 'ايار': 5, 'حزيران': 6, 'تموز': 7, 'ايلول': 9,
  };
  for (final e in names.entries) {
    x = x.replaceAll(e.key, ' ${e.value} ');
  }
  x = x.replaceAllMapped(RegExp(r'(?<![\u0621-\u064A])(ك|ت)\s*([12])(?!\d)'), (m) => ' ${m[1] == 'ك' ? (m[2] == '1' ? 12 : 1) : (m[2] == '1' ? 10 : 11)} ');
  return x.replaceAll(RegExp(r'(?<![\u0621-\u064A])اب(?![\u0621-\u064A])'), ' 8 ');
}

/// تاريخ موحد «سنة/شهر/يوم» (2026/12/22) من أي شكل شائع:
/// ٢٠٢٦/١٢/٢٢، 22/12/2026، 22-12-2026، 2026.12.22. يرجع '' إذا ما ينفهم.
String normalizeDate(String s) {
  final t = _monthNumbers(westernDigits(s.replaceAll(_rlm, '')));
  final nums = RegExp(r'\d+').allMatches(t).map((m) => int.parse(m[0]!)).toList();
  if (nums.length < 3) return '';
  int y, m, d;
  if (nums[0] > 31) {
    (y, m, d) = (nums[0], nums[1], nums[2]);
  } else if (nums[2] > 31) {
    (y, m, d) = (nums[2], nums[1], nums[0]);
  } else {
    return '';
  }
  if (y < 100) y += 2000;
  if (m < 1 || m > 12 || d < 1 || d > 31 || y < 1950 || y > 2100) return '';
  return '$y/${m.toString().padLeft(2, '0')}/${d.toString().padLeft(2, '0')}';
}

/// يوم موجود في التقويم («2027/02/31» قراءة أو كتابة غلط).
bool isRealDate(String date) {
  final p = normalizeDate(date).split('/');
  return p.length == 3 && DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2])).month == int.parse(p[1]);
}

/// توحيد الكتابة العربية للمقارنة (أ إ آ = ا، ة = ه، ى = ي، بدون تطويل وحركات وفراغات زايدة).
String arabicKey(String s) => westernDigits(s)
    .replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '')
    .replaceAll(RegExp('[أإآٱ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'[()\[\]«»"،,.]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// اسم إضبارة أُنشئت برقمها فقط؛ يسمّيها المستخدم متى شاء فتتغير في كل النماذج.
const unnamedFolder = 'غير مسماة';

/// إضبارة بلا اسم حقيقي: «غير مسماة»، أو انكتب رقمها مكان الاسم («٣/١»).
bool isUnnamedFolder(String name) => name.trim() == unnamedFolder || !RegExp(r'[\u0621-\u064Aa-zA-Z]').hasMatch(name);

/// سبب رفض اسم إضبارة، أو null إذا يصلح.
String? folderNameProblem(String name) => name.trim().isEmpty
    ? 'اكتب اسم الإضبارة'
    : isUnnamedFolder(name)
        ? 'هذا رقم وليس اسماً: اكتب اسم الإضبارة'
        : null;

/// اسم آمن لمجلد/ملف (الخط المائل يصير شرطة).
String safeName(String s) {
  var t = s.replaceAll(_rlm, '').replaceAll(RegExp(r'[/\\]'), '-').replaceAll(RegExp(r'[:*?"<>|\x00-\x1F]'), '').trim();
  // اسم طويل جداً: مسار الويندوز إله حد (يتقص بدون ما ينقطع حرف عربي من النص)
  if (t.runes.length > 100) t = String.fromCharCodes(t.runes.take(100)).trim();
  // الويندوز يشيل النقطة والمسافة من آخر الاسم (المجلد يصير بغير اسم): تنشال من هنا حتى الاسم نفسه بكل جهاز
  t = t.replaceAll(RegExp(r'[. ]+$'), '');
  if (t.isEmpty) return 'بدون اسم';
  // أسماء محجوزة بالويندوز (CON، NUL، COM1…) ما ينسوى بيها ملف
  final reserved = RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\..*)?$', caseSensitive: false).firstMatch(t);
  if (reserved != null) t = '${reserved[1]}_${reserved[2] ?? ''}';
  return t;
}


/// يقسّم صفحات مختارة لوثائق: كل صفحة «أساسية» تبدي وثيقة جديدة، والمرفق ينضاف للوثيقة الي قبله.
/// الأولى دائماً أساسية.
List<List<T>> groupPages<T>(List<T> pages, List<bool> isMain) {
  final out = <List<T>>[];
  for (var i = 0; i < pages.length; i++) {
    if (out.isEmpty || (i < isMain.length && isMain[i])) {
      out.add([pages[i]]);
    } else {
      out.last.add(pages[i]);
    }
  }
  return out;
}

/// يقرا قائمة «المرفقات» من نص الكتاب الأصلي: يلكى عنوان «المرفقات/المرافقات» والبنود بعده
/// مثل «(١) براءة ذمة.» ← ['براءة ذمة']. يرجع null إذا الكتاب ما بيه قسم مرفقات،
/// و[] إذا مكتوب «لا يوجد/بلا». العنوان لازم يكون بسطر لحاله حتى ما ينخلط ويه كلام الكتاب.
List<String>? parseAttachmentList(String text) {
  final lines = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();
  int? head;
  for (var i = 0; i < lines.length; i++) {
    final k = arabicKey(lines[i]).replaceAll(RegExp(r'[\s:/\-_.]'), '');
    if (RegExp(r'^(ال)?(مرفقات|مرافقات|مرفق|المرفق)$').hasMatch(k)) {
      head = i;
      break;
    }
  }
  if (head == null) return null;
  final out = <String>[];
  // البند: رقم بين قوسين بأي مكان (القراءة أحياناً تقلب القوسين «)١(»)، أو رقم بأول السطر بعده - أو .
  final bracketed = RegExp(r'[\(\)\[\]]\s*([0-9]+)\s*[\(\)\[\]]');
  final leading = RegExp(r'^([0-9]+)\s*[-–.)]\s*');
  for (var i = head + 1; i < lines.length && i <= head + 12; i++) {
    final l = westernDigits(lines[i]).replaceAll('ـ', '').replaceAll(RegExp('[\u200E\u200F]'), '').trim();
    if (l.isEmpty) {
      if (out.isEmpty) continue;
      break;
    }
    final k = arabicKey(l);
    if (out.isEmpty && RegExp(r'^(لا يوجد|لايوجد|بلا|لا شيء|لاشيء)').hasMatch(k)) return const [];
    // بعد أول بند: رقم انقرى غلط بين قوسين («(؟)» بدل «(٢)») يبقى بند
    final m = bracketed.firstMatch(l) ?? leading.firstMatch(l) ?? (out.isEmpty ? null : RegExp(r'^[\(\)\[\]]\s*\S\s*[\(\)\[\]]').firstMatch(l));
    if (m == null) break;
    final name = l.replaceFirst(m[0]!, ' ').replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[\s.،\-]+|[\s.،\-]+$'), '').trim();
    out.add(name);
  }
  return out;
}

/// مفتاح مقارنة مضغوط (بدون فراغات وعلامات): «ف مش٢ ل مش٣٧» = «ف/مش2 ل/مش37».
String compactKey(String s) => arabicKey(s).replaceAll(RegExp(r'[\s/\\:\-_.()]'), '');

/// السطر بعد «إلى/» بالكتاب (الجهة المرسل إليها)، أو ''.
String addresseeOf(String text) {
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final k = arabicKey(line);
    final m = RegExp(r'^(الي|الى)\s*[/:]\s*(.+)$').firstMatch(k);
    if (m != null) return m[2]!.trim();
  }
  return '';
}

/// أسطر «نسخة إلى» (الجهات الي تنرسلها نسخة).
List<String> copyListOf(String text) {
  final lines = text.split(RegExp(r'\r?\n'));
  final out = <String>[];
  var on = false;
  for (final line in lines) {
    final k = arabicKey(line);
    if (!on) {
      if (RegExp(r'^نسخه\s*(الي|الى)').hasMatch(k)) {
        on = true;
        final rest = k.replaceFirst(RegExp(r'^نسخه\s*(الي|الى)\s*[/:]?'), '').trim();
        if (rest.isNotEmpty) out.add(rest);
      }
      continue;
    }
    if (k.isEmpty) continue;
    out.add(k);
  }
  return out;
}

/// هل [text] (إلى/ أو نسخة إلى) يذكر وحدتي بأي اسم أو اختصار من [names].
bool mentionsUnit(String text, Iterable<String> names) {
  final t = compactKey(text);
  if (t.isEmpty) return false;
  for (final n in names) {
    final k = compactKey(n);
    if (k.length >= 3 && t.contains(k)) return true;
  }
  return false;
}

/// الترويسة: الأسطر قبل «إلى/» (فيها اسم الجهة الي أنشأت الكتاب).
String headerOf(String text) {
  final out = <String>[];
  for (final line in text.split(RegExp(r'\r?\n'))) {
    if (RegExp(r'^(الي|الى)\s*[/:]').hasMatch(arabicKey(line))) break;
    out.add(line);
  }
  return out.join('\n');
}

/// أي صفحة هي الكتاب الأصلي بين صفحات وثيقة وحدة:
/// - **وارد:** الي «إلى/» بيه وحدتي (أقوى دليل)، أو «نسخة إلى» بيها وحدتي.
/// - **صادر:** الي ترويسته وحدتي، والكتاب الموجّه إلنا (إلى/ وحدتي) يكون مرفق مو أصل.
/// وبعدها الي بيه «العدد» و«المرفقات». يرجع 0 إذا ما بيه دليل (الترتيب يبقى مثل ما انضاف).
int pickOriginal(List<String> texts, Iterable<String> ownNames, {bool outgoing = false}) {
  var best = 0, bestScore = 0;
  for (var i = 0; i < texts.length; i++) {
    final t = texts[i];
    final toUs = mentionsUnit(addresseeOf(t), ownNames);
    final copyUs = copyListOf(t).any((c) => mentionsUnit(c, ownNames));
    final fromUs = mentionsUnit(headerOf(t), ownNames);
    var score = 0;
    if (outgoing) {
      if (fromUs) score += 4;
      if (toUs) score -= 3;
    } else {
      if (toUs) score += 4;
      if (copyUs) score += 2;
    }
    if (hasIssueLine(t)) score += 1;
    if (parseAttachmentList(t)?.isNotEmpty == true) score += 1;
    if (score > bestScore) {
      best = i;
      bestScore = score;
    }
  }
  return best;
}

/// صفحة تبين كتاب (بيها «إلى/» أو «العدد» أو «المرفقات»)، مو مرفق مثل كشف أو قائمة.
bool looksLikeLetter(String text) => addresseeOf(text).isNotEmpty || hasIssueLine(text) || parseAttachmentList(text) != null;

/// سطر يبدي بـ«العدد» (رقم الكتاب).
bool hasIssueLine(String text) => text.split(RegExp(r'\r?\n')).any((l) => arabicKey(l).startsWith('العدد'));

/// اقتراح تقسيم صفحات لوثائق من نصوصها: الكتب أصول، وكل كتاب ياخذ عدد مرفقاته المكتوب
/// (أو الصفحات غير الكتب الي جنبه إذا ما مكتوب عدد). يرجع مجموعات أرقام الصفحات (الأصل أول)،
/// أو null إذا ما بيه أي كتاب واضح (حتى ما يخمن).
List<List<int>>? suggestGroups(List<String> texts, Iterable<String> ownNames, {bool outgoing = false}) {
  final letters = <int>[for (var i = 0; i < texts.length; i++) if (looksLikeLetter(texts[i])) i];
  if (letters.isEmpty) return null;
  // كتاب موجّه إلنا داخل صادر = مرفق (رسالتهم الي نرد عليها)، إلا إذا هو الكتاب الوحيد
  if (outgoing && letters.length > 1) {
    final ours = [for (final i in letters) if (!mentionsUnit(addresseeOf(texts[i]), ownNames)) i];
    if (ours.isNotEmpty) letters.retainWhere(ours.contains);
  }
  final need = {for (final i in letters) i: parseAttachmentList(texts[i])?.length};
  final groups = {for (final i in letters) i: <int>[i]};
  final rest = [for (var i = 0; i < texts.length; i++) if (!letters.contains(i)) i];
  for (final p in rest) {
    // أقرب كتاب قبله بعده مكان، والا أقرب كتاب بعده بعده مكان، والا أقرب كتاب
    // أول شي الكتاب الي يذكر مرفقات وباقي إله (قبله ثم بعده)، والا أقرب كتاب قبله، والا بعده
    bool room(int l) => groups[l]!.length - 1 < (need[l] ?? 0);
    final before = letters.where((l) => l < p && room(l)).toList();
    final after = letters.where((l) => l > p && room(l)).toList();
    final prev = letters.where((l) => l < p).toList();
    final target = before.isNotEmpty
        ? before.last
        : after.isNotEmpty
            ? after.first
            : prev.isNotEmpty
                ? prev.last
                : letters.first;
    groups[target]!.add(p);
  }
  final keys = groups.keys.toList()..sort();
  return [for (final k in keys) groups[k]!];
}

