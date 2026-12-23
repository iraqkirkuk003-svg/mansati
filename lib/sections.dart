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
      subtitle: 'تعديل نص وصور، طباعة صفحة، دمج، تقسيم، ضغط',
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFEF4444),
      phase: 6,
    ),
    Section(
      title: 'الصور',
      subtitle: 'مسح كتابة أو كائن، ومسح ضوئي للورق',
      icon: Icons.auto_fix_normal_rounded,
      color: Color(0xFFE11D48),
      phase: 6,
      tabs: ['تعديل الصور', 'الماسح'],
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
      subtitle: 'يفهم الصورة وينشئ مثلها، وترجمة',
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFFD946EF),
      phase: 6,
      tabs: ['الذكاء الاصطناعي', 'الترجمة'],
    ),
  ]),
  SectionGroup('المستمسكات والربط', [
    Section(
      title: 'المستمسكات',
      subtitle: 'طباعة، صور شخصية، قوالب، ملفات الأشخاص',
      icon: Icons.badge_rounded,
      color: Color(0xFFF97316),
      phase: 4,
      tabs: ['المستمسكات', 'الصور الشخصية', 'ملفات الأشخاص'],
    ),
    Section(
      title: 'المزامنة والنسخ',
      subtitle: 'هاتف ↔ لابتوب، Google Drive، ونسخ احتياطي',
      icon: Icons.sync_rounded,
      color: Color(0xFF06B6D4),
      phase: 7,
      tabs: ['المزامنة والنقل', 'النسخ الاحتياطي'],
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
