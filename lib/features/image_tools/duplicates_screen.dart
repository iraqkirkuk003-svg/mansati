import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/image/duplicates.dart';
import '../archive/device_folder.dart';
import '../common/pick.dart';
import '../common/danger.dart';

/// سلة المكررات داخل بيانات البرنامج (لا تظهر في المعرض).
Future<DupTrash> dupTrash() async => DupTrash(Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}dup_trash'));

/// يرجع صورة من سلة المكررات إلى مكانها (أو إلى «ملفاتي» إذا كانت منها). [back]: مسارات ما رجع إلى الجهاز، يفهرسها المعرض.
Future<bool> restoreDup(Map<String, dynamic> e, {List<String>? back}) async {
  try {
    final trash = await dupTrash();
    if (e['store'] == true) {
      await (await FileStore.instance()).addFile('${e['name']}', trash.fileOf(e).path, move: true);
      await trash.forget(e);
      return true;
    }
    final at = await trash.restore(e);
    back == null ? await DeviceFolder.scan([at]) : back.add(at);
    return true;
  } catch (_) {
    return false;
  }
}

/// مجلدات الصور المعتادة الموجودة على هذا الجهاز.
List<String> usualImageDirs({Map<String, String>? env}) {
  final s = Platform.pathSeparator;
  final dirs = Platform.isAndroid
      ? [
          for (final d in ['DCIM', 'Pictures', 'Download', 'Android/media/com.whatsapp/WhatsApp/Media', 'Android/media/com.whatsapp.w4b/WhatsApp Business/Media', 'WhatsApp/Media', 'Telegram']) '/storage/emulated/0/$d',
        ]
      : [
          if ((env ?? Platform.environment)[Platform.isWindows ? 'USERPROFILE' : 'HOME'] case final h?)
            for (final d in ['Pictures', 'Downloads', 'Desktop', 'OneDrive${s}Pictures', 'OneDrive${s}Desktop']) '$h$s$d',
        ];
  return [for (final d in dirs) if (Directory(d).existsSync()) d];
}

/// الصور المكررة: اختيار المكان، البحث، مراجعة المجموعات، وحذف الزائد إلى سلة يمكن الاسترجاع منها.
class DuplicatesScreen extends StatefulWidget {
  const DuplicatesScreen({super.key, this.files});

  /// صور محددة مسبقاً (يبدأ البحث فيها مباشرة).
  final List<DupFile>? files;

  @override
  State<DuplicatesScreen> createState() => DuplicatesScreenState();
}

enum DupFilter { all, exact, similar }

class DuplicatesScreenState extends State<DuplicatesScreen> {
  bool similar = true;
  DupResult? result;
  int scanned = 0;
  final selected = <DupFile>{};
  DupFilter filter = DupFilter.all;
  int _trash = 0;

  List<DupGroup> get groups => result?.groups ?? const [];
  List<DupGroup> get shown => [for (final g in groups) if (filter == DupFilter.all || g.exact == (filter == DupFilter.exact)) g];

  @override
  void initState() {
    super.initState();
    _countTrash(clean: true);
    if (widget.files case final f?) WidgetsBinding.instance.addPostFrameCallback((_) => scan(f));
  }

  Future<void> _countTrash({bool clean = false}) async {
    final t = await dupTrash();
    if (clean) await t.empty(age: const Duration(days: 30));
    final n = (await t.items()).length;
    if (mounted) setState(() => _trash = n);
  }

