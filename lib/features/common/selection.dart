import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/ar_text.dart';
import '../../core/errors.dart';
import '../archive/device_folder.dart';

/// التحديد المتعدد الموحّد بكل القوائم: زر «تحديد» بالشريط أو ضغطة مطوّلة، وبعدها الضغطة العادية تحدد/تشيل،
/// والشريط العلوي يبين العدد ويا «تحديد الكل» والأوامر.
class Selection<T> {
  final _ids = <T>{};
  bool _on = false;
  bool get active => _on || _ids.isNotEmpty;

  /// بدأ التحديد من الزر: لا شيء محدد بعد.
  void start() => _on = true;
  int get length => _ids.length;
  bool has(T id) => _ids.contains(id);
  void toggle(T id) => _ids.contains(id) ? _ids.remove(id) : _ids.add(id);
  void addAll(Iterable<T> ids) => _ids.addAll(ids);
  void clear() {
    _ids.clear();
    _on = false;
  }

  /// «تحديد الكل»، وإذا كان الكل محدداً يُلغى تحديده (ويبقى وضع التحديد).
  void all(Iterable<T> ids) {
    _on = true;
    ids.every(_ids.contains) ? _ids.removeAll(ids.toList()) : _ids.addAll(ids);
  }
  Set<T> get ids => {..._ids};
}

/// زر يبدأ التحديد المتعدد (ظاهر لمن لا يعرف الضغطة المطوّلة، وللماوس).
Widget selectButton(VoidCallback onPressed) => IconButton(key: const Key('sel_start'), tooltip: 'تحديد عدة عناصر أو الكل', icon: const Icon(Icons.checklist_rounded), onPressed: onPressed);

/// شريط التحديد (بدل العنوان) بعدد المحدد، والإلغاء، وتحديد الكل، والأوامر.
AppBar selectionBar({
  required BuildContext context,
  required int count,
  required VoidCallback onCancel,
  required VoidCallback onSelectAll,
  required List<Widget> actions,
}) =>
    AppBar(
      leading: IconButton(key: const Key('sel_cancel'), tooltip: 'إلغاء التحديد', icon: const Icon(Icons.close_rounded), onPressed: onCancel),
      title: Text(count == 0 ? 'اختر العناصر' : 'محدد $count'),
      actions: [
        IconButton(key: const Key('sel_all'), tooltip: 'تحديد الكل', icon: const Icon(Icons.select_all_rounded), onPressed: onSelectAll),
        // لا شيء محدد بعد: الأوامر باهتة
        if (count == 0) IgnorePointer(child: Opacity(opacity: 0.35, child: Row(mainAxisSize: MainAxisSize.min, children: actions))) else ...actions,
      ],
    );

/// تأكيد حذف عدة عناصر.
Future<bool> confirmDelete(BuildContext context, int n, {String what = 'من نيكسا', String note = ''}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف ${counted(n, 'عنصر', gen: true)} $what؟'),
        content: note.isEmpty ? null : Text(note),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('sel_delete_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    ) ==
    true;

/// مكان الزر الذي بدأ المشاركة (نافذة المشاركة تشير إليه في الشاشات الكبيرة)، أو null من داخل قائمة أو شبكة.
Rect? shareOrigin(BuildContext context) {
  final o = context.findRenderObject();
  return o is RenderBox && o.hasSize ? o.localToGlobal(Offset.zero) & o.size : null;
}

/// مشاركة عدة ملفات مرة وحدة.
Future<void> shareFiles(BuildContext context, List<(String name, String path)> files) async {
  final box = shareOrigin(context);
  try {
    await SharePlus.instance.share(ShareParams(
      files: [for (final f in files) XFile(f.$2)],
      fileNameOverrides: [for (final f in files) f.$1],
      sharePositionOrigin: box,
    ));
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت المشاركة: ${friendlyError(e)}')));
  }
}

/// اسم ما يتصادم ويه ملف موجود بالمجلد: «اسم (2).pdf».
String uniquePath(String dir, String name) {
  final sep = Platform.pathSeparator;
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
  var p = '$dir$sep$safe';
  final dot = safe.lastIndexOf('.');
  final base = dot > 0 ? safe.substring(0, dot) : safe;
  final ext = dot > 0 ? safe.substring(dot) : '';
  var n = 2;
  while (File(p).existsSync()) {
    p = '$dir$sep$base ($n)$ext';
    n++;
  }
  return p;
}

/// ينسخ الملفات لمجلد بالجهاز تختاره (نفس الأسماء، والمكرر «(2)»). يرجع عدد الي انحفظت، أو null إذا ألغيت.
/// بالهاتف يحتاج إذن «الوصول لكل الملفات» (نفس الأرشفة).
Future<int?> copyToDeviceFolder(BuildContext context, List<(String name, String path)> files) async {
  if (Platform.isAndroid) {
    final info = await DeviceFolder.info();
    if (info != null && !info.granted) {
      await DeviceFolder.request();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('اسمح لنيكسا بالوصول إلى الملفات من الشاشة التي فُتحت، ثم أعد «حفظ في الجهاز»')));
      }
      return null;
    }
  }
  final dir = await FilePicker.getDirectoryPath(dialogTitle: 'اختر المجلد');
  if (dir == null) return null;
  var n = 0;
  for (final f in files) {
    final src = File(f.$2);
    if (!await src.exists()) continue;
    await src.copy(uniquePath(dir, f.$1));
    n++;
  }
  return n;
}

/// يحفظ حزمة (نسخة احتياطية، أرشيف) في مكان يختاره المستخدم. الصغيرة بنافذة «حفظ باسم»،
/// والكبيرة تُنسخ مباشرة إلى مجلد يختاره بدون تحميلها بالذاكرة. إلغاء = false.
Future<bool> savePackage(BuildContext context, File f, {required String title}) async {
  final name = f.uri.pathSegments.last;
  if (await f.length() <= (96 << 20)) {
    return await FilePicker.saveFile(fileName: name, bytes: await f.readAsBytes(), dialogTitle: title) != null;
  }
  if (!context.mounted) return false;
  return (await copyToDeviceFolder(context, [(name, f.path)]) ?? 0) > 0;
}
