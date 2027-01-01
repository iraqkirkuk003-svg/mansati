// ignore_for_file: invalid_use_of_protected_member
part of 'pptx_editor_screen.dart';

/// أشكال الإدراج: (الاسم في بوربوينت، الاسم الظاهر، المجموعة).
const deckShapes = [
  ('أساسية', [('rect', 'مستطيل'), ('roundRect', 'مستطيل دائري الزوايا'), ('ellipse', 'بيضوي'), ('triangle', 'مثلث'), ('rtTriangle', 'مثلث قائم'), ('diamond', 'معيّن'), ('parallelogram', 'متوازي أضلاع'), ('trapezoid', 'شبه منحرف'), ('pentagon', 'خماسي'), ('hexagon', 'سداسي'), ('octagon', 'ثماني'), ('plus', 'زائد'), ('donut', 'حلقة'), ('frame', 'إطار'), ('can', 'أسطوانة'), ('heart', 'قلب'), ('cloud', 'سحابة'), ('round2SameRect', 'زاويتان دائريتان'), ('snip1Rect', 'زاوية مقصوصة')]),
  ('أسهم', [('rightArrow', 'سهم أيمن'), ('leftArrow', 'سهم أيسر'), ('upArrow', 'سهم أعلى'), ('downArrow', 'سهم أسفل'), ('leftRightArrow', 'سهم باتجاهين'), ('homePlate', 'خماسي متجه'), ('chevron', 'خطوة')]),
  ('مخططات', [('flowChartAlternateProcess', 'عملية'), ('flowChartDecision', 'قرار'), ('flowChartTerminator', 'بداية أو نهاية'), ('flowChartInputOutput', 'إدخال أو إخراج'), ('flowChartMagneticDisk', 'بيانات')]),
  ('نجوم وملاحظات', [('star4', 'نجمة 4'), ('star5', 'نجمة 5'), ('star6', 'نجمة 6'), ('star8', 'نجمة 8'), ('star12', 'نجمة 12'), ('wedgeRectCallout', 'ملاحظة مستطيلة'), ('wedgeRoundRectCallout', 'ملاحظة دائرية الزوايا'), ('wedgeEllipseCallout', 'ملاحظة بيضوية'), ('cloudCallout', 'فقاعة تفكير')]),
];

const deckBullets = [('', 'بلا علامات'), ('•', '•  نقطة'), ('–', '–  شرطة'), ('▪', '▪  مربع'), ('◦', '◦  دائرة مفرغة'), ('✓', '✓  صح'), ('➤', '➤  سهم'), ('★', '★  نجمة')];
const deckNumbers = [('#arabicPeriod', '1. 2. 3.'), ('#arabicParenR', '1) 2) 3)'), ('#arabic1Minus', 'أ- ب- ت-'), ('#alphaUcPeriod', 'A. B. C.'), ('#alphaLcPeriod', 'a. b. c.'), ('#romanUcPeriod', 'I. II. III.')];
const deckDashes = [('solid', 'متصل'), ('dash', 'متقطع'), ('dot', 'منقّط'), ('dashDot', 'شرطة ونقطة'), ('lgDash', 'متقطع طويل')];

/// مصغّر شكل بخطه.
class ShapeIcon extends StatelessWidget {
  const ShapeIcon(this.prst, {super.key, this.size = 26});
  final String prst;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size(size, size * 0.8), painter: _ShapeIconPainter(prst, Theme.of(context).colorScheme.onSurface));
}

class _ShapeIconPainter extends CustomPainter {
  _ShapeIconPainter(this.prst, this.color);
  final String prst;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final shape = PShape(kind: PKind.shape, el: XmlElement.tag('x'), id: 0, name: '', box: PBox(0, 0, s.width, s.height), geom: prst);
    c.drawPath(
        CanvasSlideSink.pathOf(shapePath(shape, s.width, prst.contains('Callout') ? s.height * 0.75 : s.height)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round
          ..color = color);
  }

  @override
  bool shouldRepaint(_ShapeIconPainter o) => o.prst != prst || o.color != color;
}

/// أوامر المحرر ونوافذه.
extension _Commands on PptxEditorScreenState {
  Future<String?> _color(String title, {String? now, bool none = true}) => pickHexColor(context, title, [..._themeSix, ...paletteHex.where((h) => !_themeSix.contains(h))], allowNone: none, current: now);
  List<String> get _themeSix => _rd.themeColors.length < 10 ? const [] : [for (final h in _rd.themeColors.sublist(4, 10)) h.toUpperCase()];

  // ───────── الحافظة وقائمة السياق ─────────

  /// أوامر النقر الأيمن أو الضغط المطوّل (null = فاصل).
  List<(IconData, String, VoidCallback)?> contextItems() {
    final s = selected.firstOrNull;
    if (editing) {
      return [
        (Icons.content_cut_rounded, 'قص', () => copySel(cut: true)), (Icons.copy_rounded, 'نسخ', copySel), (Icons.paste_rounded, 'لصق', paste), (Icons.select_all_rounded, 'تحديد الكل', selectAll), null, //
        (Icons.link_rounded, 'ارتباط…', linkDialog), (Icons.clear_all_rounded, 'مسح التنسيق', clearFormat),
        if (cellA != null) ...[null, (Icons.add_rounded, 'صف تحته', () => _rowCol(row: true, after: true)), (Icons.add_rounded, 'عمود بعده', () => _rowCol(row: false, after: true)), (Icons.remove_rounded, 'حذف الصف', () => _rowColDel(row: true)), (Icons.remove_rounded, 'حذف العمود', () => _rowColDel(row: false))],
      ];
    }
    if (s == null) {
      return [
        (Icons.paste_rounded, 'لصق', paste), (Icons.select_all_rounded, 'تحديد الكل', selectAll), null, //
        (Icons.add_to_photos_outlined, 'شريحة جديدة', addSlide), (Icons.copy_all_rounded, 'تكرار الشريحة', duplicateSlides), (Icons.dashboard_outlined, 'التخطيط…', layoutDialog), (Icons.format_color_fill_rounded, 'خلفية الشريحة…', backgroundDialog),
      ];
    }
    return [
      (Icons.content_cut_rounded, 'قص', () => copySel(cut: true)), (Icons.copy_rounded, 'نسخ', copySel), (Icons.paste_rounded, 'لصق', paste), (Icons.control_point_duplicate_rounded, 'تكرار', duplicateSel), (Icons.delete_outline_rounded, 'حذف', () => askEditorDelete(context, 'المحدد', deleteSel)), null, //
      if (s.kind == PKind.shape || s.kind == PKind.table) (Icons.edit_rounded, 'تعديل النص', () => startEdit(s)),
      if (s.kind == PKind.picture) ...[(Icons.crop_rounded, 'قص الصورة…', cropDialog), (Icons.image_search_rounded, 'تغيير الصورة…', changePicture)],
      if (sel.length > 1) (Icons.workspaces_rounded, 'تجميع', group),
      if (s.kind == PKind.group) (Icons.workspaces_outline, 'فك التجميع', ungroupSel),
      (Icons.flip_to_front_rounded, 'إلى الأمام', () => order('front')), (Icons.flip_to_back_rounded, 'إلى الخلف', () => order('back')), null, //
      (Icons.animation_rounded, 'حركة…', () => _tabs.animateTo(5)), (Icons.straighten_rounded, 'الحجم والمكان…', sizeDialog),
    ];
  }

