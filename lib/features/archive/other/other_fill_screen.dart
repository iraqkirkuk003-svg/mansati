import 'package:flutter/material.dart';

import '../../../core/archive/archive_text.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../common/actions_ui.dart';
import '../archive_ctx.dart';
import '../new_folder_fields.dart' show NumeralsFormatter;
import 'other_ui.dart';

/// إملاء إدخال واحد: خانة لكل عمود أو فراغ، بنوعها، مع اقتراحات مما كُتب قبله. [heads]: خانات أعلى الورقة.
class OtherFillScreen extends StatefulWidget {
  const OtherFillScreen({super.key, required this.ctx, required this.store, required this.form, this.entry, this.heads = false});
  final ArchiveCtx ctx;
  final OtherStore store;
  final OtherForm form;
  final OtherEntry? entry;
  final bool heads;
  @override
  State<OtherFillScreen> createState() => _OtherFillScreenState();
}

class _OtherFillScreenState extends State<OtherFillScreen> {
  OtherForm get f => widget.form;
  late final _fields = widget.heads ? f.heads : f.inputs;
  late final _c = {for (final x in _fields) x.id: TextEditingController()};
  late final _n = {for (final x in _fields) x.id: FocusNode()};
  late OtherEntry? _e = widget.entry;
  final _miss = <String>{};
  final _scroll = ScrollController();
  bool _busy = false;
  int _added = 0;
  late Map<String, String> _was;

  @override
  void initState() {
    super.initState();
    _load();
    for (final n in _n.values) {
      n.addListener(() => mounted ? setState(() {}) : null);
    }
  }

  void _load() {
    final v = widget.heads ? f.head : (_e?.values ?? const <String, String>{});
    for (final x in _fields) {
      _c[x.id]!.text = v[x.id] ?? '';
    }
    _was = _now;
    _miss.clear();
  }

