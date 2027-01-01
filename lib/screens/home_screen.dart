import 'package:flutter/material.dart';
import '../features/common/fill_layout.dart';
import '../features/common/recent_files.dart';
import '../features/common/hint.dart' show EmptyState;
import '../features/common/ui.dart' show wideLayoutWidth;

import '../app_state.dart';
import '../glass.dart';
import '../features/archive/archive_screen.dart';
import '../features/account/avatar_ui.dart';
import '../features/account/profile_screen.dart';
import '../features/ai/ai_screen.dart';
import '../features/backup/backup_screen.dart';
import '../features/batch/batch_screen.dart';
import '../features/checker/checker_screen.dart';
import '../features/fill/fill_screen.dart';
import '../features/pptx_tools/pptx_tools_screen.dart';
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
import 'settings_screen.dart';
import '../theme.dart';
import '../surfaces.dart';

/// الرئيسية: شريط جانبي بالمجموعات (الحاسبة والهاتف بالتقسيمات نفسها)، وكل مجموعة أقسام بورقة (تُسحب أو تُضغط).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static int _lastSheet = 0; // يرجع لآخر ورقة فتحتها (رقم المجموعة في [sectionGroups])
  PageController _pages = PageController();
  int _sheet = _lastSheet;

  /// المجموعات الظاهرة على هذا الجهاز الآن.
  List<OpenGroup> _open = const [];
  String _openKey = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _open = openGroups(AppScope.of(context));
    final key = [for (final g in _open) '${g.index}:${g.group.sections.length}'].join(',');
    if (key == _openKey) return;
    _openKey = key;
    // تغيّر ما فتحه المطور: الورقة نفسها إن بقيت، وإلا أول ورقة ظاهرة
    var at = _open.indexWhere((g) => g.index == _sheet);
    if (at < 0) at = 0;
    if (_open.isNotEmpty) _sheet = _lastSheet = _open[at].index;
    final old = _pages;
    _pages = PageController(initialPage: at);
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _go(int i) {
    final at = _open.indexWhere((g) => g.index == i);
    if (at < 0) return;
    setState(() => _sheet = _lastSheet = i);
    _pages.animateToPage(at, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // الحاسبة: شريط جانبي ثابت (مثل برامج سطح المكتب) بدل الشريط العلوي والأوراق السفلية
    if (MediaQuery.sizeOf(context).width >= 1000) {
      return Scaffold(
        body: Row(children: [
          _SideBar(groups: _open, current: _sheet, onTap: _go),
          VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4)),
          Expanded(child: _sheets(context, desk: true)),
        ]),
      );
    }
    // الهاتف: الشريط الجانبي نفسه وبالتقسيمات نفسها، نحيف بأيقونات وأسماء
    return Scaffold(
      body: Row(children: [
        _SideRail(groups: _open, current: _sheet, onTap: _go),
        VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4)),
        Expanded(child: SafeArea(bottom: false, child: _sheets(context))),
      ]),
    );
  }

  Widget _sheets(BuildContext context, {bool desk = false}) => PageView(
        key: ValueKey(_openKey),
        controller: _pages,
        onPageChanged: (i) => setState(() => _sheet = _lastSheet = _open[i].index),
        children: [for (final g in _open) _Sheet(group: g.group, icon: _groupIcons[g.index % _groupIcons.length], desk: desk)],
      );
}

/// مجموعة ظاهرة ورقمها في [sectionGroups] (الأيقونة والمفتاح يبقيان كما هما مهما أُغلق غيرها).
typedef OpenGroup = ({int index, SectionGroup group});

/// المجموعات والأقسام التي فتحها المطور على هذا الجهاز.
List<OpenGroup> openGroups(AppState st) => [
      for (final (i, g) in sectionGroups.indexed)
        if (g.sections.any((s) => st.shows(s.id)))
          (index: i, group: g.sections.every((s) => st.shows(s.id)) ? g : SectionGroup(g.title, [for (final s in g.sections) if (st.shows(s.id)) s])),
    ];

