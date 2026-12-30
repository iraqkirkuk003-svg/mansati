// ignore_for_file: invalid_use_of_protected_member
part of 'word_editor_screen.dart';

const _shapes = [
  ('rect', 'مستطيل'), ('roundRect', 'مستطيل بزوايا دائرية'), ('ellipse', 'بيضوي'), ('diamond', 'معيّن'), ('triangle', 'مثلث'), ('hexagon', 'سداسي'), //
  ('rightArrow', 'سهم لليمين'), ('leftArrow', 'سهم لليسار'), ('upArrow', 'سهم للأعلى'), ('downArrow', 'سهم للأسفل'), ('star5', 'نجمة'), ('parallelogram', 'متوازي أضلاع'), ('homePlate', 'لافتة'), ('plus', 'زائد'),
];

const _lists = [(PList.bullet, '• نقاط'), (PList.check, '✓ علامة صح'), (PList.dash, '- شرطة'), (PList.number, '1. 2. 3.'), (PList.alpha, 'أ) ب) ت)'), (PList.roman, 'I. II. III.'), (PList.multi, '1.1 متعدد المستويات')];

/// تبويبات محرر وورد بترتيب وورد: ملف، الصفحة الرئيسية، إدراج، تصميم، تخطيط، مراجع، مراسلات، مراجعة، عرض، ثم أدوات العنصر المحدد.
extension _Tabs on WordEditorScreenState {
  Widget _toggle(String key, IconData icon, String tip, bool on, VoidCallback f) => RibbonIcon(key: Key(key), icon, tip, f, on: on);

  Widget _fileBar() => RibbonBar([
        RibbonGroup('الملف', [
          RibbonAction(key: const Key('wed_new'), Icons.note_add_outlined, 'جديد', () => openOther(blank: true)),
          RibbonAction(key: const Key('wed_open'), Icons.folder_open_rounded, 'فتح', () => openOther(blank: false)),
        ]),
        RibbonGroup('الحفظ', [
          RibbonAction(key: const Key('wed_save2'), Icons.save_rounded, 'حفظ', save),
          RibbonAction(key: const Key('wed_saveas'), Icons.save_as_rounded, 'حفظ باسم وصيغة', saveAsDialog),
        ]),
        RibbonGroup('الإخراج', [
          RibbonAction(key: const Key('wed_print2'), Icons.print_rounded, 'طباعة', printDoc),
          RibbonAction(key: const Key('wed_pdf'), Icons.picture_as_pdf_rounded, 'PDF', () => _export('pdf', baseName(name))),
          RibbonAction(key: const Key('wed_share'), Icons.share_rounded, 'مشاركة', shareFile),
        ]),
        RibbonGroup('معلومات', [
          RibbonAction(key: const Key('wed_info'), Icons.info_outline_rounded, 'خصائص المستند', infoDialog),
          RibbonAction(key: const Key('wed_close'), Icons.close_rounded, 'إغلاق', () => Navigator.maybePop(context)),
        ]),
      ]);

