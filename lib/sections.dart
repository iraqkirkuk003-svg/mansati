import 'package:flutter/material.dart';

/// قسم من أقسام نيكسا.
class Section {
  const Section({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.phase,
    this.tabs = const [],
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  /// المرحلة الي ينبني بيها القسم (حسب ملف المطور).
  final int phase;

  /// الأقسام القديمة المدموجة بهذا القسم (تنفتح كتبويبات تحت).
  final List<String> tabs;
}

class SectionGroup {
  const SectionGroup(this.title, this.sections);
  final String title;
  final List<Section> sections;
}

const sectionGroups = <SectionGroup>[
  SectionGroup('الملفات', [
    Section(
      title: 'ملفاتي',
      subtitle: 'قراءة، تعديل وطباعة كل الملفات',
      icon: Icons.folder_open_rounded,
      color: Color(0xFF3B82F6),
      phase: 3,
      tabs: ['القارئ', 'المحرر', 'الطباعة'],
    ),
    Section(
      title: 'التحويل',
      subtitle: 'من أي صيغة لأي صيغة، وجداول الصور',
      icon: Icons.swap_horiz_rounded,
      color: Color(0xFF8B5CF6),
      phase: 3,
      tabs: ['المحوّل', 'مستخرج الجداول'],
    ),
    Section(
      title: 'أدوات PDF',
      subtitle: 'تحويل، دمج، تقسيم، ضغط، تعديل، علامة مائية، ترقيم، توقيع، حماية، بحث، OCR، وتلخيص',
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFEF4444),
      phase: 6,
    ),
    Section(
      title: 'وورد',
      subtitle: 'إنشاء، تنسيق، بحث واستبدال، ترقيم، دمج، تقسيم، ضغط الصور، تدقيق، تلخيص، ومقارنة',
      icon: Icons.description_rounded,
      color: Color(0xFF2563EB),
      phase: 9,
    ),
    Section(
      title: 'إكسل',
      subtitle: 'إنشاء، تنسيق، معادلات، رسوم بيانية، تنظيف، فرز، تصفية، دمج، تقسيم، تحليل، ومقارنة',
      icon: Icons.table_chart_rounded,
      color: Color(0xFF16A34A),
      phase: 9,
    ),
    Section(
      title: 'الصور',
      subtitle: 'تحويل، حجم، ضغط، ألوان، خلفية، دمج، علامة مائية، وتعديل',
      icon: Icons.auto_fix_normal_rounded,
      color: Color(0xFFE11D48),
      phase: 6,
      tabs: ['أدوات الصور', 'تعديل الصور', 'الماسح'],
    ),
    Section(
      title: 'الفيديو',
      subtitle: 'تحويل، قص، دمج، ضغط، صوت، سرعة، صور، علامة مائية، وGIF',
      icon: Icons.movie_rounded,
      color: Color(0xFF7C3AED),
      phase: 9,
    ),
    Section(
      title: 'الصوت',
      subtitle: 'تحويل، قص، دمج، ضغط، تسجيل، ضوضاء، سرعة، نبرة، وتحويل بين الصوت والنص',
      icon: Icons.graphic_eq_rounded,
      color: Color(0xFF0891B2),
      phase: 9,
    ),
    Section(
      title: 'المستمسكات',
      subtitle: 'طباعة، صور شخصية، قوالب، ملفات الأشخاص',
      icon: Icons.badge_rounded,
      color: Color(0xFFF97316),
      phase: 4,
      tabs: ['المستمسكات', 'ملفات الأشخاص'],
    ),
  ]),
  SectionGroup('التدقيق والذكاء', [
    Section(
      title: 'المدقق الذكي',
      subtitle: 'مراجع + ملفات، تظليل وتصحيح',
      icon: Icons.fact_check_rounded,
      color: Color(0xFF4F46E5),
      phase: 5,
    ),
    Section(
      title: 'العمليات الجماعية',
      subtitle: 'تعديل عدة ملفات معاً، وتعبئة القوالب',
      icon: Icons.dynamic_feed_rounded,
      color: Color(0xFF2563EB),
      phase: 5,
      tabs: ['التعديل الجماعي', 'التعبئة'],
    ),
    Section(
      title: 'الذكاء والترجمة',
      subtitle: 'نص من صورة، وترجمة الملفات بالشكل نفسه',
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFFD946EF),
      phase: 6,
    ),
  ]),
  SectionGroup('الأرشفة', [
    Section(
      title: 'الأرشفة والترحيل',
      subtitle: 'السنة ← القسم ← الاضبارة، صادرة وواردة، وترحيل للنموذج',
      icon: Icons.inventory_2_rounded,
      color: Color(0xFF0F766E),
      phase: 8,
    ),
  ]),
];
