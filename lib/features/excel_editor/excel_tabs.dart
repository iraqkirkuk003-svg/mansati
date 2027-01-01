// ignore_for_file: invalid_use_of_protected_member
part of 'excel_editor_screen.dart';

/// تبويبات محرر إكسل بترتيب إكسل: ملف، الصفحة الرئيسية، إدراج، تخطيط الصفحة، صيغ، بيانات، مراجعة، عرض.
extension _Tabs on ExcelEditorScreenState {
  Widget _fileBar() => RibbonBar([
        RibbonGroup('الملف', [
          RibbonAction(key: const Key('xed_new'), Icons.note_add_outlined, 'جديد', () => openOther(blank: true)),
          RibbonAction(key: const Key('xed_open'), Icons.folder_open_rounded, 'فتح', () => openOther(blank: false)),
        ]),
        RibbonGroup('الحفظ', [
          RibbonAction(key: const Key('xed_save2'), Icons.save_rounded, 'حفظ', save),
          RibbonAction(key: const Key('xed_saveas'), Icons.save_as_rounded, 'حفظ باسم وصيغة', saveAsDialog),
        ]),
        RibbonGroup('الإخراج', [
          RibbonAction(key: const Key('xed_print2'), Icons.print_rounded, 'طباعة', printSheet),
          RibbonAction(key: const Key('xed_pdf'), Icons.picture_as_pdf_rounded, 'PDF', () => _export('pdf', baseName(name))),
          RibbonAction(key: const Key('xed_share'), Icons.share_rounded, 'مشاركة', shareFile),
        ]),
        RibbonGroup('معلومات', [
          RibbonAction(key: const Key('xed_info'), Icons.info_outline_rounded, 'معلومات الملف', infoDialog),
          RibbonAction(key: const Key('xed_close'), Icons.close_rounded, 'إغلاق', () => Navigator.maybePop(context)),
        ]),
      ]);

