import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/scanner_inbox.dart';

/// استقبال من جهاز السكنر: المستخدم يختار الاضبارة والنوع، يمسح الكتاب ومرفقاته بالسكنر،
/// وكل ورقة توصل هنا وحدها. بعدين يضغط «كتاب واحد ويه مرفقاته» (أو كل ورقة كتاب، أو رتبها)،
/// والبرنامج يضيفها ويقراها، والأوراق تنتقل بمجلد السكنر لـ«تم نقلها لنيكسا»، ويكمل يستقبل الكتاب الجاي.
class ScannerInboxScreen extends StatefulWidget {
  const ScannerInboxScreen({
    super.key,
    required this.dir,
    required this.kind,
    required this.folderName,
    required this.onAdd,
    this.onChangeDir,
    this.interval = const Duration(seconds: 2),
  });

  final String dir;
  final DocKind kind;
  final String folderName;

  /// يضيف الأوراق للاضبارة: mode = one (كتاب واحد ويه مرفقاته) / each (كل ورقة كتاب) / arrange (رتبها).
  /// [userOriginal]: المستخدم علّم الأصل (أول ورقة) بنفسه. يرجع عدد الوثائق الي انضافت (0 = الأوراق تبقى).
  final Future<int> Function(List<File> pages, String mode, bool userOriginal) onAdd;

  /// يختار مجلد السكنر من جديد (يرجع المسار أو null).
  final Future<String?> Function()? onChangeDir;
  final Duration interval;

  @override
  State<ScannerInboxScreen> createState() => _ScannerInboxScreenState();
}

class _ScannerInboxScreenState extends State<ScannerInboxScreen> {
  late String _dir = widget.dir;
  late ScannerWatch _w;
  final _pages = <File>[];
  Timer? _timer;
  bool _busy = false, _polling = false, _missing = false;

  /// المستخدم علّم على الأصل بنفسه (البرنامج ما يغيّره).
  bool _userOriginal = false;
  int _added = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _timer?.cancel();
    _pages.clear();
    _w = ScannerWatch(Directory(_dir));
    _missing = !await Directory(_dir).exists();
    await _w.start();
    if (!mounted) return;
    setState(() {});
    _timer = Timer.periodic(widget.interval, (_) => _poll());
  }

  Future<void> _poll() async {
    if (_busy || _polling) return;
    _polling = true;
    try {
      final n = await _w.poll();
      final missing = !await Directory(_dir).exists();
      if (!mounted) return;
      if (n.isNotEmpty || missing != _missing) {
        setState(() {
          _pages.addAll(n);
          _missing = missing;
        });
      }
    } catch (_) {
      // المجلد انفصل (هارد/شبكة): يحاول بالدورة الجاية
    } finally {
      _polling = false;
    }
  }

  Future<void> _add(String mode) async {
    if (_pages.isEmpty || _busy) return;
    setState(() => _busy = true);
    final pages = List<File>.of(_pages);
    try {
      final n = await widget.onAdd(pages, mode, _userOriginal);
      if (n > 0) {
        await _w.markDone(pages);
        _added += n;
        _pages.removeWhere(pages.contains);
        _userOriginal = false;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeDir() async {
    final d = await widget.onChangeDir?.call();
    if (d == null || !mounted) return;
    _dir = d;
    await _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _pages.length;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('السكنر — ${widget.kind.label}'),
        actions: [
          if (widget.onChangeDir != null)
            IconButton(key: const Key('scanner_change_dir'), tooltip: 'تغيير مجلد السكنر', icon: const Icon(Icons.folder_open_rounded), onPressed: _busy ? null : _changeDir),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('اضبارة «${widget.folderName}» • ${widget.kind.label}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('امسح الكتاب ومرفقاته. كل ورقة توصل هنا وحدها. علّم ☆ على الأصل: هو ينقرا ويملي النموذج، والباقي مرفقات بمجلد باسم رقمه.',
                      style: theme.textTheme.bodySmall),
                  Text('مجلد السكنر: $_dir', key: const Key('scanner_dir'), style: theme.textTheme.bodySmall, textDirection: TextDirection.ltr),
                  if (_missing) Text('المجلد ما موجود: تأكد إن السكنر مربوط واختار مجلده', style: TextStyle(color: theme.colorScheme.error)),
                  if (_w.oldCount > 0)
                    TextButton.icon(
                      key: const Key('scanner_take_old'),
                      icon: const Icon(Icons.history_rounded),
                      label: Text('بالمجلد ${_w.oldCount} ورقة من قبل: أضفها هم'),
                      onPressed: () => setState(_w.includeOld),
                    ),
                  if (_added > 0) Text('انضافت $_added وثيقة', key: const Key('scanner_added'), style: TextStyle(color: theme.colorScheme.primary)),
                ]),
              ),
            ),
            Expanded(
              child: n == 0
                  ? const Center(
                      key: Key('scanner_waiting'),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                        SizedBox(height: 12),
                        Text('بانتظار السكنر…'),
                      ]),
                    )
                  : GridView.builder(
                      key: const Key('scanner_pages'),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160, childAspectRatio: 0.72, crossAxisSpacing: 8, mainAxisSpacing: 8),
                      itemCount: n,
                      itemBuilder: (_, i) => Stack(fit: StackFit.expand, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(_pages[i],
                              fit: BoxFit.cover,
                              cacheWidth: 320,
                              errorBuilder: (_, __, ___) => Container(
                                  color: theme.colorScheme.surfaceContainerHighest,
                                  alignment: Alignment.center,
                                  child: Text(_pages[i].path.split(RegExp(r'[\\/]')).last, textAlign: TextAlign.center))),
                        ),
                        PositionedDirectional(
                          top: 4,
                          start: 4,
                          child: Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: i == 0 ? const Icon(Icons.star_rounded, size: 18) : null,
                              label: Text(i == 0 ? 'الأصل' : 'مرفق $i')),
                        ),
                        // الأصل: المستخدم يعلّم عليه، ينقرا ويملي النموذج، والباقي مرفقات بمجلد باسم رقمه
                        if (i > 0)
                          PositionedDirectional(
                            bottom: 0,
                            start: 0,
                            child: IconButton.filledTonal(
                              key: Key('scanner_original_$i'),
                              tooltip: 'هذا الأصل',
                              icon: const Icon(Icons.star_outline_rounded),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                        _userOriginal = true;
                                        _pages.insert(0, _pages.removeAt(i));
                                      }),
                            ),
                          ),
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: IconButton(
                            key: Key('scanner_remove_$i'),
                            tooltip: 'شيلها (تبقى بمجلد السكنر)',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                      _w.skip(_pages[i]);
                                      _pages.removeAt(i);
                                    }),
                          ),
                        ),
                      ]),
                    ),
            ),
            if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator()),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('scanner_one_doc'),
              icon: const Icon(Icons.description_rounded),
              label: Text(n <= 1 ? 'إضافة الكتاب' : 'كتاب واحد ويه مرفقاته ($n ورقة)'),
              onPressed: n == 0 || _busy ? null : () => _add('one'),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('scanner_each'),
                  onPressed: n < 2 || _busy ? null : () => _add('each'),
                  child: const Text('كل ورقة كتاب لحاله'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: const Key('scanner_arrange'),
                  onPressed: n < 2 || _busy ? null : () => _add('arrange'),
                  child: const Text('عدة كتب: رتبها'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
