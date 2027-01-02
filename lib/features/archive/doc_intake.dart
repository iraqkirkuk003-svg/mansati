import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart' show ensureFolder, folderTargetFor;
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../../core/work/background_work.dart';
import '../common/pick.dart' show messengerOf;
import '../common/pick_files.dart';
import '../ids/scan_editor.dart' show scanPagesAuto;
import 'archive_ctx.dart';
import 'folder_screen.dart' show GroupPagesScreen, applyRead, routeAndApprove;
import 'manual_doc_screen.dart';
import 'place_doc_screen.dart';
import 'scanner_inbox_screen.dart';
import '../../core/archive/scanner_inbox.dart' show ScannerWatch;
import 'files_access.dart';

/// للفحص: مجلد جاهز بدل نافذة الاختيار.
@visibleForTesting
Future<String?> Function()? debugPickFolder;

/// كتاب قُرئ ولم تُعرف إضبارته بيقين: ينتظر جواب المستخدم.
class _Waiting {
  _Waiting(this.index, this.pages, this.texts, this.conf, this.read, this.text);
  final int index;
  final List<File> pages;
  final List<String>? texts;
  final double conf;

  /// قراءة الذكاء (null بلا إنترنت)، و[text] ما قُرئ بأي قارئ للعرض.
  final ReadResult? read, text;
}

/// إضبارة رقمها [ref] بالضبط في السنة. كتاب تاريخه في سنة لاحقة موجودة في الأرشيف: إضبارة تلك السنة.
ArchiveFolder? targetByRef(ArchiveStore s, String yearId, String ref, {String date = ''}) {
  return s.folderByNumber(yearForDate(s, yearId, date), folderNumberOnly(plainNumber(ref)));
}

/// السنة التي يُحفظ فيها كتاب بتاريخ [date]: المختارة، إلا إذا كان لسنة بعدها موجودة في الأرشيف.
String yearForDate(ArchiveStore s, String yearId, String date) {
  final y = int.tryParse(normalizeDate(date).split('/').first), here = s.years.firstWhere((x) => x.id == yearId).year;
  if (y == null || y <= here) return yearId;
  return s.years.where((x) => x.year == y).firstOrNull?.id ?? yearId;
}

