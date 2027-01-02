import 'dart:math' as math;
import 'dart:io';
import 'dart:typed_data';

import '../common/hint.dart';
import '../common/pick.dart' show messengerOf;
import '../common/pick_files.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../core/archive/page_upright.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/reader.dart';
import '../../core/convert/pdf_builder.dart' show imagesToPdf, ImageFit;
import '../../core/errors.dart';
import '../common/output.dart';
import '../ids/scan_editor.dart' show scanPagesAuto;
import 'archive_auto_sync.dart';
import 'archive_ctx.dart';
import 'folder_screen.dart' show applyRead, fieldName;
import 'zone_editor.dart';
import '../../core/ar_text.dart';
import 'new_year.dart';
import '../../core/archive/folder_refs.dart' show laterYear;
import 'new_folder_fields.dart' show FolderNumberFormatter;
import '../common/danger.dart';
import '../common/actions_ui.dart';

/// مراجعة وثيقة: الصورة، الحقول (المشكوك بيها مميزة وسبب الشك)، تنبيه التكرار، اسم الوحدة من المرجع،
/// تعليم المواضع، والاعتماد الصريح (بعده السجل يتحدث والقارئ يتعلم).
class DocScreen extends StatefulWidget {
  const DocScreen({super.key, required this.ctx, required this.doc});
  final ArchiveCtx ctx;
  final ArchiveDoc doc;
  @override
  State<DocScreen> createState() => _DocScreenState();
}

class _DocScreenState extends State<DocScreen> with ArrivedWork<DocScreen> {
  late final _number = TextEditingController(text: widget.doc.number);
  late final _fileRef = TextEditingController(text: widget.doc.fileRef);
  late final _date = TextEditingController(text: widget.doc.date);
  late final _subject = TextEditingController(text: widget.doc.subject);
  late final _unit = TextEditingController(text: widget.doc.unit);
  late final _inRef = TextEditingController(text: widget.doc.inRef);
  late DocKind _kind = widget.doc.kind;
  int _page = 0;
  bool _busy = false;
  final _dismissedDup = <String>{};
  final _notes = <String, String>{};

  ArchiveStore get s => widget.ctx.store;
  ArchiveDoc get d => widget.doc;

  List<(TextEditingController, String)> get _boxes => [(_number, d.number), (_fileRef, d.fileRef), (_date, d.date), (_subject, d.subject), (_unit, d.unit), (_inRef, d.inRef)];

  /// قيم الوثيقة كما ظهرت هنا: ما لم تغيّره أنت يتحدث إذا عُدّل من جهاز آخر.
  late List<String> _seen;
  late DocKind _seenKind;
  late List<String> _seenPages;
  void _remember() {
    _seen = [for (final b in _boxes) b.$2];
    _seenKind = d.kind;
    _seenPages = [...d.pages];
  }

  @override
  void initState() {
    super.initState();
    _remember();
  }

  @override
  void onArrived(String text) {
    var clash = false, changed = d.kind != _seenKind;
    for (final (i, (c, now)) in _boxes.indexed) {
      if (now == _seen[i]) continue;
      changed = true;
      // ما كتبته ولم تحفظه يبقى أمامك
      c.text == _seen[i] ? c.text = now : clash = clash || c.text != now;
    }
    if (d.kind != _seenKind && _kind == _seenKind) _kind = d.kind;
    if (!listEquals(d.pages, _seenPages) || changed) {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      _turns++;
      _snack(clash ? 'عُدّلت هذه الوثيقة الآن من جهاز آخر، وما كتبته هنا باقٍ أمامك: راجعه قبل الحفظ' : 'تحدّثت هذه الوثيقة من جهاز آخر');
    }
    setState(_remember);
  }

  @override
  void dispose() {
    for (final c in [_number, _fileRef, _date, _subject, _unit, _inRef]) {
      c.dispose();
    }
    super.dispose();
  }