  Widget _homeBar(CellLook l) => RibbonBar([
        RibbonGroup('الحافظة', [
          RibbonIcon(key: const Key('xed_paste'), Icons.content_paste_rounded, 'لصق (Ctrl+V)', paste),
          RibbonMenu<String>(
            key: const Key('xed_paste_more'),
            tip: 'لصق خاص',
            text: '',
            icon: Icons.content_paste_go_rounded,
            onPick: (v) => paste(what: v == 'flip' ? 'all' : v, flip: v == 'flip'),
            items: const [('values', Text('القيم فقط')), ('formulas', Text('المعادلات فقط')), ('format', Text('التنسيق فقط')), ('flip', Text('تبديل الصفوف والأعمدة'))],
          ),
          RibbonIcon(key: const Key('xed_copy'), Icons.content_copy_rounded, 'نسخ (Ctrl+C)', copySel),
          RibbonIcon(key: const Key('xed_cut'), Icons.content_cut_rounded, 'قص (Ctrl+X)', () => copySel(cut: true)),
          RibbonIcon(key: const Key('xed_painter'), Icons.format_paint_rounded, 'نسخ التنسيق', copyFormat, on: _painter != null),
        ]),
        RibbonGroup('الخط', [
          RibbonMenu<String>(key: const Key('xed_font'), tip: 'نوع الخط', text: l.font ?? 'الخط', onPick: (f) => restyleSel(font: f), items: [for (final f in editorFonts) (f, Text(f, style: TextStyle(fontFamily: f)))]),
          RibbonMenu<double>(
            key: const Key('xed_size'),
            tip: 'حجم الخط',
            text: l.size == null ? 'الحجم' : l.size!.toStringAsFixed(l.size! % 1 == 0 ? 0 : 1),
            onPick: (v) => restyleSel(size: v),
            items: [for (final v in editorSizes) (v, Text('${v.round()}'))],
          ),
          RibbonIcon(key: const Key('xed_grow'), Icons.text_increase_rounded, 'تكبير الخط', () => _growFont(1)),
          RibbonIcon(key: const Key('xed_shrink'), Icons.text_decrease_rounded, 'تصغير الخط', () => _growFont(-1)),
          RibbonIcon(key: const Key('xed_bold'), Icons.format_bold_rounded, 'عريض (Ctrl+B)', () => restyleSel(bold: !l.bold), on: l.bold),
          RibbonIcon(key: const Key('xed_italic'), Icons.format_italic_rounded, 'مائل (Ctrl+I)', () => restyleSel(italic: !l.italic), on: l.italic),
          RibbonIcon(key: const Key('xed_underline'), Icons.format_underline_rounded, 'تسطير (Ctrl+U)', () => restyleSel(underline: !l.underline), on: l.underline && !l.doubleUnderline),
          RibbonIcon(key: const Key('xed_dunderline'), Icons.border_bottom_rounded, 'تسطير مزدوج', () => restyleSel(doubleUnderline: !l.doubleUnderline), on: l.doubleUnderline),
          RibbonIcon(key: const Key('xed_strike'), Icons.format_strikethrough_rounded, 'يتوسطه خط', () => restyleSel(strike: !l.strike), on: l.strike),
          RibbonIcon(key: const Key('xed_super'), Icons.superscript_rounded, 'مرتفع', () => restyleSel(script: l.script == 'superscript' ? '' : 'superscript'), on: l.script == 'superscript'),
          RibbonIcon(key: const Key('xed_sub'), Icons.subscript_rounded, 'منخفض', () => restyleSel(script: l.script == 'subscript' ? '' : 'subscript'), on: l.script == 'subscript'),
          RibbonMenu<String>(
            key: const Key('xed_border'),
            tip: 'الحدود',
            text: 'الحدود',
            icon: Icons.border_all_rounded,
            onPick: (b) => b == 'more' ? borderDialog() : borderSel(b),
            items: const [
              ('all', Text('كل الحدود')), ('outer', Text('حدود خارجية')), ('thick', Text('حدود خارجية سميكة')), ('inner', Text('حدود داخلية')), ('top', Text('حد علوي')), ('bottom', Text('حد سفلي')), ('start', Text('حد أيمن')), //
              ('end', Text('حد أيسر')), ('top_bottom', Text('حد علوي وسفلي')), ('bottom_double', Text('حد سفلي مزدوج')), ('top_double', Text('علوي وسفلي مزدوج')), ('none', Text('بدون حدود')), ('more', Text('نوع الخط ولونه…')),
            ],
          ),
          RibbonIcon(key: const Key('xed_fill'), Icons.format_color_fill_rounded, 'تظليل الخلايا', () async {
            final h = await pickColor('لون التظليل', l.fill);
            if (h != null) restyleSel(fill: h);
          }, color: l.fill == null ? Colors.white : hexColor(l.fill!)),
          RibbonIcon(key: const Key('xed_color'), Icons.format_color_text_rounded, 'لون الكتابة', () async {
            final h = await pickColor('لون الكتابة', l.color);
            if (h != null) restyleSel(color: h);
          }, color: l.color == null ? Colors.black : hexColor(l.color!)),
        ]),
        RibbonGroup('المحاذاة', [
          for (final (a, icon, tip) in const [('right', Icons.format_align_right_rounded, 'محاذاة لليمين'), ('center', Icons.format_align_center_rounded, 'توسيط'), ('left', Icons.format_align_left_rounded, 'محاذاة لليسار')])
            RibbonIcon(key: Key('xed_align_$a'), icon, tip, () => restyleSel(hAlign: l.hAlign == a ? 'general' : a), on: l.hAlign == a),
          for (final (a, icon, tip) in const [('top', Icons.vertical_align_top_rounded, 'محاذاة لأعلى'), ('center', Icons.vertical_align_center_rounded, 'توسيط عمودي'), ('', Icons.vertical_align_bottom_rounded, 'محاذاة لأسفل')])
            RibbonIcon(key: Key('xed_valign_${a.isEmpty ? 'bottom' : a}'), icon, tip, () => restyleSel(vAlign: a), on: (l.vAlign ?? '') == a),
          RibbonIcon(key: const Key('xed_wrap'), Icons.wrap_text_rounded, 'التفاف النص', () => restyleSel(wrap: !l.wrap), on: l.wrap),
          RibbonIcon(key: const Key('xed_indent'), Icons.format_indent_increase_rounded, 'زيادة المسافة البادئة', () => restyleSel(indent: l.indent + 1)),
          RibbonIcon(key: const Key('xed_outdent'), Icons.format_indent_decrease_rounded, 'إنقاص المسافة البادئة', l.indent == 0 ? null : () => restyleSel(indent: l.indent - 1)),
          RibbonMenu<int>(
            key: const Key('xed_rotate'),
            tip: 'اتجاه النص',
            text: '',
            icon: Icons.text_rotation_angleup_rounded,
            onPick: (v) => restyleSel(rotation: v),
            items: const [(0, Text('أفقي')), (45, Text('مائل لأعلى')), (135, Text('مائل لأسفل')), (90, Text('عمودي لأعلى')), (180, Text('عمودي لأسفل')), (255, Text('حروف فوق بعضها'))],
          ),
          RibbonIcon(key: const Key('xed_merge'), Icons.call_merge_rounded, 'دمج وتوسيط', () => rowsOp('merge_center')),
          RibbonMenu<String>(key: const Key('xed_merge_more'), tip: 'خيارات الدمج', text: '', icon: Icons.table_chart_outlined, onPick: rowsOp, items: const [('merge', Text('دمج بلا توسيط')), ('merge_across', Text('دمج كل صف وحده')), ('unmerge', Text('إلغاء الدمج'))]),
          RibbonIcon(key: const Key('xed_unmerge'), Icons.call_split_rounded, 'إلغاء الدمج', () => rowsOp('unmerge')),
        ]),
        RibbonGroup('الرقم', [
          RibbonMenu<String>(
            key: const Key('xed_numfmt'),
            tip: 'تنسيق الأرقام',
            text: numberFormats.where((x) => x.$1 == l.numFmt).firstOrNull?.$2 ?? 'تنسيق خاص',
            onPick: (f) => f == 'custom' ? numberFormatDialog() : restyleSel(numFmt: f),
            items: [for (final (code, label) in numberFormats) (code, Text(label)), ('custom', const Text('تنسيق مخصص…'))],
          ),
          RibbonIcon(key: const Key('xed_percent'), Icons.percent_rounded, 'نسبة مئوية', () => restyleSel(numFmt: '0%'), on: l.numFmt.contains('%')),
          RibbonIcon(key: const Key('xed_comma'), Icons.format_quote_rounded, 'فواصل الآلاف', () => restyleSel(numFmt: '#,##0')),
          RibbonIcon(key: const Key('xed_dec_more'), Icons.exposure_plus_1_rounded, 'زيادة المنازل العشرية', () => decimals(1)),
          RibbonIcon(key: const Key('xed_dec_less'), Icons.exposure_minus_1_rounded, 'إنقاص المنازل العشرية', () => decimals(-1)),
        ]),
        RibbonGroup('الأنماط', [
          RibbonAction(key: const Key('xed_cond'), Icons.rule_rounded, 'تنسيق شرطي', condDialog, on: _cond.isNotEmpty),
          RibbonAction(key: const Key('xed_table'), Icons.table_view_rounded, 'تنسيق كجدول', tableDialog),
          RibbonAction(key: const Key('xed_styles'), Icons.style_rounded, 'أنماط الخلايا', stylesDialog),
        ]),
        RibbonGroup('الخلايا', [
          RibbonMenu<String>(
            key: const Key('xed_insert_cells'),
            tip: 'إدراج صفوف أو أعمدة أو ورقة',
            text: 'إدراج',
            icon: Icons.add_box_outlined,
            onPick: (v) => v == 'sheet' ? sheetOp('add', sheetIndex) : rowsOp(v),
            items: const [('row_above', Text('صف فوق')), ('row_below', Text('صف تحت')), ('col_before', Text('عمود قبل')), ('col_after', Text('عمود بعد')), ('sheet', Text('ورقة جديدة'))],
          ),
          RibbonMenu<String>(
            key: const Key('xed_delete_cells'),
            tip: 'حذف صفوف أو أعمدة أو الورقة',
            text: 'حذف',
            icon: Icons.indeterminate_check_box_outlined,
            onPick: (v) => v == 'sheet' ? _askDeleteSheet(sheetIndex) : askEditorDelete(context, v == 'del_rows' ? 'الصفوف المحددة' : 'الأعمدة المحددة', () => rowsOp(v)),
            items: const [('del_rows', DangerText('حذف الصفوف')), ('del_cols', DangerText('حذف الأعمدة')), ('sheet', DangerText('حذف الورقة'))],
          ),
          RibbonMenu<String>(
            key: const Key('xed_format_cells'),
            tip: 'الأبعاد والإخفاء والتنسيق',
            text: 'تنسيق',
            icon: Icons.tune_rounded,
            onPick: _formatPick,
            items: const [
              ('row_h', Text('ارتفاع الصف…')), ('col_w', Text('عرض العمود…')), ('fit_cols', Text('عرض يناسب المحتوى')), ('fit_rows', Text('ارتفاع يناسب المحتوى')), ('hide_rows', Text('إخفاء الصفوف')), //
              ('show_rows', Text('إظهار الصفوف')), ('hide_cols', Text('إخفاء الأعمدة')), ('show_cols', Text('إظهار الأعمدة')), ('cell', Text('تنسيق الخلايا…')),
            ],
          ),
        ]),
        RibbonGroup('التحرير', [
          RibbonMenu<AggFn>(key: const Key('xed_autosum'), tip: 'جمع تلقائي', text: 'جمع', icon: Icons.functions_rounded, onPick: autoSum, items: [for (final f in AggFn.values) (f, Text('${f.label} (${f.fn})'))]),
          RibbonMenu<String>(
            key: const Key('xed_fillmenu'),
            tip: 'تعبئة',
            text: 'تعبئة',
            icon: Icons.format_color_reset_rounded,
            onPick: (v) => fill(down: v.startsWith('down'), series: v.endsWith('series')),
            items: const [('down', Text('لأسفل (Ctrl+D)')), ('side', Text('جانباً (Ctrl+R)')), ('down_series', Text('سلسلة لأسفل (1، 2، 3…)')), ('side_series', Text('سلسلة جانباً'))],
          ),
          RibbonMenu<String>(
            key: const Key('xed_clearmenu'),
            tip: 'مسح',
            text: 'مسح',
            icon: Icons.cleaning_services_rounded,
            onPick: (v) => askEditorDelete(context, switch (v) { 'all' => 'محتوى المحدد وتنسيقه', 'format' => 'تنسيق المحدد', 'content' => 'محتوى المحدد', 'comments' => 'تعليقات المحدد', _ => 'روابط المحدد' }, () => clearMore(v)),
            items: const [('all', DangerText('مسح الكل')), ('format', DangerText('التنسيق فقط')), ('content', DangerText('المحتوى فقط')), ('comments', DangerText('التعليقات')), ('links', DangerText('الروابط'))],
          ),
          RibbonIcon(key: const Key('xed_find2'), Icons.search_rounded, 'بحث واستبدال (Ctrl+F)', () => setState(() => _search = !_search), on: _search),
          RibbonIcon(key: const Key('xed_selectall'), Icons.select_all_rounded, 'تحديد الكل (Ctrl+A)', selectAll),
        ]),
      ]);

