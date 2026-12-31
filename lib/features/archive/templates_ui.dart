import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_cover.dart';
import '../common/pick_files.dart';
import '../../core/archive/archive_learn.dart';
import '../../core/archive/archive_store.dart';
import '../../core/errors.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'folder_screen.dart' show TemplateMapDialog;

/// يختار نموذج ترحيل (إكسل/وورد) ويفهم أعمدته، والمستخدم يراجع الربط ويختار لمن: هذي الاضبارة
/// بس، أو كل وثائق صنف (أ/ب/ج) بكل الاضبارات. يرجع رسالة النتيجة (أو null إذا ألغى).
Future<String?> pickRegisterTemplate(BuildContext context, ArchiveCtx c, {ArchiveFolder? folder, String? grade}) async {
  final s = c.store;
  final picked = await pickFilesOf(ext: ['xlsx', 'docx'], title: 'نموذج الترحيل (إكسل أو وورد)');
  final p = picked.firstOrNull;
  if (p == null || !context.mounted) return null;
  final bytes = await p.readAsBytes();
  TemplateMap? m;
  try {
    m = detectTemplate(p.name, bytes, learned: learnedHeaders(s));
  } catch (e) {
    return 'تعذّر قراءة النموذج: ${friendlyError(e)}';
  }
  if (m == null) return 'لم يُعثر على جدول بعناوين في النموذج';
  if (!context.mounted) return null;
  final ok = await showDialog<TemplateMap>(context: context, builder: (_) => TemplateMapDialog(name: p.name, bytes: bytes, map: m!));
  if (ok == null || !context.mounted) return null;
  // كل تصحيح بالربط ينحفظ: النماذج الجاية بنفس العناوين تنفهم مباشرة
  learnHeaders(s, templateHeaders(p.name, bytes, ok), ok);
  // لمن النموذج؟ (الصنف يتخمن من اسم الملف أو عنوانه إذا مكتوب «صنف ب» مثلاً)
  final guess = grade ?? _gradeIn(p.name);
  final scope = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('هذا النموذج لـ'), children: [
      if (folder != null)
        SimpleDialogOption(key: const Key('tpl_scope_folder'), onPressed: () => Navigator.pop(ctx, 'folder'), child: Text('هذه الإضبارة فقط (${folder.name})')),
      for (final g in ArchiveStore.grades)
        SimpleDialogOption(
          key: Key('tpl_scope_$g'),
          onPressed: () => Navigator.pop(ctx, g),
          child: Text('كل وثائق صنف $g${g == guess ? '  (مقترح)' : ''}', style: g == guess ? const TextStyle(fontWeight: FontWeight.w700) : null),
        ),
    ]),
  );
  if (scope == null) return null;
  final changed = <ArchiveFolder>[];
  var where = 'كل السنوات';
  if (scope == 'folder') {
    await attachTemplate(s, folder!, p.name, bytes, ok);
    changed.add(folder);
  } else {
    // وين ينطبق: كل السنين، سنة وحدة، أو السنين الجاية بس (الموجودة تبقى على نموذجها)
    var reach = TemplateReach.allYears;
    int? year;
    if (s.years.isNotEmpty) {
      final years = s.years.map((y) => y.year).toList()..sort((a, b) => b.compareTo(a));
      if (!context.mounted) return null;
      final pick = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(title: Text('نموذج صنف $scope الجديد ينطبق على'), children: [
          SimpleDialogOption(
              key: const Key('tpl_reach_all'),
              onPressed: () => Navigator.pop(ctx, 'all'),
              child: const Text('كل السنوات (تُعاد كتابة كل السجلات به)')),
          SimpleDialogOption(
              key: const Key('tpl_reach_next'),
              onPressed: () => Navigator.pop(ctx, 'next'),
              child: const Text('السنوات القادمة فقط (تبقى الموجودة على نموذجها، ولا يتغير أي سجل)')),
          for (final y in years)
            SimpleDialogOption(key: Key('tpl_reach_year_$y'), onPressed: () => Navigator.pop(ctx, 'y$y'), child: Text('سنة $y فقط')),
        ]),
      );
      if (pick == null) return null;
      if (pick == 'next') {
        reach = TemplateReach.nextYears;
        where = 'السنوات القادمة (الموجودة على نموذجها)';
      } else if (pick.startsWith('y')) {
        reach = TemplateReach.oneYear;
        year = int.parse(pick.substring(1));
        where = 'سنة $year';
      }
    }
    changed.addAll(await attachGradeTemplateFor(s, scope, p.name, bytes, ok, reach: reach, year: year));
  }
  await c.commit(registers: changed);
  if (scope != 'folder') await s.save();
  return scope == 'folder' ? 'اعتُمد النموذج «${p.name}» لهذه الإضبارة. السابق محفوظ.' : 'اعتُمد «${p.name}» لصنف $scope: $where. السابق محفوظ، وتعلّم البرنامج ربط الأعمدة.';
}

