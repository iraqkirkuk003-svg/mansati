// ignore_for_file: invalid_use_of_protected_member
part of 'word_editor_screen.dart';

/// أوامر محرر وورد ونوافذها.
extension _Commands on WordEditorScreenState {
  // ───────── أدوات النوافذ ─────────

  /// نافذة بأزرار «إلغاء» و«موافق». [ok] ترجع نص خطأ يظهر في النافذة، أو null فتُغلق.
  Future<bool> _form(String title, {required List<Widget> Function(StateSetter set) body, required String? Function() ok, String okText = 'موافق', double width = 420, List<Widget> Function(BuildContext ctx)? extra}) async {
    String? err;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: width,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ...body(set),
                if (err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err!, key: const Key('wdlg_err'), style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
              ]),
            ),
          ),
          actions: [
            ...?extra?.call(ctx),
            TextButton(key: const Key('wdlg_cancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('wdlg_ok'),
              onPressed: () {
                final e = ok();
                e == null ? Navigator.pop(ctx, true) : set(() => err = e);
              },
              child: Text(okText),
            ),
          ],
        ),
      ),
    );
    return r == true;
  }

  Widget _field(TextEditingController c, String label, {String? key, String? hint, bool number = false, bool ltr = false, int lines = 1, bool autofocus = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          key: key == null ? null : Key(key),
          controller: c,
          autofocus: autofocus,
          maxLines: lines,
          textDirection: ltr ? TextDirection.ltr : null,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
          decoration: InputDecoration(isDense: true, labelText: label, hintText: hint),
        ),
      );

  Widget _pick<T>(String label, T value, List<(T, String)> items, ValueChanged<T> on, {String? key}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: DropdownButtonFormField<T>(
          key: key == null ? null : Key(key),
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(isDense: true, labelText: label),
          items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => v == null && null is! T ? null : on(v as T),
        ),
      );

  Widget _pair(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]);
  Widget _switch(String key, String label, bool v, ValueChanged<bool> on) => SwitchListTile(key: Key(key), dense: true, contentPadding: EdgeInsets.zero, value: v, title: Text(label), onChanged: on);

  Widget _colorRow(String label, String? now, ValueChanged<String?> on, {String key = 'wdlg_color', bool allowNone = true}) => ListTile(
        key: Key(key),
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        trailing: Container(width: 34, height: 26, decoration: BoxDecoration(color: now == null ? null : hexColor(now), border: Border.all(color: Colors.black38), borderRadius: BorderRadius.circular(6)), child: now == null ? const Icon(Icons.block_rounded, size: 16) : null),
        onTap: () async {
          final h = await pickColor(label, allowNone: allowNone, now: now);
          if (h != null) on(h.isEmpty ? null : h);
        },
      );

  double? _num(TextEditingController c) => double.tryParse(westernDigits(c.text.trim()).replaceAll('٫', '.').replaceAll('،', '.').replaceAll(',', '.'));
  TextEditingController _nc(double v) => TextEditingController(text: _short(v));
  static String _short(double v) {
    final t = v.toStringAsFixed(2);
    return t.contains('.') ? t.replaceFirst(RegExp(r'\.?0+$'), '') : t;
  }

  void _drop(List<TextEditingController> l) => l.forEach(disposeSoon);

  Future<void> _table(String title, List<(String, String)> rows) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (k, v) in rows)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 4, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700))), Expanded(flex: 5, child: SelectableText(showNumber(v), key: Key('winfo_$k')))])),
              ]),
            ),
          ),
          actions: [FilledButton(key: const Key('winfo_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );

  /// قائمة عناصر مع أوامر لكل عنصر (حواشٍ، تعليقات، إشارات).
  Future<void> _listDialog(String title, List<(String, String, VoidCallback?, VoidCallback?, VoidCallback?)> Function() rows, String empty, {List<Widget> Function(BuildContext ctx)? actions}) => showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          final l = rows();
          return AlertDialog(
            title: Text(title),
            content: SizedBox(
              width: 460,
              child: l.isEmpty
                  ? Text(empty)
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: l.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final (t, sub, go, edit, del) = l[i];
                        return ListTile(
                          key: Key('witem_$i'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(t),
                          subtitle: sub.isEmpty ? null : Text(sub, maxLines: 3, overflow: TextOverflow.ellipsis),
                          onTap: go == null
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  go();
                                },
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (edit != null)
                              IconButton(
                                  key: Key('witem_edit_$i'),
                                  tooltip: 'تعديل',
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    edit();
                                  },
                                  icon: const Icon(Icons.edit_outlined)),
                            if (del != null)
                              IconButton(
                                  key: Key('witem_del_$i'),
                                  tooltip: 'حذف',
                                  onPressed: () {
                                    del();
                                    set(() {});
                                  },
                                  icon: const Icon(Icons.delete_outline_rounded)),
                          ]),
                        );
                      },
                    ),
            ),
            actions: [...?actions?.call(ctx), TextButton(key: const Key('wlist_close'), onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
          );
        }),
      );

  // ───────── التحديد والحافظة ─────────

  void selectAll() {
    _want = null;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _multi = (0, blocks.length - 1));
  }

  void _selectPara() {
    final p = current;
    if (p != null) _focusPara(p, 0, end: p.text.length);
  }

  void _startExtend() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _extend = true;
      _multi = null;
    });
  }

  /// يمدّ التحديد من الفقرة الحالية إلى الكتلة [i].
  void extendTo(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      if (_extend && _multi == null) {
        _pos = EdPos(i);
        _multi = (i, i);
      } else {
        _multi = (math.min(_pos.block, i), math.max(_pos.block, i));
      }
    });
  }

  void deleteMulti() {
    final m = _multi;
    if (m == null) return;
    snapshot();
    setState(() {
      blocks.removeRange(m.$1, math.min(m.$2 + 1, blocks.length));
      if (blocks.isEmpty) blocks.add(EPara.empty(p: PStyle(rtl: doc!.rtlDefault)));
      _multi = null;
      _extend = false;
      _pos = EdPos(math.min(m.$1, blocks.length - 1));
    });
    if (current case final p?) _focusPara(p, 0);
  }

  Future<void> copySel({bool cut = false}) async {
    if (_multi case final m?) {
      final part = [for (var i = m.$1; i <= m.$2 && i < blocks.length; i++) blocks[i].copy()];
      _WordClip.blocks = part;
      _WordClip.from = _session;
      _WordClip.inline = false;
      _WordClip.text = [
          for (final b in part)
            switch (b) {
              EPara() => b.text.replaceAll(objChar, '').replaceAll('\u2028', '\n'),
              ETextBox() => b.para.text,
              ETable() => [for (final r in b.rows) [for (final c in r) c.paras.map((p) => p.text).join(' ')].join('\t')].join('\n'),
              _ => '',
            },
        ].join('\n');
      await Clipboard.setData(ClipboardData(text: _WordClip.text));
      if (cut) {
        deleteMulti();
      } else if (mounted) {
        _snack('نُسخت الفقرات بتنسيقها');
      }
      return;
    }
    final p = current, c = currentCtrl;
    if (p == null || c == null) return;
    final (a, b) = c.range;
    if (a == b) return;
    final part = EPara(sliceSegs(p, a, b), p.p);
    _WordClip.blocks = [part];
    _WordClip.from = _session;
    _WordClip.inline = true;
    _WordClip.text = part.text.replaceAll(objChar, '').replaceAll('\u2028', '\n');
    await Clipboard.setData(ClipboardData(text: _WordClip.text));
    if (cut && mounted) replaceSelection('');
  }

  /// يستبدل النص المحدد في الفقرة الحالية بـ[t] (سطور متعددة = فقرات).
  void replaceSelection(String t) {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return;
    final (a, b) = c.range;
    final full = c.text;
    // نص الحقل أوله علامة مخفية
    c.value = TextEditingValue(text: full.replaceRange(a + 1, b + 1, t), selection: TextSelection.collapsed(offset: a + 1 + t.length));
  }

  Future<void> paste({bool plain = false}) async {
    final t = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted) return;
    final rich = !plain && _WordClip.blocks.isNotEmpty && (t == _WordClip.text || (t.isEmpty && _WordClip.text.trim().isEmpty));
    if (!rich) {
      if (t.isEmpty) return _snack('الحافظة فارغة');
      if (_multi != null) deleteMulti();
      if (current == null) return _snack('ضع المؤشر في فقرة أولاً');
      ctrl(current!);
      return replaceSelection(t.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
    }
    final same = identical(_WordClip.from, _session);
    // من مستند آخر: الصور والروابط والحقول مرتبطة بملفها، يبقى النص وتنسيقه
    EPara clean(EPara p) => EPara([for (final s in p.segs) if (same) s.copy() else if (s.obj == null) RSeg(s.text, s.style)], p.p.numId != null && !same ? p.p.copyWith(list: p.p.list) : p.p, orig: same ? p.orig : null, basePr: same ? p.basePr : null, baseP: same ? p.baseP : null)..dirty = true;
    if (_WordClip.inline && _multi == null) {
      final p = current, c = currentCtrl;
      if (p == null || c == null) return _snack('ضع المؤشر في فقرة أولاً');
      snapshot();
      final (a, b) = c.range;
      final add = clean(_WordClip.blocks.first as EPara).segs;
      p
        ..segs = mergeSegs([...sliceSegs(p, 0, a), ...add, ...sliceSegs(p, b, p.text.length)])
        ..dirty = true;
      _markContainer(_pos);
      final at = a + add.fold<int>(0, (x, s) => x + s.text.length);
      c.sync(sel: TextSelection.collapsed(offset: at + 1));
      setState(() {});
      return;
    }
    if (_multi != null) deleteMulti();
    snapshot();
    final at = _insertAt;
    final add = <EBlock>[
      for (final b in _WordClip.blocks)
        switch (b) {
          final EPara p => clean(p),
          final ETable t => (same ? t.copy() : ETable([for (final r in t.rows) [for (final c in r) ECell([for (final p in c.paras) clean(p)], shade: c.shade, span: c.span, vMerge: c.vMerge)]], rtl: t.rtl, widths: [...t.widths], borderColor: t.borderColor, structural: true))..dirty = true,
          final ETextBox x => ETextBox(clean(x.para), widthCm: x.widthCm, heightCm: x.heightCm, border: x.border, fill: x.fill, shape: x.shape)..dirty = true,
          final EImage i => EImage(i.png, widthCm: i.widthCm, align: i.align, strokes: i.strokes, orig: same ? i.orig : null, alt: i.alt)..dirty = true,
          final EOpaque o => o,
        },
    ];
    if (!same) add.removeWhere((b) => b is EOpaque);
    setState(() {
      blocks.insertAll(at, add);
      _pos = EdPos(at + add.length - 1);
    });
    if (current case final p?) _focusPara(p, p.text.length);
  }

  // ───────── النص ─────────

  void _pickBrush() {
    if (_brush != null) return setState(() => _brush = null);
    setState(() => _brush = (RStyle(bold: boldNow, italic: italicNow, underline: curStyle.underline, dbl: curStyle.dbl, strike: curStyle.strike, script: curStyle.script, color: curStyle.color, highlight: curStyle.highlight, font: curStyle.font, size: curStyle.size ?? doc!.styleLook(current?.p.styleId).size), current?.p ?? const PStyle()));
    _snack('حدّد النص الذي يأخذ هذا التنسيق');
  }

  void _useBrush() {
    final b = _brush, p = current, c = currentCtrl;
    if (b == null || !mounted || p == null || c == null || !node(p).hasFocus) return;
    var (x, y) = c.range;
    if (x == y) {
      // ضغطة بلا تحديد: الكلمة تحت المؤشر
      final t = p.text;
      while (x > 0 && !RegExp(r'\s').hasMatch(t[x - 1])) {
        x--;
      }
      while (y < t.length && !RegExp(r'\s').hasMatch(t[y])) {
        y++;
      }
    }
    if (x == y) return;
    snapshot();
    styleRange(p, x, y, (s) => b.$1);
    // الفقرة كلها محددة: يأخذ تنسيق الفقرة أيضاً
    if (x == 0 && y == p.text.length) p.p = p.p.copyWith(align: b.$2.align, line: b.$2.line, before: b.$2.before, after: b.$2.after, fill: b.$2.fill ?? '', borders: b.$2.borders ?? '');
    p.dirty = true;
    _markContainer(_pos);
    c.sync(sel: c.selection);
    setState(() => _brush = null);
  }

  void growFont(int d) {
    const steps = <double>[8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72];
    double next(double v) => d > 0 ? steps.firstWhere((x) => x > v + 0.01, orElse: () => math.min(v + 10, 400)) : steps.lastWhere((x) => x < v - 0.01, orElse: () => math.max(1, v - 1));
    final base = doc!.styleLook(current?.p.styleId).size ?? 12;
    styleSel((x) => x.copyWith(size: next(x.size ?? base)));
  }

  /// تغيير حروف النص المحدد (أو الفقرة، أو الفقرات المحددة) وأرقامه، مع بقاء تنسيقه.
  void changeText(String how) {
    final p0 = current, c0 = currentCtrl;
    final (a0, b0) = c0?.range ?? (0, 0);
    final paras = selectedParas();
    if (paras.isEmpty) return _snack('ضع المؤشر في فقرة أولاً');
    snapshot();
    for (final p in paras) {
      final one = _multi == null && identical(p, p0) && b0 > a0;
      mapParaText(p, one ? a0 : 0, one ? b0 : p.text.length, how);
      _ctrls[p]?.sync();
    }
    if (_multi != null) {
      _afterMulti();
    } else {
      _markContainer(_pos);
      if (p0 != null && b0 > a0) c0!.selectRange(a0, math.min(b0, p0.text.length));
      setState(() {});
    }
  }

  // ───────── القوائم ─────────

  void setList(PList l) => paraStyle((x) => x.copyWith(list: l, indStart: 0, firstLine: 0));

  void _tab(bool back) {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return;
    final cell = _cell;
    if (cell != null) {
      // الخلية التالية، ومن آخر خلية صف جديد
      final t = cell.$1, all = [for (final r in t.rows) ...r];
      var k = _pos.cell + (back ? -1 : 1);
      while (k >= 0 && k < all.length && all[k].vMerge == 'continue') {
        k += back ? -1 : 1;
      }
      if (k < 0) return;
      if (k >= all.length) {
        addRow(true);
        final last = blocks[_pos.block] as ETable;
        final q = last.rows.last.first.paras.first;
        return _focusPara(q, 0);
      }
      final q = all[k].paras.first;
      return _focusPara(q, 0, end: q.text.length);
    }
    if (p.p.list != PList.none && c.range.$1 == c.range.$2 && (back || c.range.$1 == 0)) {
      listCommand(back ? 'up' : 'down');
      return;
    }
    if (back) return paraStyle((x) => x.copyWith(indStart: (x.indStart - 567).clamp(0, 20000)));
    replaceSelection('\t');
  }

  Future<void> listCommand(String v) async {
    final p = current;
    if (p == null) return;
    if (v != 'continue' && p.p.list == PList.none) return _snack('الفقرة ليست ضمن قائمة');
    switch (v) {
      case 'down' || 'up':
        paraStyle((x) => x.list == PList.none ? x : x.copyWith(lvl: (x.lvl + (v == 'down' ? 1 : -1)).clamp(0, 8)));
      case 'restart':
        _restart(p, 1);
      case 'from':
        final c = TextEditingController(text: '1');
        final ok = await _form('بداية الترقيم', body: (_) => [_field(c, 'يبدأ من', key: 'wlist_from', number: true, ltr: true, autofocus: true)], ok: () => switch (_num(c)) { final n? when n >= 0 && n < 100000 && n % 1 == 0 => null, _ => 'اكتب رقماً صحيحاً' });
        final n = _num(c)?.round();
        _drop([c]);
        if (ok && n != null && mounted) _restart(p, n);
      case 'continue':
        // آخر قائمة قبل هذه الفقرة
        for (var i = _pos.block - 1; i >= 0; i--) {
          final b = blocks[i];
          if (b is EPara && b.p.list != PList.none) {
            return paraStyle((x) => x.copyWith(list: b.p.list, numId: b.p.numId, lvl: b.p.lvl, indStart: b.p.indStart, firstLine: b.p.firstLine));
          }
        }
        _snack('لا توجد قائمة قبل هذه الفقرة');
    }
  }

  /// هذه الفقرة وما بعدها من نفس القائمة يبدأ ترقيمها من [n].
  void _restart(EPara p, int n) {
    if (p.p.list.isBullet) return _snack('القائمة نقطية بلا أرقام');
    snapshot();
    final old = p.p.numId ?? '${p.p.list.numId}', id = doc!.restartNumbering(old, start: n, lvl: p.p.lvl);
    setState(() {
      for (var i = _pos.block; i < blocks.length; i++) {
        final b = blocks[i];
        if (b is! EPara || (b.p.numId ?? '${b.p.list.numId}') != old || b.p.list == PList.none) {
          if (_pos.cell >= 0) break;
          continue;
        }
        b
          ..p = b.p.copyWith(numId: id)
          ..dirty = true;
      }
      p
        ..p = p.p.copyWith(numId: id)
        ..dirty = true;
      _markContainer(_pos);
    });
  }

  // ───────── نوافذ الخط والفقرة والأنماط ─────────

  Future<void> fontDialog() async {
    final s = curStyle, look = doc!.styleLook(current?.p.styleId);
    var font = s.font ?? look.font, color = s.color, bold = boldNow, italic = italicNow, under = !s.underline ? '' : (s.dbl ? 'double' : 'single'), strike = s.strike, script = s.script ?? '';
    final size = _nc(s.size ?? look.size ?? 12), fonts = {...editorFonts, if (font != null) font}.toList();
    final ok = await _form(
      'الخط',
      body: (set) => [
        _pick<String?>('الخط', font, [for (final f in fonts) (f, f)], (v) => set(() => font = v), key: 'wfont_name'),
        _field(size, 'الحجم (1 – 400)', key: 'wfont_size', number: true, ltr: true),
        _switch('wfont_bold', 'عريض', bold, (v) => set(() => bold = v)),
        _switch('wfont_italic', 'مائل', italic, (v) => set(() => italic = v)),
        _pick('التسطير', under, const [('', 'بلا'), ('single', 'خط واحد'), ('double', 'خطان')], (v) => set(() => under = v), key: 'wfont_under'),
        _switch('wfont_strike', 'يتوسطه خط', strike, (v) => set(() => strike = v)),
        _pick('الموضع', script, const [('', 'عادي'), ('superscript', 'مرتفع'), ('subscript', 'منخفض')], (v) => set(() => script = v), key: 'wfont_script'),
        _colorRow('لون الكتابة', color, (v) => set(() => color = v)),
        Container(padding: const EdgeInsets.all(10), color: Colors.white, child: Text('نموذج للخط Sample 123', style: runTextStyle(RStyle(font: font, bold: bold, italic: italic, underline: under.isNotEmpty, dbl: under == 'double', strike: strike, color: color, size: _num(size)?.clamp(1, 60).toDouble()), const RStyle(), const TextStyle(color: Colors.black)))),
      ],
      ok: () => switch (_num(size)) { final v? when v >= 1 && v <= 400 => null, _ => 'الحجم من 1 إلى 400' },
    );
    final v = _num(size);
    _drop([size]);
    if (!ok || !mounted || v == null) return;
    styleSel((x) => x.copyWith(font: font, size: v, bold: bold, offBold: !bold && look.bold, italic: italic, offItalic: !italic && look.italic, underline: under.isNotEmpty, dbl: under == 'double', strike: strike, script: script, color: color, clearColor: color == null));
  }

  Future<void> paraDialog() async {
    final p = current;
    if (p == null && _multi == null) return _snack('ضع المؤشر في فقرة أولاً');
    final s = p?.p ?? const PStyle(), l = doc!.paraLook(s.styleId).p;
    var align = s.align ?? l.align ?? PAlign.start, rtl = _rtlNow, pageBefore = s.pageBefore, keep = s.keepNext, first = s.firstLine == 0 ? '' : (s.firstLine > 0 ? 'first' : 'hang');
    final a = _nc(s.indStart / twPerCm), b = _nc(s.indEnd / twPerCm), f = _nc(s.firstLine.abs() / twPerCm), before = _nc(s.before ?? l.before ?? 0), after = _nc(s.after ?? l.after ?? 0), line = _nc(s.line ?? l.line ?? 1);
    String? check() {
      for (final (c, max, name) in [(a, 30.0, 'المسافة قبل النص'), (b, 30.0, 'المسافة بعد النص'), (f, 30.0, 'السطر الأول'), (before, 500.0, 'التباعد قبل'), (after, 500.0, 'التباعد بعد')]) {
        final v = _num(c);
        if (v == null || v < 0 || v > max) return '$name: اكتب رقماً من 0 إلى ${max.round()}';
      }
      final v = _num(line);
      return v == null || v < 0.5 || v > 10 ? 'تباعد الأسطر من 0.5 إلى 10' : null;
    }

    final ok = await _form(
      'الفقرة',
      body: (set) => [
        _pair(_pick('المحاذاة', align, const [(PAlign.start, 'بداية السطر'), (PAlign.center, 'وسط'), (PAlign.end, 'نهاية السطر'), (PAlign.justify, 'ضبط')], (v) => set(() => align = v), key: 'wpara_align'), _pick('الاتجاه', rtl, const [(true, 'من اليمين'), (false, 'من اليسار')], (v) => set(() => rtl = v), key: 'wpara_dir')),
        _pair(_field(a, 'قبل النص (سم)', key: 'wpara_start', number: true, ltr: true), _field(b, 'بعد النص (سم)', key: 'wpara_end', number: true, ltr: true)),
        _pair(_pick('السطر الأول', first, const [('', 'بلا'), ('first', 'مسافة أول سطر'), ('hang', 'معلّق')], (v) => set(() => first = v), key: 'wpara_first'), _field(f, 'بمقدار (سم)', key: 'wpara_by', number: true, ltr: true)),
        _pair(_field(before, 'التباعد قبل (نقطة)', key: 'wpara_before', number: true, ltr: true), _field(after, 'التباعد بعد (نقطة)', key: 'wpara_after', number: true, ltr: true)),
        _field(line, 'تباعد الأسطر (مضاعف)', key: 'wpara_line', number: true, ltr: true),
        _switch('wpara_page', 'تبدأ بصفحة جديدة', pageBefore, (v) => set(() => pageBefore = v)),
        _switch('wpara_keep', 'تبقى مع الفقرة التالية في نفس الصفحة', keep, (v) => set(() => keep = v)),
      ],
      ok: check,
    );
    final v = [for (final c in [a, b, f, before, after, line]) _num(c) ?? 0];
    _drop([a, b, f, before, after, line]);
    if (!ok || !mounted) return;
    int tw(double cm) => (cm * twPerCm).round();
    paraStyle((x) => x.copyWith(align: align, rtl: rtl, indStart: tw(v[0]), indEnd: tw(v[1]), firstLine: first == 'first' ? tw(v[2]) : (first == 'hang' ? -tw(v[2]) : 0), before: v[3], after: v[4], line: v[5], pageBefore: pageBefore, keepNext: keep));
  }

  Future<void> paraBorderDialog() async {
    var sides = 'box', style = 'single', color = '000000', w = 1.0;
    final ok = await _form(
      'حدود الفقرة',
      body: (set) => [
        _pick('الجهات', sides, const [('box', 'إطار كامل'), ('bottom', 'تحت'), ('top', 'فوق'), ('topbottom', 'فوق وتحت'), ('left', 'جهة البداية'), ('none', 'بلا حدود')], (v) => set(() => sides = v), key: 'wpb_sides'),
        if (sides != 'none') ...[
          _pick('الخط', style, _lineStyles, (v) => set(() => style = v), key: 'wpb_style'),
          _pick('السُمك', w, _lineWidths, (v) => set(() => w = v), key: 'wpb_width'),
          _colorRow('اللون', color, (v) => set(() => color = v ?? '000000'), allowNone: false),
        ],
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    final on = switch (sides) { 'box' => const ['top', 'left', 'bottom', 'right'], 'topbottom' => const ['top', 'bottom'], 'none' => const <String>[], _ => [sides] };
    final xml = on.isEmpty ? '' : '<w:pBdr>${[for (final s in on) '<w:$s w:val="$style" w:sz="${(w * 8).round()}" w:space="${s == 'left' || s == 'right' ? 4 : 1}" w:color="$color"/>'].join()}</w:pBdr>';
    paraStyle((x) => x.copyWith(borders: xml));
  }

  void insertRule() => insertBlock(EPara([RSeg('', const RStyle(size: 6))], const PStyle(borders: '<w:pBdr><w:bottom w:val="single" w:sz="8" w:space="1" w:color="7F7F7F"/></w:pBdr>'))..dirty = true);

  Future<void> styleDialog() async {
    final p = current;
    if (p == null) return _snack('ضع المؤشر في فقرة أولاً');
    final id = p.p.styleId, name = TextEditingController();
    final has = doc!.pkg.has('word/styles.xml') && doc!.pkg.xml('word/styles.xml')!.rootElement.childElements.any((e) => id != null && wAttr(e, 'styleId') == id);
    var update = false;
    final ok = await _form(
      'الأنماط',
      body: (set) => [
        if (has) ...[
          _switch('wstyle_update', 'تحديث «${doc!.styleNames.where((x) => x.$1 == id).firstOrNull?.$2 ?? id}» ليطابق هذه الفقرة', update, (v) => set(() => update = v)),
          const Text('كل الفقرات بهذا النمط تتغير معاً.', style: TextStyle(fontSize: 12)),
        ],
        if (!update) _field(name, 'اسم النمط الجديد', key: 'wstyle_name', hint: 'مثل: عنوان الكتاب الرسمي', autofocus: !has),
      ],
      ok: () => !update && name.text.trim().isEmpty ? 'اكتب اسم النمط' : null,
    );
    final n = name.text.trim();
    _drop([name]);
    if (!ok || !mounted) return;
    final s = curStyle, look = doc!.styleLook(id), l = RStyle(bold: boldNow, italic: italicNow, underline: s.underline, font: s.font ?? look.font, size: s.size ?? look.size, color: s.color ?? look.color);
    var made = id;
    final at = _pos;
    if (docOp((pkg) => update ? updateStyle(pkg, id!, l, p.p) : made = newStyle(pkg, n, l, p.p), pos: at)) {
      if (!update) {
        final q = paraAt(at);
        if (q != null) {
          setState(() {
            q
              ..p = q.p.copyWith(styleId: made)
              ..dirty = true;
            _markContainer(at);
          });
        }
      }
      _snack(update ? 'تحدّث النمط في كل المستند' : 'أُضيف النمط «$n»');
    }
  }

  static const _lineStyles = [('single', 'متصل'), ('double', 'مزدوج'), ('dashed', 'متقطع'), ('dotted', 'منقّط'), ('thinThickSmallGap', 'رفيع وسميك')];
  static const _lineWidths = [(0.5, 'نصف نقطة'), (1.0, 'نقطة'), (1.5, 'نقطة ونصف'), (2.25, 'نقطتان وربع'), (3.0, '3 نقاط'), (4.5, '4.5 نقاط')];

  // ───────── الإدراج ─────────

  /// يدرج [segs] مكان المؤشر.
  void insertSegs(List<RSeg> segs) {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return _snack('ضع المؤشر في فقرة أولاً');
    snapshot();
    final (a, b) = c.range;
    p
      ..segs = mergeSegs([...sliceSegs(p, 0, a), ...segs, ...sliceSegs(p, b, p.text.length)])
      ..dirty = true;
    _markContainer(_pos);
    final at = a + segs.fold<int>(0, (x, s) => x + s.text.length);
    c.sync(sel: TextSelection.collapsed(offset: at + 1));
    setState(() {});
    node(p).requestFocus();
  }

  void insertShape(String prst) => insertBlock(ETextBox(EPara.empty(p: PStyle(rtl: doc!.rtlDefault, align: PAlign.center)), shape: prst, widthCm: 6, heightCm: prst.contains('Arrow') ? 2.5 : 3.5, fill: 'DAE3F3', border: '2F5597')..dirty = true);

  void insertBreak(String v) {
    switch (v) {
      case 'page':
        insertPageBreak();
      case 'column':
        insertSegs([RSeg(objChar, const RStyle(), obj: WordDoc.parseEl('<w:r><w:br w:type="column"/></w:r>'))]);
      default:
        final i = _pos.block;
        if (docOp((p) => insertSection(p, i, v), pos: EdPos(i))) _snack('أُضيف القسم. إعداد الصفحة بعد الفاصل يخص القسم الجديد');
    }
  }

  Future<void> linkDialog() async {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return _snack('ضع المؤشر في فقرة أولاً');
    final (a, b) = c.range;
    // المؤشر داخل رابط موجود: تعديله
    var x = a, y = b, pos = 0;
    XmlElement? wrap;
    for (final s in p.segs) {
      final z = pos + s.text.length;
      if (s.wrap != null && s.wrap!.localName == 'hyperlink' && a >= pos && a <= z && b <= z) wrap ??= s.wrap;
      pos = z;
    }
    if (wrap != null) {
      pos = 0;
      x = -1;
      for (final s in p.segs) {
        if (identical(s.wrap, wrap)) {
          if (x < 0) x = pos;
          y = pos + s.text.length;
        }
        pos += s.text.length;
      }
    }
    final rid = wrap?.attributes.where((e) => e.name.local == 'id').firstOrNull?.value, marks = bookmarksOf(DocxPkg(buildBytes()));
    final text = TextEditingController(text: p.text.substring(x, y).replaceAll(objChar, '')), url = TextEditingController(text: rid == null ? '' : doc!.pkg.relMap('word/document.xml')[rid]?.$2 ?? '');
    var anchor = wrap == null ? '' : wAttr(wrap, 'anchor') ?? '';
    var remove = false;
    String? target;
    final ok = await _form(
      wrap == null ? 'إدراج ارتباط' : 'تعديل الارتباط',
      body: (set) => [
        _field(text, 'النص الظاهر', key: 'wlink_text'),
        if (anchor.isEmpty) _field(url, 'العنوان', key: 'wlink_url', hint: 'https://… أو بريد أو رقم هاتف', ltr: true, autofocus: true),
        if (marks.isNotEmpty || anchor.isNotEmpty) _pick('أو مكان في المستند', anchor, [('', 'بلا'), for (final m in {...marks, if (anchor.isNotEmpty) anchor}) (m, m)], (v) => set(() => anchor = v), key: 'wlink_mark'),
        if (wrap != null) _switch('wlink_remove', 'إزالة الارتباط وإبقاء النص', remove, (v) => set(() => remove = v)),
      ],
      ok: () {
        if (remove) return null;
        if (text.text.trim().isEmpty) return 'اكتب النص الظاهر';
        if (anchor.isNotEmpty) return null;
        target = linkTarget(url.text);
        return target == null ? 'العنوان غير صحيح. مثال: https://example.com أو name@mail.com' : null;
      },
    );
    final t = text.text;
    _drop([text, url]);
    if (!ok || !mounted) return;
    snapshot();
    final st = styleAt(p, x + 1);
    final List<RSeg> mid;
    if (remove) {
      mid = [for (final s in sliceSegs(p, x, y)) RSeg(s.text, s.obj != null ? s.style : s.style.copyWith(clearColor: s.style.color == '0563C1', underline: s.style.color == '0563C1' ? false : null), obj: s.obj)];
    } else {
      final w = XmlElement(XmlName.fromString('w:hyperlink'), [
        anchor.isNotEmpty ? XmlAttribute(XmlName.fromString('w:anchor'), anchor) : XmlAttribute(XmlName.fromString('r:id'), doc!.pkg.addRel('word/document.xml', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink', target!, external: true)),
        XmlAttribute(XmlName.fromString('w:history'), '1'),
      ]);
      mid = [RSeg(t, st.copyWith(color: '0563C1', underline: true), wrap: w)];
    }
    p
      ..segs = mergeSegs([...sliceSegs(p, 0, x), ...mid, ...sliceSegs(p, y, p.text.length)])
      ..dirty = true;
    _markContainer(_pos);
    c.sync(sel: TextSelection.collapsed(offset: x + mid.fold<int>(0, (a, s) => a + s.text.length) + 1));
    setState(() {});
  }

  Future<void> bookmarkDialog() async {
    final c = TextEditingController();
    var go = -1;
    final pkg = DocxPkg(buildBytes()), names = bookmarksOf(pkg);
    int blockOf(String n) => pkg.body.childElements.toList().indexWhere((e) => elems(e, 'bookmarkStart').any((b) => wAttr(b, 'name') == n));
    final ok = await _form(
      'الإشارات المرجعية',
      okText: 'إضافة هنا',
      body: (set) => [
        _field(c, 'اسم إشارة جديدة عند المؤشر', key: 'wmark_name', autofocus: names.isEmpty),
        if (names.isNotEmpty) const Text('الموجودة (المس للانتقال):'),
        for (final n in names)
          ListTile(
            key: Key('wmark_$n'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bookmark_rounded),
            title: Text(n),
            onTap: () {
              go = blockOf(n);
              Navigator.pop(context);
            },
          ),
      ],
      ok: () => c.text.trim().isEmpty ? 'اكتب اسم الإشارة' : null,
    );
    final n = c.text;
    _drop([c]);
    if (!mounted) return;
    if (go >= 0) return _goBlock(go);
    if (ok && docOp((p) => addBookmark(p, _pos.block, n))) _snack('أُضيفت الإشارة. اربط بها من «ارتباط»');
  }

  void _goBlock(int i) {
    final b = blocks[i.clamp(0, blocks.length - 1)];
    final p = switch (b) { final EPara p => p, final ETable t => t.rows.first.first.paras.first, final ETextBox t => t.para, _ => null };
    _scrollTo(b is ETable ? b.rows.first : b).then((_) {
      if (!mounted) return;
      if (p != null) {
        _focusPara(p, 0);
      } else {
        _selectBlock(i);
      }
    });
  }

  Future<void> symbolDialog() async {
    const groups = [
      ('شائعة', '✓✔✗✘☐☑☒•◦▪▫■□●○◆◇★☆►◄▲▼→←↑↓↔⇒⇐'),
      ('عربية', '﷽ﷺ﷼ﷲ؛،؟«»٪٫٬۝۞ـ﴾﴿ٱﷻ'),
      ('رياضيات', '±×÷=≠≈≤≥<>∞√∑∏∫∂∆πθαβγδεμσφω°′″½¼¾⅓⅔'),
      ('عملات ووحدات', r'$€£¥¢₺₹₽℃℉№℗®©™§¶†‡‰'),
      ('علامات', '☎✉✂✎✈☀☂☎⚠♻♥♦♣♠♪♫☺☹'),
    ];
    final s = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('رمز'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (n, chars) in groups) ...[
                Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text(n, style: const TextStyle(fontWeight: FontWeight.w700))),
                Wrap(children: [
                  for (final r in {...chars.runes})
                    InkWell(key: Key('wsym_${String.fromCharCode(r)}'), onTap: () => Navigator.pop(ctx, String.fromCharCode(r)), child: SizedBox(width: 42, height: 40, child: Center(child: Text(String.fromCharCode(r), style: const TextStyle(fontSize: 20))))),
                ]),
              ],
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ),
    );
    if (s != null && mounted) insertSegs([RSeg(s, styleAt(current ?? EPara.empty(), currentCtrl?.range.$1 ?? 0))]);
  }

  Future<void> dateDialog() async {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    const months = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'], days = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
    final list = [
      ('${d.year}/${two(d.month)}/${two(d.day)}', 'yyyy/MM/dd'), ('${two(d.day)}/${two(d.month)}/${d.year}', 'dd/MM/yyyy'), ('${d.day} ${months[d.month - 1]} ${d.year}', 'd MMMM yyyy'), //
      ('${days[d.weekday - 1]}، ${d.day} ${months[d.month - 1]} ${d.year}', 'dddd، d MMMM yyyy'), ('${two(d.hour)}:${two(d.minute)}', 'HH:mm'), ('${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}', 'yyyy/MM/dd HH:mm'),
    ];
    var i = 0, auto = false;
    final ok = await _form(
      'التاريخ والوقت',
      okText: 'إدراج',
      body: (set) => [
        for (final (k, x) in list.indexed) RadioListTile<int>(key: Key('wdate_$k'), dense: true, contentPadding: EdgeInsets.zero, value: k, groupValue: i, title: Text(showNumber(x.$1)), onChanged: (v) => set(() => i = v!)),
        _switch('wdate_auto', 'يتحدّث تلقائياً عند فتح الملف بوورد', auto, (v) => set(() => auto = v)),
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    final st = styleAt(current ?? EPara.empty(), currentCtrl?.range.$1 ?? 0);
    if (!auto) return insertSegs([RSeg(list[i].$1, st)]);
    insertSegs([RSeg(objChar, st, obj: WordDoc.parseEl('<w:fldSimple w:instr=" DATE \\@ &quot;${list[i].$2}&quot; ">${WordDoc.runXml(list[i].$1, st)}</w:fldSimple>'))]);
  }

  Future<void> headFootDialog() async {
    final h = [TextEditingController(text: _head.start), TextEditingController(text: _head.center), TextEditingController(text: _head.end)], f = [TextEditingController(text: _foot.start), TextEditingController(text: _foot.center), TextEditingController(text: _foot.end)];
    final size = _nc(_head.isEmpty ? _foot.size : _head.size);
    var skip = _setup.firstDiffers, line = _head.line || _foot.line, bold = _head.bold;
    var last = h[1];
    Widget box(TextEditingController c, String label, String key) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: TextField(key: Key(key), controller: c, onTap: () => last = c, decoration: InputDecoration(isDense: true, labelText: label)),
        );
    final ok = await _form(
      'الرأس والتذييل',
      width: 520,
      body: (set) => [
        const Text('أعلى الصفحة', style: TextStyle(fontWeight: FontWeight.w700)),
        for (final (i, t) in const ['البداية', 'الوسط', 'النهاية'].indexed) box(h[i], t, 'whead_$i'),
        const Text('أسفل الصفحة', style: TextStyle(fontWeight: FontWeight.w700)),
        for (final (i, t) in const ['البداية', 'الوسط', 'النهاية'].indexed) box(f[i], t, 'wfoot_$i'),
        Wrap(spacing: 6, children: [for (final (t, v) in const [('رقم الصفحة', '{n}'), ('عدد الصفحات', '{total}'), ('التاريخ', '{date}')]) ActionChip(key: Key('whf_$v'), label: Text(t), onPressed: () => set(() => last.text += v))]),
        _field(size, 'حجم الخط', key: 'whf_size', number: true, ltr: true),
        _switch('whf_bold', 'عريض', bold, (v) => set(() => bold = v)),
        _switch('whf_line', 'خط فاصل بينه وبين النص', line, (v) => set(() => line = v)),
        _switch('whf_first', 'الصفحة الأولى بلا رأس وتذييل', skip, (v) => set(() => skip = v)),
      ],
      ok: () => switch (_num(size)) { final v? when v >= 5 && v <= 72 => null, _ => 'الحجم من 5 إلى 72' },
    );
    final sz = _num(size) ?? 10, a = [for (final c in h) c.text.trim()], b = [for (final c in f) c.text.trim()];
    _drop([...h, ...f, size]);
    if (!ok || !mounted) return;
    final rtl = doc!.rtlDefault;
    docOp((p) => setHeadFoot(p, header: HeadFoot(start: a[0], center: a[1], end: a[2], size: sz, bold: bold, line: line, color: _head.color), footer: HeadFoot(start: b[0], center: b[1], end: b[2], size: sz, line: line, color: _foot.color), skipFirst: skip, rtl: rtl));
  }

  Future<void> pageNumberDialog() async {
    var where = 'foot', align = 'center', fmt = 'decimal', style = '{n}';
    final start = TextEditingController();
    final ok = await _form(
      'رقم الصفحة',
      body: (set) => [
        _pick('المكان', where, const [('foot', 'أسفل الصفحة'), ('head', 'أعلى الصفحة'), ('none', 'إزالة رقم الصفحة')], (v) => set(() => where = v), key: 'wpn_where'),
        if (where != 'none') ...[
          _pick('المحاذاة', align, const [('center', 'الوسط'), ('start', 'بداية السطر'), ('end', 'نهاية السطر')], (v) => set(() => align = v), key: 'wpn_align'),
          _pick('الشكل', style, const [('{n}', '1'), ('- {n} -', '- 1 -'), ('صفحة {n}', 'صفحة 1'), ('صفحة {n} من {total}', 'صفحة 1 من 5'), ('{n} / {total}', '1 / 5')], (v) => set(() => style = v), key: 'wpn_style'),
          _pick('صيغة الرقم', fmt, const [('decimal', '1، 2، 3'), ('hindiNumbers', '١، ٢، ٣'), ('arabicAlpha', 'أ، ب، ت'), ('lowerRoman', 'i, ii, iii'), ('upperRoman', 'I, II, III'), ('lowerLetter', 'a, b, c')], (v) => set(() => fmt = v), key: 'wpn_fmt'),
          _field(start, 'يبدأ من (فارغ = 1)', key: 'wpn_start', number: true, ltr: true),
        ],
      ],
      ok: () => start.text.trim().isEmpty || (_num(start) != null && _num(start)! >= 0) ? null : 'اكتب رقماً',
    );
    final n = _num(start)?.round();
    _drop([start]);
    if (!ok || !mounted) return;
    String strip(String t) => t.contains('{n}') ? '' : t;
    HeadFoot put(HeadFoot h, bool on) {
      final c = HeadFoot(start: strip(h.start), center: strip(h.center), end: strip(h.end), size: h.size, bold: h.bold, color: h.color, line: h.line);
      if (!on) return c;
      return HeadFoot(start: align == 'start' ? style : c.start, center: align == 'center' ? style : c.center, end: align == 'end' ? style : c.end, size: c.size, bold: c.bold, color: c.color, line: c.line);
    }

    final rtl = doc!.rtlDefault, h = put(_head, where == 'head'), f = put(_foot, where == 'foot');
    docOp((p) {
      setHeadFoot(p, header: h, footer: f, rtl: rtl);
      for (final s in allSections(p)) {
        pageNumbering(s, start: n, fmt: where == 'none' ? 'decimal' : fmt);
      }
    });
  }

  Future<void> chartDialog({bool fromTable = false}) async {
    final t = blocks[_pos.block.clamp(0, blocks.length - 1)];
    final rows = (fromTable || t is ETable) && t is ETable
        ? [for (final r in t.rows) [for (final c in r) c.paras.map((p) => p.text).join(' ').replaceAll(objChar, '').trim()]]
        : const [['الشهر', 'المبيعات'], ['كانون الثاني', '120'], ['شباط', '150'], ['آذار', '90']];
    final data = TextEditingController(text: rows.map((r) => r.join('\t')).join('\n')), title = TextEditingController();
    var kind = ChartKind.column;
    List<List<String>> parse() {
      final l = [for (final x in data.text.split('\n')) if (x.trim().isNotEmpty) [for (final c in x.split(RegExp(r'\t|;|،|\s{2,}|,(?!\d{3}\b)'))) c.trim()]];
      final n = l.fold(0, (m, r) => math.max(m, r.length));
      return [for (final r in l) [...r, ...List.filled(n - r.length, '')]];
    }

    String? test() {
      try {
        chartPara(DocxPkg(buildBytes()), kind, [for (final r in parse()) [for (final c in r) westernDigits(c)]], title.text);
        return null;
      } catch (e) {
        return friendlyError(e);
      }
    }

    final ok = await _form(
      'رسم بياني',
      okText: 'إدراج',
      width: 520,
      body: (set) => [
        _pick('النوع', kind, const [(ChartKind.column, 'أعمدة'), (ChartKind.stacked, 'أعمدة مكدّسة'), (ChartKind.bar, 'أشرطة'), (ChartKind.line, 'خطوط'), (ChartKind.area, 'مساحة'), (ChartKind.pie, 'دائرة'), (ChartKind.doughnut, 'حلقة')], (v) => set(() => kind = v), key: 'wchart_kind'),
        _field(title, 'العنوان', key: 'wchart_title'),
        _field(data, 'البيانات: أول سطر العناوين، ثم سطر لكل صف، والفاصل مسافتان أو ; أو جدولة', key: 'wchart_data', lines: 7),
      ],
      ok: test,
    );
    final d = [for (final r in parse()) [for (final c in r) westernDigits(c)]], n = title.text.trim();
    _drop([data, title]);
    if (!ok || !mounted) return;
    final at = _insertAt;
    docOp((p) {
      final e = chartPara(p, kind, d, n), kids = p.body.childElements.toList();
      at >= kids.length ? p.body.children.add(e) : p.body.children.insert(p.body.children.indexOf(kids[at]), e);
    }, pos: EdPos(at));
  }

  // ───────── التصميم والتخطيط ─────────

  void applyTheme(int i) {
    final t = _themes[i];
    if (docOp((p) => setDocTheme(p, font: t.$2, headingColor: t.$3))) _snack('طُبّقت سمة «${t.$1}» على الأنماط');
  }

  Future<void> docFontDialog() async {
    final look = doc!.styleLook(null), pl = doc!.paraLook(null).p;
    var font = look.font ?? 'Arial', head = '1F3864';
    final size = _nc(look.size ?? 12), line = _nc(pl.line ?? 1), after = _nc(pl.after ?? 0), fonts = {...editorFonts, font}.toList();
    final ok = await _form(
      'خط المستند وتباعده',
      body: (set) => [
        const Text('يتغير كل النص الذي لم يُنسّق يدوياً.', style: TextStyle(fontSize: 12.5)),
        _pick('الخط', font, [for (final f in fonts) (f, f)], (v) => set(() => font = v), key: 'wdoc_font'),
        _field(size, 'حجم النص', key: 'wdoc_size', number: true, ltr: true),
        _pair(_field(line, 'تباعد الأسطر', key: 'wdoc_line', number: true, ltr: true), _field(after, 'بعد الفقرة (نقطة)', key: 'wdoc_after', number: true, ltr: true)),
        _colorRow('لون العناوين', head, (v) => set(() => head = v ?? '000000'), allowNone: false),
      ],
      ok: () {
        final s = _num(size), l = _num(line), a = _num(after);
        if (s == null || s < 5 || s > 72) return 'الحجم من 5 إلى 72';
        if (l == null || l < 0.5 || l > 5) return 'تباعد الأسطر من 0.5 إلى 5';
        return a == null || a < 0 || a > 100 ? 'المسافة بعد الفقرة من 0 إلى 100' : null;
      },
    );
    final (s, l, a) = (_num(size), _num(line), _num(after));
    _drop([size, line, after]);
    if (ok && mounted) docOp((p) => setDocTheme(p, font: font, size: s, line: l, after: a, headingColor: head));
  }

  Future<void> watermarkDialog() async {
    final c = TextEditingController(text: _water ?? '');
    var color = 'C0C0C0', diagonal = true, remove = false;
    final ok = await _form(
      'علامة مائية',
      body: (set) => [
        if (_water != null) _switch('wwater_remove', 'إزالة العلامة الحالية', remove, (v) => set(() => remove = v)),
        if (!remove) ...[
          _field(c, 'النص', key: 'wwater_text', autofocus: true),
          Wrap(spacing: 6, children: [for (final t in const ['سري', 'مسودة', 'نسخة', 'عاجل', 'CONFIDENTIAL', 'DRAFT']) ActionChip(label: Text(t), onPressed: () => set(() => c.text = t))]),
          _switch('wwater_diag', 'مائلة', diagonal, (v) => set(() => diagonal = v)),
          _colorRow('اللون', color, (v) => set(() => color = v ?? 'C0C0C0'), allowNone: false),
        ],
      ],
      ok: () => remove || c.text.trim().isNotEmpty ? null : 'اكتب نص العلامة',
    );
    final t = remove ? '' : c.text.trim();
    _drop([c]);
    if (ok && mounted && docOp((p) => setWatermark(p, t, color: color, diagonal: diagonal))) _snack(t.isEmpty ? 'أُزيلت العلامة المائية' : 'أُضيفت خلف كل الصفحات. شاهدها من «الصفحات كما تُطبع»');
  }

  Future<void> pageDialog() async {
    var s = _setup;
    final f = {for (final (k, v) in [('w', s.width), ('h', s.height), ('top', s.top), ('bottom', s.bottom), ('left', s.left), ('right', s.right), ('head', s.header), ('foot', s.footer), ('gutter', s.gutter)]) k: _nc(v)};
    var all = true, v = s.vAlign, skip = s.firstDiffers;
    PageSetup made() => PageSetup(width: _num(f['w']!)!, height: _num(f['h']!)!, top: _num(f['top']!)!, bottom: _num(f['bottom']!)!, left: _num(f['left']!)!, right: _num(f['right']!)!, header: _num(f['head']!)!, footer: _num(f['foot']!)!, gutter: _num(f['gutter']!)!, columns: s.columns, gap: s.gap, line: s.line, vAlign: v, firstDiffers: skip);
    final ok = await _form(
      'إعداد الصفحة',
      width: 480,
      body: (set) => [
        _pair(_field(f['w']!, 'عرض الورق (سم)', key: 'wpage_w', number: true, ltr: true), _field(f['h']!, 'ارتفاع الورق (سم)', key: 'wpage_h', number: true, ltr: true)),
        _pair(_field(f['top']!, 'الهامش الأعلى', key: 'wpage_top', number: true, ltr: true), _field(f['bottom']!, 'الهامش الأسفل', key: 'wpage_bottom', number: true, ltr: true)),
        _pair(_field(f['right']!, 'الهامش الأيمن', key: 'wpage_right', number: true, ltr: true), _field(f['left']!, 'الهامش الأيسر', key: 'wpage_left', number: true, ltr: true)),
        _pair(_field(f['head']!, 'بُعد الرأس', key: 'wpage_head', number: true, ltr: true), _field(f['foot']!, 'بُعد التذييل', key: 'wpage_foot', number: true, ltr: true)),
        _field(f['gutter']!, 'هامش التجليد', key: 'wpage_gutter', number: true, ltr: true),
        _pick('محاذاة النص عمودياً', v, const [('top', 'أعلى'), ('center', 'وسط'), ('bottom', 'أسفل'), ('both', 'موزّع')], (x) => set(() => v = x), key: 'wpage_valign'),
        _switch('wpage_first', 'الصفحة الأولى برأس وتذييل مختلفين', skip, (x) => set(() => skip = x)),
        _switch('wpage_all', 'لكل المستند (وإلا لهذا القسم فقط)', all, (x) => set(() => all = x)),
      ],
      ok: () {
        for (final (k, c) in [for (final e in f.entries) (e.key, e.value)]) {
          final x = _num(c);
          if (x == null || x < 0 || x > 60 || ((k == 'w' || k == 'h') && x < 5)) return 'اكتب أرقاماً صحيحة بالسنتيمتر (الورق من 5 إلى 60)';
        }
        final m = made();
        return m.width - m.left - m.right - m.gutter < 2 || m.height - m.top - m.bottom < 2 ? 'الهوامش أكبر من الصفحة' : null;
      },
    );
    if (ok) s = made();
    _drop(f.values.toList());
    if (!ok || !mounted) return;
    final at = _pos.block;
    docOp((p) {
      for (final x in all ? allSections(p) : [sectionOf(p, at)]) {
        final c = PageSetup.of(x);
        s.copyWith(columns: c.columns, gap: c.gap, line: c.line).write(x);
      }
    });
  }

  Future<void> columnsDialog() async {
    final s = _setup;
    var n = s.columns.clamp(1, 6), line = s.line, only = _multi != null;
    final gap = _nc(s.gap);
    final ok = await _form(
      'أعمدة',
      body: (set) => [
        _pick('عدد الأعمدة', n, [for (var i = 1; i <= 6; i++) (i, showNumber('$i'))], (v) => set(() => n = v), key: 'wcol_n'),
        _field(gap, 'المسافة بينها (سم)', key: 'wcol_gap', number: true, ltr: true),
        _switch('wcol_line', 'خط بين الأعمدة', line, (v) => set(() => line = v)),
        if (_multi != null) _switch('wcol_sel', 'للفقرات المحددة فقط', only, (v) => set(() => only = v)),
      ],
      ok: () => switch (_num(gap)) { final v? when v >= 0 && v <= 10 => null, _ => 'المسافة من 0 إلى 10 سم' },
    );
    final g = _num(gap) ?? 1.25, m = _multi;
    _drop([gap]);
    if (!ok || !mounted) return;
    docOp((p) {
      if (only && m != null) return columnsFor(p, m.$1, m.$2, n, g, line);
      for (final x in allSections(p)) {
        PageSetup.of(x).copyWith(columns: n, gap: g, line: line).write(x);
      }
    });
  }

  // ───────── المراجع ─────────

  /// صفحة كل كتلة بعد ترتيب المستند [b]، ثم يُبنى الفهرس، ويُعاد لأن الفهرس نفسه يزيح الصفحات.
  Future<void> makeToc({int levels = 3, String title = 'المحتويات', String? caption}) async {
    final before = _state(), at = caption == null ? 0 : _pos.block, rtl = doc!.rtlDefault;
    final out = await runWithProgress(context, 'جارٍ حساب الصفحات…', () async {
      try {
        var b = buildBytes();
        for (var k = 0; k < 2; k++) {
          final r = await wordLayout(b), pkg = DocxPkg(b);
          renumberCaptions(pkg);
          buildToc(pkg, at: at, levels: levels, title: title, caption: caption, rtl: rtl, pageOf: (i) => i < r.blockPages.length ? r.blockPages[i] : r.pages);
          b = pkg.save();
        }
        return (b, '');
      } catch (e) {
        return (Uint8List(0), friendlyError(e));
      }
    });
    if (out == null || !mounted) return;
    if (out.$1.isEmpty) return _snack(out.$2);
    _push(before);
    _clearFields();
    setState(() {
      doc = WordDoc.parse(out.$1);
      _pos = EdPos(at.clamp(0, blocks.length - 1));
      _multi = null;
      _readParts();
    });
  }

  Future<void> tocDialog() async {
    if (hasToc(doc!.pkg)) return makeToc(levels: _tocLevels);
    var levels = 3;
    final t = TextEditingController(text: doc!.rtlDefault ? 'المحتويات' : 'Contents');
    final ok = await _form(
      'جدول المحتويات',
      okText: 'إدراج',
      body: (set) => [
        const Text('يُبنى من الفقرات بأنماط «عنوان 1» و«عنوان 2» و«عنوان 3» مع أرقام صفحاتها، ويوضع في أول المستند.', style: TextStyle(fontSize: 13)),
        _field(t, 'عنوان الفهرس', key: 'wtoc_title'),
        _pick('المستويات', levels, const [(1, 'عنوان 1 فقط'), (2, 'حتى عنوان 2'), (3, 'حتى عنوان 3')], (v) => set(() => levels = v), key: 'wtoc_levels'),
      ],
      ok: () => null,
    );
    final title = t.text.trim();
    _drop([t]);
    if (ok && mounted) await makeToc(levels: levels, title: title);
  }

  int get _tocLevels {
    for (final b in blocks) {
      if (b is! EOpaque) continue;
      final m = RegExp(r'TOC .*?1-(\d)').firstMatch(elems(b.xml, 'instrText').map((e) => e.innerText).join());
      if (m != null) return int.parse(m[1]!);
    }
    return 3;
  }

  void _removeToc() {
    final i = blocks.indexWhere((b) => b is EOpaque && elems(b.xml, 'docPartGallery').any((g) => wAttr(g, 'val') == 'Table of Contents'));
    if (i < 0) return;
    snapshot();
    setState(() {
      blocks.removeAt(i);
      if (blocks.isEmpty) blocks.add(EPara.empty());
      _pos = EdPos(math.min(i, blocks.length - 1));
    });
    docOp((_) {});
  }

  Future<void> noteDialog({required bool end, WNote? edit}) async {
    if (edit == null && (current == null || currentCtrl == null)) return _snack('ضع المؤشر مكان الحاشية أولاً');
    final c = TextEditingController(text: edit?.text ?? '');
    final ok = await _form(end ? 'حاشية ختامية' : 'حاشية سفلية', body: (_) => [_field(c, 'نص الحاشية', key: 'wnote_text', lines: 3, autofocus: true)], ok: () => c.text.trim().isEmpty ? 'اكتب نص الحاشية' : null);
    final t = c.text.trim();
    _drop([c]);
    if (!ok || !mounted) return;
    if (edit != null) {
      docOp((p) => editNote(p, edit, t));
      return;
    }
    final run = addNote(doc!.pkg, t, end: end);
    insertSegs([RSeg(objChar, const RStyle(), obj: run)]);
  }

  Future<void> notesDialog() {
    List<WNote> list() => notesOf(DocxPkg(buildBytes()));
    return _listDialog(
      'الحواشي',
      () => [for (final n in list()) (n.text, n.end ? 'ختامية' : 'سفلية', null, () => noteDialog(end: n.end, edit: n), () => docOp((p) => editNote(p, n, null)))],
      'لا توجد حواشٍ في المستند',
    );
  }

  Future<void> captionDialog() async {
    final b = blocks[_pos.block], table = b is ETable;
    var label = table ? 'جدول' : 'شكل';
    final c = TextEditingController();
    final ok = await _form(
      'تسمية توضيحية',
      okText: 'إدراج',
      body: (set) => [_pick('النوع', label, const [('شكل', 'شكل'), ('جدول', 'جدول'), ('صورة', 'صورة'), ('مخطط', 'مخطط'), ('معادلة', 'معادلة')], (v) => set(() => label = v), key: 'wcap_label'), _field(c, 'النص بعد الرقم', key: 'wcap_text', autofocus: true)],
      ok: () => null,
    );
    final t = c.text;
    _drop([c]);
    if (!ok || !mounted) return;
    // تسمية الجدول فوقه، والشكل تحته كما هو المعتاد
    final at = table ? _pos.block : _insertAt, rtl = doc!.rtlDefault;
    docOp((p) {
      final kids = p.body.childElements.toList(), e = captionPara(label, 1, t, rtl);
      at >= kids.length ? p.body.children.insert(p.body.children.length - (kids.last.localName == 'sectPr' ? 1 : 0), e) : p.body.children.insert(p.body.children.indexOf(kids[at]), e);
      renumberCaptions(p);
    }, pos: EdPos(at));
  }

  // ───────── المراسلات ─────────

  Future<void> fieldDialog() async {
    if (current == null) return _snack('ضع المؤشر مكان الحقل أولاً');
    final c = TextEditingController();
    final ok = await _form(
      'حقل دمج',
      okText: 'إدراج',
      body: (set) => [
        const Text('اكتب اسم العمود كما هو في ملف الإكسل. عند الدمج يُستبدل بقيمة كل شخص.', style: TextStyle(fontSize: 13)),
        _field(c, 'اسم الحقل', key: 'wfield_name', autofocus: true),
        Wrap(spacing: 6, children: [for (final t in const ['الاسم', 'الرتبة', 'الرقم الإحصائي', 'التاريخ', 'القسم', 'المبلغ']) ActionChip(label: Text(t), onPressed: () => set(() => c.text = t))]),
      ],
      ok: () => c.text.trim().isEmpty || c.text.contains(RegExp('[{}]')) ? 'اكتب اسم الحقل بلا أقواس' : null,
    );
    final t = c.text.trim();
    _drop([c]);
    if (ok && mounted) insertSegs([RSeg('{{$t}}', styleAt(current!, currentCtrl?.range.$1 ?? 0))]);
  }

  List<String> get _fields => {for (final m in RegExp(r'\{\{\s*([^{}]+?)\s*\}\}').allMatches(wordToText(doc!))) m[1]!}.toList();

  Future<void> fieldsList() => _table('حقول الدمج', _fields.isEmpty ? [('لا توجد حقول', 'أضفها من «إدراج حقل دمج»')] : [for (final (i, f) in _fields.indexed) ('${i + 1}', f)]);

  Future<void> startMerge() async {
    if (_fields.isEmpty) return _snack('أضف حقول الدمج أولاً، مثل {{الاسم}}');
    await save();
    final f = _saved;
    if (f != null && mounted) await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => FillScreen(template: f)));
  }

  // ───────── المراجعة ─────────

  Future<void> proof() async {
    final r = await proofreadDocx(context, buildBytes());
    if (r == null || !mounted) return;
    final b = r.$1;
    if (docOp((p) {
      p.parts
        ..clear()
        ..addAll(DocxPkg(b).parts);
      p.forget();
    })) {
      _snack('طُبّق ${showNumber(countAr(r.$2, one: 'تصحيح واحد', two: 'تصحيحان', few: 'تصحيحات', many: 'تصحيحاً'))}');
    }
  }

  Future<void> countDialog() async {
    final all = countWords(blocks), p = current, c = currentCtrl;
    final (a, b) = c?.range ?? (0, 0);
    final sel = _multi != null ? countWords(blocks.sublist(_multi!.$1, _multi!.$2 + 1)) : (p != null && b > a ? countWords([EPara(sliceSegs(p, a, b), const PStyle())]) : null);
    if (_laidOut != _version) await _layoutNow();
    if (!mounted) return;
    String two(int x, int? y) => y == null ? '$x' : '$x (المحدد: $y)';
    await _table('عدد الكلمات', [
      ('الصفحات', _pages == 0 ? '—' : '$_pages'), ('الكلمات', two(all.words, sel?.words)), ('الحروف بلا فراغات', two(all.solid, sel?.solid)), //
      ('الحروف مع الفراغات', two(all.chars, sel?.chars)), ('الفقرات', two(all.paras, sel?.paras)), ('الجداول', '${blocks.whereType<ETable>().length}'),
    ]);
  }

  Future<void> commentDialog({WComment? edit}) async {
    final p = current, c0 = currentCtrl;
    if (edit == null && (p == null || c0 == null)) return _snack('ضع المؤشر في النص الذي تعلّق عليه');
    final c = TextEditingController(text: edit?.text ?? ''), who = TextEditingController(text: edit?.author ?? _author ?? author);
    final ok = await _form(
      edit == null ? 'تعليق جديد' : 'تعديل التعليق',
      body: (_) => [_field(c, 'التعليق', key: 'wcom_text', lines: 3, autofocus: true), if (edit == null) _field(who, 'الاسم', key: 'wcom_who')],
      ok: () => c.text.trim().isEmpty ? 'اكتب التعليق' : (who.text.trim().isEmpty ? 'اكتب الاسم' : null),
    );
    final t = c.text.trim(), n = who.text.trim();
    _drop([c, who]);
    if (!ok || !mounted) return;
    _author = n;
    if (edit != null) {
      docOp((q) => editComment(q, edit.id, t));
      return;
    }
    var (a, b) = c0!.range;
    if (a == b) (a, b) = (0, p!.text.length);
    // التعليق يحيط بالنص المحدد: الفقرة تُبنى بعلاماته في مواضعها
    final before = _state();
    final (start, end) = addComment(doc!.pkg, n, t);
    final el = doc!.paraEl(p!, marks: a == b ? {a: [start, ...end]} : {a: [start], b: end});
    final q = WordDoc.readPara(el);
    _push(before);
    setState(() {
      final fresh = EPara(q.segs, p.p, orig: el, basePr: child(el, 'pPr'), baseP: p.p);
      _swapPara(p, fresh);
    });
    docOp((_) {});
    _undo.removeLast();
    _snack('أُضيف التعليق. يظهر في «عرض التعليقات» وعند الفتح بوورد');
  }

  /// يضع فقرة مكان أخرى في موقعها نفسه.
  void _swapPara(EPara old, EPara now) {
    final at = _posOf(old);
    if (at == null) return;
    switch (blocks[at.block]) {
      case EPara():
        blocks[at.block] = now;
      case final ETextBox b:
        b
          ..para = now
          ..dirty = true;
      case final ETable t:
        [for (final r in t.rows) ...r][at.cell].paras[at.para] = now;
        t.dirty = true;
      default:
    }
  }

  Future<void> commentsList() {
    List<WComment> list() => commentsOf(DocxPkg(buildBytes()));
    return _listDialog(
      'التعليقات',
      () => [for (final c in list()) (c.text, '${c.author}${c.date.isEmpty ? '' : ' — ${showNumber(c.date)}'}${c.about.trim().isEmpty ? '' : '\n«${c.about}»'}', () => _goBlock(c.block), () => commentDialog(edit: c), () => docOp((p) => editComment(p, c.id, null)))],
      'لا توجد تعليقات في المستند',
      actions: (ctx) => [
        if (list().length > 1)
          TextButton(
              key: const Key('wcom_clear'),
              onPressed: () {
                Navigator.pop(ctx);
                docOp((p) => editComment(p, null, null));
              },
              child: const Text('حذف الكل')),
      ],
    );
  }

  void toggleTracking() {
    if (_trackBase == null) {
      setState(() => _trackBase = buildBytes());
      return _snack('كل تغيير من الآن يُحفظ كتعديل متعقّب يظهر لمن يفتح الملف بوورد');
    }
    // الإيقاف يثبّت ما تغيّر كتعديلات متعقّبة داخل المستند
    final b = finalBytes();
    if (docOp((p) {
      p.parts
        ..clear()
        ..addAll(DocxPkg(b).parts);
      p.forget();
      setTracking(p, false);
    })) {
      setState(() => _trackBase = null);
    }
  }

  Future<void> revisionsList() {
    List<WRevision> list() => revisionsOf(DocxPkg(finalBytes()));
    return _listDialog(
      'التغييرات المتعقّبة',
      () => [for (final r in list().take(400)) ('${switch (r.kind) { 'ins' => 'إضافة', 'del' => 'حذف', _ => 'تنسيق' }}${r.text.trim().isEmpty ? '' : ': ${r.text.trim()}'}', '${r.author}${r.date.isEmpty ? '' : ' — ${showNumber(r.date)}'}', () => _goBlock(r.block), null, null)],
      'لا توجد تغييرات متعقّبة',
    );
  }

  void settle(bool accept) {
    final b = finalBytes(), n = revisionsOf(DocxPkg(b)).length;
    if (n == 0) return _snack('لا توجد تغييرات متعقّبة');
    if (docOp((p) {
      p.parts
        ..clear()
        ..addAll(DocxPkg(b).parts);
      p.forget();
      settleRevisions(p, accept: accept);
    })) {
      if (_trackBase != null) setState(() => _trackBase = buildBytes());
      _snack('${accept ? 'قُبل' : 'رُفض'} ${showNumber(countAr(n, one: 'تغيير واحد', two: 'تغييران', few: 'تغييرات', many: 'تغييراً'))}');
    }
  }

  // ───────── الملف والعرض ─────────

  Future<void> saveAsDialog() async {
    final n = TextEditingController(text: baseName(name));
    var ext = 'docx';
    const kinds = [('docx', 'مستند وورد (docx)'), ('dotx', 'قالب وورد (dotx)'), ('pdf', 'PDF بصفحاته كما تُطبع'), ('html', 'صفحة ويب HTML'), ('rtf', 'نص منسّق RTF'), ('txt', 'نص عادي')];
    final ok = await _form(
      'حفظ باسم',
      okText: 'حفظ',
      body: (set) => [
        _field(n, 'اسم الملف', key: 'wsaveas_name'),
        for (final (v, t) in kinds) RadioListTile<String>(key: Key('wsaveas_$v'), dense: true, contentPadding: EdgeInsets.zero, value: v, groupValue: ext, title: Text(t), onChanged: (x) => set(() => ext = x!)),
      ],
      ok: () => n.text.trim().isEmpty ? 'اكتب اسم الملف' : null,
    );
    final title = n.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').trim();
    _drop([n]);
    if (ok && mounted) await _export(ext, title);
  }

  Future<void> _export(String ext, String title) async {
    try {
      final b = await runWithProgress(context, 'جارٍ الحفظ…', () => exportAs(ext, title));
      if (b == null || !mounted) return;
      final out = await deliverOutputs(context, [('$title.$ext', b)], op: 'حفظ بصيغة ${ext.toUpperCase()}');
      // حفظ باسم جديد بصيغة وورد: التحرير يستمر على الملف الجديد
      if (ext == 'docx' && out.isNotEmpty && mounted) {
        setState(() {
          _saved = out.first;
          name = out.first.name;
          _changed = false;
        });
      }
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: ${friendlyError(e)}');
    }
  }

  Future<void> infoDialog() async {
    final b = buildBytes(), was = propsOf(DocxPkg(b)), n = countWords(blocks);
    const labels = [('title', 'العنوان'), ('creator', 'الكاتب'), ('subject', 'الموضوع'), ('keywords', 'كلمات مفتاحية'), ('description', 'ملاحظات')];
    final c = {for (final (k, _) in labels) k: TextEditingController(text: was[k])};
    final ok = await _form(
      'خصائص المستند',
      okText: 'حفظ الخصائص',
      body: (_) => [
        for (final (k, t) in labels) _field(c[k]!, t, key: 'wprop_$k'),
        const SizedBox(height: 6),
        Text('الحجم: ${formatSize(b.length)}   الكلمات: ${showNumber('${n.words}')}   الفقرات: ${showNumber('${n.paras}')}${_pages > 0 ? '   الصفحات: ${showNumber('$_pages')}' : ''}'),
        if (was['created']!.isNotEmpty) Text('أُنشئ: ${showNumber(was['created']!.split('T').first)}'),
      ],
      ok: () => null,
    );
    final v = {for (final e in c.entries) e.key: e.value.text.trim()};
    _drop(c.values.toList());
    if (ok && mounted && v.entries.any((e) => e.value != was[e.key])) docOp((p) => setProps(p, v));
  }

  /// المستند بصفحاته الحقيقية كما يُطبع ويُحفظ PDF.
  Future<void> previewPages() async {
    final f = await runWithProgress(context, 'جارٍ تجهيز الصفحات…', () async {
      final r = await wordLayout(buildBytes());
      final out = File('${Directory.systemTemp.path}${Platform.pathSeparator}nexa_pages_${DateTime.now().millisecondsSinceEpoch}.pdf');
      await out.writeAsBytes(r.pdf);
      return out;
    });
    if (f == null || !mounted) return;
    final page = _pos.block < _blockPages.length && _laidOut == _version ? _blockPages[_pos.block] - 1 : 0;
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => Scaffold(appBar: AppBar(title: Text(prettyName(name))), body: PdfFileView(path: f.path, name: '${baseName(name)}.pdf', initialPage: page))));
    try {
      await f.delete();
    } catch (_) {
      // العارض قد يكون ما زال يغلقه: يُنظَّف مع الملفات المؤقتة
    }
  }

  // ───────── الصور ─────────

  Future<Uint8List?> _pickPicture() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null || !mounted) return null;
    final data = await compute(preparePicture, await x.readAsBytes());
    if (data == null && mounted) _snack('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.');
    return data;
  }

  Future<void> replacePicture() async {
    final b = blocks[_pos.block];
    if (b is! EImage) return;
    try {
      final d = await _pickPicture();
      if (d == null || !mounted) return;
      snapshot();
      setState(() => blocks[_pos.block] = EImage(d, widthCm: b.widthCm, align: b.align, alt: b.alt)..dirty = true);
    } catch (e) {
      if (mounted) _snack('تعذّر استبدال الصورة: ${friendlyError(e)}');
    }
  }

  Future<void> rotatePicture() async {
    final i = _pos.block, b = blocks[i];
    if (b is! EImage) return;
    final d = await compute(_rotated, b.png);
    if (d == null || !mounted || !identical(blocks[i], b)) return;
    snapshot();
    setState(() => blocks[i] = EImage(d, widthCm: b.widthCm, align: b.align, alt: b.alt)..dirty = true);
  }

  Future<void> imageDialog() async {
    final b = blocks[_pos.block];
    if (b is! EImage) return;
    final w = _nc(b.widthCm), alt = TextEditingController(text: b.alt);
    final ok = await _form(
      'مقاس الصورة ووصفها',
      body: (_) => [_field(w, 'العرض (سم)، والارتفاع يتبعه بنفس النسبة', key: 'wimg_w', number: true, ltr: true), _field(alt, 'النص البديل (وصف الصورة لقارئ الشاشة)', key: 'wimg_alt', lines: 2)],
      ok: () => switch (_num(w)) { final v? when v >= 0.5 && v <= 55 => null, _ => 'العرض من 0.5 إلى 55 سم' },
    );
    final v = _num(w), t = alt.text.trim();
    _drop([w, alt]);
    if (!ok || !mounted || v == null) return;
    snapshot();
    setState(() => b
      ..widthCm = v
      ..alt = t
      ..dirty = true);
  }

  void moveBlock(int d) {
    final i = _pos.block, j = i + d;
    if (j < 0 || j >= blocks.length) return;
    snapshot();
    setState(() {
      final b = blocks.removeAt(i);
      blocks.insert(j, b);
      _pos = EdPos(j, cell: _pos.cell, para: _pos.para);
    });
  }

  // ───────── الجداول ─────────

  XmlElement _tcAt(XmlElement t, int r, int c) => tableRows(t)[r].childElements.where((e) => e.localName == 'tc').elementAt(c);

  /// تنسيق جدول المؤشر على ملفه مباشرة، والمؤشر يبقى في خليته.
  void _tableXml(void Function(XmlElement t, int r, int c) f) {
    final x = _cell, at = _pos;
    if (x == null) return;
    if (docOp((p) => f(p.body.childElements.elementAt(at.block), x.$2, x.$3), pos: at)) {
      if (current case final p?) _focusPara(p, p.text.length);
    }
  }

  void mergeCell({required bool down}) {
    final x = _cell;
    if (x == null) return;
    final e = mergeProblem(x.$1, x.$2, x.$3, down: down);
    if (e != null) return _snack(e);
    tableOp((t, r, g) => tableMerge(t, r, cellAtGrid(t.rows[r], g)!.$1, down: down));
  }

  Future<void> splitCell() async {
    final x = _cell;
    if (x == null) return;
    final cell = x.$1.rows[x.$2][x.$3];
    if (cell.span > 1 || cell.vMerge != null) return tableOp((t, r, g) => tableUnmerge(t, r, cellAtGrid(t.rows[r], g)!.$1));
    var n = 2;
    final ok = await _form('تقسيم الخلية', body: (set) => [_pick('عدد الأعمدة', n, [for (var i = 2; i <= 6; i++) (i, showNumber('$i'))], (v) => set(() => n = v), key: 'wsplit_n')], ok: () => null);
    if (ok && mounted) tableOp((t, r, g) => tableSplit(t, r, cellAtGrid(t.rows[r], g)!.$1, n));
  }

  Future<void> tableBorderDialog() async {
    var kind = 'all', style = 'single', w = 0.5, color = '000000';
    final ok = await _form(
      'حدود الجدول',
      body: (set) => [
        _pick('الحدود', kind, const [('all', 'كل الحدود'), ('outer', 'الخارجية فقط'), ('inner', 'الداخلية فقط'), ('horizontal', 'خطوط أفقية'), ('none', 'بلا حدود'), ('cell', 'هذه الخلية: كل الجهات'), ('cell_bottom', 'هذه الخلية: تحتها'), ('cell_top', 'هذه الخلية: فوقها'), ('cell_none', 'هذه الخلية: بلا حدود')], (v) => set(() => kind = v), key: 'wtb_kind'),
        if (!kind.endsWith('none')) ...[_pick('الخط', style, _lineStyles, (v) => set(() => style = v), key: 'wtb_style'), _pick('السُمك', w, _lineWidths, (v) => set(() => w = v), key: 'wtb_width'), _colorRow('اللون', color, (v) => set(() => color = v ?? '000000'), allowNone: false)],
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    final sz = (w * 8).round();
    _tableXml((t, r, c) => kind.startsWith('cell')
        ? cellBorders(_tcAt(t, r, c), switch (kind) { 'cell_bottom' => {'bottom'}, 'cell_top' => {'top'}, _ => {'top', 'left', 'bottom', 'right'} }, style: kind == 'cell_none' ? 'nil' : style, sz: sz, color: color)
        : tableBorders(t, kind, style: style, sz: sz, color: color));
  }

  void tableFitCommand(String v) {
    final room = _textTw;
    _tableXml((t, r, c) {
      final n = child(t, 'tblGrid')?.childElements.length ?? 0;
      if (v == 'equal' && n > 0) return columnWidthsOf(t, List.filled(n, room ~/ n));
      tableFit(t, fit: v);
    });
  }

  Future<void> tableSizeDialog() async {
    final x = _cell;
    if (x == null) return;
    final t = x.$1, g = gridStart(t.rows[x.$2], x.$3), ws = t.widths.length == t.cols ? t.widths : List.filled(t.cols, _textTw ~/ t.cols);
    final tr = t.orig == null ? null : tableRows(t.orig!).elementAtOrNull(x.$2), trPr = tr == null ? null : child(tr, 'trPr'), th = trPr == null ? null : child(trPr, 'trHeight');
    final w = _nc(ws[g] / twPerCm), h = _nc((double.tryParse(th == null ? '' : wAttr(th, 'val') ?? '') ?? 0) / twPerCm);
    var all = false;
    final ok = await _form(
      'عرض العمود وارتفاع الصف',
      body: (set) => [_field(w, 'عرض العمود (سم)', key: 'wts_w', number: true, ltr: true), _field(h, 'ارتفاع الصف (سم)، و0 حسب المحتوى', key: 'wts_h', number: true, ltr: true), _switch('wts_all', 'الارتفاع لكل الصفوف', all, (v) => set(() => all = v))],
      ok: () => (_num(w) ?? 0) < 0.3 || (_num(w) ?? 99) > 50 ? 'العرض من 0.3 إلى 50 سم' : ((_num(h) ?? -1) < 0 || _num(h)! > 25 ? 'الارتفاع من 0 إلى 25 سم' : null),
    );
    final wv = _num(w), hv = _num(h);
    _drop([w, h]);
    if (!ok || !mounted || wv == null || hv == null) return;
    _tableXml((t, r, c) {
      columnWidthsOf(t, [for (final (i, x) in ws.indexed) i == g ? (wv * twPerCm).round() : x]);
      for (final tr in all ? tableRows(t) : [tableRows(t)[r]]) {
        rowHeight(tr, hv);
      }
    });
  }

  Future<void> tablePropsDialog() async {
    final x = _cell;
    if (x == null) return;
    final o = DocxPkg(buildBytes()).body.childElements.elementAt(_pos.block), pr = child(o, 'tblPr'), jc = pr == null ? null : child(pr, 'jc');
    var align = switch (jc == null ? null : wAttr(jc, 'val')) { 'center' => 'center', 'right' || 'end' => 'end', _ => 'start' }, rtl = x.$1.rtl, head = headerRowsOf(o), whole = tableRows(o).every((r) => elems(r, 'cantSplit').isNotEmpty);
    final ok = await _form(
      'خصائص الجدول',
      body: (set) => [
        _pick('مكان الجدول في الصفحة', align, const [('start', 'جهة البداية'), ('center', 'الوسط'), ('end', 'جهة النهاية')], (v) => set(() => align = v), key: 'wtp_align'),
        _pick('اتجاه الجدول', rtl, const [(true, 'العمود الأول على اليمين'), (false, 'العمود الأول على اليسار')], (v) => set(() => rtl = v), key: 'wtp_dir'),
        _pick('صفوف العنوان التي تتكرر أعلى كل صفحة', head.clamp(0, 3), [(0, 'بلا تكرار'), (1, 'الصف الأول'), (2, 'أول صفين'), (3, 'أول 3 صفوف')], (v) => set(() => head = v), key: 'wtp_head'),
        _switch('wtp_whole', 'لا ينقسم الصف الواحد على صفحتين', whole, (v) => set(() => whole = v)),
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    _tableXml((t, r, c) {
      tableFit(t, align: align, rtl: rtl);
      headerRows(t, math.min(head, tableRows(t).length));
      rowsWhole(t, whole);
    });
  }

  Future<void> sortDialog() async {
    final x = _cell;
    if (x == null) {
      if (_multi == null) return _snack('حدّد الفقرات أولاً: «تحديد» ثم «تحديد عدة فقرات»، أو ضع المؤشر داخل جدول');
      final m = _multi!, part = blocks.sublist(m.$1, m.$2 + 1);
      if (part.any((b) => b is! EPara)) return _snack('الفرز للفقرات فقط: التحديد فيه جدول أو صورة');
      var desc = false;
      final ok = await _form('فرز الفقرات', body: (set) => [_pick('الترتيب', desc, const [(false, 'تصاعدي'), (true, 'تنازلي')], (v) => set(() => desc = v), key: 'wsort_dir')], ok: () => null);
      if (!ok || !mounted) return;
      snapshot();
      final l = part.cast<EPara>().toList();
      stableSort(l, (a, b) => compareCells(a.text, b.text) * (desc ? -1 : 1));
      setState(() => blocks.replaceRange(m.$1, m.$2 + 1, l));
      return;
    }
    final t = x.$1;
    if (t.rows.any((r) => r.any((c) => c.vMerge != null || c.span > 1))) return _snack('لا يمكن فرز جدول فيه خلايا مدمجة. ألغِ الدمج أولاً');
    var col = x.$3, desc = false, header = t.rows.length > 1;
    String cell(int r, int c) => c < t.rows[r].length ? t.rows[r][c].paras.map((p) => p.text).join(' ').trim() : '';
    final ok = await _form(
      'فرز الجدول',
      body: (set) => [
        _pick('حسب العمود', col, [for (var i = 0; i < t.cols; i++) (i, cell(0, i).isEmpty ? 'العمود ${showNumber('${i + 1}')}' : cell(0, i))], (v) => set(() => col = v), key: 'wsort_col'),
        _pick('الترتيب', desc, const [(false, 'تصاعدي'), (true, 'تنازلي')], (v) => set(() => desc = v), key: 'wsort_dir'),
        _switch('wsort_head', 'الصف الأول عناوين', header, (v) => set(() => header = v)),
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    tableOp((t, r, g) {
      final from = header ? 1 : 0, rows = t.rows.sublist(from);
      String v(List<ECell> r) => col < r.length ? r[col].paras.map((p) => p.text).join(' ').trim() : '';
      stableSort(rows, (a, b) {
        // الفارغ آخراً دائماً
        if (v(a).isEmpty || v(b).isEmpty) return v(a).isEmpty == v(b).isEmpty ? 0 : (v(a).isEmpty ? 1 : -1);
        return compareCells(v(a), v(b)) * (desc ? -1 : 1);
      });
      t.rows.replaceRange(from, t.rows.length, rows);
      t
        ..structural = true
        ..dirty = true;
    });
  }

  /// مجموع الأرقام فوق الخلية (أو يمينها إذا لا أرقام فوقها) كحقل يحدّثه وورد.
  void cellFormula(String f) {
    final x = _cell, p = current;
    if (x == null || p == null) return;
    final t = x.$1, g = gridStart(t.rows[x.$2], x.$3);
    double? number(ECell c) => double.tryParse(westernDigits(c.paras.map((p) => p.text).join().trim()).replaceAll(RegExp(r'[,٬\s]'), ''));
    final up = <double>[], side = <double>[];
    for (var r = x.$2 - 1; r >= 0; r--) {
      final c = cellAtGrid(t.rows[r], g), v = c == null ? null : number(t.rows[r][c.$1]);
      if (v == null) break;
      up.add(v);
    }
    for (var c = x.$3 - 1; c >= 0; c--) {
      final v = number(t.rows[x.$2][c]);
      if (v == null) break;
      side.add(v);
    }
    final nums = up.isNotEmpty ? up : side;
    if (nums.isEmpty) return _snack('لا توجد أرقام فوق هذه الخلية أو قبلها');
    final sum = nums.fold(0.0, (a, b) => a + b), text = sum % 1 == 0 ? '${sum.round()}' : double.parse(sum.toStringAsFixed(4)).toString(), st = styleAt(p, 0);
    snapshot();
    p
      ..segs = [RSeg(objChar, st, obj: WordDoc.parseEl('<w:fldSimple w:instr=" =$f(${up.isNotEmpty ? 'ABOVE' : 'LEFT'}) ">${WordDoc.runXml(text, st)}</w:fldSimple>'))]
      ..dirty = true;
    _markContainer(_pos);
    ctrl(p).sync();
    setState(() {});
  }

  void tableToText() {
    final b = blocks[_pos.block];
    if (b is! ETable) return;
    snapshot();
    final i = _pos.block;
    setState(() {
      blocks.replaceRange(i, i + 1, [
        for (final r in b.rows)
          EPara(mergeSegs([
            for (final (k, c) in r.indexed) ...[if (k > 0) RSeg('\t', const RStyle()), for (final p in c.paras) for (final s in p.segs) s.copy()],
          ]), PStyle(rtl: b.rtl))
            ..dirty = true,
      ]);
      _pos = EdPos(i);
    });
    if (current case final p?) _focusPara(p, 0);
  }

  // ───────── لوحة المفاتيح بين الفقرات ─────────

  /// الأسهم تعبر من فقرة إلى التي بعدها، وDelete في آخر الفقرة يدمج التالية، وShift مع الأسهم يمدّ التحديد.
  KeyEventResult _paraKey(EPara p, EdPos pos, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, hw = HardwareKeyboard.instance, c = _ctrls[p], ctx = _focus[p]?.context;
    if (c == null || ctx == null || hw.isAltPressed) return KeyEventResult.ignored;
    final up = k == LogicalKeyboardKey.arrowUp, down = k == LogicalKeyboardKey.arrowDown;
    if (hw.isShiftPressed && (up || down) && pos.cell < 0) {
      final m = _multi, edge = _edge(ctx, c, up);
      if (m == null && !edge) return KeyEventResult.ignored;
      final to = m == null ? pos.block : (m.$1 == pos.block ? m.$2 : m.$1);
      extendTo((m == null ? pos.block : to) + (up ? -1 : 1) < 0 ? 0 : math.min(blocks.length - 1, (m == null ? pos.block : to) + (up ? -1 : 1)));
      return KeyEventResult.handled;
    }
    if (hw.isShiftPressed || hw.isControlPressed) return KeyEventResult.ignored;
    if ((up || down) && _edge(ctx, c, up)) return _jump(p, pos, up ? -1 : 1, toEnd: up) ? KeyEventResult.handled : KeyEventResult.ignored;
    final (a, b) = c.range;
    final left = k == LogicalKeyboardKey.arrowLeft, right = k == LogicalKeyboardKey.arrowRight;
    if (a == b && (left || right)) {
      final fwd = _rtlNow ? left : right;
      if (fwd && a == p.text.length) return _jump(p, pos, 1, toEnd: false) ? KeyEventResult.handled : KeyEventResult.ignored;
      if (!fwd && a == 0) return _jump(p, pos, -1, toEnd: true) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.delete && a == b && a == p.text.length && pos.cell < 0 && pos.block + 1 < blocks.length) {
      final n = blocks[pos.block + 1];
      if (n is EPara && !_isPageBreak(n)) {
        _onJoinPrev(ctrl(n));
        return KeyEventResult.handled;
      }
      if (n is EPara) {
        snapshot();
        setState(() => blocks.removeAt(pos.block + 1));
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// المؤشر في أول سطر من الفقرة ([up]) أو آخر سطر.
  bool _edge(BuildContext ctx, RichParaController c, bool up) {
    final r = ctx.findAncestorStateOfType<EditableTextState>()?.renderEditable, s = c.selection;
    if (r == null || !s.isValid) return false;
    final line = r.getLineAtOffset(TextPosition(offset: s.extentOffset, affinity: s.affinity));
    return up ? line.start <= 0 : line.end >= c.text.length;
  }

  bool _jump(EPara p, EdPos pos, int d, {required bool toEnd}) {
    EPara? q;
    final b = blocks[pos.block];
    if (b is ETable) {
      // داخل الجدول: الفقرة التالية في الخلية، ثم نفس العمود في الصف التالي، ثم خارج الجدول
      final x = _cell;
      if (x == null) return false;
      final cell = b.rows[x.$2][x.$3], j = pos.para + d, g = gridStart(b.rows[x.$2], x.$3);
      if (j >= 0 && j < cell.paras.length) {
        q = cell.paras[j];
      } else if (x.$2 + d >= 0 && x.$2 + d < b.rows.length) {
        final n = cellAtGrid(b.rows[x.$2 + d], g);
        if (n != null) q = d > 0 ? b.rows[x.$2 + d][n.$1].paras.first : b.rows[x.$2 + d][n.$1].paras.last;
      }
    }
    for (var i = pos.block + d; q == null && i >= 0 && i < blocks.length; i += d) {
      q = switch (blocks[i]) { final EPara x when !_isPageBreak(x) => x, final ETextBox x => x.para, final ETable t => d > 0 ? t.rows.first.first.paras.first : t.rows.last.first.paras.last, _ => null };
    }
    if (q == null) return false;
    _focusPara(q, toEnd ? q.text.length : 0);
    return true;
  }
}

Uint8List? _rotated(Uint8List b) {
  final im = img.decodeImage(b);
  if (im == null) return null;
  final r = img.copyRotate(im, angle: 90);
  return r.hasAlpha ? img.encodePng(r) : img.encodeJpg(r, quality: 92);
}
