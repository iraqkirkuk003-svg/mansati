import 'package:flutter/material.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../reader/reader_screen.dart' show openStoredFile;
import '../../glass.dart';
import 'fill_layout.dart';

/// لوحة «آخر الملفات» على الحاسبة: بجانب الأقسام والأدوات بارتفاع الشاشة كلها، وتتحدث وحدها بعد كل عملية.
/// الضغط يفتح الملف، أو ينفذ [onPick] إذا أُعطي.
class RecentFilesPanel extends StatefulWidget {
  const RecentFilesPanel({super.key, this.kinds, this.title = 'آخر الملفات', this.color, this.onPick, this.width = 300, this.border = true});
  final Set<FileKind>? kinds;
  final String title;
  final Color? color;
  final void Function(StoredFile f)? onPick;
  final double? width;
  final bool border;

  @override
  State<RecentFilesPanel> createState() => _RecentFilesPanelState();
}

class _RecentFilesPanelState extends State<RecentFilesPanel> {
  FileStore? _store;

  @override
  void initState() {
    super.initState();
    FileStore.instance().then((s) {
      if (mounted) setState(() => _store = s);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = widget.color ?? cs.primary;
    return Container(
      width: widget.width,
      decoration: BoxDecoration(
        color: glassColor(context, cs.surfaceContainerLow),
        border: widget.border ? BorderDirectional(start: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))) : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ValueListenableBuilder<int>(
          valueListenable: FileStore.changes,
          builder: (context, _, __) {
            final files = [for (final f in _store?.files ?? const <StoredFile>[]) if (widget.kinds == null || widget.kinds!.contains(f.kind)) f].take(40).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                child: Row(children: [
                  Icon(Icons.history_rounded, size: 20, color: accentOn(context, accent)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(widget.title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                ]),
              ),
              Expanded(
                child: files.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
                          ),
                          // الهاتف الصغير أو الخط الكبير: الأيقونة تصغر، والشرح يُمرَّر بدل أن ينقطع
                          child: LayoutBuilder(builder: (context, box) {
                            final tight = box.maxHeight < 190;
                            return FillPage(padding: EdgeInsets.all(tight ? 10 : 20), children: [
                              const Spacer(),
                              Center(child: AccentIcon(Icons.folder_open_rounded, accent, size: tight ? 18 : 30)),
                              SizedBox(height: tight ? 6 : 14),
                              Text('ملفاتك تظهر هنا', textAlign: TextAlign.center, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                              SizedBox(height: tight ? 2 : 6),
                              Text('كل ملف تفتحه أو تنتجه الأدوات يُحفظ في نيكسا، وتفتحه من هنا بضغطة.',
                                  textAlign: TextAlign.center, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: tight ? 1.4 : 1.6)),
                              const Spacer(),
                            ]);
                          }),
                        ),
                      )
                    : ListView.builder(
                        primary: false,
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
                        itemCount: files.length,
                        itemBuilder: (context, i) {
                          final f = files[i];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                            leading: AccentIcon(f.kind.icon, f.kind.color, size: 18),
                            title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${f.kind.label} • ${formatSize(f.size)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            onTap: () => widget.onPick != null ? widget.onPick!(f) : openStoredFile(context, f),
                          );
                        },
                      ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

/// شاشة البداية لأداة تعمل على ملف: لوحة كبيرة بزر الاختيار، ومعها آخر الملفات المناسبة لتختار منها بضغطة.
/// تملأ الشاشة كلها في الهاتف (اللوحة ثم الملفات) والحاسبة (الملفات بجانبها).
class StartPanel extends StatelessWidget {
  const StartPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
    this.actionKey,
    this.actionIcon = Icons.folder_open_rounded,
    this.kinds,
    this.onFile,
    this.color,
    this.points = const [],
    this.more = const [],
  });

  /// أزرار إضافية تحت الزر الرئيسي.
  final List<Widget> more;
  final IconData icon;
  final String title, text, action;
  final VoidCallback? onAction;
  final Key? actionKey;
  final IconData actionIcon;
  final Set<FileKind>? kinds;

  /// ينفذ الأداة على ملف من «آخر الملفات». null = بدون لوحة ملفات.
  final void Function(StoredFile f)? onFile;
  final Color? color;
  final List<(IconData, String)> points;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final cs = Theme.of(context).colorScheme;
        final tt = Theme.of(context).textTheme;
        final c = color ?? cs.primary;
        final wide = box.maxWidth >= 1000;
        final zone = Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: c.withValues(alpha: 0.35), width: 1.4),
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.withValues(alpha: 0.10), c.withValues(alpha: 0.02)]),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onAction,
              child: FillPage(padding: const EdgeInsets.all(20), children: [
                const Spacer(),
                Center(child: AccentIcon(icon, c, size: wide ? 46 : 36)),
                const SizedBox(height: 16),
                Text(title, textAlign: TextAlign.center, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(text, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, height: 1.7)),
                const SizedBox(height: 16),
                Center(child: FilledButton.icon(key: actionKey, icon: Icon(actionIcon), label: Text(action), onPressed: onAction)),
                for (final w in more) Padding(padding: const EdgeInsets.only(top: 10), child: Center(child: w)),
                if (points.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(alignment: WrapAlignment.center, spacing: 18, runSpacing: 10, children: [
                    for (final (i, t) in points)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(i, size: 18, color: accentOn(context, c)),
                        const SizedBox(width: 6),
                        Flexible(child: Text(t, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                      ]),
                  ]),
                ],
                const Spacer(),
              ]),
            ),
          ),
        );
        if (onFile == null) return Padding(padding: EdgeInsets.all(wide ? 20 : 14), child: zone);
        if (wide) {
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: Padding(padding: const EdgeInsets.all(20), child: zone)),
            RecentFilesPanel(kinds: kinds, title: 'أو اختر من ملفاتك', color: c, onPick: onFile, width: 340),
          ]);
        }
        return Column(children: [
          Expanded(flex: 6, child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 12), child: zone)),
          Expanded(flex: 5, child: RecentFilesPanel(kinds: kinds, title: 'أو اختر من ملفاتك', color: c, onPick: onFile, width: null, border: false)),
        ]);
      });
}