/// نموذج «واجهة الاضبارة» (وورد): ينحفظ، وكل الأضابير تنكتب واجهتها بيه.
Future<String?> pickCoverTemplate(BuildContext context, ArchiveCtx c) async {
  final s = c.store;
  final picked = await pickFilesOf(ext: ['docx', 'doc'], title: 'نموذج واجهة الإضبارة (وورد)');
  final p = picked.firstOrNull;
  if (p == null) return null;
  if (p.name.toLowerCase().endsWith('.doc')) return 'الملف بصيغة وورد قديمة (.doc): افتحه في وورد واحفظه «حفظ باسم» ← Word Document (.docx) ثم أضفه';
  try {
    await attachCoverTemplate(s, p.name, await p.readAsBytes());
    await c.commit(registers: s.folders);
    return 'اعتُمد «${p.name}» واجهةً لكل الأضابير: كُتبت في كل مجلد إضبارة وتُحدَّث تلقائياً';
  } catch (e) {
    return 'تعذّر: ${e is StateError ? e.message : friendlyError(e)}';
  }
}

/// نموذج «سجل أرقام الكتب» (إكسل أو وورد) للصادرة أو الواردة: يفهم أعمدته (ويتعلم من تصحيحك)،
/// وكل سجلات الأقسام تنكتب بيه من جديد.
Future<String?> pickBookTemplate(BuildContext context, ArchiveCtx c, DocKind kind) async {
  final s = c.store;
  final picked = await pickFilesOf(ext: ['xlsx', 'docx'], title: 'نموذج سجل أرقام الكتب');
  final p = picked.firstOrNull;
  if (p == null || !context.mounted) return null;
  final bytes = await p.readAsBytes();
  TemplateMap? m;
  try {
    m = detectTemplate(p.name, bytes, learned: learnedHeaders(s));
  } catch (e) {
    return 'تعذّر قراءة النموذج: ${friendlyError(e)}';
  }
  if (m == null) return 'لم يُعثر على جدول بعناوين في النموذج';
  if (!context.mounted) return null;
  final ok = await showDialog<TemplateMap>(context: context, builder: (_) => TemplateMapDialog(name: p.name, bytes: bytes, map: m!));
  if (ok == null) return null;
  learnHeaders(s, templateHeaders(p.name, bytes, ok), ok);
  await attachBookTemplate(s, kind, p.name, bytes, ok);
  // بالحفظ العام: سجل مفتوح في إكسل لا يوقف الباقي ويُعاد وحده
  s.sections.forEach(c.rewrite);
  await c.commit();
  return 'اعتُمد «${p.name}» لسجل أرقام الكتب ${kind == DocKind.outgoing ? 'الصادرة' : 'الواردة'}، وكُتبت كل السجلات به. السابق محفوظ.';
}

String? _gradeIn(String name) {
  final m = RegExp(r'صنف\s*\(?\s*([أابج])').firstMatch(name);
  if (m == null) return null;
  return m[1] == 'ا' ? 'أ' : m[1];
}

/// نموذج فهرس الأضابير (وورد): للفهرس العام أو لصنف.
Future<String?> pickIndexTemplate(BuildContext context, ArchiveCtx c, String scope) async {
  final s = c.store;
  final picked = await pickFilesOf(ext: ['docx'], title: 'نموذج فهرس الأضابير (وورد)');
  final p = picked.firstOrNull;
  if (p == null) return null;
  final bytes = await p.readAsBytes();
  final year = s.years.isEmpty ? ArchiveYear(id: '_', year: DateTime.now().year) : s.years.first;
  try {
    if (fillIndexTemplate(bytes, year, const []) == null) return 'تعذّر فهم جدول الفهرس في النموذج (يجب أن يحتوي على عناوين مثل: اسم الإضبارة، رقم الإضبارة، عدد الوثائق)';
  } catch (e) {
    return 'تعذّر قراءة النموذج: ${friendlyError(e)}';
  }
  await attachIndexTemplate(s, scope, p.name, bytes);
  for (final y in s.years) {
    c.rewriteYear(y.id);
  }
  await c.commit();
  return 'اعتُمد نموذج الفهرس «${p.name}»${scope == 'all' ? '' : ' لصنف $scope'}.';
}

