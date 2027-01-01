// ignore_for_file: invalid_use_of_protected_member
part of 'pptx_editor_screen.dart';

/// تبويبات الشريط وشريط الحالة.
extension _Tabs on PptxEditorScreenState {
  Widget _fileBar() => RibbonBar([
        RibbonGroup('عرض', [
          RibbonAction(key: const Key('ped_new'), Icons.note_add_outlined, 'جديد', () => openOther(blank: true)),
          RibbonAction(key: const Key('ped_open'), Icons.folder_open_rounded, 'فتح', () => openOther(blank: false)),
        ]),
        RibbonGroup('حفظ', [
          RibbonAction(key: const Key('ped_save2'), Icons.save_outlined, 'حفظ', save),
          RibbonAction(key: const Key('ped_saveas'), Icons.save_as_rounded, 'حفظ باسم وصيغة', saveAsDialog),
          RibbonAction(key: const Key('ped_pdf'), Icons.picture_as_pdf_outlined, 'تصدير PDF', () => export('pdf', baseName(name))),
        ]),
        RibbonGroup('طباعة ومشاركة', [
          RibbonAction(key: const Key('ped_print2'), Icons.print_outlined, 'طباعة', printDeck),
          RibbonAction(key: const Key('ped_share'), Icons.share_outlined, 'مشاركة', shareFile),
        ]),
        RibbonGroup('العرض', [RibbonAction(key: const Key('ped_info'), Icons.info_outline_rounded, 'معلومات', infoDialog)]),
      ]);

