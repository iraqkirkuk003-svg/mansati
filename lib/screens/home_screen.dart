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

/// الرئيسية مثل ملف إكسل: كل مجموعة أقسام بورقة، وأسماء الأوراق تحت (تسحب أو تضغط).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static int _lastSheet = 0; // يرجع لآخر ورقة فتحتها
  late final _pages = PageController(initialPage: _lastSheet);
  int _sheet = _lastSheet;

  void _go(int i) {
    setState(() => _sheet = _lastSheet = i);
    _pages.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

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
          return PageView(
            controller: _pages,
            onPageChanged: (i) => setState(() => _sheet = _lastSheet = i),
            children: [
              for (final g in sectionGroups)
                CustomScrollView(
                  key: PageStorageKey('sheet_${g.title}'),
                  slivers: [
                    const SliverToBoxAdapter(child: _SearchBar()),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                      sliver: SliverToBoxAdapter(
                        child: Text(g.title,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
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
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: _SheetTabs(current: _sheet, onTap: _go),
    );
  }
}

/// أوراق تحت مثل الإكسل: الورقة المفتوحة مرفوعة وبخط ملون.
class _SheetTabs extends StatelessWidget {
  const _SheetTabs({required this.current, required this.onTap});
  final int current;
  final ValueChanged<int> onTap;

  static const _icons = [
    Icons.folder_copy_rounded,
    Icons.fact_check_rounded,
    Icons.badge_rounded,
    Icons.sync_lock_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainer,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          // كل الأوراق تبين بعرض الشاشة (حتى بالهاتف ما تختفي ورقة)
          child: Row(children: [
            for (var i = 0; i < sectionGroups.length; i++)
              Expanded(
                child: InkWell(
                  key: Key('sheet_$i'),
                  onTap: () => onTap(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: i == current ? Theme.of(context).scaffoldBackgroundColor : Colors.transparent,
                      border: Border(
                        top: BorderSide(color: i == current ? cs.primary : Colors.transparent, width: 3),
                        left: i == sectionGroups.length - 1
                            ? BorderSide.none
                            : BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
                      ),
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(_icons[i % _icons.length], size: 20, color: i == current ? cs.primary : cs.onSurfaceVariant),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          sectionGroups[i].title,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: i == current ? FontWeight.w700 : FontWeight.w400,
                            color: i == current ? cs.primary : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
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
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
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
                  color: section.color.withValues(alpha: 0.15),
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