/// ورقة مجموعة: الرأس والبحث، ثم أقسامها موزعة على كامل الشاشة بلا فراغات.
/// أقسام كثيرة = شبكة بطاقات، وأقسام قليلة (4 فأقل) = بطاقات كبيرة فيها أبرز ما في القسم.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.group, required this.icon, required this.desk});
  final SectionGroup group;
  final IconData icon;
  final bool desk;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final secs = group.sections;
        // الأرشفة والتدقيق لهما ملفاتهما داخل القسم، فلوحة آخر الملفات مع قسم الملفات والتدقيق على الحاسبة
        final side = desk && box.maxWidth >= 820 && secs.length > 1 && AppScope.of(context).shows('files') ? (box.maxWidth >= 1200 ? 340.0 : 290.0) : 0.0;
        final pad = desk ? 20.0 : (box.maxWidth < 420 ? 10.0 : 16.0);
        final width = box.maxWidth - side - pad * 2;
        final big = secs.length <= 4;
        final cols = big ? (width >= 640 ? columnsFor(width, 210, max: secs.length) : 1) : columnsFor(width, 215, min: width < 235 ? 1 : 2, max: 5);
        final gap = desk ? 14.0 : 12.0;
        final page = FillPage(
          scrollKey: PageStorageKey('sheet_${group.title}'),
          padding: EdgeInsets.fromLTRB(pad, desk ? 18 : 12, pad, (desk ? 18 : 14) + MediaQuery.paddingOf(context).bottom),
          children: [
            _Hero(group: group, icon: icon, wide: width >= 640),
            SizedBox(height: gap),
            ...fillRows(
              count: secs.length,
              cols: cols,
              gap: gap,
              builder: (i, inRow) => big ? _FeatureCard(section: secs[i], list: desk || secs.length == 1, grid: secs.length == 1 && width >= 640, desk: desk) : _SectionCard(section: secs[i], desk: desk, rich: desk || secs.length <= 6),
            ),
          ],
        );
        if (side == 0) return page;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: page),
          RecentFilesPanel(width: side),
        ]);
      });
}

