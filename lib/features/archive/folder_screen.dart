import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../common/pick.dart' show messengerOf;
import '../../glass.dart';
import '../common/pick_files.dart';
import '../common/ui.dart' show wideLayoutWidth;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../../core/work/background_work.dart';
import '../common/output.dart';
import '../ids/scan_editor.dart' show scanPagesAuto;
import 'archive_ctx.dart';
import 'doc_screen.dart';
import 'folder_rename_ui.dart';
import 'forms_delete_screen.dart';
import 'forms_issue_banner.dart';
import 'manual_doc_screen.dart';
import 'scanner_inbox_screen.dart';
import 'templates_ui.dart';
import '../common/search_box.dart';
import '../../core/ar_text.dart';
import '../common/hint.dart';
import '../../core/archive/folder_refs.dart' show laterYear;

enum _Filter { all, outgoing, incoming, pending }

/// اضبارة: إضافة وثيقة صادرة أو واردة (بنفس المجلد)، الوثائق بالتسلسل، والجديدة مميزة لحد الاعتماد.
class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.ctx, required this.folder});
  final ArchiveCtx ctx;
  final ArchiveFolder folder;
  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  _Filter _filter = _Filter.all;
  String _query = '';
  bool _busy = false;
  Map<String, int> _seq = const {};
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ArchiveStore get s => widget.ctx.store;

  void _snack(String m) {
    messengerOf(mounted ? context : null)?.showSnackBar(SnackBar(content: Text(m)));
  }

  /// مصدر الوثيقة: ماسح الهاتف، صور أو PDF. كل ملف/مسح = وثيقة (الصفحة الأولى أساس والباقي مرفقات).
  Future<void> _add(DocKind kind) async {
    final src = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('إضافة وثيقة ${kind.label} إلى إضبارة «${widget.folder.name}»', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (Platform.isAndroid)
            ListTile(
              key: const Key('archive_src_scan'),
              leading: const Icon(Icons.document_scanner_rounded),
              title: const Text('ماسح الهاتف'),
              subtitle: const Text('أكثر من صفحة؟ تحدّد الأصل والمرفقات بعد المسح'),
              onTap: () => Navigator.pop(ctx, 'scan'),
            ),
          ListTile(
            key: const Key('archive_src_scanner'),
            leading: const Icon(Icons.scanner_rounded),
            title: const Text('سحب من جهاز الأرشيف (الماسح الضوئي)'),
            subtitle: const Text('يسحب الأوراق من مجلد الماسح الضوئي، ويضع كل كتاب في إضبارته، ويُرحَّل المكتمل إلى النموذج'),
            onTap: () => Navigator.pop(ctx, 'scanner'),
          ),
          ListTile(
            key: const Key('archive_src_single'),
            leading: const Icon(Icons.description_rounded),
            title: const Text('كتاب (مع مرفقاته إن وُجدت)'),
            subtitle: const Text('حدّد صورة الكتاب ومرفقاته دفعة واحدة: أول صورة تختارها هي الأصل ⭐ (ويمكنك تغييرها)'),
            onTap: () => Navigator.pop(ctx, 'single'),
          ),
          ListTile(
            key: const Key('archive_src_with_att'),
            leading: const Icon(Icons.picture_as_pdf_rounded),
            title: const Text('كتاب من ملف PDF أو من الملفات'),
            subtitle: const Text('الطريقة نفسها من مدير الملفات (PDF أو صور): أول ملف هو الأصل والباقي مرفقات'),
            onTap: () => Navigator.pop(ctx, 'withAtt'),
          ),
          ListTile(
            key: const Key('archive_src_many_att'),
            leading: const Icon(Icons.library_add_rounded),
            title: const Text('عدة كتب مع مرفقاتها'),
            subtitle: const Text('كل كتاب مع مرفقاته: يرتّبها البرنامج من «المرفقات» و«إلى/» وأنت تراجعها'),
            onTap: () => Navigator.pop(ctx, 'manyAtt'),
          ),
          ListTile(
            key: const Key('archive_src_files'),
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('عدة كتب بدون مرفقات'),
            subtitle: const Text('اختر مجموعة كتب دفعة واحدة (عشرة مثلاً): يُقرأ كل كتاب ويملأ النموذج، ويُرحَّل المكتمل تلقائياً'),
            onTap: () => Navigator.pop(ctx, 'files'),
          ),
          ListTile(
            key: const Key('archive_src_manual'),
            leading: const Icon(Icons.edit_note_rounded),
            title: const Text('كتابة يدوية (بدون صورة)'),
            subtitle: const Text('تكتب الرقم والتاريخ والوحدة والموضوع، فتُرحَّل إلى النموذج'),
            onTap: () => Navigator.pop(ctx, 'manual'),
          ),
        ])),
      ),
    );
    if (src == null || !mounted) return;
    if (src == 'manual') {
      final c = widget.ctx;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ManualDocScreen(ctx: c, yearId: c.store.yearOf(c.store.sectionOf(widget.folder)).id, folder: widget.folder, kind: kind),
        ),
      );
      if (mounted) setState(() {});
      return;
    }
    if (src == 'scanner') {
      await _fromScanner(kind);
      return;
    }
    final groups = <List<File>>[];
    if (src == 'scan') {
      final pages = await scanPagesAuto(context);
      if (pages.isEmpty) return;
      final files = <File>[];
      for (var i = 0; i < pages.length; i++) {
        final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}scan_${DateTime.now().microsecondsSinceEpoch}_$i.jpg');
        await f.writeAsBytes(pages[i]);
        files.add(f);
      }
      groups.add(files);
    } else {
      final picked = src == 'single'
          ? await pickImagesOf(title: 'اختر الكتاب ومرفقاته')
          : await pickFilesOf(
        ext: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'],
        title: switch (src) {
          'single' => 'اختر الكتاب',
          'withAtt' => 'اختر الكتاب ومرفقاته',
          'manyAtt' => 'اختر الكتب ومرفقاتها',
          _ => 'اختر الكتب',
        },
      );
      // نسخة مؤقتة من كل ملف (الأصل ما يتغير، وبعض الأجهزة ما تعطي مسار مباشر)
      final paths = <String>[];
      for (final pf in picked) {
        final t = File('${Directory.systemTemp.path}${Platform.pathSeparator}in_${DateTime.now().microsecondsSinceEpoch}_${safeName(pf.name)}');
        await t.writeAsBytes(await pf.readAsBytes());
        paths.add(t.path);
      }
      if (paths.isEmpty) return;
      if (src == 'single' || src == 'withAtt') {
        // كتاب ويه مرفقاته بخطوة وحدة: كلشي وثيقة وحدة، أول وحدة اختارها = الأصل ⭐
        final pages = await pagesFromFiles(paths);
        if (pages.length == 1) {
          await _ingest(kind, [pages], route: true, autoApprove: true);
          return;
        }
        if (!mounted) return;
        final ordered = await Navigator.push<List<List<File>>>(
            context, MaterialPageRoute(builder: (_) => GroupPagesScreen(groups: [pages], kind: kind, oneDoc: true)));
        if (ordered == null || ordered.isEmpty) return;
        await _ingest(kind, ordered, route: true, autoApprove: true, keepOriginal: true);
        return;
      }
      for (final p in paths) {
        groups.add(await pagesFromFiles([p]));
      }
      // عدة كتب بدون مرفقات: كل ملف وثيقة، بدون شاشة التقسيم
      if (src == 'files') {
        await _ingest(kind, groups, route: true, autoApprove: true);
        return;
      }
    }
    // أكثر من صفحة: المستخدم يحدد كل صفحة أساسية (وثيقة جديدة) لو مرفق للي قبلها
    final total = groups.fold<int>(0, (a, g) => a + g.length);
    if (total > 1) {
      if (!mounted) return;
      final regrouped = await Navigator.push<List<List<File>>>(
          context,
          MaterialPageRoute(
              builder: (_) => GroupPagesScreen(
                    groups: groups,
                    kind: kind,
                    oneDoc: src == 'withAtt',
                    ownNames: s.ownNames,
                    textReader: (f) async {
                      final e = await widget.ctx.engine();
                      return e == null ? null : _pageText(e, f);
                    },
                  )));
      if (regrouped == null || regrouped.isEmpty) return;
      groups
        ..clear()
        ..addAll(regrouped);
    }
    await _ingest(kind, groups, route: true, autoApprove: true);
  }

  static const scannerDirKey = 'archive_scanner_dir';

  Future<String?> _pickScannerDir() async {
    final d = await FilePicker.getDirectoryPath(dialogTitle: 'اختر المجلد الذي يحفظ فيه الماسح الضوئي');
    if (d == null) return null;
    await (await SharedPreferences.getInstance()).setString(scannerDirKey, d);
    return d;
  }

  /// جهاز الأرشيف (السكنر): أول مرة يختار مجلده (ينحفظ)، وبعدها يسحب منه مباشرة.
  Future<void> _fromScanner(DocKind kind) async {
    var dir = (await SharedPreferences.getInstance()).getString(scannerDirKey);
    if (dir == null || !await Directory(dir).exists()) dir = await _pickScannerDir();
    if (dir == null || !mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ScannerInboxScreen(
                  dir: dir!,
                  kind: kind,
                  folderName: widget.folder.name,
                  onChangeDir: _pickScannerDir,
                  onAdd: (groups, keepOriginal) => _addScanned(kind, groups, keepOriginal),
                )));
    if (mounted) setState(() {});
  }

  /// أوراق السكنر ← وثائق: كل مجموعة كتاب (أول ورقة الأصل والباقي مرفقاته).
  /// كل كتاب ينحفظ باضبارته، والكامل بدون شك يترحّل.
  Future<int> _addScanned(DocKind kind, List<List<File>> files, bool keepOriginal) async {
    final groups = <List<File>>[];
    for (final g in files) {
      groups.add(await pagesFromFiles([for (final f in g) f.path]));
    }
    return _ingest(kind, groups, route: true, autoApprove: true, keepOriginal: keepOriginal);
  }

  Future<String> _pageText(OcrEngine engine, File f) async => (await _pageOcr(engine, f)).text;

  Future<OcrResult> _pageOcr(OcrEngine engine, File f) => readFileOcr(engine, f);

  /// كل وثيقة لحالها: تنحفظ، تنقرى حسب الشكل المتعلّم (إذا موجود)، وتبقى «جديدة» لحد الاعتماد.
  /// فشل وحدة ما يوقف الباقي.
  /// [route]: كل كتاب ينحفظ باضبارته حسب رقمها المقروء (بنفس السنة)، والي ما يطابق يبقى هنا.
  /// [autoApprove]: الكتاب الي انقرى كامل بدون أي شك يعتمد ويترحّل بالنموذج وحده؛ الباقي يبقى «جديد» للمراجعة.
  /// [keepOriginal]: أول صفحة هي الأصل (المستخدم علّم عليها)، البرنامج ما يرتب.
  Future<int> _ingest(DocKind kind, List<List<File>> groups, {bool route = false, bool autoApprove = false, bool keepOriginal = false}) async {
    setState(() => _busy = true);
    // يكمل بالخلفية لو طلعت من البرنامج (إشعار بالعدد)
    await BackgroundWork.start('إضافة ${counted(groups.length, 'كتاب', gen: true)} ${kind.label}');
    try {
      return await _ingestAll(kind, groups, route: route, autoApprove: autoApprove, keepOriginal: keepOriginal);
    } catch (e) {
      // خطأ بالحفظ (قرص ممتلي، ملف مقفول…): الشاشة ما تبقى معلّكة، والي انضاف يبقى «جديد» سليم
      _snack('تعذّر إكمال الإضافة: ${friendlyError(e)}');
      return 0;
    } finally {
      if (mounted) setState(() => _busy = false);
      await BackgroundWork.stop();
    }
  }

  Future<int> _ingestAll(DocKind kind, List<List<File>> groups, {bool route = false, bool autoApprove = false, bool keepOriginal = false}) async {
    final c = widget.ctx;
    var ok = 0, aiCount = 0, offline = 0;
    final failed = <String>[];
    final added = <ArchiveDoc>[];
    final engine = await c.engine();
    final digits = c.digits;
    var layouts = layoutsOf(s).where((l) => l.kind == kind).toList()..sort((a, b) => b.uses.compareTo(a.uses));
    var gi = 0;
    for (var pages in groups) {
      gi++;
      BackgroundWork.update((gi - 1) / groups.length, 'كتاب $gi من ${groups.length}');
      if (pages.isEmpty) continue;
      try {
        // الأصل معروف (صفحة وحدة، أو المستخدم علّم ⭐): القراءة الذكية تبدي هسه بنفس وقت القارئ الداخلي
        // (بدل ما تنتظره)، فالإضافة أسرع بكثير
        final known = keepOriginal || pages.length == 1;
        final aiEarly = known ? c.aiRead(pages.first, kind, widget.folder) : null;
        // نص كل صفحة (بدون إنترنت): منه يعرف الكتاب الأصلي (إلى/ ونسخة إلى) وقائمة مرفقاته
        List<String>? texts;
        var conf = 0.0;
        if (engine != null) {
          try {
            texts = [];
            for (var i = 0; i < pages.length; i++) {
              final o = await _pageOcr(engine, pages[i]);
              texts.add(o.text);
              if (i == 0) conf = o.confidence;
            }
          } catch (_) {
            texts = null;
          }
        }
        if (texts != null && pages.length > 1 && !keepOriginal) {
          final o = pickOriginal(texts, s.ownNames, outgoing: kind == DocKind.outgoing);
          if (o > 0) {
            pages = [pages[o], ...pages.where((p) => p != pages[o])];
            texts = [texts[o], ...[for (var i = 0; i < texts.length; i++) if (i != o) texts[i]]];
            conf = -1; // ثقة الأصل الجديد تنحسب من جديد تحت
          }
        }
        final d = await s.addDoc(widget.folder, kind, pages);
        added.add(d);
        if (conf < 0 && engine != null) conf = (await _pageOcr(engine, await s.pageFile(d.pages.first))).confidence;
        // التعبئة التلقائية بـ Gemini (أدق بالأرقام العربية وخط اليد)، وبدون نت يرجع للقارئ الداخلي تحت
        final byAi = await (aiEarly ?? c.aiRead(await s.pageFile(d.pages.first), kind, widget.folder));
        if (byAi != null) {
          aiCount++;
          await applyRead(s, d, byAi);
          if (byAi.attachNames == null && texts != null) {
            d.attachNames = parseAttachmentList(texts.first);
            await s.place(d);
          }
          ok++;
          continue;
        }
        offline++;
        // تعبئة تلقائية من نص الكتاب كامل (حتى بدون تعليم مواضع)
        final fromText = texts == null ? null : readFromText(s, texts.first, conf, kind: kind);
        ReadResult? best;
        // أول كتاب من هذا النوع: يحدد المواضع وحده من «العدد/التاريخ/الموضوع» ويحفظها (تتصحح بعدين)
        final page = engine == null ? null : await loadPage(s, d);
        // فحص الصفحة مرة وحدة: وين «العدد» و«التاريخ» و«الموضوع» بهالكتاب بالذات
        final scan = page == null ? null : await scanPage(page, engine!, kind: kind);
        if (layouts.isEmpty && scan?.layout != null) {
          final auto = scan!.layout!;
          final all = layoutsOf(s)..add(auto);
          saveLayouts(s, all);
          layouts = [auto];
        }
        if (layouts.isNotEmpty) {
          final pg = page ?? await loadPage(s, d);
          if (pg != null) {
            // أكثر من شكل للواردة: نختار الي يطلع بأقل شك. كل شكل ينحط على هالصفحة حسب مكان الكلمات
            // (مو بمكان ثابت)، حتى لو الترويسة أطول أو الصورة مزاحة
            for (final l in layouts.take(4)) {
              final r = await readDocument(s, pg, placeLayout(l, scan), engine, digits, kind: kind);
              if (best == null || r.doubts.length < best.doubts.length) best = r;
            }
          }
        }
        final read = best != null && fromText != null ? mergeReads(best, fromText) : (best ?? fromText);
        if (read != null) {
          await applyRead(s, d, read);
        } else {
          d.doubts.addAll(['number', 'date', 'subject', if (kind == DocKind.incoming) 'unit']);
        }
        // «المرفقات» المكتوبة بالكتاب الأصلي: أسماء المرفقات وعددها (للتنبيه إذا ناقص)
        if (texts != null) {
          d.attachNames = parseAttachmentList(texts.first);
          await s.place(d);
        }
        ok++;
      } catch (e) {
        failed.add(friendlyError(e));
      }
    }
    // التوزيع على الاضابير والترحيل التلقائي (السكنر)
    final rt = (route || autoApprove)
        ? await routeAndApprove(s, widget.folder, added, route: route, autoApprove: autoApprove)
        : (touched: <ArchiveFolder>{widget.folder}, approved: 0, routed: 0, alerts: <String>[]);
    final touched = rt.touched, approved = rt.approved, routed = rt.routed, alerts = rt.alerts;
    try {
      await c.commit(registers: touched);
    } catch (e) {
      // الكتب انضافت (العدد يرجع صحيح حتى أوراق السكنر ما تنضاف مرتين)؛ الحفظ يتعاد بالعملية الجاية
      failed.add('الحفظ: ${friendlyError(e)}');
    }
    if (!mounted) return ok;
    setState(() => _busy = false);
    final how = c.ai == null
        ? ''
        : offline > 0 && aiCount == 0
            ? ' • لا يوجد اتصال بالإنترنت: قُرئت بالقارئ الداخلي'
            : offline > 0
                ? ' • $offline منها بالقارئ الداخلي (انقطع الإنترنت)'
                : '';
    final auto = route || autoApprove
        ? ' • رُحّلت تلقائياً $approved${routed > 0 ? ' • حُفظت $routed في أضابيرها' : ''} • تحتاج إلى مراجعة ${ok - approved}'
        : ' (جديدة: راجعها واعتمدها)';
    _snack('أُضيفت ${counted(ok, 'وثيقة')} ${kind.label}$auto$how${failed.isEmpty ? '' : ' • تعذّر ${failed.length}: ${failed.first}'}');
    if (alerts.isNotEmpty && mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('archive_folder_alert'),
          icon: const Icon(Icons.warning_amber_rounded),
          title: const Text('كتب لا تخص هذه الإضبارة'),
          content: SingleChildScrollView(child: Text(alerts.join('\n\n'))),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    return ok;
  }

  Future<void> _template() async {
    final msg = await pickRegisterTemplate(context, widget.ctx, folder: widget.folder);
    if (!mounted) return;
    setState(() {});
    if (msg != null) _snack(msg);
  }

  Future<void> _exportRegister() async {
    final files = await writeRegisters(s, widget.folder);
    await s.save();
    if (!mounted) return;
    await deliverOutputs(context, [for (final f in files) (f.uri.pathSegments.last, await f.readAsBytes())], title: 'سجل الترحيل');
  }

  /// لا شيء في القائمة: إضبارة جديدة، أو بحث بلا نتيجة.
  Widget _noDocs() {
    final searching = _query.isNotEmpty || _filter != _Filter.all;
    return EmptyState(
      icon: searching ? Icons.search_off_rounded : Icons.description_outlined,
      title: searching ? 'لا توجد وثائق مطابقة' : 'لا توجد وثائق بعد',
      hint: searching ? 'غيّر البحث أو اختر «الكل».' : 'أضف وثيقة صادرة أو واردة من الزرين.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.folder;
    final approved = s.approvedOf(f);
    // التسلسل ينحسب مرة وحدة للكل (مو لكل وثيقة): الاضبارة الكبيرة ما تثقل
    _seq = {for (var i = 0; i < approved.length; i++) approved[i].id: i + 1};
    var list = [...s.pendingOf(f), ...approved];
    list = switch (_filter) {
      _Filter.all => list,
      _Filter.outgoing => list.where((d) => d.kind == DocKind.outgoing).toList(),
      _Filter.incoming => list.where((d) => d.kind == DocKind.incoming).toList(),
      _Filter.pending => list.where((d) => d.status == DocStatus.pending).toList(),
    };
    if (_query.isNotEmpty) {
      list = list
          .where((d) => numberKey(d.number).contains(numberKey(_query)) || arabicKey(d.subject).contains(_query) || arabicKey(d.unit).contains(_query))
          .toList();
    }
    final selecting = _sel.isNotEmpty;
    return Scaffold(
      appBar: selecting
          ? AppBar(
              leading: IconButton(key: const Key('archive_sel_cancel'), tooltip: 'إلغاء التحديد', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_sel.clear)),
              title: Text('محدد ${_sel.length}'),
              actions: [
                IconButton(
                    key: const Key('archive_sel_all'),
                    tooltip: 'تحديد الكل',
                    icon: const Icon(Icons.select_all_rounded),
                    onPressed: () => setState(() => _sel.addAll(list.map((d) => d.id)))),
                IconButton(key: const Key('archive_sel_move'), tooltip: 'نقل', icon: const Icon(Icons.drive_file_move_rounded), onPressed: _moveSelected),
                IconButton(key: const Key('archive_sel_delete'), tooltip: 'حذف', icon: const Icon(Icons.delete_outline_rounded), onPressed: _deleteSelected),
              ],
            )
          : AppBar(
        title: Text('${f.name} — ${showNumber(f.number)}'),
        actions: [
          IconButton(key: const Key('archive_template'), tooltip: 'نموذج الترحيل', icon: const Icon(Icons.table_chart_rounded), onPressed: _template),
          IconButton(key: const Key('archive_export'), tooltip: 'سجل الترحيل', icon: const Icon(Icons.ios_share_rounded), onPressed: _exportRegister),
          IconButton(
            key: const Key('archive_folder_rename'),
            tooltip: 'تعديل الاسم والرقم',
            icon: const Icon(Icons.drive_file_rename_outline_rounded),
            onPressed: () async {
              await renameFolderEverywhere(context, widget.ctx, widget.folder);
              if (mounted) setState(() {});
            },
          ),
          IconButton(
            key: const Key('archive_folder_forms_delete'),
            tooltip: 'حذف من النماذج',
            icon: const Icon(Icons.delete_sweep_rounded),
            onPressed: () async {
              final c = widget.ctx;
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => FormsDeleteScreen(ctx: c, yearId: c.store.yearOf(c.store.sectionOf(widget.folder)).id, folder: widget.folder),
                ),
              );
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        // الوثائق تنبني بالتدريج (اضبارة بمئات الكتب ما تثقل)
        child: Builder(builder: (context) {
          final gt = gradeTemplates(s);
          final head = <Widget>[
          FormsIssueBanner(ctx: widget.ctx),
          Text(s.describe(f), style: Theme.of(context).textTheme.bodySmall),
          Text(
              f.template.file.isNotEmpty
                  ? 'النموذج: ${f.template.file.split(Platform.pathSeparator).last} (خاص بهذه الإضبارة)'
                  : gt.isEmpty
                      ? 'النموذج: مؤقت (التسلسل، القسم/الوحدة، رقم الوثيقة، التاريخ، الموضوع، النوع) — استبدله بالنموذج الرسمي من زر الجدول'
                      : 'النموذج حسب الصنف: ${[for (final g in ArchiveStore.grades) if (gt[g] != null) 'صنف $g: ${gt[g]!.file.split(Platform.pathSeparator).last}'].join(' • ')}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          // الزرين جنب بعض، وباللوحة الجانبية (الحاسبة) واحد تحت الثاني
          LayoutBuilder(builder: (context, box) {
            final out = FilledButton.icon(
              key: const Key('archive_add_out'),
              icon: const Icon(Icons.outbox_rounded),
              label: const Text('إضافة وثيقة صادرة'),
              onPressed: () => _add(DocKind.outgoing),
            );
            final inc = FilledButton.tonalIcon(
              key: const Key('archive_add_in'),
              icon: const Icon(Icons.move_to_inbox_rounded),
              label: const Text('إضافة وثيقة واردة'),
              onPressed: () => _add(DocKind.incoming),
            );
            if (MediaQuery.sizeOf(context).width >= wideLayoutWidth) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [out, const SizedBox(height: 8), inc]);
            }
            return Row(children: [Expanded(child: out), const SizedBox(width: 8), Expanded(child: inc)]);
          }),
          if (_busy) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (v, l) in [(_Filter.all, 'الكل'), (_Filter.outgoing, 'صادرة'), (_Filter.incoming, 'واردة'), (_Filter.pending, 'تنتظر المراجعة')])
              ChoiceChip(key: Key('archive_filter_${v.name}'), label: Text(l), selected: _filter == v, onSelected: (_) => setState(() => _filter = v)),
          ]),
          const SizedBox(height: 8),
          SearchBox(
            controller: _search, // يبقى مكتوب حتى لو انسحبت القائمة
            hint: 'ابحث بالرقم أو الموضوع أو الجهة',
            onChanged: (v) => setState(() => _query = arabicKey(v)),
          ),
          const SizedBox(height: 8),
          if (list.isEmpty && MediaQuery.sizeOf(context).width < wideLayoutWidth)
            Padding(padding: const EdgeInsets.only(top: 40), child: _noDocs()),
          if (list.isNotEmpty && !selecting)
            Text('اضغط مطوّلاً على وثيقة حتى تحددها (حذف، نقل…)', style: Theme.of(context).textTheme.bodySmall),
          ];
          return LayoutBuilder(builder: (context, box) {
            if (box.maxWidth < wideLayoutWidth) {
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: head.length + list.length,
                itemBuilder: (_, i) => i < head.length ? head[i] : _docTile(list[i - head.length]),
              );
            }
            // الحاسبة: الأزرار والفلاتر والبحث بلوحة جانبية، والوثائق بباقي الشاشة
            final cs = Theme.of(context).colorScheme;
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 380,
                child: Material(
                  color: glassColor(context, cs.surfaceContainerLow),
                  child: ListView(padding: const EdgeInsets.all(14), children: head),
                ),
              ),
              VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
              Expanded(
                child: list.isEmpty
                    ? _noDocs()
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                        itemCount: list.length,
                        itemBuilder: (_, i) => _docTile(list[i]),
                      ),
              ),
            ]);
          });
        }),
      ),
    );
  }

  /// الوثائق المحددة (ضغط مطوّل).
  final _sel = <String>{};
  List<ArchiveDoc> get _selected => [for (final d in s.docs) if (_sel.contains(d.id) && !d.isDeleted) d];

  /// حذف المحدد للسلة (يرجع خلال 30 يوم).
  Future<void> _deleteSelected() async {
    final docs = _selected;
    if (docs.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف ${counted(docs.length, 'وثيقة', gen: true)}؟'),
        content: const Text('تُنقل إلى السلة ويمكنك استرجاعها خلال 30 يوماً. يُحدَّث السجل والفهرس.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_sel_delete_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    for (final d in docs) {
      s.trash(d);
    }
    await widget.ctx.commit(registers: [widget.folder]);
    if (!mounted) return;
    setState(_sel.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('حُذفت ${counted(docs.length, 'وثيقة')} (في السلة)'),
      action: SnackBarAction(
          label: 'تراجع',
          onPressed: () async {
            for (final d in docs) {
              s.restore(d);
            }
            await widget.ctx.commit(registers: [widget.folder]);
            if (mounted) setState(() {});
          }),
    ));
  }

  /// نقل المحدد لاضبارة ثانية بنفس السنة (بعد تأكيد الوجهة).
  Future<void> _moveSelected() async {
    final docs = _selected;
    if (docs.isEmpty) return;
    final year = s.sectionOf(widget.folder).yearId;
    final target = await showDialog<ArchiveFolder>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('انقل ${counted(docs.length, 'وثيقة', gen: true)} إلى إضبارة'),
        children: [
          for (final f in s.foldersOfYear(year).where((f) => f.id != widget.folder.id))
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, f), child: Text(s.describe(f))),
        ],
      ),
    );
    if (target == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الوجهة'),
        content: Text('${counted(docs.length, 'وثيقة')}\nمن: ${s.describe(widget.folder)}\nإلى: ${s.describe(target)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('انقل')),
        ],
      ),
    );
    if (ok != true) return;
    if (mounted) setState(() => _busy = true);
    try {
      for (final d in docs) {
        await s.updateDoc(d, folder: target);
      }
      await widget.ctx.commit(registers: [widget.folder, target]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('نُقلت ${counted(docs.length, 'وثيقة')}'),
          action: SnackBarAction(
              label: 'تراجع',
              onPressed: () async {
                for (final d in docs) {
                  await s.updateDoc(d, folder: widget.folder);
                }
                await widget.ctx.commit(registers: [widget.folder, target]);
                if (mounted) setState(() {});
              }),
        ));
      }
    } catch (e) {
      _snack('تعذّر: ${friendlyError(e)}');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sel.clear();
        });
      }
    }
  }

  Widget _docTile(ArchiveDoc d) {
    final pending = d.status == DocStatus.pending;
    final scheme = Theme.of(context).colorScheme;
    final selected = _sel.contains(d.id);
    return Card(
      color: selected ? scheme.primaryContainer : (pending ? scheme.tertiaryContainer : null),
      child: ListTile(
        key: Key('archive_doc_${d.id}'),
        selected: selected,
        onLongPress: () => setState(() => selected ? _sel.remove(d.id) : _sel.add(d.id)),
        leading: selected
            ? const CircleAvatar(child: Icon(Icons.check_rounded))
            : CircleAvatar(child: Text(pending ? 'جديدة' : '${_seq[d.id] ?? s.seqOf(d)}', style: const TextStyle(fontSize: 11))),
        title: Text(d.subject.isEmpty ? '(بدون موضوع بعد)' : d.subject, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('${d.kind.label} • رقم ${d.number.isEmpty ? '؟' : showNumber(d.number)} • ${d.date.isEmpty ? 'بدون تاريخ' : d.date}'
            '${d.unit.isEmpty ? '' : ' • ${d.unit}'}'
            '${d.doubts.isEmpty ? '' : '\n⚠️ تحتاج مراجعة: ${d.doubts.map(fieldName).join('، ')}'}'),
        isThreeLine: d.doubts.isNotEmpty,
        onTap: () async {
          if (_sel.isNotEmpty) {
            setState(() => selected ? _sel.remove(d.id) : _sel.add(d.id));
            return;
          }
          await Navigator.push(context, MaterialPageRoute(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

String fieldName(String f) => switch (f) {
      'number' => 'رقم الوثيقة',
      'fileRef' => 'رقم الإضبارة',
      'date' => 'التاريخ',
      'subject' => 'الموضوع',
      'unit' => 'الوحدة',
      'folder' => 'الإضبارة',
      'grade' => 'الصنف',
      'inRef' => 'رقم الوارد',
      'attachments' => 'المرفقات',
      _ => f,
    };

/// يكتب نتيجة القراءة بالوثيقة، ورقم الاضبارة المقروء يتقارن مع الاضبارة الي اختارها المستخدم:
/// إذا مختلف ما ينقلها بصمت؛ تتعلّم «الاضبارة» مشكوك بيها مع تنبيه.
Future<void> applyRead(ArchiveStore s, ArchiveDoc d, ReadResult r) async {
  // ما ينكتب رقم بيه رموز أو حروف (مثل «؟v؟؟») ولا تاريخ مو مفهوم: يبقى فارغ ويطلع تنبيه
  final okNum = RegExp(r'^[0-9٠-٩]+$');
  final okRef = RegExp(r'^[0-9٠-٩]+(/[0-9٠-٩]+)*$');
  if (r.number.isNotEmpty && !okNum.hasMatch(plainNumber(r.number))) {
    r.number = '';
    r.doubts.add('number');
    r.notes['number'] = 'لم يُقرأ رقم الوثيقة بوضوح: اكتبه';
  }
  if (r.fileRef.isNotEmpty && !okRef.hasMatch(plainNumber(r.fileRef).replaceAll(' ', ''))) {
    r.fileRef = '';
    r.doubts.add('fileRef');
  }
  if (r.inRef.isNotEmpty && !okRef.hasMatch(plainNumber(r.inRef).replaceAll(' ', ''))) r.inRef = '';
  if (r.date.isNotEmpty && normalizeDate(r.date).isEmpty) {
    r.date = '';
    r.doubts.add('date');
  }
  d.fileRef = r.fileRef;
  d.date = r.date;
  d.subject = r.subject;
  if (r.unit.isNotEmpty) d.unit = r.unit;
  // الصادرة بسنة إلها اسم وحدة خاص (مثل ٢٠١٥-٢٠١٩): يمشي على اسم وحدة ذيك السنة
  if (d.kind == DocKind.outgoing) {
    final y = s.yearOf(s.sectionOf(s.folderOf(d))).year;
    if (s.yearUnits.containsKey('$y')) d.unit = s.ownUnitOfYear(y);
  }
  d.gradeText = r.gradeText;
  if (r.inRef.isNotEmpty) d.inRef = r.inRef;
  d.readVals = {
    if (r.readSubject.isNotEmpty) 'subject': r.readSubject,
    if (r.readUnit.isNotEmpty) 'unit': r.readUnit,
    // قراءة Gemini مثل ما رجعت: وقت الاعتماد يقارنها بالي صححته ويتعلم
    for (final e in r.aiVals.entries) 'ai.${e.key}': e.value,
  };
  if (r.byAi && r.attachNames != null) d.attachNames = r.attachNames;
  if (r.grade.isNotEmpty) d.grade = r.grade;
  d.doubts
    ..clear()
    ..addAll(r.doubts);
  if (r.number.isNotEmpty) await s.updateDoc(d, number: r.number);
  // تغيير الرقم يشيل شكّه: نرجّع شكوك القراءة
  d.doubts.addAll(r.doubts);
  final f = s.folderOf(d);
  if (r.fileRef.isNotEmpty && !r.doubts.contains('fileRef') && numberKey(r.fileRef) != numberKey(f.number)) d.doubts.add('folder');
  if (r.layout != null) {
    final all = layoutsOf(s);
    for (final l in all) {
      if (l.id == r.layout!.id) l.uses++;
    }
    saveLayouts(s, all);
  }
}

/// شاشة ربط أعمدة النموذج: كل حقل بأي عمود (أو بدون).
class TemplateMapDialog extends StatefulWidget {
  const TemplateMapDialog({super.key, required this.name, required this.bytes, required this.map});
  final String name;
  final Uint8List bytes;
  final TemplateMap map;
  @override
  State<TemplateMapDialog> createState() => _TemplateMapDialogState();
}

class _TemplateMapDialogState extends State<TemplateMapDialog> {
  late final Map<String, int> cols = {...widget.map.cols};
  late final List<String> heads = templateHeaders(widget.name, widget.bytes, widget.map);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('أعمدة النموذج «${widget.name}»'),
      content: SizedBox(
        width: 460,
        child: ListView(shrinkWrap: true, children: [
          const Text('تأكد من العمود الذي تُكتب فيه كل معلومة، واختر «بدون» لما لا تريده.'),
          const SizedBox(height: 8),
          for (final e in templateFields.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(e.value)),
                DropdownButton<int>(
                  key: Key('archive_map_${e.key}'),
                  value: cols[e.key] ?? -1,
                  items: [
                    const DropdownMenuItem(value: -1, child: Text('بدون')),
                    for (var i = 0; i < heads.length; i++)
                      if (heads[i].trim().isNotEmpty) DropdownMenuItem(value: i, child: Text(heads[i], overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => cols[e.key] = v ?? -1),
                ),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
          key: const Key('archive_map_ok'),
          onPressed: () => Navigator.pop(
              context, TemplateMap(sheet: widget.map.sheet, headerRow: widget.map.headerRow, cols: {for (final e in cols.entries) if (e.value >= 0) e.key: e.value})),
          child: const Text('اعتمد النموذج'),
        ),
      ],
    );
  }
}


/// تحديد الأساسي والمرفق: كل صفحة إما «أساسية» (وثيقة جديدة) أو «مرفق» للوثيقة الي قبلها.
/// الافتراضي: كل ملف مختار وثيقة (وصفحات الـPDF الوحد وياه)، والماسح وثيقة وحدة. يتذكر آخر اختيار عام.
class GroupPagesScreen extends StatefulWidget {
  const GroupPagesScreen({super.key, required this.groups, required this.kind, this.textReader, this.ownNames = const [], this.oneDoc = false});
  final List<List<File>> groups;
  final DocKind kind;

  /// «كتاب ويه مرفقاته»: كلها وثيقة وحدة، والبرنامج يقترح بس أي صفحة الأصل.
  final bool oneDoc;

  /// نص الصفحة (بدون إنترنت) حتى يقترح الترتيب؛ null = ما يقترح.
  final Future<String?> Function(File page)? textReader;
  final List<String> ownNames;
  @override
  State<GroupPagesScreen> createState() => _GroupPagesScreenState();
}

class _GroupPagesScreenState extends State<GroupPagesScreen> {
  late final List<File> _pages = [for (final g in widget.groups) ...g];
  late final List<bool> _main = [
    for (final g in widget.groups)
      for (var i = 0; i < g.length; i++) i == 0,
  ];
  static const _prefKey = 'archive_group_mode';

  String? _suggest;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    _applySaved().then((_) => _autoSuggest());
  }

  /// يقترح من الكتب نفسها: كل صفحة تبين كتاب (إلى/، العدد، المرفقات) = أصل، والكشوفات والقوائم
  /// = مرفقات للكتاب الي يذكرها بـ«المرفقات» (حتى لو انضافت قبله). الأصل ينحط أول. تقدر تغيّر بعدها.
  Future<void> _autoSuggest() async {
    final reader = widget.textReader;
    if (reader == null || _pages.length < 2) return;
    setState(() => _reading = true);
    final texts = <String>[];
    try {
      for (final p in _pages) {
        texts.add(await reader(p) ?? '');
      }
    } catch (_) {
      texts.clear();
    }
    if (!mounted) return;
    List<List<int>>? plan;
    if (texts.length == _pages.length) {
      if (widget.oneDoc) {
        final o = pickOriginal(texts, widget.ownNames, outgoing: widget.kind == DocKind.outgoing);
        plan = [
          [o, for (var i = 0; i < _pages.length; i++) if (i != o) i]
        ];
      } else {
        plan = suggestGroups(texts, widget.ownNames, outgoing: widget.kind == DocKind.outgoing);
      }
    }
    setState(() {
      _reading = false;
      if (plan != null) {
        final order = [for (final g in plan) ...g];
        final pages = [for (final i in order) _pages[i]];
        _pages
          ..clear()
          ..addAll(pages);
        _main
          ..clear()
          ..addAll([
            for (final g in plan)
              for (var j = 0; j < g.length; j++) j == 0,
          ]);
        _suggest = 'رتّبها البرنامج: الكتاب الأصلي أولاً (من «إلى/» و«نسخة إلى») ثم مرفقاته حسب «المرفقات» المكتوبة. راجعها وغيّرها إن أردت.';
      }
    });
  }

  Future<void> _applySaved() async {
    if (widget.oneDoc) return;
    final mode = (await SharedPreferences.getInstance()).getString(_prefKey);
    if (!mounted || mode == null) return;
    setState(() => _setAll(mode));
  }

  void _setAll(String mode) {
    for (var i = 0; i < _main.length; i++) {
      _main[i] = i == 0 || mode == 'all';
    }
  }

  /// الصفحة [i] تصير أصل وثيقتها: تتبادل مكانها ويه أول صفحة بالوثيقة (الأصل القديم يصير مرفق).
  void _makeOriginal(int i) {
    var start = i;
    while (start > 0 && !(_main[start])) {
      start--;
    }
    final p = _pages[i];
    _pages[i] = _pages[start];
    _pages[start] = p;
    _suggest = 'أصبحت الصفحة هي الأصل، وسيكون المجلد باسم رقمها.';
  }

  Future<void> _remember(String mode) async => (await SharedPreferences.getInstance()).setString(_prefKey, mode);

  @override
  Widget build(BuildContext context) {
    final groups = groupPages(_pages, _main);
    final one = widget.oneDoc;
    var docNo = 0, attNo = 0;
    final labels = <String>[];
    for (var i = 0; i < _pages.length; i++) {
      if (one) {
        labels.add(i == 0 ? '⭐ الأصل' : 'مرفق $i');
        continue;
      }
      if (i == 0 || _main[i]) {
        docNo++;
        attNo = 0;
        labels.add('وثيقة $docNo (أساسية)');
      } else {
        attNo++;
        labels.add('مرفق $attNo للوثيقة $docNo');
      }
    }
    return Scaffold(
      appBar: AppBar(
          title: Text(one ? 'كتاب ${widget.kind.label} مع ${counted(_pages.length - 1, 'مرفق', gen: true)}' : '${counted(groups.length, 'وثيقة')} ${widget.kind.label} من ${counted(_pages.length, 'صفحة', gen: true)}')),
      body: Column(children: [
        if (!one)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const Key('group_all_main'),
              icon: const Icon(Icons.library_books_rounded),
              label: const Text('كلها أساسية'),
              onPressed: () => setState(() {
                _setAll('all');
                _remember('all');
              }),
            ),
            OutlinedButton.icon(
              key: const Key('group_first_main'),
              icon: const Icon(Icons.attach_file_rounded),
              label: const Text('الأولى أساسية والباقي مرفقات'),
              onPressed: () => setState(() {
                _setAll('first');
                _remember('first');
              }),
            ),
          ]),
        ),
        if (_reading) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
        if (_reading) const Text('جارٍ قراءة «المرفقات» من كل كتاب…', style: TextStyle(fontSize: 12)),
        if (_suggest != null)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text(_suggest!, style: const TextStyle(fontWeight: FontWeight.w700))),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
              one
                  ? 'أول صورة اخترتها هي الأصل ⭐ والباقي مرفقاته (تُحفظ في مجلد باسم رقم الأصل). هل الأصل خطأ؟ اضغط على الصورة الصحيحة لتصبح هي الأصل.'
                  : 'اضغط على أي صفحة لتبدّلها بين «أساسية» (وثيقة جديدة) و«مرفق» للصفحة التي قبلها. ⭐ على المرفق تعني أنه الكتاب الأصلي.',
              style: TextStyle(fontSize: one ? 14 : 12)),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 180, childAspectRatio: 0.62, mainAxisSpacing: 8, crossAxisSpacing: 8),
            itemCount: _pages.length,
            itemBuilder: (_, i) {
              final main = i == 0 || _main[i];
              final scheme = Theme.of(context).colorScheme;
              return InkWell(
                key: Key('group_page_$i'),
                onTap: i == 0
                    ? null
                    : () => setState(() {
                          if (one) {
                            // الصورة المختارة تصير الأصل (أول وحدة)، والباقي بنفس ترتيبهم
                            _pages.insert(0, _pages.removeAt(i));
                            _suggest = null;
                          } else {
                            _main[i] = !_main[i];
                          }
                        }),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: main ? scheme.primary : scheme.outline, width: main ? 3 : 1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.all(4),
                  child: Column(children: [
                    Expanded(
                      child: Stack(children: [
                        Positioned.fill(child: Image.file(_pages[i], cacheWidth: 360, fit: BoxFit.contain)),
                        if (one && i == 0)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: CircleAvatar(
                              key: const Key('group_original_badge'),
                              radius: 16,
                              backgroundColor: scheme.primary,
                              child: Icon(Icons.star_rounded, size: 20, color: scheme.onPrimary),
                            ),
                          ),
                        if (!main)
                          Positioned(
                            top: 0,
                            left: 0,
                            child: IconButton.filledTonal(
                              key: Key('group_make_original_$i'),
                              tooltip: 'هذا الكتاب الأصلي',
                              icon: const Icon(Icons.star_rounded, size: 18),
                              onPressed: () => setState(() => one ? _pages.insert(0, _pages.removeAt(i)) : _makeOriginal(i)),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 4),
                    Text(labels[i],
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, fontWeight: main ? FontWeight.w700 : FontWeight.normal)),
                  ]),
                ),
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              key: const Key('group_ok'),
              icon: const Icon(Icons.check_rounded),
              label: Text(one ? 'حفظ الكتاب ومرفقاته' : 'إضافة ${counted(groups.length, 'وثيقة', gen: true)}'),
              onPressed: _reading ? null : () => Navigator.pop(context, groups),
            ),
          ),
        ),
      ]),
    );
  }
}

