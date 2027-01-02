import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ar_text.dart';
import '../../core/archive/page_upright.dart';
import '../../core/archive/archive_index.dart' show compareFolderNumbers;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart' show learnFolderRef;
import '../../core/archive/manual_doc.dart';
import '../../core/archive/reader.dart';
import '../../core/archive/section_keys.dart';
import '../../core/archive/text_predict.dart';
import '../../core/errors.dart';
import '../common/pick.dart' show messengerOf;
import '../common/pick_files.dart';
import '../common/ui.dart';
import '../ids/scan_editor.dart' show scanPagesAuto;
import 'archive_ctx.dart';
import 'doc_intake.dart';
import 'doc_screen.dart';
import 'folder_screen.dart' show applyRead;
import 'forms_delete_screen.dart';
import 'new_folder_fields.dart';
import 'page_zoom.dart';
import 'new_year.dart';
import '../../core/archive/folder_suggest.dart';
import 'new_project_screen.dart' show bringRefs;
import 'undo_ui.dart';
import '../common/danger.dart';
import '../common/actions_ui.dart';

/// إضافة وثيقة من شاشة واحدة لكل الأقسام والأضابير: بصورة (مع مرفقات أو بدونها) أو مكتوبة.
/// ١) صورة الكتاب: اختيارية، وتُقرأ منها الحقول. ٢) بيانات الكتاب. ٣) الوجهة: القسم، والرقم بثلاث خانات من اليمين
/// (مفتاح القسم، الإضبارة، التخصيص). غير الموجود (قسم أو إضبارة) يُنشأ بكل متطلباته.
/// بعد الحفظ تترحّل للنماذج فوراً (إذا كاملة وما مكررة)، والشاشة تبقى للوثيقة التالية.
class ManualDocScreen extends StatefulWidget {
  const ManualDocScreen({super.key, required this.ctx, required this.yearId, this.folder, this.kind = DocKind.incoming});
  final ArchiveCtx ctx;
  final String yearId;
  final DocKind kind;

  /// فُتحت من إضبارة: رقمها مكتوب.
  final ArchiveFolder? folder;
  @override
  State<ManualDocScreen> createState() => _ManualDocScreenState();
}

/// حقول الكتاب التي تُقرأ من الصورة وأسماؤها.
const _fieldNames = {'number': 'رقم الوثيقة', 'date': 'التاريخ', 'unit': 'الوحدة', 'subject': 'الموضوع', 'inRef': 'رقم الوارد', 'fileRef': 'رقم الإضبارة'};

class _ManualDocScreenState extends State<ManualDocScreen> with DocIntake<ManualDocScreen> {
  ArchiveStore get s => widget.ctx.store;
  late DocKind _kind = widget.kind;
  late String _yearId = widget.yearId;
  final _number = TextEditingController(), _unit = TextEditingController(), _subject = TextEditingController(), _inRef = TextEditingController();
  late final _date = TextEditingController(text: screenDigits(_today));
  final _unitFocus = FocusNode(), _subjectFocus = FocusNode(), _numberFocus = FocusNode();
  final _scroll = ScrollController();

  // الوجهة: خانات الرقم من اليمين
  final _new = NewFolderInput();
  TextEditingController get _key => _new.sectionKey;
  final _folderNo = TextEditingController(), _spec = TextEditingController();

  /// صور الكتاب: الأولى الكتاب نفسه والباقي مرفقاته.
  final _pages = <File>[];
  ReadResult? _read;
  var _readRun = 0;
  bool _reading = false, _busy = false;

  /// ما كتبه البرنامج من الصورة (يُبدَّل بقراءة جديدة)، والحقول التي تحتاج تأكيدك.
  final _auto = <String, String>{};
  final _doubt = <String>{};

  /// الرقم باقٍ من الوثيقة السابقة ولم يُقرأ رقم من هذه الصورة: لا يُحفظ الكتاب فيها قبل تأكيدك.
  bool _carried = false;

  /// الإضبارة كتبها البرنامج من شبه الموضوع بكتبك السابقة: تحتاج تأكيدك.
  bool _guessed = false;

  /// الإضبارة من عدد الجهة المرسلة (لا رقم مكتوب باليد): تحتاج تأكيدك.
  bool _fromSender = false;

  /// الحقول مملوءة من القراءة الأولى، والثانية تدققها الآن.
  bool _checking = false;

  /// قُرئت بلا إنترنت (أقل دقة).
  bool _offline = false;

  /// ما أكده المستخدم أثناء التدقيق وقيمته: لا يُسأل عنه ثانية.
  final _okd = <String, String>{};

  void _confirm(String f) => setState(() {
        _doubt.remove(f);
        _okd[f] = _valueOf(f);
      });

  String _done = '';
  bool _doneOk = true;
  ArchiveDoc? _last;
  final _added = <ArchiveDoc>[];

  static String get _today {
    final n = DateTime.now();
    return '${n.year}/${n.month.toString().padLeft(2, '0')}/${n.day.toString().padLeft(2, '0')}';
  }

  @override
  ArchiveCtx get intakeCtx => widget.ctx;
  @override
  ArchiveFolder? get intakeFolder => widget.folder;
  @override
  String get intakeYearId => _yearId;
  @override
  void intakeBusy(bool on) {
    if (mounted) setState(() => _busy = on);
  }

  @override
  void intakeAdded(List<ArchiveDoc> docs) {
    if (mounted) setState(() => _added.insertAll(0, docs.reversed));
  }

  @override
  void initState() {
    super.initState();
    _auto['date'] = _date.text;
    for (final x in [_unitFocus, _subjectFocus, _numberFocus]) {
      x.addListener(() {
        if (mounted) setState(() {});
      });
    }
    final f = widget.folder;
    if (f != null) _setNumber(f.number);
  }

  @override
  void dispose() {
    _reread?.cancel();
    for (final c in [_number, _date, _unit, _subject, _inRef, _folderNo, _spec]) {
      c.dispose();
    }
    _unitFocus.dispose();
    _subjectFocus.dispose();
    _numberFocus.dispose();
    _scroll.dispose();
    _new.dispose();
    super.dispose();
  }

  void _snack(String m) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  // ───── الوجهة ─────

  /// الرقم المكتوب في الخانات بترتيب هذا الأرشيف.
  String get _fileRef {
    final p = [for (final c in [_key, _folderNo, _spec]) westernDigits(c.text.trim())];
    if (p[1].isEmpty) return '';
    return SectionKeys.of(s).write(p[0], p[1], p[2]);
  }

  FolderTarget get _target => folderTargetFor(s, _yearId, _fileRef);

  void _setNumber(String number) {
    final p = [for (final x in numberKey(folderNumberOnly(plainNumber(number))).split('/')) if (x.isNotEmpty) x];
    final o = SectionKeys.of(s).fromRight ? p : p.reversed.toList();
    _key.text = o.length > 1 ? screenDigits(o.first) : '';
    _folderNo.text = o.isEmpty ? '' : screenDigits(o.length > 1 ? o[1] : o.first);
    _spec.text = o.length > 2 ? screenDigits(o.skip(2).join('/')) : '';
    _numberChanged();
  }

