import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/file_store.dart';
import '../../core/transfer/lan.dart';
import '../common/pick.dart';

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

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final store = await FileStore.instance();
      final rx = LanReceiver(onFile: (name, bytes) async {
        await store.add(name, bytes);
        if (mounted) setState(() => _log.insert(0, '✅ $name'));
      });
      await rx.start();
      final ips = await localAddresses();
      if (mounted) {
        setState(() {
          _rx = rx;
          _ips = ips;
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
        const Text('خلي هاي الشاشة مفتوحة لحد ما توصل الملفات. الملفات توصل للقارئ.'),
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

  Future<void> _send() async {
    final files = await pickStoredFiles(context, title: 'اختار الملفات للإرسال');
    if (files.isEmpty) return;
    setState(() => _busy = true);
    try {
      if (!await ping(_addr.text.trim())) throw 'الجهاز الثاني ما يرد. تأكد من العنوان وإن شاشة الاستقبال مفتوحة';
      for (final f in files) {
        await sendFile(_addr.text.trim(), _pin.text.trim(), f.name, await File(f.path).readAsBytes());
        setState(() => _log.insert(0, '✅ ${f.name}'));
      }
    } catch (e) {
      setState(() => _log.insert(0, '❌ $e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
        FilledButton.icon(
          icon: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send_rounded),
          label: const Text('اختار ملفات وأرسل'),
          onPressed: _busy ? null : _send,
        ),
        const Divider(),
        for (final l in _log) Text(l),
        const SizedBox(height: 16),
        const Text('للمزامنة عن بعد: استخدم النسخ الاحتياطي ← Google Drive أو MEGA، والرفع المباشر بحساب Google بالتحديث الجاي.',
            style: TextStyle(height: 1.6)),
      ],
    );
  }
}