  Widget _homeBar() {
    final p = para, on = canFormat, r = look, a = p?.align ?? 'r';
    final font = _typing == null ? (r == null ? null : (isRtlText(r.text) ? r.fontCs ?? r.font : r.font)) : elems(_typing!, 'latin').firstOrNull?.getAttribute('typeface') ?? r?.font;
    return RibbonBar([
      RibbonGroup('الحافظة', [
        RibbonIcon(key: const Key('ped_paste'), Icons.content_paste_rounded, 'لصق (Ctrl+V)', paste),
        RibbonIcon(key: const Key('ped_cut'), Icons.content_cut_rounded, 'قص (Ctrl+X)', () => copySel(cut: true)),
        RibbonIcon(key: const Key('ped_copy'), Icons.copy_rounded, 'نسخ (Ctrl+C)', copySel),
        RibbonIcon(key: const Key('ped_painter'), Icons.format_paint_outlined, 'نسخ التنسيق', pickLook, on: painter != null),
      ]),
      RibbonGroup('الشرائح', [
        RibbonAction(key: const Key('ped_addslide'), Icons.add_to_photos_outlined, 'شريحة جديدة', addSlide),
        RibbonIcon(key: const Key('ped_addlayout'), Icons.arrow_drop_down_circle_outlined, 'شريحة جديدة بتخطيط…', () => layoutDialog(create: true)),
        RibbonAction(key: const Key('ped_layout'), Icons.dashboard_outlined, 'التخطيط', count == 0 ? null : layoutDialog),
        RibbonIcon(key: const Key('ped_dupslide'), Icons.copy_all_rounded, 'تكرار الشريحة', count == 0 ? null : duplicateSlides),
        RibbonIcon(key: const Key('ped_delslide'), Icons.delete_outline_rounded, 'حذف الشريحة', count == 0 ? null : () => askEditorDelete(context, count == 0 || _picks.length == 1 ? 'الشريحة' : 'الشرائح المحددة (${showNumber('${_picks.length}')})', deleteSlides)),
      ]),
      RibbonGroup('الخط', [
        RibbonMenu<String>(
          key: const Key('ped_font'),
          tip: 'نوع الخط',
          text: font ?? 'الخط',
          onPick: (f) => styleText((r) => runFont(r, f)),
          items: [for (final f in {...editorFonts, if (font != null) font}) (f, Text(f, style: TextStyle(fontFamily: f)))],
        ),
        RibbonMenu<double>(
          key: const Key('ped_size'),
          tip: 'حجم الخط',
          text: on ? formShort(fontSize) : 'الحجم',
          onPick: (v) => v == 0 ? sizeInput() : setSize(v),
          items: [for (final s in deckFontSizes) (s, Text(formShort(s))), (0.0, const Text('حجم آخر…'))],
        ),
        RibbonIcon(key: const Key('ped_grow'), Icons.text_increase_rounded, 'تكبير الخط (Ctrl+])', on ? () => growFont(1) : null),
        RibbonIcon(key: const Key('ped_shrink'), Icons.text_decrease_rounded, 'تصغير الخط (Ctrl+[)', on ? () => growFont(-1) : null),
        const RibbonSep(),
        RibbonIcon(key: const Key('ped_bold'), Icons.format_bold_rounded, 'عريض (Ctrl+B)', on ? toggleBold : null, on: on && bold),
        RibbonIcon(key: const Key('ped_italic'), Icons.format_italic_rounded, 'مائل (Ctrl+I)', on ? toggleItalic : null, on: on && italic),
        RibbonIcon(key: const Key('ped_underline'), Icons.format_underlined_rounded, 'تسطير (Ctrl+U)', on ? toggleUnderline : null, on: on && underline),
        RibbonIcon(key: const Key('ped_strike'), Icons.format_strikethrough_rounded, 'يتوسطه خط', on ? toggleStrike : null, on: on && strike),
        RibbonIcon(key: const Key('ped_sub'), Icons.subscript_rounded, 'منخفض', on ? () => script(-1) : null, on: (r?.baseline ?? 0) < 0),
        RibbonIcon(key: const Key('ped_sup'), Icons.superscript_rounded, 'مرتفع', on ? () => script(1) : null, on: (r?.baseline ?? 0) > 0),
        const RibbonSep(),
        RibbonIcon(key: const Key('ped_color'), Icons.format_color_text_rounded, 'لون الكتابة', on ? textColor : null, color: hexColor(r?.color.hex ?? '000000')),
        RibbonIcon(key: const Key('ped_highlight'), Icons.border_color_rounded, 'لون التظليل', on ? highlight : null, color: r?.highlight == null ? Colors.transparent : hexColor(r!.highlight!)),
        RibbonIcon(key: const Key('ped_clear'), Icons.format_clear_rounded, 'مسح التنسيق', on ? clearFormat : null),
      ]),
      RibbonGroup('الفقرة', [
        RibbonMenu<String>(key: const Key('ped_bullets'), tip: 'علامات نقطية', text: '', icon: Icons.format_list_bulleted_rounded, onPick: (v) => paraText((x) => paraBullet(x, v)), items: [for (final (v, t) in deckBullets) (v, Text(t))]),
        RibbonMenu<String>(key: const Key('ped_numbers'), tip: 'ترقيم', text: '', icon: Icons.format_list_numbered_rounded, onPick: (v) => paraText((x) => paraBullet(x, v)), items: [('', const Text('بلا ترقيم')), for (final (v, t) in deckNumbers) (v, Text(t))]),
        RibbonIcon(key: const Key('ped_out'), Icons.format_indent_decrease_rounded, 'مستوى أعلى (Shift+Tab)', on ? () => level(-1) : null),
        RibbonIcon(key: const Key('ped_in'), Icons.format_indent_increase_rounded, 'مستوى أدنى (Tab)', on ? () => level(1) : null),
        const RibbonSep(),
        RibbonIcon(key: const Key('ped_right'), Icons.format_align_right_rounded, 'محاذاة لليمين (Ctrl+R)', on ? () => align('r') : null, on: on && a == 'r'),
        RibbonIcon(key: const Key('ped_center'), Icons.format_align_center_rounded, 'توسيط (Ctrl+E)', on ? () => align('ctr') : null, on: on && a == 'ctr'),
        RibbonIcon(key: const Key('ped_left'), Icons.format_align_left_rounded, 'محاذاة لليسار (Ctrl+L)', on ? () => align('l') : null, on: on && a == 'l'),
        RibbonIcon(key: const Key('ped_justify'), Icons.format_align_justify_rounded, 'ضبط (Ctrl+J)', on ? () => align('just') : null, on: on && a == 'just'),
        RibbonIcon(key: const Key('ped_rtl'), Icons.format_textdirection_r_to_l_rounded, 'من اليمين لليسار', on ? () => setRtl(true) : null, on: on && (p?.rtl ?? false)),
        RibbonIcon(key: const Key('ped_ltr'), Icons.format_textdirection_l_to_r_rounded, 'من اليسار لليمين', on ? () => setRtl(false) : null, on: on && !(p?.rtl ?? true)),
        const RibbonSep(),
        RibbonMenu<double>(
          key: const Key('ped_spacing'),
          tip: 'تباعد الأسطر',
          text: '',
          icon: Icons.format_line_spacing_rounded,
          onPick: (v) => v == 0 ? spacingDialog() : paraText((x) => paraSpacing(x, line: v)),
          items: const [(0.9, Text('0.9')), (1.0, Text('1.0')), (1.15, Text('1.15')), (1.5, Text('1.5')), (2.0, Text('2.0')), (0.0, Text('خيارات التباعد…'))],
        ),
        RibbonMenu<String>(
          key: const Key('ped_anchor'),
          tip: 'محاذاة النص عمودياً',
          text: '',
          icon: Icons.vertical_align_center_rounded,
          onPick: _anchor,
          items: const [('t', Text('أعلى')), ('ctr', Text('وسط')), ('b', Text('أسفل')), ('box', Text('خيارات مربع النص…'))],
        ),
      ]),
      RibbonGroup('رسم', [
        RibbonAction(key: const Key('ped_shapes'), Icons.category_outlined, 'أشكال', shapesDialog),
        RibbonAction(key: const Key('ped_textbox'), Icons.text_fields_rounded, 'مربع نص', insertTextBox),
        _arrangeMenu('ped_arrange'),
        RibbonIcon(key: const Key('ped_fill'), Icons.format_color_fill_rounded, 'تعبئة الشكل', sel.isEmpty ? null : fillColor, color: selected.firstOrNull?.fill?.color == null ? Colors.transparent : hexColor(selected.first.fill!.color!.hex)),
        RibbonIcon(key: const Key('ped_line'), Icons.border_style_rounded, 'إطار الشكل', sel.isEmpty ? null : lineDialog, color: selected.firstOrNull?.line == null ? Colors.transparent : hexColor(selected.first.line!.color.hex)),
      ]),
      RibbonGroup('تحرير', [
        RibbonIcon(key: const Key('ped_find'), Icons.find_replace_rounded, 'بحث واستبدال (Ctrl+F)', () => setState(() => _search = !_search), on: _search),
        RibbonIcon(key: const Key('ped_all'), Icons.select_all_rounded, 'تحديد الكل (Ctrl+A)', selectAll),
      ]),
    ]);
  }