  /// تغيّر الرقم: إضبارته موجودة ← قسمها يُكتب، وإلا يُقترح القسم والاسم من المرجع أو المفتاح.
  void _numberChanged() {
    final t = _target;
    if (t.folder != null) {
      _new.show(s.sectionOf(t.folder!).name, t.folder!.name);
    } else {
      _new.suggest(s, _yearId, t, _fileRef.isEmpty && _key.text.isNotEmpty ? '${_key.text}/0' : _fileRef, withKey: false);
    }
  }

  /// كُتب في خانة رقم كامل («٤٧/١») أو لُصق: يتوزع على الخانات.
  void _boxChanged(TextEditingController c) {
    _doubt.remove('fileRef');
    if (c.text.contains('/')) {
      if (c != _spec && RegExp(r'\d').hasMatch(westernDigits(c.text.split('/').last))) _setNumber(c.text);
    } else {
      _numberChanged();
    }
    setState(() {});
  }

  /// اختار القسم أو كتبه (اسمه أو مفتاحه): مفتاحه يُكتب في خانته.
  void _sectionChanged() {
    final keys = SectionKeys.of(s), typed = _new.section.text.trim(), name = typed.isEmpty ? null : keys.resolve(typed);
    final k = name == null ? null : keys.keyOf(name);
    final now = _target.folder;
    if (k != null) {
      // كانت إضبارة قسم آخر مختارة: رقمها لا يبقى مع القسم الجديد
      if (now != null && sectionNameKey(s.sectionOf(now).name) != sectionNameKey(name!)) {
        _folderNo.clear();
        _spec.clear();
      }
      _key.text = screenDigits(k);
    }
    setState(() {});
  }

  // ───── الصور والقراءة ─────