/// الشريط الجانبي بالحاسبة: الشعار والإصدار، الأقسام الثلاثة، والبحث والإعدادات والمظهر والحساب.
class _SideBar extends StatelessWidget {
  const _SideBar({required this.groups, required this.current, required this.onTap});
  final List<OpenGroup> groups;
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
      color: glassColor(context, cs.surfaceContainerLow),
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
          for (final g in groups)
            item(
              key: Key('sheet_${g.index}'),
              icon: _groupIcons[g.index % _groupIcons.length],
              label: g.group.title,
              hint: [for (final s in g.group.sections) s.title].join('، '),
              selected: g.index == current,
              onTap: () => onTap(g.index),
            ),
          const SizedBox(height: 8),
          if (state.shows('files')) item(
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
                  key: const Key('home_profile'),
                  onTap: () => openProfile(context),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(children: [
                      AccountAvatar(account: acc, radius: 18),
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

const _groupIcons = [
  Icons.folder_copy_rounded,
  Icons.perm_media_rounded,
  Icons.fact_check_rounded,
  Icons.inventory_2_rounded,
];

/// الشريط الجانبي في الهاتف والجهاز اللوحي: تقسيمات شريط الحاسبة نفسها وترتيبها، بأيقونات تحتها أسماؤها.
class _SideRail extends StatelessWidget {
  const _SideRail({required this.groups, required this.current, required this.onTap});
  final List<OpenGroup> groups;
  final int current;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 600;
    final width = wide ? 96.0 : (screen.width < 350 ? 64.0 : 74.0);
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

    Widget item({Key? key, required IconData icon, required String label, required String hint, bool selected = false, required VoidCallback onTap}) => Tooltip(
          message: hint,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  width: wide ? 60 : 50,
                  height: 34,
                  decoration: BoxDecoration(color: selected ? cs.primaryContainer : Colors.transparent, borderRadius: BorderRadius.circular(17)),
                  child: Icon(icon, size: 22, color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant),
                ),
                const SizedBox(height: 3),
                // سطر واحد دائماً: الاسم الطويل يصغر قليلاً ولا يحرّك ما تحته عند الاختيار
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: wide ? 12.5 : 11,
                          height: 1.3,
                          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? cs.onSurface : cs.onSurfaceVariant)),
                ),
              ]),
            ),
          ),
        );
    Widget small({Key? key, required Widget icon, required String hint, required VoidCallback onTap}) =>
        IconButton(key: key, tooltip: hint, icon: icon, iconSize: 22, visualDensity: VisualDensity.compact, onPressed: onTap);

    return Container(
      width: width + MediaQuery.paddingOf(context).right,
      color: glassColor(context, cs.surfaceContainerLow),
      child: SafeArea(
        left: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Tooltip(
              message: 'NEXA نيكسا',
              child: Column(children: [
                ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.asset('assets/brand/icon.png', width: 42, height: 42)),
                const SizedBox(height: 4),
                Text('الإصدار $appVersion', maxLines: 2, textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, height: 1.25, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
              ]),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final g in groups)
                  item(
                    key: Key('sheet_${g.index}'),
                    icon: _groupIcons[g.index % _groupIcons.length],
                    label: g.group.title,
                    hint: [for (final s in g.group.sections) s.title].join('، '),
                    selected: g.index == current,
                    onTap: () => onTap(g.index),
                  ),
                if (state.shows('files')) item(icon: Icons.search_rounded, label: 'البحث', hint: 'ابحث باسم أو رقم إحصائي داخل كل ملفاتك', onTap: () => open(const SearchScreen())),
              ]),
            ),
          ),
          const Divider(indent: 12, endIndent: 12, height: 8),
          if (state.lockEnabled) small(icon: const Icon(Icons.lock_outline_rounded), hint: 'اقفل الآن', onTap: state.lock),
          small(
            icon: Icon(dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
            hint: dark ? 'الوضع الفاتح' : 'الوضع الداكن',
            onTap: () => state.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
          ),
          small(icon: const Icon(Icons.settings_rounded), hint: 'الإعدادات', onTap: () => open(const SettingsScreen())),
          if (state.accounts != null)
            small(
              key: const Key('home_profile'),
              icon: AccountAvatar(account: state.accounts!.active, radius: 17),
              hint: 'الملف الشخصي',
              onTap: () => openProfile(context),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

String _countText(int n) => switch (n) { 1 => 'قسم واحد', 2 => 'قسمان', <= 10 => '$n أقسام', _ => '$n قسماً' };

/// رأس كل ورقة: لوحة بتدرّج لون نيكسا، اسم المجموعة وعدد أقسامها، وشريط البحث (بجانب الاسم على الشاشة العريضة).
class _Hero extends StatelessWidget {
  const _Hero({required this.group, required this.icon, required this.wide});
  final SectionGroup group;
  final IconData icon;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final files = icon == Icons.folder_copy_rounded;
    final color = files || group.sections.isEmpty ? null : group.sections.first.color;
    final title = Row(children: [
      Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: color ?? Colors.white.withValues(alpha: 0.28),
          boxShadow: color == null ? null : [BoxShadow(color: color.withValues(alpha: 0.45), blurRadius: 10, offset: const Offset(0, 3))],
          borderRadius: BorderRadius.circular(13),
        ),
        // قسم الملفات: مجلد أصفر (مثل التصميم الي اختاره المستخدم)
        child: files ? const Icon(Icons.folder_rounded, color: Color(0xFFFFC928), size: 26) : Icon(icon, color: Colors.white, size: 24),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(group.title, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800, height: 1.25)),
          Text(_countText(group.sections.length), style: TextStyle(color: Colors.white.withValues(alpha: 0.82), fontSize: 12.5)),
        ]),
      ),
    ]);
    final search = Material(
      color: Colors.white.withValues(alpha: dark ? 0.16 : 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: Surfaces.of(context).gold ? goldLine : Colors.white.withValues(alpha: 0.85), width: 1.6),
      ),
      child: InkWell(
        key: const Key('hero_search'),
        borderRadius: BorderRadius.circular(26),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
        child: const Padding(
          padding: EdgeInsetsDirectional.fromSTEB(8, 8, 14, 8),
          child: Row(children: [
            CircleAvatar(radius: 17, backgroundColor: Colors.white, child: Icon(Icons.search_rounded, size: 22, color: Color(0xFF17191D))),
            SizedBox(width: 10),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text('ابحث باسم أو رقم إحصائي في كل ملفاتك', maxLines: 1, style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: brandGradient(dark, warm: AppScope.of(context).warmTheme, gold: AppScope.of(context).goldTheme),
        ),
        boxShadow: [BoxShadow(color: cs.primary.withValues(alpha: dark ? 0.10 : 0.20), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      // البحث في الملفات يظهر مع قسم الملفات فقط
      child: !AppScope.of(context).shows('files')
          ? title
          : wide
          ? Row(children: [Expanded(flex: 2, child: title), const SizedBox(width: 14), Expanded(flex: 3, child: search)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, const SizedBox(height: 11), search]),
    );
  }
}

/// غلاف بطاقة القسم: حافة ناعمة ولمسة خفيفة من لون القسم.
class _SectionShell extends StatelessWidget {
  const _SectionShell({required this.section, required this.child, this.padding = const EdgeInsets.all(14)});
  final Section section;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = section.color;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: GlassLook.of(context) == null ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55))) : Theme.of(context).cardTheme.shape,
      child: InkWell(
        onTap: () => openSection(context, section),
        hoverColor: c.withValues(alpha: 0.07),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [c.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.12 : 0.08), Colors.transparent],
              stops: const [0, 0.75],
            ),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section, this.desk = false, this.rich = false});
  final Section section;

  final bool desk;

  /// أبرز الأدوات أسفل البطاقة (الحاسبة، أو عندما تتسع البطاقات في الهاتف).
  final bool rich;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = accentOn(context, section.color);
    return _SectionShell(
      section: section,
      padding: EdgeInsets.all(desk ? 16 : 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.center, children: [
        Row(children: [
          AccentIcon(section.icon, section.color, size: desk ? 26 : 21, solid: true),
          SizedBox(width: desk ? 14 : 10),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(section.title, maxLines: 1, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontSize: desk ? 19 : 16.5)),
            ),
          ),
          if (desk) Icon(Icons.arrow_outward_rounded, size: 18, color: cs.onSurfaceVariant.withValues(alpha: 0.6)),
        ]),
        // الحاسبة: الوصف ثم أبرز الأدوات تملأ البطاقة. الهاتف: أبرز الأدوات بدل الوصف، فتظهر كل الأقسام بلا تمرير
        if (desk || !rich) ...[
          SizedBox(height: desk ? 10 : 7),
          Text(section.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.45, fontSize: desk ? 13 : 12)),
        ],
        if (rich) SizedBox(height: desk ? 12 : 8),
        if (rich)
          for (final (i, (icon, label)) in section.points.indexed) ...[
            if (i > 0) SizedBox(height: desk ? 7 : 4),
            Expanded(
              child: Container(
                constraints: BoxConstraints(minHeight: desk ? 34 : 24),
                padding: EdgeInsets.symmetric(horizontal: desk ? 12 : 8),
                decoration: BoxDecoration(color: section.color.withValues(alpha: theme.brightness == Brightness.dark ? 0.13 : 0.08), borderRadius: BorderRadius.circular(desk ? 11 : 8)),
                child: Row(children: [
                  Icon(icon, size: desk ? 18 : 15, color: c),
                  SizedBox(width: desk ? 10 : 7),
                  Expanded(
                    // الشاشة الضيقة: الاسم يصغر قليلاً ويبقى كاملاً بدل أن ينقطع
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(label, maxLines: 1, style: TextStyle(fontSize: desk ? 13.5 : 12, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ]),
              ),
            ),
          ],
      ]),
    );
  }
}