  void _growFont(int d) => restyleWith((b) {
        final s = look(b).size ?? 11;
        final all = [6.0, ...editorSizes]..sort();
        final n = d > 0 ? all.firstWhere((x) => x > s, orElse: () => math.min(400, s + 8)) : all.lastWhere((x) => x < s, orElse: () => math.max(1, s - 1));
        return st.restyle(b, size: n);
      });

  void _formatPick(String v) {
    switch (v) {
      case 'row_h':
        sizeDialog(cols: false);
      case 'col_w':
        sizeDialog(cols: true);
      case 'cell':
        cellFormatDialog();
      default:
        rowsOp(v);
    }
  }

  Widget _insertBar() => RibbonBar([
        RibbonGroup('الجداول', [
          RibbonAction(key: const Key('xed_pivot'), Icons.pivot_table_chart_rounded, 'ملخص محوري', pivotDialog),
          RibbonAction(key: const Key('xed_table2'), Icons.table_view_rounded, 'جدول', tableDialog),
        ]),
        RibbonGroup('الرسومات', [
          RibbonAction(key: const Key('xed_image'), Icons.image_rounded, 'صورة', insertImage),
        ]),
        RibbonGroup('الرسوم البيانية', [
          for (final (k, icon) in const [(ChartKind.column, Icons.bar_chart_rounded), (ChartKind.stacked, Icons.stacked_bar_chart_rounded), (ChartKind.bar, Icons.align_horizontal_left_rounded), (ChartKind.line, Icons.show_chart_rounded), (ChartKind.area, Icons.area_chart_rounded), (ChartKind.pie, Icons.pie_chart_rounded), (ChartKind.doughnut, Icons.donut_large_rounded)])
            RibbonIcon(key: Key('xed_chart_${k.name}'), icon, 'رسم ${k.label}', () => insertChart(k)),
        ]),
        RibbonGroup('الروابط والتعليقات', [
          RibbonAction(key: const Key('xed_link'), Icons.link_rounded, 'رابط', linkDialog),
          RibbonAction(key: const Key('xed_comment'), Icons.add_comment_outlined, 'تعليق', commentDialog),
        ]),
        RibbonGroup('النص والرموز', [
          RibbonAction(key: const Key('xed_header'), Icons.vertical_split_rounded, 'رأس وتذييل', pageSetupDialog),
          RibbonAction(key: const Key('xed_symbol'), Icons.emoji_symbols_rounded, 'رمز', symbolDialog),
          RibbonAction(key: const Key('xed_date'), Icons.today_rounded, 'تاريخ اليوم', () => _put(DateTime.now())),
          RibbonAction(key: const Key('xed_time'), Icons.schedule_rounded, 'الوقت', () => _put(DateTime.now(), time: true)),
        ]),
      ]);

