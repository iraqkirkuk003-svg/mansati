// ignore_for_file: invalid_use_of_protected_member
part of 'excel_editor_screen.dart';

/// نوافذ أوامر محرر إكسل.
extension _Dialogs on ExcelEditorScreenState {
  /// نافذة بأزرار «إلغاء» و«موافق». [ok] ترجع نص خطأ يظهر في النافذة، أو null فتُغلق.
  Future<bool> _form(String title, {required List<Widget> Function(StateSetter set) body, required String? Function() ok, String okText = 'موافق', String okKey = 'xdlg_ok', double width = 420, List<Widget> extra = const []}) async {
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
                if (err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err!, key: const Key('xdlg_err'), style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
              ]),
            ),
          ),
          actions: [
            ...extra,
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              key: Key(okKey),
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

  Widget _field(TextEditingController c, String label, {String? key, String? hint, bool number = false, bool ltr = false, ValueChanged<String>? onChanged, int lines = 1, bool autofocus = false, bool secret = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
          key: key == null ? null : Key(key),
          controller: c,
          autofocus: autofocus,
          obscureText: secret,
          maxLines: lines,
          textDirection: ltr ? TextDirection.ltr : null,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
          decoration: InputDecoration(isDense: true, labelText: label, hintText: hint),
          onChanged: onChanged,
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

  double? _num(TextEditingController c) => double.tryParse(westernDigits(c.text.trim()).replaceAll('،', '').replaceAll(',', ''));

  void _drop(List<TextEditingController> l) => l.forEach(disposeSoon);

  // ───────── الملف ─────────

  Future<void> saveAsDialog() async {
    final n = TextEditingController(text: baseName(name));
    var ext = 'xlsx';
    const kinds = [('xlsx', 'مصنف إكسل (xlsx)'), ('xltx', 'قالب إكسل (xltx)'), ('pdf', 'PDF بشكل الورقة'), ('csv', 'CSV — الورقة الحالية'), ('txt', 'نص مفصول بجدولة — الورقة الحالية'), ('html', 'صفحة ويب HTML — الورقة الحالية'), ('docx', 'وورد — جدول لكل ورقة')];
    final ok = await _form(
      'حفظ باسم',
      okText: 'حفظ',
      okKey: 'xsaveas_ok',
      body: (set) => [
        _field(n, 'اسم الملف', key: 'xsaveas_name'),
        const SizedBox(height: 4),
        for (final (v, t) in kinds) RadioListTile<String>(key: Key('xsaveas_$v'), dense: true, contentPadding: EdgeInsets.zero, value: v, groupValue: ext, title: Text(t), onChanged: (x) => set(() => ext = x!)),
      ],
      ok: () => n.text.trim().isEmpty ? 'اكتب اسم الملف' : null,
    );
    final title = n.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').trim();
    _drop([n]);
    if (ok && mounted) await _export(ext, title);
  }

  Future<void> _export(String ext, String title) async {
    try {
      _commit();
      final files = await runWithProgress(context, 'جارٍ الحفظ…', () => exportAs(ext, title));
      if (files == null || !mounted) return;
      final saved = await deliverOutputs(context, files, op: 'حفظ بصيغة ${ext.toUpperCase()}');
      // حفظ باسم جديد بصيغة إكسل: التحرير يستمر على الملف الجديد
      if (ext == 'xlsx' && saved.isNotEmpty && mounted) {
        setState(() {
          _saved = saved.first;
          name = saved.first.name;
          _changed = false;
        });
      }
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: ${friendlyError(e)}');
    }
  }

  Future<void> infoDialog() async {
    var cells = 0, formulas = 0, errors = 0, comments = 0;
    for (var i = 0; i < pkg.sheets.length; i++) {
      if (pkg.xml(pkg.sheets[i].path) == null) continue;
      final s = i == sheetIndex ? sheet : pkg.sheet(i);
      comments += commentsOf(s).length;
      for (final r in s.rows.values) {
        for (final c in r.cells.values) {
          if (!c.isBlank) cells++;
          if (c.formula != null) formulas++;
          if (c.kind == XKind.err) errors++;
        }
      }
    }
    final charts = pkg.parts.keys.where((k) => k.startsWith('xl/charts/chart')).length, images = pkg.parts.keys.where((k) => k.startsWith('xl/media/')).length;
    await _table('معلومات الملف', [
      ('الاسم', prettyName(name)), ('الحجم', formatSize(_bytes().length)), ('الأوراق', '${pkg.sheets.length}'), ('الورقة الحالية', sheet.name), ('آخر خلية فيها بيانات', a1(math.max(0, sheet.maxRow), math.max(0, sheet.maxCol))), //
      ('خلايا فيها بيانات', '$cells'), ('الصيغ', '$formulas'), ('الأخطاء', '$errors'), ('التعليقات', '$comments'), ('الرسوم البيانية', '$charts'), ('الصور', '$images'),
    ]);
  }

  Future<void> _table(String title, List<(String, String)> rows) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (k, v) in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 4, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700))), Expanded(flex: 5, child: SelectableText(showNumber(v), key: Key('xinfo_$k')))]),
                  ),
              ]),
            ),
          ),
          actions: [FilledButton(key: const Key('xinfo_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
        ),
      );

  // ───────── التنقل والأوراق ─────────

  Future<void> goToDialog() async {
    final c = TextEditingController();
    (int, int, int, int)? to;
    int? at;
    final names = workbookNames(pkg);
    bool parse(String t) {
      var x = t.trim().replaceAll(r'$', '');
      at = sheetIndex;
      if (names.entries.where((e) => e.key.toLowerCase() == x.toLowerCase()).firstOrNull case final n?) x = n.value.replaceAll(r'$', '');
      final bang = x.lastIndexOf('!');
      if (bang > 0) {
        var s = x.substring(0, bang);
        if (s.startsWith("'") && s.endsWith("'")) s = s.substring(1, s.length - 1).replaceAll("''", "'");
        at = pkg.sheets.indexWhere((e) => e.name.toLowerCase() == s.toLowerCase());
        x = x.substring(bang + 1);
      }
      to = parseRange(x.toUpperCase());
      return to != null && at! >= 0;
    }

    final ok = await _form(
      'الانتقال إلى',
      okText: 'انتقال',
      body: (set) => [
        _field(c, 'خلية أو نطاق أو اسم', key: 'xgoto_field', hint: 'مثل B25 أو A1:D20', ltr: true, autofocus: true),
        if (names.isNotEmpty) Wrap(spacing: 6, children: [for (final n in names.keys.take(20)) ActionChip(label: Text(n), onPressed: () => set(() => c.text = n))]),
      ],
      ok: () => parse(c.text) ? null : 'اكتب عنواناً مثل B25 أو A1:D20',
    );
    _drop([c]);
    if (!ok || !mounted) return;
    if (at != sheetIndex) openSheet(at!);
    _commit();
    final r = to!;
    setState(() {
      ar = r.$1;
      ac = r.$2;
      br = r.$3;
      bc = r.$4;
      if (ar >= layout.rows || ac >= layout.cols) _growView(ar, ac);
      _syncFormula();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show(ar, ac);
    });
  }

  /// خلية أبعد من الجدول المرسوم: تُضاف خلية فارغة منسّقة هناك حتى يمتد الجدول إليها.
  void _growView(int r, int c) {
    if (sheet.cell(r, c) == null) sheet.set(r, c, XCell(XKind.empty, ''));
    _layout = null;
  }

  Future<void> sheetMenu(int i) async {
    final n = pkg.sheets[i].name;
    if (i != sheetIndex) openSheet(i);
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('الورقة «$n»', style: Theme.of(ctx).textTheme.titleMedium),
            for (final (k, icon, t, on) in [
              ('rename', Icons.drive_file_rename_outline_rounded, 'إعادة التسمية', true),
              ('add', Icons.add_rounded, 'ورقة جديدة بعدها', true),
              ('copy', Icons.copy_all_rounded, 'نسخ الورقة', true),
              ('right', Icons.arrow_forward_rounded, 'نقل لليمين', i > 0),
              ('left', Icons.arrow_back_rounded, 'نقل لليسار', i < pkg.sheets.length - 1),
              ('color', Icons.palette_outlined, 'لون التبويب', true),
              ('hide', Icons.visibility_off_rounded, 'إخفاء', pkg.sheets.length > 1),
              ('delete', Icons.delete_outline_rounded, 'حذف', pkg.sheets.length > 1),
            ])
              ListTile(key: Key('xsm_$k'), dense: true, enabled: on, leading: k == 'delete' && on ? DangerIcon(icon) : Icon(icon), title: k == 'delete' && on ? DangerText(t) : Text(t), onTap: () => Navigator.pop(ctx, k)),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    switch (v) {
      case 'rename':
        final c = TextEditingController(text: n);
        final ok = await _form('إعادة تسمية الورقة', body: (_) => [_field(c, 'الاسم', key: 'xsheet_name', autofocus: true)], ok: () => sheetNameProblem(pkg, c.text, self: i));
        final t = c.text.trim();
        _drop([c]);
        if (ok && mounted) {
          _book(() {
            renameSheet(pkg, i, t);
            return i;
          });
        }
      case 'color':
        final h = await pickColor('لون التبويب', tabColor(sheet));
        if (h != null && mounted) {
          _book(() {
            setTabColor(sheet, h.isEmpty ? null : h);
            return _keep();
          });
        }
      case 'delete':
        await _askDeleteSheet(i);
      default:
        sheetOp(v, i);
    }
  }

  Future<void> _askDeleteSheet(int i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(title: Text('حذف «${pkg.sheets[i].name}»؟'), content: const Text('تُحذف الورقة بكل بياناتها. يمكن التراجع بزر التراجع.'), actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(style: dangerFilled(ctx), key: const Key('xsheet_del_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
      ]),
    );
    if (ok == true && mounted) sheetOp('delete', i);
  }

  Future<void> sheetsDialog() async {
    final i = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('أوراق الملف'),
        content: SizedBox(
          width: 360,
          child: ListView(shrinkWrap: true, children: [
            for (var i = 0; i < pkg.sheets.length; i++)
              ListTile(
                key: Key('xsheets_$i'),
                leading: Icon(sheetHidden(pkg, i) ? Icons.visibility_off_rounded : Icons.table_chart_outlined),
                title: Text(pkg.sheets[i].name),
                subtitle: sheetHidden(pkg, i) ? const Text('مخفية: المس لإظهارها') : null,
                selected: i == sheetIndex,
                onTap: () => Navigator.pop(ctx, i),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ),
    );
    if (i == null || !mounted) return;
    if (sheetHidden(pkg, i)) {
      _book(() {
        setSheetHidden(pkg, i, false);
        return i;
      });
    } else {
      openSheet(i);
    }
  }

  // ───────── الأبعاد والتنسيق ─────────

  Future<void> sizeDialog({required bool cols}) async {
    final now = cols ? pxToChars(layout.colW[math.min(c1, layout.cols - 1)]) : layout.rowH[math.min(r1, layout.rows - 1)] * 0.75;
    final c = TextEditingController(text: numText(double.parse(now.toStringAsFixed(2))));
    final ok = await _form(
      cols ? 'عرض العمود' : 'ارتفاع الصف',
      body: (_) => [_field(c, cols ? 'عدد الحروف (0 – 255)' : 'بالنقاط (0 – 409)', key: 'xsize_field', number: true, ltr: true, autofocus: true)],
      ok: () => switch (_num(c)) { final v? when v >= 0 && v <= (cols ? 255 : 409) => null, _ => 'اكتب رقماً من 0 إلى ${cols ? 255 : 409}' },
    );
    final v = _num(c);
    _drop([c]);
    if (!ok || !mounted || v == null) return;
    _op(() {
      cols ? setColWidth(sheet, c1, c2, v) : setRowHeight(sheet, r1, math.min(r2, 1048575), v);
      return true;
    });
  }

  Future<void> numberFormatDialog() async {
    final now = look(sheet.cell(ar, ac)?.style).numFmt;
    final c = TextEditingController(text: now);
    final v = sheet.cell(ar, ac)?.number ?? 1234.5;
    const samples = ['#,##0', '#,##0.00', '0.000', '0%', '#,##0 "د.ع"', r'[$$-409]#,##0.00', 'dd/mm/yyyy', 'dddd d mmmm yyyy', 'h:mm AM/PM', '[h]:mm', '# ?/?', '0.00E+00', '00000', '#,##0;[Red]-#,##0', '0;-0;"صفر";@'];
    final ok = await _form(
      'تنسيق مخصص',
      body: (set) => [
        _field(c, 'رمز التنسيق', key: 'xnf_field', ltr: true, onChanged: (_) => set(() {})),
        Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('النموذج: ${formatNumber(v, c.text.trim().isEmpty ? 'General' : c.text.trim()) ?? '—'}', key: const Key('xnf_sample'), style: const TextStyle(fontWeight: FontWeight.w700))),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final s in samples) ActionChip(label: Text(s, textDirection: TextDirection.ltr), onPressed: () => set(() => c.text = s))]),
      ],
      ok: () => c.text.trim().isEmpty ? 'اكتب رمز التنسيق' : null,
    );
    final f = c.text.trim();
    _drop([c]);
    if (ok && mounted) restyleSel(numFmt: f);
  }

  Future<void> borderDialog() async {
    var style = 'thin', color = '000000';
    final sides = <String>{'top', 'bottom', 'start', 'end'};
    const kinds = [('thin', 'رفيع'), ('medium', 'متوسط'), ('thick', 'سميك'), ('dashed', 'متقطع'), ('dotted', 'منقط'), ('double', 'مزدوج'), ('hair', 'شعري')];
    const where = [('top', 'أعلى'), ('bottom', 'أسفل'), ('start', 'يمين'), ('end', 'يسار'), ('inner', 'الداخلية')];
    final ok = await _form(
      'الحدود',
      body: (set) => [
        const Text('النوع'),
        Wrap(spacing: 6, children: [for (final (k, t) in kinds) ChoiceChip(key: Key('xb_$k'), label: Text(t), selected: style == k, onSelected: (_) => set(() => style = k))]),
        const SizedBox(height: 10),
        const Text('الأضلاع'),
        Wrap(spacing: 6, children: [for (final (k, t) in where) FilterChip(key: Key('xb_$k'), label: Text(t), selected: sides.contains(k), onSelected: (v) => set(() => v ? sides.add(k) : sides.remove(k)))]),
        const SizedBox(height: 10),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('اللون'),
          trailing: CircleAvatar(backgroundColor: hexColor(color), radius: 14),
          onTap: () async {
            final h = await pickColor('لون الحدود', color);
            if (h != null) set(() => color = h.isEmpty ? '000000' : h);
          },
        ),
      ],
      ok: () => sides.isEmpty ? 'اختر ضلعاً واحداً على الأقل' : null,
    );
    if (!ok || !mounted) return;
    final XSide s = (style, color);
    restyleWith((b) => b, cell: (b, r, c) {
      final inner = sides.contains('inner');
      final m = <String, XSide?>{
        if (r == r1 ? sides.contains('top') : inner) 'top': s,
        if (r == r2 ? sides.contains('bottom') : inner) 'bottom': s,
        if (c == c1 ? sides.contains('start') : inner) 'start': s,
        if (c == c2 ? sides.contains('end') : inner) 'end': s,
      };
      return m.isEmpty ? b : st.restyle(b, sides: m);
    });
  }

  /// نافذة «تنسيق الخلايا»: الرقم والمحاذاة والخط والحماية في مكان واحد.
  Future<void> cellFormatDialog() async {
    final l = look(sheet.cell(ar, ac)?.style);
    var fmt = numberFormats.any((x) => x.$1 == l.numFmt) ? l.numFmt : null;
    var h = l.hAlign ?? 'general', v = l.vAlign ?? '', wrap = l.wrap, shrink = l.shrink, locked = l.locked, bold = l.bold, italic = l.italic, strike = l.strike;
    final indent = TextEditingController(text: '${l.indent}'), rot = TextEditingController(text: '${l.rotation == 255 ? 0 : (l.rotation > 90 ? 90 - l.rotation : l.rotation)}'), size = TextEditingController(text: numText(l.size ?? 11));
    final ok = await _form(
      'تنسيق الخلايا',
      body: (set) => [
        _pick<String?>('الرقم', fmt, [(null, 'كما هو'), for (final (c, t) in numberFormats) (c, t)], (x) => set(() => fmt = x), key: 'xcf_num'),
        _pick('المحاذاة الأفقية', h, const [('general', 'عام'), ('right', 'يمين'), ('center', 'وسط'), ('left', 'يسار'), ('justify', 'ضبط'), ('distributed', 'موزّع'), ('fill', 'تعبئة'), ('centerContinuous', 'توسيط عبر التحديد')], (x) => set(() => h = x), key: 'xcf_h'),
        _pick('المحاذاة العمودية', v, const [('', 'أسفل'), ('center', 'وسط'), ('top', 'أعلى'), ('justify', 'ضبط'), ('distributed', 'موزّع')], (x) => set(() => v = x), key: 'xcf_v'),
        Row(children: [Expanded(child: _field(indent, 'المسافة البادئة', number: true, ltr: true, key: 'xcf_indent')), const SizedBox(width: 10), Expanded(child: _field(rot, 'الدرجة (-90 إلى 90)', number: true, ltr: true, key: 'xcf_rot')), const SizedBox(width: 10), Expanded(child: _field(size, 'حجم الخط', number: true, ltr: true, key: 'xcf_size'))]),
        Wrap(spacing: 8, runSpacing: 4, children: [
          FilterChip(label: const Text('التفاف النص'), selected: wrap, onSelected: (x) => set(() => (wrap, shrink) = (x, x ? false : shrink))),
          FilterChip(key: const Key('xcf_shrink'), label: const Text('تصغير ليناسب'), selected: shrink, onSelected: (x) => set(() => (shrink, wrap) = (x, x ? false : wrap))),
          FilterChip(label: const Text('عريض'), selected: bold, onSelected: (x) => set(() => bold = x)),
          FilterChip(label: const Text('مائل'), selected: italic, onSelected: (x) => set(() => italic = x)),
          FilterChip(label: const Text('يتوسطه خط'), selected: strike, onSelected: (x) => set(() => strike = x)),
          FilterChip(key: const Key('xcf_locked'), label: const Text('مقفلة عند حماية الورقة'), selected: locked, onSelected: (x) => set(() => locked = x)),
        ]),
      ],
      ok: () {
        final i = _num(indent), r = _num(rot), s = _num(size);
        if (i == null || i < 0 || i > 250) return 'المسافة البادئة من 0 إلى 250';
        if (r == null || r < -90 || r > 90) return 'الدرجة من -90 إلى 90';
        if (s == null || s < 1 || s > 409) return 'حجم الخط من 1 إلى 409';
        return null;
      },
    );
    final i = _num(indent), r = _num(rot), s = _num(size);
    _drop([indent, rot, size]);
    if (!ok || !mounted) return;
    restyleSel(
      numFmt: fmt == l.numFmt ? null : fmt,
      hAlign: h == (l.hAlign ?? 'general') ? null : h,
      vAlign: v == (l.vAlign ?? '') ? null : v,
      indent: i!.round() == l.indent ? null : i.round(),
      rotation: l.rotation == 255 && r == 0 ? null : (r! >= 0 ? r.round() : 90 - r.round()),
      size: s == l.size ? null : s,
      wrap: wrap == l.wrap ? null : wrap,
      shrink: shrink == l.shrink ? null : shrink,
      bold: bold == l.bold ? null : bold,
      italic: italic == l.italic ? null : italic,
      strike: strike == l.strike ? null : strike,
      locked: locked == l.locked ? null : locked,
    );
  }

  Future<void> stylesDialog() async {
    const styles = <(String, String, String?, String?, bool)>[
      ('جيد', 'C6EFCE', '006100', null, false), ('سيئ', 'FFC7CE', '9C0006', null, false), ('محايد', 'FFEB9C', '9C5700', null, false), ('إدخال', 'FFCC99', '3F3F76', 'all', false), //
      ('ناتج', 'F2F2F2', '3F3F3F', 'all', true), ('حساب', 'F2F2F2', 'FA7D00', 'all', true), ('ملاحظة', 'FFFFCC', null, 'all', false), ('تحذير', '', 'FF0000', null, true), //
      ('عنوان أزرق', '4472C4', 'FFFFFF', null, true), ('عنوان داكن', '1F3864', 'FFFFFF', null, true), ('عنوان أخضر', '548235', 'FFFFFF', null, true), ('عنوان ذهبي', 'BF8F00', 'FFFFFF', null, true), //
      ('إجمالي', 'D9E2F3', null, 'total', true), ('تمييز أصفر', 'FFFF00', null, null, false),
    ];
    final i = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('أنماط الخلايا'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (i, s) in styles.indexed)
                InkWell(
                  key: Key('xstyle_$i'),
                  onTap: () => Navigator.pop(ctx, i),
                  child: Container(
                    width: 104,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: s.$2.isEmpty ? Colors.white : hexColor(s.$2), border: Border.all(color: Colors.black38), borderRadius: BorderRadius.circular(6)),
                    child: Text(s.$1, style: TextStyle(color: s.$3 == null ? Colors.black : hexColor(s.$3!), fontWeight: s.$5 ? FontWeight.w700 : null)),
                  ),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(key: const Key('xstyle_none'), onPressed: () => Navigator.pop(ctx, -1), child: const Text('بلا نمط')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        ],
      ),
    );
    if (i == null || !mounted) return;
    if (i < 0) return clearMore('format');
    final s = styles[i];
    restyleWith((b) => st.restyle(b,
        fill: s.$2, color: s.$3 ?? '', bold: s.$5, sides: s.$4 == null ? null : (s.$4 == 'total' ? const {'top': ('thin', '000000'), 'bottom': ('double', '000000')} : const {'start': ('thin', '7F7F7F'), 'end': ('thin', '7F7F7F'), 'top': ('thin', '7F7F7F'), 'bottom': ('thin', '7F7F7F')})));
  }

  Future<void> tableDialog() async {
    const looks = [('4472C4', 'D9E2F3', 'أزرق'), ('ED7D31', 'FBE4D5', 'برتقالي'), ('70AD47', 'E2EFD9', 'أخضر'), ('BF8F00', 'FFF2CC', 'ذهبي'), ('7030A0', 'E8DAF0', 'بنفسجي'), ('404040', 'EDEDED', 'رمادي')];
    var pick = 0, banded = true, filterOn = true, total = false;
    final area = _many ? (r1, c1, math.min(r2, math.max(sheet.maxRow, r1)), c2) : (headerRow(sheet), 0, sheet.maxRow, sheet.maxCol);
    if (area.$3 <= area.$1 || area.$4 < area.$2) return _snack('حدّد جدولاً فيه عناوين وبيانات');
    final ok = await _form(
      'تنسيق كجدول ${rangeRef(area.$1, area.$2, area.$3, area.$4)}',
      body: (set) => [
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (final (i, l) in looks.indexed)
            InkWell(
              key: Key('xtable_$i'),
              onTap: () => set(() => pick = i),
              child: Container(
                width: 100,
                decoration: BoxDecoration(border: Border.all(color: pick == i ? Theme.of(context).colorScheme.primary : Colors.black26, width: pick == i ? 3 : 1), borderRadius: BorderRadius.circular(6)),
                child: Column(children: [
                  Container(height: 22, color: hexColor(l.$1), alignment: Alignment.center, child: Text(l.$3, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))),
                  for (var k = 0; k < 3; k++) Container(height: 13, color: k.isEven ? hexColor(l.$2) : Colors.white),
                ]),
              ),
            ),
        ]),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: banded, title: const Text('صفوف متناوبة اللون'), onChanged: (v) => set(() => banded = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: filterOn, title: const Text('أزرار التصفية في العناوين'), onChanged: (v) => set(() => filterOn = v)),
        SwitchListTile(key: const Key('xtable_total'), contentPadding: EdgeInsets.zero, value: total, title: const Text('صف إجمالي'), onChanged: (v) => set(() => total = v)),
      ],
      ok: () => null,
    );
    if (!ok || !mounted) return;
    final l = looks[pick];
    _op(() {
      final cache = <(int, int), int>{};
      for (var r = area.$1; r <= area.$3; r++) {
        final kind = r == area.$1 ? 0 : (banded && (r - area.$1).isOdd ? 1 : 2);
        for (var c = area.$2; c <= area.$4; c++) {
          final x = sheet.cell(r, c), b = x?.style ?? 0;
          final XSide line = ('thin', l.$1);
          final n = cache[(b, kind)] ??= kind == 0
              ? st.restyle(b, bold: true, color: 'FFFFFF', fill: l.$1, vAlign: 'center', sides: {'top': line, 'bottom': line, 'start': line, 'end': line})
              : st.restyle(b, fill: kind == 1 ? l.$2 : '', sides: {'top': line, 'bottom': line, 'start': line, 'end': line});
          x == null ? sheet.set(r, c, XCell(XKind.empty, '', style: n)) : x.style = n;
        }
      }
      if (total) {
        final r = area.$3 + 1;
        for (var c = area.$2; c <= area.$4; c++) {
          if (!(sheet.cell(r, c)?.isBlank ?? true)) throw const FormatException('الصف تحت الجدول غير فارغ، فلا مكان لصف الإجمالي');
          final numeric = [for (var k = area.$1 + 1; k <= area.$3; k++) sheet.cell(k, c)?.number].whereType<num>().length * 2 > area.$3 - area.$1;
          final s = st.restyle(sheet.cell(area.$3, c)?.style ?? 0, bold: true, fill: l.$2, sides: {'top': ('medium', l.$1), 'bottom': ('medium', l.$1)});
          sheet.set(r, c, numeric ? XCell(XKind.num, '', formula: 'SUBTOTAL(9,${rangeRef(area.$1 + 1, c, area.$3, c)})', style: s) : (c == area.$2 ? XCell.ofText('الإجمالي', style: s) : XCell(XKind.empty, '', style: s)));
        }
      }
      if (filterOn) {
        sheet.removeElement('autoFilter');
        sheet.element('autoFilter').setAttribute('ref', rangeRef(area.$1, area.$2, area.$3, area.$4));
      }
      return true;
    });
  }

  // ───────── التصفية ─────────

  /// نافذة تصفية عمود: القيم مع بحث، أو شرط أو شرطان. ترجع (الشرط أو null لإزالته)، أو null للإلغاء.
  Future<(ColFilter?,)?> filterDialog(int h, int last, int col, ColFilter? now) {
    final seen = <String>{}, values = <(String, num?)>[];
    for (var r = h + 1; r <= last; r++) {
      final t = sheet.text(r, col);
      if (seen.add(normCell(t))) values.add((t.trim(), sheet.cell(r, col)?.number));
    }
    // الأرقام حسب قيمتها ثم النصوص، والفارغ آخراً
    values.sort((a, b) => a.$1.isEmpty != b.$1.isEmpty ? (a.$1.isEmpty ? 1 : -1) : (a.$2 != null && b.$2 != null ? a.$2!.compareTo(b.$2!) : (a.$2 != null ? -1 : (b.$2 != null ? 1 : a.$1.compareTo(b.$1)))));
    final keep = {for (final (v, n) in values) if (now == null || now.values == null || now.test(v, n)) v};
    final find = TextEditingController(), a = TextEditingController(), b = TextEditingController();
    var byRule = now != null && now.values == null, opA = 'contains', opB = '', both = now?.both ?? true;
    const ops = [('equal', 'يساوي'), ('notEqual', 'لا يساوي'), ('contains', 'يحتوي'), ('notContains', 'لا يحتوي'), ('starts', 'يبدأ بـ'), ('ends', 'ينتهي بـ'), ('greaterThan', 'أكبر من'), ('greaterThanOrEqual', 'أكبر أو يساوي'), ('lessThan', 'أصغر من'), ('lessThanOrEqual', 'أصغر أو يساوي')];
    // في الملف: يحتوي = *نص*، ويبدأ = نص*
    (String, String) shown((String, String) q) {
      final (op, v) = q;
      final s = v.startsWith('*'), e = v.endsWith('*') && v.length > 1, bare = v.substring(s ? 1 : 0, e ? v.length - 1 : v.length);
      if ((op == 'equal' || op == 'notEqual') && s && e) return (op == 'equal' ? 'contains' : 'notContains', bare);
      if (op == 'equal' && e) return ('starts', bare);
      if (op == 'equal' && s) return ('ends', bare);
      return (op, v);
    }

    (String, String) raw(String op, String v) => switch (op) { 'contains' => ('equal', '*$v*'), 'notContains' => ('notEqual', '*$v*'), 'starts' => ('equal', '$v*'), 'ends' => ('equal', '*$v'), _ => (op, v) };
    if (byRule) {
      final l = [for (final q in now.rules) shown(q)];
      if (l.isNotEmpty) {
        opA = l.first.$1;
        a.text = l.first.$2;
      }
      if (l.length > 1) {
        opB = l[1].$1;
        b.text = l[1].$2;
      }
    }
    String? err;
    final title = sheet.text(h, col).trim();
    final r = showDialog<(ColFilter?,)>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final q = normCell(find.text), list = [for (final (v, _) in values) if (q.isEmpty || normCell(v).contains(q)) v];
        return AlertDialog(
          title: Text('تصفية «${title.isEmpty ? colLetters(col) : title}»'),
          content: SizedBox(
            width: 380,
            height: 400,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<bool>(segments: const [ButtonSegment(value: false, label: Text('القيم')), ButtonSegment(value: true, label: Text('شرط'))], selected: {byRule}, onSelectionChanged: (s) => set(() => byRule = s.first)),
              const SizedBox(height: 10),
              if (!byRule) ...[
                SearchBox(compact: true, fieldKey: const Key('xf_search'), controller: find, hint: 'ابحث في القيم', onChanged: (_) => set(() {})),
                Row(children: [
                  TextButton(key: const Key('xf_all'), onPressed: () => set(() => keep.addAll(list)), child: const Text('الكل')),
                  TextButton(key: const Key('xf_none'), onPressed: () => set(() => keep.removeAll(list)), child: const Text('لا شيء')),
                  const Spacer(),
                  Text('${showNumber('${keep.length}')} من ${showNumber('${values.length}')}', style: const TextStyle(fontSize: 12.5)),
                ]),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemExtent: 44,
                    itemBuilder: (_, i) => CheckboxListTile(key: Key('xf_${list[i]}'), dense: true, value: keep.contains(list[i]), title: Text(list[i].isEmpty ? '(فارغ)' : list[i], maxLines: 1, overflow: TextOverflow.ellipsis), onChanged: (x) => set(() => x! ? keep.add(list[i]) : keep.remove(list[i]))),
                  ),
                ),
              ] else
                Expanded(
                  child: ListView(children: [
                    _pick('الشرط', opA, ops, (v) => set(() => opA = v), key: 'xf_op1'),
                    _field(a, 'القيمة', key: 'xf_val1'),
                    Row(children: [
                      ChoiceChip(key: const Key('xf_and'), label: const Text('و'), selected: both, onSelected: (_) => set(() => both = true)),
                      const SizedBox(width: 8),
                      ChoiceChip(key: const Key('xf_or'), label: const Text('أو'), selected: !both, onSelected: (_) => set(() => both = false)),
                    ]),
                    _pick('الشرط الثاني', opB, [('', 'بلا شرط ثانٍ'), ...ops], (v) => set(() => opB = v), key: 'xf_op2'),
                    if (opB.isNotEmpty) _field(b, 'القيمة', key: 'xf_val2'),
                  ]),
                ),
              if (err != null) Text(err!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ]),
          ),
          actions: [
            if (now != null) TextButton(key: const Key('xf_clear'), onPressed: () => Navigator.pop(ctx, (null,)), child: const Text('إزالة الشرط')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('xf_ok'),
              onPressed: () {
                if (byRule) {
                  if (a.text.trim().isEmpty || (opB.isNotEmpty && b.text.trim().isEmpty)) return set(() => err = 'اكتب قيمة الشرط');
                  return Navigator.pop(ctx, (ColFilter.rules([raw(opA, a.text.trim()), if (opB.isNotEmpty) raw(opB, b.text.trim())], both: both),));
                }
                if (keep.isEmpty) return set(() => err = 'اختر قيمة واحدة على الأقل');
                Navigator.pop(ctx, (keep.length == values.length ? null : ColFilter.values({...keep}),));
              },
              child: const Text('تطبيق'),
            ),
          ],
        );
      }),
    );
    r.whenComplete(() => [find, a, b].forEach(disposeSoon)).ignore();
    return r;
  }

  // ───────── التنسيق الشرطي ─────────

  Future<void> condDialog() async {
    var kind = CondKind.greater, look0 = 0;
    final a = TextEditingController(), b = TextEditingController();
    const names = {
      CondKind.greater: 'أكبر من', CondKind.less: 'أصغر من', CondKind.between: 'بين', CondKind.equal: 'يساوي', CondKind.contains: 'نص يحتوي على', CondKind.top: 'أعلى القيم', CondKind.bottom: 'أدنى القيم', //
      CondKind.aboveAverage: 'فوق المعدل', CondKind.belowAverage: 'تحت المعدل', CondKind.scale: 'تدرج ألوان', CondKind.bars: 'أشرطة بيانات',
    };
    const colors = [('FFC7CE', '9C0006', 'أحمر فاتح'), ('FFEB9C', '9C5700', 'أصفر'), ('C6EFCE', '006100', 'أخضر فاتح'), ('BDD7EE', '1F4E78', 'أزرق فاتح')];
    var clear = 0;
    final ref = _many ? selRef : (dataRows(sheet).isEmpty ? selRef : rangeRef(dataRows(sheet).first, ac, dataRows(sheet).last, ac));
    final ok = await _form(
      'تنسيق شرطي على $ref',
      body: (set) => [
        _pick('القاعدة', kind, [for (final e in names.entries) (e.key, e.value)], (v) => set(() => kind = v), key: 'xcond_kind'),
        if (const {CondKind.greater, CondKind.less, CondKind.equal, CondKind.between, CondKind.contains}.contains(kind)) _field(a, kind == CondKind.contains ? 'النص' : (kind == CondKind.between ? 'من' : 'القيمة'), key: 'xcond_a'),
        if (kind == CondKind.between) _field(b, 'إلى', key: 'xcond_b'),
        if (kind == CondKind.top || kind == CondKind.bottom) _field(a, 'كم قيمة؟', key: 'xcond_a', hint: '10', number: true),
        if (kind != CondKind.scale && kind != CondKind.bars)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (i, c) in colors.indexed)
              ChoiceChip(key: Key('xcond_c$i'), selected: look0 == i, onSelected: (_) => set(() => look0 = i), label: Text(c.$3, style: TextStyle(color: hexColor(c.$2))), backgroundColor: hexColor(c.$1), selectedColor: hexColor(c.$1)),
          ]),
        const Divider(height: 24),
        Row(children: [
          TextButton(key: const Key('xcond_clear'), onPressed: () => set(() => clear = 1), child: Text(clear == 1 ? '✓ مسح قواعد التحديد' : 'مسح قواعد التحديد')),
          TextButton(key: const Key('xcond_clear_all'), onPressed: () => set(() => clear = 2), child: Text(clear == 2 ? '✓ مسح قواعد الورقة' : 'مسح قواعد الورقة')),
        ]),
      ],
      ok: () {
        if (clear > 0) return null;
        final need = const {CondKind.greater, CondKind.less, CondKind.equal, CondKind.between, CondKind.contains}.contains(kind);
        if (need && a.text.trim().isEmpty) return 'اكتب القيمة';
        if (kind == CondKind.between && b.text.trim().isEmpty) return 'اكتب القيمة الثانية';
        return null;
      },
    );
    final (va, vb) = (westernDigits(a.text.trim()), westernDigits(b.text.trim()));
    _drop([a, b]);
    if (!ok || !mounted) return;
    _op(() {
      if (clear > 0) {
        final n = clearCondRules(sheet, clear == 1 ? ref : null);
        _snack(n == 0 ? 'لا توجد قواعد' : 'أُزيلت ${showNumber('$n')} قاعدة');
      } else {
        final c = colors[look0];
        addCondRule(sheet, st, ref, XCondRule(kind, a: va, b: vb, fill: c.$1, font: c.$2));
      }
      return true;
    });
  }

  // ───────── إدراج ─────────

  Future<void> commentDialog() async {
    final had = commentsOf(sheet)[(ar, ac)] ?? '';
    final c = TextEditingController(text: had);
    final ok = await _form('تعليق على ${a1(ar, ac)}', okText: 'حفظ', body: (_) => [_field(c, 'التعليق', key: 'xcomment_field', lines: 4, autofocus: true)], ok: () => null);
    final t = c.text;
    _drop([c]);
    if (!ok || !mounted || t.trim() == had.trim()) return;
    _book(() {
      setComment(sheet, ar, ac, t);
      return _keep();
    });
  }

  Future<void> linkDialog() async {
    final had = linkAt(sheet, ar, ac) ?? '';
    final t = TextEditingController(text: sheet.text(ar, ac)), u = TextEditingController(text: had);
    final ok = await _form(
      'رابط في ${a1(ar, ac)}',
      body: (set) => [
        _field(t, 'النص الظاهر', key: 'xlink_text'),
        _field(u, 'الرابط أو البريد أو مكان في الملف', key: 'xlink_url', hint: 'example.com أو الورقة1!A1', ltr: true),
        Wrap(spacing: 6, children: [for (final s in pkg.sheets.take(12)) ActionChip(label: Text(s.name), onPressed: () => set(() => u.text = '${sheetPrefix(s.name)}A1'))]),
        const Text('اترك الرابط فارغاً لإزالته', style: TextStyle(fontSize: 12)),
      ],
      ok: () => null,
    );
    final (text, url) = (t.text.trim(), u.text.trim());
    _drop([t, u]);
    if (!ok || !mounted) return;
    _book(() {
      setLink(sheet, ar, ac, url.isEmpty ? null : url);
      final x = sheet.cell(ar, ac);
      if (x?.formula == null && (text.isNotEmpty || url.isNotEmpty) && text != (x?.text ?? '')) sheet.set(ar, ac, XCell.ofText(text.isEmpty ? url : text, style: x?.style));
      if (x == null && text.isEmpty && url.isNotEmpty) sheet.set(ar, ac, XCell.ofText(url));
      return _keep();
    });
  }

  Future<void> symbolDialog() async {
    const all = ['✓', '✗', '★', '☆', '●', '○', '■', '□', '▲', '▼', '►', '◄', '→', '←', '↑', '↓', '٪', '‰', '±', '×', '÷', '≈', '≠', '≤', '≥', '∞', '√', '∑', 'π', '°', '²', '³', '½', '¼', '¾', '€', '£', r'$', '©', '®', '™', '§', '«', '»', '…', '—', '•', '№', '☎', '✉', '﷼', 'ﷺ'];
    final s = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('رمز'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in all) InkWell(key: Key('xsym_$c'), onTap: () => Navigator.pop(ctx, c), child: Container(width: 44, height: 44, alignment: Alignment.center, decoration: BoxDecoration(border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)), child: Text(c, style: const TextStyle(fontSize: 20, fontFamilyFallback: ['NotoNaskh'])))),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))],
      ),
    );
    if (s == null || !mounted) return;
    setCell(ar, ac, '${_formula.text}$s');
  }

  Future<void> pivotDialog() async {
    final h = _many ? r1 : headerRow(sheet), last = _many ? math.min(r2, sheet.maxRow) : (dataRows(sheet).lastOrNull ?? 0);
    final cols = [for (var c = _many ? c1 : 0; c <= (_many ? c2 : sheet.maxCol); c++) if (sheet.text(h, c).trim().isNotEmpty) (c, sheet.text(h, c).trim())];
    if (cols.length < 2 || last <= h) return _snack('حدّد جدولاً فيه عناوين وبيانات');
    final nums = numericColumns(sheet);
    var row = cols.firstWhere((c) => !nums.contains(c.$1), orElse: () => cols.first).$1;
    int? col;
    var val = cols.where((c) => nums.contains(c.$1)).lastOrNull?.$1 ?? cols.last.$1;
    var fn = 'SUM';
    final ok = await _form(
      'ملخص محوري',
      okText: 'إنشاء',
      body: (set) => [
        _pick('الصفوف: قيمة لكل', row, cols, (v) => set(() => row = v), key: 'xpv_row'),
        _pick<int?>('الأعمدة (اختياري)', col, [(null, 'بلا'), for (final c in cols) c], (v) => set(() => col = v), key: 'xpv_col'),
        _pick('القيم من', val, cols, (v) => set(() => val = v), key: 'xpv_val'),
        _pick('الحساب', fn, const [('SUM', 'المجموع'), ('AVERAGE', 'المعدل'), ('COUNT', 'العدد'), ('MIN', 'الأصغر'), ('MAX', 'الأكبر')], (v) => set(() => fn = v), key: 'xpv_fn'),
        const Text('ينشئ ورقة جديدة بمعادلات تتحدث مع البيانات.', style: TextStyle(fontSize: 12.5)),
      ],
      ok: () => col == row ? 'اختر عموداً مختلفاً للأعمدة' : null,
    );
    if (!ok || !mounted) return;
    _book(() => pivotSheet(pkg, sheet, header: h, last: last, rowCol: row, colCol: col, valCol: val, fn: fn));
  }

  // ───────── تخطيط الصفحة ─────────

  Future<void> pageSetupDialog() async {
    final p = pageSetupOf(sheet);
    var land = p.landscape, paper = xPapers.any((x) => x.$1 == p.paper) ? p.paper : 9, ch = p.centerH, cv = p.centerV, grid = p.gridLines;
    String cm(double inch) => numText(double.parse((inch * 2.54).toStringAsFixed(2)));
    final m = [for (final v in [p.margins.$3, p.margins.$4, p.margins.$2, p.margins.$1]) TextEditingController(text: cm(v))];
    final head = TextEditingController(text: p.header), foot = TextEditingController(text: p.footer), area = TextEditingController(text: p.printArea ?? ''), titles = TextEditingController(text: p.titleRows == null ? '' : '${p.titleRows!.$1}:${p.titleRows!.$2}');
    (int, int)? parseTitles() {
      final r = RegExp(r'^(\d+)(?::(\d+))?$').firstMatch(westernDigits(titles.text.trim()));
      if (r == null) return null;
      final a = int.parse(r[1]!), b = int.parse(r[2] ?? r[1]!);
      return a >= 1 && b >= a ? (a, b) : null;
    }

    final ok = await _form(
      'إعداد الصفحة',
      width: 460,
      body: (set) => [
        Row(children: [
          Expanded(child: _pick('الورق', paper, xPapers, (v) => set(() => paper = v), key: 'xps_paper')),
          const SizedBox(width: 10),
          Expanded(child: _pick('الاتجاه', land, const [(false, 'عمودي'), (true, 'أفقي')], (v) => set(() => land = v), key: 'xps_orient')),
        ]),
        const Text('الهوامش بالسنتيمتر'),
        Row(children: [for (final (i, t) in ['أعلى', 'أسفل', 'يمين', 'يسار'].indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: _field(m[i], t, number: true, ltr: true, key: 'xps_m$i'))]]),
        _field(head, 'رأس الصفحة', key: 'xps_head', hint: 'نص يظهر أعلى كل صفحة'),
        _field(foot, 'تذييل الصفحة', key: 'xps_foot', hint: 'مثل: صفحة {n} من {total}'),
        Wrap(spacing: 6, children: [
          for (final (t, v) in const [('رقم الصفحة', '{n}'), ('عدد الصفحات', '{total}'), ('التاريخ', '{date}'), ('اسم الورقة', '{name}')]) ActionChip(label: Text(t), onPressed: () => set(() => foot.text = '${foot.text}$v')),
        ]),
        Row(children: [Expanded(child: _field(area, 'منطقة الطباعة', hint: 'مثل A1:F40، فارغ = الكل', ltr: true, key: 'xps_area')), const SizedBox(width: 8), Expanded(child: _field(titles, 'صفوف تتكرر أعلى كل صفحة', hint: 'مثل 1:2', ltr: true, key: 'xps_titles'))]),
        Wrap(spacing: 8, children: [
          FilterChip(label: const Text('توسيط أفقي'), selected: ch, onSelected: (v) => set(() => ch = v)),
          FilterChip(label: const Text('توسيط عمودي'), selected: cv, onSelected: (v) => set(() => cv = v)),
          FilterChip(label: const Text('طباعة خطوط الشبكة'), selected: grid, onSelected: (v) => set(() => grid = v)),
        ]),
      ],
      ok: () {
        for (final c in m) {
          final v = _num(c);
          if (v == null || v < 0 || v > 15) return 'الهوامش من 0 إلى 15 سم';
        }
        if (area.text.trim().isNotEmpty && parseRange(westernDigits(area.text.trim()).toUpperCase()) == null) return 'اكتب منطقة الطباعة مثل A1:F40';
        if (titles.text.trim().isNotEmpty && parseTitles() == null) return 'اكتب الصفوف المتكررة مثل 1:2';
        return null;
      },
    );
    final v = [for (final c in m) (_num(c) ?? 0) / 2.54], a = westernDigits(area.text.trim()).toUpperCase(), tt = parseTitles();
    final n = XPageSetup(landscape: land, paper: paper, margins: (v[3], v[2], v[0], v[1]), fitWidth: p.fitWidth, fitHeight: p.fitHeight, scale: p.scale, centerH: ch, centerV: cv, gridLines: grid, headings: p.headings, header: head.text.trim(), footer: foot.text.trim(), printArea: a.isEmpty ? null : a, titleRows: tt);
    _drop([...m, head, foot, area, titles]);
    if (!ok || !mounted) return;
    _book(() {
      applyPageSetup(sheet, n);
      return _keep();
    });
  }

  // ───────── الصيغ ─────────

  Future<void> functionDialog({String? group}) async {
    var g = group ?? 'الكل', q = '';
    final c = TextEditingController();
    final f = await showDialog<FormulaInfo>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final n = normCell(q);
        final list = [for (final f in formulaCatalog) if ((g == 'الكل' || f.group == g) && (n.isEmpty || f.name.toLowerCase().contains(n) || normCell(f.help).contains(n))) f];
        return AlertDialog(
          title: const Text('إدراج دالة'),
          content: SizedBox(
            width: 460,
            height: 480,
            child: Column(children: [
              SearchBox(compact: true, fieldKey: const Key('xfn_search'), controller: c, hint: 'ابحث باسم الدالة أو بما تفعله', onChanged: (v) => set(() => q = v)),
              const SizedBox(height: 8),
              SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [for (final x in ['الكل', ...formulaGroups]) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ChoiceChip(label: Text(x), selected: g == x, onSelected: (_) => set(() => g = x)))])),
              Expanded(
                child: list.isEmpty
                    ? const Center(child: Text('لا توجد دالة بهذا الاسم'))
                    : ListView(children: [
                        for (final f in list)
                          ListTile(
                            key: Key('xfn_${f.name}'),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(f.name, textDirection: TextDirection.ltr, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(f.args.isEmpty ? f.help : '${f.help}\n(${f.args})'),
                            onTap: () => Navigator.pop(ctx, f),
                          ),
                      ]),
              ),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))],
        );
      }),
    );
    _drop([c]);
    if (f == null || !mounted) return;
    // تُضاف إلى ما كُتب، والمؤشر بين القوسين لاختيار الخلايا
    final now = _formula.text, start = now.startsWith('=') ? now : '=';
    final t = '$start${f.name}()';
    _formula.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: f.args.isEmpty ? t.length : t.length - 1));
    _formulaFocus.requestFocus();
    setState(() {});
    if (f.args.isNotEmpty) _snack('${f.name}: ${f.args}');
  }

  Future<void> namesDialog() async {
    final names = workbookNames(pkg);
    final n = TextEditingController(), ref = TextEditingController(text: '${sheetPrefix(sheet.name)}${selRef.split(':').map((p) {
      final k = parseA1(p)!;
      return '\$${colLetters(k.$2)}\$${k.$1 + 1}';
    }).join(':')}');
    String? del;
    final ok = await _form(
      'الأسماء المعرّفة',
      okText: 'حفظ',
      body: (set) => [
        if (names.isEmpty) const Text('لا توجد أسماء بعد. سمِّ نطاقاً لتستعمل اسمه في الصيغ، مثل: ‎=SUM(الرواتب)'),
        for (final e in names.entries)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(e.key, style: TextStyle(fontWeight: FontWeight.w700, decoration: del == e.key ? TextDecoration.lineThrough : null)),
            subtitle: Text(e.value, textDirection: TextDirection.ltr, textAlign: TextAlign.right),
            trailing: IconButton(key: Key('xname_del_${e.key}'), tooltip: 'حذف', icon: const DangerIcon(Icons.delete_outline_rounded), onPressed: () => set(() => del = del == e.key ? null : e.key)),
          ),
        const Divider(),
        _field(n, 'اسم جديد', key: 'xname_name'),
        _field(ref, 'يشير إلى', key: 'xname_ref', ltr: true),
      ],
      ok: () => n.text.trim().isEmpty && del == null ? 'اكتب الاسم' : null,
    );
    final (name1, r) = (n.text.trim(), ref.text.trim());
    _drop([n, ref]);
    if (!ok || !mounted) return;
    _book(() {
      if (del != null) setWorkbookName(pkg, del!, null);
      if (name1.isNotEmpty) setWorkbookName(pkg, name1, r);
      return _keep();
    });
  }

  // ───────── البيانات ─────────

  Future<void> sortDialog() async {
    final h = headerRow(sheet);
    if (dataRows(sheet).isEmpty) return _snack('لا توجد بيانات للفرز');
    final cols = [for (var c = 0; c <= sheet.maxCol; c++) (c, sheet.text(h, c).trim().isEmpty ? 'العمود ${colLetters(c)}' : sheet.text(h, c).trim())];
    final keys = <(int, bool)>[(ac.clamp(0, sheet.maxCol), true)];
    final ok = await _form(
      'فرز مخصص',
      okText: 'فرز',
      body: (set) => [
        for (var i = 0; i < keys.length; i++) ...[
          // الحذف فوق السطر لا بجانبه: القائمتان تبقيان بعرضهما على الهاتف
          if (keys.length > 1)
            Row(children: [
              Text('المستوى ${i + 1}', style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              IconButton(tooltip: 'حذف المستوى', visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove_circle_outline_rounded), onPressed: () => set(() => keys.removeAt(i))),
            ]),
          Row(children: [
            Expanded(child: _pick(i == 0 ? 'فرز حسب' : 'ثم حسب', keys[i].$1, cols, (v) => set(() => keys[i] = (v, keys[i].$2)), key: 'xsort_c$i')),
            const SizedBox(width: 8),
            Expanded(child: _pick('الترتيب', keys[i].$2, const [(true, 'تصاعدي'), (false, 'تنازلي')], (v) => set(() => keys[i] = (keys[i].$1, v)), key: 'xsort_d$i')),
          ]),
        ],
        if (keys.length < 5) Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(key: const Key('xsort_add'), icon: const Icon(Icons.add_rounded), label: const Text('مستوى آخر'), onPressed: () => set(() => keys.add((cols.firstWhere((c) => keys.every((k) => k.$1 != c.$1), orElse: () => cols.first).$1, true))))),
      ],
      ok: () => {for (final k in keys) k.$1}.length != keys.length ? 'العمود نفسه مكرر في مستويين' : null,
    );
    if (!ok || !mounted) return;
    final n = _op(() => sortRows(sheet, keys));
    if (n != null) _snack('رُتّب ${counted(n, 'صف')}');
  }

  Future<void> textColumnsDialog() async {
    var sep = ' ';
    final other = TextEditingController();
    final ok = await _form(
      'نص إلى أعمدة: العمود ${colLetters(ac)}',
      body: (set) => [
        for (final (v, t) in const [(' ', 'مسافة'), (',', 'فاصلة ,'), ('،', 'فاصلة عربية ،'), ('-', 'شرطة -'), ('/', 'خط مائل /'), (';', 'فاصلة منقوطة ;'), ('', 'فاصل آخر')])
          RadioListTile<String>(key: Key('xtc_$v'), dense: true, contentPadding: EdgeInsets.zero, value: v, groupValue: sep, title: Text(t), onChanged: (x) => set(() => sep = x!)),
        if (sep.isEmpty) _field(other, 'الفاصل', key: 'xtc_other'),
      ],
      ok: () => sep.isEmpty && other.text.isEmpty ? 'اكتب الفاصل' : null,
    );
    final s = sep.isEmpty ? other.text : sep;
    _drop([other]);
    if (!ok || !mounted) return;
    final n = _op(() => textToColumns(sheet, ac, s));
    if (n != null) _snack(n == 0 ? 'لا يوجد هذا الفاصل في العمود' : 'توزّع النص على ${counted(n, 'عمود', adj: 'جديد', gen: true)} في آخر الجدول');
  }

  Future<void> dedupeDialog() async {
    final h = headerRow(sheet), data = dataRows(sheet);
    if (data.isEmpty) return _snack('لا توجد بيانات');
    final keys = <int>{for (var c = 0; c <= sheet.maxCol; c++) c};
    final ok = await _form(
      'إزالة المكرر',
      okText: 'إزالة',
      body: (set) => [
        const Text('الصف مكرر إذا تطابقت هذه الأعمدة (يبقى أول ظهور):'),
        for (var c = 0; c <= sheet.maxCol; c++)
          CheckboxListTile(key: Key('xdd_$c'), dense: true, contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: keys.contains(c), title: Text(sheet.text(h, c).trim().isEmpty ? 'العمود ${colLetters(c)}' : sheet.text(h, c).trim()), onChanged: (v) => set(() => v! ? keys.add(c) : keys.remove(c))),
      ],
      ok: () => keys.isEmpty ? 'اختر عموداً واحداً على الأقل' : null,
    );
    if (!ok || !mounted) return;
    final n = _op(() => removeDuplicates(sheet, keys: keys.toList()..sort()));
    if (n != null) _snack(n == 0 ? 'لا توجد صفوف مكررة' : 'حُذف ${counted(n, 'صف', adj: 'مكرر')}');
  }

  Future<void> validationDialog() async {
    final had = validationAt(sheet, ar, ac);
    var kind = had?.kind ?? ValidKind.list;
    final items = TextEditingController(text: had?.kind == ValidKind.list ? (had!.source == null ? had.items.join('\n') : '=${had.source}') : ''), msg = TextEditingController(text: had?.message ?? '');
    String shown(num? v) => v == null ? '' : (kind == ValidKind.date ? formatValue('$v', 'yyyy/mm/dd') : numText(v));
    final lo = TextEditingController(text: shown(had?.min)), hi = TextEditingController(text: shown(had?.max));
    var remove = false;
    (num?, String?) limit(TextEditingController c) {
      final t = westernDigits(c.text.trim());
      if (t.isEmpty) return (null, null);
      if (kind == ValidKind.date) {
        final x = _parse(t, null);
        return x.kind == XKind.num && x.style != null ? (x.number, null) : (null, 'اكتب التاريخ مثل 2026/1/31');
      }
      final v = num.tryParse(t.replaceAll(',', ''));
      return v == null ? (null, 'اكتب رقماً صحيحاً') : (v, null);
    }

    final ok = await _form(
      'التحقق من البيانات: $selRef',
      body: (set) => [
        _pick('المسموح', kind, const [(ValidKind.list, 'قائمة اختيارات'), (ValidKind.whole, 'عدد صحيح'), (ValidKind.decimal, 'رقم'), (ValidKind.date, 'تاريخ'), (ValidKind.textLength, 'طول النص')], (v) => set(() => kind = v), key: 'xval_kind'),
        if (kind == ValidKind.list) _field(items, 'الخيارات (كل خيار بسطر) أو نطاق', key: 'xval_items', hint: 'نعم\nلا\nأو ‎=A2:A9', lines: 4) else Row(children: [Expanded(child: _field(lo, 'من', key: 'xval_min', ltr: true)), const SizedBox(width: 10), Expanded(child: _field(hi, 'إلى', key: 'xval_max', ltr: true))]),
        _field(msg, 'رسالة عند الخطأ (اختياري)', key: 'xval_msg'),
        if (had != null) CheckboxListTile(key: const Key('xval_remove'), contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: remove, title: const Text('إزالة التحقق'), onChanged: (v) => set(() => remove = v!)),
      ],
      ok: () {
        if (remove) return null;
        if (kind == ValidKind.list) return items.text.trim().isEmpty ? 'اكتب خياراً واحداً على الأقل' : null;
        final a = limit(lo), b = limit(hi);
        if (a.$2 != null || b.$2 != null) return a.$2 ?? b.$2;
        if (a.$1 == null && b.$1 == null) return 'اكتب الحد الأدنى أو الأعلى';
        return a.$1 != null && b.$1 != null && a.$1! > b.$1! ? 'الحد الأدنى أكبر من الأعلى' : null;
      },
    );
    final text = items.text.trim(), m = msg.text.trim(), a = limit(lo).$1, b = limit(hi).$1;
    _drop([items, msg, lo, hi]);
    if (!ok || !mounted) return;
    final src = kind == ValidKind.list && text.startsWith('=') ? text.substring(1).trim() : null;
    _op(() {
      if (remove) {
        clearValidation(sheet, selRef);
      } else {
        // النطاق ثابت حتى يبقى نفسه لكل الخلايا
        final fixed = src == null ? null : src.replaceAllMapped(RegExp(r'\$?([A-Za-z]{1,3})\$?(\d+)(?![\d(])'), (m) => '\$${m[1]!.toUpperCase()}\$${m[2]}');
        setValidation(sheet, selRef, XValidation(kind, items: src == null ? text.split(RegExp(r'[\n،]')) : const [], source: fixed, min: kind == ValidKind.list ? null : a, max: kind == ValidKind.list ? null : b, message: m));
      }
      return true;
    });
  }

  // ───────── الحماية ─────────

  Future<void> protectDialog() async {
    final on = sheetProtected(sheet), pass = TextEditingController();
    final ok = await _form(
      on ? 'إلغاء حماية الورقة' : 'حماية الورقة',
      body: (_) => [
        Text(on ? 'اكتب كلمة السر إن وُجدت.' : 'تُمنع الكتابة في الخلايا المقفلة (كل الخلايا مقفلة إلا ما فككت قفله). كلمة السر اختيارية.'),
        _field(pass, 'كلمة السر', key: 'xprot_pass', ltr: true, secret: true),
      ],
      ok: () {
        if (!on) return null;
        try {
          final copy = XSheet(pkg, sheet.index, sheet.doc.copy(), const {});
          unprotectSheet(copy, password: pass.text);
          return null;
        } catch (e) {
          return friendlyError(e);
        }
      },
    );
    final p = pass.text;
    _drop([pass]);
    if (!ok || !mounted) return;
    _book(() {
      on ? unprotectSheet(sheet, password: p) : protectSheet(sheet, password: p);
      return _keep();
    });
    if (mounted) _snack(on ? 'أُلغيت الحماية' : 'الورقة محمية الآن');
  }
}