/// بعد الإضافة: كل كتاب ينحفظ باضبارته حسب رقمها (إذا مقروء بدون شك)، والي اضبارته ما موجودة يبقى
/// موقوف («الاضبارة» شك)، والي ماكو بيه شك ولا نقص ولا تكرار يترحّل وحده. يرجع الاضابير الي تغيّرت
/// (لإعادة كتابة سجلاتها) وعدد المرحّلة والمنقولة والتنبيهات.
Future<({Set<ArchiveFolder> touched, int approved, int routed, List<String> alerts})> routeAndApprove(
    ArchiveStore s, ArchiveFolder chosen, List<ArchiveDoc> added,
    {bool route = true, bool autoApprove = true}) async {
  final touched = <ArchiveFolder>{chosen};
  var approved = 0, routed = 0;
  final alerts = <String>[];
  final yearFolders = s.foldersOfYear(s.yearOf(s.sectionOf(chosen)).id).toList();
  final later = {for (final d in added) d.id}; // الكتب الجاية بنفس الدفعة: الأول يترحّل والمكرر وراه يوقف
  for (final d in added) {
    later.remove(d.id);
    if (d.isDeleted) continue;
    try {
      if (route && d.fileRef.isNotEmpty && !d.doubts.contains('fileRef')) {
        ArchiveFolder? target;
        for (final f in yearFolders) {
          if (matchFolderNumber(d.fileRef, [f.number]) != null) {
            target = f;
            break;
          }
        }
        if (target != null && target.id != d.folderId) {
          touched.add(s.folderOf(d));
          // الصنف: إذا ما انقرى من الكتاب نفسه ياخذ صنف اضبارته الصحيحة (مو الي انختارت)
          final gradeFromLetter = d.gradeText.trim().isNotEmpty;
          await s.updateDoc(d, folder: target);
          if (!gradeFromLetter) d.grade = s.defaultGrade(target, d.kind);
          routed++;
          alerts.add('الكتاب ${showNumber(d.number)}: رقم اضبارته ${showNumber(d.fileRef)} لا يخص هذه الإضبارة ← حُفظ في إضبارته «${target.name}»');
        } else if (target == null) {
          // اضبارته ما موجودة: يبقى هنا موقوف (ما يترحّل) لحد ما تسويها أو تنقله
          d.doubts.add('folder');
          alerts.add('الكتاب ${showNumber(d.number)}: رقم اضبارته ${showNumber(d.fileRef)} ولا توجد لديك إضبارة بهذا الرقم ← أُوقف هنا ولن يُرحَّل حتى تُنشئ الإضبارة وتنقله إليها');
        }
      }
      touched.add(s.folderOf(d));
      final lateYear = laterYear(s, s.folderOf(d), d.date);
      if (lateYear != null) {
        // بداية سنة جديدة والإضبارة لسنة سابقة: يوقف للمراجعة، ولا يدخل سجل السنة الخطأ
        d.doubts.add('date');
        alerts.add('الكتاب ${showNumber(d.number)}: تاريخه في سنة $lateYear وهذه إضبارة سنة ${s.yearOf(s.sectionOf(s.folderOf(d))).year} ← أُوقف للمراجعة: انقله إلى سنته أو أكّد تاريخه');
      }
      if (autoApprove && d.doubts.isEmpty && s.missingFields(d).isEmpty && s.blockingDuplicatesOf(d, ignore: later).isEmpty) {
        s.approve(d);
        approved++;
      }
    } catch (_) {
      // يبقى «جديد» للمراجعة
    }
  }
  return (touched: touched, approved: approved, routed: routed, alerts: alerts);
}