  Widget _pageBar() {
    final p = pageSetupOf(sheet);
    void set(XPageSetup n) => _book(() {
          applyPageSetup(sheet, n);
          return _keep();
        });
    XPageSetup with_({bool? landscape, int? paper, (double, double, double, double)? margins, int? fitWidth, int? fitHeight, int? scale, bool? grid, bool? heads, String? area, bool clearArea = false, (int, int)? titles, bool clearTitles = false}) => XPageSetup(
          landscape: landscape ?? p.landscape,
          paper: paper ?? p.paper,
          margins: margins ?? p.margins,
          fitWidth: fitWidth ?? p.fitWidth,
          fitHeight: fitHeight ?? p.fitHeight,
          scale: scale ?? p.scale,
          centerH: p.centerH,
          centerV: p.centerV,
          gridLines: grid ?? p.gridLines,
          headings: heads ?? p.headings,
          header: p.header,
          footer: p.footer,
          printArea: clearArea ? null : area ?? p.printArea,
          titleRows: clearTitles ? null : titles ?? p.titleRows,
        );
    return RibbonBar([
      RibbonGroup('إعداد الصفحة', [
        RibbonMenu<int>(
          key: const Key('xed_margins'),
          tip: 'الهوامش',
          text: 'الهوامش',
          icon: Icons.border_outer_rounded,
          onPick: (v) => v == 3 ? pageSetupDialog() : set(with_(margins: const [(0.7, 0.7, 0.75, 0.75), (0.25, 0.25, 0.4, 0.4), (1.0, 1.0, 1.0, 1.0)][v])),
          items: const [(0, Text('عادية')), (1, Text('ضيقة')), (2, Text('واسعة')), (3, Text('مخصصة…'))],
        ),
        RibbonMenu<bool>(key: const Key('xed_orient'), tip: 'اتجاه الصفحة', text: p.landscape ? 'أفقي' : 'عمودي', icon: Icons.screen_rotation_alt_rounded, onPick: (v) => set(with_(landscape: v)), items: const [(false, Text('عمودي')), (true, Text('أفقي'))]),
        RibbonMenu<int>(key: const Key('xed_paper'), tip: 'حجم الورق', text: xPapers.where((x) => x.$1 == p.paper).firstOrNull?.$2 ?? 'حجم الورق', icon: Icons.description_outlined, onPick: (v) => set(with_(paper: v)), items: [for (final (id, n) in xPapers) (id, Text(n))]),
        RibbonMenu<String>(
          key: const Key('xed_area'),
          tip: 'منطقة الطباعة',
          text: 'منطقة الطباعة',
          icon: Icons.print_outlined,
          onPick: (v) => set(v == 'set' ? with_(area: selRef) : with_(clearArea: true)),
          items: [('set', const Text('تعيين من التحديد')), ('clear', Text(p.printArea == null ? 'إلغاء التعيين' : 'إلغاء التعيين (${p.printArea})'))],
        ),
        RibbonMenu<String>(
          key: const Key('xed_titles'),
          tip: 'صفوف تتكرر أعلى كل صفحة',
          text: 'طباعة العناوين',
          icon: Icons.table_rows_rounded,
          onPick: (v) => set(v == 'set' ? with_(titles: (r1 + 1, r2 + 1)) : with_(clearTitles: true)),
          items: [('set', const Text('تكرار الصفوف المحددة')), ('clear', Text(p.titleRows == null ? 'إلغاء التكرار' : 'إلغاء التكرار (${p.titleRows!.$1}–${p.titleRows!.$2})'))],
        ),
        RibbonMenu<String>(
          key: const Key('xed_breaks'),
          tip: 'فواصل الصفحات',
          text: 'فواصل',
          icon: Icons.insert_page_break_outlined,
          onPick: (v) => _book(() {
            v == 'clear' ? clearPageBreaks(sheet) : addPageBreak(sheet, r1, c1);
            return _keep();
          }),
          items: const [('add', Text('إدراج فاصل عند الخلية')), ('clear', Text('إزالة كل الفواصل'))],
        ),
        RibbonAction(key: const Key('xed_page'), Icons.settings_rounded, 'كل الإعدادات', pageSetupDialog),
      ]),
      RibbonGroup('تغيير الحجم لملاءمة الصفحة', [
        RibbonMenu<int>(key: const Key('xed_fitw'), tip: 'العرض بعدد الصفحات', text: p.fitWidth == 0 ? 'العرض: تلقائي' : 'العرض: ${p.fitWidth}', onPick: (v) => set(with_(fitWidth: v)), items: [for (var i = 0; i <= 5; i++) (i, Text(i == 0 ? 'تلقائي' : '${counted(i, 'صفحة')}'))]),
        RibbonMenu<int>(key: const Key('xed_fith'), tip: 'الارتفاع بعدد الصفحات', text: p.fitHeight == 0 ? 'الارتفاع: تلقائي' : 'الارتفاع: ${p.fitHeight}', onPick: (v) => set(with_(fitHeight: v)), items: [for (var i = 0; i <= 10; i++) (i, Text(i == 0 ? 'تلقائي' : '${counted(i, 'صفحة')}'))]),
        RibbonMenu<int>(key: const Key('xed_scale'), tip: 'مقياس الطباعة', text: '${p.scale}%', onPick: (v) => set(with_(scale: v, fitWidth: 0, fitHeight: 0)), items: [for (final v in const [50, 60, 70, 80, 90, 100, 120, 150, 200]) (v, Text('$v%'))]),
      ]),
      RibbonGroup('خيارات الورقة', [
        RibbonAction(key: const Key('xed_pgrid'), Icons.grid_on_rounded, 'طباعة الشبكة', () => set(with_(grid: !p.gridLines)), on: p.gridLines),
        RibbonAction(key: const Key('xed_rtl'), Icons.format_textdirection_r_to_l_rounded, 'الورقة من اليمين', () => _view1((s) => setSheetRtl(s, !sheetRtl(s))), on: sheetRtl(sheet)),
      ]),
    ]);
  }