  void _anchor(String v) {
    if (v == 'box') {
      textBoxDialog();
      return;
    }
    if (_tbl != null) {
      return _tableOp((s, r1, r2, c1, c2) {
        for (var r = r1; r <= r2; r++) {
          for (var c = c1; c <= c2; c++) {
            cellAnchor(s.table!.rows[r][c].el, v);
          }
        }
      });
    }
    _leaves((s) => setTextBox(bodyOf(s.el), anchor: v), (s) => s.text != null);
  }

  Widget _arrangeMenu(String key) => RibbonMenu<String>(
        key: Key(key),
        tip: 'ترتيب ومحاذاة',
        text: 'ترتيب',
        icon: Icons.layers_outlined,
        onPick: (v) => switch (v) {
          'front' || 'back' || 'up' || 'down' => order(v),
          'group' => group(),
          'ungroup' => ungroupSel(),
          'r90' => rotateSel(90),
          'l90' => rotateSel(-90),
          'fh' => flipSel(h: true),
          'fv' => flipSel(h: false),
          _ => arrange(v),
        },
        items: const [
          ('front', _Item(Icons.flip_to_front_rounded, 'إحضار إلى الأمام')), ('up', _Item(Icons.arrow_upward_rounded, 'خطوة للأمام')), ('down', _Item(Icons.arrow_downward_rounded, 'خطوة للخلف')), ('back', _Item(Icons.flip_to_back_rounded, 'إرسال إلى الخلف')), //
          ('group', _Item(Icons.workspaces_rounded, 'تجميع (Ctrl+G)')), ('ungroup', _Item(Icons.workspaces_outline, 'فك التجميع')), //
          ('right', _Item(Icons.align_horizontal_right_rounded, 'محاذاة لليمين')), ('hcenter', _Item(Icons.align_horizontal_center_rounded, 'توسيط أفقي')), ('left', _Item(Icons.align_horizontal_left_rounded, 'محاذاة لليسار')), //
          ('top', _Item(Icons.align_vertical_top_rounded, 'محاذاة للأعلى')), ('vcenter', _Item(Icons.align_vertical_center_rounded, 'توسيط عمودي')), ('bottom', _Item(Icons.align_vertical_bottom_rounded, 'محاذاة للأسفل')), //
          ('hspace', _Item(Icons.horizontal_distribute_rounded, 'توزيع أفقي')), ('vspace', _Item(Icons.vertical_distribute_rounded, 'توزيع عمودي')), //
          ('r90', _Item(Icons.rotate_right_rounded, 'تدوير لليمين 90°')), ('l90', _Item(Icons.rotate_left_rounded, 'تدوير لليسار 90°')), ('fh', _Item(Icons.flip_rounded, 'قلب أفقي')), ('fv', _Item(Icons.swap_vert_rounded, 'قلب عمودي')),
        ],
      );