  void _snack(String m) {
    // الرسالة الجديدة تبدّل ما قبلها فوراً (لا تنتظر دورها)
    messengerOf(mounted ? context : null)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  /// يحفظ الحقول بالوثيقة (والمعدّل ما يبقى مشكوك).
  Future<bool> _saveFields() async {
    final date = _date.text.trim().isEmpty ? '' : normalizeDate(_date.text);
    if (_date.text.trim().isNotEmpty && date.isEmpty) {
      _snack('التاريخ غير مفهوم: اكتبه مثل 2026/12/22');
      return false;
    }
    // تاريخ قديم محفوظ هكذا (سجل مستورد) لا يمنع حفظ بقية الحقول
    if (date.isNotEmpty && date != d.date && !isRealDate(date)) {
      _snack('التاريخ $date غير موجود في التقويم: صحّح اليوم أو الشهر');
      return false;
    }
    String? changed(TextEditingController c, String old) => c.text.trim() == old ? null : c.text.trim();
    d.inRef = plainNumber(_inRef.text);
    await s.updateDoc(d,
        number: changed(_number, d.number),
        fileRef: changed(_fileRef, d.fileRef),
        date: date == d.date ? null : date,
        subject: changed(_subject, d.subject),
        unit: changed(_unit, d.unit),
        kind: _kind);
    _date.text = d.date;
    return true;
  }

  /// نافذة سؤال مفتوحة بنص العملية: مؤشر الانتظار يختفي (المستخدم هو الي يقرر هسه).
  bool _asking = false;

  /// عملية وحدة بوقتها (الضغط مرتين ما يكررها)، وأي خطأ (قرص ممتلي، ملف مقفول…) يبين برسالة والشاشة ما تعلك.
  Future<void> _guard(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      _snack('تعذّر: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// تعديل وثيقة مرحّلة: الحقول اللازمة ما تنفرغ، ورقم اضبارة لاضبارة ثانية = نقلها لها (بتأكيد)،
  /// وبعدها كل النماذج تنكتب من جديد (سجل الترحيل، سجل أرقام الكتب، الفهرس).
  Future<void> _saveApprovedEdit() async {
    final empty = [
      if (_number.text.trim().isEmpty) 'رقم الوثيقة',
      if (_date.text.trim().isEmpty) 'التاريخ',
      if (_subject.text.trim().isEmpty) 'الموضوع',
      if (_unit.text.trim().isEmpty) 'الوحدة',
    ];
    if (empty.isNotEmpty) {
      _snack('الوثيقة مرحّلة: لا يجوز أن يكون ${empty.join('، ')} فارغاً. اكتبه، أو اختر «إرجاع للمراجعة» إذا أردت إخراجها من النماذج');
      return;
    }
    final from = s.folderOf(d);
    final oldRef = d.fileRef;
    // تاريخ عُدّل إلى سنة بعد سنة الإضبارة: يُسأل مثل الاعتماد (لا يدخل سجل سنة أخرى بالخطأ)
    ArchiveFolder? otherYear;
    final day = normalizeDate(_date.text), later = day == d.date ? null : laterYear(s, from, day);
    if (later != null && mounted) {
      final right = s.years.where((y) => y.year == later).firstOrNull;
      otherYear = right == null ? null : s.folderByNumber(right.id, _fileRef.text.trim().isEmpty ? from.number : _fileRef.text) ?? s.folderByNumber(right.id, from.number);
      setState(() => _asking = true);
      final a = await askLaterYear(context, docYear: later, folderYear: s.yearOf(s.sectionOf(from)).year, moveTo: otherYear == null ? null : s.describe(otherYear));
      if (!mounted) return;
      setState(() => _asking = false);
      if (a == LaterYear.back) return;
      if (a == LaterYear.keep) otherYear = null;
    }
    if (!await _saveFields()) return;
    final touched = <ArchiveFolder>{from};
    var moved = '';
    if (otherYear != null) {
      await s.updateDoc(d, folder: otherYear);
      _fileRef.text = d.fileRef;
      touched.add(otherYear);
      moved = ' • نُقلت إلى إضبارة «${otherYear.name}» سنة $later';
    }
    final ref = d.fileRef;
    if (otherYear == null && numberKey(ref) != numberKey(oldRef) && numberKey(ref).isNotEmpty && matchFolderNumber(ref, [from.number]) == null) {
      final yearId = s.sectionOf(from).yearId;
      final num = matchFolderNumber(ref, [for (final f in s.foldersOfYear(yearId)) f.number]);
      final target = num == null ? null : s.folderByNumber(yearId, num);
      if (target == null) {
        _snack('لا توجد إضبارة بالرقم ${showNumber(ref)} في هذه السنة: بقيت الوثيقة في إضبارتها «${from.name}»');
      } else if (mounted) {
        setState(() => _asking = true);
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('رقم إضبارة أخرى'),
            content: Text('الرقم ${showNumber(ref)} لإضبارة «${target.name}» في قسم «${s.sectionOf(target).name}».\n'
                'هل تُنقل الوثيقة إليها؟ (تخرج من سجل «${from.name}» وتُضاف إلى سجلها)'),
            actions: [
              TextButton(key: const Key('archive_move_no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('تبقى هنا')),
              FilledButton(key: const Key('archive_move_yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('انقلها')),
            ],
          ),
        );
        if (mounted) setState(() => _asking = false);
        if (go == true) {
          await s.updateDoc(d, folder: target);
          touched.add(target);
          moved = ' • نُقلت إلى إضبارة «${target.name}»';
        } else {
          // تبقى هنا: رقم اضبارتها يرجع رقم هذي الاضبارة (حتى النموذج ما يطبع رقم غلط)
          await s.updateDoc(d, fileRef: from.number);
          _fileRef.text = d.fileRef;
        }
      }
    }
    await widget.ctx.commit(registers: touched);
    _snack('حُفظ التعديل وحُدّثت كل النماذج$moved');
    if (mounted) setState(() {});
  }

  Future<void> _approve() async {
    if (!await _saveFields()) return;
    final dups = s.duplicatesOf(d).where((h) => !_dismissedDup.contains(h.doc.id)).toList();
    if (dups.isNotEmpty) {
      _snack('فيها تشابه مع وثيقة سابقة: اتخذ قرارك من التنبيه أولاً');
      if (mounted) setState(() {});
      return;
    }
    final later = laterYear(s, s.folderOf(d), d.date);
    if (later != null) {
      if (!mounted) return;
      final from = s.folderOf(d), right = s.years.where((y) => y.year == later).firstOrNull;
      final target = right == null ? null : s.folderByNumber(right.id, d.fileRef.isEmpty ? from.number : d.fileRef) ?? s.folderByNumber(right.id, from.number);
      final a = await askLaterYear(context, docYear: later, folderYear: s.yearOf(s.sectionOf(from)).year, moveTo: target == null ? null : s.describe(target));
      if (!mounted || a == LaterYear.back) return;
      if (a == LaterYear.move) {
        await s.updateDoc(d, folder: target);
        await widget.ctx.commit(registers: [from, target!]);
        if (!mounted) return;
        setState(() {});
        // قد يكون في السنة الجديدة كتاب بالرقم نفسه: يُفحص من جديد
        return _approve();
      }
    }
    try {
      s.approve(d);
    } catch (e) {
      _snack(e is StateError ? e.message : friendlyError(e));
      setState(() {});
      return;
    }
    // القارئ يتعلم أشكال أرقام العدد والتاريخ من الوثيقة المعتمدة
    final page = await loadPage(s, d);
    final stored = _layoutFor();
    final lay = page == null || stored == null ? null : await layoutOnPage(stored, page, await widget.ctx.engine(), kind: d.kind);
    if (page != null && lay != null) {
      final r = widget.ctx.digits;
      if (learnFromApproved(r, page, lay, d, s.fileRefParts) > 0) saveDigits(s, r);
    }
    await widget.ctx.commit(registers: [s.folderOf(d)]);
    if (!mounted) return;
    _snack('اعتُمدت • تسلسلها ${s.seqOf(d)} • حُدّث سجل الترحيل');
    Navigator.pop(context);
  }

  /// المستخدم يحدد أي صفحة هي الكتاب الأصلي: تصير أول، والملفات تتسمّى، والبرنامج يتعلم
  /// شلون تنكتب وحدتي بـ«إلى/» (للوارد) حتى المرة الجاية يعرف الأصل وحده.
  Future<void> _makeOriginal() async {
    setState(() => _busy = true);
    try {
      final p = d.pages.removeAt(_page);
      d.pages.insert(0, p);
      final engine = await widget.ctx.engine();
      final page = await loadPage(s, d);
      if (engine != null && page != null) {
        final text = await readPageText(engine, page);
        if (d.kind == DocKind.incoming) s.learnOwnCode(addresseeOf(text));
        d.attachNames = parseAttachmentList(text);
      }
      await s.place(d);
      await widget.ctx.commit(registers: [s.folderOf(d)]);
      _page = 0;
      _snack('أصبحت الأصل، وصار المجلد باسم رقم هذا الكتاب. اضغط «اقرأ من جديد» إذا أردت قراءة بياناته.');
    } catch (e) {
      _snack('تعذّر: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int _turns = 0;

  /// تدوير الصفحة الظاهرة ربع دورة: تُحفظ بمكانها، والسابقة ترجع من «تراجع» في شاشة الأرشفة.
  Future<void> _turn(int q) async {
    if (_busy || d.pages.isEmpty) return;
    setState(() => _busy = true);
    try {
      final i = _page.clamp(0, d.pages.length - 1), ref = d.pages[i], bytes = await s.pageBytes(ref);
      if (bytes == null) throw const FormatException('الصورة غير موجودة');
      final (out, ext) = await turnBytes(bytes, q, png: ref.toLowerCase().endsWith('.png'));
      await s.replacePage(d, i, out, ext);
      await widget.ctx.commit();
      // المسار نفسه بصورة جديدة: لا تبقى القديمة في الذاكرة
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      _turns++;
    } catch (e) {
      _snack('تعذّر التدوير: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// الكتاب يذكر «المرفقات» وعددها يختلف عن المرفقات المضافة: تنبيه + زر إضافة مرفق.
  Widget _attachWarning() {
    final names = d.attachNames;
    final have = d.pages.isEmpty ? 0 : d.pages.length - 1;
    if (names == null || names.length == have) {
      if (names != null && names.isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('المرفقات حسب الكتاب: ${names.join('، ')} ✓', style: Theme.of(context).textTheme.bodySmall),
        );
      }
      return const SizedBox.shrink();
    }
    return Card(
      key: const Key('archive_attach_warning'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: ListTile(
        leading: const Icon(Icons.attach_file_rounded),
        title: Text(names.isEmpty
            ? 'مكتوب في الكتاب أنه بلا مرفقات، لكن أُضيف معه $have'
            : 'الكتاب يذكر ${counted(names.length, 'مرفق')} (${names.join('، ')}) والمضاف $have'),
        subtitle: const Text('أضف الناقص، أو تجاهل التنبيه إذا كانت القراءة خاطئة'),
        trailing: Wrap(spacing: 4, children: [
          if (names.length > have) TextButton(onPressed: _busy ? null : _attach, child: const Text('إضافة')),
          TextButton(
              onPressed: () async {
                setState(() => d.attachNames = null);
                await s.save(); // لا يرجع التنبيه عند فتحها ثانية
              },
              child: const Text('تجاهل')),
        ]),
      ),
    );
  }

  /// مرفق للكتاب (كتاب ثاني، صورة كتاب…) ينحفظ ويه الأصل بمجلد رقم الوثيقة.
  Future<void> _attach() async {
    final src = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('إضافة مرفق للكتاب', style: TextStyle(fontWeight: FontWeight.w700))),
          if (Platform.isAndroid)
            ListTile(leading: const Icon(Icons.document_scanner_rounded), title: const Text('ماسح الهاتف'), onTap: () => Navigator.pop(ctx, 'scan')),
          ListTile(
              key: const Key('archive_attach_files'),
              leading: const Icon(Icons.photo_library_rounded),
              title: Text(Platform.isAndroid ? 'صور من الاستوديو' : 'صور أو PDF'),
              subtitle: const Text('يمكنك اختيار أكثر من صورة'),
              onTap: () => Navigator.pop(ctx, 'images')),
          if (Platform.isAndroid)
            ListTile(
                key: const Key('archive_attach_pdf'),
                leading: const Icon(Icons.picture_as_pdf_rounded),
                title: const Text('ملف PDF أو صور من الملفات'),
                subtitle: const Text('لأكثر من ملف: اضغط مطولاً على الأول ثم اختر الباقي'),
                onTap: () => Navigator.pop(ctx, 'files')),
        ]),
      ),
    );
    if (src == null || !mounted) return;
    final files = <File>[];
    if (src == 'scan') {
      final pages = await scanPagesAuto(context);
      for (var i = 0; i < pages.length; i++) {
        final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}att_${DateTime.now().microsecondsSinceEpoch}_$i.jpg');
        await f.writeAsBytes(pages[i]);
        files.add(f);
      }
    } else {
      final picked = src == 'images' ? await pickImagesOf(title: 'المرفقات') : await pickFilesOf(ext: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'], title: 'المرفقات');
      final paths = <String>[];
      for (final pf in picked) {
        final t = File('${Directory.systemTemp.path}${Platform.pathSeparator}att_${DateTime.now().microsecondsSinceEpoch}_${safeName(pf.name)}');
        await t.writeAsBytes(await pf.readAsBytes());
        paths.add(t.path);
      }
      if (paths.isNotEmpty) files.addAll(await pagesFromFiles(paths));
    }
    if (files.isEmpty) return;
    setState(() => _busy = true);
    try {
      final n = await s.addAttachments(d, [for (final f in files) await widget.ctx.upright(f)]);
      await widget.ctx.commit();
      _snack('أُضيف ${counted(n, 'مرفق')} إلى الكتاب');
    } catch (e) {
      _snack('تعذّر: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _noImageBanner() {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: const Key('archive_doc_no_image'),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(Icons.edit_note_rounded, color: cs.onSecondaryContainer),
        const SizedBox(width: 10),
        Expanded(
          child: Text('وثيقة مكتوبة (بدون صورة): تُرحَّل حقولها إلى النماذج',
              style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  DocLayout? _layoutFor() {
    final all = layoutsOf(s).where((l) => l.kind == d.kind).toList()..sort((a, b) => b.uses.compareTo(a.uses));
    return all.firstOrNull;
  }

  Future<void> _teach([String? field]) async {
    final page = await loadPage(s, d);
    if (page == null || !mounted) return;
    final f = await s.pageFile(d.pages.first);
    // المربعات تطلع بمكانها بهالكتاب (تمشي ويا «العدد/التاريخ/الموضوع») مو بمكان الكتاب القديم
    if (mounted) setState(() => _busy = true);
    PageScan? scan;
    try {
      final engine = await widget.ctx.engine();
      scan = engine == null ? null : await scanPage(page, engine, kind: d.kind);
    } catch (_) {
      scan = null; // بدون فحص: المربعات مثل ما متعلّمة
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    final stored = _layoutFor();
    final existing = stored == null ? null : placeLayout(stored, scan);
    if (!mounted) return;
    final taught = await Navigator.push<DocLayout>(
        context,
        MaterialPageRoute(
            builder: (_) => ZoneEditor(
                  image: f,
                  kind: d.kind,
                  initialField: field,
                  existing: existing,
                  preview: (z) async => readZoneText(page, z, await widget.ctx.engine(), widget.ctx.digits),
                  autoDetect: () async {
                    final e = await widget.ctx.engine();
                    return e == null ? null : autoLayout(page, e, kind: d.kind);
                  },
                )));
    if (taught == null) return;
    // كل مربع ينربط بكلمته، حتى بالكتب الجاية يلكى مكانه حتى لو الترويسة أطول
    final lay = anchorLayout(taught, scan);
    final all = layoutsOf(s)..removeWhere((l) => l.id == lay.id);
    all.add(lay);
    saveLayouts(s, all);
    await s.save();
    await _read(lay);
  }

  Future<void> _read([DocLayout? lay]) async {
    final l = lay ?? _layoutFor();
    final canAi = lay == null && widget.ctx.ai != null && d.pages.isNotEmpty;
    if (l == null && !canAi) {
      _snack('علّم مواضع المعلومات أولاً');
      return;
    }
    setState(() => _busy = true);
    try {
      // Gemini أول (إلا إذا المستخدم توّه علّم المواضع ويريد يجربها)، وبدون نت القارئ الداخلي
      ReadResult? r = canAi
          ? await widget.ctx.aiRead(await s.pageFile(d.pages.first), d.kind, s.folderOf(d), force: true)
          : null;
      if (r == null) {
        if (l == null) {
          _snack('لا يوجد اتصال بالإنترنت للقراءة الذكية، والقارئ الداخلي يحتاج إلى «علّم المواضع» لهذا الشكل');
          return;
        }
        final page = await loadPage(s, d);
        if (page == null) return;
        final engine = await widget.ctx.engine();
        r = await readDocument(s, page, await layoutOnPage(l, page, engine, kind: d.kind), engine, widget.ctx.digits, kind: d.kind);
        if (canAi) _snack('لا يوجد اتصال بالإنترنت: قُرئت بالقارئ الداخلي');
      }
      if (d.status == DocStatus.approved) {
        // مرحّلة: القراءة تملأ الخانات فقط، ولا يتغير السجل إلا بـ«حفظ التعديل»
        final x = r;
        setState(() {
          for (final (c, v) in [
            (_number, x.number),
            (_date, isRealDate(x.date) ? x.date : ''),
            (_subject, x.subject),
            if (d.kind == DocKind.incoming) (_unit, x.unit),
            if (d.kind == DocKind.incoming) (_inRef, x.inRef),
            (_fileRef, x.doubts.contains('fileRef') ? '' : x.fileRef),
          ]) {
            if (v.trim().isNotEmpty) c.text = v;
          }
        });
        _snack('مُلئت الخانات من الصورة: راجعها ثم اضغط «حفظ التعديل»');
        return;
      }
      await applyRead(s, d, r);
      _notes
        ..clear()
        ..addAll(r.notes);
      _number.text = d.number;
      _fileRef.text = d.fileRef;
      _date.text = d.date;
      _subject.text = d.subject;
      _unit.text = d.unit;
      _inRef.text = d.inRef;
      await s.save();
    } catch (e) {
      _snack('تعذّرت القراءة: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الوثيقة؟'),
        content: const Text('تُنقل إلى سلة المحذوفات وتبقى فيها 30 يوماً يمكنك خلالها استرجاعها. يُعاد التسلسل تلقائياً.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(style: dangerFilled(ctx), key: const Key('archive_delete_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    var done = false;
    await _guard(() async {
      s.trash(d);
      await widget.ctx.commit(registers: [s.folderOf(d)]);
      done = true;
    });
    if (!done || !mounted) return;
    // تراجع مباشر من الرسالة (غير السلة)
    final messenger = ScaffoldMessenger.of(context);
    final ctx = widget.ctx;
    final doc = d, at = d.approvedAt;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(
      content: const Text('حُذفت (في السلة)'),
      action: SnackBarAction(
          label: 'تراجع',
          onPressed: () async {
            ctx.store.restore(doc, at: at);
            await ctx.commit(registers: [ctx.store.folderOf(doc)]);
          }),
    ));
  }

  /// تراجع عن الاعتماد (بتأكيد): ترجع للمراجعة وتطلع من السجل لحد ما تعتمدها من جديد.
  Future<void> _unapprove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إرجاع للمراجعة؟'),
        content: const Text('تخرج الوثيقة من سجل الترحيل ويُعاد التسلسل، إلى أن تعتمدها من جديد.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_unapprove_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إرجاع')),
        ],
      ),
    );
    if (ok != true) return;
    await _guard(() async {
      s.unapprove(d);
      await widget.ctx.commit(registers: [s.folderOf(d)]);
    });
    if (mounted) setState(() {});
  }

  Future<void> _toPdf() async {
    Uint8List? pdf;
    await _guard(() async {
      final imgs = <Uint8List>[];
      for (final p in d.pages) {
        final b = await s.pageBytes(p);
        if (b == null) return _snack('إحدى صور الكتاب غير موجودة');
        imgs.add(b);
      }
      pdf = await imagesToPdf(imgs, fit: ImageFit.original);
    });
    if (pdf == null || !mounted) return;
    // ينحفظ أو يتشارك وين ما تريد (ما ينضاف ملف داخل الأرشيف حتى يبقى ترتيبه: ملف أو مجلد باسم الرقم)
    await deliverOutputs(context, [('${safeName(d.number.isEmpty ? 'وثيقة' : indicDigits(d.number))}.pdf', pdf!)], title: 'PDF الوثيقة');
  }

  /// نقل الوثيقة لاضبارة ثانية: اختيار صريح مع اسمها ورقمها وقسمها وسنتها.
  Future<void> _moveTo() async {
    if (s.folders.every((f) => f.id == d.folderId)) return _snack('لا توجد إضبارة أخرى');
    // سنة تاريخ الكتاب أولاً، ثم سنة إضبارته، ثم باقي السنين من الأحدث
    final mine = s.sectionOf(s.folderOf(d)).yearId, own = int.tryParse(normalizeDate(d.date).split('/').first);
    int rank(ArchiveYear y) => y.year == own ? 0 : (y.id == mine ? 1 : 2);
    final years = [...s.years]..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : b.year.compareTo(a.year));
    final target = await showDialog<ArchiveFolder>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('انقل إلى إضبارة'),
        children: [
          for (final y in years)
            if (s.foldersOfYear(y.id).any((f) => f.id != d.folderId)) ...[
              if (s.years.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                  child: Text('سنة ${y.year}', style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(ctx).colorScheme.primary)),
                ),
              for (final f in s.foldersOfYear(y.id).where((f) => f.id != d.folderId))
                SimpleDialogOption(key: Key('move_to_${f.id}'), onPressed: () => Navigator.pop(ctx, f), child: Text(s.describe(f))),
            ],
        ],
      ),
    );
    if (target == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الوجهة'),
        content: Text('من: ${s.describe(s.folderOf(d))}\nإلى: ${s.describe(target)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('انقل')),
        ],
      ),
    );
    if (ok != true) return;
    await _moveFolder(target);
  }

  Future<void> _moveFolder(ArchiveFolder target) => _guard(() async {
        final from = s.folderOf(d);
        await s.updateDoc(d, folder: target);
        await widget.ctx.commit(registers: [from, target]);
        // رقم الإضبارة على الشاشة = رقم الجديدة، حتى الحفظ بعدها لا يرجع القديم
        if (mounted) setState(() => _fileRef.text = d.fileRef);
        _snack('نُقلت إلى إضبارة «${target.name}» ${showNumber(target.number)}');
      });

  /// تغيير الصنف: صور الكتاب تنتقل لمجلد صنفها، والمرحّلة ينتقل سطرها لسجل صنفها، فوراً.
  Future<void> _setGrade(String g) => _guard(() async {
        s.setGrade(d, g);
        await s.place(d);
        if (d.status == DocStatus.approved) {
          await widget.ctx.commit(registers: [s.folderOf(d)]);
        } else {
          await s.save();
        }
        if (mounted) setState(() {});
      });

  Widget _field(String key, String label, TextEditingController c, {int lines = 1, String? hint}) {
    final doubt = d.doubts.contains(key);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: Key('archive_field_$key'),
          controller: c,
          minLines: 1,
          maxLines: lines,
          textDirection: TextDirection.rtl,
          inputFormatters: key == 'fileRef' ? [FolderNumberFormatter()] : null,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            fillColor: doubt ? scheme.errorContainer.withValues(alpha: 0.5) : null,
            // المشكوك بحدود حمرة واضحة
            enabledBorder: doubt
                ? OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: scheme.error, width: 1.4))
                : null,
            suffixIcon: doubt
                ? IconButton(
                    key: Key('archive_confirm_$key'),
                    tooltip: 'القيمة صحيحة',
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    onPressed: () async {
                      if (!await _saveFields()) return; // القيمة نفسها مرفوضة (تاريخ غير موجود): لا تُؤكَّد
                      s.confirmField(d, key);
                      await s.save();
                      if (mounted) setState(() {});
                    })
                : null,
          ),
          onChanged: (_) {
            // الجهة: «ثبّته اسم وحدتي» والاقتراحات والإضافة إلى المرجع تتبع ما يُكتب
            if (key == 'unit' || d.doubts.contains(key)) setState(() {});
          },
        ),
        if (doubt)
          Padding(
            padding: const EdgeInsets.only(top: 4, right: 4),
            child: Text('⚠️ ${_notes[key] ?? 'تحقق من ${fieldName(key)} وصحّحها أو اضغط ✓ إذا صحيحة'}',
                style: TextStyle(color: scheme.error, fontSize: 12)),
          ),
      ]),
    );
  }

  /// الوحدة: إذا ما تطابق المرجع تنبيه + اقتراحات + إضافتها للمرجع.
  Widget _unitField() {
    final m = s.matchUnit(_unit.text);
    final inRef = m.exact != null;
    final out = d.kind == DocKind.outgoing;
    final text = _unit.text.trim();
    // اسم وحدتي لسنة هالكتاب (السنين القديمة إلها اسمها الثابت)
    final year = s.yearOf(s.sectionOf(s.folderOf(d))).year;
    final yearOwn = s.yearUnits.containsKey('$year');
    final own = s.ownUnitOfYear(year);
    final isOwn = own.trim().isNotEmpty && arabicKey(text) == arabicKey(own);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _field('unit', out ? 'اسم الوحدة الصادر منها الكتاب' : 'اسم الوحدة الوارد منها الكتاب', _unit),
      // الصادرة: اسم وحدتي ثابت من المرجع؛ إذا مختلف أو ما مثبّت بعد: أزرار التثبيت
      if (out)
        Wrap(spacing: 6, runSpacing: 4, children: [
          if (isOwn)
            const Chip(avatar: Icon(Icons.verified_rounded, size: 16), label: Text('اسم وحدتك (ثابت من المرجع)'))
          else ...[
            if (own.trim().isNotEmpty)
              ActionChip(
                key: const Key('archive_unit_use_own'),
                avatar: const Icon(Icons.home_work_rounded, size: 16),
                label: Text('وحدتي: $own'),
                onPressed: () => setState(() => _unit.text = own),
              ),
            if (text.isNotEmpty)
              ActionChip(
                key: const Key('archive_unit_set_own'),
                avatar: const Icon(Icons.push_pin_rounded, size: 16),
                label: const Text('ثبّته اسم وحدتي'),
                onPressed: () async {
                  final ok = own.trim().isEmpty ||
                      await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                    title: const Text('تغيير اسم وحدتك؟'),
                                    content: Text('من «$own» إلى «$text»: سيُكتب في كل الصادرة القادمة${yearOwn ? ' لسنة $year' : ''}.'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تغيير')),
                                    ],
                                  )) ==
                          true;
                  if (!ok) return;
                  await _guard(() async {
                    if (!await _saveFields()) return;
                    if (yearOwn) {
                      s.setYearUnit(year, text);
                    } else {
                      s.ownUnit = text;
                    }
                    s.confirmField(d, 'unit');
                    // الاسم مطبوع في واجهة كل إضبارة وعنوان سجلها وفهرسها: تُكتب كلها به
                    final f = s.folderOf(d);
                    for (final y in s.years) {
                      if (!yearOwn || y.year == year) widget.ctx.rewriteYear(y.id);
                    }
                    await widget.ctx.commit(registers: yearOwn ? s.foldersOfYear(s.sectionOf(f).yearId) : s.folders);
                  });
                  if (mounted) setState(() {});
                },
              ),
          ],
          ActionChip(
            key: const Key('archive_unit_teach'),
            avatar: const Icon(Icons.touch_app_rounded, size: 16),
            label: const Text('حدّد له من أين يأخذ الاسم'),
            onPressed: _busy ? null : () => _teach('unit'),
          ),
        ]),
      if (!out && text.isNotEmpty && !inRef)
        Card(
          color: Theme.of(context).colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(m.suggestions.isEmpty ? 'الاسم غير موجود في المرجع' : 'الاسم ناقص أو مختلف عن المرجع، هل تقصد:',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Wrap(spacing: 6, children: [
                for (final u in m.suggestions)
                  ActionChip(
                    label: Text(u.name),
                    onPressed: () => setState(() {
                      _unit.text = u.name;
                    }),
                  ),
                ActionChip(
                  key: const Key('archive_unit_add_ref'),
                  avatar: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('أضفه إلى المرجع'),
                  onPressed: () async {
                    s.addUnit(_unit.text.trim());
                    await s.save();
                    if (mounted) setState(() {});
                  },
                ),
              ]),
            ]),
          ),
        ),
    ]);
  }

  /// المستخدم أكّد إنها مو مكررة. الصادرة: يسأل أي سلسلة (عادي/سري/سري للغاية/سري وشخصي) ويتعلّم؛
  /// إذا نفس السلسلة يبقى «مو مكررة» محفوظ. الواردة: «مو مكررة» ينحفظ.
  Future<void> _notDuplicate(ArchiveDoc other) async {
    if (d.kind == DocKind.outgoing) {
      final pick = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          key: const Key('archive_series_ask'),
          title: Text('رقم ${showNumber(d.number)} مستخدم لكتاب صادر آخر في هذه السنة. هذا الصادر:'),
          children: [
            for (final (i, x) in ArchiveStore.outgoingSeries.indexed)
              SimpleDialogOption(
                key: Key('archive_series_pick_$i'),
                onPressed: () => Navigator.pop(ctx, x),
                child: Row(children: [
                  Icon(x == s.suggestSeries(d) ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('صادر ${ArchiveStore.seriesLabel(x)}${x == other.series ? '  (مثل السابق)' : ''}', softWrap: true),
                  ),
                ]),
              ),
          ],
        ),
      );
      if (pick == null) return;
      s.setSeries(d, pick);
      if (pick == other.series) s.markNotDuplicate(d, other);
    } else {
      s.markNotDuplicate(d, other);
    }
    await _saveSeries();
    if (mounted) setState(() {});
  }

  /// سلسلة الصادر (عادي/سري/سري للغاية/سري وشخصي): الترقيم بكل سلسلة لحاله.
  /// نوع الصادر ينكتب بالملاحظات: المعتمد سجله ينعاد.
  Future<void> _saveSeries() async {
    if (d.status == DocStatus.approved) {
      await widget.ctx.commit(registers: [s.folderOf(d)]);
    } else {
      await s.save();
    }
  }

  /// نوع الصادر يطلع بس إذا مو عادي (ينختار وقت تنبيه التكرار)، حتى يتعدّل بعدين.
  Widget _seriesField() {
    if (d.kind != DocKind.outgoing || d.series.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('الصادر:'),
        for (final (i, x) in ArchiveStore.outgoingSeries.indexed)
          ChoiceChip(
            key: Key('archive_series_$i'),
            label: Text(ArchiveStore.seriesLabel(x)),
            selected: d.series == x,
            onSelected: (_) async {
              s.setSeries(d, x);
              await _saveSeries();
              if (mounted) setState(() {});
            },
          ),
      ]),
    );
  }

  Widget _duplicates() {
    final dups = s.duplicatesOf(d).where((h) => !_dismissedDup.contains(h.doc.id)).toList();
    if (dups.isEmpty) return const SizedBox.shrink();
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('⚠️ احتمال تكرار', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final h in dups) ...[
            const SizedBox(height: 6),
            Text('${h.reason}\nالسابقة: ${h.doc.kind.label} رقم ${showNumber(h.doc.number)} • ${h.doc.date} • ${h.doc.subject}'),
            Wrap(spacing: 6, children: [
              TextButton(
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: widget.ctx, doc: h.doc)));
                  if (mounted) setState(() {}); // ربما عُدّلت أو حُذفت
                },
                child: const Text('افتح السابقة'),
              ),
              TextButton(key: const Key('archive_dup_keep'), onPressed: () => _notDuplicate(h.doc), child: const Text('ليست مكررة (احتفظ بالاثنتين)')),
              TextButton(style: dangerPlain(context), onPressed: _delete, child: const Text('احذف هذه')),
            ]),
          ],
          const Text('أو عدّل الرقم/التاريخ/النوع في الأسفل إذا قُرئت خطأً.', style: TextStyle(fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _folderWarning() {
    if (!d.doubts.contains('folder')) return const SizedBox.shrink();
    final year = s.sectionOf(s.folderOf(d)).yearId;
    final match = s.folderByNumber(year, d.fileRef);
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('⚠️ رقم الإضبارة في الوثيقة ${showNumber(d.fileRef)} يختلف عن رقم هذه الإضبارة ${showNumber(s.folderOf(d).number)}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 6, children: [
            TextButton(
              key: const Key('archive_folder_keep'),
              onPressed: () async {
                s.confirmField(d, 'folder');
                await s.save();
                if (mounted) setState(() {});
              },
              child: const Text('أبقِها هنا'),
            ),
            if (match != null)
              TextButton(
                onPressed: _busy ? null : () => _moveFolder(match),
                child: Text('انقلها إلى ${match.name}'),
              ),
            TextButton(onPressed: _moveTo, child: const Text('اختر إضبارة')),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // أُزيلت والشاشة مفتوحة (مزامنة أو تراجع): لا تُرسم بياناتها
    if (!s.folders.any((x) => x.id == d.folderId)) {
      return Scaffold(
        appBar: AppBar(title: const Text('الوثيقة')),
        body: const EmptyState(icon: Icons.description_outlined, title: 'لم تعد هذه الوثيقة موجودة', hint: 'ارجع إلى شاشة الأرشفة. يمكنك إعادتها من زر «تراجع» هناك.'),
      );
    }
    final f = s.folderOf(d);
    final pageRef = d.pages.isEmpty ? null : d.pages[_page.clamp(0, d.pages.length - 1)];
    final wide = MediaQuery.sizeOf(context).width > 900;
    final viewer = pageRef == null
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('وثيقة مكتوبة (بدون صورة)\nتُرحَّل حقولها إلى النماذج. ويمكنك إضافة صورتها بزر «إضافة صورة» إن أردت.', textAlign: TextAlign.center),
            ),
          )
        : Column(children: [
            Expanded(
              child: Stack(fit: StackFit.expand, children: [
                InteractiveViewer(
                  maxScale: 6,
                  child: ArchivePageImage(key: ValueKey('$pageRef|$_turns'), store: s, ref: pageRef),
                ),
                PositionedDirectional(
                  bottom: 6,
                  end: 6,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final (key, q, icon, tip) in const [('archive_turn_right', 1, Icons.rotate_right_rounded, 'تدوير لليمين'), ('archive_turn_left', 3, Icons.rotate_left_rounded, 'تدوير لليسار')])
                      IconButton.filledTonal(key: Key(key), tooltip: tip, icon: Icon(icon), onPressed: _busy ? null : () => _turn(q)),
                  ]),
                ),
              ]),
            ),
            if (d.pages.length > 1)
              Wrap(spacing: 6, children: [
                for (var i = 0; i < d.pages.length; i++)
                  ChoiceChip(label: Text(i == 0 ? 'الأصل' : 'مرفق $i'), selected: i == _page, onSelected: (_) => setState(() => _page = i)),
                if (_page > 0)
                  ActionChip(
                    key: const Key('archive_make_original'),
                    avatar: const Icon(Icons.star_rounded, size: 18),
                    label: const Text('هذا الأصل'),
                    onPressed: _busy ? null : _makeOriginal,
                  ),
              ]),
          ]);
    // الاعتماد ثابت ظاهر دائماً، ومع لوحة المفاتيح يصعد فوقها
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bar = SaveBar(
      button: FilledButton.icon(
        key: const Key('archive_approve'),
        style: saveFilled(context),
        icon: const Icon(Icons.verified_rounded),
        label: Text(d.status == DocStatus.approved ? 'حفظ التعديل' : 'اعتماد وترحيل'),
        onPressed: _busy
            ? null
            : () async {
                await _guard(d.status == DocStatus.approved ? _saveApprovedEdit : _approve);
              },
      ),
    );
    final list = ListView(key: const Key('archive_doc_form'), padding: const EdgeInsets.all(12), children: [
      Text(s.describe(f), style: Theme.of(context).textTheme.bodySmall),
      if (d.status == DocStatus.approved) Text('معتمدة • التسلسل ${s.seqOf(d)}', style: const TextStyle(fontWeight: FontWeight.w700)),
      if (d.status == DocStatus.pending) const Text('جديدة: راجعها واعتمدها', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      SegmentedButton<DocKind>(
        segments: const [
          ButtonSegment(value: DocKind.outgoing, label: Text('صادرة')),
          ButtonSegment(value: DocKind.incoming, label: Text('واردة')),
        ],
        selected: {_kind},
        onSelectionChanged: (v) => setState(() => _kind = v.first),
      ),
      const SizedBox(height: 10),
      Row(children: [
        const Text('الصنف: '),
        const SizedBox(width: 6),
        SegmentedButton<String>(
          key: const Key('archive_grade'),
          segments: [for (final g in ArchiveStore.grades) ButtonSegment(value: g, label: Text(g))],
          selected: {d.grade.isEmpty ? s.defaultGrade(f, d.kind) : d.grade},
          onSelectionChanged: _busy ? null : (v) => _setGrade(v.first),
        ),
        if (d.doubts.contains('grade')) ...[
          const SizedBox(width: 4),
          IconButton(
              key: const Key('archive_grade_ok'),
              tooltip: 'تأكيد الصنف',
              icon: const Icon(Icons.check_circle_outline_rounded),
              onPressed: _busy ? null : () => _setGrade(d.grade.isEmpty ? s.defaultGrade(f, d.kind) : d.grade)),
          Expanded(child: Text(_notes['grade'] ?? 'اختر الصنف', style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ],
      ]),
      const SizedBox(height: 10),
      _folderWarning(),
      _attachWarning(),
      _seriesField(),
      _duplicates(),
      _field('number', 'رقم الوثيقة', _number, hint: 'من العدد (المكتوب باليد غالباً)'),
      _field('fileRef', _kind == DocKind.incoming ? 'رقم الإضبارة (بخط اليد أعلى الكتاب)' : 'رقم الإضبارة في العدد', _fileRef,
          hint: 'مثل ٤٥/٢ (من اليمين)'),
      if (_kind == DocKind.incoming) _field('inRef', 'رقم الوارد بخط اليد (اختياري)', _inRef, hint: 'الرقم بجانب رقم الإضبارة'),
      _field('date', 'التاريخ', _date, hint: '2026/12/22'),
      _field('subject', 'الموضوع (كامل بدون تلخيص)', _subject, lines: 4),
      _unitField(),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        // تعليم المواضع والقراءة يشتغلون على الصورة: الوثيقة بالكتابة ما إلها
        if (d.pages.isNotEmpty) ...[
          OutlinedButton.icon(key: const Key('archive_teach'), icon: const Icon(Icons.highlight_alt_rounded), label: const Text('علّم المواضع'), onPressed: _busy ? null : _teach),
          OutlinedButton.icon(key: const Key('archive_read'), icon: const Icon(Icons.document_scanner_outlined), label: const Text('اقرأ من جديد'), onPressed: _busy ? null : () => _read()),
        ],
        OutlinedButton.icon(key: const Key('archive_attach'), icon: const Icon(Icons.attach_file_rounded), label: Text(d.pages.isEmpty ? 'إضافة صورة' : 'إضافة مرفق'), onPressed: _busy ? null : _attach),
        OutlinedButton.icon(icon: const Icon(Icons.drive_file_move_rounded), label: const Text('نقل'), onPressed: _busy ? null : _moveTo),
        if (d.pages.isNotEmpty) OutlinedButton.icon(icon: const Icon(Icons.picture_as_pdf_rounded), label: const Text('PDF'), onPressed: _busy ? null : _toPdf),
        OutlinedButton.icon(
            key: const Key('archive_delete'), icon: const DangerIcon(Icons.delete_outline_rounded), label: const Text('حذف'), onPressed: _busy ? null : _delete),
      ]),
      if (_busy && !_asking) const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
      if (d.status == DocStatus.approved)
        TextButton.icon(
          key: const Key('archive_unapprove'),
          icon: const Icon(Icons.undo_rounded),
          label: const Text('إرجاع للمراجعة (تراجع عن الاعتماد)'),
          onPressed: _busy ? null : _unapprove,
        ),
    ]);
    final form = BarredPane(bar: wide || typing ? bar : null, child: list);
    return Scaffold(
      bottomNavigationBar: wide || typing ? null : bar,
      appBar: AppBar(title: Text('وثيقة ${_kind.label} ${d.number.isEmpty ? '' : showNumber(d.number)}')),
      body: wide
          ? Row(children: [
              // بدون صورة: لوحة صغيرة بالجنب والحقول تاخذ أغلب الشاشة
              if (d.pages.isEmpty) SizedBox(width: 320, child: viewer) else Expanded(flex: 5, child: viewer),
              const VerticalDivider(width: 1),
              Expanded(flex: 4, child: form),
            ])
          : d.pages.isEmpty
              // بدون صورة: شريط صغير بدل نص الشاشة فارغ
              ? Column(children: [_noImageBanner(), Expanded(child: form)])
              : Column(children: [SizedBox(height: typing ? math.max(90, (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom) * 0.25) : MediaQuery.sizeOf(context).height * 0.35, child: viewer), const Divider(height: 1), Expanded(child: form)]),
    );
  }
}