  /// تغيير في العرض (اتجاه الورقة، الشبكة، التجميد): خطوة تراجع بلا إعادة حساب.
  void _view1(void Function(XSheet s) f) {
    snapshot();
    setState(() {
      f(sheet);
      _layout = null;
    });
  }

  Widget _formulaTab() => RibbonBar([
        RibbonGroup('مكتبة الدوال', [
          RibbonAction(key: const Key('xed_function'), Icons.functions_rounded, 'إدراج دالة', () => functionDialog()),
          for (final f in AggFn.values) RibbonAction(key: Key('xed_fn_${f.name}'), Icons.calculate_outlined, f.label, () => autoSum(f)),
        ]),
        RibbonGroup('حسب النوع', [
          for (final g in formulaGroups) RibbonAction(key: Key('xed_fg_$g'), Icons.folder_special_outlined, g, () => functionDialog(group: g)),
        ]),
        RibbonGroup('الأسماء', [
          RibbonAction(key: const Key('xed_names'), Icons.label_outline_rounded, 'إدارة الأسماء', namesDialog),
        ]),
        RibbonGroup('تدقيق الصيغ', [
          RibbonAction(key: const Key('xed_showf'), Icons.code_rounded, 'إظهار الصيغ', () => setState(() => _showFormulas = !_showFormulas), on: _showFormulas),
          RibbonAction(key: const Key('xed_errors'), Icons.error_outline_rounded, 'البحث عن الأخطاء', findErrors),
          RibbonAction(key: const Key('xed_calc'), Icons.refresh_rounded, 'حساب الآن', () => setState(_after)),
          RibbonAction(key: const Key('xed_tovalues'), Icons.looks_one_outlined, 'تحويل إلى قيم', formulasToValuesSel),
        ]),
      ]);