  Widget _insertBar() => RibbonBar([
        RibbonGroup('الشرائح', [
          RibbonAction(key: const Key('ped_ins_slide'), Icons.add_to_photos_outlined, 'شريحة جديدة', () => layoutDialog(create: true)),
          RibbonAction(key: const Key('ped_ins_file'), Icons.library_add_outlined, 'شرائح من ملف', insertFromFile),
        ]),
        RibbonGroup('جداول وصور', [
          RibbonAction(key: const Key('ped_table'), Icons.table_chart_outlined, 'جدول', tableDialog),
          RibbonAction(key: const Key('ped_picture'), Icons.image_outlined, 'صورة', insertPicture),
          RibbonAction(key: const Key('ped_ink'), Icons.draw_rounded, 'رسم باليد', drawInk),
        ]),
        RibbonGroup('رسوم توضيحية', [
          RibbonAction(key: const Key('ped_ins_shape'), Icons.category_outlined, 'أشكال', shapesDialog),
          RibbonIcon(key: const Key('ped_ins_line'), Icons.horizontal_rule_rounded, 'خط', () => insertLine(arrow: false)),
          RibbonIcon(key: const Key('ped_ins_arrow'), Icons.arrow_right_alt_rounded, 'سهم', () => insertLine(arrow: true)),
          RibbonAction(key: const Key('ped_chart'), Icons.bar_chart_rounded, 'رسم بياني', () {
            // فوق رسم محدد: رسم جديد لا تعديل القديم
            if (selected.length == 1 && selected.single.kind == PKind.chart) select(const []);
            chartDialog();
          }),
        ]),
        RibbonGroup('نص', [
          RibbonAction(key: const Key('ped_ins_text'), Icons.text_fields_rounded, 'مربع نص', insertTextBox),
          RibbonAction(key: const Key('ped_footer'), Icons.tag_rounded, 'رقم الشريحة وتذييل', count == 0 ? null : footerDialog),
          RibbonAction(key: const Key('ped_date'), Icons.event_outlined, 'تاريخ', dateDialog),
          RibbonAction(key: const Key('ped_symbol'), Icons.emoji_symbols_rounded, 'رمز', symbolDialog),
        ]),
        RibbonGroup('ارتباطات', [
          RibbonAction(key: const Key('ped_link'), Icons.link_rounded, 'ارتباط', linkDialog),
          RibbonAction(key: const Key('ped_ins_comment'), Icons.add_comment_outlined, 'تعليق', addComment),
        ]),
      ]);

  Widget _designBar() => RibbonBar([
        RibbonGroup('السمات', [
          for (final (i, (n, c, f)) in slideThemes.indexed)
            Tooltip(
              message: n,
              child: InkWell(
                key: Key('ped_theme_$i'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => applyTheme(i),
                child: Container(
                  width: 62,
                  height: 38,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
                  decoration: BoxDecoration(color: hexColor(c[1]), border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(6)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text('أب', style: TextStyle(fontSize: 13, height: 1.1, color: hexColor(c[0]), fontFamily: f)),
                    Row(children: [for (final h in c.sublist(4, 10)) Expanded(child: Container(height: 6, color: hexColor(h)))]),
                  ]),
                ),
              ),
            ),
        ]),
        RibbonGroup('تخصيص', [
          RibbonAction(key: const Key('ped_deckfont'), Icons.font_download_outlined, 'خط العرض', deckFont),
          RibbonAction(key: const Key('ped_slidesize'), Icons.aspect_ratio_rounded, 'حجم الشريحة', slideSizeDialog),
          RibbonAction(key: const Key('ped_bg'), Icons.format_color_fill_rounded, 'الخلفية', count == 0 ? null : backgroundDialog),
          RibbonAction(key: const Key('ped_layout2'), Icons.dashboard_outlined, 'التخطيط', count == 0 ? null : layoutDialog),
        ]),
      ]);

