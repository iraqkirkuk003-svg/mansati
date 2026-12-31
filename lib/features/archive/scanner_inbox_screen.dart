import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/scanner_inbox.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;

/// استقبال من جهاز السكنر: المستخدم يختار الاضبارة والنوع، يمسح الكتاب ومرفقاته بالسكنر،
/// وكل ورقة توصل هنا وحدها. بعدين يضغط «كتاب واحد ويه مرفقاته» (أو كل ورقة كتاب، أو رتبها)،
/// والبرنامج يضيفها ويقراها، والأوراق تنتقل بمجلد السكنر لـ«تم نقلها لنيكسا»، ويكمل يستقبل الكتاب الجاي.
class ScannerInboxScreen extends StatefulWidget {
  const ScannerInboxScreen({
    super.key,
    required this.dir,
    required this.kind,
    this.folderName,
    required this.onAdd,
    this.onChangeDir,
    this.interval = const Duration(seconds: 2),
  });

  final String dir;
  final DocKind kind;
  /// null = كل كتاب إلى إضبارته حسب رقمها.
  final String? folderName;

  /// يضيف الكتب: كل مجموعة = كتاب، أول ورقة بيها الأصل والباقي مرفقاته.
  /// [keepOriginal]: المستخدم حدد الأصل بنفسه (البرنامج ما يرتب). يرجع أرقام المجموعات الي انضافت فعلاً (أوراق الباقي تبقى حتى ما يضيع كتاب).
  final Future<Set<int>> Function(List<List<File>> groups, bool keepOriginal) onAdd;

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
  int _added = 0;

  /// كتاب واحد: المستخدم علّم الأصل بنفسه.
  bool _userOriginal = false;

  /// تحديد عدة كتب: كل كتاب = [الأصل، مرفقاته...] بترتيب ما علّم عليها.
  bool _marking = false;
  bool _nextOriginal = true;
  final _groups = <List<File>>[];

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    _timer?.cancel();
    _pages.clear();
    _groups.clear();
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