  Widget _dataBar() => RibbonBar([
        RibbonGroup('فرز وتصفية', [
          RibbonAction(key: const Key('xed_sort_asc'), Icons.arrow_upward_rounded, 'فرز تصاعدي', () => sortBy(true)),
          RibbonAction(key: const Key('xed_sort_desc'), Icons.arrow_downward_rounded, 'فرز تنازلي', () => sortBy(false)),
          RibbonAction(key: const Key('xed_sort_custom'), Icons.sort_rounded, 'فرز مخصص', sortDialog),
          RibbonAction(key: const Key('xed_filter'), Icons.filter_alt_rounded, 'تصفية العمود', filter, on: _filtered),
          RibbonAction(key: const Key('xed_filter_btns'), Icons.arrow_drop_down_circle_outlined, 'أزرار التصفية', toggleFilterButtons, on: _filterCells.isNotEmpty),
          RibbonAction(key: const Key('xed_unfilter'), Icons.filter_alt_off_rounded, 'إظهار الكل', _filtered ? unfilter : null),
        ]),
        RibbonGroup('أدوات البيانات', [
          RibbonAction(key: const Key('xed_textcols'), Icons.view_column_rounded, 'نص إلى أعمدة', textColumnsDialog),
          RibbonAction(key: const Key('xed_dedupe'), Icons.copy_all_rounded, 'إزالة المكرر', dedupeDialog),
          RibbonAction(key: const Key('xed_valid'), Icons.fact_check_outlined, 'التحقق من البيانات', validationDialog, on: validationAt(sheet, ar, ac) != null),
          RibbonAction(key: const Key('xed_dups'), Icons.difference_outlined, 'تمييز المكرر', markDuplicates, on: _dups.isNotEmpty),
          RibbonAction(key: const Key('xed_undups'), Icons.layers_clear_rounded, 'إزالة التمييز', _dups.isEmpty ? null : unmarkDuplicates),
          RibbonAction(key: const Key('xed_empty'), Icons.cleaning_services_rounded, 'حذف الفارغ', () {
            final n = _op(() => removeEmpty(sheet));
            if (n != null) _snack(n == 0 ? 'لا توجد صفوف أو أعمدة فارغة' : 'حُذف ${showNumber('$n')} صف وعمود فارغ');
          }),
        ]),
        RibbonGroup('الملخص', [
          RibbonAction(key: const Key('xed_totals'), Icons.functions_rounded, 'صف إجمالي', () => _op(() => addTotals(sheet, AggFn.sum))),
          RibbonAction(key: const Key('xed_pivot2'), Icons.pivot_table_chart_rounded, 'ملخص محوري', pivotDialog),
        ]),
        RibbonGroup('الصفوف والأعمدة', [
          for (final (k, icon, label) in const [
            ('row_above', Icons.vertical_align_top_rounded, 'صف فوق'), ('row_below', Icons.vertical_align_bottom_rounded, 'صف تحت'), ('col_before', Icons.keyboard_double_arrow_right_rounded, 'عمود قبل'), ('col_after', Icons.keyboard_double_arrow_left_rounded, 'عمود بعد'), //
            ('del_rows', Icons.table_rows_outlined, 'حذف الصفوف'), ('del_cols', Icons.view_column_outlined, 'حذف الأعمدة'), ('clear', Icons.backspace_outlined, 'مسح المحتوى'),
          ])
            RibbonAction(key: Key('xed_$k'), icon, label, () => rowsOp(k)),
        ]),
      ]);

