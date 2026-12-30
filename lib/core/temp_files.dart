import 'dart:io';
import 'dart:typed_data';

/// حزم مؤقتة (نسخة احتياطية أو أرشيف جاهز للإرسال): بمجلد خاص، تُحذف بعد الاستعمال، وما بقي منها
/// (مشاركة إلى برنامج آخر، أو إغلاق مفاجئ) يُحذف عند الفتح التالي. فيها كل ملفات المستخدم فلا تبقى على الجهاز.
Directory sendDir() => Directory('${Directory.systemTemp.path}${Platform.pathSeparator}nexa_send');

int _seq = 0;

/// ملف مؤقت جديد باسم [name] (كل ملف بمجلد مستقل حتى يبقى اسمه كما هو).
Future<File> sendFileFor(String name) async {
  final d = Directory('${sendDir().path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_${_seq++}');
  await d.create(recursive: true);
  return File('${d.path}${Platform.pathSeparator}$name');
}

Future<File> writeSendFile(String name, Uint8List bytes) async => (await sendFileFor(name)).writeAsBytes(bytes, flush: true);

/// حذف ملف مؤقت ومجلده.
Future<void> dropSendFile(File? f) async {
  if (f == null || !f.path.startsWith(sendDir().path)) return;
  try {
    await f.parent.delete(recursive: true);
  } catch (_) {}
}

/// ينظف ما بقي من الحزم والملفات المؤقتة الأقدم من [age]. ملفات نيكسا فقط.
Future<int> cleanTempFiles({Duration age = const Duration(hours: 1), DateTime? now, List<Directory> also = const []}) async {
  final cut = (now ?? DateTime.now()).subtract(age);
  final ours = RegExp(r'^(nexa_(media|audio|rx|preview|ocr)|fill)[_A-Za-z0-9]*');
  var n = 0;
  Future<void> sweep(Directory d, bool Function(String) pick) async {
    try {
      if (!await d.exists()) return;
      await for (final e in d.list(followLinks: false)) {
        final name = e.path.split(Platform.pathSeparator).last;
        if (!pick(name)) continue;
        try {
          if ((await e.stat()).modified.isBefore(cut)) {
            await e.delete(recursive: true);
            n++;
          }
        } catch (_) {}
      }
    } catch (_) {}
  }

  await sweep(sendDir(), (_) => true);
  for (final d in {Directory.systemTemp.path, for (final x in also) x.path}) {
    await sweep(Directory(d), (x) => ours.hasMatch(x) && RegExp(r'^(nexa_|fill[A-Za-z0-9]{4,}$)').hasMatch(x));
  }
  return n;
}