  Map<String, String> get _now => {for (final x in _fields) if (_c[x.id]!.text.trim().isNotEmpty) x.id: _c[x.id]!.text.trim()};
  bool get _dirty {
    final n = _now;
    return n.length != _was.length || n.entries.any((e) => _was[e.key] != e.value);
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final n in _n.values) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _save({bool more = false}) async {
    if (_busy) return;
    final v = _now;
    setState(() => _miss
      ..clear()
      ..addAll([for (final x in _fields) if (x.required && x.preset.isEmpty && !v.containsKey(x.id)) x.id]));
    if (_miss.isNotEmpty) {
      _n[_miss.first]!.requestFocus();
      return;
    }
    if (v.isEmpty && !widget.heads) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('اكتب خانة واحدة على الأقل')));
      return;
    }
    setState(() => _busy = true);
    final ok = await otherDo(
      context,
      widget.ctx,
      () => widget.heads
          ? widget.store.change('أعلى ورقة ${f.name}', () {
              f.head
                ..removeWhere((k, _) => _c.containsKey(k))
                ..addAll(v);
            })
          : widget.store.putEntry(f, v, edit: _e),
      said: widget.heads ? 'حُفظ أعلى الورقة' : (_e == null ? 'أُضيف إلى «${f.name}»' : 'حُفظ التعديل'),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    _was = _now;
    if (!more) return Navigator.pop(context, true);
    setState(() {
      _added++;
      _e = null;
      _load();
    });
    _scroll.jumpTo(0);
    if (_fields.isNotEmpty) _n[_fields.first.id]!.requestFocus();
  }

  Future<void> _leave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('خروج بلا حفظ؟'),
        content: const Text('ما كتبته هنا لم يُحفظ.'),
        actions: [
          TextButton(key: const Key('other_leave'), onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج')),
          FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('أكمل')),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.pop(context, _added > 0);
  }

  Future<void> _pick(OtherField x) async {
    final now = DateTime.now(), p = normalizeDate(westernDigits(_c[x.id]!.text)).split('/');
    final first = DateTime(1900), last = DateTime(now.year + 30);
    var init = p.length == 3 && p.every((y) => int.tryParse(y) != null) ? DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2])) : now;
    if (init.isBefore(first) || init.isAfter(last)) init = now;
    final d = await showDatePicker(context: context, initialDate: init, firstDate: first, lastDate: last);
    if (d != null && mounted) setState(() => _c[x.id]!.text = screenDigits('${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}'));
  }

  /// ما كُتب من قبل في هذه الخانة: الأكثر ثم الأحدث، ويضيق مع الكتابة.
  List<String> _suggest(OtherField x) {
    if (x.type == OtherType.date || x.type == OtherType.choice || x.type == OtherType.number) return const [];
    final q = arabicKey(_c[x.id]!.text), n = <String, int>{};
    for (final e in f.entries.reversed) {
      final v = e.deleted ? '' : (e.values[x.id] ?? '').trim();
      if (v.isNotEmpty && v.length <= 60) n[v] = (n[v] ?? 0) + 1;
    }
    final l = [for (final e in n.entries) if (arabicKey(e.key) != q && (q.isEmpty ? e.value > 1 : arabicKey(e.key).contains(q))) e]..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in l.take(8)) e.key];
  }

  Widget _field(OtherField x) {
    final c = _c[x.id]!, err = _miss.contains(x.id) ? 'مطلوبة' : null;
    void touched() => setState(() => _miss.remove(x.id));
    if (x.type == OtherType.choice) {
      final now = c.text.trim(), all = [...x.options, if (now.isNotEmpty && !x.options.contains(now)) now];
      if (all.length <= 5 && all.every((o) => o.length <= 18)) {
        return InputDecorator(
          decoration: InputDecoration(labelText: x.title, errorText: err, prefixIcon: Icon(otherIcon(x.type))),
          child: Wrap(spacing: 7, runSpacing: 4, children: [
            for (final o in all)
              ChoiceChip(
                key: Key('other_in_${x.id}_$o'),
                label: Text(o),
                selected: now == o,
                onSelected: (v) {
                  c.text = v ? o : '';
                  touched();
                },
              ),
          ]),
        );
      }
      return DropdownButtonFormField<String>(
        key: Key('other_in_${x.id}'),
        isExpanded: true,
        initialValue: now.isEmpty ? null : now,
        decoration: InputDecoration(labelText: x.title, errorText: err, prefixIcon: Icon(otherIcon(x.type))),
        items: [const DropdownMenuItem(value: '', child: Text('—')), for (final o in all) DropdownMenuItem(value: o, child: Text(o, overflow: TextOverflow.ellipsis))],
        onChanged: (v) {
          c.text = v ?? '';
          touched();
        },
      );
    }
    final s = _n[x.id]!.hasFocus ? _suggest(x) : const <String>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: Key('other_in_${x.id}'),
        controller: c,
        focusNode: _n[x.id],
        minLines: x.type == OtherType.long ? 2 : 1,
        maxLines: x.type == OtherType.long ? 6 : 1,
        keyboardType: switch (x.type) { OtherType.number => const TextInputType.numberWithOptions(decimal: true), OtherType.date => TextInputType.datetime, OtherType.long => TextInputType.multiline, _ => TextInputType.text },
        textInputAction: x.type == OtherType.long ? TextInputAction.newline : TextInputAction.next,
        inputFormatters: [NumeralsFormatter()],
        onChanged: (_) => touched(),
        decoration: InputDecoration(
          labelText: x.required ? '${x.title} *' : x.title,
          hintText: x.preset.isEmpty ? null : 'وحدها: ${x.preset}',
          errorText: err,
          prefixIcon: Icon(otherIcon(x.type)),
          suffixIcon: x.type == OtherType.date ? IconButton(key: Key('other_cal_${x.id}'), tooltip: 'التقويم', icon: const Icon(Icons.calendar_month_rounded), onPressed: () => _pick(x)) : null,
        ),
      ),
      if (s.isNotEmpty)
        TextFieldTapRegion(
          child: SizedBox(
            height: 42,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(top: 6), children: [
              for (final v in s)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: ActionChip(
                    label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: Text(v, overflow: TextOverflow.ellipsis)),
                    onPressed: () {
                      c.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
                      touched();
                    },
                  ),
                ),
            ]),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0, wide = MediaQuery.sizeOf(context).width >= 900;
    final fresh = _e == null && !widget.heads;
    final bar = SaveBar(
      compact: typing,
      maxWidth: wide ? 900 : double.infinity,
      button: fresh
          ? Row(children: [
              Expanded(child: FilledButton.icon(key: const Key('other_save'), style: saveFilled(context), icon: const Icon(Icons.save_rounded), label: const Text('حفظ'), onPressed: _busy ? null : _save)),
              const SizedBox(width: 8),
              Expanded(child: FilledButton.icon(key: const Key('other_save_more'), style: FilledButton.styleFrom(minimumSize: const Size(64, 54)), icon: const Icon(Icons.add_rounded), label: const FittedBox(fit: BoxFit.scaleDown, child: Text('حفظ وغيره')), onPressed: _busy ? null : () => _save(more: true))),
            ])
          : FilledButton.icon(key: const Key('other_save'), style: saveFilled(context), icon: const Icon(Icons.save_rounded), label: const Text('حفظ'), onPressed: _busy ? null : _save),
    );
    return PopScope(
      canPop: !_dirty && !_busy && _added == 0,
      onPopInvokedWithResult: (done, _) {
        if (done || _busy) return;
        _dirty ? _leave() : Navigator.pop(context, _added > 0);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.heads ? 'أعلى الورقة' : (_e == null ? 'إملاء جديد' : 'تعديل'))),
        bottomNavigationBar: typing ? null : bar,
        body: BarredPane(
          bar: typing ? bar : null,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_busy) const LinearProgressIndicator(),
                  Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_added == 0 ? f.name : '${f.name} • أُضيف ${showNumber('$_added')}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                  // الحاسوب: خانتان في السطر
                  LayoutBuilder(builder: (_, box) {
                    final two = box.maxWidth >= 680, w = two ? (box.maxWidth - 14) / 2 : box.maxWidth;
                    return Wrap(spacing: 14, runSpacing: 14, children: [for (final x in _fields) SizedBox(width: x.type == OtherType.long ? box.maxWidth : w, child: _field(x))]);
                  }),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