  Widget _transBar() {
    final (k, s, a) = _trans;
    return RibbonBar([
      RibbonGroup('الانتقال إلى هذه الشريحة', [
        RibbonMenu<String>(key: const Key('ped_trans'), tip: 'نوع الانتقال', text: slideTransitions.firstWhere((t) => t.$1 == k, orElse: () => (k, 'آخر')).$2, icon: Icons.auto_awesome_motion_rounded, onPick: (v) => _setTrans(kind: v), items: [for (final (v, t) in slideTransitions) (v, Text(t))]),
        RibbonMenu<String>(key: const Key('ped_speed'), tip: 'السرعة', text: const {'slow': 'بطيء', 'med': 'متوسط', 'fast': 'سريع'}[s] ?? 'متوسط', icon: Icons.speed_rounded, onPick: (v) => _setTrans(speed: v), items: const [('slow', Text('بطيء')), ('med', Text('متوسط')), ('fast', Text('سريع'))]),
      ]),
      RibbonGroup('التوقيت', [
        RibbonAction(key: const Key('ped_auto'), Icons.timer_outlined, a == null ? 'تلقائي بعد…' : 'بعد ${showNumber(formShort(a))} ث', count == 0 ? null : _autoAdvance, on: a != null),
        RibbonAction(
            key: const Key('ped_trans_all'),
            Icons.done_all_rounded,
            'تطبيق على الكل',
            count == 0
                ? null
                : () {
                    _setTrans(all: true);
                    _snack('طُبّق الانتقال على كل الشرائح');
                  }),
      ]),
      RibbonGroup('معاينة', [RibbonAction(key: const Key('ped_trans_play'), Icons.play_circle_outline_rounded, 'معاينة', play)]),
    ]);
  }

  Widget _animBar() {
    final s = selected.firstOrNull, a = s == null ? null : _anims.where((x) => x.shape == s.id).firstOrNull;
    return RibbonBar([
      RibbonGroup('حركة دخول الشكل المحدد', [
        RibbonIcon(key: const Key('ped_anim_none'), Icons.block_rounded, 'بلا حركة', s == null ? null : () => _setAnim(''), on: s != null && a == null),
        for (final (k, t) in slideEffects)
          RibbonAction(key: Key('ped_anim_$k'), switch (k) { 'appear' => Icons.star_outline_rounded, 'fade' => Icons.blur_on_rounded, 'fly' => Icons.flight_takeoff_rounded, 'zoom' => Icons.zoom_in_rounded, _ => Icons.swipe_up_rounded }, t, s == null ? null : () => _setAnim(k), on: a?.effect == k),
      ]),
      RibbonGroup('التوقيت', [
        RibbonMenu<bool>(key: const Key('ped_anim_start'), tip: 'متى تبدأ', text: a == null || a.click ? 'عند النقر' : 'مع السابق', icon: Icons.ads_click_rounded, onPick: (v) => a == null ? _snack('اختر حركة للشكل أولاً') : _setAnim(null, click: v), items: const [(true, Text('عند النقر')), (false, Text('مع السابق'))]),
        RibbonMenu<double>(key: const Key('ped_anim_time'), tip: 'المدة', text: '${formShort(a?.seconds ?? 0.5)} ث', icon: Icons.timer_outlined, onPick: (v) => a == null ? _snack('اختر حركة للشكل أولاً') : _setAnim(null, seconds: v), items: const [(0.25, Text('0.25 ثانية')), (0.5, Text('0.5 ثانية')), (1.0, Text('ثانية')), (2.0, Text('ثانيتان')), (3.0, Text('3 ثوانٍ'))]),
        RibbonAction(key: const Key('ped_anim_list'), Icons.format_list_numbered_rounded, 'الترتيب (${showNumber('${_anims.length}')})', animList),
      ]),
      RibbonGroup('معاينة', [RibbonAction(key: const Key('ped_anim_play'), Icons.play_circle_outline_rounded, 'معاينة', play)]),
    ]);
  }

  Widget _showBar() => RibbonBar([
        RibbonGroup('بدء العرض', [
          RibbonAction(key: const Key('ped_show_start'), Icons.play_arrow_rounded, 'من البداية (F5)', () => play(fromStart: true)),
          RibbonAction(key: const Key('ped_show_cur'), Icons.slideshow_rounded, 'من الشريحة الحالية', play),
          RibbonAction(key: const Key('ped_show_presenter'), Icons.co_present_outlined, 'طريقة المقدّم', () => play(presenter: true)),
        ]),
        RibbonGroup('إعداد', [
          RibbonAction(key: const Key('ped_hide'), Icons.visibility_off_outlined, count > 0 && pkg.hidden(cur) ? 'إظهار الشريحة' : 'إخفاء الشريحة', count == 0 ? null : toggleHidden, on: count > 0 && pkg.hidden(cur)),
          RibbonAction(key: const Key('ped_loop'), Icons.repeat_rounded, 'تكرار حتى Esc', () => setState(() => _loop = !_loop), on: _loop),
        ]),
      ]);