/// بطاقة كبيرة لأوراق أقسامها قليلة: الاسم والوصف، وأبرز ما في القسم، وأزرار تفتح تبويباته مباشرة.
/// [list] = قائمة بالطول، وإلا شارات صغيرة. [grid] = شبكة (قسم واحد على الحاسبة).
class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.section, required this.list, this.grid = false, this.desk = false});
  final Section section;
  final bool list, grid, desk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final c = accentOn(context, section.color);
    final points = section.points;
    Widget point((IconData, String) p, {bool boxed = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(color: section.color.withValues(alpha: theme.brightness == Brightness.dark ? 0.10 : 0.07), borderRadius: BorderRadius.circular(14)),
          child: boxed
              ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  AccentIcon(p.$1, section.color, size: grid ? 32 : 22),
                  const SizedBox(height: 10),
                  Text(p.$2, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: grid ? 16 : 13.5, height: 1.4)),
                ])
              : Row(children: [
                  Icon(p.$1, size: 20, color: c),
                  const SizedBox(width: 10),
                  Expanded(child: Text(p.$2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, height: 1.4))),
                ]),
        );
    final head = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AccentIcon(section.icon, section.color, size: list ? 30 : 24, solid: true),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(section.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, fontSize: 19)),
          const SizedBox(height: 2),
          Text(section.subtitle, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.45, fontSize: 13)),
        ]),
      ),
    ]);
    return _SectionShell(
      section: section,
      padding: EdgeInsets.all(list ? 18 : 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        head,
        SizedBox(height: list ? 16 : 12),
        if (grid)
          ...fillRows(count: points.length, cols: 3, gap: 12, builder: (i, _) => point(points[i], boxed: true))
        else if (list)
          for (var i = 0; i < points.length; i++) Expanded(child: Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: point(points[i], boxed: desk)))
        else
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(spacing: 14, runSpacing: 8, children: [
                for (final p in points)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(p.$1, size: 17, color: c),
                    const SizedBox(width: 6),
                    Text(p.$2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  ]),
              ]),
            ),
          ),
        SizedBox(height: list ? 16 : 12),
        if (section.tabs.isEmpty)
          OutlinedButton(onPressed: () => openSection(context, section), child: const Text('فتح القسم'))
        else
          Row(children: [
            for (var i = 0; i < section.tabs.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: () => openSection(context, section, tab: i),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(_tabLabels[section.tabs[i]] ?? section.tabs[i], maxLines: 1)),
                ),
              ),
            ],
          ]),
      ]),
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

