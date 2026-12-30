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
import '../features/image_tools/image_tools_screen.dart';
import '../features/audio_tools/audio_tools_screen.dart';
import '../features/video_tools/video_tools_screen.dart';
import '../features/excel_tools/excel_tools_screen.dart';
import '../features/word_tools/word_tools_screen.dart';
import '../features/persons/persons_screen.dart';
import '../features/ids/ids_screen.dart';
import '../features/ids/scanner_screen.dart';
import '../features/pdf_tools/pdf_tools_screen.dart';
import '../features/reader/reader_screen.dart';
import '../sections.dart';
import '../core/file_kind.dart';
import '../core/file_store.dart';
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
    // الحاسبة: شريط جانبي ثابت (مثل برامج سطح المكتب) بدل الشريط العلوي والأوراق السفلية
    if (MediaQuery.sizeOf(context).width >= 1000) {
      return Scaffold(
        body: Row(children: [
          _SideBar(current: _sheet, onTap: _go),
          VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4)),
          Expanded(child: _sheets(context, desk: true)),
        ]),
      );
    }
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
      body: _sheets(context),
      bottomNavigationBar: _SheetTabs(current: _sheet, onTap: _go),
    );
  }

  Widget _sheets(BuildContext context, {bool desk = false}) => LayoutBuilder(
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
                        if (desk && gi == 0) const SliverToBoxAdapter(child: _RecentFiles()),
                        const SliverToBoxAdapter(child: SizedBox(height: 28)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

/// الشريط الجانبي بالحاسبة: الشعار والإصدار، الأقسام الثلاثة، والبحث والإعدادات والمظهر والحساب.
class _SideBar extends StatelessWidget {
  const _SideBar({required this.current, required this.onTap});
  final int current;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final dark = t.brightness == Brightness.dark;
    final acc = state.accounts?.active;
    Widget item({Key? key, required IconData icon, required String label, String? hint, bool selected = false, required VoidCallback onTap}) {
      final tile = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Material(
          color: selected ? cs.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Icon(icon, size: 22, color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                          color: selected ? cs.onPrimaryContainer : cs.onSurface)),
                ),
              ]),
            ),
          ),
        ),
      );
      return hint == null ? tile : Tooltip(message: hint, child: tile);
    }

    return Container(
      width: 250,
      color: cs.surfaceContainerLow,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
            child: Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.asset('assets/brand/icon.png', width: 40, height: 40)),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('NEXA نيكسا', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  Text('الإصدار $appVersion', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500)),
                ]),
              ),
            ]),
          ),
          for (var i = 0; i < sectionGroups.length; i++)
            item(
              key: Key('sheet_$i'),
              icon: _SheetTabs._icons[i % _SheetTabs._icons.length],
              label: sectionGroups[i].title,
              hint: [for (final s in sectionGroups[i].sections) s.title].join('، '),
              selected: i == current,
              onTap: () => onTap(i),
            ),
          const SizedBox(height: 8),
          item(
            icon: Icons.search_rounded,
            label: 'البحث في الملفات',
            hint: 'ابحث باسم أو رقم إحصائي داخل كل ملفاتك',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
          ),
          const Spacer(),
          const Divider(indent: 16, endIndent: 16),
          if (state.lockEnabled) item(icon: Icons.lock_outline_rounded, label: 'اقفل الآن', hint: 'يقفل البرنامج حتى تُدخل الرمز السري', onTap: state.lock),
          item(
            icon: dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            label: dark ? 'الوضع الفاتح' : 'الوضع الداكن',
            hint: 'تبديل ألوان البرنامج بين الفاتح والداكن',
            onTap: () => state.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
          ),
          item(
            icon: Icons.settings_rounded,
            label: 'الإعدادات',
            hint: 'الإعدادات',
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
          if (state.accounts != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 14),
              child: Material(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: acc == null ? cs.surfaceContainerHighest : cs.primary,
                        child: acc == null
                            ? Icon(Icons.person_outline_rounded, color: cs.onSurfaceVariant)
                            : Text(acc.label.trim().isEmpty ? '?' : acc.label.trim().characters.first.toUpperCase(),
                                style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(acc?.label ?? 'غير مسجّل الدخول', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(acc == null ? 'اضغط لتسجيل الدخول' : acc.email,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// آخر الملفات (بالحاسبة تحت أقسام الملفات): فتح سريع بضغطة.
class _RecentFiles extends StatefulWidget {
  const _RecentFiles();
  @override
  State<_RecentFiles> createState() => _RecentFilesState();
}

class _RecentFilesState extends State<_RecentFiles> {
  List<StoredFile> _files = const [];

  @override
  void initState() {
    super.initState();
    FileStore.instance().then((s) {
      if (mounted) setState(() => _files = s.files.take(8).toList());
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (_files.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('آخر الملفات', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Card(
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55))),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (var i = 0; i < _files.length; i++) ...[
              if (i > 0) Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.35)),
              ListTile(
                leading: Icon(_files[i].kind.icon, color: _files[i].kind.color),
                title: Text(_files[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${_files[i].kind.label} • ${formatSize(_files[i].size)}'),
                trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
                onTap: () => openStoredFile(context, _files[i]),
              ),
            ],
          ]),
        ),
      ]),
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
            colors: brandGradient(dark, warm: AppScope.of(context).warmTheme, gold: AppScope.of(context).goldTheme),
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
      'وورد' => const WordToolsScreen(),
      'إكسل' => const ExcelToolsScreen(),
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
      'أدوات الصور' => const ImageToolsScreen(),
      'الفيديو' => const VideoToolsScreen(),
      'الصوت' => const AudioToolsScreen(),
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
  'أدوات الصور': Icons.photo_library_rounded,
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