  Widget _homeBar() {
    final s = curStyle, p = current, look = doc!.styleLook(p?.p.styleId), pl = doc!.paraLook(p?.p.styleId).p;
    final size = s.size ?? look.size, ps = p?.p ?? const PStyle(), align = ps.align ?? pl.align ?? PAlign.start;
    return RibbonBar([
      RibbonGroup('الحافظة', [
        RibbonIcon(key: const Key('wed_paste'), Icons.content_paste_rounded, 'لصق (Ctrl+V)', paste),
        RibbonIcon(key: const Key('wed_paste_plain'), Icons.content_paste_go_rounded, 'لصق النص فقط', () => paste(plain: true)),
        RibbonIcon(key: const Key('wed_copy'), Icons.content_copy_rounded, 'نسخ (Ctrl+C)', copySel),
        RibbonIcon(key: const Key('wed_cut'), Icons.content_cut_rounded, 'قص (Ctrl+X)', () => copySel(cut: true)),
        RibbonIcon(key: const Key('wed_painter'), Icons.format_paint_rounded, 'نسخ التنسيق', _pickBrush, on: _brush != null),
      ]),
      RibbonGroup('الخط', [
        RibbonMenu<String>(key: const Key('wed_font'), tip: 'نوع الخط', text: s.font ?? look.font ?? 'الخط', onPick: (f) => styleSel((x) => x.copyWith(font: f)), items: [for (final f in editorFonts) (f, Text(f, style: TextStyle(fontFamily: f)))]),
        RibbonMenu<double>(
          key: const Key('wed_size'),
          tip: 'حجم الخط',
          text: size == null ? 'الحجم' : size.toStringAsFixed(size % 1 == 0 ? 0 : 1),
          onPick: (v) => styleSel((x) => x.copyWith(size: v)),
          items: [for (final v in editorSizes) (v, Text('${v.round()}'))],
        ),
        RibbonIcon(key: const Key('wed_grow'), Icons.text_increase_rounded, 'تكبير الخط (Ctrl+])', () => growFont(1)),
        RibbonIcon(key: const Key('wed_shrink'), Icons.text_decrease_rounded, 'تصغير الخط (Ctrl+[)', () => growFont(-1)),
        RibbonMenu<String>(
          key: const Key('wed_case'),
          tip: 'تغيير الحروف والأرقام',
          text: '',
          icon: Icons.text_fields_rounded,
          onPick: changeText,
          items: const [('upper', Text('UPPERCASE')), ('lower', Text('lowercase')), ('title', Text('Capitalize Each Word')), ('sentence', Text('Sentence case')), ('toggle', Text('tOGGLE cASE')), ('ar', Text('الأرقام: ١٢٣')), ('en', Text('الأرقام: 123')), ('tashkeel', Text('حذف التشكيل')), ('tatweel', Text('حذف التطويل (ـ)')), ('spaces', Text('حذف الفراغات الزائدة'))],
        ),
        _toggle('wed_bold', Icons.format_bold_rounded, 'عريض (Ctrl+B)', boldNow, toggleBold),
        _toggle('wed_italic', Icons.format_italic_rounded, 'مائل (Ctrl+I)', italicNow, toggleItalic),
        _toggle('wed_underline', Icons.format_underline_rounded, 'تسطير (Ctrl+U)', s.underline && !s.dbl, () => styleSel((x) => s.underline && !s.dbl ? x.copyWith(underline: false) : x.copyWith(underline: true, dbl: false))),
        _toggle('wed_dunderline', Icons.border_bottom_rounded, 'تسطير مزدوج', s.underline && s.dbl, () => styleSel((x) => s.dbl ? x.copyWith(underline: false) : x.copyWith(underline: true, dbl: true))),
        _toggle('wed_strike', Icons.format_strikethrough_rounded, 'يتوسطه خط', s.strike, () => styleSel((x) => x.copyWith(strike: !s.strike))),
        _toggle('wed_super', Icons.superscript_rounded, 'مرتفع', s.script == 'superscript', () => styleSel((x) => x.copyWith(script: s.script == 'superscript' ? '' : 'superscript'))),
        _toggle('wed_sub', Icons.subscript_rounded, 'منخفض', s.script == 'subscript', () => styleSel((x) => x.copyWith(script: s.script == 'subscript' ? '' : 'subscript'))),
        RibbonIcon(key: const Key('wed_highlight'), Icons.border_color_rounded, 'تظليل النص', () async {
          final h = await pickColor('لون التظليل', now: s.highlight);
          if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearHighlight: true) : x.copyWith(highlight: h));
        }, color: hexColor(s.highlight ?? 'FFFFFF')),
        RibbonIcon(key: const Key('wed_color'), Icons.format_color_text_rounded, 'لون الكتابة', () async {
          final h = await pickColor('لون الكتابة', now: s.color);
          if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearColor: true) : x.copyWith(color: h));
        }, color: hexColor(s.color ?? look.color ?? '000000')),
        RibbonIcon(key: const Key('wed_clear'), Icons.format_clear_rounded, 'مسح التنسيق', () => styleSel((_) => const RStyle())),
        RibbonIcon(key: const Key('wed_fontdlg'), Icons.tune_rounded, 'كل خيارات الخط (Ctrl+D)', fontDialog),
      ]),
      RibbonGroup('فقرة', [
        _toggle('wed_bullets', Icons.format_list_bulleted_rounded, 'تعداد نقطي', ps.list.isBullet, () => setList(ps.list.isBullet ? PList.none : PList.bullet)),
        _toggle('wed_numbers', Icons.format_list_numbered_rtl_rounded, 'ترقيم', ps.list == PList.number, () => setList(ps.list == PList.number ? PList.none : PList.number)),
        RibbonMenu<PList>(key: const Key('wed_listkind'), tip: 'شكل القائمة', text: '', icon: Icons.format_list_numbered_rounded, onPick: setList, items: [for (final (l, t) in _lists) (l, Text(t)), (PList.none, const Text('بلا قائمة'))]),
        RibbonMenu<String>(
          key: const Key('wed_listmore'),
          tip: 'مستوى القائمة وبداية الترقيم',
          text: '',
          icon: Icons.low_priority_rounded,
          onPick: listCommand,
          items: const [('down', Text('مستوى أعمق (Tab)')), ('up', Text('مستوى أعلى (Shift+Tab)')), ('restart', Text('بدء الترقيم من 1 هنا')), ('from', Text('بدء الترقيم من رقم…')), ('continue', Text('متابعة القائمة السابقة'))],
        ),
        RibbonIcon(key: const Key('wed_indent_less'), Icons.format_indent_decrease_rounded, 'إنقاص المسافة البادئة', () => paraStyle((x) => x.copyWith(indStart: (x.indStart - 567).clamp(0, 20000)))),
        RibbonIcon(key: const Key('wed_indent_more'), Icons.format_indent_increase_rounded, 'زيادة المسافة البادئة', () => paraStyle((x) => x.copyWith(indStart: x.indStart + 567))),
        RibbonIcon(key: const Key('wed_sort'), Icons.sort_by_alpha_rounded, 'فرز الفقرات أو الجدول', sortDialog),
        _toggle('wed_marks', Icons.format_textdirection_l_to_r, 'إظهار علامات الفقرات ¶', _marksOn, () => setState(() => _marksOn = !_marksOn)),
        for (final (a, icon, tip) in const [
          (PAlign.start, Icons.format_align_right_rounded, 'محاذاة لبداية السطر'),
          (PAlign.center, Icons.format_align_center_rounded, 'توسيط (Ctrl+E)'),
          (PAlign.end, Icons.format_align_left_rounded, 'محاذاة لنهاية السطر'),
          (PAlign.justify, Icons.format_align_justify_rounded, 'ضبط (Ctrl+J)'),
        ])
          _toggle('wed_align_${a.name}', icon, tip, align == a, () => paraStyle((x) => x.copyWith(align: a))),
        RibbonMenu<double>(key: const Key('wed_line'), tip: 'تباعد الأسطر', text: ps.line == null ? '' : '${ps.line}', icon: Icons.format_line_spacing_rounded, onPick: (v) => paraStyle((x) => x.copyWith(line: v)), items: [for (final v in const [1.0, 1.15, 1.5, 2.0, 2.5, 3.0]) (v, Text('$v'))]),
        RibbonMenu<(double, double)>(
          key: const Key('wed_spacing'),
          tip: 'المسافة قبل الفقرة وبعدها',
          text: '',
          icon: Icons.height_rounded,
          onPick: (v) => paraStyle((x) => x.copyWith(before: v.$1, after: v.$2)),
          items: [for (final v in const [(0.0, 0.0), (0.0, 6.0), (6.0, 6.0), (0.0, 12.0), (12.0, 12.0)]) (v, Text('قبل ${v.$1.round()}، بعد ${v.$2.round()}'))],
        ),
        RibbonIcon(key: const Key('wed_pfill'), Icons.format_color_fill_rounded, 'تظليل الفقرة', () async {
          final h = await pickColor('لون تظليل الفقرة', now: ps.fill);
          if (h != null) paraStyle((x) => x.copyWith(fill: h));
        }, color: hexColor(ps.fill ?? 'FFFFFF')),
        RibbonIcon(key: const Key('wed_pborder'), Icons.border_style_rounded, 'حدود الفقرة', paraBorderDialog, on: ps.borders != null),
        _toggle('wed_rtl', Icons.format_textdirection_r_to_l_rounded, 'من اليمين لليسار', _rtlNow, () => paraStyle((x) => x.copyWith(rtl: true))),
        _toggle('wed_ltr', Icons.format_textdirection_l_to_r_rounded, 'من اليسار لليمين', !_rtlNow, () => paraStyle((x) => x.copyWith(rtl: false))),
        RibbonIcon(key: const Key('wed_paradlg'), Icons.tune_rounded, 'كل خيارات الفقرة', paraDialog),
      ]),
      RibbonGroup('أنماط', [
        RibbonMenu<String>(
          key: const Key('wed_style'),
          tip: 'الأنماط',
          text: doc!.styleNames.where((x) => x.$1 == p?.p.styleId).firstOrNull?.$2 ?? (p?.p.styleId ?? 'عادي'),
          onPick: (id) => paraStyle((x) => x.copyWith(styleId: id.isEmpty ? null : id, clearStyle: id.isEmpty)),
          items: [
            for (final (id, n) in doc!.styleNames)
              if (doc!.styleLook(id) case final l) (id ?? '', Text(n, style: TextStyle(fontWeight: l.bold ? FontWeight.w700 : null, fontStyle: l.italic ? FontStyle.italic : null, fontSize: (13 + ((l.size ?? 12) - 12) / 2).clamp(11, 22).toDouble()))),
          ],
        ),
        RibbonIcon(key: const Key('wed_newstyle'), Icons.style_outlined, 'نمط جديد أو تحديث نمط من التحديد', styleDialog),
      ]),
      RibbonGroup('تحرير', [
        RibbonIcon(key: const Key('wed_find2'), Icons.find_replace_rounded, 'بحث واستبدال (Ctrl+F)', () => setState(() => _search = !_search), on: _search),
        RibbonMenu<String>(
          key: const Key('wed_select'),
          tip: 'التحديد',
          text: 'تحديد',
          icon: Icons.select_all_rounded,
          onPick: (v) => switch (v) { 'all' => selectAll(), 'para' => _selectPara(), _ => _startExtend() },
          items: const [('all', Text('تحديد الكل (Ctrl+A)')), ('para', Text('تحديد الفقرة')), ('many', Text('تحديد عدة فقرات باللمس'))],
        ),
      ]),
    ]);
  }

  Widget _insertBar() => RibbonBar([
        RibbonGroup('صفحات', [
          RibbonAction(key: const Key('wed_ins_break'), Icons.insert_page_break_rounded, 'فاصل صفحة', insertPageBreak),
          RibbonAction(key: const Key('wed_ins_para'), Icons.short_text_rounded, 'فقرة', () => insertBlock(EPara.empty(p: PStyle(rtl: doc!.rtlDefault)))),
        ]),
        RibbonGroup('جداول', [RibbonAction(key: const Key('wed_ins_table'), Icons.table_chart_rounded, 'جدول', insertTable)]),
        RibbonGroup('رسوم', [
          RibbonAction(key: const Key('wed_ins_picture'), Icons.image_rounded, 'صورة', insertPicture),
          RibbonMenu<String>(key: const Key('wed_ins_shape'), tip: 'أشكال', text: 'أشكال', icon: Icons.category_outlined, onPick: insertShape, items: [for (final (k, t) in _shapes) (k, Text(t))]),
          RibbonAction(key: const Key('wed_ins_chart'), Icons.insert_chart_outlined_rounded, 'رسم بياني', chartDialog),
          RibbonAction(key: const Key('wed_ins_draw'), Icons.draw_rounded, 'رسم باليد', insertDrawing),
        ]),
        RibbonGroup('ارتباطات', [
          RibbonAction(key: const Key('wed_link'), Icons.link_rounded, 'ارتباط', linkDialog),
          RibbonAction(key: const Key('wed_bookmark'), Icons.bookmark_border_rounded, 'إشارة مرجعية', bookmarkDialog),
        ]),
        RibbonGroup('تعليقات', [RibbonAction(key: const Key('wed_comment'), Icons.add_comment_outlined, 'تعليق', commentDialog)]),
        RibbonGroup('الرأس والتذييل', [
          RibbonAction(key: const Key('wed_header'), Icons.vertical_align_top_rounded, 'الرأس والتذييل', headFootDialog),
          RibbonAction(key: const Key('wed_pagenum'), Icons.numbers_rounded, 'رقم الصفحة', pageNumberDialog),
        ]),
        RibbonGroup('نص', [
          RibbonAction(key: const Key('wed_ins_textbox'), Icons.crop_square_rounded, 'مربع نص', insertTextBox),
          RibbonAction(key: const Key('wed_date'), Icons.event_rounded, 'التاريخ والوقت', dateDialog),
          RibbonAction(key: const Key('wed_line_h'), Icons.horizontal_rule_rounded, 'خط أفقي', insertRule),
        ]),
        RibbonGroup('رموز', [RibbonAction(key: const Key('wed_symbol'), Icons.emoji_symbols_rounded, 'رمز', symbolDialog)]),
      ]);

  Widget _designBar() => RibbonBar([
        RibbonGroup('تنسيق المستند', [
          RibbonMenu<int>(key: const Key('wed_theme'), tip: 'سمة جاهزة', text: 'السمات', icon: Icons.palette_outlined, onPick: applyTheme, items: [for (final (i, t) in _themes.indexed) (i, Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 16, height: 16, color: hexColor(t.$3)), const SizedBox(width: 8), Text('${t.$1} — ${t.$2}')]))]),
          RibbonAction(key: const Key('wed_docfont'), Icons.font_download_outlined, 'خط المستند وتباعده', docFontDialog),
        ]),
        RibbonGroup('خلفية الصفحة', [
          RibbonAction(key: const Key('wed_water'), Icons.branding_watermark_outlined, _water == null ? 'علامة مائية' : 'علامة مائية ✓', watermarkDialog),
          RibbonIcon(key: const Key('wed_pagecolor'), Icons.format_color_fill_rounded, 'لون الصفحة', () async {
            final h = await pickColor('لون الصفحة', now: _pageColor);
            if (h != null) docOp((p) => setPageColor(p, h.isEmpty ? null : h));
          }, color: hexColor(_pageColor ?? 'FFFFFF')),
          RibbonAction(key: const Key('wed_borders'), Icons.border_outer_rounded, doc!.pageBorder == null ? 'حدود الصفحة' : 'حدود الصفحة ✓', pageBorders),
        ]),
      ]);

  Widget _layoutBar() {
    final ps = _setup;
    void set(PageSetup Function(PageSetup) f) => docOp((p) {
          for (final s in allSections(p)) {
            f(PageSetup.of(s)).write(s);
          }
        });
    return RibbonBar([
      RibbonGroup('إعداد الصفحة', [
        RibbonMenu<String>(
          key: const Key('wed_margins'),
          tip: 'الهوامش',
          text: 'الهوامش',
          icon: Icons.border_clear_rounded,
          onPick: (v) => switch (v) {
            'normal' => set((s) => s.copyWith(top: 2.54, bottom: 2.54, left: 2.54, right: 2.54)),
            'narrow' => set((s) => s.copyWith(top: 1.27, bottom: 1.27, left: 1.27, right: 1.27)),
            'medium' => set((s) => s.copyWith(top: 2.54, bottom: 2.54, left: 1.91, right: 1.91)),
            'wide' => set((s) => s.copyWith(top: 2.54, bottom: 2.54, left: 5.08, right: 5.08)),
            _ => pageDialog(),
          },
          items: const [('normal', Text('عادية 2.54 سم')), ('narrow', Text('ضيقة 1.27 سم')), ('medium', Text('متوسطة 2.54 × 1.91')), ('wide', Text('عريضة 2.54 × 5.08')), ('more', Text('مخصصة…'))],
        ),
        RibbonMenu<bool>(
          key: const Key('wed_orient'),
          tip: 'الاتجاه',
          text: ps.landscape ? 'أفقي' : 'عمودي',
          icon: ps.landscape ? Icons.crop_landscape_rounded : Icons.crop_portrait_rounded,
          onPick: (l) => set((s) => s.landscape == l ? s : s.copyWith(width: s.height, height: s.width)),
          items: const [(false, Text('عمودي')), (true, Text('أفقي'))],
        ),
        RibbonMenu<int>(
          key: const Key('wed_paper'),
          tip: 'حجم الورق',
          text: _paperName(ps),
          icon: Icons.description_outlined,
          onPick: (i) => i < 0 ? pageDialog() : set((s) => s.landscape ? s.copyWith(width: _papers[i].$3, height: _papers[i].$2) : s.copyWith(width: _papers[i].$2, height: _papers[i].$3)),
          items: [for (final (i, p) in _papers.indexed) (i, Text('${p.$1}  ${p.$2} × ${p.$3} سم')), (-1, const Text('مخصص…'))],
        ),
        RibbonMenu<int>(key: const Key('wed_cols'), tip: 'أعمدة', text: 'أعمدة', icon: Icons.view_column_outlined, onPick: (n) => n == 0 ? columnsDialog() : set((s) => s.copyWith(columns: n)), items: const [(1, Text('عمود واحد')), (2, Text('عمودان')), (3, Text('ثلاثة أعمدة')), (0, Text('المزيد…'))]),
        RibbonMenu<String>(
          key: const Key('wed_breaks'),
          tip: 'فواصل',
          text: 'فواصل',
          icon: Icons.insert_page_break_outlined,
          onPick: insertBreak,
          items: const [('page', Text('صفحة جديدة')), ('column', Text('عمود جديد')), ('nextPage', Text('قسم جديد في صفحة تالية')), ('continuous', Text('قسم جديد متصل')), ('evenPage', Text('قسم في صفحة زوجية')), ('oddPage', Text('قسم في صفحة فردية'))],
        ),
        RibbonMenu<int>(key: const Key('wed_lines'), tip: 'ترقيم الأسطر (يظهر عند الفتح بوورد)', text: 'أرقام الأسطر', icon: Icons.format_list_numbered_rounded, onPick: (n) => docOp((p) {
              for (final s in allSections(p)) {
                lineNumbers(s, n);
              }
            }), items: const [(0, Text('بلا')), (1, Text('كل سطر')), (5, Text('كل 5 أسطر')), (10, Text('كل 10 أسطر'))]),
        RibbonAction(key: const Key('wed_pagedlg'), Icons.tune_rounded, 'كل الخيارات', pageDialog),
      ]),
      RibbonGroup('فقرة', [RibbonAction(key: const Key('wed_paradlg2'), Icons.format_indent_increase_rounded, 'المسافات البادئة والتباعد', paraDialog)]),
    ]);
  }

  Widget _refBar() => RibbonBar([
        RibbonGroup('جدول المحتويات', [
          RibbonAction(key: const Key('wed_toc'), Icons.toc_rounded, hasToc(doc!.pkg) ? 'تحديث الفهرس' : 'إدراج فهرس', tocDialog),
          if (hasToc(doc!.pkg)) RibbonIcon(key: const Key('wed_toc_del'), Icons.delete_outline_rounded, 'حذف الفهرس', _removeToc),
        ]),
        RibbonGroup('حواشٍ', [
          RibbonAction(key: const Key('wed_footnote'), Icons.superscript_rounded, 'حاشية سفلية', () => noteDialog(end: false)),
          RibbonAction(key: const Key('wed_endnote'), Icons.last_page_rounded, 'حاشية ختامية', () => noteDialog(end: true)),
          RibbonAction(key: const Key('wed_notes'), Icons.list_alt_rounded, 'عرض الحواشي', notesDialog),
        ]),
        RibbonGroup('التسميات التوضيحية', [
          RibbonAction(key: const Key('wed_caption'), Icons.closed_caption_outlined, 'إدراج تسمية', captionDialog),
          RibbonMenu<String>(key: const Key('wed_figs'), tip: 'قائمة الأشكال أو الجداول بصفحاتها', text: 'قائمة الأشكال', icon: Icons.format_list_numbered_rtl_rounded, onPick: (l) => makeToc(caption: l, title: 'قائمة ${l == 'جدول' ? 'الجداول' : 'الأشكال'}'), items: const [('شكل', Text('الأشكال')), ('جدول', Text('الجداول'))]),
        ]),
        RibbonGroup('ارتباطات', [RibbonAction(key: const Key('wed_bookmark2'), Icons.bookmark_border_rounded, 'الإشارات المرجعية', bookmarkDialog)]),
      ]);

  Widget _mailBar() => RibbonBar([
        RibbonGroup('حقول الدمج', [
          RibbonAction(key: const Key('wed_field'), Icons.data_object_rounded, 'إدراج حقل دمج', fieldDialog),
          RibbonAction(key: const Key('wed_fields'), Icons.fact_check_outlined, 'الحقول في المستند', fieldsList),
        ]),
        RibbonGroup('الدمج', [RibbonAction(key: const Key('wed_merge'), Icons.mark_email_read_outlined, 'ملء من إكسل وإنشاء ملف لكل شخص', startMerge)]),
      ]);

  Widget _reviewBar() {
    final p = doc!.pkg, comments = p.has('word/comments.xml'), guard = protectionOf(p);
    return RibbonBar([
      RibbonGroup('تدقيق', [
        RibbonAction(key: const Key('wed_proof'), Icons.spellcheck_rounded, 'إملاء ونحو', proof),
        RibbonAction(key: const Key('wed_count'), Icons.pin_outlined, 'عدد الكلمات', countDialog),
      ]),
      RibbonGroup('تعليقات', [
        RibbonAction(key: const Key('wed_comment2'), Icons.add_comment_outlined, 'تعليق جديد', commentDialog),
        RibbonAction(key: const Key('wed_comments'), Icons.forum_outlined, 'عرض التعليقات', comments ? commentsList : () => _snack('لا توجد تعليقات في المستند')),
      ]),
      RibbonGroup('تعقّب', [
        RibbonAction(key: const Key('wed_track'), Icons.track_changes_rounded, _trackBase == null ? 'تعقّب التغييرات' : 'التعقّب يعمل', toggleTracking, on: _trackBase != null),
        RibbonAction(key: const Key('wed_revs'), Icons.rule_rounded, 'عرض التغييرات', revisionsList),
        RibbonIcon(key: const Key('wed_accept'), Icons.done_all_rounded, 'قبول كل التغييرات', () => settle(true)),
        RibbonIcon(key: const Key('wed_reject'), Icons.remove_done_rounded, 'رفض كل التغييرات', () => settle(false)),
      ]),
      RibbonGroup('حماية', [
        RibbonMenu<String>(
          key: const Key('wed_protect'),
          tip: 'تقييد التحرير عند الفتح بوورد',
          text: guard == null ? 'تقييد التحرير' : 'مقيّد: ${_guards[guard] ?? guard}',
          icon: guard == null ? Icons.lock_open_rounded : Icons.lock_rounded,
          onPick: (k) => docOp((p) => setProtection(p, k.isEmpty ? null : k)) ? _snack(k.isEmpty ? 'أُزيل التقييد' : 'وورد سيفتح المستند: ${_guards[k]}. التقييد بلا كلمة سر') : null,
          items: [for (final g in _guards.entries) (g.key, Text(g.value)), ('', const Text('بلا تقييد'))],
        ),
      ]),
    ]);
  }

  Widget _viewBar() => RibbonBar([
        RibbonGroup('طرق العرض', [
          RibbonAction(key: const Key('wed_pages'), Icons.auto_stories_outlined, 'الصفحات كما تُطبع', previewPages),
        ]),
        RibbonGroup('إظهار', [
          RibbonAction(key: const Key('wed_ruler'), Icons.straighten_rounded, 'المسطرة', () => setState(() => _ruler = !_ruler), on: _ruler),
          RibbonAction(key: const Key('wed_nav'), Icons.account_tree_outlined, 'جزء التنقل', _openNav, on: _navOpen),
          RibbonAction(key: const Key('wed_marks2'), Icons.notes_rounded, 'علامات الفقرات', () => setState(() => _marksOn = !_marksOn), on: _marksOn),
        ]),
        RibbonGroup('تكبير', [
          RibbonIcon(key: const Key('wed_zoomout'), Icons.zoom_out_rounded, 'تصغير', () => setZoom(zoom / 1.15)),
          RibbonAction(key: const Key('wed_zoom100'), Icons.crop_free_rounded, '100%', () => setZoom(1)),
          RibbonIcon(key: const Key('wed_zoomin'), Icons.zoom_in_rounded, 'تكبير', () => setZoom(zoom * 1.15)),
        ]),
      ]);

  Widget _selBar() {
    final b = _pos.block < blocks.length ? blocks[_pos.block] : null;
    final del = RibbonGroup('حذف', [RibbonAction(key: const Key('wed_delete_block'), Icons.delete_outline_rounded, b is ETable ? 'حذف الجدول' : (b is EPara ? 'حذف الفقرة' : 'حذف'), blocks.length > 1 ? deleteCurrentBlock : null)]);
    final move = RibbonGroup('ترتيب', [
      RibbonIcon(key: const Key('wed_up'), Icons.arrow_upward_rounded, 'نقل للأعلى', _pos.block > 0 ? () => moveBlock(-1) : null),
      RibbonIcon(key: const Key('wed_down'), Icons.arrow_downward_rounded, 'نقل للأسفل', _pos.block < blocks.length - 1 ? () => moveBlock(1) : null),
    ]);
    if (b is ETable && _cell != null) {
      return RibbonBar([
        RibbonGroup('صفوف وأعمدة', [
          RibbonAction(key: const Key('tbl_row_above'), Icons.vertical_align_top_rounded, 'صف فوق', () => addRow(false)),
          RibbonAction(key: const Key('tbl_row_below'), Icons.vertical_align_bottom_rounded, 'صف تحت', () => addRow(true)),
          RibbonAction(key: const Key('tbl_col_before'), Icons.keyboard_double_arrow_right_rounded, 'عمود قبل', () => addCol(false)),
          RibbonAction(key: const Key('tbl_col_after'), Icons.keyboard_double_arrow_left_rounded, 'عمود بعد', () => addCol(true)),
          RibbonAction(key: const Key('tbl_del_row'), Icons.table_rows_outlined, 'حذف الصف', delRow),
          RibbonAction(key: const Key('tbl_del_col'), Icons.view_column_outlined, 'حذف العمود', delCol),
        ]),
        RibbonGroup('دمج', [
          RibbonAction(key: const Key('tbl_merge_side'), Icons.call_merge_rounded, 'دمج مع التالية', () => mergeCell(down: false)),
          RibbonAction(key: const Key('tbl_merge_down'), Icons.expand_rounded, 'دمج مع التي تحتها', () => mergeCell(down: true)),
          RibbonAction(key: const Key('tbl_split'), Icons.call_split_rounded, 'تقسيم الخلية', splitCell),
        ]),
        RibbonGroup('تصميم الجدول', [
          RibbonMenu<String>(key: const Key('tbl_look'), tip: 'أنماط الجدول', text: 'أنماط', icon: Icons.table_view_rounded, onPick: (k) => _tableXml((t, r, c) => applyTableLook(t, k)), items: [for (final l in tableLooks) (l.$1, Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 16, height: 16, color: l.$3 == null || l.$3 == 'none' ? const Color(0xFFBBBBBB) : hexColor(l.$3!)), const SizedBox(width: 8), Text(l.$2)]))]),
          RibbonAction(key: const Key('tbl_shade'), Icons.format_color_fill_rounded, 'تظليل الخلية', shadeCell),
          RibbonAction(key: const Key('tbl_borders'), Icons.border_all_rounded, 'الحدود', tableBorderDialog),
        ]),
        RibbonGroup('محاذاة الخلية', [
          for (final (v, i, n) in const [('top', Icons.vertical_align_top_rounded, 'أعلى الخلية'), ('center', Icons.vertical_align_center_rounded, 'وسط الخلية عمودياً'), ('bottom', Icons.vertical_align_bottom_rounded, 'أسفل الخلية')]) RibbonIcon(key: Key('tbl_v_$v'), i, n, () => _tableXml((t, r, c) => cellVAlign(_tcAt(t, r, c), v))),
          RibbonMenu<String>(key: const Key('tbl_dir'), tip: 'اتجاه النص في الخلية', text: '', icon: Icons.text_rotate_vertical_rounded, onPick: (v) => _tableXml((t, r, c) => cellDirection(_tcAt(t, r, c), v.isEmpty ? null : v)), items: const [('', Text('أفقي')), ('btLr', Text('من الأسفل للأعلى')), ('tbRl', Text('من الأعلى للأسفل'))]),
        ]),
        RibbonGroup('الحجم', [
          RibbonMenu<String>(
            key: const Key('tbl_fit'),
            tip: 'عرض الجدول',
            text: 'العرض',
            icon: Icons.width_full_rounded,
            onPick: tableFitCommand,
            items: const [('window', Text('على عرض الصفحة')), ('content', Text('حسب المحتوى')), ('equal', Text('أعمدة متساوية'))],
          ),
          RibbonAction(key: const Key('tbl_size'), Icons.straighten_rounded, 'عرض وارتفاع', tableSizeDialog),
          RibbonAction(key: const Key('tbl_props'), Icons.tune_rounded, 'خصائص الجدول', tablePropsDialog),
        ]),
        RibbonGroup('بيانات', [
          RibbonAction(key: const Key('tbl_sort'), Icons.sort_rounded, 'فرز', sortDialog),
          RibbonAction(key: const Key('tbl_sum'), Icons.functions_rounded, 'مجموع', () => cellFormula('SUM')),
          RibbonAction(key: const Key('tbl_chart'), Icons.insert_chart_outlined_rounded, 'رسم من الجدول', () => chartDialog(fromTable: true)),
          RibbonAction(key: const Key('tbl_text'), Icons.notes_rounded, 'تحويل إلى نص', tableToText),
        ]),
        move,
        del,
      ]);
    }
    if (b is ETextBox) {
      return RibbonBar([
        RibbonGroup('الشكل', [
          RibbonIcon(key: const Key('box_border'), Icons.border_style_rounded, 'الإطار', () async {
            final h = await pickColor('لون الإطار', allowNone: false);
            if (h == null) return;
            snapshot();
            setState(() => b
              ..border = h
              ..dirty = true);
          }, color: hexColor(b.border)),
          RibbonIcon(key: const Key('box_fill'), Icons.format_color_fill_rounded, 'التعبئة', () async {
            final h = await pickColor('لون التعبئة', allowNone: false);
            if (h == null) return;
            snapshot();
            setState(() => b
              ..fill = h
              ..dirty = true);
          }, color: hexColor(b.fill)),
        ]),
        RibbonGroup('الحجم', [_sizeSlider('العرض', b.widthCm, 2, 16, (v) => b.widthCm = v), _sizeSlider('الارتفاع', b.heightCm, 1, 20, (v) => b.heightCm = v)]),
        move,
        del,
      ]);
    }
    if (b is EImage) {
      return RibbonBar([
        RibbonGroup('الحجم', [_sizeSlider('العرض', b.widthCm, 1, math.max(16, b.widthCm), (v) => b.widthCm = v), RibbonAction(key: const Key('img_size'), Icons.straighten_rounded, 'مقاس دقيق ووصف', imageDialog)]),
        RibbonGroup('المكان', [
          for (final (a, icon) in const [(PAlign.start, Icons.format_align_right_rounded), (PAlign.center, Icons.format_align_center_rounded), (PAlign.end, Icons.format_align_left_rounded)])
            _toggle('img_align_${a.name}', icon, 'محاذاة', b.align == a, () {
              snapshot();
              setState(() => b
                ..align = a
                ..dirty = true);
            }),
        ]),
        RibbonGroup('تعديل', [
          RibbonAction(key: const Key('img_replace'), Icons.swap_horiz_rounded, 'استبدال الصورة', replacePicture),
          RibbonIcon(key: const Key('img_rotate'), Icons.rotate_90_degrees_ccw_rounded, 'تدوير 90°', rotatePicture),
          if (b.strokes != null) RibbonAction(key: const Key('img_edit_draw'), Icons.draw_rounded, 'تعديل الرسم', () => insertDrawing(edit: b)),
          RibbonAction(key: const Key('img_caption'), Icons.closed_caption_outlined, 'تسمية توضيحية', captionDialog),
        ]),
        move,
        del,
      ]);
    }
    return RibbonBar([
      if (b is EPara) RibbonGroup('الفقرة', [RibbonAction(key: const Key('wed_paradlg3'), Icons.tune_rounded, 'خيارات الفقرة', paraDialog)]),
      move,
      del,
    ]);
  }

  // ───────── الشريط السفلي والتنقل ─────────

  (int, int) get _counts {
    // مرة لكل تغيير: المستند الطويل لا يُعدّ مع كل حركة مؤشر
    if (_countAt != _version || _countOf != identityHashCode(doc)) {
      _countAt = _version;
      _countOf = identityHashCode(doc);
      _count = countWords(blocks);
    }
    return (_count.words, _count.chars);
  }

  Widget _statusBar() {
    final cs = Theme.of(context).colorScheme, small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant), fresh = _laidOut == _version;
    final page = _pos.block < _blockPages.length ? _blockPages[_pos.block] : 0;
    final narrow = MediaQuery.sizeOf(context).width < 560;
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surfaceContainer, border: Border(top: BorderSide(color: cs.outlineVariant, width: 0.8))),
        child: SizedBox(
          height: 36,
          child: Row(children: [
            const SizedBox(width: 6),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  InkWell(
                    key: const Key('wst_pages'),
                    onTap: fresh ? previewPages : _layoutNow,
                    child: Padding(padding: const EdgeInsets.all(6), child: Text(_pages == 0 ? (_layingOut ? 'الصفحات…' : 'احسب الصفحات') : 'صفحة ${showNumber('${math.max(1, page)}')} من ${showNumber('$_pages')}${fresh ? '' : ' ~'}', style: small)),
                  ),
                  InkWell(key: const Key('wst_words'), onTap: countDialog, child: Padding(padding: const EdgeInsets.all(6), child: Text('الكلمات: ${showNumber('${_counts.$1}')}', style: small))),
                  if (!narrow) Padding(padding: const EdgeInsets.all(6), child: Text(_rtlNow ? 'العربية (العراق)' : 'English', style: small)),
                  if (_trackBase != null) Padding(padding: const EdgeInsets.all(6), child: Text('التعقّب يعمل', style: small.copyWith(color: cs.primary))),
                ]),
              ),
            ),
            IconButton(key: const Key('wzoom_out'), tooltip: 'تصغير', visualDensity: VisualDensity.compact, onPressed: () => setZoom(zoom / 1.15), icon: const Icon(Icons.remove_rounded, size: 18)),
            if (!narrow) SizedBox(width: 130, child: Slider(value: zoom.clamp(0.5, 3), min: 0.5, max: 3, onChanged: setZoom)),
            InkWell(key: const Key('wzoom_100'), onTap: () => setZoom(1), child: Padding(padding: const EdgeInsets.all(4), child: Text('${(zoom * 100).round()}%', style: const TextStyle(fontSize: 12)))),
            IconButton(key: const Key('wzoom_in'), tooltip: 'تكبير', visualDensity: VisualDensity.compact, onPressed: () => setZoom(zoom * 1.15), icon: const Icon(Icons.add_rounded, size: 18)),
          ]),
        ),
      ),
    );
  }

  Widget _multiBar() {
    final cs = Theme.of(context).colorScheme, m = _multi, n = m == null ? 0 : m.$2 - m.$1 + 1;
    return Material(
      color: cs.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          Expanded(child: Text(m == null ? 'المس أول فقرة ثم آخر فقرة' : 'محدد: ${showNumber(countAr(n, one: 'فقرة واحدة', two: 'فقرتان', few: 'فقرات', many: 'فقرة'))}', key: const Key('wmulti_text'), style: TextStyle(color: cs.onPrimaryContainer))),
          if (m != null) ...[
            IconButton(key: const Key('wmulti_copy'), tooltip: 'نسخ', onPressed: copySel, icon: Icon(Icons.content_copy_rounded, color: cs.onPrimaryContainer)),
            IconButton(key: const Key('wmulti_cut'), tooltip: 'قص', onPressed: () => copySel(cut: true), icon: Icon(Icons.content_cut_rounded, color: cs.onPrimaryContainer)),
            IconButton(key: const Key('wmulti_del'), tooltip: 'حذف', onPressed: deleteMulti, icon: Icon(Icons.delete_outline_rounded, color: cs.onPrimaryContainer)),
          ],
          IconButton(
            key: const Key('wmulti_done'),
            tooltip: 'إنهاء التحديد',
            onPressed: () => setState(() {
              _multi = null;
              _extend = false;
            }),
            icon: Icon(Icons.close_rounded, color: cs.onPrimaryContainer),
          ),
        ]),
      ),
    );
  }

  Widget _navPane() {
    final list = doc!.headings(), cs = Theme.of(context).colorScheme;
    if (list.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد عناوين. طبّق نمط «عنوان 1» على عناوين المستند لتظهر هنا.'));
    // العنوان الذي يقع المؤشر تحته
    final now = list.lastIndexWhere((h) => h.$1 <= _pos.block);
    return ListView.builder(
      key: const Key('wed_navlist'),
      itemCount: list.length,
      itemBuilder: (_, i) {
        final (b, l, t) = list[i];
        return InkWell(
          key: Key('wnav_$i'),
          onTap: () {
            if (!_navOpen) Navigator.maybePop(context);
            _goBlock(b);
          },
          child: Container(
            color: i == now ? cs.primaryContainer : null,
            padding: EdgeInsetsDirectional.fromSTEB(12.0 + (l - 1) * 14, 9, 10, 9),
            child: Text(t, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: l == 1 ? FontWeight.w700 : null, color: i == now ? cs.onPrimaryContainer : null)),
          ),
        );
      },
    );
  }

  void _openNav() {
    if (MediaQuery.sizeOf(context).width >= 760) return setState(() => _navOpen = !_navOpen);
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (_) => SafeArea(child: SizedBox(height: 420, child: _navPane())));
  }

  void setZoom(double z) {
    final n = z.clamp(0.5, 3.0);
    if ((n - zoom).abs() < 0.004) return;
    setState(() => zoom = n);
  }

  // ───────── علامات داخل الورقة ─────────

  /// بداية صفحة جديدة كما ستُطبع (بعد حساب الصفحات).
  Widget? _pageLine(int i) {
    if (i == 0 || _laidOut != _version || i >= _blockPages.length || _blockPages[i] <= _blockPages[i - 1]) return null;
    if (blocks[i - 1] case final EPara p when _isPageBreak(p)) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        const Expanded(child: Divider(color: Color(0x33000000), height: 6)),
        Text('  صفحة ${showNumber('${_blockPages[i]}')}  ', style: const TextStyle(color: Color(0x88000000), fontSize: 11)),
        const Expanded(child: Divider(color: Color(0x33000000), height: 6)),
      ]),
    );
  }

  Widget? _sectionLine(EPara p) {
    final pr = p.basePr, s = pr == null ? null : child(pr, 'sectPr');
    if (s == null) return null;
    final ps = PageSetup.of(s);
    final what = [if (ps.columns > 1) '${showNumber('${ps.columns}')} أعمدة', ps.landscape ? 'أفقي' : 'عمودي'].join('، ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        const Expanded(child: Divider(color: Color(0x88B58900), height: 6, thickness: 1.2)),
        Text('  نهاية قسم ($what)  ', style: const TextStyle(color: Color(0xFF8A6D00), fontSize: 11)),
        const Expanded(child: Divider(color: Color(0x88B58900), height: 6, thickness: 1.2)),
      ]),
    );
  }

  Widget _headFootStrip(bool head) {
    final h = head ? _head : _foot;
    String t(String s) => s.replaceAll('{n}', '1').replaceAll('{total}', '${math.max(1, _pages)}').replaceAll('{date}', dateText(DateTime.now()));
    final style = TextStyle(color: const Color(0x99000000), fontSize: h.size * ptScale * zoom, fontFamily: uiFont);
    return InkWell(
      key: Key(head ? 'wed_headstrip' : 'wed_footstrip'),
      onTap: headFootDialog,
      child: Padding(
        padding: EdgeInsets.only(bottom: head ? 14 : 0, top: head ? 0 : 20),
        child: Directionality(
          textDirection: doc!.rtlDefault ? TextDirection.rtl : TextDirection.ltr,
          child: Column(children: [
            if (!h.isEmpty)
              Row(children: [
                Expanded(child: Text(t(h.start), style: style)),
                Expanded(flex: h.start.isEmpty && h.end.isEmpty ? 8 : 1, child: Text(t(h.center), textAlign: TextAlign.center, style: style)),
                Expanded(child: Text(t(h.end), textAlign: TextAlign.end, style: style)),
              ]),
            if (head && _water != null) Text('علامة مائية: $_water', style: const TextStyle(color: Color(0x66000000), fontSize: 11)),
          ]),
        ),
      ),
    );
  }

  /// أثناء تحديد عدة فقرات: اللمس يمدّ التحديد بدل الكتابة.
  Widget _tapToExtend(int i, Widget w) => !_extend
      ? w
      : GestureDetector(key: Key('wext_$i'), behavior: HitTestBehavior.opaque, onTap: () => extendTo(i), child: IgnorePointer(child: w));

  BoxDecoration? _paraBox(String? fill, String? borders, bool rtl) {
    if (fill == null && borders == null) return null;
    BorderSide side(XmlElement? b, String n) {
      final e = b == null ? null : child(b, n), v = e == null ? null : wAttr(e, 'val');
      if (e == null || v == null || v == 'nil' || v == 'none') return BorderSide.none;
      final c = wAttr(e, 'color') ?? 'auto';
      return BorderSide(color: c.length == 6 ? hexColor(c) : Colors.black, width: ((double.tryParse(wAttr(e, 'sz') ?? '') ?? 4) / 8 * ptScale).clamp(0.8, 8));
    }

    final b = borders == null ? null : WordDoc.parseEl(borders);
    return BoxDecoration(
      color: fill == null ? null : hexColor(fill),
      border: b == null ? null : Border(top: side(b, 'top'), bottom: side(b, 'bottom'), left: side(b, 'left'), right: side(b, 'right')),
    );
  }

  PageSetup get _setup => doc!.sectPr == null ? const PageSetup() : PageSetup.of(doc!.sectPr!);
  bool get _rtlNow {
    final p = current;
    return p == null ? doc!.rtlDefault : p.p.rtl ?? doc!.paraLook(p.p.styleId).p.rtl ?? (p.text.isEmpty ? doc!.rtlDefault : isRtlText(p.text));
  }
}

