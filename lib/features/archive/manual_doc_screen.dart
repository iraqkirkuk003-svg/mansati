import 'package:flutter/material.dart';

import '../common/pick.dart' show messengerOf;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart';
import '../../core/errors.dart';
import 'archive_ctx.dart';
import 'forms_delete_screen.dart';
import 'new_year.dart';

/// وثيقة مكتوبة (بدون صورة): الرقم والتاريخ والوحدة والموضوع ورقم الاضبارة.
/// الاضبارة تنلگه برقمها بالسنة؛ إذا ما موجودة تنعمل من مرجع قسمها، وإذا ما بالمرجع تسأل اسمها وقسمها.
/// بعد الحفظ تترحّل للنماذج فوراً (إذا كاملة وما مكررة)، والشاشة تبقى للوثيقة الجاية.
class ManualDocScreen extends StatefulWidget {
  const ManualDocScreen({super.key, required this.ctx, required this.yearId, this.folder, this.kind = DocKind.incoming});
  final ArchiveCtx ctx;
  final String yearId;
  final DocKind kind;

  /// إذا فتحتها من اضبارة: رقمها جاهز.
  final ArchiveFolder? folder;
  @override
  State<ManualDocScreen> createState() => _ManualDocScreenState();
}

String _today() {
  final n = DateTime.now();
  return '${n.year}/${n.month.toString().padLeft(2, '0')}/${n.day.toString().padLeft(2, '0')}';
}

class _ManualDocScreenState extends State<ManualDocScreen> {
  ArchiveStore get s => widget.ctx.store;
  late String _yearId = widget.yearId;
  late DocKind _kind = widget.kind;
  final _number = TextEditingController();
  late final _date = TextEditingController(text: _today());
  final _unit = TextEditingController();
  final _subject = TextEditingController();
  final _inRef = TextEditingController();
  late final _fileRef = TextEditingController(text: widget.folder == null ? '' : showNumber(widget.folder!.number));
  final _folderName = TextEditingController();
  final _newSection = TextEditingController();
  String? _section; // القسم المختار للاضبارة الجديدة
  bool _busy = false;
  String _done = '';
  bool _doneOk = true;
  ArchiveDoc? _last; // آخر وثيقة انحفظت: «حذفها» إذا غلط

  @override
  void dispose() {
    for (final c in [_number, _date, _unit, _subject, _inRef, _fileRef, _folderName, _newSection]) {
      c.dispose();
    }
    super.dispose();
  }

  FolderTarget get _target => folderTargetFor(s, _yearId, westernDigits(_fileRef.text.trim()));