  /// تصفية فعلية (لا مجرد صف أخفاه المستخدم).
  bool get _filtered => sheet.doc.rootElement.childElements.any((e) => e.localName == 'autoFilter' && e.childElements.isNotEmpty);

  Widget _reviewBar() {
    final here = _comments.contains((ar, ac));
    return RibbonBar([
      RibbonGroup('التعليقات', [
        RibbonAction(key: const Key('xed_comment2'), Icons.add_comment_outlined, here ? 'تعديل التعليق' : 'تعليق جديد', commentDialog, on: here),
        RibbonAction(
            key: const Key('xed_comment_del'),
            Icons.comments_disabled_outlined,
            'حذف',
            here
                ? () => _book(() {
                      setComment(sheet, ar, ac, '');
                      return _keep();
                    })
                : null),
        RibbonAction(key: const Key('xed_comment_prev'), Icons.arrow_upward_rounded, 'السابق', _comments.isEmpty ? null : () => _nextComment(-1)),
        RibbonAction(key: const Key('xed_comment_next'), Icons.arrow_downward_rounded, 'التالي', _comments.isEmpty ? null : () => _nextComment(1)),
      ]),
      RibbonGroup('الحماية', [
        RibbonAction(key: const Key('xed_protect'), sheetProtected(sheet) ? Icons.lock_open_rounded : Icons.lock_outline_rounded, sheetProtected(sheet) ? 'إلغاء حماية الورقة' : 'حماية الورقة', protectDialog, on: sheetProtected(sheet)),
        RibbonAction(key: const Key('xed_locked'), Icons.enhanced_encryption_outlined, 'قفل الخلية', sheetProtected(sheet) ? null : () => restyleSel(locked: !look(sheet.cell(ar, ac)?.style).locked), on: look(sheet.cell(ar, ac)?.style).locked),
      ]),
      RibbonGroup('التدقيق', [
        RibbonAction(key: const Key('xed_stats'), Icons.query_stats_rounded, 'إحصاءات المصنف', infoDialog),
        RibbonAction(key: const Key('xed_errors2'), Icons.error_outline_rounded, 'أخطاء الصيغ', findErrors),
      ]),
    ]);
  }

  void _nextComment(int d) {
    final l = _comments.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final i = l.indexWhere((k) => k.$1 > ar || (k.$1 == ar && k.$2 >= ac));
    final at = d > 0 ? (i < 0 ? 0 : (l[i] == (ar, ac) ? i + 1 : i)) : (i < 0 ? l.length - 1 : i - 1);
    final k = l[at % l.length];
    select(k.$1, k.$2);
    _snack(commentsOf(sheet)[k] ?? '');
  }