  Future<void> _slideMenu(int i, Offset at) async {
    if (!picked.contains(i)) go(i, pane: true);
    setState(() => _onPane = true);
    final box = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final items = <(IconData, String, VoidCallback)>[
      (Icons.content_cut_rounded, 'قص', () => copySel(cut: true)), (Icons.copy_rounded, 'نسخ', copySel), (Icons.paste_rounded, 'لصق', paste), (Icons.add_to_photos_outlined, 'شريحة جديدة', addSlide), //
      (Icons.copy_all_rounded, 'تكرار', duplicateSlides), (Icons.dashboard_outlined, 'التخطيط…', layoutDialog), (pkg.hidden(i) ? Icons.visibility_rounded : Icons.visibility_off_rounded, pkg.hidden(i) ? 'إظهار' : 'إخفاء', toggleHidden), (Icons.delete_outline_rounded, 'حذف', () => askEditorDelete(context, count == 0 || _picks.length == 1 ? 'الشريحة' : 'الشرائح المحددة (${showNumber('${_picks.length}')})', deleteSlides)),
    ];
    final r = await showMenu<int>(context: context, position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & box.size), items: [for (final (k, x) in items.indexed) PopupMenuItem(value: k, height: 40, child: Row(children: [deleteIcons.contains(x.$1) ? DangerIcon(x.$1, size: 19) : Icon(x.$1, size: 19), const SizedBox(width: 12), deleteIcons.contains(x.$1) ? DangerText(x.$2) : Text(x.$2)]))]);
    if (r != null && mounted) {
      setState(() => _onPane = true);
      items[r].$3();
    }
  }

  // ───────── الملف ─────────

  Future<void> saveAsDialog() async {
    final n = TextEditingController(text: baseName(name));
    var ext = 'pptx';
    const kinds = [('pptx', 'عرض بوربوينت (pptx)'), ('ppsx', 'عرض شرائح يفتح ملء الشاشة (ppsx)'), ('potx', 'قالب بوربوينت (potx)'), ('pdf', 'PDF كل شريحة صفحة'), ('png', 'صور PNG كل شريحة صورة'), ('txt', 'نص الشرائح وملاحظاتها')];
    final ok = await editorForm(
      context,
      'حفظ باسم',
      okText: 'حفظ',
      body: (set) => [
        formField(n, 'اسم الملف', key: 'psaveas_name'),
        for (final (v, t) in kinds) RadioListTile<String>(key: Key('psaveas_$v'), dense: true, contentPadding: EdgeInsets.zero, value: v, groupValue: ext, title: Text(t), onChanged: (x) => set(() => ext = x!)),
      ],
      ok: () => n.text.trim().isEmpty ? 'اكتب اسم الملف' : null,
    );
    final title = n.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').trim();
    formDrop([n]);
    if (ok && mounted) await export(ext, title);
  }

  Future<void> export(String ext, String title) async {
    try {
      if (count == 0 && ext != 'pptx' && ext != 'potx') return _snack('لا توجد شرائح');
      final b = await runWithProgress(context, 'جارٍ الحفظ…', () => exportAs(ext, title));
      if (b == null || !mounted) return;
      final out = await deliverOutputs(context, b, op: 'حفظ بصيغة ${ext.toUpperCase()}');
      if (ext == 'pptx' && out.isNotEmpty && mounted) {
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
    _commitNotes();
    final (w, c) = countSlideWords(pkg);
    final hidden = [for (var i = 0; i < count; i++) if (pkg.hidden(i)) i].length, notes = [for (var i = 0; i < count; i++) if (pkg.notesText(i).trim().isNotEmpty) i].length;
    final pics = pkg.parts.keys.where((k) => k.startsWith('ppt/media/')).length, cm = page;
    await editorInfo(context, 'معلومات العرض', [
      ('الاسم', prettyName(name)), ('الشرائح', showNumber('$count')), ('المخفية', showNumber('$hidden')), ('فيها ملاحظات', showNumber('$notes')), ('الكلمات', showNumber('$w')), ('الحروف', showNumber('$c')), //
      ('الصور والوسائط', showNumber('$pics')), ('مقاس الشريحة', '${formShort(cm.width / 28.3465)} × ${formShort(cm.height / 28.3465)} سم'), ('التخطيطات', showNumber('${pkg.layouts.length}')),
    ]);
  }

  // ───────── الشرائح ─────────

  /// اختيار تخطيط بصورته. [create] شريحة جديدة به، وإلا يتغير تخطيط الحالية.
  Future<void> layoutDialog({bool create = false}) async {
    final l = pkg.layouts, now = count == 0 ? null : pkg.layoutOf(_path);
    // الهاتف: صورتان في السطر
    final side = math.min(150.0, (MediaQuery.sizeOf(context).width - 144) / 2);
    final p = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(create ? 'شريحة جديدة' : 'تخطيط الشريحة'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: [
              for (final (i, (path, n, _)) in l.indexed)
                InkWell(
                  key: Key('layout_$i'),
                  onTap: () => Navigator.pop(ctx, path),
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: side,
                    child: Column(children: [
                      Container(
                        height: side * page.height / page.width,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(border: Border.all(color: !create && path == now ? Theme.of(ctx).colorScheme.primary : Theme.of(ctx).colorScheme.outlineVariant, width: !create && path == now ? 2.5 : 1), borderRadius: BorderRadius.circular(6)),
                        child: SlideView(slide: _rd.readPath(path, 1, layoutOnly: true), size: page, images: images, placeholders: true),
                      ),
                      Padding(padding: const EdgeInsets.only(top: 4), child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))],
      ),
    );
    if (p == null || !mounted) return;
    if (create) return addSlide(p);
    final l2 = _picks;
    op(() {
      for (final i in l2) {
        applyLayout(pkg, i, p);
      }
    }, deck: true);
  }

  Future<void> insertFromFile() async {
    final l = await pickStoredFiles(context, kinds: {FileKind.powerpoint}, multiple: false, title: 'اختر العرض الذي تأخذ منه الشرائح');
    if (l.isEmpty || !mounted) return;
    try {
      final src = PptxPkg(await File(l.first.path).readAsBytes()), rd = SlideReader(src);
      final (w, h) = src.size;
      if (!mounted) return;
      final on = <int>{for (var i = 0; i < src.slides.length; i++) i};
      var keep = false;
      final ok = await editorForm(
        context,
        'شرائح من «${prettyName(l.first.name)}»',
        okText: 'إدراج',
        width: 560,
        body: (set) => [
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < src.slides.length; i++)
              GestureDetector(
                key: Key('pfrom_$i'),
                onTap: () => set(() => on.contains(i) ? on.remove(i) : on.add(i)),
                child: Container(
                  width: 150,
                  height: 150 * h / w,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(border: Border.all(color: on.contains(i) ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant, width: on.contains(i) ? 3 : 1), borderRadius: BorderRadius.circular(6)),
                  child: Opacity(opacity: on.contains(i) ? 1 : 0.5, child: SlideView(slide: rd.read(i), size: Size(w, h), images: images)),
                ),
              ),
          ]),
          formSwitch('pfrom_keep', 'الاحتفاظ بتصميمها الأصلي', keep, (v) => set(() => keep = v)),
        ],
        ok: () => on.isEmpty ? 'اختر شريحة واحدة على الأقل' : null,
      );
      if (!ok || !mounted) return;
      final at = count == 0 ? 0 : cur + 1, seen = <String, String>{}, list = [...on]..sort();
      if (op(() {
        for (final (k, i) in list.indexed) {
          importSlide(pkg, src, i, at + k, keepLook: keep, seen: seen);
        }
      }, deck: true)) go(at, pane: true);
    } catch (e) {
      if (mounted) _snack('تعذّر فتح الملف: ${friendlyError(e)}');
    }
  }

  // ───────── النص ─────────

  Future<void> textColor() async {
    final h = await _color('لون الكتابة', now: look?.color.hex);
    if (h != null) styleText((r) => runColor(r, h.isEmpty ? null : h));
  }

  Future<void> highlight() async {
    final h = await _color('لون التظليل', now: look?.highlight);
    if (h != null) styleText((r) => runHighlight(r, h.isEmpty ? null : h));
  }

  Future<void> sizeInput() async {
    final c = formNumber(fontSize);
    final ok = await editorForm(context, 'حجم الخط', body: (_) => [formField(c, 'الحجم', key: 'pfont_size', number: true, ltr: true, autofocus: true)], ok: () => switch (formNum(c)) { final v? when v >= 1 && v <= 400 => null, _ => 'الحجم من 1 إلى 400' });
    final v = formNum(c);
    formDrop([c]);
    if (ok && v != null && mounted) setSize(v);
  }

  Future<void> spacingDialog() async {
    final p = para, line = formNumber(p?.line ?? 1), before = formNumber(p?.before ?? 0), after = formNumber(p?.after ?? 0);
    final ok = await editorForm(
      context,
      'تباعد الأسطر والفقرات',
      body: (_) => [
        formField(line, 'تباعد الأسطر (1 مفرد، 1.5، 2)', key: 'pspace_line', number: true, ltr: true),
        formPair(formField(before, 'قبل الفقرة (نقطة)', key: 'pspace_before', number: true, ltr: true), formField(after, 'بعد الفقرة (نقطة)', key: 'pspace_after', number: true, ltr: true)),
      ],
      ok: () => (formNum(line) ?? 0) < 0.3 || (formNum(line) ?? 9) > 5 ? 'تباعد الأسطر من 0.3 إلى 5' : ((formNum(before) ?? -1) < 0 || (formNum(after) ?? -1) < 0 ? 'اكتب أرقاماً موجبة' : null),
    );
    final v = (formNum(line), formNum(before), formNum(after));
    formDrop([line, before, after]);
    if (ok && mounted) paraText((x) => paraSpacing(x, line: v.$1, before: v.$2, after: v.$3));
  }

  Future<void> textBoxDialog() async {
    final s = selected.where((s) => s.text != null).firstOrNull, t = s?.text;
    if (s == null || t == null) return _snack('حدد شكلاً فيه نص');
    var fit = t.fit, wrap = t.wrap, vert = t.vert;
    final inset = formNumber(t.left / 28.3465);
    final ok = await editorForm(
      context,
      'مربع النص',
      body: (set) => [
        formPick('ملاءمة النص', fit, const [('none', 'بلا ملاءمة'), ('norm', 'تصغير النص ليبقى داخل الشكل'), ('shape', 'تكبير الشكل حسب النص')], (v) => set(() => fit = v), key: 'ptb_fit'),
        formPick('اتجاه النص', const {'horz', 'vert', 'vert270'}.contains(vert) ? vert : 'horz', const [('horz', 'أفقي'), ('vert', 'مدوّر 90° لليمين'), ('vert270', 'مدوّر 90° لليسار')], (v) => set(() => vert = v), key: 'ptb_vert'),
        formSwitch('ptb_wrap', 'التفاف النص داخل الشكل', wrap, (v) => set(() => wrap = v)),
        formField(inset, 'الهامش الداخلي (سم)', key: 'ptb_inset', number: true, ltr: true),
      ],
      ok: () => switch (formNum(inset)) { final v? when v >= 0 && v <= 10 => null, _ => 'الهامش من 0 إلى 10 سم' },
    );
    final v = formNum(inset);
    formDrop([inset]);
    if (!ok || !mounted) return;
    _leaves((x) => setTextBox(bodyOf(x.el), fit: fit, wrap: wrap, vert: vert, inset: v == null || (v * 28.3465 - t.left).abs() < 0.2 ? null : v * 28.3465), (x) => x.text != null);
    _afterStyle();
  }

  Future<void> linkDialog() async {
    if (_bodies.isEmpty) return _snack('حدد النص أو الشكل الذي يصير رابطاً');
    final (a, b) = range;
    final word = editing && a == b ? textSpot!.layout.word(caret) : (a, b);
    final c = TextEditingController(text: look?.link ?? '');
    final ok = await editorForm(context, 'ارتباط', body: (_) => [formField(c, 'العنوان (https://… أو بريد)', key: 'plink_url', ltr: true, autofocus: true), const Text('اتركه فارغاً لإزالة الارتباط.', style: TextStyle(fontSize: 12.5))]);
    var url = c.text.trim();
    formDrop([c]);
    if (!ok || !mounted) return;
    if (url.contains('@') && !url.contains(':')) url = 'mailto:$url';
    if (url.isNotEmpty && !url.contains(':')) url = 'https://$url';
    final l = _bodies;
    op(() {
      for (final x in l) {
        editing ? linkRuns(pkg, _path, x, word.$1, word.$2, url) : linkRuns(pkg, _path, x, 0, 0, url);
      }
    });
  }

  Future<void> symbolDialog() async {
    final s = await pickSymbol(context);
    if (s == null || !mounted) return;
    _typeIn(s);
  }

  /// يكتب نصاً في مكان المؤشر، أو في مربع نص جديد.
  void _typeIn(String t) {
    if (!editing && selected.length == 1 && selected.single.kind == PKind.shape) startEdit(selected.single);
    if (!editing) insertTextBox();
    if (editing) insertText(t);
  }

  Future<void> dateDialog() async {
    final l = dateChoices(DateTime.now());
    var i = 0;
    final ok = await editorForm(context, 'التاريخ والوقت', okText: 'إدراج', body: (set) => [for (final (k, (t, _)) in l.indexed) RadioListTile<int>(key: Key('pdate_$k'), dense: true, contentPadding: EdgeInsets.zero, value: k, groupValue: i, title: Text(t), onChanged: (v) => set(() => i = v!))]);
    if (ok && mounted) _typeIn(l[i].$1);
  }

  Future<void> footerDialog() async {
    if (count == 0) return;
    PShape? of(String t) => shapes.where((s) => s.ph == t).firstOrNull;
    var number = of('sldNum') != null, date = of('dt') != null, foot = of('ftr') != null, all = true, skip = false;
    final d = TextEditingController(text: of('dt')?.text?.paras.firstOrNull?.text ?? dateChoices(DateTime.now()).first.$1), f = TextEditingController(text: of('ftr')?.text?.paras.firstOrNull?.text ?? '');
    final ok = await editorForm(
      context,
      'رقم الشريحة والتذييل',
      body: (set) => [
        formSwitch('pfoot_num', 'رقم الشريحة', number, (v) => set(() => number = v)),
        formSwitch('pfoot_date', 'التاريخ', date, (v) => set(() => date = v)),
        if (date) formField(d, 'التاريخ', key: 'pfoot_date_text'),
        formSwitch('pfoot_text_on', 'نص التذييل', foot, (v) => set(() => foot = v)),
        if (foot) formField(f, 'النص', key: 'pfoot_text'),
        const Divider(),
        formSwitch('pfoot_all', 'على كل الشرائح', all, (v) => set(() => all = v)),
        if (all) formSwitch('pfoot_skip', 'بلا شريحة العنوان', skip, (v) => set(() => skip = v)),
      ],
    );
    final dt = d.text.trim(), ft = f.text.trim();
    formDrop([d, f]);
    if (!ok || !mounted) return;
    if (editing) endEdit();
    op(() {
      for (final (i, s) in pkg.slides.indexed) {
        if (!all && i != cur) continue;
        final off = all && skip && pkg.layouts.any((l) => l.$1 == pkg.layoutOf(s.path) && l.$3 == 'title');
        setSlideFooter(pkg, s.path, number: number && !off, date: date && !off && dt.isNotEmpty ? dt : null, footer: foot && !off && ft.isNotEmpty ? ft : null);
      }
    }, deck: true);
  }

  // ───────── الجدول والرسم والصورة ─────────

  Future<void> tableDialog({XmlElement? slot}) async {
    var cols = 4, rows = 4;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('جدول ${showNumber('$cols')} × ${showNumber('$rows')}'),
          content: SizedBox(
            width: 300,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (label, v, key, f) in [('الأعمدة', cols, 'cols', (int x) => cols = x), ('الصفوف', rows, 'rows', (int x) => rows = x)])
                Row(children: [
                  Expanded(child: Text(label)),
                  IconButton(key: Key('ptable_${key}_less'), tooltip: 'أقل', onPressed: v > 1 ? () => set(() => f(v - 1)) : null, icon: const Icon(Icons.remove_rounded)),
                  SizedBox(width: 34, child: Text(showNumber('$v'), textAlign: TextAlign.center)),
                  IconButton(key: Key('ptable_${key}_more'), tooltip: 'أكثر', onPressed: v < 40 ? () => set(() => f(v + 1)) : null, icon: const Icon(Icons.add_rounded)),
                ]),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')), FilledButton(key: const Key('form_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إدراج'))],
        ),
      ),
    );
    if (r != true || !mounted) return;
    final s = _slot(slot), h = math.min(rows * 30.0, page.height * 0.7);
    final b = s != null ? PBox(s.box.x, s.box.y, s.box.w, math.min(h, s.box.h)) : _place(page.width * 0.8, h);
    _insert(() => addTable(_root, [for (var i = 0; i < rows; i++) List.filled(cols, '')], b), drop: s?.el);
    if (selected.isNotEmpty) startEdit(selected.single, cell: (0, 0));
  }

  Future<void> chartDialog({XmlElement? slot}) async {
    final was = selected.length == 1 && selected.single.kind == PKind.chart ? selected.single : null, m = was?.chart;
    final rows = m == null
        ? const [['الشهر', 'المبيعات', 'المشتريات'], ['كانون الثاني', '120', '90'], ['شباط', '150', '110'], ['آذار', '90', '70']]
        : [
            ['', for (final s in m.series) s.name],
            for (final (i, c) in m.cats.indexed) [c, for (final s in m.series) i < s.values.length && s.values[i] != null ? formShort(s.values[i]!) : ''],
          ];
    final data = TextEditingController(text: rows.map((r) => r.join('\t')).join('\n')), title = TextEditingController(text: m?.title ?? '');
    var kind = m == null ? ChartKind.column : ChartKind.values.firstWhere((k) => k.name == m.type.name, orElse: () => ChartKind.column);
    List<List<String>> parse() => [for (final r in parseChartRows(data.text)) [for (final c in r) westernDigits(c)]];
    final ok = await editorForm(
      context,
      m == null ? 'رسم بياني' : 'بيانات الرسم',
      okText: m == null ? 'إدراج' : 'تطبيق',
      width: 520,
      body: (set) => [
        formPick('النوع', kind, const [(ChartKind.column, 'أعمدة'), (ChartKind.stacked, 'أعمدة مكدّسة'), (ChartKind.bar, 'أشرطة'), (ChartKind.line, 'خطوط'), (ChartKind.area, 'مساحة'), (ChartKind.pie, 'دائرة'), (ChartKind.doughnut, 'حلقة')], (v) => set(() => kind = v), key: 'pchart_kind'),
        formField(title, 'العنوان', key: 'pchart_title'),
        formField(data, 'البيانات: أول سطر العناوين، ثم سطر لكل صف، والفاصل مسافتان أو ; أو جدولة', key: 'pchart_data', lines: 7),
      ],
      ok: () {
        try {
          final own = PptxPkg(newDeck());
          addChartShape(own, own.slides.first.path, kind, parse(), title.text, const PBox(0, 0, 10, 10));
          return null;
        } catch (e) {
          return friendlyError(e);
        }
      },
    );
    final d = parse(), n = title.text.trim();
    formDrop([data, title]);
    if (!ok || !mounted) return;
    final s = was ?? _slot(slot), b = s?.box ?? _place(page.width * 0.6, page.height * 0.6);
    _insert(() => addChartShape(pkg, _path, kind, d, n, b), deck: true, drop: s?.el);
  }

  Future<void> drawInk() async {
    if (count == 0) return;
    final r = await Navigator.push<DrawingResult>(context, MaterialPageRoute(builder: (_) => const DrawingScreen()));
    if (r != null && mounted) await insertPicture(data: r.png);
  }

  Future<void> changePicture() async {
    final s = selected.where((s) => s.kind == PKind.picture).firstOrNull;
    if (s == null) return _snack('حدد صورة أولاً');
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (x == null || !mounted) return;
      final d = await compute(preparePicture, await x.readAsBytes());
      if (!mounted) return;
      if (d == null) return _snack('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.');
      final im = await decodeImageFromList(d), k = im.height / im.width;
      im.dispose();
      op(() {
        replacePicture(pkg, _path, s.el, d);
        setBox(s.el, PBox(s.box.x, s.box.y, s.box.w, s.box.w * k, rot: s.box.rot, flipH: s.box.flipH, flipV: s.box.flipV));
      }, deck: true);
    } catch (e) {
      if (mounted) _snack('تعذّر تغيير الصورة: ${friendlyError(e)}');
    }
  }

  /// قص الصورة: كم يُحذف من كل جهة، والمعاينة مباشرة.
  Future<void> cropDialog() async {
    final s = selected.where((s) => s.kind == PKind.picture && s.image != null).firstOrNull;
    if (s == null) return _snack('حدد صورة أولاً');
    var (l, t, r, b) = s.crop;
    // مقاس الصورة كاملة بنفس تكبيرها الحالي
    final fw = s.box.w / math.max(0.02, 1 - l - r), fh = s.box.h / math.max(0.02, 1 - t - b);
    final ok = await editorForm(
      context,
      'قص الصورة',
      okText: 'قص',
      width: 440,
      body: (set) => [
        SizedBox(height: 210, child: Center(child: AspectRatio(aspectRatio: fw / fh, child: CustomPaint(painter: _CropPainter(images, s.image!, (l, t, r, b)))))),
        for (final (n, k, v, f) in [('من اليمين', 'r', r, (double x) => r = x), ('من اليسار', 'l', l, (double x) => l = x), ('من الأعلى', 't', t, (double x) => t = x), ('من الأسفل', 'b', b, (double x) => b = x)])
          Row(children: [SizedBox(width: 76, child: Text(n)), Expanded(child: Slider(key: Key('pcrop_$k'), value: v.clamp(0, 0.9), max: 0.9, onChanged: (x) => set(() => f(x)))), SizedBox(width: 40, child: Text('${(v * 100).round()}%', style: const TextStyle(fontSize: 12)))]),
      ],
      ok: () => l + r > 0.95 || t + b > 0.95 ? 'لا يبقى شيء من الصورة' : null,
    );
    if (!ok || !mounted) return;
    final (l0, t0, _, _) = s.crop;
    op(() {
      cropPicture(s.el, (l, t, r, b));
      setBox(s.el, PBox(s.box.x + (l - l0) * fw, s.box.y + (t - t0) * fh, fw * (1 - l - r), fh * (1 - t - b), rot: s.box.rot, flipH: s.box.flipH, flipV: s.box.flipV));
    });
  }

  // ───────── الجدول المحدد ─────────

  PShape? get _tbl => selected.length == 1 && selected.single.table != null ? selected.single : null;

  void _tableOp(void Function(PShape s, int r1, int r2, int c1, int c2) f, {bool keep = true}) {
    final s = _tbl;
    if (s == null) return _snack('ضع المؤشر في الجدول أولاً');
    final (r1, r2, c1, c2) = cells(s);
    final at = cellA;
    if (editing) endEdit(keep: true);
    if (op(() => f(s, r1, r2, c1, c2)) && keep && at != null) {
      final t = shapeOf(s.el)?.table;
      if (t != null) selectCells((at.$1.clamp(0, t.rows.length - 1), at.$2.clamp(0, t.cols.length - 1)), (at.$1.clamp(0, t.rows.length - 1), at.$2.clamp(0, t.cols.length - 1)));
    }
  }

  void _rowCol({required bool row, required bool after}) => _tableOp((s, r1, r2, c1, c2) => row ? tableRowAdd(s.el, after ? r2 : r1, below: after) : tableColAdd(s.el, after ? c2 : c1, after: after));
  void _rowColDel({required bool row}) => _tableOp((s, r1, r2, c1, c2) {
        for (var k = row ? r2 : c2; k >= (row ? r1 : c1); k--) {
          row ? tableRowDel(s.el, k) : tableColDel(s.el, k);
        }
      });

  /// دمج كل الخلايا المحددة، أو الخلية مع التالية (أو التي تحتها إذا كانت في آخر الصف).
  void _merge({bool down = false}) => _tableOp((s, r1, r2, c1, c2) {
        if (r1 == r2 && c1 == c2) return tableCellMerge(s.el, r1, c1, down: down);
        int span(int r, String a) => int.tryParse(s.table!.rows[r][c1].el.getAttribute(a) ?? '') ?? 1;
        for (var r = r1; r <= r2; r++) {
          while (span(r, 'gridSpan') < c2 - c1 + 1) {
            tableCellMerge(s.el, r, c1, down: false);
          }
        }
        while (span(r1, 'rowSpan') < r2 - r1 + 1) {
          tableCellMerge(s.el, r1, c1, down: true);
        }
      });

  Future<void> _cellColor() async {
    final s = _tbl;
    if (s == null) return;
    final h = await _color('لون الخلية');
    if (h == null || !mounted) return;
    _tableOp((s, r1, r2, c1, c2) {
      for (var r = r1; r <= r2; r++) {
        for (var c = c1; c <= c2; c++) {
          cellFill(s.table!.rows[r][c].el, h.isEmpty ? null : h);
        }
      }
    });
  }

  // ───────── الشكل المحدد ─────────

  bool _box(PShape s) => s.kind == PKind.shape || s.kind == PKind.picture;

  Future<void> fillColor() async {
    final h = await _color('تعبئة الشكل', now: selected.firstOrNull?.fill?.color?.hex);
    if (h != null && mounted) _leaves((s) => setFill(s.el, h.isEmpty ? null : h), (s) => s.kind == PKind.shape);
  }

  Future<void> gradientDialog({bool background = false}) async {
    var a = _accent, b = 'FFFFFF', angle = 90.0, all = false;
    final f = background ? slide?.background : selected.firstOrNull?.fill;
    if (f != null && f.stops.length > 1) (a, b, angle) = (f.stops.first.$2.hex, f.stops.last.$2.hex, f.angle);
    final ok = await editorForm(
      context,
      background ? 'خلفية متدرجة' : 'تعبئة متدرجة',
      body: (set) => [
        Container(height: 70, margin: const EdgeInsets.only(bottom: 8), decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.black26), gradient: LinearGradient(transform: GradientRotation(angle * math.pi / 180), begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [hexColor(a), hexColor(b)]))),
        formColor(context, 'اللون الأول', a, (h) => set(() => a = h ?? a), key: 'pgrad_a', palette: [..._themeSix, ...paletteHex], allowNone: false),
        formColor(context, 'اللون الثاني', b, (h) => set(() => b = h ?? b), key: 'pgrad_b', palette: [..._themeSix, ...paletteHex], allowNone: false),
        formPick('الاتجاه', angle, {for (final x in const [(0.0, 'من اليسار إلى اليمين'), (180.0, 'من اليمين إلى اليسار'), (90.0, 'من الأعلى إلى الأسفل'), (270.0, 'من الأسفل إلى الأعلى'), (45.0, 'مائل')]) x, if (!const [0.0, 180.0, 90.0, 270.0, 45.0].contains(angle)) (angle, '${angle.round()}°')}.toList(), (v) => set(() => angle = v), key: 'pgrad_angle'),
        if (background) formSwitch('pgrad_all', 'على كل الشرائح', all, (v) => set(() => all = v)),
      ],
    );
    if (!ok || !mounted) return;
    if (background) {
      _background(all: all, hex: a, to: b, angle: angle);
    } else {
      _leaves((s) => setFill(s.el, a, to: b, angle: angle), (s) => s.kind == PKind.shape);
    }
  }

  Future<void> lineDialog() async {
    final s = selected.firstOrNull;
    if (s == null) return _snack('حدد شكلاً أولاً');
    final isLine = s.kind == PKind.line, now = s.line;
    String? hex = now?.color.hex ?? (isLine ? '404040' : null);
    var dash = deckDashes.any((d) => d.$1 == now?.dash) ? now!.dash : 'solid', head = now?.head ?? 'none', tail = now?.tail ?? 'none';
    final w = formNumber(now?.width ?? 1);
    const ends = [('none', 'بلا'), ('triangle', 'سهم'), ('arrow', 'سهم مفتوح'), ('stealth', 'سهم رفيع'), ('oval', 'دائرة')];
    final ok = await editorForm(
      context,
      isLine ? 'شكل الخط' : 'إطار الشكل',
      body: (set) => [
        formColor(context, 'اللون', hex, (h) => set(() => hex = h), key: 'pline_color', palette: [..._themeSix, ...paletteHex], allowNone: !isLine),
        formField(w, 'السمك (نقطة)', key: 'pline_width', number: true, ltr: true),
        formPick('النمط', dash, deckDashes, (v) => set(() => dash = v), key: 'pline_dash'),
        if (isLine) formPair(formPick('البداية', ends.any((e) => e.$1 == head) ? head : 'none', ends, (v) => set(() => head = v), key: 'pline_head'), formPick('النهاية', ends.any((e) => e.$1 == tail) ? tail : 'none', ends, (v) => set(() => tail = v), key: 'pline_tail')),
      ],
      ok: () => switch (formNum(w)) { final v? when v > 0 && v <= 60 => null, _ => 'السمك من 0.25 إلى 60' },
    );
    final v = formNum(w);
    formDrop([w]);
    if (!ok || !mounted) return;
    _leaves((s) => setOutline(s.el, hex, width: v, dash: dash, head: isLine ? head : null, tail: isLine ? tail : null), (s) => _box(s) || s.kind == PKind.line);
  }

  Future<void> sizeDialog() async {
    final s = selected.firstOrNull;
    if (s == null) return _snack('حدد شكلاً أولاً');
    if (inGroup) return _snack('المكان والحجم للمجموعة كلها');
    const cm = 28.3465;
    final b = s.box, w = formNumber(b.w / cm), h = formNumber(b.h / cm), x = formNumber(b.x / cm), y = formNumber(b.y / cm), r = formNumber(b.rot), alt = TextEditingController(text: s.label);
    var keep = s.kind == PKind.picture;
    final ok = await editorForm(
      context,
      'الحجم والمكان',
      body: (set) => [
        formPair(formField(w, 'العرض (سم)', key: 'psize_w', number: true, ltr: true), formField(h, 'الارتفاع (سم)', key: 'psize_h', number: true, ltr: true)),
        formSwitch('psize_keep', 'تثبيت النسبة (يُحسب الارتفاع من العرض)', keep, (v) => set(() => keep = v)),
        formPair(formField(x, 'من اليسار (سم)', key: 'psize_x', number: true, ltr: true), formField(y, 'من الأعلى (سم)', key: 'psize_y', number: true, ltr: true)),
        if (s.kind != PKind.table && s.kind != PKind.chart) formField(r, 'الدوران (درجة)', key: 'psize_r', number: true, ltr: true),
        formField(alt, 'وصف الشكل (لقارئ الشاشة)', key: 'psize_alt'),
      ],
      ok: () => [w, h, x, y, r].any((c) => formNum(c) == null) ? 'اكتب أرقاماً' : (formNum(w)! < 0 || formNum(h)! < 0 || formNum(w)! > 200 || formNum(h)! > 200 ? 'الحجم من 0 إلى 200 سم' : null),
    );
    final v = [w, h, x, y, r].map((c) => formNum(c) ?? 0).toList(), t = alt.text.trim();
    formDrop([w, h, x, y, r, alt]);
    if (!ok || !mounted) return;
    op(() {
      final nw = v[0] * cm;
      setBox(s.el, PBox(v[2] * cm, v[3] * cm, nw, keep && b.w > 0 ? b.h * nw / b.w : v[1] * cm, rot: v[4] % 360, flipH: b.flipH, flipV: b.flipV));
      final c = elems(s.el, 'cNvPr').first;
      t.isEmpty ? c.removeAttribute('descr') : c.setAttribute('descr', t);
    });
    _fit(s.el);
    setState(() {});
  }

  Future<String?> pickShape(String title) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (g, l) in deckShapes) ...[
                  Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text(g, style: const TextStyle(fontWeight: FontWeight.w700))),
                  Wrap(children: [for (final (p, n) in l) Tooltip(message: n, child: InkWell(key: Key('pshape_$p'), borderRadius: BorderRadius.circular(8), onTap: () => Navigator.pop(ctx, p), child: SizedBox(width: 50, height: 46, child: Center(child: ShapeIcon(p)))))]),
                ],
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))],
        ),
      );

  Future<void> shapesDialog() async {
    final p = await pickShape('أشكال');
    if (p != null && mounted) insertShape(p);
  }

  Future<void> changeShape() async {
    final p = await pickShape('تغيير الشكل');
    if (p != null && mounted) _leaves((s) => setGeom(s.el, p), _box);
  }

  // ───────── التصميم ─────────

  void _background({required bool all, String? hex, String? to, double angle = 90, Uint8List? image}) => op(() {
        for (final (i, s) in pkg.slides.indexed) {
          if (all || picked.contains(i) || i == cur) setBackground(pkg, s.path, hex: hex, to: to, angle: angle, image: image);
        }
      }, deck: true);

  Future<void> backgroundDialog() async {
    if (count == 0) return;
    final what = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('خلفية الشريحة'), children: [
        for (final (k, i, t) in const [('color', Icons.format_color_fill_rounded, 'لون واحد'), ('gradient', Icons.gradient_rounded, 'لونان متدرجان'), ('image', Icons.image_outlined, 'صورة'), ('none', Icons.format_color_reset_rounded, 'خلفية القالب')])
          SimpleDialogOption(key: Key('pbg_$k'), onPressed: () => Navigator.pop(ctx, k), child: Row(children: [Icon(i), const SizedBox(width: 14), Text(t)])),
      ]),
    );
    if (what == null || !mounted) return;
    if (what == 'gradient') return gradientDialog(background: true);
    String? hex;
    Uint8List? image;
    if (what == 'color') {
      hex = await _color('لون الخلفية', now: slide?.background.color?.hex, none: false);
      if (hex == null) return;
    }
    if (what == 'image') {
      try {
        final x = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (x == null) return;
        image = await compute(preparePicture, await x.readAsBytes());
        if (image == null && mounted) return _snack('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.');
      } catch (e) {
        if (mounted) _snack('تعذّر فتح الصورة: ${friendlyError(e)}');
        return;
      }
    }
    if (!mounted) return;
    final all = count == 1 ? false : await _askAll('الخلفية');
    if (all != null && mounted) _background(all: all, hex: hex, image: image);
  }

  Future<bool?> _askAll(String what) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(title: Text(what), content: const Text('أين تُطبّق؟'), actions: [
          TextButton(key: const Key('pall_no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('الشريحة المحددة')),
          FilledButton(key: const Key('pall_yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('كل الشرائح')),
        ]),
      );

  void applyTheme(int i) {
    final (n, c, f) = slideThemes[i];
    if (op(() => applySlideTheme(pkg, c, f), deck: true)) _snack('طُبّقت سمة «$n» على كل الشرائح');
  }

  Future<void> deckFont() async {
    final f = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(title: const Text('خط العرض كله'), children: [for (final f in editorFonts) SimpleDialogOption(key: Key('pdeckfont_$f'), onPressed: () => Navigator.pop(ctx, f), child: Text(f, style: TextStyle(fontFamily: f, fontSize: 16)))]));
    if (f == null || !mounted) return;
    op(() => applySlideTheme(pkg, const [], f), deck: true);
  }

  Future<void> slideSizeDialog() async {
    const sizes = [('16:9', 960.0, 540.0, 'عريضة 16:9'), ('4:3', 720.0, 540.0, 'قياسية 4:3'), ('16:10', 720.0, 450.0, '16:10'), ('a4', 780.0, 540.0, 'ورقة A4'), ('own', 0.0, 0.0, 'مقاس مخصص')];
    var kind = sizes.firstWhere((s) => (s.$2 / s.$3 - page.width / page.height).abs() < 0.01 && s.$2 > 0, orElse: () => sizes.last).$1, tall = page.height > page.width;
    final w = formNumber(page.width / 28.3465), h = formNumber(page.height / 28.3465);
    final ok = await editorForm(
      context,
      'حجم الشريحة',
      body: (set) => [
        for (final (k, _, _, t) in sizes) RadioListTile<String>(key: Key('pss_$k'), dense: true, contentPadding: EdgeInsets.zero, value: k, groupValue: kind, title: Text(t), onChanged: (v) => set(() => kind = v!)),
        if (kind == 'own') formPair(formField(w, 'العرض (سم)', key: 'pss_w', number: true, ltr: true), formField(h, 'الارتفاع (سم)', key: 'pss_h', number: true, ltr: true)) else formSwitch('pss_tall', 'عمودية', tall, (v) => set(() => tall = v)),
        const Text('المحتوى يُضبط بنفس النسبة ويبقى في الوسط.', style: TextStyle(fontSize: 12.5)),
      ],
      ok: () => kind == 'own' && [w, h].any((c) => (formNum(c) ?? 0) < 2.6 || (formNum(c) ?? 0) > 142) ? 'المقاس من 2.6 إلى 142 سم' : null,
    );
    final own = ((formNum(w) ?? 1) * 28.3465, (formNum(h) ?? 1) * 28.3465);
    formDrop([w, h]);
    if (!ok || !mounted) return;
    final (_, a, b, _) = sizes.firstWhere((s) => s.$1 == kind);
    final (nw, nh) = kind == 'own' ? own : (tall ? (b, a) : (a, b));
    op(() => pkg.resize(nw, nh), deck: true);
    _stage.currentState?.resetPan();
  }

  // ───────── الانتقالات والحركات ─────────

  (String, String, double?) get _trans => count == 0 ? ('', 'med', null) : transitionOf(_root);

  void _setTrans({String? kind, String? speed, double? Function()? after, bool all = false}) {
    if (count == 0) return;
    final (k, s, a) = _trans;
    final l = all ? [for (var i = 0; i < count; i++) i] : _picks;
    op(() {
      for (final i in l) {
        setTransition(pkg.xml(pkg.slides[i].path)!.rootElement, kind ?? k, speed: speed ?? s, after: after == null ? a : after());
      }
    }, deck: true);
  }

  Future<void> _autoAdvance() async {
    final c = formNumber(_trans.$3 ?? 5);
    var on = _trans.$3 != null, all = false;
    final ok = await editorForm(
      context,
      'الانتقال التلقائي',
      body: (set) => [
        formSwitch('pauto_on', 'ينتقل وحده بعد مدة', on, (v) => set(() => on = v)),
        if (on) formField(c, 'المدة بالثواني', key: 'pauto_sec', number: true, ltr: true),
        formSwitch('pauto_all', 'على كل الشرائح', all, (v) => set(() => all = v)),
      ],
      ok: () => on && ((formNum(c) ?? 0) <= 0 || formNum(c)! > 3600) ? 'اكتب المدة بالثواني' : null,
    );
    final v = formNum(c);
    formDrop([c]);
    if (ok && mounted) _setTrans(after: () => on ? v : null, all: all);
  }

  List<SlideAnim> get _anims => count == 0 ? const [] : animsOf(_root);

  void _setAnim(String? effect, {bool? click, double? seconds}) {
    final l = selected;
    if (l.isEmpty) return _snack('حدد شكلاً أولاً');
    op(() {
      final now = [...animsOf(_root)];
      for (final s in l) {
        final i = now.indexWhere((a) => a.shape == s.id), was = i < 0 ? null : now[i];
        if (effect == '') {
          if (i >= 0) now.removeAt(i);
          continue;
        }
        final a = SlideAnim(s.id, effect ?? was?.effect ?? 'fade', click: click ?? was?.click ?? true, seconds: seconds ?? was?.seconds ?? 0.5);
        i < 0 ? now.add(a) : now[i] = a;
      }
      setAnims(_root, now);
    });
  }

  Future<void> animList() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final l = _anims;
        void put(List<SlideAnim> n) {
          op(() => setAnims(_root, n));
          set(() {});
        }

        return AlertDialog(
          title: const Text('ترتيب الحركات'),
          content: SizedBox(
            width: 440,
            child: l.isEmpty
                ? const Text('لا توجد حركات في هذه الشريحة. حدد شكلاً ثم اختر حركة.')
                : ListView(shrinkWrap: true, children: [
                    for (final (i, a) in l.indexed)
                      ListTile(
                        key: Key('panim_$i'),
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(radius: 14, child: Text(showNumber('${i + 1}'), style: const TextStyle(fontSize: 12))),
                        title: Text(_shapeName(a.shape), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${slideEffects.firstWhere((e) => e.$1 == a.effect, orElse: () => slideEffects[1]).$2} — ${a.click ? 'عند النقر' : 'مع السابق'}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(key: Key('panim_up_$i'), tooltip: 'أبكر', onPressed: i == 0 ? null : () => put([...l]..removeAt(i)..insert(i - 1, a)), icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
                          IconButton(tooltip: 'أبعد', onPressed: i == l.length - 1 ? null : () => put([...l]..removeAt(i)..insert(i + 1, a)), icon: const Icon(Icons.arrow_downward_rounded, size: 20)),
                          IconButton(key: Key('panim_del_$i'), tooltip: 'حذف', onPressed: () => askEditorDelete(ctx, 'الحركة', () => put([...l]..removeAt(i))), icon: const DangerIcon(Icons.delete_outline_rounded, size: 20)),
                        ]),
                      ),
                  ]),
          ),
          actions: [FilledButton(key: const Key('panim_close'), onPressed: () => Navigator.pop(ctx), child: const Text('تم'))],
        );
      }),
    );
  }

  String _shapeName(int id) {
    final s = shapes.where((s) => s.id == id).firstOrNull, t = s?.text?.paras.map((p) => p.text).join(' ').trim() ?? '';
    return t.isNotEmpty ? t : (s?.name ?? 'شكل $id');
  }

  // ───────── المراجعة ─────────

  Future<void> proofread() async {
    if (editing) endEdit();
    // كل فقرة في كل الشرائح، ومكانها
    final at = <(XmlElement, int, int)>[], texts = <String>[];
    for (final s in pkg.slides) {
      for (final b in elems(pkg.xml(s.path)!, 'txBody')) {
        var pos = 0;
        for (final l in bodyText(b).split('\n')) {
          if (l.trim().length > 1) {
            at.add((b, pos, pos + l.length));
            texts.add(l);
          }
          pos += l.length + 1;
        }
      }
    }
    if (texts.isEmpty) return _snack('لا يوجد نص للتدقيق');
    final r = await proofreadTexts(context, texts);
    if (r == null || !mounted) return;
    if (op(() {
      for (final x in [...r]..sort((a, b) => b.index - a.index)) {
        final (b, i, e) = at[x.index];
        replaceBodyText(b, bodyText(b).replaceRange(i, e, x.after));
      }
    }, deck: true)) _snack('طُبّق ${showNumber(countAr(r.length, one: 'تصحيح واحد', two: 'تصحيحان', few: 'تصحيحات', many: 'تصحيحاً'))}');
  }

  Future<void> addComment() async {
    if (count == 0) return;
    final c = TextEditingController();
    final ok = await editorForm(context, 'تعليق على الشريحة', okText: 'إضافة', body: (_) => [formField(c, 'التعليق', key: 'pcomment_text', lines: 3, autofocus: true)], ok: () => c.text.trim().isEmpty ? 'اكتب التعليق' : null);
    final t = c.text.trim();
    formDrop([c]);
    if (ok && mounted && op(() => addSlideComment(pkg, _path, 'نيكسا', t), deck: true)) _snack('أُضيف التعليق');
  }

  Future<void> commentsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final l = [for (final (i, s) in pkg.slides.indexed) for (final c in slideComments(pkg, s.path)) (i, c)];
        return AlertDialog(
          title: const Text('التعليقات'),
          content: SizedBox(
            width: 460,
            child: l.isEmpty
                ? const Text('لا توجد تعليقات.')
                : ListView(shrinkWrap: true, children: [
                    for (final (k, (i, c)) in l.indexed)
                      ListTile(
                        key: Key('pcomment_$k'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(c.text),
                        subtitle: Text('شريحة ${showNumber('${i + 1}')}${c.author.isEmpty ? '' : ' — ${c.author}'}'),
                        onTap: () {
                          Navigator.pop(ctx);
                          go(i);
                        },
                        trailing: IconButton(
                          key: Key('pcomment_del_$k'),
                          tooltip: 'حذف',
                          onPressed: () => askEditorDelete(ctx, 'التعليق', () {
                            op(() => c.el.parent!.children.remove(c.el), deck: true);
                            set(() {});
                          }),
                          icon: const DangerIcon(Icons.delete_outline_rounded),
                        ),
                      ),
                  ]),
          ),
          actions: [FilledButton(key: const Key('pcomment_close'), onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        );
      }),
    );
  }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.images, this.data, this.crop) : super(repaint: images);
  final SlideImages images;
  final Uint8List data;
  final (double, double, double, double) crop;

  @override
  void paint(Canvas c, Size s) {
    final im = images.get(data);
    if (im == null) return;
    final (l, t, r, b) = crop;
    final all = Offset.zero & s;
    c.drawImageRect(im, Offset.zero & Size(im.width.toDouble(), im.height.toDouble()), all, Paint()..filterQuality = FilterQuality.medium);
    final keep = Rect.fromLTRB(s.width * l, s.height * t, s.width * (1 - r), s.height * (1 - b));
    c.drawPath(Path.combine(PathOperation.difference, Path()..addRect(all), Path()..addRect(keep)), Paint()..color = const Color(0xA6000000));
    c.drawRect(
        keep,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFE5B34B));
  }

  @override
  bool shouldRepaint(_CropPainter o) => o.crop != crop;
}