const _fullWidth = {'القارئ', 'المحرر', 'تعديل الصور', 'أدوات الصور', 'أدوات PDF', 'وورد', 'إكسل', 'بوربوينت', 'الفيديو', 'الصوت', 'الأرشفة والترحيل'};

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
      'بوربوينت' => const PptxToolsScreen(),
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

void openSection(BuildContext context, Section s, {int tab = 0}) {
  final Widget page;
  if (s.tabs.isEmpty) {
    page = pageFor(s.title);
  } else {
    page = SectionHub(
      initial: tab,
      tabs: [
        for (final t in s.tabs) (label: _tabLabels[t] ?? t, icon: _tabIcons[t] ?? s.icon, build: () => pageFor(t)),
      ],
    );
  }
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => SectionGate(id: s.id, child: page)));
}

/// حارس القسم: إذا أغلقه المطور والقسم مفتوح على الشاشة، يختفي محتواه وتظهر رسالة، ولا يضيع العمل الجاري فيه.
class SectionGate extends StatelessWidget {
  const SectionGate({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final open = AppScope.of(context).shows(id);
    return Stack(children: [
      Positioned.fill(child: ExcludeFocus(excluding: !open, child: Offstage(offstage: !open, child: child))),
      if (!open)
        Positioned.fill(
          child: Scaffold(
            key: const Key('section_closed'),
            appBar: AppBar(title: const Text('القسم مغلق')),
            body: const EmptyState(icon: Icons.visibility_off_rounded, title: 'هذا القسم مغلق على هذا الجهاز', hint: 'أغلقه المطور. بياناتك محفوظة كما هي، وتعود بمجرد فتحه.'),
          ),
        ),
    ]);
  }
}

typedef HubTab = ({String label, IconData icon, Widget Function() build});

/// قسم مدموج: كل قسم قديم تبويب تحت. التبويب ينبني أول ما ينفتح ويبقى محفوظ
/// (الشغل الي بيه ما يضيع لما تتنقل بين التبويبات).
class SectionHub extends StatefulWidget {
  const SectionHub({super.key, required this.tabs, this.initial = 0});
  final int initial;
  final List<HubTab> tabs;

  @override
  State<SectionHub> createState() => _SectionHubState();
}

class _SectionHubState extends State<SectionHub> {
  late var _i = widget.initial;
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
            backgroundColor: glassColor(context, cs.surfaceContainer),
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