  Widget _viewBar() {
    final f = frozen(sheet);
    return RibbonBar([
      RibbonGroup('تجميد الأجزاء', [
        RibbonAction(key: const Key('xed_freeze'), Icons.push_pin_rounded, 'تجميد عند الخلية', ar == 0 && ac == 0 ? null : () => _view1((s) => freeze(s, ar, ac)), on: f.$1 > 1 || f.$2 > 1),
        RibbonAction(key: const Key('xed_freeze_row'), Icons.table_rows_rounded, 'الصف العلوي', () => _view1((s) => freeze(s, 1, 0)), on: f == (1, 0)),
        RibbonAction(key: const Key('xed_freeze_col'), Icons.view_column_rounded, 'العمود الأول', () => _view1((s) => freeze(s, 0, 1)), on: f == (0, 1)),
        RibbonAction(key: const Key('xed_unfreeze'), Icons.push_pin_outlined, 'إلغاء التجميد', f == (0, 0) ? null : () => _view1((s) => freeze(s, 0, 0))),
      ]),
      RibbonGroup('إظهار', [
        RibbonAction(key: const Key('xed_grid'), Icons.grid_4x4_rounded, 'خطوط الشبكة', () => _view1((s) => setGridShown(s, !gridShown(s))), on: gridShown(sheet)),
        RibbonAction(key: const Key('xed_heads'), Icons.border_top_rounded, 'العناوين', () => setState(() => _showHeads = !_showHeads), on: _showHeads),
        RibbonAction(key: const Key('xed_bar'), Icons.functions_rounded, 'شريط الصيغة', () => setState(() => _showBar = !_showBar), on: _showBar),
        RibbonAction(key: const Key('xed_rtl2'), Icons.format_textdirection_r_to_l_rounded, 'من اليمين لليسار', () => _view1((s) => setSheetRtl(s, !sheetRtl(s))), on: sheetRtl(sheet)),
      ]),
      RibbonGroup('تكبير وتصغير', [
        RibbonAction(key: const Key('xed_zoom100'), Icons.looks_one_rounded, '100%', () => _setZoom(1)),
        RibbonAction(key: const Key('xed_zoomsel'), Icons.zoom_in_map_rounded, 'التكبير إلى التحديد', _zoomToSelection),
        RibbonIcon(key: const Key('xed_zoomin'), Icons.zoom_in_rounded, 'تكبير', () => _setZoom(zoom * 1.15)),
        RibbonIcon(key: const Key('xed_zoomout'), Icons.zoom_out_rounded, 'تصغير', () => _setZoom(zoom / 1.15)),
      ]),
      RibbonGroup('الأوراق', [
        RibbonAction(key: const Key('xed_sheets'), Icons.layers_outlined, 'كل الأوراق', sheetsDialog),
      ]),
    ]);
  }

  void _zoomToSelection() {
    final l = layout;
    final w = l.colX[math.min(c2, l.cols - 1)] + l.colW[math.min(c2, l.cols - 1)] - l.colX[math.min(c1, l.cols - 1)];
    final h = l.rowY[math.min(r2, l.rows - 1)] + l.rowH[math.min(r2, l.rows - 1)] - l.rowY[math.min(r1, l.rows - 1)];
    if (w <= 0 || h <= 0) return;
    _setZoom(math.min((_view.width - gridHeadW - 10) / w, (_view.height - gridHeadH - 10) / h));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_hScroll.hasClients) _hScroll.jumpTo((layout.colX[math.min(c1, layout.cols - 1)] * zoom).clamp(0, _hScroll.position.maxScrollExtent));
      if (_vScroll.hasClients) _vScroll.jumpTo((layout.rowY[math.min(r1, layout.rows - 1)] * zoom).clamp(0, _vScroll.position.maxScrollExtent));
    });
  }

  void findErrors() {
    final l = [
      for (final r in sheet.rows.entries)
        for (final c in r.value.cells.entries)
          if (c.value.kind == XKind.err) (r.key, c.key),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    if (l.isEmpty) return _snack('لا توجد أخطاء في صيغ هذه الورقة');
    final k = l.firstWhere((k) => k.$1 > ar || (k.$1 == ar && k.$2 > ac), orElse: () => l.first);
    select(k.$1, k.$2);
    const why = {'#DIV/0!': 'قسمة على صفر أو خلية فارغة', '#N/A': 'القيمة المطلوبة غير موجودة', '#NAME?': 'اسم دالة أو نطاق غير معروف', '#REF!': 'مرجع إلى خلايا محذوفة', '#VALUE!': 'نوع القيمة لا يناسب العملية (نص بدل رقم)', '#NUM!': 'رقم خارج المسموح', '#NULL!': 'نطاقان لا يتقاطعان'};
    final t = sheet.text(k.$1, k.$2);
    _snack('${showNumber('${l.indexOf(k) + 1} من ${l.length}')}: ${a1(k.$1, k.$2)} ← ${why[t] ?? t}');
  }

  void formulasToValuesSel() {
    final sel = [for (final k in _selCells.take(200000)) if (sheet.cell(k.$1, k.$2)?.formula != null) k];
    if (sel.isEmpty) return _snack('لا توجد معادلات في التحديد');
    if (_blocked(sel)) return;
    snapshot(sel);
    setState(() {
      for (final (r, c) in sel) {
        final x = sheet.cell(r, c)!;
        sheet.set(r, c, XCell(x.kind, x.text, style: x.style));
      }
      _after();
    });
    _snack('تحوّلت ${showNumber('${sel.length}')} معادلة إلى قيمتها');
  }
}