  Widget _reviewBar() => RibbonBar([
        RibbonGroup('تدقيق', [
          RibbonAction(key: const Key('ped_proof'), Icons.spellcheck_rounded, 'تدقيق إملائي', proofread),
          RibbonAction(key: const Key('ped_words'), Icons.numbers_rounded, 'عدد الكلمات', infoDialog),
        ]),
        RibbonGroup('التعليقات', [
          RibbonAction(key: const Key('ped_comment'), Icons.add_comment_outlined, 'تعليق جديد', count == 0 ? null : addComment),
          RibbonAction(key: const Key('ped_comments'), Icons.comment_outlined, 'التعليقات', commentsDialog),
        ]),
      ]);

  Widget _viewBar() => RibbonBar([
        RibbonGroup('طرق العرض', [
          RibbonAction(key: const Key('ped_normal'), Icons.view_sidebar_outlined, 'عادي', () => setState(() => _sorter = false), on: !_sorter),
          RibbonAction(key: const Key('ped_sort'), Icons.grid_view_rounded, 'فارز الشرائح', () {
            if (editing) endEdit();
            setState(() => _sorter = true);
          }, on: _sorter),
          RibbonAction(key: const Key('ped_notes_on'), Icons.sticky_note_2_outlined, 'الملاحظات', _toggleNotes, on: _notes),
        ]),
        RibbonGroup('تكبير', [
          RibbonAction(key: const Key('ped_fit'), Icons.fit_screen_outlined, 'ملاءمة', () {
            _stage.currentState?.resetPan();
            setZoom(1);
          }),
          RibbonIcon(key: const Key('ped_zoom_in'), Icons.zoom_in_rounded, 'تكبير', () => setZoom(zoom * 1.25)),
          RibbonIcon(key: const Key('ped_zoom_out'), Icons.zoom_out_rounded, 'تصغير', () => setZoom(zoom / 1.25)),
        ]),
      ]);

  void _toggleNotes() {
    _commitNotes();
    setState(() {
      _notes = !_notes;
      _notesFor = -1;
    });
  }

