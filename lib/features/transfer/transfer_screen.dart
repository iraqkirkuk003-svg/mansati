import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/transfer/lan.dart';
import '../common/pick.dart';
import '../../core/errors.dart';
import '../../core/ar_text.dart';

/// مجلد الاستلام بالجهاز: التنزيلات/نيكسا - المستلمة (وإذا ما يسمح الجهاز، مجلد نيكسا الخاص).
Future<Directory> receiveFolder() async {
  const name = 'نيكسا - المستلمة';
  // لينكس وبعض الأجهزة بلا مجلد تنزيلات: يُستعمل مجلد المستندات
  Future<Directory?> downloads() async {
    try {
      return await getDownloadsDirectory();
    } catch (_) {
      return null;
    }
  }

  final tries = <Directory>[
    if (Platform.isAndroid) Directory('/storage/emulated/0/Download/$name'),
    if (!Platform.isAndroid) ...[
      if (await downloads() case final d?) Directory('${d.path}${Platform.pathSeparator}$name'),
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
  const TransferScreen({super.key, this.initialFiles = const []});

  /// ملفات جاهزة للإرسال (مثل حزمة الأرشيف): تفتح الشاشة على «إرسال» وبيها زر إرسالها.
  final List<File> initialFiles;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialFiles.isEmpty ? 0 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('النقل عبر الواي فاي'),
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.download_rounded), text: 'استقبال'),
            Tab(icon: Icon(Icons.upload_rounded), text: 'إرسال'),
          ]),
        ),
        body: TabBarView(children: [const _Receive(), _Send(initialFiles: initialFiles)]),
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
      final rx = LanReceiver(tempDir: await getTemporaryDirectory(), onFile: (name, file, path) async {
        // نسخة بالجهاز بنفس ترتيب المجلدات + نسخة بنيكسا (تنفتح بالقارئ)
        final rel = path ?? name;
        var f = File('${dir.path}/$rel'.replaceAll('/', Platform.pathSeparator));
        await f.parent.create(recursive: true);
        // نفس الاسم موجود: ما نكتب فوكه، نضيف (2)، (3)...
        if (await f.exists()) {
          final p = f.path, dot = p.lastIndexOf('.'), sep = p.lastIndexOf(Platform.pathSeparator);
          final hasExt = dot > sep;
          final stem = hasExt ? p.substring(0, dot) : p, ext = hasExt ? p.substring(dot) : '';
          var k = 2;
          while (await File('$stem ($k)$ext').exists()) {
            k++;
          }
          f = File('$stem ($k)$ext');
        }
        await file.copy(f.path);
        await store.addFile(name, file.path, move: true);
        if (mounted) setState(() => _log.insert(0, '✅ $rel'));
      }, onIdle: () {
        // 15 دقيقة بدون إرسال: الاستقبال يتوقف وحده (أمان)، وترجع تفتحه إذا تحتاج
        if (mounted) setState(() => _idleStopped = true);
      });
      await rx.start();
      // أُغلقت الشاشة أثناء التشغيل: لا يبقى الجهاز مفتوحاً على الشبكة
      if (!mounted) return await rx.stop();
      _rx = rx;
      final ips = await localAddresses();
      if (mounted) {
        setState(() {
          _ips = ips;
          _dir = dir.path;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  bool _idleStopped = false;

  void _again() {
    setState(() {
      _idleStopped = false;
      _rx = null;
      _error = null;
    });
    _start();
  }

  @override
  void dispose() {
    _rx?.stop();
    super.dispose();
  }

  Widget _stopped(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('rx_again'),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('تشغيل الاستقبال'),
              onPressed: _again,
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final rx = _rx;
    if (_error != null) return _stopped('تعذّر تشغيل الاستقبال: $_error');
    if (_idleStopped) {
      return _stopped('توقف الاستقبال تلقائياً بعد 15 دقيقة من دون إرسال، حمايةً لجهازك.');
    }
    if (rx == null) return const Center(child: CircularProgressIndicator());
    return WideSplit(
      side: [
        const Text(
          'اجعل الجهازين على الواي فاي نفسه، أو شغّل نقطة اتصال (هوتسبوت) في الهاتف واجعل اللابتوب يتصل بها.\n'
          'في الجهاز الآخر افتح "إرسال" واضغط "ابحث عن الأجهزة"، أو اكتب الرقم القصير:',
          style: TextStyle(height: 1.7),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              const Text('رقم الجهاز'),
              if (_ips.isNotEmpty)
                SelectableText(shortCode(_ips.first, rx.port ?? defaultPort),
                    key: const Key('rx_code'), style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w700)),
              if (_ips.isEmpty) const Text('لم نجد شبكة: شغّل الواي فاي أو نقطة الاتصال'),
              const SizedBox(height: 12),
              const Text('الرمز'),
              SelectableText(rx.pin, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: 6)),
              const SizedBox(height: 10),
              Text('العنوان الكامل: ${_ips.map((ip) => '$ip:${rx.port}').join('  ')}',
                  textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        if (Platform.isWindows)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'إذا سألك ويندوز عن جدار الحماية: أشّر على "الشبكات الخاصة" و"الشبكات العامة" معاً واضغط "السماح" '
              '(يعدّ ويندوز نقطة اتصال الهاتف شبكة عامة).',
            ),
          ),
        const SizedBox(height: 8),
        const Text('أبقِ هذه الشاشة مفتوحة حتى تصل الملفات.'),
        if (_dir != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: const Text('تُحفظ هنا (المجلدات بترتيبها نفسه) وفي القارئ'),
              subtitle: SelectableText(_dir!, textDirection: TextDirection.ltr),
              trailing: Platform.isWindows
                  ? TextButton(onPressed: () => launchUrl(Uri.file(_dir!)), child: const Text('فتح'))
                  : null,
            ),
          ),
      ],
      main: [
        if (_log.isNotEmpty) ...[
          Text('الملفات الواصلة', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          for (final l in _log) Text(l),
        ],
      ],
      empty: const EmptyPanel(
        icon: Icons.download_rounded,
        title: 'ينتظر الملفات',
        subtitle: 'أبقِ هذه الشاشة مفتوحة، وستظهر الملفات الواصلة هنا.',
      ),
    );
  }
}

