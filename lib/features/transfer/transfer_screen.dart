import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/transfer/lan.dart';
import '../common/pick.dart';

/// مجلد الاستلام بالجهاز: التنزيلات/منصتي - المستلمة (وإذا ما يسمح الجهاز، مجلد منصتي الخاص).
Future<Directory> receiveFolder() async {
  const name = 'منصتي - المستلمة';
  final tries = <Directory>[
    if (Platform.isAndroid) Directory('/storage/emulated/0/Download/$name'),
    if (!Platform.isAndroid) ...[
      if (await getDownloadsDirectory() case final d?) Directory('${d.path}${Platform.pathSeparator}$name'),
    ],
    if (Platform.isAndroid)
      if (await getExternalStorageDirectory() case final d?) Directory('${d.path}/$name'),
    Directory('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}$name'),
  ];
  for (final d in tries) {
    try {
      await d.create(recursive: true);
      final probe = File('${d.path}${Platform.pathSeparator}.mansati');
      await probe.writeAsString('ok');
      await probe.delete();
      return d;
    } catch (_) {}
  }
  return tries.last..createSync(recursive: true);
}

/// المزامنة والنقل بين الهاتف واللابتوب بالواي فاي.
class TransferScreen extends StatelessWidget {
  const TransferScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('النقل بالواي فاي'),
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.download_rounded), text: 'استقبال'),
            Tab(icon: Icon(Icons.upload_rounded), text: 'إرسال'),
          ]),
        ),
        body: const TabBarView(children: [_Receive(), _Send()]),
      ),
    );
  }
}

class _Receive extends StatefulWidget {
  const _Receive();
  @override
  State<_Receive> createState() => _ReceiveState();
}

class _ReceiveState extends State<_Receive> {
  LanReceiver? _rx;
  List<String> _ips = [];
  final _log = <String>[];
  String? _error;
  String? _dir;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final store = await FileStore.instance();
      final dir = await receiveFolder();
      final rx = LanReceiver(onFile: (name, bytes, path) async {
        // نسخة بالجهاز بنفس ترتيب المجلدات + نسخة بمنصتي (تنفتح بالقارئ)
        final rel = path ?? name;
        final f = File('${dir.path}/$rel'.replaceAll('/', Platform.pathSeparator));
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes, flush: true);
        await store.add(name, bytes);
        if (mounted) setState(() => _log.insert(0, '✅ $rel'));
      });
      await rx.start();
      final ips = await localAddresses();
      if (mounted) {
        setState(() {
          _rx = rx;
          _ips = ips;
          _dir = dir.path;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    _rx?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rx = _rx;
    if (_error != null) return Center(child: Text('ما گدرنا نشغل الاستقبال: $_error'));
    if (rx == null) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('خلي الجهازين على نفس الواي فاي، وبالجهاز الثاني افتح "إرسال" واكتب:', style: TextStyle(height: 1.7)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              const Text('العنوان'),
              for (final ip in _ips)
                SelectableText('$ip:${rx.port}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
              if (_ips.isEmpty) const Text('ما لگينا شبكة واي فاي'),
              const SizedBox(height: 12),
              const Text('الرمز'),
              SelectableText(rx.pin, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: 6)),
            ]),
          ),
        ),
        if (Platform.isWindows)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('إذا ويندوز سألك عن جدار الحماية، اختار "السماح" للشبكات الخاصة.'),
          ),
        const SizedBox(height: 8),
        const Text('خلي هاي الشاشة مفتوحة لحد ما توصل الملفات.'),
        if (_dir != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: const Text('تنحفظ هنا (المجلدات بنفس ترتيبها) وبالقارئ'),
              subtitle: SelectableText(_dir!, textDirection: TextDirection.ltr),
              trailing: Platform.isWindows
                  ? TextButton(onPressed: () => launchUrl(Uri.file(_dir!)), child: const Text('فتح'))
                  : null,
            ),
          ),
        const Divider(),
        for (final l in _log) Text(l),
      ],
    );
  }
}

class _Send extends StatefulWidget {
  const _Send();
  @override
  State<_Send> createState() => _SendState();
}

class _SendState extends State<_Send> {
  final _addr = TextEditingController();
  final _pin = TextEditingController();
  final _log = <String>[];
  bool _busy = false;
  String _progress = '';