  /// أوامر المحدد: الجدول أو الصورة أو الشكل أو الخط، أو الشريحة نفسها.
  Widget _selBar() {
    final s = selected.firstOrNull;
    if (s == null) {
      return RibbonBar([
        RibbonGroup('الشريحة', [
          RibbonAction(key: const Key('psl_bg'), Icons.format_color_fill_rounded, 'الخلفية', count == 0 ? null : backgroundDialog),
          RibbonAction(key: const Key('psl_layout'), Icons.dashboard_outlined, 'التخطيط', count == 0 ? null : layoutDialog),
          RibbonAction(key: const Key('psl_dup'), Icons.copy_all_rounded, 'تكرار', count == 0 ? null : duplicateSlides),
          RibbonAction(key: const Key('psl_hide'), Icons.visibility_off_outlined, count > 0 && pkg.hidden(cur) ? 'إظهار' : 'إخفاء', count == 0 ? null : toggleHidden),
          RibbonAction(key: const Key('psl_del'), Icons.delete_outline_rounded, 'حذف', count == 0 ? null : () => askEditorDelete(context, count == 0 || _picks.length == 1 ? 'الشريحة' : 'الشرائح المحددة (${showNumber('${_picks.length}')})', deleteSlides)),
        ]),
      ]);
    }
    if (s.table != null) return _tableBar(s);
    final line = s.kind == PKind.line, pic = s.kind == PKind.picture, chart = s.kind == PKind.chart;
    return RibbonBar([
      if (chart) RibbonGroup('الرسم البياني', [RibbonAction(key: const Key('psh_chart'), Icons.edit_note_rounded, 'البيانات والنوع', chartDialog)]),
      if (pic)
        RibbonGroup('الصورة', [
          RibbonAction(key: const Key('psh_crop'), Icons.crop_rounded, 'قص', cropDialog),
          RibbonAction(key: const Key('psh_replace'), Icons.image_search_rounded, 'تغيير الصورة', changePicture),
        ]),
      if (!chart)
        RibbonGroup('الشكل', [
          if (s.kind == PKind.shape || s.kind == PKind.group) ...[
            RibbonIcon(key: const Key('psh_fill'), Icons.format_color_fill_rounded, 'تعبئة الشكل', fillColor, color: s.fill?.color == null ? Colors.transparent : hexColor(s.fill!.color!.hex)),
            RibbonIcon(key: const Key('psh_grad'), Icons.gradient_rounded, 'تعبئة متدرجة', gradientDialog),
          ],
          RibbonAction(key: const Key('psh_line'), Icons.border_style_rounded, line ? 'لون الخط ونمطه' : 'الإطار', lineDialog),
          if (!line) ...[
            RibbonIcon(key: const Key('psh_shadow'), Icons.filter_none_rounded, 'ظل', () => _leaves((x) => setShadow(x.el, !s.shadow), _box), on: s.shadow),
            if (s.kind != PKind.group) RibbonAction(key: const Key('psh_geom'), Icons.category_outlined, 'تغيير الشكل', changeShape),
          ],
          if (s.kind == PKind.shape) RibbonAction(key: const Key('psh_text'), Icons.text_fields_rounded, 'مربع النص', textBoxDialog),
        ]),
      RibbonGroup('ترتيب', [
        _arrangeMenu('psh_arrange'),
        RibbonIcon(key: const Key('psh_front'), Icons.flip_to_front_rounded, 'إحضار إلى الأمام', () => order('front')),
        RibbonIcon(key: const Key('psh_back'), Icons.flip_to_back_rounded, 'إرسال إلى الخلف', () => order('back')),
        if (sel.length > 1) RibbonAction(key: const Key('psh_group'), Icons.workspaces_rounded, 'تجميع', group),
        if (s.kind == PKind.group) RibbonAction(key: const Key('psh_ungroup'), Icons.workspaces_outline, 'فك التجميع', ungroupSel),
      ]),
      RibbonGroup('الحجم', [
        RibbonAction(key: const Key('psh_size'), Icons.straighten_rounded, '${formShort(s.box.w / 28.3465)} × ${formShort(s.box.h / 28.3465)} سم', sizeDialog),
        RibbonIcon(key: const Key('psh_dup'), Icons.control_point_duplicate_rounded, 'تكرار (Ctrl+D)', duplicateSel),
        RibbonIcon(key: const Key('psh_del'), Icons.delete_outline_rounded, 'حذف', () => askEditorDelete(context, 'المحدد', deleteSel)),
      ]),
    ]);
  }

  Widget _tableBar(PShape s) {
    final pr = elems(s.el, 'tblPr').firstOrNull;
    bool on(String n) => pr?.getAttribute(n) == '1';
    return RibbonBar([
      RibbonGroup('صفوف وأعمدة', [
        RibbonAction(key: const Key('ptb_row_above'), Icons.vertical_align_top_rounded, 'صف فوقه', () => _rowCol(row: true, after: false)),
        RibbonAction(key: const Key('ptb_row_below'), Icons.vertical_align_bottom_rounded, 'صف تحته', () => _rowCol(row: true, after: true)),
        RibbonAction(key: const Key('ptb_col_before'), Icons.keyboard_tab_rounded, 'عمود قبله', () => _rowCol(row: false, after: false)),
        RibbonAction(key: const Key('ptb_col_after'), Icons.keyboard_tab_rounded, 'عمود بعده', () => _rowCol(row: false, after: true)),
        RibbonMenu<String>(
          key: const Key('ptb_del'),
          tip: 'حذف',
          text: 'حذف',
          icon: Icons.delete_outline_rounded,
          onPick: (v) => askEditorDelete(context, switch (v) { 'table' => 'الجدول', 'row' => 'الصف', _ => 'العمود' }, () => v == 'table' ? _deleteTable() : _rowColDel(row: v == 'row')),
          items: const [('row', DangerText('حذف الصف')), ('col', DangerText('حذف العمود')), ('table', DangerText('حذف الجدول'))],
        ),
      ]),
      RibbonGroup('دمج', [
        RibbonAction(key: const Key('ptb_merge'), Icons.call_merge_rounded, 'دمج', _merge),
        RibbonIcon(key: const Key('ptb_merge_down'), Icons.vertical_align_center_rounded, 'دمج مع التي تحتها', () => _merge(down: true)),
        RibbonIcon(key: const Key('ptb_split'), Icons.call_split_rounded, 'إلغاء الدمج', () => _tableOp((s, r1, r2, c1, c2) => tableCellSplit(s.el, r1, c1))),
      ]),
      RibbonGroup('النمط', [
        RibbonMenu<String>(key: const Key('ptb_style'), tip: 'نمط الجدول', text: 'النمط', icon: Icons.style_outlined, onPick: (v) => _tableOp((s, _, __, ___, ____) => tableStyle(s.el, id: v)), items: [for (final (v, t) in slideTableStyles) (v, Text(t))]),
        for (final (n, key, t, f) in [('firstRow', 'ptb_head', 'صف العناوين', (bool v) => tableStyle(s.el, header: v)), ('bandRow', 'ptb_band', 'صفوف متناوبة', (bool v) => tableStyle(s.el, bands: v)), ('firstCol', 'ptb_first', 'العمود الأول', (bool v) => tableStyle(s.el, firstCol: v)), ('lastRow', 'ptb_total', 'صف الإجمالي', (bool v) => tableStyle(s.el, total: v)), ('rtl', 'ptb_rtl', 'من اليمين', (bool v) => tableStyle(s.el, rtl: v))])
          RibbonAction(key: Key(key), on(n) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, t, () => _tableOp((_, __, ___, ____, _____) => f(!on(n)))),
        RibbonIcon(key: const Key('ptb_shade'), Icons.format_color_fill_rounded, 'لون الخلية', _cellColor, color: cellA == null ? Colors.transparent : _cellHex(s)),
      ]),
      RibbonGroup('الأبعاد', [
        RibbonIcon(key: const Key('ptb_even_rows'), Icons.table_rows_outlined, 'صفوف متساوية', () => _tableOp((s, _, __, ___, ____) => tableEven(s.el, rows: true))),
        RibbonIcon(key: const Key('ptb_even_cols'), Icons.view_column_outlined, 'أعمدة متساوية', () => _tableOp((s, _, __, ___, ____) => tableEven(s.el, rows: false))),
        RibbonAction(key: const Key('ptb_size'), Icons.straighten_rounded, 'الحجم والمكان', sizeDialog),
        _arrangeMenu('ptb_arrange'),
      ]),
    ]);
  }