/// قسم «النماذج» بالمرجع: نموذج الترحيل لكل صنف، ونموذج الفهرس العام ولكل صنف.
class TemplatesPanel extends StatefulWidget {
  const TemplatesPanel({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<TemplatesPanel> createState() => _TemplatesPanelState();
}

class _TemplatesPanelState extends State<TemplatesPanel> {
  ArchiveStore get s => widget.ctx.store;

  String _name(String? rel) => rel == null || rel.isEmpty ? 'الافتراضي' : rel.split(RegExp(r'[\\/]')).last;

  bool _busy = false;
  Future<void> _do(Future<String?> Function() f) async {
    if (_busy) return; // ضغطتان متتاليتان
    _busy = true;
    String? msg;
    try {
      msg = await f();
    } catch (e) {
      msg = 'تعذّر: ${e is StateError ? e.message : friendlyError(e)}';
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {});
    if (msg != null) (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final reg = gradeTemplates(s);
    final idx = indexTemplates(s);
    // «تغيير» يختار نموذج جديد (يتعلم أعمدته)، و«↺» يرجع للافتراضي (إذا انتغيّر)
    Widget row(Key key, String lead, String title, String sub, VoidCallback onTap, {VoidCallback? reset}) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
              radius: 16, child: lead == '★' ? const Icon(Icons.star_rounded, size: 18) : Text(lead, style: const TextStyle(fontWeight: FontWeight.w800))),
          title: Text(title),
          subtitle: Text(sub),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (reset != null)
              IconButton(key: Key('${(key as ValueKey).value}_reset'), tooltip: 'الرجوع إلى الافتراضي', icon: const Icon(Icons.restart_alt_rounded), onPressed: reset),
            OutlinedButton.icon(key: key, icon: const Icon(Icons.swap_horiz_rounded, size: 18), label: const Text('تغيير'), onPressed: onTap),
          ]),
        );
    Future<String?> rewriteAll(String msg) async {
      for (final y in s.years) {
        widget.ctx.rewriteYear(y.id);
      }
      await widget.ctx.commit(registers: s.folders);
      return msg;
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FormGroup(
        title: 'نماذج الترحيل حسب الصنف',
        icon: Icons.table_view_rounded,
        subtitle: 'تُكتب كل وثيقة في سجل صنفها. والإضبارة التي لها نموذج خاص تبقى عليه.',
        children: [
          for (final g in ArchiveStore.grades)
            row(Key('tpl_reg_$g'), g, 'صنف $g', _name(reg[g]?.file), () => _do(() => pickRegisterTemplate(context, widget.ctx, grade: g)),
                reset: reg[g] == null || (g == 'ج' && reg[g]!.file.endsWith('نموذج ترحيل صنف ج.xlsx'))
                    ? null
                    : () => _do(() async {
                          detachGradeTemplate(s, g);
                          // صنف ج يرجع لنموذج الترحيل الرسمي المرفق ويا البرنامج
                          if (g == 'ج') {
                            final b = (await rootBundle.load('assets/templates/register_c.xlsx')).buffer.asUint8List();
                            final m = detectTemplate('نموذج ترحيل صنف ج.xlsx', b);
                            if (m != null) await attachGradeTemplate(s, 'ج', 'نموذج ترحيل صنف ج.xlsx', b, m);
                          }
                          return rewriteAll('عاد صنف $g إلى النموذج الأصلي، وأُعيدت كتابة السجلات');
                        })),
        ],
      ),
      FormGroup(
        title: 'نموذج سجل أرقام الكتب',
        icon: Icons.menu_book_rounded,
        subtitle: 'لكل قسم سجل للصادرة وسجل للواردة. يمكنك اختيار نموذجك (إكسل أو وورد) فيتعلم البرنامج أعمدته، أو إبقاء الجدول الجاهز.',
        children: [
          for (final k in DocKind.values)
            row(Key('tpl_book_${k.name}'), k == DocKind.outgoing ? 'ص' : 'و', k == DocKind.outgoing ? 'الكتب الصادرة' : 'الكتب الواردة',
                bookTemplate(s, k) == null ? 'الجدول الجاهز' : _name(bookTemplate(s, k)!.file), () => _do(() => pickBookTemplate(context, widget.ctx, k)),
                reset: bookTemplate(s, k) == null
                    ? null
                    : () => _do(() async {
                          detachBookTemplate(s, k);
                          s.sections.forEach(widget.ctx.rewrite);
                          await widget.ctx.commit();
                          return 'عاد إلى الجدول الجاهز';
                        })),
        ],
      ),
      FormGroup(
        title: 'نموذج فهرس الأضابير (لكل قسم)',
        icon: Icons.format_list_numbered_rtl_rounded,
        subtitle: 'يملأ لكل إضبارة عدد وثائقها الصادرة والواردة حسب الصنف، وفي النهاية المجموع.',
        children: [
          for (final sc in ['all', ...ArchiveStore.grades])
            row(Key('tpl_idx_$sc'), sc == 'all' ? '★' : sc, sc == 'all' ? 'الفهرس العام' : 'فهرس صنف $sc',
                sc == 'all' ? _name(idx[sc]) : (idx[sc] == null ? 'لا يُنشأ (إلا إذا أضفت نموذجاً)' : _name(idx[sc])),
                () => _do(() => pickIndexTemplate(context, widget.ctx, sc))),
        ],
      ),
      FormGroup(
        title: 'واجهة الإضبارة',
        icon: Icons.article_rounded,
        subtitle: 'ورقة لكل إضبارة في مجلدها تُملأ تلقائياً: اسم الدائرة (وحدتي من المرجع)، والقسم، واسم الإضبارة ورقمها، وعدد الوثائق حسب كل صنف.',
        children: [
          row(const Key('tpl_cover'), '▣', 'نموذج الواجهة', coverTemplate(s) == null ? 'غير مضاف (لا تُنشأ واجهة)' : _name(coverTemplate(s)),
              () => _do(() => pickCoverTemplate(context, widget.ctx)),
              reset: coverTemplate(s) == null
                  ? null
                  : () => _do(() async {
                        detachCoverTemplate(s);
                        return rewriteAll('أُزيلت الواجهة من الأضابير');
                      })),
        ],
      ),
      FormGroup(
        title: 'التعلّم من ملف مملوء',
        icon: Icons.school_rounded,
        subtitle: 'أعطه سجل ترحيل أو فهرساً ملأته يدوياً: يأخذ منه ربط الأعمدة، والوحدات للمرجع، واسم وحدتك، والأضابير وأرقامها.',
        children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
                key: const Key('learn_register'),
                icon: const Icon(Icons.table_view_rounded),
                label: const Text('سجل ترحيل مملوء'),
                onPressed: () => _do(() => learnRegisterFile(context, widget.ctx))),
            OutlinedButton.icon(
                key: const Key('learn_index'),
                icon: const Icon(Icons.format_list_numbered_rtl_rounded),
                label: const Text('فهرس مملوء'),
                onPressed: () => _do(() => learnIndexFile(context, widget.ctx))),
          ]),
        ],
      ),
    ]);
  }
}

