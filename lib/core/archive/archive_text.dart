/// أدوات نص الأرشفة: الأرقام بين الخطوط المائلة من اليمين لليسار، التاريخ الموحد، مقارنة الأسماء.
library;

const _rlm = '\u200F';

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

/// رقم اضبارة موجود يطابق [ref] (بنفس الترتيب أو معكوس، لأن الأرقام تنكتب أحياناً من اليسار)، أو null.
String? matchFolderNumber(String ref, Iterable<String> folders) {
  final k = numberKey(ref);
  if (k.isEmpty) return null;
  final rev = k.split('/').reversed.join('/');
  for (final f in folders) {
    final fk = numberKey(f);
    if (fk == k || fk == rev) return f;
  }
  return null;
}

/// تاريخ موحد «سنة/شهر/يوم» (2026/12/22) من أي شكل شائع:
/// ٢٠٢٦/١٢/٢٢، 22/12/2026، 22-12-2026، 2026.12.22. يرجع '' إذا ما ينفهم.
String normalizeDate(String s) {
  final t = westernDigits(s.replaceAll(_rlm, ''));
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

/// توحيد الكتابة العربية للمقارنة (أ إ آ = ا، ة = ه، ى = ي، بدون تطويل وحركات وفراغات زايدة).
String arabicKey(String s) => westernDigits(s)
    .replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '')
    .replaceAll(RegExp('[أإآٱ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'[()\[\]«»"،,.]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// اسم آمن لمجلد/ملف (الخط المائل يصير شرطة).
String safeName(String s) {
  final t = s.replaceAll(_rlm, '').replaceAll(RegExp(r'[/\\]'), '-').replaceAll(RegExp(r'[:*?"<>|\x00-\x1F]'), '').trim();
  return t.isEmpty ? 'بدون اسم' : t;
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
    final l = westernDigits(lines[i]).replaceAll('ـ', '');
    if (l.isEmpty) {
      if (out.isEmpty) continue;
      break;
    }
    final k = arabicKey(l);
    if (out.isEmpty && RegExp(r'^(لا يوجد|لايوجد|بلا|لا شيء|لاشيء)').hasMatch(k)) return const [];
    final m = bracketed.firstMatch(l) ?? leading.firstMatch(l);
    if (m == null) break;
    final name = l.replaceFirst(m[0]!, ' ').replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[\s.،\-]+|[\s.،\-]+$'), '').trim();
    out.add(name);
  }
  return out;
}