  void _deleteTable() {
    if (editing) endEdit();
    cellA = cellB = null;
    deleteSel();
  }

  Color _cellHex(PShape s) {
    final (r, _, c, _) = cells(s);
    final f = s.table!.rows[r][c].fill?.color;
    return f == null ? Colors.transparent : hexColor(f.hex);
  }

  Widget _statusBar() {
    final cs = Theme.of(context).colorScheme, small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant), narrow = MediaQuery.sizeOf(context).width < 560;
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surfaceContainer, border: Border(top: BorderSide(color: cs.outlineVariant, width: 0.8))),
        child: SizedBox(
          height: 36,
          child: Row(children: [
            const SizedBox(width: 10),
            Text(count == 0 ? 'لا توجد شرائح' : 'شريحة ${showNumber('${cur + 1}')} من ${showNumber('$count')}', key: const Key('pst_slide'), style: small),
            const SizedBox(width: 6),
            IconButton(key: const Key('pst_notes'), tooltip: 'الملاحظات', visualDensity: VisualDensity.compact, onPressed: _toggleNotes, icon: Icon(Icons.sticky_note_2_outlined, size: 18, color: _notes ? cs.primary : null)),
            IconButton(key: const Key('pst_sorter'), tooltip: 'فارز الشرائح', visualDensity: VisualDensity.compact, onPressed: () => setState(() => _sorter = !_sorter), icon: Icon(Icons.grid_view_rounded, size: 18, color: _sorter ? cs.primary : null)),
            const Spacer(),
            IconButton(key: const Key('pst_zoom_out'), tooltip: 'تصغير', visualDensity: VisualDensity.compact, onPressed: () => setZoom(zoom / 1.15), icon: const Icon(Icons.remove_rounded, size: 18)),
            if (!narrow) SizedBox(width: 130, child: Slider(value: zoom.clamp(0.4, 4), min: 0.4, max: 4, onChanged: setZoom)),
            InkWell(
              key: const Key('pst_zoom_fit'),
              onTap: () {
                _stage.currentState?.resetPan();
                setZoom(1);
              },
              child: Padding(padding: const EdgeInsets.all(4), child: Text('${(zoom * 100).round()}%', style: const TextStyle(fontSize: 12))),
            ),
            IconButton(key: const Key('pst_zoom_in'), tooltip: 'تكبير', visualDensity: VisualDensity.compact, onPressed: () => setZoom(zoom * 1.15), icon: const Icon(Icons.add_rounded, size: 18)),
          ]),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 19), const SizedBox(width: 12), Text(text)]);
}
