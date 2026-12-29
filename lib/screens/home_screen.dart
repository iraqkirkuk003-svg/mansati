import 'package:flutter/material.dart';
import '../features/common/ui.dart' show wideLayoutWidth;

import '../app_state.dart';
import '../features/archive/archive_screen.dart';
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
import 'settings_screen.dart';
import '../theme.dart';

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
        toolbarHeight: 64,
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.asset('assets/brand/icon.png', width: 36, height: 36),
          ),
          const SizedBox(width: 10),
          const Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('NEXA نيكسا'),
            Text('الإصدار $appVersion', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500)),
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
          const SizedBox(width: 4),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, c) {
          // عدد الأعمدة حسب عرض الشاشة: هاتف 2، تابلت 3، لابتوب 4-5
          final raw = (c.maxWidth / 230).floor();
          final int cols = raw < 2 ? 2 : (raw > 5 ? 5 : raw);
          final wide = c.maxWidth > 900;
          return PageView(
            controller: _pages,
            onPageChanged: (i) => setState(() => _sheet = _lastSheet = i),
            children: [
              for (var gi = 0; gi < sectionGroups.length; gi++)
                Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 1100 : double.infinity),
                    child: CustomScrollView(
                      key: PageStorageKey('sheet_${sectionGroups[gi].title}'),
                      slivers: [
                        SliverToBoxAdapter(child: _Hero(group: sectionGroups[gi], icon: _SheetTabs._icons[gi % _SheetTabs._icons.length])),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                          // ارتفاع البطاقة حسب حجم الخط بالجهاز (ما يقص النص بأي هاتف أو تكبير خط)
                          sliver: SliverGrid(
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              // بالحاسبة: بطاقات عريضة (الأيقونة جنب الاسم) بثلاث أعمدة كحد أعلى، حتى ما تصير صغيرة ومتفرقة
                              crossAxisCount: wide ? sectionGroups[gi].sections.length.clamp(2, 3) : cols,
                              mainAxisSpacing: wide ? 16 : 12,
                              crossAxisSpacing: wide ? 16 : 12,
                              mainAxisExtent: wide
                                  ? 76 + 48 * MediaQuery.textScalerOf(context).scale(1)
                                  : 104 + 64 * MediaQuery.textScalerOf(context).scale(1),
                            ),
                            delegate: SliverChildListDelegate(
                                [for (final s in sectionGroups[gi].sections) _SectionCard(section: s, wide: wide)]),
                          ),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 28)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: _SheetTabs(current: _sheet, onTap: _go),
    );
  }
}

/// أوراق تحت مثل الإكسل، بشكل حديث: الورقة المفتوحة بحبّة ملونة خلف أيقونتها.
class _SheetTabs extends StatelessWidget {
  const _SheetTabs({required this.current, required this.onTap});
  final int current;
  final ValueChanged<int> onTap;

