import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/archive/archive_move.dart' show dirHasFiles;
import '../../core/archive/archive_transfer.dart' show archiveFolderName;
import 'archive_ctx.dart';
import 'device_folder.dart';

/// اختيار مسار المشروع على أي جهاز (أي مجلد أو قرص أو بطاقة ذاكرة). بالهاتف يحتاج إذن الوصول إلى الملفات.
/// يرجع المجلد نفسه إذا كان فارغاً أو فيه مشروع، وإلا مجلد «الأرشفة والترحيل» داخله (لا تُنثر ملفات المشروع بين ملفاتك).
/// [parent]: المجلد كما اختير، لأن المشروع يأخذ مجلداً باسمه داخله. null = ألغى أو المكان لا يسمح بالكتابة (ويُقال السبب).
Future<String?> pickProjectPlace(BuildContext context, {bool parent = false, String title = 'اختر مكان المشروع'}) async {
  void say(String m) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  final info = await DeviceFolder.info();
  if (info != null && !info.granted) {
    await DeviceFolder.request();
    say('اسمح لنيكسا بالوصول إلى الملفات من الشاشة التي فُتحت، ثم أعد الاختيار');
    return null;
  }
  final p = await FilePicker.getDirectoryPath(dialogTitle: title);
  if (p == null) return null;
  final why = await cannotWrite(p);
  if (why != null) {
    say(why);
    return null;
  }
  return parent ? p : await projectFolderIn(p);
}

/// سبب تعذّر الكتابة في [dir]، أو null.
Future<String?> cannotWrite(String dir) async {
  final f = File('$dir${Platform.pathSeparator}.nexa_${DateTime.now().microsecondsSinceEpoch}');
  try {
    await f.writeAsString('x', flush: true);
    await f.delete();
    return null;
  } catch (_) {
    return 'لا يسمح هذا المكان بالكتابة: اختر مجلداً آخر';
  }
}

Future<String> projectFolderIn(String dir) async {
  if (!await dirHasFiles(Directory(dir)) || await ArchiveCtx.hasArchive(dir)) return dir;
  final sep = Platform.pathSeparator, base = '${dir.endsWith(sep) ? dir.substring(0, dir.length - 1) : dir}$sep$archiveFolderName';
  for (var i = 1;; i++) {
    final at = i == 1 ? base : '$base ($i)';
    if (!await dirHasFiles(Directory(at)) || await ArchiveCtx.hasArchive(at)) return at;
  }
}

/// تنبيه لمكان قد يعرقل العمل، أو null.
String? placeNote(String path) => path.toLowerCase().contains('onedrive')
    ? 'هذا المكان داخل OneDrive: قد يقفل الملفات أثناء مزامنته. الأفضل مجلد على القرص نفسه، مثل D.'
    : null;