  /// يرسل قائمة (الاسم، المسار داخل المجلد، القراءة).
  Future<void> _sendAll(List<(String name, String? path, Future<List<int>> Function() read)> items) async {
    if (items.isEmpty) return;
    setState(() {
      _busy = true;
      _progress = '0 من ${items.length}';
    });
    var ok = 0;
    try {
      final addr = _addr.text.trim();
      if (addr.isEmpty || _pin.text.trim().isEmpty) throw 'اكتب العنوان والرمز من شاشة الاستقبال بالجهاز الثاني';
      if (!await ping(addr)) throw 'الجهاز الثاني ما يرد. تأكد من العنوان وإن شاشة الاستقبال مفتوحة وعلى نفس الواي فاي';
      for (final (name, path, read) in items) {
        try {
          await sendFile(addr, _pin.text.trim(), name, Uint8List.fromList(await read()), folderPath: path);
          ok++;
          if (mounted) setState(() => _log.insert(0, '✅ ${path ?? name}'));
        } catch (e) {
          if ('$e' == 'الرمز غلط') rethrow;
          if (mounted) setState(() => _log.insert(0, '❌ ${path ?? name}: $e'));
        }
        if (mounted) setState(() => _progress = '$ok من ${items.length}');
      }
      if (mounted) setState(() => _log.insert(0, '— انرسل $ok من ${items.length} —'));
    } catch (e) {
      if (mounted) setState(() => _log.insert(0, '❌ $e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendFiles() async {
    final picked = await FilePicker.pickFiles(dialogTitle: 'اختار ملف أو أكثر');
    await _sendAll([for (final p in picked) (p.name, null, p.readAsBytes)]);
  }

  Future<void> _sendImages() async {
    if (Platform.isAndroid) {
      final xs = await ImagePicker().pickMultiImage();
      await _sendAll([for (final x in xs) (x.name, null, x.readAsBytes)]);
    } else {
      final picked = await FilePicker.pickFiles(type: FileType.image, dialogTitle: 'اختار صور');
      await _sendAll([for (final p in picked) (p.name, null, p.readAsBytes)]);
    }
  }

  Future<void> _sendFolder() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'اختار المجلد');
    if (dir == null || !mounted) return;
    List<(String, File)> files;
    try {
      files = await listFolder(dir);
    } catch (e) {
      files = [];
    }
    if (files.isEmpty) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('ما گدرنا نقرا المجلد'),
          content: Text(Platform.isAndroid
              ? 'الأندرويد أحياناً ما يسمح نقرا مجلد كامل مباشرة. افتح "ملفات أو مستندات" وحدد كل الملفات من داخل المجلد (تحديد الكل).'
              : 'المجلد فارغ أو ما عندنا صلاحية نقراه.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('تمام'))],
        ),
      );
      return;
    }
    final total = files.fold<int>(0, (a, f) => a + f.$2.lengthSync());
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('إرسال مجلد "${files.first.$1.split('/').first}"'),
        content: Text('${files.length} ملف • ${formatSize(total)}\nبالجهاز الثاني ينحفظ بنفس ترتيب المجلدات.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('أرسل')),
        ],
      ),
    );
    if (go != true) return;
    await _sendAll([for (final (rel, f) in files) (rel.split('/').last, rel, f.readAsBytes)]);
  }

  Future<void> _sendStored() async {
    final files = await pickStoredFiles(context, title: 'اختار من ملفاتي بمنصتي');
    await _sendAll([for (final f in files) (f.name, null, () => File(f.path).readAsBytes())]);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _addr,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'العنوان (من شاشة الاستقبال)', hintText: '192.168.1.5:8787'),
        ),
        TextField(
          controller: _pin,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'الرمز'),
        ),
        const SizedBox(height: 16),
        const Text('شنو ترسل؟', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.4,
          children: [
            _SendButton(icon: Icons.insert_drive_file_rounded, label: 'ملفات أو مستندات', onTap: _busy ? null : _sendFiles),
            _SendButton(icon: Icons.photo_library_rounded, label: 'صور', onTap: _busy ? null : _sendImages),
            _SendButton(icon: Icons.folder_copy_rounded, label: 'مجلد كامل بملفاته', onTap: _busy ? null : _sendFolder),
            _SendButton(icon: Icons.inventory_2_rounded, label: 'من ملفاتي بمنصتي', onTap: _busy ? null : _sendStored),
          ],
        ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(children: [
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text('جاري الإرسال: $_progress'),
            ]),
          ),
        const Divider(),
        for (final l in _log) Text(l),
        const SizedBox(height: 16),
        const Text('للمزامنة عن بعد (مو على نفس الواي فاي): النسخ الاحتياطي ← Google Drive.',
            style: TextStyle(height: 1.6)),
      ],
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
        onPressed: onTap,
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon),
          const SizedBox(width: 8),
          Flexible(child: Text(label, textAlign: TextAlign.center)),
        ]),
      );
}