const _guards = {'readOnly': 'قراءة فقط', 'comments': 'تعليقات فقط', 'trackedChanges': 'تعديل متعقّب فقط', 'forms': 'ملء النماذج فقط'};

/// أحجام الورق بالسنتيمتر (عمودي).
const _papers = [('A4', 21.0, 29.7), ('A3', 29.7, 42.0), ('A5', 14.8, 21.0), ('A6', 10.5, 14.8), ('B5', 17.6, 25.0), ('Letter', 21.59, 27.94), ('Legal', 21.59, 35.56), ('Executive', 18.41, 26.67), ('ظرف DL', 11.0, 22.0), ('ظرف C5', 16.2, 22.9)];

String _paperName(PageSetup s) {
  final w = math.min(s.width, s.height), h = math.max(s.width, s.height);
  return _papers.where((p) => (p.$2 - w).abs() < 0.15 && (p.$3 - h).abs() < 0.15).firstOrNull?.$1 ?? '${w.toStringAsFixed(1)} × ${h.toStringAsFixed(1)}';
}

/// سمات جاهزة: الاسم، الخط، لون العناوين.
const _themes = [('كلاسيكي', 'Times New Roman', '000000'), ('رسمي', 'Simplified Arabic', '1F3864'), ('حديث', 'Calibri', '2E74B5'), ('أخضر', 'Arial', '375623'), ('خمري', 'Sakkal Majalla', '7B1E3A'), ('رمادي', 'Tahoma', '404040'), ('ذهبي', 'Arial', '8A6414')];
