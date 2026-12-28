import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

/// ملف مختار: اسمه وقراءة محتواه (نفس الشي من نافذة الاختيار أو من الاختبارات).
class PickedFile {
  PickedFile(this.name, this._read);
  final String name;
  final Future<Uint8List> Function() _read;
  Future<Uint8List> readAsBytes() => _read();
}

/// الاختبارات بس: بدل نافذة اختيار الملفات، يرجع مسارات ملفات حقيقية حسب عنوان النافذة.
/// بالبرنامج تبقى null دايماً.
Future<List<String>?> Function(String title)? debugPickFiles;

/// نافذة اختيار ملفات (بالامتدادات المسموحة). إلغاء = قائمة فارغة.
Future<List<PickedFile>> pickFilesOf({required List<String> ext, required String title}) async {
  final o = debugPickFiles;
  if (o != null) {
    final l = await o(title) ?? const <String>[];
    return [for (final p in l) PickedFile(p.split(RegExp(r'[\\/]')).last, () => File(p).readAsBytes())];
  }
  final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ext, dialogTitle: title);
  return [for (final pf in picked) PickedFile(pf.name, () async => Uint8List.fromList(await pf.readAsBytes()))];
}

/// صور الكتاب ومرفقاته مرة وحدة: بالهاتف من معرض الصور (تأشير على كل صورة، بترتيب الاختيار:
/// أول وحدة = الأصل)، وبالحاسبة من نافذة الملفات (Ctrl لأكثر من وحدة). إلغاء = قائمة فارغة.
Future<List<PickedFile>> pickImagesOf({required String title}) async {
  final o = debugPickFiles;
  if (o != null) return pickFilesOf(ext: const [], title: title);
  if (Platform.isAndroid || Platform.isIOS) {
    final xs = await ImagePicker().pickMultiImage();
    return [for (final x in xs) PickedFile(x.name, x.readAsBytes)];
  }
  return pickFilesOf(ext: const ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'], title: title);
}
