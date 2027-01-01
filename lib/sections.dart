import 'package:flutter/material.dart';

/// قسم من أقسام نيكسا.
class Section {
  const Section({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.phase,
    this.tabs = const [],
    this.points = const [],
  });

  /// اسم ثابت لا يتغير (لا يظهر للمستخدم): به يفتح المطور القسم أو يغلقه لكل جهاز.
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  /// المرحلة الي ينبني بيها القسم (حسب ملف المطور).
  final int phase;

  /// الأقسام القديمة المدموجة بهذا القسم (تنفتح كتبويبات تحت).
  final List<String> tabs;

  /// أبرز ما في القسم: تظهر على البطاقة الكبيرة عندما تكون أقسام الورقة قليلة.
  final List<(IconData, String)> points;
}

class SectionGroup {
  const SectionGroup(this.title, this.sections);
  final String title;
  final List<Section> sections;
}

/// كل أسماء الأقسام الثابتة بترتيبها.
List<String> get allSectionIds => [for (final g in sectionGroups) for (final s in g.sections) s.id];

const sectionGroups = <SectionGroup>[
  SectionGroup('الملفات', [
    Section(
      id: 'files',
      title: 'ملفاتي',
      subtitle: 'قراءة، تعديل وطباعة كل الملفات',
      icon: Icons.folder_open_rounded,
      color: Color(0xFF3B82F6),
      phase: 3,
      tabs: ['القارئ', 'المحرر', 'الطباعة'],
      points: [(Icons.menu_book_rounded, 'قراءة كل الصيغ'), (Icons.edit_note_rounded, 'تعديل'), (Icons.print_rounded, 'طباعة')],
    ),
    Section(
      id: 'convert',
      title: 'التحويل',
      subtitle: 'من أي صيغة لأي صيغة، وجداول الصور',
      icon: Icons.swap_horiz_rounded,
      color: Color(0xFF8B5CF6),
      phase: 3,
      tabs: ['المحوّل', 'مستخرج الجداول'],
      points: [(Icons.picture_as_pdf_rounded, 'PDF ووورد'), (Icons.grid_on_rounded, 'إكسل وCSV'), (Icons.photo_camera_rounded, 'جداول من الصور')],
    ),
    Section(
      id: 'pdf',
      title: 'أدوات PDF',
      subtitle: 'دمج، تقسيم، تعديل، توقيع، حماية، وتلخيص',
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFEF4444),
      phase: 6,
      points: [(Icons.merge_rounded, 'دمج وتقسيم'), (Icons.draw_rounded, 'توقيع وختم'), (Icons.lock_rounded, 'حماية')],
    ),
    Section(
      id: 'word',
      title: 'وورد',
      subtitle: 'محرر متكامل، تنسيق، دمج، تدقيق، ومقارنة',
      icon: Icons.description_rounded,
      color: Color(0xFF2563EB),
      phase: 9,
      points: [(Icons.edit_note_rounded, 'محرر متكامل'), (Icons.spellcheck_rounded, 'تدقيق إملائي'), (Icons.merge_rounded, 'دمج وتقسيم')],
    ),
    Section(
      id: 'excel',
      title: 'إكسل',
      subtitle: 'محرر متكامل، معادلات، رسوم، فرز، وتحليل',
      icon: Icons.table_chart_rounded,
      color: Color(0xFF16A34A),
      phase: 9,
      points: [(Icons.functions_rounded, 'معادلات'), (Icons.bar_chart_rounded, 'رسوم بيانية'), (Icons.filter_alt_rounded, 'فرز وتصفية')],
    ),
    Section(
      id: 'pptx',
      title: 'بوربوينت',
      subtitle: 'محرر متكامل، عرض ملء الشاشة، دمج، وتحويل',
      icon: Icons.slideshow_rounded,
      color: Color(0xFFEA580C),
      phase: 9,
      points: [(Icons.edit_note_rounded, 'محرر متكامل'), (Icons.play_circle_outline_rounded, 'عرض الشرائح'), (Icons.merge_rounded, 'دمج وتقسيم')],
    ),
    Section(
      id: 'ids',
      title: 'المستمسكات',
      subtitle: 'طباعة، صور شخصية، قوالب، ملفات الأشخاص',
      icon: Icons.badge_rounded,
      color: Color(0xFFF97316),
      phase: 4,
      tabs: ['المستمسكات', 'ملفات الأشخاص'],
      points: [(Icons.print_rounded, 'طباعة بالقياس'), (Icons.portrait_rounded, 'صور شخصية'), (Icons.folder_shared_rounded, 'ملفات أشخاص')],
    ),
  ]),
  SectionGroup('الوسائط', [
    Section(
      id: 'images',
      title: 'الصور',
      subtitle: 'تحويل، ضغط، ألوان، خلفية، وتعديل',
      icon: Icons.auto_fix_normal_rounded,
      color: Color(0xFFE11D48),
      phase: 6,
      tabs: ['أدوات الصور', 'تعديل الصور', 'الماسح'],
      points: [(Icons.compress_rounded, 'ضغط وتحويل'), (Icons.wallpaper_rounded, 'إزالة الخلفية'), (Icons.collections_rounded, 'دمج وعلامة مائية'), (Icons.hd_rounded, 'تحسين الجودة')],
    ),
    Section(
      id: 'video',
      title: 'الفيديو',
      subtitle: 'تحويل، قص، دمج، ضغط، وعلامة مائية',
      icon: Icons.movie_rounded,
      color: Color(0xFF7C3AED),
      phase: 9,
      points: [(Icons.content_cut_rounded, 'قص ودمج'), (Icons.compress_rounded, 'ضغط وتحويل'), (Icons.subtitles_rounded, 'نص وترجمة'), (Icons.gif_box_rounded, 'صور وGIF')],
    ),
    Section(
      id: 'audio',
      title: 'الصوت',
      subtitle: 'تحويل، قص، تسجيل، تنقية، وصوت إلى نص',
      icon: Icons.graphic_eq_rounded,
      color: Color(0xFF0891B2),
      phase: 9,
      points: [(Icons.content_cut_rounded, 'قص ودمج'), (Icons.mic_rounded, 'تسجيل صوتي'), (Icons.noise_aware_rounded, 'إزالة الضوضاء'), (Icons.record_voice_over_rounded, 'صوت إلى نص')],
    ),
  ]),
  SectionGroup('التدقيق والذكاء', [
    Section(
      id: 'checker',
      title: 'المدقق الذكي',
      subtitle: 'مراجع + ملفات، تظليل وتصحيح',
      icon: Icons.fact_check_rounded,
      color: Color(0xFF4F46E5),
      phase: 5,
      points: [
        (Icons.library_books_rounded, 'عدة مراجع معاً'),
        (Icons.photo_camera_rounded, 'مرجع من الصور'),
        (Icons.format_color_fill_rounded, 'تظليل الفروق'),
        (Icons.spellcheck_rounded, 'تصحيح في نسخة جديدة'),
      ],
    ),
    Section(
      id: 'batch',
      title: 'العمليات الجماعية',
      subtitle: 'تعديل عدة ملفات معاً، وتعبئة القوالب',
      icon: Icons.dynamic_feed_rounded,
      color: Color(0xFF2563EB),
      phase: 5,
      tabs: ['التعديل الجماعي', 'التعبئة'],
      points: [
        (Icons.find_replace_rounded, 'قيمة ← قيمة في كل الملفات'),
        (Icons.description_rounded, 'قالب وورد لكل صف في الجدول'),
        (Icons.picture_as_pdf_rounded, 'PDF واحد جاهز للطباعة'),
      ],
    ),
    Section(
      id: 'ai',
      title: 'الذكاء والترجمة',
      subtitle: 'نص من صورة، وترجمة الملفات بالشكل نفسه',
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFFD946EF),
      phase: 6,
      points: [
        (Icons.text_snippet_rounded, 'نص من صورة'),
        (Icons.translate_rounded, 'عربي ↔ إنجليزي'),
        (Icons.dashboard_customize_rounded, 'بالشكل والتنسيق نفسه'),
      ],
    ),
  ]),
  SectionGroup('الأرشفة', [
    Section(
      id: 'archive',
      title: 'الأرشفة والترحيل',
      subtitle: 'السنة ← القسم ← الاضبارة، صادرة وواردة، وترحيل للنموذج',
      icon: Icons.inventory_2_rounded,
      color: Color(0xFF0F766E),
      phase: 8,
      points: [
        (Icons.account_tree_rounded, 'السنوات والأقسام والأضابير'),
        (Icons.swap_vert_rounded, 'كتب صادرة وواردة'),
        (Icons.document_scanner_rounded, 'مسح الكتاب وقراءة رقمه وتاريخه'),
        (Icons.table_view_rounded, 'ترحيل إلى نموذج الإكسل'),
        (Icons.manage_search_rounded, 'بحث برقم الكتاب والإضبارة'),
        (Icons.cloud_sync_rounded, 'مزامنة ونسخ يومية'),
      ],
    ),
  ]),
];
