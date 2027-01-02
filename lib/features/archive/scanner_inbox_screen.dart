import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/scanner_inbox.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;
import 'page_zoom.dart';
import '../common/actions_ui.dart';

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
    this.browse = false,
    this.imported = const {},
    this.skipDirs = const {},
    this.onImported,
  });

  /// وثائق من مجلد أو قرص: تُقرأ مرة واحدة (مع المجلدات الفرعية) وملفاته لا تُنقل.
  final bool browse;
  final Set<String> imported, skipDirs;

  /// ما أُضيف (لا يُعرض مرة ثانية).
  final Future<void> Function(List<File> files)? onImported;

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

  /// ما دوّره المستخدم: نسخة معدّلة تُضاف بدل الملف (ملف المجلد نفسه لا يتغير).
  final _turned = <String, File>{};
  File _shown(File f) => _turned[f.path] ?? f;
  Timer? _timer;
  bool _busy = false, _polling = false, _missing = false;
  int _added = 0, _polls = 0;

  /// كتاب واحد: المستخدم علّم الأصل بنفسه.
  bool _userOriginal = false;

  /// الضغطة على أي صورة تختارها: أول وحدة ⭐ الأصل والي بعدها مرفقاته، و«أصل جديد» يبدي كتاب ثاني.
  /// كل كتاب = [الأصل، مرفقاته...] بترتيب الاختيار. من مجلد: ما ينضاف إلا المختار.
  bool get _marking => _groups.isNotEmpty || widget.browse;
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
    _polls = 0;
    _w = ScannerWatch(Directory(_dir), browse: widget.browse, imported: widget.imported, skipDirs: widget.skipDirs);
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
      // المجلد يُقرأ مرة واحدة (فحصان)، ثم بزر التحديث
      if (widget.browse && ++_polls >= 2) {
        _timer?.cancel();
        if (mounted) setState(() {});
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
      final n = await widget.onAdd([for (final g in groups) [for (final f in g) _shown(f)]], keepOriginal);
      if (n.isNotEmpty) {
        final done = [for (final (i, g) in groups.indexed) if (n.contains(i)) ...g];
        await _w.markDone(done);
        await widget.onImported?.call(done);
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

  /// كل مجلد فرعي كتاب ومرفقاته، والملفات خارج المجلدات الفرعية كل واحد كتاب.
  List<List<File>> get _byFolder {
    final out = <List<File>>[], at = <String, List<File>>{};
    for (final f in _pages) {
      final p = f.parent.path;
      if (p == Directory(_dir).path) {
        out.add([f]);
      } else if (at.containsKey(p)) {
        at[p]!.add(f);
      } else {
        out.add(at[p] = [f]);
      }
    }
    return at.isEmpty ? const [] : out;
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
        if (_groups[w.$1].isEmpty) {
          _groups.removeAt(w.$1);
          _nextOriginal = true;
        }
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

  /// صورة مختارة تصير أصل كتابها، والأصل السابق مرفق.
  void _star(File f) {
    final w = _where(f);
    if (w == null) return;
    setState(() => _groups[w.$1].insert(0, _groups[w.$1].removeAt(w.$2)));
  }

  String _label(int i) {
    if (!_marking) return i == 0 ? 'الأصل' : 'مرفق $i';
    final w = _where(_pages[i]);
    if (w == null) return '';
    final name = w.$2 == 0 ? 'الأصل' : 'مرفق ${w.$2}';
    return _groups.length == 1 ? name : 'كتاب ${w.$1 + 1} • $name';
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
        title: Text('${widget.browse ? 'من مجلد أو قرص' : 'الماسح الضوئي'} — ${widget.kind.label}'),
        actions: [
          if (widget.browse) OnBar(child: IconButton(key: const Key('scanner_refresh'), tooltip: 'تحديث', icon: const Icon(Icons.refresh_rounded), onPressed: _busy ? null : _start)),
          if (widget.onChangeDir != null)
            OnBar(child: IconButton(key: const Key('scanner_change_dir'), tooltip: widget.browse ? 'اختيار مجلد آخر' : 'تغيير مجلد الماسح الضوئي', icon: const Icon(Icons.folder_open_rounded), onPressed: _busy ? null : _changeDir)),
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
                      widget.browse
                          ? 'اضغط على صورة الكتاب الأصل أولاً ⭐ ثم على مرفقاته. لكتاب آخر اضغط «أصل جديد». ملفاتك تبقى في مكانها.'
                          : 'تصل كل ورقة إلى هنا تلقائياً: الأولى الأصل ⭐ والباقي مرفقاته. أو اضغط على الصور التي تريدها: الأصل أولاً ثم مرفقاته.',
                      style: theme.textTheme.bodySmall),
                  Text('${widget.browse ? 'المجلد' : 'مجلد الماسح الضوئي'}: ${ltr(_dir)}', key: const Key('scanner_dir'), style: theme.textTheme.bodySmall),
                  if (_missing) Text(widget.browse ? 'المجلد غير موجود: تأكد من توصيل القرص' : 'المجلد غير موجود: تأكد من توصيل الماسح الضوئي واختر مجلده', style: TextStyle(color: theme.colorScheme.error)),
                  if (_w.oldCount > 0)
                    TextButton.icon(
                      key: const Key('scanner_take_old'),
                      icon: const Icon(Icons.history_rounded),
                      label: Text(widget.browse ? '${counted(_w.oldCount, 'ملف')} أُضيفت من قبل: اعرضها' : 'في المجلد ${counted(_w.oldCount, 'ورقة', adj: 'سابق')}: أضفها أيضاً'),
                      onPressed: () => setState(() {
                        _w.includeOld();
                        if (widget.browse) {
                          _polls = 0;
                          _timer?.cancel();
                          _timer = Timer.periodic(widget.interval, (_) => _poll());
                        }
                      }),
                    ),
                  if (_w.tooMany) Text('في المجلد أكثر من ${ScannerWatch.browseMax} ملف: تُعرض أول دفعة. الأفضل اختيار مجلد أصغر', style: TextStyle(color: theme.colorScheme.error)),
                  if (_added > 0) Text('أُضيفت ${counted(_added, 'وثيقة')}', key: const Key('scanner_added'), style: TextStyle(color: theme.colorScheme.primary)),
                ]),
              ),
            ),
            if (_groups.isNotEmpty)
              Row(children: [
                Expanded(
                  child: SegmentedButton<bool>(
                    key: const Key('scanner_mark_mode'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, icon: Icon(Icons.attach_file_rounded), label: Text('مرفق')),
                      ButtonSegment(value: true, icon: Icon(Icons.star_rounded), label: Text('أصل جديد')),
                    ],
                    selected: {_nextOriginal},
                    onSelectionChanged: _busy ? null : (v) => setState(() => _nextOriginal = v.first),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  key: const Key('scanner_clear'),
                  tooltip: 'إلغاء الاختيار',
                  icon: const Icon(Icons.deselect_rounded),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _groups.clear();
                            _nextOriginal = true;
                          }),
                ),
              ]),
            const SizedBox(height: 8),
            Expanded(
              child: n == 0
                  ? Center(
                      key: const Key('scanner_waiting'),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (!widget.browse || _polls < 2) const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                        const SizedBox(height: 12),
                        Text(!widget.browse ? 'بانتظار الماسح الضوئي…' : (_polls < 2 ? 'يُقرأ المجلد…' : 'لا صور ولا ملفات PDF جديدة في هذا المجلد')),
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
                            behavior: HitTestBehavior.opaque,
                            onTap: _busy ? null : () => _tapMark(_pages[i]),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    width: 3,
                                    color: !_marking || w == null
                                        ? Colors.transparent
                                        : isOrig
                                            ? const Color(0xFFE8B23F)
                                            : theme.colorScheme.primary),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(_shown(_pages[i]),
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
                            top: 6,
                            start: 6,
                            child: IgnorePointer(child: PageMark(key: Key('scanner_mark_$i'), index: _marking ? w?.$2 : i)),
                          ),
                          if (_label(i).isNotEmpty)
                            PositionedDirectional(
                              bottom: 4,
                              start: 4,
                              end: 44,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(8)),
                                  child: Text(_label(i), key: Key('scanner_label_$i'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                                ),
                              ),
                            ),
                          PositionedDirectional(bottom: 0, end: 0, child: PageZoomButton(
                                  key: Key('scanner_zoom_$i'),
                                  page: _shown(_pages[i]),
                                  title: _pages[i].path.split(RegExp(r'[\\/]')).last,
                                  onTurn: _pages[i].path.toLowerCase().endsWith('.pdf')
                                      ? null
                                      : () {
                                          final of = _pages[i].path;
                                          return (File n) => setState(() => _turned[of] = n);
                                        }())),
                          // النجمة: تنقل الأصل لهذه الصورة، والأصل السابق يصير مرفقاً
                          if (_marking ? (w != null && w.$2 > 0) : i > 0)
                            PositionedDirectional(
                              top: 42,
                              start: 1,
                              child: IconButton.filledTonal(
                                key: Key('scanner_original_$i'),
                                tooltip: 'اجعلها الأصل',
                                visualDensity: VisualDensity.compact,
                                iconSize: 20,
                                icon: const Icon(Icons.star_outline_rounded),
                                onPressed: _busy
                                    ? null
                                    : () => _marking
                                        ? _star(_pages[i])
                                        : setState(() {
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
                                tooltip: widget.browse ? 'أزلها من القائمة (الملف يبقى مكانه)' : 'أزلها (تبقى في مجلد الماسح الضوئي)',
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
            if (_groups.isNotEmpty)
              FilledButton.icon(
                key: const Key('scanner_add_marked'), style: saveFilled(context),
                icon: const Icon(Icons.library_add_check_rounded),
                label: Text(_groups.length > 1
                    ? 'إضافة المختار (${counted(_groups.length, 'كتاب')})'
                    : _groups.single.length == 1
                        ? 'إضافة الكتاب بلا مرفقات'
                        : 'إضافة الكتاب مع ${counted(_groups.single.length - 1, 'مرفق', gen: true)}'),
                onPressed: _busy ? null : () => _add([for (final g in _groups) List<File>.of(g)], true),
              )
            else ...[
              if (!widget.browse || n == 1)
                FilledButton.icon(
                  key: const Key('scanner_one_doc'), style: saveFilled(context),
                  icon: const Icon(Icons.description_rounded),
                  label: Text(n <= 1 ? 'إضافة الكتاب' : 'كتاب واحد مع مرفقاته (${counted(n, 'ورقة')})'),
                  onPressed: n == 0 || _busy ? null : () => _add([List<File>.of(_pages)], _userOriginal),
                )
              else if (n > 1)
                const Text('أو أضف الكل دفعة واحدة:', textAlign: TextAlign.center),
              if (widget.browse && _byFolder.length > 1) ...[
                const SizedBox(height: 6),
                FilledButton.tonalIcon(
                  key: const Key('scanner_by_folder'),
                  icon: const Icon(Icons.folder_copy_rounded),
                  label: Text('كل مجلد كتاب مع مرفقاته (${counted(_byFolder.length, 'كتاب')})'),
                  onPressed: _busy ? null : () => _add(_byFolder, false),
                ),
              ],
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