/// صورة صفحة من الأرشيف: المفتوحة مباشرة، والي داخل zip الكتب المصورة تنفتح بنسخة مؤقتة.
class ArchivePageImage extends StatefulWidget {
  const ArchivePageImage({super.key, required this.store, required this.ref});
  final ArchiveStore store;
  final String ref;

  @override
  State<ArchivePageImage> createState() => _ArchivePageImageState();
}

class _ArchivePageImageState extends State<ArchivePageImage> {
  Future<File>? _file;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ArchivePageImage old) {
    super.didUpdateWidget(old);
    if (old.ref != widget.ref || old.store != widget.store) _load();
  }

  // الصورة المحفوظة بالمجلد تنفتح مباشرة؛ إذا انمسحت أو بالـ zip القديم: من مكانها أو من نسخة نيكسا
  void _load() => _file = !ArchiveStore.isZipRef(widget.ref) && File('${widget.store.root.path}${Platform.pathSeparator}${widget.ref}').existsSync()
      ? null
      : widget.store.pageFile(widget.ref);

  Widget _img(File f) => Image.file(f, fit: BoxFit.contain, cacheWidth: 1600, errorBuilder: (_, __, ___) => const Center(child: Text('تعذّر عرض الصورة')));

  @override
  Widget build(BuildContext context) {
    final fut = _file;
    if (fut == null) return _img(File('${widget.store.root.path}${Platform.pathSeparator}${widget.ref}'));
    return FutureBuilder<File>(
      future: fut,
      builder: (_, snap) {
        if (snap.hasError) return const Center(child: Text('تعذّر عرض الصورة'));
        // بدون مؤشر متحرك (ينفتح بلحظة)
        if (!snap.hasData) return const Center(child: Icon(Icons.image_outlined, size: 48));
        return _img(snap.data!);
      },
    );
  }
}