  static const _icons = [
    Icons.folder_copy_rounded,
    Icons.fact_check_rounded,
    Icons.inventory_2_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.35))),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
          // بالحاسبة الأوراق بالنص بعرض مريح (مو متفرقة على عرض الشاشة كله)
          constraints: const BoxConstraints(maxWidth: 640),
          child: SizedBox(
          height: 70,
          // كل الأوراق تبين بعرض الشاشة (حتى بالهاتف ما تختفي ورقة)
          child: Row(children: [
            for (var i = 0; i < sectionGroups.length; i++)
              Expanded(
                child: InkWell(
                  key: Key('sheet_$i'),
                  onTap: () => onTap(i),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      padding: EdgeInsets.symmetric(horizontal: i == current ? 20 : 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: i == current ? cs.primaryContainer : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(_icons[i % _icons.length],
                          size: 22, color: i == current ? cs.onPrimaryContainer : cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        sectionGroups[i].title,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: i == current ? FontWeight.w800 : FontWeight.w500,
                          color: i == current ? cs.onSurface : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
        ),
        ),
      ),
    );
  }
}

/// رأس كل ورقة: لوحة بتدرّج لون نيكسا، اسم المجموعة وعدد أقسامها، وشريط البحث.
class _Hero extends StatelessWidget {
  const _Hero({required this.group, required this.icon});
  final SectionGroup group;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: brandGradient(dark, warm: AppScope.of(context).warmTheme),
          ),
          boxShadow: [
            BoxShadow(color: cs.primary.withValues(alpha: dark ? 0.12 : 0.22), blurRadius: 22, offset: const Offset(0, 8)),
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  // كل مجموعة بلون قسمها الأول (مثل بطاقته): المجلد أصفر، المدقق نيلي، المستمسكات برتقالي
                  color: icon == Icons.folder_copy_rounded
                      ? Colors.white.withValues(alpha: 0.30)
                      : (group.sections.isEmpty ? Colors.white.withValues(alpha: 0.16) : group.sections.first.color),
                  boxShadow: icon == Icons.folder_copy_rounded || group.sections.isEmpty
                      ? null
                      : [BoxShadow(color: group.sections.first.color.withValues(alpha: 0.45), blurRadius: 10, offset: const Offset(0, 3))],
                  borderRadius: BorderRadius.circular(14)),
              // قسم الملفات: مجلد أصفر (مثل التصميم الي اختاره المستخدم)
              child: icon == Icons.folder_copy_rounded
                  ? const Icon(Icons.folder_rounded, color: Color(0xFFFFC928), size: 30)
                  : Icon(icon, color: Colors.white, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(group.title,
                    style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                Text('${group.sections.length} أقسام',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Material(
            color: Colors.white.withValues(alpha: dark ? 0.10 : 0.18),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              key: const Key('hero_search'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(children: [
                  Icon(Icons.search_rounded, color: Colors.white),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text('ابحث باسم أو رقم إحصائي في كل ملفاتك...',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white)),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section, this.wide = false});
  final Section section;
  /// بالحاسبة: الأيقونة جنب الاسم والوصف (بطاقة عريضة).
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = section.color;
    final iconBox = Container(
      padding: EdgeInsets.all(wide ? 13 : 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [c, Color.lerp(c, Colors.black, 0.18)!]),
        borderRadius: BorderRadius.circular(wide ? 16 : 14),
        boxShadow: [BoxShadow(color: c.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Icon(section.icon, color: Colors.white, size: wide ? 30 : 24),
    );
    final texts = [
      Text(section.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (wide ? theme.textTheme.titleLarge : theme.textTheme.titleMedium)?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 3),
      Text(
        section.subtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: (wide ? theme.textTheme.bodyMedium : theme.textTheme.bodySmall)?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
      ),
    ];
    final arrow = Icon(Icons.arrow_outward_rounded, size: 18, color: cs.onSurfaceVariant.withValues(alpha: 0.6));
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: InkWell(
        onTap: () => openSection(context, section),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [c.withValues(alpha: theme.brightness == Brightness.dark ? 0.10 : 0.07), Colors.transparent],
              stops: const [0, 0.7],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.all(wide ? 18 : 14),
            child: wide
                ? Row(children: [
                    iconBox,
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: texts),
                    ),
                    const SizedBox(width: 8),
                    arrow,
                  ])
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [iconBox, const Spacer(), arrow]),
                      const Spacer(),
                      ...texts,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// شاشة القسم بالاسم (الأقسام المدموجة تفتحها كتبويبات).
/// صفحات الأزرار والقوائم تنعرض بعرض مريح بالنص على الشاشات العريضة (آيباد بالعرض، لابتوب)،
/// والي تحتاج العرض كامل (القارئ، المحرر، تعديل الصور، أدوات PDF) تبقى كاملة.
Widget pageFor(String title) {
  final p = _page(title);
  return _fullWidth.contains(title) ? p : ReadableWidth(child: p);
}

const _fullWidth = {'القارئ', 'المحرر', 'تعديل الصور', 'أدوات PDF', 'الأرشفة والترحيل'};

/// على الشاشات العريضة جداً (أكثر من 1440): الصفحة بعرض 1440 بالنص. الصفحات نفسها تتوزع لوحات وأعمدة
/// (WideSplit و TileGrid) حتى ما تبقى مساحات فارغة.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child, this.maxWidth = 1440});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        if (c.maxWidth <= maxWidth) return child;
        return ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(child: SizedBox(width: maxWidth, child: child)),
        );
      });
}

/// شاشة القسم القديم بالاسم (الأقسام المدموجة تفتحها كتبويبات).
Widget _page(String title) => switch (title) {
      'القارئ' => const ReaderScreen(),
      'المحوّل' => const ConverterScreen(),
      'أدوات PDF' => const PdfToolsScreen(),
      'المدقق الذكي' => const CheckerScreen(),
      'المستمسكات' => const IdsScreen(),
      'الماسح' => const ScannerScreen(),
      'التعديل الجماعي' => const BatchScreen(),
      // جداول الصور (جدول من صورة + إنشاء مماثل) بالتحويل، والنص والترجمة بقسم الذكاء: ما يتكرر شي
      'مستخرج الجداول' => const AiScreen(tools: AiScreen.tableTools, title: 'جداول الصور'),
      'الذكاء والترجمة' => const AiScreen(tools: AiScreen.textTools, title: 'الذكاء والترجمة'),
      'الطباعة' => const PrintScreen(),
      'التعبئة' => const FillScreen(),
      'البحث الشامل' => const SearchScreen(),
      'النسخ الاحتياطي' => const BackupScreen(),
      'المزامنة والنقل' => const TransferScreen(),
      'المحرر' => const EditorScreen(),
      'تعديل الصور' => const ImageEditScreen(),
      'ملفات الأشخاص' => const PersonsScreen(),
      'الأرشفة والترحيل' => const ArchiveScreen(),
      _ => throw ArgumentError('قسم غير معروف: $title'),
    };

const _tabIcons = <String, IconData>{
  'القارئ': Icons.menu_book_rounded,
  'المحرر': Icons.edit_note_rounded,
  'الطباعة': Icons.print_rounded,
  'المحوّل': Icons.swap_horiz_rounded,
  'مستخرج الجداول': Icons.table_chart_rounded,
  'تعديل الصور': Icons.auto_fix_normal_rounded,
  'الماسح': Icons.document_scanner_rounded,
  'التعديل الجماعي': Icons.auto_fix_high_rounded,
  'التعبئة': Icons.dynamic_feed_rounded,
  'المستمسكات': Icons.badge_rounded,
  'ملفات الأشخاص': Icons.folder_shared_rounded,
  'المزامنة والنقل': Icons.sync_rounded,
  'النسخ الاحتياطي': Icons.backup_rounded,
};

const _tabLabels = <String, String>{
  'مستخرج الجداول': 'جداول الصور',
  'التعديل الجماعي': 'تعديل جماعي',
  'المزامنة والنقل': 'النقل',
  'النسخ الاحتياطي': 'النسخ',
};

void openSection(BuildContext context, Section s) {
  final Widget page;
  if (s.tabs.isEmpty) {
    page = pageFor(s.title);
  } else {
    page = SectionHub(
      tabs: [
        for (final t in s.tabs) (label: _tabLabels[t] ?? t, icon: _tabIcons[t] ?? s.icon, build: () => pageFor(t)),
      ],
    );
  }
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

typedef HubTab = ({String label, IconData icon, Widget Function() build});

/// قسم مدموج: كل قسم قديم تبويب تحت. التبويب ينبني أول ما ينفتح ويبقى محفوظ
/// (الشغل الي بيه ما يضيع لما تتنقل بين التبويبات).
class SectionHub extends StatefulWidget {
  const SectionHub({super.key, required this.tabs});
  final List<HubTab> tabs;

  @override
  State<SectionHub> createState() => _SectionHubState();
}

class _SectionHubState extends State<SectionHub> {
  var _i = 0;
  late final List<Widget?> _built = List.filled(widget.tabs.length, null);

  @override
  Widget build(BuildContext context) {
    _built[_i] ??= widget.tabs[_i].build();
    final stack = IndexedStack(
      index: _i,
      children: [for (final w in _built) w ?? const SizedBox.shrink()],
    );
    // بالحاسبة: التبويبات بشريط جانبي (يستغل العرض بدل شريط تحت ياخذ من الطول)
    if (MediaQuery.sizeOf(context).width >= wideLayoutWidth) {
      final cs = Theme.of(context).colorScheme;
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _i,
            labelType: NavigationRailLabelType.all,
            backgroundColor: cs.surfaceContainer,
            onDestinationSelected: (i) => setState(() => _i = i),
            destinations: [
              for (var i = 0; i < widget.tabs.length; i++)
                NavigationRailDestination(
                  icon: Icon(widget.tabs[i].icon, key: Key('hub_tab_$i')),
                  label: Text(widget.tabs[i].label),
                ),
            ],
          ),
          VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Expanded(child: stack),
        ]),
      );
    }
    return Scaffold(
      body: stack,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _i,
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (i) => setState(() => _i = i),
        destinations: [
          for (var i = 0; i < widget.tabs.length; i++)
            NavigationDestination(
              key: Key('hub_tab_$i'),
              icon: Icon(widget.tabs[i].icon),
              label: widget.tabs[i].label,
            ),
        ],
      ),
    );
  }
}
