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