  Future<void> _add(List<List<File>> groups, bool keepOriginal) async {
    if (groups.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final n = await widget.onAdd(groups, keepOriginal);
      if (n.isNotEmpty) {
        final done = [for (final (i, g) in groups.indexed) if (n.contains(i)) ...g];
        await _w.markDone(done);
        _added += n.length;
        _pages.removeWhere(done.contains);
        _groups.clear();
        _userOriginal = false;
        _nextOriginal = true;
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

  /// مكان الورقة بالتحديد: (رقم الكتاب، رقمها بالكتاب) أو null.
  (int, int)? _where(File f) {
    for (var g = 0; g < _groups.length; g++) {
      final i = _groups[g].indexOf(f);
      if (i >= 0) return (g, i);
    }
    return null;
  }

  void _tapMark(File f) {
    setState(() {
      final w = _where(f);
      if (w != null) {
        // ضغطة ثانية: تنشال من التحديد
        _groups[w.$1].removeAt(w.$2);
        if (_groups[w.$1].isEmpty) _groups.removeAt(w.$1);
        return;
      }
      if (_nextOriginal || _groups.isEmpty) {
        _groups.add([f]);
        _nextOriginal = false; // بعد الأصل: الي بعده مرفقاته
      } else {
        _groups.last.add(f);
      }
    });
  }

  String _label(int i) {
    if (!_marking) return i == 0 ? 'الأصل' : 'مرفق $i';
    final w = _where(_pages[i]);
    if (w == null) return 'غير محدد';
    return 'كتاب ${w.$1 + 1} • ${w.$2 == 0 ? 'الأصل' : 'مرفق ${w.$2}'}';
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
        title: Text('الماسح الضوئي — ${widget.kind.label}'),
        actions: [
          if (widget.onChangeDir != null)
            OnBar(child: IconButton(key: const Key('scanner_change_dir'), tooltip: 'تغيير مجلد الماسح الضوئي', icon: const Icon(Icons.folder_open_rounded), onPressed: _busy ? null : _changeDir)),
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
                  Text('${widget.folderName == null ? 'كل كتاب إلى إضبارته حسب رقمها' : 'إضبارة «${widget.folderName}»'} • ${widget.kind.label}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(
                      _marking
                          ? 'حدّد أصل الكتاب الأول، ثم مرفقاته، ثم اضغط «أصل جديد» وحدّد الكتاب الثاني ومرفقاته… يُقرأ كل أصل ويملأ النموذج، وتُحفظ مرفقاته معه في مجلد باسم رقمه.'
                          : 'تصل كل ورقة إلى هنا تلقائياً. لكتاب واحد: ضع ☆ على الأصل. ولعدة كتب مع مرفقاتها: «تحديد عدة كتب».',
                      style: theme.textTheme.bodySmall),
                  Text('مجلد الماسح الضوئي: ${ltr(_dir)}', key: const Key('scanner_dir'), style: theme.textTheme.bodySmall),
                  if (_missing) Text('المجلد غير موجود: تأكد من توصيل الماسح الضوئي واختر مجلده', style: TextStyle(color: theme.colorScheme.error)),
                  if (_w.oldCount > 0)
                    TextButton.icon(
                      key: const Key('scanner_take_old'),
                      icon: const Icon(Icons.history_rounded),
                      label: Text('في المجلد ${counted(_w.oldCount, 'ورقة', adj: 'سابق')}: أضفها أيضاً'),
                      onPressed: () => setState(_w.includeOld),
                    ),
                  if (_added > 0) Text('أُضيفت ${counted(_added, 'وثيقة')}', key: const Key('scanner_added'), style: TextStyle(color: theme.colorScheme.primary)),
                ]),
              ),
            ),
            Row(children: [
              FilterChip(
                key: const Key('scanner_mark_toggle'),
                label: const Text('تحديد عدة كتب'),
                selected: _marking,
                onSelected: _busy
                    ? null
                    : (v) => setState(() {
                          _marking = v;
                          _groups.clear();
                          _nextOriginal = true;
                        }),
              ),
              const SizedBox(width: 8),
              if (_marking)
                Expanded(
                  child: SegmentedButton<bool>(
                    key: const Key('scanner_mark_mode'),
                    segments: const [
                      ButtonSegment(value: true, icon: Icon(Icons.star_rounded), label: Text('أصل جديد')),
                      ButtonSegment(value: false, icon: Icon(Icons.attach_file_rounded), label: Text('مرفق')),
                    ],
                    selected: {_nextOriginal},
                    onSelectionChanged: (v) => setState(() => _nextOriginal = v.first),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            Expanded(
              child: n == 0
                  ? const Center(
                      key: Key('scanner_waiting'),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                        SizedBox(height: 12),
                        Text('بانتظار الماسح الضوئي…'),
                      ]),
                    )
                  : GridView.builder(
                      key: const Key('scanner_pages'),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160, childAspectRatio: 0.72, crossAxisSpacing: 8, mainAxisSpacing: 8),
                      itemCount: n,
                      itemBuilder: (_, i) {
                        final w = _marking ? _where(_pages[i]) : null;
                        final isOrig = _marking ? w?.$2 == 0 : i == 0;
                        return Stack(fit: StackFit.expand, children: [
                          GestureDetector(
                            key: Key('scanner_page_$i'),
                            onTap: _marking && !_busy ? () => _tapMark(_pages[i]) : null,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    width: 3,
                                    color: !_marking || w == null
                                        ? Colors.transparent
                                        : isOrig
                                            ? theme.colorScheme.primary
                                            : theme.colorScheme.tertiary),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(_pages[i],
                                    fit: BoxFit.cover,
                                    cacheWidth: 320,
                                    errorBuilder: (_, __, ___) => Container(
                                        color: theme.colorScheme.surfaceContainerHighest,
                                        alignment: Alignment.center,
                                        child: Text(_pages[i].path.split(RegExp(r'[\\/]')).last, textAlign: TextAlign.center))),
                              ),
                            ),
                          ),
                          PositionedDirectional(
                            top: 4,
                            start: 4,
                            child: IgnorePointer(
                              child: Chip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: isOrig ? const Icon(Icons.star_rounded, size: 18) : null,
                                  label: Text(_label(i), key: Key('scanner_label_$i'))),
                            ),
                          ),
                          // كتاب واحد: المستخدم يعلّم الأصل، ينقرا ويملي النموذج، والباقي مرفقات بمجلد باسم رقمه
                          if (!_marking && i > 0)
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
                          if (!_marking)
                            PositionedDirectional(
                              top: 0,
                              end: 0,
                              child: IconButton(
                                key: Key('scanner_remove_$i'),
                                tooltip: 'أزلها (تبقى في مجلد الماسح الضوئي)',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                          _w.skip(_pages[i]);
                                          _pages.removeAt(i);
                                        }),
                              ),
                            ),
                        ]);
                      },
                    ),
            ),
            if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: LinearProgressIndicator()),
            const SizedBox(height: 8),
            if (_marking)
              FilledButton.icon(
                key: const Key('scanner_add_marked'),
                icon: const Icon(Icons.library_add_check_rounded),
                label: Text('إضافة المحدد (${counted(_groups.length, 'كتاب')})'),
                onPressed: _groups.isEmpty || _busy ? null : () => _add([for (final g in _groups) List<File>.of(g)], true),
              )
            else ...[
              FilledButton.icon(
                key: const Key('scanner_one_doc'),
                icon: const Icon(Icons.description_rounded),
                label: Text(n <= 1 ? 'إضافة الكتاب' : 'كتاب واحد مع مرفقاته (${counted(n, 'ورقة')})'),
                onPressed: n == 0 || _busy ? null : () => _add([List<File>.of(_pages)], _userOriginal),
              ),
              const SizedBox(height: 6),
              OutlinedButton(
                key: const Key('scanner_each'),
                onPressed: n < 2 || _busy ? null : () => _add([for (final p in _pages) [p]], true),
                child: const Text('كل ورقة كتاب مستقل (بدون مرفقات)'),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
