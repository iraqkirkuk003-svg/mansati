import 'package:flutter/material.dart';

/// قسم من أقسام نيكسا.
class Section {
  const Section({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.phase,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;

  /// المرحلة الي ينبني بيها القسم (حسب ملف المطور).
  final int phase;
}

class SectionGroup {
  const SectionGroup(this.title, this.sections);
  final String title;
  final List<Section> sections;
}

const sectionGroups = <SectionGroup>[
  SectionGroup('الملفات', [
    Section(
      title: 'القارئ',
      subtitle: 'PDF، وورد، إكسل، بوربوينت، صور',
      icon: Icons.menu_book_rounded,
      color: Color(0xFF3B82F6),
      phase: 3,
    ),
    Section(
      title: 'المحوّل',
      subtitle: 'من أي صيغة لأي صيغة',
      icon: Icons.swap_horiz_rounded,
      color: Color(0xFF8B5CF6),
      phase: 3,
    ),
    Section(
      title: 'المحرر',
      subtitle: 'تعديل، حفظ، تراجع، نسخ ولصق',
      icon: Icons.edit_note_rounded,
      color: Color(0xFF0EA5E9),
      phase: 3,
    ),
    Section(
      title: 'أدوات PDF',
      subtitle: 'دمج، تقسيم، ترتيب، ضغط',
      icon: Icons.picture_as_pdf_rounded,
      color: Color(0xFFEF4444),
      phase: 6,
    ),
    Section(
      title: 'التعبئة',
      subtitle: 'قالب + جدول = ملفات جاهزة',
      icon: Icons.dynamic_feed_rounded,
      color: Color(0xFFF59E0B),
      phase: 6,
    ),
    Section(
      title: 'تعديل الصور',
      subtitle: 'مسح كتابة أو إزالة أي شيء، قص وإضاءة',
      icon: Icons.auto_fix_normal_rounded,
      color: Color(0xFFE11D48),
      phase: 6,
    ),
    Section(
      title: 'الطباعة',
      subtitle: 'كل الصفحات أو صفحات محددة',
      icon: Icons.print_rounded,
      color: Color(0xFF64748B),
      phase: 4,
    ),
  ]),
  SectionGroup('التدقيق والذكاء', [
    Section(
      title: 'المدقق الذكي',
      subtitle: 'مراجع + ملفات، تظليل وتصحيح',
      icon: Icons.fact_check_rounded,
      color: Color(0xFF10B981),
      phase: 5,
    ),
    Section(
      title: 'التعديل الجماعي',
      subtitle: 'غيّر معلومة في عدة ملفات معاً',
      icon: Icons.auto_fix_high_rounded,
      color: Color(0xFF14B8A6),
      phase: 5,
    ),
    Section(
      title: 'مستخرج الجداول',
      subtitle: 'من صورة إلى ملف قابل للتعديل',
      icon: Icons.table_chart_rounded,
      color: Color(0xFF22C55E),
      phase: 6,
    ),
    Section(
      title: 'الذكاء الاصطناعي',
      subtitle: 'يفهم الصورة وينشئ مثلها',
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFFD946EF),
      phase: 6,
    ),
    Section(
      title: 'الترجمة',
      subtitle: 'إنجليزي ↔ عربي',
      icon: Icons.translate_rounded,
      color: Color(0xFF6366F1),
      phase: 6,
    ),
  ]),
  SectionGroup('المستمسكات', [
    Section(
      title: 'المستمسكات',
      subtitle: 'قوالب جاهزة وقياسات دقيقة',
      icon: Icons.badge_rounded,
      color: Color(0xFFF97316),
      phase: 4,
    ),
    Section(
      title: 'الماسح',
      subtitle: 'صوّر الورقة فتخرج كأنها مسح ضوئي',
      icon: Icons.document_scanner_rounded,
      color: Color(0xFFEAB308),
      phase: 4,
    ),
    Section(
      title: 'الصور الشخصية',
      subtitle: 'خلفية، قص، قياس، نسخ',
      icon: Icons.portrait_rounded,
      color: Color(0xFFEC4899),
      phase: 4,
    ),
    Section(
      title: 'ملفات الأشخاص',
      subtitle: 'كل مستمسكات الشخص بمكان واحد',
      icon: Icons.folder_shared_rounded,
      color: Color(0xFFA16207),
      phase: 4,
    ),
  ]),
  SectionGroup('الربط والأمان', [
    Section(
      title: 'المزامنة والنقل',
      subtitle: 'هاتف ↔ لابتوب، واي فاي وGoogle Drive',
      icon: Icons.sync_rounded,
      color: Color(0xFF06B6D4),
      phase: 7,
    ),
    Section(
      title: 'البحث الشامل',
      subtitle: 'بالاسم أو الرقم حتى داخل الصور',
      icon: Icons.manage_search_rounded,
      color: Color(0xFF0284C7),
      phase: 7,
    ),
    Section(
      title: 'النسخ الاحتياطي',
      subtitle: 'حفظ تلقائي لكل البيانات',
      icon: Icons.backup_rounded,
      color: Color(0xFF475569),
      phase: 7,
    ),
  ]),
];