Future<String?> learnRegisterFile(BuildContext context, ArchiveCtx c) async {
  final picked = await pickFilesOf(ext: ['xlsx', 'docx', 'xls'], title: 'سجل ترحيل مملوء');
  final p = picked.firstOrNull;
  if (p == null) return null;
  try {
    final r = learnFromFilledRegister(c.store, p.name, await p.readAsBytes());
    await c.store.save();
    return 'تعلّم من «${p.name}»: $r';
  } catch (e) {
    return 'تعذّر: ${friendlyError(e)}';
  }
}

Future<String?> learnIndexFile(BuildContext context, ArchiveCtx c) async {
  final picked = await pickFilesOf(ext: ['docx'], title: 'فهرس أضابير مملوء');
  final p = picked.firstOrNull;
  if (p == null) return null;
  final bytes = await p.readAsBytes();
  if (!context.mounted) return null;
  final sec = TextEditingController(text: 'الأضابير');
  final useAsTemplate = ValueNotifier(true);
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('تُضاف الأضابير الجديدة تحت قسم'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('learn_index_section'), controller: sec),
        ValueListenableBuilder(
          valueListenable: useAsTemplate,
          builder: (ctx2, v, child) => CheckboxListTile(
              value: v, onChanged: (x) => useAsTemplate.value = x ?? true, title: const Text('واعتمده نموذجاً للفهرس العام')),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(key: const Key('learn_index_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تعلّم')),
      ],
    ),
  );
  if (go != true) return null;
  try {
    final s = c.store;
    final before = {for (final f in s.folders) f.id};
    final r = learnFromFilledIndex(s, bytes, section: sec.text.trim().isEmpty ? 'الأضابير' : sec.text.trim());
    if (useAsTemplate.value) await attachIndexTemplate(s, 'all', p.name, bytes);
    await s.ensureFolders();
    // الأضابير الجديدة بسجلاتها، والفهرس بالنموذج الجديد حالاً
    for (final y in s.years) {
      c.rewriteYear(y.id);
    }
    await c.commit(registers: [for (final f in s.folders) if (!before.contains(f.id)) f]);
    return 'تعلّم من «${p.name}»: $r';
  } catch (e) {
    return 'تعذّر: ${friendlyError(e)}';
  }
}
