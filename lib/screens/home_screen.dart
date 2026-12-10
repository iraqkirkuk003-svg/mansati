import 'package:flutter/material.dart';

import '../app_state.dart';
import '../features/ai/ai_screen.dart';
import '../features/backup/backup_screen.dart';
import '../features/batch/batch_screen.dart';
import '../features/checker/checker_screen.dart';
import '../features/fill/fill_screen.dart';
import '../features/print/print_screen.dart';
import '../features/search/search_screen.dart';
import '../features/transfer/transfer_screen.dart';
import '../features/converter/converter_screen.dart';
import '../features/editor/editor_screen.dart';
import '../features/image_edit/image_edit_screen.dart';
import '../features/persons/persons_screen.dart';
import '../features/ids/ids_screen.dart';
import '../features/ids/scanner_screen.dart';
import '../features/pdf_tools/pdf_tools_screen.dart';
import '../features/reader/reader_screen.dart';
import '../sections.dart';
import 'section_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset('assets/brand/icon.png', width: 34, height: 34),
          ),
          const SizedBox(width: 10),
          const Column(mainAxisSize: MainAxisSize.min, children: [
            Text('NEXA نيكسا'),
            Text('الإصدار $appVersion', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
          ]),
        ]),
        leading: IconButton(
          tooltip: isDark ? 'الوضع الفاتح' : 'الوضع الداكن',
          icon: Icon(isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
          onPressed: () => state.setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark),
        ),
        actions: [
          if (state.lockEnabled)
            IconButton(
              tooltip: 'اقفل الآن',
              icon: const Icon(Icons.lock_outline_rounded),
              onPressed: state.lock,
            ),
          IconButton(
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, c) {
          // عدد الأعمدة حسب عرض الشاشة: هاتف 2، تابلت 3، لابتوب 4-5
          final raw = (c.maxWidth / 220).floor();
          final int cols = raw < 2 ? 2 : (raw > 5 ? 5 : raw);
          return CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(child: _SearchBar()),
              for (final g in sectionGroups) ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                  sliver: SliverToBoxAdapter(
                    child: Text(g.title,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  sliver: SliverGrid.count(
                    crossAxisCount: cols,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.15,
                    children: [for (final s in g.sections) _SectionCard(section: s)],
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          );
        },
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar();

  @override
  Widget build(BuildContext context) {
    final search = sectionGroups
        .expand((g) => g.sections)
        .firstWhere((s) => s.title == 'البحث الشامل');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => openSection(context, search),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.search_rounded),
                SizedBox(width: 10),
                Text('ابحث باسم أو رقم إحصائي...'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section});
  final Section section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openSection(context, section),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: section.color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(section.icon, color: section.color, size: 28),
              ),
              const Spacer(),
              Text(section.title,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                section.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void openSection(BuildContext context, Section s) {
  final Widget page = switch (s.title) {
    'القارئ' => const ReaderScreen(),
    'المحوّل' => const ConverterScreen(),
    'أدوات PDF' => const PdfToolsScreen(),
    'المدقق الذكي' => const CheckerScreen(),
    'المستمسكات' => const IdsScreen(),
    'الماسح' => const ScannerScreen(),
    'الصور الشخصية' => const IdsScreen(start: 1),
    'التعديل الجماعي' => const BatchScreen(),
    'مستخرج الجداول' => const AiScreen(focus: 'table'),
    'الذكاء الاصطناعي' => const AiScreen(),
    'الترجمة' => const AiScreen(focus: 'translate'),
    'الطباعة' => const PrintScreen(),
    'التعبئة' => const FillScreen(),
    'البحث الشامل' => const SearchScreen(),
    'النسخ الاحتياطي' => const BackupScreen(),
    'المزامنة والنقل' => const TransferScreen(),
    'المحرر' => const EditorScreen(),
    'تعديل الصور' => const ImageEditScreen(),
    'ملفات الأشخاص' => const PersonsScreen(),
    _ => SectionScreen(section: s),
  };
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}