  Future<void> _pickDate() async {
    final cur = normalizeDate(_date.text);
    final parts = cur.split('/');
    final init = parts.length == 3 ? DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2])) : DateTime.now();
    final d = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(1990), lastDate: DateTime(2100));
    if (d == null) return;
    if (mounted) setState(() => _date.text = '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}');
  }

  void _snack(String m) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    final fileRef = folderNumberOnly(plainNumber(westernDigits(_fileRef.text.trim())));
    final miss = [
      if (_number.text.trim().isEmpty) 'رقم الوثيقة',
      if (_date.text.trim().isEmpty) 'التاريخ',
      if (_kind == DocKind.incoming && _unit.text.trim().isEmpty) 'الوحدة الوارد منها',
      if (_subject.text.trim().isEmpty) 'الموضوع',
      if (numberKey(fileRef).isEmpty) 'رقم الإضبارة',
    ];
    if (miss.isNotEmpty) {
      _snack('اكتب: ${miss.join('، ')}');
      return;
    }
    if (normalizeDate(_date.text).isEmpty) {
      _snack('التاريخ غير مفهوم: اكتبه سنة/شهر/يوم (مثل 2026/12/27) أو اختره من التقويم');
      return;
    }
    final t = _target;
    String section = '', name = '';
    if (t.folder == null) {
      if (t.refSection != null) {
        section = t.refSection!;
        name = t.refName!;
      } else {
        section = (_section == _newKey ? _newSection.text : _section ?? '').trim();
        name = _folderName.text.trim();
        if (name.isEmpty || section.isEmpty) {
          _snack(name.isEmpty ? 'الإضبارة ${showNumber(fileRef)} غير موجودة: اكتب اسمها' : 'اختر قسم الإضبارة أو اكتب قسماً جديداً');
          return;
        }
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
      final created = t.folder == null;
      final folder = t.folder ?? ensureFolder(s, _yearId, fileRef, section: section, name: name);
      final r = await addManualDoc(s, folder, _kind,
          number: westernDigits(_number.text), date: _date.text, subject: _subject.text, unit: _unit.text, inRef: westernDigits(_inRef.text));
      await s.ensureFolders();
      await widget.ctx.commit(registers: [folder]);
      if (!mounted) return;
      final where = '${created ? 'إضبارة جديدة ' : 'إضبارة '}«${folder.name}» ${showNumber(folder.number)} في قسم «${s.sectionOf(folder).name}»';
      setState(() {
        _last = r.doc;
        _doneOk = r.approved;
        _done = r.approved
            ? '✅ الوثيقة ${showNumber(r.doc.number)} حُفظت في $where ورُحّلت إلى النماذج (التسلسل ${s.seqOf(r.doc)})'
            : '⚠ الوثيقة ${showNumber(r.doc.number)} حُفظت في $where لكنها لم تُرحَّل: ${r.why}';
        // للوثيقة الجاية: النوع والتاريخ والوحدة والاضبارة يبقون، والرقم والموضوع يتصفّرون
        _number.clear();
        _subject.clear();
        _inRef.clear();
        _folderName.clear();
        _newSection.clear();
        _section = null;
      });
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _newKey = '\u0000new';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final out = _kind == DocKind.outgoing;
    final t = _target;
    final fk = numberKey(westernDigits(_fileRef.text));
    final unitNames = [for (final u in s.units) u.name];
    return Scaffold(
      appBar: AppBar(title: const Text('وثيقة مكتوبة')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: FilledButton.icon(
            key: const Key('manual_save'),
            icon: const Icon(Icons.save_rounded),
            label: const Text('حفظ وترحيل'),
            onPressed: _busy ? null : _save,
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
        Text('بدون صورة: تُحفظ الوثيقة بحقولها وتُرحَّل إلى النماذج. ويمكنك إضافة صورتها لاحقاً من الوثيقة نفسها.',
            style: Theme.of(context).textTheme.bodySmall),
        if (_done.isNotEmpty)
          Card(
            key: const Key('manual_result'),
            color: _doneOk ? cs.secondaryContainer : cs.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(_done),
                if (_last != null && !_last!.isDeleted)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      key: const Key('manual_delete_last'),
                      icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                      label: Text('خطأ؟ احذفها من النماذج', style: TextStyle(color: cs.error)),
                      onPressed: _busy
                          ? null
                          : () async {
                              final d = _last!;
                              if (await deleteDocsFromForms(context, widget.ctx, [d], onUndo: () {
                                    if (mounted) {
                                      setState(() {
                                        _doneOk = true;
                                        _done = 'أُعيدت الوثيقة ${showNumber(d.number)} إلى النماذج (تراجع).';
                                      });
                                    }
                                  }) &&
                                  mounted) {
                                if (mounted) setState(() {
                                  _doneOk = false;
                                  _done = 'حُذفت الوثيقة ${showNumber(d.number)} وأُزيلت من النماذج (في السلة).';
                                });
                              }
                            },
                    ),
                  ),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('السنة:'),
          for (final y in s.years)
            ChoiceChip(label: Text('${y.year}'), selected: y.id == _yearId, onSelected: (_) => setState(() => _yearId = y.id)),
        ]),
        const SizedBox(height: 8),
        SegmentedButton<DocKind>(
          key: const Key('manual_kind'),
          segments: const [
            ButtonSegment(value: DocKind.incoming, label: Text('واردة'), icon: Icon(Icons.call_received_rounded)),
            ButtonSegment(value: DocKind.outgoing, label: Text('صادرة'), icon: Icon(Icons.call_made_rounded)),
          ],
          selected: {_kind},
          onSelectionChanged: (v) => setState(() => _kind = v.first),
        ),
        const SizedBox(height: 12),
        // بالحاسبة: الرقم والتاريخ بنفس السطر
        _pair(context,
        TextField(
          key: const Key('manual_number'),
          controller: _number,
          keyboardType: TextInputType.text,
          decoration: const InputDecoration(labelText: 'رقم الوثيقة (العدد)', prefixIcon: Icon(Icons.tag_rounded)),
        ),
        TextField(
          key: const Key('manual_date'),
          controller: _date,
          decoration: InputDecoration(
            labelText: 'التاريخ',
            hintText: 'سنة/شهر/يوم',
            prefixIcon: const Icon(Icons.event_rounded),
            suffixIcon: IconButton(tooltip: 'اختيار التاريخ من التقويم', key: const Key('manual_pick_date'), icon: const Icon(Icons.calendar_month_rounded), onPressed: _pickDate),
          ),
        )),
        const SizedBox(height: 10),
        Autocomplete<String>(
          key: const Key('manual_unit_auto'),
          optionsBuilder: (v) {
            final k = arabicKey(v.text);
            if (k.isEmpty) return const Iterable<String>.empty();
            return unitNames.where((n) => arabicKey(n).contains(k)).take(8);
          },
          onSelected: (v) => _unit.text = v,
          fieldViewBuilder: (context, ctl, focus, onSubmit) {
            return TextField(
              key: const Key('manual_unit'),
              controller: ctl,
              focusNode: focus,
              onChanged: (v) => _unit.text = v,
              decoration: InputDecoration(
                labelText: out ? 'الوحدة الصادر منها الكتاب (فارغ = وحدتك)' : 'الوحدة الوارد منها الكتاب',
                prefixIcon: const Icon(Icons.apartment_rounded),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('manual_subject'),
          controller: _subject,
          minLines: 1,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'الموضوع', prefixIcon: Icon(Icons.subject_rounded)),
        ),
        if (!out) ...[
          const SizedBox(height: 10),
          TextField(
            key: const Key('manual_inref'),
            controller: _inRef,
            decoration: const InputDecoration(labelText: 'رقم الوارد (اختياري)', prefixIcon: Icon(Icons.move_to_inbox_rounded)),
          ),
        ],
        const SizedBox(height: 10),
        TextField(
          key: const Key('manual_fileref'),
          controller: _fileRef,
          textAlign: TextAlign.center,
          decoration: const InputDecoration(labelText: 'رقم الإضبارة', prefixIcon: Icon(Icons.folder_copy_rounded)),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 6),
        if (fk.isNotEmpty) _targetInfo(t, cs),
      ]),
    );
  }

  Widget _targetInfo(FolderTarget t, ColorScheme cs) {
    if (t.folder != null) {
      return Text('✓ إضبارة «${t.folder!.name}» في قسم «${s.sectionOf(t.folder!).name}»',
          key: const Key('manual_target_found'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600));
    }
    if (t.refSection != null) {
      return Text('غير موجودة في هذه السنة: ستُنشأ من المرجع «${t.refName}» في قسم «${t.refSection}»',
          key: const Key('manual_target_ref'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600));
    }
    final secs = s.sectionsOf(_yearId).toList();
    return Column(key: const Key('manual_target_new'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('⚠ لا توجد إضبارة بهذا الرقم في الأرشيف ولا في المرجع: اكتب اسمها واختر قسمها', style: TextStyle(color: cs.error)),
      const SizedBox(height: 8),
      TextField(
        key: const Key('manual_folder_name'),
        controller: _folderName,
        decoration: const InputDecoration(labelText: 'اسم الإضبارة الجديدة'),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final x in secs)
          ChoiceChip(key: Key('manual_sec_${x.name}'), label: Text(x.name), selected: _section == x.name, onSelected: (_) => setState(() => _section = x.name)),
        ChoiceChip(
          key: const Key('manual_sec_new'),
          avatar: const Icon(Icons.add_rounded, size: 18),
          label: const Text('قسم جديد'),
          selected: _section == _newKey,
          onSelected: (_) => setState(() => _section = _newKey),
        ),
      ]),
      if (_section == _newKey)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextField(
            key: const Key('manual_new_section'),
            controller: _newSection,
            decoration: const InputDecoration(labelText: 'اسم القسم الجديد'),
          ),
        ),
    ]);
  }
}

/// حقلين: بالحاسبة جنب بعض، وبالهاتف واحد تحت الثاني.
Widget _pair(BuildContext context, Widget a, Widget b) => MediaQuery.sizeOf(context).width >= 1000
    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)])
    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 10), b]);