/// إضافة الكتب المصورة والمكتوبة: من داخل إضبارة، أو من شاشة الأرشفة بلا إضبارة ([intakeFolder] = null)
/// فيذهب كل كتاب إلى إضبارته حسب رقمها في أي قسم.
mixin DocIntake<T extends StatefulWidget> on State<T> {
  ArchiveCtx get intakeCtx;
  ArchiveFolder? get intakeFolder;
  String get intakeYearId;
  void intakeBusy(bool on);

  /// الكتب التي أُضيفت الآن (لعرض مكان كل كتاب).
  void intakeAdded(List<ArchiveDoc> docs) {}

  ArchiveStore get _s => intakeCtx.store;

  void _say(String m) => messengerOf(mounted ? context : null)?.showSnackBar(SnackBar(content: Text(m)));

  /// مصدر الوثيقة: ماسح الهاتف، صور أو PDF. كل ملف/مسح = وثيقة (الصفحة الأولى أساس والباقي مرفقات).
  /// [batch]: عدة كتب فقط (الكتاب الواحد والكتابة من شاشة «إضافة وثيقة» نفسها).
  Future<void> addDocs(DocKind kind, {bool batch = false}) async {
    final src = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('${intakeFolder == null ? 'إضافة وثيقة ${kind.label}: تُحفظ في إضبارتها حسب رقمها' : 'إضافة وثيقة ${kind.label} إلى إضبارة «${intakeFolder!.name}»'}', style: const TextStyle(fontWeight: FontWeight.w700)),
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
            key: const Key('archive_src_folder'),
            leading: const Icon(Icons.drive_folder_upload_rounded),
            title: const Text('من مجلد أو قرص خارجي'),
            subtitle: const Text('يعرض الصور وملفات PDF في المجلد ومجلداته الفرعية، وتختار الأصل ⭐ ومرفقاته. ملفاتك تبقى مكانها'),
            onTap: () => Navigator.pop(ctx, 'folder'),
          ),
          if (!batch) ListTile(
            key: const Key('archive_src_single'),
            leading: const Icon(Icons.description_rounded),
            title: const Text('كتاب (مع مرفقاته إن وُجدت)'),
            subtitle: const Text('حدّد صورة الكتاب ومرفقاته دفعة واحدة: أول صورة تختارها هي الأصل ⭐ (ويمكنك تغييرها)'),
            onTap: () => Navigator.pop(ctx, 'single'),
          ),
          if (!batch) ListTile(
            key: const Key('archive_src_with_att'),
            leading: const Icon(Icons.picture_as_pdf_rounded),
            title: const Text('كتاب من ملف PDF أو من الملفات'),
            subtitle: Text('أول ملف هو الأصل والباقي مرفقات.${Platform.isAndroid ? ' لأكثر من ملف: اضغط مطولاً على الأول ثم اختر الباقي' : ''}'),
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
          if (Platform.isAndroid)
            ListTile(
              key: const Key('archive_src_pdfs'),
              leading: const Icon(Icons.picture_as_pdf_rounded),
              title: const Text('عدة ملفات PDF أو صور من الملفات'),
              subtitle: const Text('اضغط مطولاً على أول ملف ثم اختر الباقي'),
              onTap: () => Navigator.pop(ctx, 'pdfs'),
            ),
          if (!batch) ListTile(
            key: const Key('archive_src_manual'),
            leading: const Icon(Icons.edit_note_rounded),
            title: const Text('شاشة إضافة وثيقة (بصورة أو مكتوبة)'),
            subtitle: const Text('كتاب واحد: صورته ومرفقاته إن وُجدت، وبياناته، ومكانه'),
            onTap: () => Navigator.pop(ctx, 'manual'),
          ),
        ])),
      ),
    );
    if (src == null || !mounted) return;
    if (src == 'manual') {
      final c = intakeCtx;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ManualDocScreen(ctx: c, yearId: intakeYearId, folder: intakeFolder, kind: kind),
        ),
      );
      if (mounted) setState(() {});
      return;
    }
    if (src == 'folder') {
      await fromFolder(kind);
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
      final title = switch (src) {
        'single' || 'withAtt' => 'اختر الكتاب ومرفقاته',
        'manyAtt' || 'pdfs' => 'اختر الكتب ومرفقاتها',
        _ => 'اختر الكتب',
      };
      // الصور من الاستوديو (ضغطة = اختيار). مدير ملفات الهاتف يرجع من أول ضغطة بملف واحد، فهو للـPDF فقط
      final picked = const {'withAtt', 'pdfs'}.contains(src)
          ? await pickFilesOf(ext: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'], title: title)
          : await pickImagesOf(title: title);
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
                    ownNames: _s.ownNames,
                    textReader: (f) async {
                      final e = await intakeCtx.engine();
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
                  folderName: intakeFolder?.name,
                  onChangeDir: _pickScannerDir,
                  onAdd: (groups, keepOriginal) => _addScanned(kind, groups, keepOriginal),
                )));
    if (mounted) setState(() {});
  }

  /// وثائق من أي مجلد أو قرص: تُنسخ إلى الأرشيف، والملفات الأصلية لا تُنقل ولا تتغير، وما أُضيف لا يُعرض ثانية.
  Future<void> fromFolder(DocKind kind) async {
    if (debugPickFolder == null && !await askFilesAccess(context)) return;
    final dir = await (debugPickFolder ?? () => FilePicker.getDirectoryPath(dialogTitle: 'اختر المجلد أو القرص الذي فيه الوثائق'))();
    if (dir == null || !mounted) return;
    final known = {for (final x in (_s.extra['importedFiles'] as List? ?? const [])) '$x'};
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => ScannerInboxScreen(
                  dir: dir,
                  kind: kind,
                  browse: true,
                  interval: debugPickFolder == null ? const Duration(milliseconds: 700) : const Duration(milliseconds: 100),
                  imported: known,
                  skipDirs: {_s.root.path},
                  folderName: intakeFolder?.name,
                  onChangeDir: () => FilePicker.getDirectoryPath(dialogTitle: 'اختر المجلد أو القرص الذي فيه الوثائق'),
                  onImported: (files) async {
                    for (final f in files) {
                      known.add(await ScannerWatch.stamp(f));
                    }
                    final all = known.toList();
                    _s.extra['importedFiles'] = all.sublist(all.length > 5000 ? all.length - 5000 : 0);
                    await _s.save();
                  },
                  onAdd: (groups, keepOriginal) => _addScanned(kind, groups, keepOriginal),
                )));
    if (mounted) setState(() {});
  }

  /// أوراق السكنر ← وثائق: كل مجموعة كتاب (أول ورقة الأصل والباقي مرفقاته).
  /// كل كتاب ينحفظ باضبارته، والكامل بدون شك يترحّل.
  Future<Set<int>> _addScanned(DocKind kind, List<List<File>> files, bool keepOriginal) async {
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
  Future<Set<int>> _ingest(DocKind kind, List<List<File>> groups, {bool route = false, bool autoApprove = false, bool keepOriginal = false}) async {
    intakeBusy(true);
    // يكمل بالخلفية لو طلعت من البرنامج (إشعار بالعدد)
    await BackgroundWork.start('إضافة ${counted(groups.length, 'كتاب', gen: true)} ${kind.label}');
    try {
      return await _ingestAll(kind, groups, route: route, autoApprove: autoApprove, keepOriginal: keepOriginal);
    } catch (e) {
      // خطأ بالحفظ (قرص ممتلي، ملف مقفول…): الشاشة ما تبقى معلّكة، والي انضاف يبقى «جديد» سليم
      _say('تعذّر إكمال الإضافة: ${friendlyError(e)}');
      return const {};
    } finally {
      intakeBusy(false);
      await BackgroundWork.stop();
    }
  }

  /// يرجع أرقام الكتب (بترتيب [groups]) التي انحفظت فعلاً: أوراق الباقي تبقى في مكانها ولا تُعدّ مضافة.
  Future<Set<int>> _ingestAll(DocKind kind, List<List<File>> groups, {bool route = false, bool autoApprove = false, bool keepOriginal = false}) async {
    final c = intakeCtx, s = _s;
    var aiCount = 0, offline = 0, skipped = 0;
    final saved = <int>{};
    final failed = <String>[];
    final added = <ArchiveDoc>[];
    final engine = await c.engine();
    final digits = c.digits;
    var layouts = layoutsOf(s).where((l) => l.kind == kind).toList()..sort((a, b) => b.uses.compareTo(a.uses));
    // بلا إضبارة مختارة: السنة وحدها معروفة (أرقام أضابيرها واسم وحدتي فيها)
    final chosen = intakeFolder, hint = chosen ?? s.foldersOfYear(intakeYearId).firstOrNull;
    final waiting = <_Waiting>[], created = <ArchiveFolder>[];

    /// يحفظ الكتاب في [folder] ويملأ حقوله. [asked]: المستخدم اختار الإضبارة بنفسه لهذا الكتاب.
    Future<void> store(int gi, List<File> pages, List<String>? texts, double conf0, ArchiveFolder folder, Future<ReadResult?>? aiEarly, {bool asked = false}) async {
      var conf = conf0;
      final d = await s.addDoc(folder, kind, pages);
      added.add(d);
      saved.add(gi);
      if (conf < 0 && engine != null) conf = (await _pageOcr(engine, await s.pageFile(d.pages.first))).confidence;
      // رقم الإضبارة معلوم (اختارها المستخدم لهذا الكتاب): لا يبقى مشكوكاً ولا يُنقل عنها
      void settle() {
        if (!asked) return;
        d.fileRef = folderNumberOnly(folder.number);
        d.doubts
          ..remove('fileRef')
          ..remove('folder');
      }

      // التعبئة التلقائية بـ Gemini (أدق بالأرقام العربية وخط اليد)، وبدون نت يرجع للقارئ الداخلي تحت
      final byAi = await (aiEarly ?? c.aiRead(await s.pageFile(d.pages.first), kind, folder));
      if (byAi != null) {
        aiCount++;
        await applyRead(s, d, byAi);
        if (byAi.attachNames == null && texts != null) {
          d.attachNames = parseAttachmentList(texts.first);
          await s.place(d);
        }
        settle();
        return;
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
      // الوارد: رقم الإضبارة في «العدد» يخص الجهة المرسلة لا إضبارتنا. إن لم يُقرأ رقمنا المكتوب بخط اليد بوضوح
      // يُكتب رقم الإضبارة المختارة ويبقى للتأكيد: لا يُنقل الكتاب برقم غيرنا
      final ours = best?.layout?.zone('fileHand') != null && !best!.doubts.contains('fileRef');
      if (read != null) {
        if (kind == DocKind.incoming && !ours) {
          read
            ..fileRef = folderNumberOnly(folder.number)
            ..doubts.add('fileRef')
            ..notes['fileRef'] = 'رقم هذه الإضبارة. تأكد أن الكتاب يخصها واضغط ✓، أو اكتب رقم إضبارته';
        }
        await applyRead(s, d, read);
      } else {
        d.doubts.addAll(['number', 'date', 'subject', if (kind == DocKind.incoming) 'unit']);
      }
      // «المرفقات» المكتوبة بالكتاب الأصلي: أسماء المرفقات وعددها (للتنبيه إذا ناقص)
      if (texts != null) {
        d.attachNames = parseAttachmentList(texts.first);
        await s.place(d);
      }
      settle();
    }

    for (var gi = 0; gi < groups.length; gi++) {
      var pages = groups[gi];
      BackgroundWork.update(gi / groups.length, 'كتاب ${gi + 1} من ${groups.length}');
      if (pages.isEmpty) continue;
      try {
        // صورة مقلوبة من الكاميرا أو الماسح تُعدَّل قبل قراءتها وحفظها
        pages = [for (final p in pages) await c.upright(p)];
        // الأصل معروف (صفحة وحدة، أو المستخدم علّم ⭐): القراءة الذكية تبدي هسه بنفس وقت القارئ الداخلي
        // (بدل ما تنتظره)، فالإضافة أسرع بكثير
        final known = keepOriginal || pages.length == 1;
        var aiEarly = known ? c.aiRead(pages.first, kind, hint, picked: chosen != null, year: intakeYearId) : null;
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
        if (chosen != null) {
          await store(gi, pages, texts, conf, chosen, aiEarly);
          continue;
        }
        // بلا إضبارة: يُقرأ رقمها من الكتاب أولاً. لا يُحفظ في إضبارة إلا برقم مقروء بلا شك وموجود، وإلا يُسأل المستخدم
        aiEarly ??= c.aiRead(pages.first, kind, hint, picked: false, year: intakeYearId);
        final read = await aiEarly;
        final sure = read != null && read.fileRef.isNotEmpty && !read.doubts.contains('fileRef');
        final date = read == null || read.doubts.contains('date') ? '' : read.date;
        var to = sure ? targetByRef(s, intakeYearId, read.fileRef, date: date) : null;
        if (sure && to == null) {
          // غير موجودة في السنة، ورقمها بالضبط في مرجع أي قسم أو في سنة سابقة: تُنشأ بقسمها واسمها
          final year = yearForDate(s, intakeYearId, date), t = folderTargetFor(s, year, read.fileRef);
          if (t.folder == null && t.refSection != null && numberKey(t.refNumber!) == numberKey(read.fileRef)) {
            to = ensureFolder(s, year, t.refNumber!, section: t.refSection!, name: t.refName!);
            created.add(to);
          }
        }
        if (to != null) {
          await store(gi, pages, texts, conf, to, Future.value(read));
        } else {
          final text = read ?? (texts == null ? null : readFromText(s, texts.first, conf < 0 ? 0 : conf, kind: kind));
          waiting.add(_Waiting(gi, pages, texts, conf, read, text));
        }
      } catch (e) {
        failed.add(friendlyError(e));
      }
    }
    // ما لم تُعرف إضبارته: صورة الكتاب وسؤال واحد لكل كتاب، بعد انتهاء القراءة كلها
    for (final (i, w) in waiting.indexed) {
      ArchiveFolder? to;
      if (mounted) {
        to = await Navigator.push<ArchiveFolder>(
          context,
          MaterialPageRoute(
            builder: (_) => PlaceDocScreen(
              store: s,
              // كتاب تاريخه في سنة لاحقة موجودة: أضابير سنته هي التي تُعرض
              yearId: yearForDate(s, intakeYearId, w.read == null || w.read!.doubts.contains('date') ? '' : w.read!.date),
              page: w.pages.first,
              kind: kind,
              title: waiting.length == 1 ? 'أين يُحفظ الكتاب؟' : 'أين يُحفظ الكتاب؟ (${i + 1} من ${waiting.length})',
              // رقم الوارد المقروء بلا إنترنت يخص الجهة المرسلة: لا يُقترح
              read: w.read ?? (kind == DocKind.incoming ? (w.text?..fileRef = '') : w.text),
            ),
          ),
        );
      }
      if (to == null) {
        skipped++;
        continue;
      }
      try {
        await store(w.index, w.pages, w.texts, w.conf, to, w.read == null ? null : Future.value(w.read), asked: true);
      } catch (e) {
        failed.add(friendlyError(e));
      }
    }
    final ok = saved.length;
    if (added.isEmpty) {
      if (skipped > 0 && failed.isEmpty) {
        _say('لم يُضف ${counted(skipped, 'كتاب')}: لم تُختر إضبارته');
      } else if (failed.isNotEmpty) {
        _say('تعذّرت الإضافة: ${failed.first}');
      }
      return saved;
    }
    // التوزيع على الاضابير والترحيل التلقائي (السكنر)
    final rt = (route || autoApprove)
        ? await routeAndApprove(s, chosen ?? s.folderOf(added.first), added, route: route && chosen != null, autoApprove: autoApprove)
        : (touched: <ArchiveFolder>{for (final d in added) s.folderOf(d)}, approved: 0, routed: 0, alerts: <String>[]);
    final touched = rt.touched, approved = rt.approved, routed = rt.routed, alerts = rt.alerts;
    try {
      await s.ensureFolders();
      await c.commit(registers: {...touched, ...created});
    } catch (e) {
      // الكتب انضافت (العدد يرجع صحيح حتى أوراق السكنر ما تنضاف مرتين)؛ الحفظ يتعاد بالعملية الجاية
      failed.add('الحفظ: ${friendlyError(e)}');
    }
    if (!mounted) return saved;
    intakeBusy(false);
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
    _say('أُضيفت ${counted(ok, 'وثيقة')} ${kind.label}$auto$how${failed.isEmpty ? '' : ' • تعذّر ${failed.length}: ${failed.first}'}${created.isNotEmpty ? ' • أُنشئت ${counted(created.length, 'إضبارة')} من المرجع' : ''}${skipped > 0 ? ' • لم يُضف $skipped (بلا إضبارة)' : ''}');
    if (alerts.isNotEmpty && mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('archive_folder_alert'),
          icon: const Icon(Icons.warning_amber_rounded),
          title: Text(chosen == null ? 'كتب أُوقفت للمراجعة' : 'كتب لا تخص هذه الإضبارة'),
          content: SingleChildScrollView(child: Text(alerts.join('\n\n'))),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );
    }
    intakeAdded(added);
    return saved;
  }
}