  void _snack(String t, {SnackBarAction? action}) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t), action: action, duration: Duration(seconds: action == null ? 4 : 10)));

  Future<void> _device() async {
    if (Platform.isAndroid) {
      final i = await DeviceFolder.info();
      if (!mounted) return;
      if (i != null && !i.granted) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('إذن الوصول إلى الصور'),
            content: const Text('يحتاج البحث في صور الهاتف كلها وحذف المكرر منها إلى إذن «الوصول إلى كل الملفات». يفتح الآن إعداد الهاتف: فعّله لنيكسا ثم ارجع واضغط الزر مرة ثانية.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(key: const Key('dup_perm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('فتح الإعداد')),
            ],
          ),
        );
        if (ok == true) await DeviceFolder.request();
        return;
      }
    }
    final dirs = usualImageDirs();
    if (dirs.isEmpty) return _snack('لم توجد مجلدات صور معتادة. اختر مجلداً');
    await _scanDirs(dirs);
  }

  Future<void> _folder() async {
    final d = await FilePicker.getDirectoryPath(dialogTitle: 'اختر مجلد الصور');
    if (d != null && mounted) await _scanDirs([d]);
  }

  Future<void> _store() async {
    final s = await FileStore.instance();
    await scan([for (final f in s.files) if (f.kind == FileKind.image) DupFile(f.path, f.size, f.added, name: f.name, storeId: f.id)]);
  }

  Future<void> _scanDirs(List<String> dirs) async {
    final support = (await getApplicationSupportDirectory()).path;
    if (!mounted) return;
    await _run((task) async {
      task.update(0, 0, 'البحث عن الصور…');
      final l = await listImages(dirs, skip: [support], onFound: (n) => task.update(0, 0, 'وُجدت ${imagesCount(n)}'), cancelled: () => task.cancelled);
      task.check();
      return l;
    });
  }

  Future<void> scan(List<DupFile> files) => _run((_) async => files);

  Future<void> _run(Future<List<DupFile>> Function(ProgressTask task) list) async {
    var n = 0;
    final r = await runTask<DupResult>(context, 'جارٍ البحث عن الصور المكررة…', (task) async {
      final files = await list(task);
      n = files.length;
      return findDuplicates(files, similar: similar, check: task.check, progress: (f, what) => task.fraction(f, showNumber(what)));
    }, allowBackground: false);
    if (r == null || !mounted) return;
    setState(() {
      result = r;
      scanned = n;
      filter = DupFilter.all;
      selected.clear();
      _pickExtra(onlyExact: true);
    });
  }

  /// تحديد الزائد في كل مجموعة (الأوضح يبقى). المتشابهة تُترك لنظر المستخدم إلا إذا طلبها.
  void _pickExtra({required bool onlyExact}) {
    selected.clear();
    for (final g in groups) {
      if (g.exact || !onlyExact) selected.addAll(g.files.skip(1));
    }
  }

  void toggle(DupGroup g, DupFile f) {
    if (!selected.contains(f) && g.files.where((x) => !selected.contains(x)).length <= 1) {
      return _snack('تبقى صورة واحدة على الأقل من كل مجموعة');
    }
    setState(() => selected.contains(f) ? selected.remove(f) : selected.add(f));
  }

  Future<void> removeSelected() async {
    final l = selected.toList();
    if (l.isEmpty) return;
    final size = l.fold(0, (a, f) => a + f.size);
    var forever = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('حذف ${imagesCount(l.length)} من المكرر؟'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('الحجم ${(formatSize(size))}. تبقى نسخة واحدة على الأقل من كل صورة.'),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('dup_forever'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: forever,
              title: const Text('حذف نهائي بلا استرجاع'),
              subtitle: Text(forever ? 'تتوفر المساحة فوراً' : 'تنتقل إلى سلة المكررات 30 يوماً، والمساحة تتوفر عند إفراغها'),
              onChanged: (v) => set(() => forever = v!),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(style: dangerFilled(ctx), key: const Key('dup_delete_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final trash = await dupTrash();
    final store = l.any((f) => f.storeId != null) ? await FileStore.instance() : null;
    if (!mounted) return;
    final gone = <DupFile>{}, ids = <String>{};
    Object? err;
    await runTask<bool>(context, forever ? 'جارٍ الحذف…' : 'جارٍ النقل إلى السلة…', (task) async {
      for (var i = 0; i < l.length; i++) {
        if (task.cancelled) break;
        task.update(i, l.length, showNumber('${i + 1} من ${l.length}'));
        final f = l[i];
        try {
          forever ? await File(f.path).delete() : ids.add(await trash.put(f));
          gone.add(f);
          final s = store?.files.where((x) => x.id == f.storeId).firstOrNull;
          if (s != null) await store!.remove(s);
        } catch (e) {
          err = e;
        }
      }
      return true;
    }, allowBackground: false);
    await DeviceFolder.scan([for (final f in gone) if (f.storeId == null) f.path]);
    if (!mounted) return;
    setState(() {
      selected.removeAll(gone);
      result = DupResult([
        for (final g in groups)
          if (g.files.where((f) => !gone.contains(f)).toList() case final left when left.length > 1) DupGroup(left, exact: g.exact),
      ], result!.unread);
    });
    await _countTrash();
    if (!mounted) return;
    final failed = l.length - gone.length;
    _snack(
      '${forever ? 'حُذفت' : 'انتقلت إلى السلة'} ${imagesCount(gone.length)}${failed == 0 || err == null ? '' : '، وتعذّرت ${showNumber('$failed')}: ${friendlyError(err!)}'}',
      action: ids.isEmpty ? null : SnackBarAction(label: 'تراجع', onPressed: () => _restore(ids)),
    );
  }

  Future<int> _restore(Set<String>? ids) async {
    final trash = await dupTrash();
    final back = <String>[];
    var n = 0, bad = 0;
    for (final e in await trash.items()) {
      if (ids != null && !ids.contains(e['id'])) continue;
      await restoreDup(e, back: back) ? n++ : bad++;
    }
    await DeviceFolder.scan(back);
    await _countTrash();
    if (mounted) _snack('رجعت ${imagesCount(n)} إلى مكانها${bad == 0 ? '' : '، وتعذّرت ${showNumber('$bad')}'}');
    return n;
  }

  Future<void> _openTrash() async {
    final trash = await dupTrash();
    final items = await trash.items();
    if (!mounted) return;
    final what = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('سلة المكررات (${showNumber('${items.length}')})', style: Theme.of(ctx).textTheme.titleLarge),
            Text('الحجم ${(formatSize(items.fold(0, (a, e) => a + (e['size'] as num).toInt())))} — تُحذف وحدها بعد 30 يوماً'),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final e in items.reversed)
                  ListTile(
                    leading: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(trash.fileOf(e), width: 48, height: 48, cacheWidth: 120, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported_outlined))),
                    title: Text('${e['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(formatSize((e['size'] as num).toInt())),
                    trailing: IconButton(key: Key('dup_back_${e['id']}'), tooltip: 'إرجاع', icon: const Icon(Icons.restore_rounded), onPressed: () => Navigator.pop(ctx, '${e['id']}')),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(child: FilledButton.tonal(key: const Key('dup_back_all'), onPressed: () => Navigator.pop(ctx, 'all'), child: const Text('إرجاع الكل'))),
                const SizedBox(width: 10),
                Expanded(child: OutlinedButton(key: const Key('dup_empty'), style: dangerPlain(ctx), onPressed: () => Navigator.pop(ctx, 'empty'), child: const Text('إفراغ السلة'))),
              ]),
            ),
          ]),
        ),
      ),
    );
    if (what == null || !mounted) return;
    if (what == 'empty') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(title: const Text('إفراغ السلة؟'), content: Text('تُحذف ${imagesCount(items.length)} نهائياً ولا يمكن إرجاعها.'), actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(style: dangerFilled(ctx), key: const Key('dup_empty_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف نهائي')),
        ]),
      );
      if (ok != true) return;
      final n = await trash.empty();
      await _countTrash();
      if (mounted) _snack('حُذفت ${imagesCount(n)} نهائياً');
      return;
    }
    await _restore(what == 'all' ? null : {what});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('الصور المكررة'),
          actions: [
            if (_trash > 0)
              IconButton(
                key: const Key('dup_trash'),
                tooltip: 'سلة المكررات',
                onPressed: _openTrash,
                icon: Badge(label: Text(showNumber('$_trash')), child: const Icon(Icons.delete_outline_rounded)),
              ),
            if (result != null) IconButton(key: const Key('dup_again'), tooltip: 'بحث جديد', onPressed: () => setState(() => result = null), icon: const Icon(Icons.search_rounded)),
          ],
        ),
        body: result == null ? _setup() : (groups.isEmpty ? _none() : _list()),
        bottomNavigationBar: result == null || groups.isEmpty ? null : _bar(),
      );

  Widget _setup() {
    final cs = Theme.of(context).colorScheme;
    Widget source(String key, IconData icon, String title, String sub, VoidCallback f) => Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            key: Key(key),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: CircleAvatar(backgroundColor: cs.primaryContainer, foregroundColor: cs.onPrimaryContainer, child: Icon(icon)),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(sub),
            onTap: f,
          ),
        );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('مع المتشابهة'), icon: Icon(Icons.auto_awesome_motion_rounded)),
              ButtonSegment(value: false, label: Text('المتطابقة فقط'), icon: Icon(Icons.difference_rounded)),
            ],
            selected: {similar},
            onSelectionChanged: (v) => setState(() => similar = v.first),
          ),
          const SizedBox(height: 8),
          Text(
            similar ? 'المتشابهة: الصورة نفسها بحجم أو جودة أو إضاءة أخرى، مثل نسخة واتساب من صورة الكاميرا. تراجعها بنفسك قبل الحذف.' : 'المتطابقة: الملف نفسه مكرر حرفياً ولو باسم آخر. أسرع في البحث.',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          source('dup_device', Platform.isAndroid ? Icons.smartphone_rounded : Icons.computer_rounded, Platform.isAndroid ? 'صور الهاتف كلها' : 'صور الحاسبة', Platform.isAndroid ? 'الكاميرا، الصور، التنزيلات، واتساب، تلغرام' : 'الصور، التنزيلات، سطح المكتب', _device),
          source('dup_folder', Icons.folder_open_rounded, 'مجلد تختاره', 'مع كل المجلدات التي بداخله', _folder),
          source('dup_store', Icons.inventory_2_rounded, 'صوري في نيكسا', 'الصور المحفوظة في القارئ', _store),
        ]),
      ),
    );
  }

  Widget _none() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(scanned == 0 ? Icons.image_search_rounded : Icons.verified_rounded, size: 72, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 14),
            Text(scanned == 0 ? 'لا توجد صور في هذا المكان' : 'لا توجد صور مكررة', key: const Key('dup_none'), style: Theme.of(context).textTheme.titleLarge),
            if (scanned > 0) Text('فُحصت ${imagesCount(scanned)}${result!.unread == 0 ? '' : '، منها ${showNumber('${result!.unread}')} لا يمكن قراءة شكلها'}'),
            const SizedBox(height: 16),
            FilledButton(key: const Key('dup_new'), onPressed: () => setState(() => result = null), child: const Text('بحث في مكان آخر')),
          ]),
        ),
      );

  Widget _list() {
    final list = shown, ex = groups.where((g) => g.exact).length;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Row(children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (f, t, n) in [(DupFilter.all, 'الكل', groups.length), (DupFilter.exact, 'متطابقة', ex), (DupFilter.similar, 'متشابهة', groups.length - ex)])
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(key: Key('dup_f_${f.name}'), label: Text('$t (${showNumber('$n')})'), selected: filter == f, onSelected: (_) => setState(() => filter = f)),
                  ),
              ]),
            ),
          ),
          PopupMenuButton<String>(
            key: const Key('dup_pick'),
            tooltip: 'التحديد',
            icon: const Icon(Icons.checklist_rounded),
            onSelected: (v) => setState(() => v == 'none' ? selected.clear() : _pickExtra(onlyExact: v == 'exact')),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'exact', child: Text('الزائد في المتطابقة فقط')),
              PopupMenuItem(value: 'all', child: Text('الزائد في كل المجموعات')),
              PopupMenuItem(value: 'none', child: Text('إلغاء التحديد')),
            ],
          ),
        ]),
      ),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('لا توجد مجموعات من هذا النوع'))
            : ListView.builder(padding: const EdgeInsets.fromLTRB(12, 4, 12, 16), itemCount: list.length, itemBuilder: (_, i) => _group(list[i], i)),
      ),
    ]);
  }

  Widget _group(DupGroup g, int i) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: Key('dup_group_$i'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(g.exact ? Icons.difference_rounded : Icons.auto_awesome_motion_rounded, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(child: Text('${g.exact ? 'متطابقة' : 'متشابهة'} — ${imagesCount(g.files.length)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
            Text((formatSize(g.extra)), style: TextStyle(color: cs.onSurfaceVariant)),
          ]),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (_, b) {
            // ثلاث صور في سطر الهاتف، وأكثر في الشاشة العريضة، بلا فراغ جانبي
            final n = math.max(3, (b.maxWidth / 160).floor()), w = ((b.maxWidth - 10 * (n - 1)) / n).floorToDouble();
            return Wrap(spacing: 10, runSpacing: 12, children: [for (final (k, f) in g.files.indexed) _tile(g, f, k, i, w)]);
          }),
        ]),
      ),
    );
  }

  Widget _tile(DupGroup g, DupFile f, int k, int gi, double w) {
    final cs = Theme.of(context).colorScheme;
    final on = selected.contains(f);
    return SizedBox(
      width: w,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(children: [
          InkWell(
            key: Key('dup_open_${gi}_$k'),
            onTap: () => _view(g, k),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(on ? Colors.black54 : Colors.transparent, BlendMode.srcATop),
                child: Image.file(File(f.path), width: w, height: w, cacheWidth: 300, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(width: w, height: w, color: cs.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined))),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 0,
            child: IconButton(
              key: Key('dup_sel_${gi}_$k'),
              tooltip: on ? 'إبقاء' : 'تحديد للحذف',
              onPressed: () => toggle(g, f),
              icon: Icon(on ? Icons.delete_rounded : Icons.check_circle_rounded, color: on ? const Color(0xFFFF6B6B) : const Color(0xFF43C17A), shadows: const [Shadow(blurRadius: 6, color: Colors.black)]),
            ),
          ),
          if (k == 0)
            PositionedDirectional(
              bottom: 6,
              start: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: const Color(0xCC000000), borderRadius: BorderRadius.circular(10)),
                child: const Text('الأوضح', style: TextStyle(color: Colors.white, fontSize: 11.5)),
              ),
            ),
        ]),
        const SizedBox(height: 4),
        Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
        Text([if (f.width > 0) ltr('${f.width}×${f.height}'), formatSize(f.size)].join(' • '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
        Text(f.storeId != null ? 'في نيكسا' : f.folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
      ]),
    );
  }

  /// مقارنة بالحجم الكامل: التنقل بين نسخ المجموعة بنفس التكبير.
  Future<void> _view(DupGroup g, int k) async {
    final zoom = TransformationController();
    var at = k;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final f = g.files[at], on = selected.contains(f);
        return Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: SafeArea(
            child: Column(children: [
              Row(children: [
                IconButton(key: const Key('dup_close'), tooltip: 'إغلاق', color: Colors.white, onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                Expanded(child: Text('${showNumber('${at + 1}')} من ${showNumber('${g.files.length}')} — ${f.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
                TextButton.icon(
                  key: const Key('dup_view_sel'),
                  onPressed: () {
                    toggle(g, f);
                    set(() {});
                  },
                  icon: Icon(on ? Icons.delete_rounded : Icons.check_circle_rounded, color: on ? const Color(0xFFFF6B6B) : const Color(0xFF43C17A)),
                  label: Text(on ? 'للحذف' : 'تبقى', style: const TextStyle(color: Colors.white)),
                ),
              ]),
              Expanded(
                child: InteractiveViewer(
                  transformationController: zoom,
                  maxScale: 12,
                  child: Center(child: Image.file(File(f.path), gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 80))),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text([if (f.width > 0) ltr('${f.width}×${f.height}'), formatSize(f.size), ltr('${f.modified.year}/${f.modified.month}/${f.modified.day}')].join('  •  '), style: const TextStyle(color: Colors.white70)),
              ),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(key: const Key('dup_prev'), tooltip: 'السابقة', color: Colors.white, onPressed: () => set(() => at = (at - 1) % g.files.length), icon: const Icon(Icons.chevron_left_rounded, size: 34)),
                const SizedBox(width: 40),
                IconButton(key: const Key('dup_next'), tooltip: 'التالية', color: Colors.white, onPressed: () => set(() => at = (at + 1) % g.files.length), icon: const Icon(Icons.chevron_right_rounded, size: 34)),
              ]),
            ]),
          ),
        );
      }),
    );
    zoom.dispose();
  }

  Widget _bar() {
    final size = selected.fold(0, (a, f) => a + f.size);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: FilledButton.icon(
          key: const Key('dup_delete'),
          onPressed: selected.isEmpty ? null : removeSelected,
          icon: const DangerIcon(Icons.delete_outline_rounded),
          label: Text(selected.isEmpty ? 'حدّد الصور الزائدة للحذف' : 'حذف المحدد (${showNumber('${selected.length}')}) • ${(formatSize(size))}', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