class _Send extends StatefulWidget {
  const _Send({this.initialFiles = const []});
  final List<File> initialFiles;
  @override
  State<_Send> createState() => _SendState();
}

class _SendState extends State<_Send> {
  final _addr = TextEditingController();
  final _pin = TextEditingController();
  List<LanPeer>? _peers;
  bool _searching = false;

  @override
  void dispose() {
    _addr.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _searching = true);
    try {
      final p = await discoverPeers();
      if (!mounted) return;
      setState(() => _peers = p);
      if (p.length == 1) _addr.text = p.first.hostPort;
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// أول عنوان يرد من الي كتبه (رقم قصير أو عنوان كامل).
  Future<String?> _target() async {
    for (final t in await resolveTargets(_addr.text)) {
      if (await ping(t)) return t;
    }
    return null;
  }
  final _log = <String>[];
  bool _busy = false;
  String _progress = '';

  /// يرسل قائمة (الاسم، المسار داخل المجلد، مسار الملف إن وُجد، والقراءة لما ليس له مسار).
  Future<void> _sendAll(List<(String name, String? path, String? source, Future<List<int>> Function() read)> items) async {
    if (items.isEmpty) return;
    setState(() {
      _busy = true;
      _progress = '0 من ${items.length}';
    });
    var ok = 0;
    try {
      if (_addr.text.trim().isEmpty || _pin.text.trim().isEmpty) {
        throw 'اختر الجهاز (ابحث عن الأجهزة) أو اكتب رقمه، واكتب الرمز من شاشة الاستقبال';
      }
      final addr = await _target();
      if (addr == null) {
        throw 'الجهاز الآخر لا يستجيب. تأكد أن شاشة الاستقبال مفتوحة، وأن الجهازين على الواي فاي نفسه أو نقطة الاتصال';
      }
      for (final (name, path, source, read) in items) {
        try {
          final f = source == null || source.isEmpty ? null : File(source);
          if (f != null && await f.exists()) {
            await sendFilePath(addr, _pin.text.trim(), name, f, folderPath: path);
          } else {
            await sendFile(addr, _pin.text.trim(), name, Uint8List.fromList(await read()), folderPath: path);
          }
          ok++;
          if (mounted) setState(() => _log.insert(0, '✅ ${path ?? name}'));
        } catch (e) {
          if ('$e' == 'الرمز خاطئ') rethrow;
          if (mounted) setState(() => _log.insert(0, '❌ ${path ?? name}: ${friendlyError(e)}'));
        }
        if (mounted) setState(() => _progress = '$ok من ${items.length}');
      }
      if (mounted) setState(() => _log.insert(0, '— أُرسل $ok من ${items.length} —'));
    } catch (e) {
      if (mounted) setState(() => _log.insert(0, '❌ ${friendlyError(e)}'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendFiles() async {
    final picked = await FilePicker.pickFiles(dialogTitle: 'اختر ملفاً أو أكثر');
    await _sendAll([for (final p in picked) (p.name, null, p.path, p.readAsBytes)]);
  }

  Future<void> _sendImages() async {
    if (Platform.isAndroid) {
      final xs = await ImagePicker().pickMultiImage();
      await _sendAll([for (final x in xs) (x.name, null, x.path, x.readAsBytes)]);
    } else {
      final picked = await FilePicker.pickFiles(type: FileType.image, dialogTitle: 'اختر صوراً');
      await _sendAll([for (final p in picked) (p.name, null, p.path, p.readAsBytes)]);
    }
  }

  Future<void> _sendFolder() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'اختر المجلد');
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
          title: const Text('تعذّرت قراءة المجلد'),
          content: Text(Platform.isAndroid
              ? 'لا يسمح أندرويد أحياناً بقراءة مجلد كامل مباشرة. افتح "ملفات أو مستندات" وحدّد كل الملفات من داخل المجلد (تحديد الكل).'
              : 'المجلد فارغ أو لا توجد صلاحية لقراءته.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('حسناً'))],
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
        content: Text('${counted(files.length, 'ملف')} • ${formatSize(total)}\nفي الجهاز الآخر يُحفظ بترتيب المجلدات نفسه.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('أرسل')),
        ],
      ),
    );
    if (go != true) return;
    await _sendAll([for (final (rel, f) in files) (rel.split('/').last, rel, f.path, f.readAsBytes)]);
  }

  Future<void> _sendStored() async {
    final files = await pickStoredFiles(context, title: 'اختر من ملفاتي في نيكسا');
    await _sendAll([for (final f in files) (f.name, null, f.path, () => File(f.path).readAsBytes())]);
  }

  @override
  Widget build(BuildContext context) {
    return WideSplit(
      side: [
        FilledButton.tonalIcon(
          key: const Key('tx_search'),
          icon: _searching
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.radar_rounded),
          label: Text(_searching ? 'جارٍ البحث...' : 'ابحث عن الأجهزة'),
          onPressed: _searching || _busy ? null : _search,
        ),
        if (_peers != null && _peers!.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('لم نجد جهازاً. تأكد أن شاشة "استقبال" مفتوحة في الجهاز الآخر، أو اكتب رقمه.'),
          ),
        if (_peers != null && _peers!.isNotEmpty)
          Wrap(spacing: 6, children: [
            for (final p in _peers!)
              ChoiceChip(
                avatar: const Icon(Icons.devices_rounded, size: 18),
                label: Text(p.name),
                selected: _addr.text == p.hostPort,
                onSelected: (_) => setState(() => _addr.text = p.hostPort),
              ),
          ]),
        const SizedBox(height: 12),
        TextField(
          controller: _addr,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(labelText: 'رقم الجهاز (من شاشة الاستقبال)', hintText: '57'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pin,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'الرمز'),
        ),
        const SizedBox(height: 16),
        if (widget.initialFiles.isNotEmpty) ...[
          FilledButton.icon(
            key: const Key('send_initial'),
            icon: const Icon(Icons.send_rounded),
            label: Text('إرسال: ${widget.initialFiles.map((f) => '\u2068${f.uri.pathSegments.last}\u2069').join('، ')}'),
            onPressed: _busy ? null : () => _sendAll([for (final f in widget.initialFiles) (f.uri.pathSegments.last, null, f.path, f.readAsBytes)]),
          ),
          const SizedBox(height: 16),
        ],
        const Text('للمزامنة عن بُعد (ليس على الواي فاي نفسه): النسخ الاحتياطي ← Google Drive.',
            style: TextStyle(height: 1.6)),
      ],
      main: [
        const Text('ماذا ترسل؟', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          // باللابتوب الأزرار تبقى بحجم معقول (مو تملي الشاشة)
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 320,
            mainAxisExtent: 76,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
          ),
          children: [
            _SendButton(icon: Icons.insert_drive_file_rounded, label: 'ملفات أو مستندات', onTap: _busy ? null : _sendFiles),
            _SendButton(icon: Icons.photo_library_rounded, label: 'صور', onTap: _busy ? null : _sendImages),
            _SendButton(icon: Icons.folder_copy_rounded, label: 'مجلد كامل بملفاته', onTap: _busy ? null : _sendFolder),
            _SendButton(icon: Icons.inventory_2_rounded, label: 'من ملفاتي في نيكسا', onTap: _busy ? null : _sendStored),
          ],
        ),
        if (Platform.isAndroid)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('في «ملفات أو مستندات»: اضغط مطولاً على أول ملف ثم اختر الباقي.'),
          ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(children: [
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text('جارٍ الإرسال: $_progress'),
            ]),
          ),
        if (_log.isNotEmpty) const Divider(),
        for (final l in _log) Text(l),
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