  Future<void> _addPages(String src) async {
    final files = <File>[];
    try {
      if (src == 'scan') {
        for (final (i, b) in (await scanPagesAuto(context)).indexed) {
          final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}scan_${DateTime.now().microsecondsSinceEpoch}_$i.jpg');
          await f.writeAsBytes(b);
          files.add(f);
        }
      } else {
        const title = 'اختر الكتاب ومرفقاته';
        final picked = src == 'images' ? await pickImagesOf(title: title) : await pickFilesOf(ext: const ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'], title: title);
        if (picked.isEmpty || !mounted) return;
        setState(() => _busy = true);
        final paths = <String>[];
        for (final (i, pf) in picked.indexed) {
          final t = File('${Directory.systemTemp.path}${Platform.pathSeparator}in_${DateTime.now().microsecondsSinceEpoch}_${i}_${safeName(pf.name)}');
          await t.writeAsBytes(await pf.readAsBytes());
          paths.add(t.path);
        }
        files.addAll(await pagesFromFiles(paths));
      }
    } catch (e) {
      _snack('تعذّرت إضافة الصورة: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (files.isEmpty || !mounted) return;
    final first = _pages.isEmpty;
    setState(() => _pages.addAll(files));
    // القراءة تبدأ فوراً، واتجاه الصور يُفحص معها: المقلوبة تُعدَّل وتُقرأ من جديد
    _straight = _straight.then((_) => _straighten(files));
    if (first) await _readPage();
  }

  Future<void> _straighten(List<File> files) async {
    for (final f in files) {
      if (!mounted) return;
      if (!_pages.contains(f)) continue;
      final up = await widget.ctx.upright(f);
      // حُذفت أو دوّرها المستخدم بنفسه أثناء الفحص: اختياره هو الباقي
      if (!mounted || up.path == f.path) continue;
      if (_swap(f, up)) _snack('كانت الصورة مقلوبة، فعُدّلت');
    }
  }

  /// الصورة [was] صارت [now] بعد تدويرها. الأصل يُقرأ من جديد.
  bool _swap(File was, File now) {
    final i = _pages.indexOf(was);
    if (i < 0) return false;
    setState(() => _pages[i] = now);
    if (i == 0) {
      _reread?.cancel();
      // ضغطتان متتاليتان (نصف دورة) تُقرآن مرة واحدة
      _reread = Timer(const Duration(milliseconds: 900), () {
        if (mounted && _pages.firstOrNull == now) _readPage();
      });
    }
    return true;
  }

  Future<void> _straight = Future.value();
  Timer? _reread;
  File? _turning;

  Future<void> _turn(int i) async {
    if (_turning != null || i >= _pages.length) return;
    final f = _pages[i];
    setState(() => _turning = f);
    try {
      final now = await turnPage(f, 1);
      if (mounted) _swap(f, now);
    } catch (e) {
      _snack('تعذّر التدوير: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _turning = null);
    }
  }

  /// يقرأ حقول الكتاب من صورته الأولى. ما كتبه المستخدم بنفسه لا يتغير، والمشكوك فيه يُعلَّم.
  Future<void> _readPage() async {
    if (_pages.isEmpty) return;
    final run = ++_readRun, page = _pages.first, kind = _kind;
    setState(() {
      _reading = true;
      _checking = false;
      _okd.clear();
    });
    ReadResult? r;
    var offline = false;
    try {
      r = await widget.ctx.aiRead(page, kind, s.foldersOfYear(_yearId).firstOrNull, picked: false, year: _yearId, force: true, onFirst: (x) {
        if (!mounted || run != _readRun) return;
        // القراءة الأولى تملأ الحقول بثوانٍ، والتدقيق يكمل وأنت تراجع
        setState(() {
          _reading = false;
          _checking = true;
          _read = x;
          _show(x, false);
          for (final f in const ['number', 'date', 'fileRef']) {
            if (_valueOf(f).trim().isNotEmpty && _okd[f] != _valueOf(f)) _doubt.add(f);
          }
        });
      });
      if (r == null) {
        offline = true;
        final engine = await widget.ctx.engine();
        if (engine != null) {
          final o = await readFileOcr(engine, page);
          r = readFromText(s, o.text, o.confidence, kind: kind);
          // رقم الإضبارة في كتاب وارد يخص الجهة المرسلة: لا يُقترح
          if (kind == DocKind.incoming) r.fileRef = '';
        }
      }
    } catch (_) {
      r = null;
    }
    // تبدلت الصورة أو حُفظت أثناء القراءة
    if (!mounted || run != _readRun) return;
    setState(() {
      _reading = _checking = false;
      _offline = offline && r != null;
      // التدقيق حسم الحقول: ما شُكّ به مؤقتاً وثبت صحيحاً يُرفع، وما أكدته بنفسك يبقى
      if (r != null) _doubt.removeAll(const ['number', 'date', 'fileRef']);
      _read = r ?? _read;
      _show(r, offline);
    });
    if (r == null) _snack('لم تُقرأ الصورة: اكتب البيانات');
  }

  void _show(ReadResult? r, bool offline) {
      final before = _fileRef;
      if (r != null) _fill(r, offline);
      _carried = widget.folder == null && before.isNotEmpty && before == _auto['fileRef'] && _fileRef == before && (r == null || r.fileRef.trim().isEmpty);
      if (_carried) _doubt.add('fileRef');
      _guessed = _fromSender = false;
      if (r != null && widget.folder == null && (_fileRef.isEmpty || _carried) && r.senderRef.isNotEmpty) {
        _setNumber(r.senderRef);
        _auto['fileRef'] = _fileRef;
        _carried = false;
        _fromSender = true;
        _doubt.add('fileRef');
      } else if (r != null && widget.folder == null && (_fileRef.isEmpty || _carried)) {
        final near = suggestFolders(s, _yearId, subject: _subject.text, unit: _unit.text, kind: _kind, max: 1).firstOrNull;
        if (near != null) {
          _setNumber(near.number);
          _auto['fileRef'] = _fileRef;
          _carried = false;
          _guessed = true;
          _doubt.add('fileRef');
        }
      }
      for (final e in _okd.entries) {
        if (_valueOf(e.key) == e.value) _doubt.remove(e.key);
      }
  }

  void _fill(ReadResult r, bool offline) {
    void put(String key, TextEditingController c, String v) {
      if (c.text.trim().isNotEmpty && c.text != _auto[key]) return;
      if (v.trim().isEmpty) {
        if (key != 'date') c.text = '';
      } else {
        c.text = v;
        _auto[key] = c.text;
      }
      // القارئ بلا إنترنت أقل دقة: كل ما قرأه يحتاج نظرتك
      if (v.trim().isNotEmpty && (offline || r.doubts.contains(key))) {
        _doubt.add(key);
      } else {
        _doubt.remove(key);
      }
    }

    final okNum = RegExp(r'^\d+$'), okRef = RegExp(r'^\d+(/\d+)*$');
    final number = numberKey(r.number), ref = numberKey(folderNumberOnly(plainNumber(r.fileRef)));
    put('number', _number, okNum.hasMatch(number) ? showNumber(number) : '');
    put('date', _date, screenDigits(normalizeDate(r.date)));
    if (!isRealDate(r.date)) _doubt.add('date');
    if (_kind == DocKind.incoming) {
      put('unit', _unit, r.unit);
      put('inRef', _inRef, okRef.hasMatch(numberKey(r.inRef)) ? showNumber(plainNumber(r.inRef)) : '');
    }
    put('subject', _subject, r.subject);
    final mine = _fileRef;
    if (widget.folder == null && okRef.hasMatch(ref) && (mine.isEmpty || mine == _auto['fileRef'])) {
      _setNumber(ref);
      _auto['fileRef'] = _fileRef;
      if (offline || r.doubts.contains('fileRef')) _doubt.add('fileRef');
    }
  }

  void _changeOriginal(int i) {
    setState(() => _pages.insert(0, _pages.removeAt(i)));
    _readPage();
  }

  void _removePage(int i) {
    setState(() {
      _pages.removeAt(i);
      if (_pages.isEmpty) {
        _readRun++;
        // ما ملأته الصورة المحذوفة يُمسح معها (والإضبارة المقترحة منها أولها)، وما كتبته بيدك يبقى
        for (final (key, c) in [('number', _number), ('subject', _subject), ('unit', _unit), ('inRef', _inRef)]) {
          if (_read != null && _auto[key] != null && c.text == _auto[key]) c.clear();
        }
        if (_read != null && _date.text == _auto['date']) _date.text = screenDigits(_today);
        if (_guessed || _fromSender || (_read != null && _read!.fileRef.isNotEmpty && _fileRef == _auto['fileRef'])) {
          _key.clear();
          _folderNo.clear();
          _spec.clear();
          _numberChanged();
        }
        _auto
          ..clear()
          ..['date'] = _date.text;
        _guessed = _fromSender = _carried = false;
        _reading = _checking = _offline = false;
        _read = null;
        _doubt.clear();
        _okd.clear();
      }
    });
    if (i == 0 && _pages.isNotEmpty) _readPage();
  }

  Future<void> _viewPage(int i) {
    var f = _pages[i];
    return showPageZoom(context, f, i == 0 ? 'الكتاب' : 'مرفق ${screenDigits('$i')}', onTurn: (n) {
      if (mounted) _swap(f, n);
      f = n;
    });
  }

  // ───── الحفظ ─────

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final p = normalizeDate(_date.text).split('/');
    final first = DateTime(1950), last = DateTime(now.year + 2);
    var init = p.length == 3 ? DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2])) : now;
    // سنة قُرئت خطأً (1027، 2207): التقويم يُفتح على اليوم بدل أن يتعطل
    if (init.isBefore(first) || init.isAfter(last)) init = now;
    final d = await showDatePicker(context: context, initialDate: init, firstDate: first, lastDate: last);
    if (d != null && mounted) {
      setState(() {
        _doubt.remove('date');
        _date.text = screenDigits('${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}');
      });
    }
  }

  Future<void> _save() async {
    if (_reading) return _snack('الصورة تُقرأ الآن: انتظر لحظة');
    final fileRef = _fileRef;
    final miss = [
      if (_number.text.trim().isEmpty) 'رقم الوثيقة',
      if (_date.text.trim().isEmpty) 'التاريخ',
      if (_kind == DocKind.incoming && _unit.text.trim().isEmpty) 'الوحدة الوارد منها',
      if (_subject.text.trim().isEmpty) 'الموضوع',
      if (fileRef.isEmpty) 'رقم الإضبارة',
    ];
    if (miss.isNotEmpty) {
      setState(() => _miss
        ..clear()
        ..addAll([
          if (_number.text.trim().isEmpty) 'number',
          if (_date.text.trim().isEmpty) 'date',
          if (_kind == DocKind.incoming && _unit.text.trim().isEmpty) 'unit',
          if (_subject.text.trim().isEmpty) 'subject',
          if (fileRef.isEmpty) 'fileRef',
        ]));
      _toMissing();
      return _snack('اكتب: ${miss.join('، ')}');
    }
    if (normalizeDate(_date.text).isEmpty) return _snack('التاريخ غير مفهوم: اكتبه سنة/شهر/يوم (مثل 2026/12/27) أو اختره من التقويم');
    if (!isRealDate(_date.text)) return _snack('التاريخ ${screenDigits(normalizeDate(_date.text))} غير موجود في التقويم: صحّح اليوم أو الشهر');
    // ما شكّ به القارئ ولم تؤكده: لا يدخل السجل قبل نظرتك
    final open = [for (final e in _fieldNames.entries) if (_doubt.contains(e.key)) e];
    if (open.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تأكد قبل الحفظ'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('تحتاج إلى نظرتك مع الصورة:'),
            const SizedBox(height: 8),
            for (final e in open) Text('• ${e.value}: ${_valueOf(e.key)}', style: const TextStyle(fontWeight: FontWeight.w700, height: 1.8)),
          ]),
          actions: [
            TextButton(key: const Key('doubt_back'), onPressed: () => Navigator.pop(ctx, false), child: const Text('أراجعها')),
            FilledButton(key: const Key('doubt_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('صحيحة، احفظ')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      setState(_doubt.clear);
    }
    final t = _target;
    if (t.folder == null && t.refSection == null && _key.text.trim().isEmpty) return _snack('اكتب مفتاح القسم: أول رقم من يمين رقم الإضبارة');
    if (t.folder == null) {
      _new.suggest(s, _yearId, t, fileRef, withKey: false);
      if (_new.section.text.trim().isEmpty) {
        setState(() {});
        return _snack('الإضبارة ${showNumber(fileRef)} غير موجودة: اكتب اسم القسم لتُنشأ فيه');
      }
    }
    // رقم الإضبارة لازم وياه اسمها (الجديدة، والموجودة بلا اسم)
    if (t.folder == null || isUnnamedFolder(t.folder!.name)) {
      final bad = folderNameProblem(_new.name.text);
      if (bad != null) {
        setState(() => _new.nameError = bad);
        _new.nameFocus.requestFocus();
        final at = _new.nameFocus.context;
        if (at != null) unawaited(Scrollable.ensureVisible(at, alignment: 0.4, duration: const Duration(milliseconds: 200)));
        return _snack('$bad ${showNumber(fileRef)}');
      }
    }
    final year = s.years.firstWhere((y) => y.id == _yearId).year, docYear = int.parse(normalizeDate(_date.text).split('/').first);
    if (docYear > year) {
      final right = s.years.where((y) => y.year == docYear).firstOrNull;
      final a = await askLaterYear(context, docYear: docYear, folderYear: year, moveTo: right == null ? null : 'سنة $docYear، الإضبارة ${showNumber(fileRef)}');
      if (!mounted || a == LaterYear.back) return;
      if (a == LaterYear.move) {
        // السنة الصحيحة تُختار ويُعاد الفحص عليها (الإضبارة قد لا تكون فيها بعد)
        setState(() => _yearId = right!.id);
        return _save();
      }
    }
    setState(() => _busy = true);
    try {
      // فحص اتجاه الصور لم ينتهِ بعد: تُحفظ معدولة
      await _straight;
      _reread?.cancel();
      final created = t.folder == null;
      if (created) _new.keepKey(s, keyIsNumber: true);
      final typedName = _new.name.text.trim();
      final folder = t.folder ?? ensureFolder(s, _yearId, t.refNumber ?? fileRef, section: _new.section.text, name: typedName);
      if (isUnnamedFolder(folder.name) && typedName.isNotEmpty) await s.renameFolder(folder, typedName, folder.number);
      learnFolderRef(s, s.sectionOf(folder).name, folder.name, folder.number);
      final read = _read;
      final r = await widget.ctx.undo.group('إضافة وثيقة ${_kind.label}', detail: '${folder.name} ${showNumber(folder.number)} — ${_number.text}', () async {
      final r = await addManualDoc(s, folder, _kind,
          number: westernDigits(plainNumber(_number.text)),
          date: _date.text,
          subject: _subject.text,
          unit: _unit.text,
          inRef: _kind == DocKind.incoming ? westernDigits(_inRef.text) : '',
          pages: [..._pages],
          withRead: _pages.isEmpty || read == null ? null : (d) => applyRead(s, d, read));
      await s.ensureFolders();
      await widget.ctx.commit(registers: [folder]);
      return r;
      });
      if (!mounted) return;
      final where = '${created ? 'إضبارة جديدة ' : 'إضبارة '}«${folder.name}» ${showNumber(folder.number)} في قسم «${s.sectionOf(folder).name}»';
      final photos = _pages.isEmpty ? '' : ' مع صورتها${_pages.length > 1 ? ' و${counted(_pages.length - 1, 'مرفق')}' : ''}';
      setState(() {
        _last = r.doc;
        _added.insert(0, r.doc);
        _doneOk = r.approved;
        _done = r.approved
            ? '✅ الوثيقة ${showNumber(r.doc.number)} حُفظت$photos في $where ورُحّلت إلى النماذج (التسلسل ${s.seqOf(r.doc)})'
            : '⚠ الوثيقة ${showNumber(r.doc.number)} حُفظت$photos في $where لكنها لم تُرحَّل: ${r.why}';
        // للوثيقة التالية: النوع والتاريخ والوحدة والإضبارة تبقى، والرقم والموضوع والصور تُفرَّغ
        _number.clear();
        _subject.clear();
        _inRef.clear();
        _pages.clear();
        _read = null;
        _readRun++;
        _doubt.clear();
        _carried = _guessed = _fromSender = _checking = _offline = false;
        _okd.clear();
        _auto
          ..clear()
          ..['date'] = _date.text
          ..['unit'] = _unit.text
          ..['fileRef'] = _fileRef;
        _new.name.clear();
        _numberChanged();
      });
      // النتيجة (أين حُفظت) في أعلى الشاشة: تظهر حالاً، ومنها تبدأ الوثيقة التالية
      if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut).ignore();
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _valueOf(String key) => switch (key) {
        'number' => _number.text,
        'date' => _date.text,
        'unit' => _unit.text,
        'subject' => _subject.text,
        'inRef' => _inRef.text,
        _ => '${showNumber(_fileRef)}${_target.folder == null ? '' : ' «${_target.folder!.name}»'}',
      };

  Future<void> _batch({bool folder = false}) async {
    await (folder ? fromFolder(_kind) : addDocs(_kind, batch: true));
    if (mounted) setState(() {});
  }

  Future<void> _numerals(bool indic) async {
    await widget.ctx.setNumerals(indic);
    if (!mounted) return;
    setState(() {
      for (final c in [_number, _date, _inRef, _key, _folderNo, _spec]) {
        c.text = screenDigits(c.text);
      }
      _auto['date'] = screenDigits(_auto['date'] ?? '');
    });
  }

  /// كتاب بدأته ولم يُحفظ: الرجوع بالخطأ لا يضيّعه.
  bool get _unsaved => _pages.isNotEmpty || _number.text.trim().isNotEmpty || _subject.text.trim().isNotEmpty;

  Future<void> _leave() async {
    if (_busy) return _snack('الحفظ جارٍ: انتظر لحظة');
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('هذا الكتاب لم يُحفظ'),
        content: const Text('إذا خرجت الآن يضيع ما كتبته والصورة المضافة هنا. ما حفظته قبله باقٍ.'),
        actions: [
          TextButton(key: const Key('leave_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج بلا حفظ')),
          FilledButton(key: const Key('leave_stay'), onPressed: () => Navigator.pop(ctx, false), child: const Text('أكمل الكتاب')),
        ],
      ),
    );
    if (go == true && mounted) Navigator.of(context).pop();
  }

  // ───── العرض ─────

  static final _digitsOnly = FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9/\u200F]'));

  InputDecoration _deco(String key, String label, IconData icon, {String? hint, String? help, Widget? suffix}) {
    final cs = Theme.of(context).colorScheme, d = _doubt.contains(key);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon),
      errorText: _miss.contains(key) ? 'مطلوب' : null,
      helperText: d ? 'تأكد منه مع الصورة ثم اضغط ✓' : help,
      helperStyle: d ? TextStyle(color: cs.error, fontWeight: FontWeight.w700) : null,
      suffixIcon: d ? IconButton(key: Key('doubt_$key'), tooltip: 'صحيح', icon: Icon(Icons.check_circle_outline_rounded, color: cs.error), onPressed: () => _confirm(key)) : suffix,
    );
  }

  /// خانات ناقصة عند الحفظ: تُؤشَّر بالأحمر حتى تُكتب.
  final _miss = <String>{};

  void _touched(String key) {
    final a = _doubt.remove(key), b = _miss.remove(key);
    if (a || b) setState(() {});
  }

  void _toMissing() {
    final f = _miss.contains('number') ? _numberFocus : _miss.contains('unit') ? _unitFocus : _miss.contains('subject') ? _subjectFocus : null;
    f?.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final list = [for (final d in _added) if (s.docs.contains(d) && !d.isDeleted) d];
    final photos = _photosCard(), fields = _fieldsCard();
    final save = FilledButton.icon(
      key: const Key('manual_save'),
      style: saveFilled(context),
      icon: const Icon(Icons.save_rounded),
      label: const Text('حفظ وترحيل'),
      onPressed: _busy ? null : _save,
    );
    // مع لوحة المفاتيح يصعد الشريط فوقها، ولا يختفي تحتها
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bar = SaveBar(button: save, info: _whereLine(compact: typing), compact: typing, maxWidth: wide ? _wideMax : double.infinity);
    return PopScope(
      canPop: !_unsaved && !_busy,
      onPopInvokedWithResult: (done, _) {
        if (!done) _leave();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(s.years.length > 1 ? 'إضافة وثيقة' : 'إضافة وثيقة ${screenDigits('${s.years.firstWhere((y) => y.id == _yearId).year}')}'),
        actions: [
          TextButton(
            key: const Key('numerals_toggle'),
            onPressed: () => _numerals(!screenIndic),
            child: Text(screenIndic ? '123' : '١٢٣', semanticsLabel: 'شكل الأرقام', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: Theme.of(context).appBarTheme.iconTheme?.color ?? Theme.of(context).appBarTheme.foregroundColor)),
          ),
        ],
      ),
      bottomNavigationBar: typing ? null : bar,
      body: AbsorbPointer(
        absorbing: _busy,
        child: LayoutBuilder(builder: (context, page) => Column(children: [
          Expanded(child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          // الحاسوب: عرض مريح في الوسط، لا خانات ممطوطة بعرض الشاشة كلها
          child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: wide ? _wideMax : double.infinity), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_busy) const Padding(padding: EdgeInsets.only(bottom: 8), child: LinearProgressIndicator()),
            if (_done.isNotEmpty) _resultCard(),
            _topRow(),
            const SizedBox(height: 6),
            // كل بيانات الكتاب ببطاقة واحدة، أولها القسم ثم رقم الإضبارة ثم رقم الوثيقة والبقية (طلب عباس 31 ديسمبر 2026، 19:24)، والصورة قبلها على الهاتف وبجانبها على الحاسوب
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 6, child: fields),
                const SizedBox(width: 12),
                Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [photos, if (list.isNotEmpty) _addedCard(list) else _recentCard()])),
              ])
            else ...[
              photos,
              fields,
              if (list.isNotEmpty) _addedCard(list),
            ],
          ]))),
        )),
          if (!wide) _suggestBar(),
          if (typing && page.maxHeight >= 190) bar,
        ])),
      ),
    ));
  }

  static const _wideMax = 1360.0;

  Widget _topRow() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<DocKind>(
          key: const Key('manual_kind'),
          segments: const [
            ButtonSegment(value: DocKind.incoming, label: Text('واردة'), icon: Icon(Icons.call_received_rounded)),
            ButtonSegment(value: DocKind.outgoing, label: Text('صادرة'), icon: Icon(Icons.call_made_rounded)),
          ],
          selected: {_kind},
          onSelectionChanged: (v) {
            setState(() => _kind = v.first);
            // القراءة تختلف بين الصادر والوارد
            if (_pages.isNotEmpty) _readPage();
          },
        ),
        if (s.years.length > 1) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('السنة:'),
            for (final y in s.years)
              ChoiceChip(
                key: Key('manual_year_${y.year}'),
                label: Text(screenDigits('${y.year}')),
                selected: y.id == _yearId,
                onSelected: (_) => setState(() {
                  _yearId = y.id;
                  _numberChanged();
                }),
              ),
          ]),
        ],
      ]);

  /// آخر ما رُحّل في السنة (الحاسوب): متابعة بلا خروج من الشاشة.
  Widget _recentCard() {
    final ids = {for (final f in s.foldersOfYear(_yearId)) f.id};
    final last = [for (final d in s.docs) if (!d.isDeleted && ids.contains(d.folderId)) d]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (last.isEmpty) return const SizedBox.shrink();
    return FormGroup(title: 'آخر ما أُضيف في هذه السنة', icon: Icons.history_rounded, children: [
      for (final d in last.take(6))
        ListTile(
          key: Key('recent_doc_${d.id}'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(d.kind == DocKind.outgoing ? Icons.call_made_rounded : Icons.call_received_rounded),
          title: Text('${d.number.isEmpty ? 'بلا رقم' : showNumber(d.number)}${d.subject.isEmpty ? '' : ' — ${d.subject}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${s.sectionOf(s.folderOf(d)).name} ← ${s.folderOf(d).name} ${showNumber(s.folderOf(d).number)}', maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
            if (mounted) setState(() {});
          },
        ),
    ]);
  }

  Widget _photosCard() {
    final cs = Theme.of(context).colorScheme, wide = MediaQuery.sizeOf(context).width >= 1000;
    final names = _read?.attachNames, have = _pages.length - 1;
    return FormGroup(
      title: 'صورة الكتاب',
      icon: Icons.add_a_photo_rounded,
      subtitle: _pages.isEmpty ? 'اختيارية: يملأ البرنامج الخانات منها وأنت تدقق. اختر الكتاب الأصل ⭐ أولاً ثم مرفقاته.${Platform.isAndroid ? ' وفي «ملف أو PDF» اضغط مطولاً على أول ملف لاختيار أكثر من واحد.' : ''}' : null,
      children: [
        ActionTiles(children: [
          if (Platform.isAndroid) ActionTile(key: const Key('add_scan'), icon: Icons.photo_camera_rounded, label: 'كاميرا', onPressed: () => _addPages('scan')),
          ActionTile(key: const Key('add_images'), icon: Icons.photo_library_rounded, label: Platform.isAndroid ? 'الاستوديو' : 'صور', onPressed: () => _addPages('images')),
          ActionTile(key: const Key('add_files'), icon: Icons.picture_as_pdf_rounded, label: 'ملف أو PDF', onPressed: () => _addPages('files')),
        ]),
        // كتب كثيرة معاً بجانب إضافة الكتاب الواحد (طلب عباس 1 يناير 2027)؛ ومتى بدأ كتاب لا تزاحمه
        if (_pages.isEmpty) ..._batch0(),
        if (wide && _pages.isEmpty)
          InkWell(
            key: const Key('page_drop'),
            onTap: () => _addPages('images'),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              height: 170,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: cs.surfaceContainerHighest.withValues(alpha: 0.35), border: Border.all(color: cs.outlineVariant)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.image_search_rounded, size: 44, color: cs.primary),
                const SizedBox(height: 8),
                const Text('اضغط هنا لاختيار صورة الكتاب', style: TextStyle(fontWeight: FontWeight.w700)),
                Text('تظهر كبيرة بجانب الخانات لتدقق منها', style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ),
        // الحاسوب: الكتاب كبير بجانب خاناته
        if (wide && _pages.isNotEmpty)
          InkWell(
            key: const Key('page_big'),
            onTap: () => _viewPage(0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                height: math.max(300, MediaQuery.sizeOf(context).height * 0.52),
                child: ColoredBox(
                  color: cs.surfaceContainerHighest,
                  child: Image.file(_pages.first, gaplessPlayback: true, fit: BoxFit.contain, cacheWidth: 1400, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_rounded, size: 48))),
                ),
              ),
            ),
          ),
        if (_pages.isNotEmpty) ...[
          SizedBox(
            height: 196,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _pages.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => SizedBox(
                key: Key('page_$i'),
                width: 128,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: Stack(fit: StackFit.expand, children: [
                      Material(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _viewPage(i),
                          child: Image.file(_pages[i], gaplessPlayback: true, fit: BoxFit.cover, alignment: Alignment.topCenter, cacheWidth: 320, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_rounded)),
                        ),
                      ),
                      // ⭐ الأصل. الضغط على نجمة أي مرفق يجعله الأصل
                      PositionedDirectional(
                        top: 4,
                        start: 4,
                        child: i == 0
                            ? const IgnorePointer(child: PageMark(key: Key('page_star'), index: 0))
                            : Tooltip(
                                message: 'اجعله الأصل',
                                child: InkWell(
                                  key: Key('page_first_$i'),
                                  customBorder: const CircleBorder(),
                                  onTap: () => _changeOriginal(i),
                                  child: Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.55), border: Border.all(color: Colors.white, width: 2)),
                                    child: const Icon(Icons.star_outline_rounded, color: Colors.white, size: 22),
                                  ),
                                ),
                              ),
                      ),
                      PositionedDirectional(
                        top: 2,
                        end: 2,
                        child: IconButton.filled(
                          key: Key('page_remove_$i'),
                          tooltip: 'إزالة',
                          visualDensity: VisualDensity.compact,
                          iconSize: 16,
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => _removePage(i),
                        ),
                      ),
                      PositionedDirectional(
                        bottom: 4,
                        end: 4,
                        child: IconButton.filled(
                          key: Key('page_turn_$i'),
                          tooltip: 'تدوير',
                          iconSize: 22,
                          icon: _turning == _pages[i] ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)) : const Icon(Icons.rotate_right_rounded),
                          onPressed: _turning != null ? null : () => _turn(i),
                        ),
                      ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(i == 0 ? 'الكتاب الأصل' : 'مرفق ${screenDigits('$i')}', textAlign: TextAlign.center, maxLines: 1, style: TextStyle(fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 12.5)),
                  ),
                ]),
              ),
            ),
          ),
          if (_pages.length > 1) const Text('النجمة ⭐ على الكتاب الأصل، والباقي مرفقاته. إذا كان الأصل صورة أخرى فاضغط نجمتها.', key: Key('star_hint'), style: TextStyle(height: 1.5)),
          if (_reading)
            const Row(children: [SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4)), SizedBox(width: 10), Expanded(child: Text('تُقرأ بيانات الكتاب من صورته…'))])
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(key: const Key('read_again'), icon: const Icon(Icons.auto_fix_high_rounded), label: const Text('اقرأ البيانات من جديد'), onPressed: _readPage),
            ),
          if (_checking)
            const Row(key: Key('read_checking'), children: [SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: 10), Expanded(child: Text('مُلئت الحقول، ويُدقَّق الآن: راجعها وأنت تنتظر'))]),
          if (_offline)
            Text('قُرئت بلا إنترنت، وهي أقل دقة: راجع كل الحقول، أو اضغط «اقرأ البيانات من جديد» عند عودة الإنترنت', key: const Key('read_offline'), style: TextStyle(color: cs.error, height: 1.6)),
          if (!_reading && names != null && names.length != have)
            Text('الكتاب يذكر ${names.isEmpty ? 'أنه بلا مرفقات' : counted(names.length, 'مرفق')}، والمضاف ${have == 0 ? 'لا شيء' : counted(have, 'مرفق')}', key: const Key('attach_note'), style: TextStyle(color: cs.error, height: 1.6)),
        ],
      ],
    );
  }

  /// كتب كثيرة معاً: من مجلد أو قرص، أو الماسح، أو صور مختارة.
  List<Widget> _batch0() => [
        Row(children: [
          const Expanded(child: Divider()),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('أو عدة كتب دفعة واحدة', style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          const Expanded(child: Divider()),
        ]),
        ActionTiles(children: [
          ActionTile(quiet: true, key: const Key('add_folder'), icon: Icons.drive_folder_upload_rounded, label: 'من مجلد أو قرص', onPressed: () => _batch(folder: true)),
          ActionTile(quiet: true, key: const Key('add_batch'), icon: Icons.document_scanner_rounded, label: 'ماسح أو عدة صور', onPressed: _batch),
        ]),
        Text('يُقرأ كل كتاب ويذهب إلى إضبارته، وما لم يُقرأ رقمه بوضوح تُسأل عنه.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.5)),
      ];

  Widget _fieldsCard() {
    final cs = Theme.of(context).colorScheme, wide = MediaQuery.sizeOf(context).width >= 1000;
    // النظام يتعلم من كتبك: أين حفظت ما يشبه هذا الموضوع
    final near = _fileRef.isNotEmpty && !_doubt.contains('fileRef') || _subject.text.trim().isEmpty ? const <ArchiveFolder>[] : suggestFolders(s, _yearId, subject: _subject.text, unit: _unit.text, kind: _kind);
    final out = _kind == DocKind.outgoing;
    final number = TextField(
        key: const Key('manual_number'),
        controller: _number,
        focusNode: _numberFocus,
        keyboardType: TextInputType.number,
        inputFormatters: [NumeralsFormatter()],
        onChanged: (_) => setState(() {
          _doubt.remove('number');
          _miss.remove('number');
        }),
        decoration: _deco('number', 'رقم الوثيقة (العدد)', Icons.tag_rounded),
      ),
      date = TextField(
        key: const Key('manual_date'),
        controller: _date,
        inputFormatters: [NumeralsFormatter()],
        onChanged: (_) => _touched('date'),
        decoration: _deco('date', 'التاريخ', Icons.event_rounded,
            hint: 'سنة/شهر/يوم', suffix: IconButton(tooltip: 'اختيار التاريخ من التقويم', key: const Key('manual_pick_date'), icon: const Icon(Icons.calendar_month_rounded), onPressed: _pickDate)),
      );
    return FormGroup(title: 'بيانات الكتاب', icon: Icons.description_rounded, children: [
      _placeFields(), // أول شيء: القسم ورقم الإضبارة (أول رقم = القسم، الثاني = الإضبارة، الثالث = التخصيص)
      if (wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: number), const SizedBox(width: 10), Expanded(child: date)])
      else ...[number, date],
      TextField(
        key: const Key('manual_unit'),
        controller: _unit,
        focusNode: _unitFocus,
        onChanged: (_) => setState(() {
          _doubt.remove('unit');
          _miss.remove('unit');
        }),
        decoration: _deco('unit', out ? 'الوحدة الصادر منها (فارغ = وحدتك)' : 'الوحدة أو الجهة أو الدائرة الوارد منها', Icons.apartment_rounded),
      ),
      // مكانه ثابت: ظهور الكلمات لا يحرّك الخانات
      if (wide) _suggestBar(fixed: true),
      TextField(
        key: const Key('manual_subject'),
        controller: _subject,
        focusNode: _subjectFocus,
        minLines: 1,
        maxLines: 3,
        onChanged: (_) => setState(() {
          _doubt.remove('subject');
          _miss.remove('subject');
        }),
        decoration: _deco('subject', 'الموضوع', Icons.subject_rounded),
      ),
      if (near.isNotEmpty)
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('الإضبارة المقترحة من الموضوع ومما حفظته من قبل:', style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final f in near)
              ActionChip(
                key: Key('manual_near_${f.number}'),
                avatar: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text('${showNumber(f.number)}  ${f.name}'),
                onPressed: () => setState(() {
                  _doubt.remove('fileRef');
                  _setNumber(f.number);
                }),
              ),
          ]),
        ]),
      if (!out)
        TextField(
          key: const Key('manual_inref'),
          controller: _inRef,
          inputFormatters: [NumeralsFormatter()],
          onChanged: (_) => _touched('inRef'),
          decoration: _deco('inRef', 'رقم الوارد (اختياري)', Icons.move_to_inbox_rounded),
        ),
    ]);
  }

  /// كلمات مقترحة للخانة التي تكتب فيها، تتعلم من كتبك المرحّلة: على الهاتف فوق لوحة المفاتيح، وعلى الحاسوب بين الجهة والموضوع بمكان ثابت.
  Widget _suggestBar({bool fixed = false}) {
    final cs = Theme.of(context).colorScheme;
    var c = _subject;
    var list = const <Suggestion>[];
    TextPredict words() => TextPredict.of(s, folderNumber: _fileRef, kind: _kind);
    if (_subjectFocus.hasFocus) {
      list = words().subject(_subject.text);
    } else if (_unitFocus.hasFocus) {
      c = _unit;
      list = words().unit(_unit.text);
    } else if (_numberFocus.hasFocus && _kind == DocKind.outgoing && _number.text.trim().isEmpty) {
      c = _number;
      final n = nextOutgoing(s, _yearId);
      list = [if (n != null) (text: 'التالي ${screenDigits(n)}', full: screenDigits(n))];
    }
    if (list.isEmpty) {
      if (!fixed) return const SizedBox.shrink();
      return SizedBox(height: 46, child: Center(child: Text('هنا تظهر كلمات مقترحة من كتبك أثناء الكتابة', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant))));
    }
    // ضمن منطقة الخانة: الضغط على كلمة لا يغلق لوحة المفاتيح
    return TextFieldTapRegion(
      child: SizedBox(
        key: const Key('suggest_bar'),
        height: 46,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6),
          itemBuilder: (_, i) => Material(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('suggest_$i'),
              canRequestFocus: false,
              onTap: () => setState(() {
                c.value = TextEditingValue(text: list[i].full, selection: TextSelection.collapsed(offset: list[i].full.length));
                _doubt.remove(c == _subject ? 'subject' : (c == _unit ? 'unit' : 'number'));
              }),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300, minWidth: 44),
                child: Center(
                  widthFactor: 1,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(list[i].text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _box(String key, String label, TextEditingController c) => TextField(
        key: Key(key),
        controller: c,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.next,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        inputFormatters: [_digitsOnly, NumeralsFormatter()],
        decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14)),
        onChanged: (_) => _boxChanged(c),
      );

  /// أين سيُحفظ الكتاب، ظاهر دائماً فوق زر الحفظ مهما نزلت الشاشة.
  Widget _whereLine({bool compact = false}) {
    final cs = Theme.of(context).colorScheme, t = _target, f = t.folder, ref = _fileRef;
    final name = _new.section.text.trim(), sec = f != null ? s.sectionOf(f).name : (SectionKeys.of(s).resolve(name) ?? (name.isEmpty ? (t.refSection ?? '') : name));
    final bad = _doubt.contains('fileRef') || ref.isEmpty;
    final text = ref.isEmpty
        ? 'اكتب القسم ورقم الإضبارة ليعرف البرنامج مكان الكتاب'
        : 'المكان: ${sec.isEmpty ? 'اكتب اسم القسم' : sec} ← ${f?.name ?? (_new.name.text.trim().isEmpty ? 'إضبارة جديدة' : '${_new.name.text.trim()} (جديدة)')} ${showNumber(f?.number ?? ref)}${_doubt.contains('fileRef') ? ' (تأكد منه)' : ''}';
    final color = bad ? cs.error : cs.primary;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(ref.isEmpty ? Icons.info_outline_rounded : Icons.folder_rounded, size: 19, color: color),
      const SizedBox(width: 7),
      Flexible(child: Text(text, key: const Key('manual_where'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: FontWeight.w700, height: 1.35, fontSize: compact ? 12 : null))),
    ]);
  }

  Widget _placeFields() {
    final cs = Theme.of(context).colorScheme, keys = SectionKeys.of(s), t = _target, ref = _fileRef;
    final typed = _new.section.text.trim(), section = typed.isEmpty ? null : keys.resolve(typed);
    const slash = Padding(padding: EdgeInsets.only(top: 14), child: Text(' / ', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)));
    // أضابير القسم المختار، للاختيار بضغطة
    final sec = section == null ? null : s.sectionsOf(_yearId).where((x) => sectionNameKey(x.name) == sectionNameKey(section)).firstOrNull;
    final no = westernDigits(_folderNo.text.trim()), spec = westernDigits(_spec.text.trim());
    // تفرعات هذه الإضبارة كما هي في المرجع، لا قائمة ثابتة
    final variants = folderVariants(s, _yearId, westernDigits(_key.text.trim()), no);
    final picks = sec == null || t.folder != null
        ? const <ArchiveFolder>[]
        : ([for (final f in s.foldersOf(sec.id)) if (no.isEmpty || (keys.read(f.number)?.folder ?? numberKey(f.number)).startsWith(no) && (variants.isEmpty || keys.read(f.number)?.folder != no)) f]..sort((a, b) => compareFolderNumbers(a.number, b.number)));
    return NewFolderFields(
          store: s,
          yearId: _yearId,
          input: _new,
          target: t,
          number: ref,
          onChanged: () => setState(() {}),
          onSection: _sectionChanged,
          wide: MediaQuery.sizeOf(context).width >= 1000,
          onBringRefs: () async {
            await bringRefs(context, widget.ctx, yearId: _yearId);
            if (!mounted) return;
            setState(() => _new.suggest(s, _yearId, _target, _fileRef, withKey: false));
          },
          numberRow: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // ثلاث خانات من اليمين مثل الورقة: القسم / الإضبارة / التخصيص (الشكل الذي اختاره عباس)
            Column(key: const Key('manual_ref_field'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('رقم الإضبارة', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: _box('manual_section_key', 'القسم', _key)),
                slash,
                Expanded(child: _box('manual_fileref', 'الإضبارة', _folderNo)),
                slash,
                Expanded(child: _box('manual_spec', 'التخصيص', _spec)),
              ]),
            ]),
            if (variants.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('من المرجع، اختر التخصيص:', key: const Key('manual_variants'), style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final v in variants)
                  ChoiceChip(
                    key: Key('manual_spec_${v.spec.isEmpty ? 'none' : v.spec}'),
                    tooltip: v.name,
                    label: Text(v.spec.isEmpty ? v.label : '${v.label} (${screenDigits(v.spec)})'),
                    selected: spec == v.spec,
                    onSelected: (_) => setState(() {
                      _spec.text = screenDigits(v.spec);
                      _doubt.remove('fileRef');
                      _numberChanged();
                    }),
                  ),
              ]),
            ],
            if (picks.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('أضابير «${sec!.name}»:', style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final f in picks.take(30))
                  ActionChip(
                    key: Key('manual_pick_${f.number}'),
                    label: Text('${showNumber(f.number)}  ${f.name}'),
                    onPressed: () => setState(() {
                      _doubt.remove('fileRef');
                      _setNumber(f.number);
                    }),
                  ),
              ]),
            ],
            if (t.folder != null) ...[
              const SizedBox(height: 10),
              Text('✓ تُحفظ في إضبارة «${t.folder!.name}» ${showNumber(t.folder!.number)} في قسم «${s.sectionOf(t.folder!).name}»',
                  key: const Key('manual_target_found'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700, height: 1.6)),
            ],
            if (_doubt.contains('fileRef')) ...[
              const SizedBox(height: 6),
              Row(children: [
                Expanded(child: Text(_fromSender ? 'كُتبت من عدد الجهة المرسلة لأن الكتاب بلا رقم إضبارة بخط اليد: تأكد منها ثم اضغط ✓' : _guessed ? 'مقترحة من كتبك السابقة لأن رقمها لم يُقرأ من الصورة: تأكد منها ثم اضغط ✓' : _carried ? 'هذه إضبارة الوثيقة السابقة ولم يُقرأ رقم من الصورة: تأكد أنها لهذا الكتاب ثم اضغط ✓' : 'قُرئ الرقم من الصورة بشك: تأكد منه ثم اضغط ✓', style: TextStyle(color: cs.error, fontWeight: FontWeight.w700, height: 1.6))),
                IconButton(key: const Key('doubt_fileRef'), tooltip: 'صحيح', icon: Icon(Icons.check_circle_outline_rounded, color: cs.error), onPressed: () => _confirm('fileRef')),
              ]),
            ],
          ]),
        );
  }

  Widget _resultCard() {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: const Key('manual_result'),
      color: _doneOk ? cs.secondaryContainer : cs.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_done, style: TextStyle(color: _doneOk ? cs.onSecondaryContainer : cs.onErrorContainer, height: 1.6)),
          if (_last != null && !_last!.isDeleted)
            Wrap(spacing: 4, children: [
              TextButton.icon(key: const Key('manual_undo_last'), icon: const Icon(Icons.undo_rounded, size: 20), label: const Text('تراجع'), onPressed: _busy ? null : _undoLast),
              TextButton.icon(key: const Key('manual_edit_last'), icon: const Icon(Icons.edit_rounded, size: 20), label: const Text('تعديل'), onPressed: _busy ? null : _editLast),
              TextButton.icon(
                key: const Key('manual_delete_last'),
                icon: DangerIcon(Icons.delete_outline_rounded, size: 20),
                label: Text('حذف', style: TextStyle(color: cs.error)),
                onPressed: _busy ? null : _deleteLast,
              ),
            ]),
        ]),
      ),
    );
  }

  /// التراجع عن آخر كتاب: يُزال من النماذج مع ما أُنشئ له (إضبارته إن كانت جديدة)، وتعود بياناته إلى الخانات لتصححها.
  Future<void> _undoLast() async {
    final d = _last!, c = widget.ctx, step = c.undo.steps.reversed.where((x) => !x.redo && x.before.containsKey('doc:${d.id}') && x.before['doc:${d.id}'] == null).firstOrNull;
    if (step == null) return _deleteLast();
    if (_unsaved) {
      // بدأت كتاباً بعده: التراجع لا يمسح ما كتبته
      if (await runUndo(context, c, step) && mounted) setState(() => _done = 'تم التراجع عن إضافة الوثيقة ${showNumber(d.number)}.');
      return;
    }
    final f = s.folderOf(d), sec = s.sectionOf(f).name, back = (kind: d.kind, number: d.number, date: d.date, unit: d.unit, subject: d.subject, inRef: d.inRef, ref: f.number, name: f.name);
    if (!await runUndo(context, c, step) || !mounted) return;
    setState(() {
      _kind = back.kind;
      _setNumber(back.ref);
      _number.text = showNumber(back.number);
      _date.text = screenDigits(back.date);
      _unit.text = back.unit;
      _subject.text = back.subject;
      _inRef.text = showNumber(back.inRef);
      if (_target.folder == null) {
        _new.section.text = sec;
        _new.name.text = isUnnamedFolder(back.name) ? '' : back.name;
      }
      _doneOk = true;
      _done = 'تم التراجع عن الوثيقة ${showNumber(back.number)}: بياناتها في الخانات، صحّحها واحفظ من جديد.${d.pages.isEmpty ? '' : ' صورتها في السلة: أعد إضافتها إن أردت.'}';
      _last = null;
    });
  }

  Future<void> _editLast() async {
    final d = _last!;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
    if (!mounted) return;
    setState(() {
      if (!s.docs.contains(d)) _last = null;
    });
  }

  Future<void> _deleteLast() async {
    final d = _last!;
    final gone = await deleteDocsFromForms(context, widget.ctx, [d], onUndo: () {
      if (mounted) {
        setState(() {
          _doneOk = true;
          _done = 'أُعيدت الوثيقة ${showNumber(d.number)} إلى النماذج (تراجع).';
        });
      }
    });
    if (!gone || !mounted) return;
    setState(() {
      _doneOk = false;
      _done = 'حُذفت الوثيقة ${showNumber(d.number)} وأُزيلت من النماذج (في السلة).';
    });
  }

  /// ما أُضيف في هذه الجلسة ومكانه: الضغط يفتح الوثيقة للتعديل أو الحذف.
  Widget _addedCard(List<ArchiveDoc> list) {
    final cs = Theme.of(context).colorScheme;
    return FormGroup(title: 'أُضيفت الآن (${counted(list.length, 'وثيقة', gen: true)})', icon: Icons.playlist_add_check_rounded, children: [
      for (final d in list.take(50))
        ListTile(
          key: Key('quick_doc_${d.id}'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(d.status == DocStatus.approved ? Icons.check_circle_rounded : Icons.rate_review_rounded, color: d.status == DocStatus.approved ? cs.primary : cs.error),
          title: Text('${d.kind.label} ${d.number.isEmpty ? 'بلا رقم' : showNumber(d.number)}${d.subject.isEmpty ? '' : ' — ${d.subject}'}', maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${s.sectionOf(s.folderOf(d)).name} ← ${s.folderOf(d).name} ${showNumber(s.folderOf(d).number)}\n${d.status == DocStatus.approved ? 'رُحّلت إلى النموذج (التسلسل ${s.seqOf(d)})' : 'تحتاج إلى مراجعتك: اضغط لتكملها وتعتمدها'}',
            style: const TextStyle(height: 1.6),
          ),
          isThreeLine: true,
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
            if (mounted) setState(() {});
          },
        ),
    ]);
  }
}
