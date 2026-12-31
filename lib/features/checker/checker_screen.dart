import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';
import '../common/search_box.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ai/ai_features.dart';
import '../../core/ai/batch_ocr.dart';
import '../../core/ai/groq_client.dart';
import '../../core/checker/checker.dart';
import '../../core/checker/instructions.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/normalize.dart';
import '../../core/tables/table_source.dart';
import '../../core/tables/table_writer.dart';
import '../../core/tables/xlsx_builder.dart';
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';
import '../reader/table_view.dart';
import 'preview_screen.dart';
import '../../core/history/op_log.dart';
import '../../core/ar_text.dart';

const _tableKinds = {FileKind.excel, FileKind.csv, FileKind.word};

TableFile _loadIsolate((String, Uint8List) a) => loadTableFile(a.$1, a.$2);

Future<TableFile> _load(StoredFile f) async =>
    compute(_loadIsolate, (f.name, await File(f.path).readAsBytes()));

/// المدقق الذكي.
class CheckerScreen extends StatefulWidget {
  const CheckerScreen({super.key});
  @override
  State<CheckerScreen> createState() => _CheckerScreenState();
}

class _CheckerScreenState extends State<CheckerScreen> {
  final _refs = <TableFile>[];
  final _targets = <TableFile>[];
  String? _key; // null = تلقائي

  Future<void> _addFiles(List<TableFile> to) async {
    final files = await pickStoredFiles(context, kinds: _tableKinds, title: 'اختر ملفات (إكسل، وورد، CSV)');
    if (files.isEmpty || !mounted) return;
    final loaded = await runWithProgress(context, 'جارٍ قراءة الملفات...', () async {
      return [for (final f in files) await _load(f)];
    });
    if (loaded != null) setState(() => to.addAll(loaded));
  }

  Future<void> _addImageRef() async {
    final ai = GroqClient();
    if (!ai.hasKey) {
      _snack('قراءة الصور تحتاج مفتاح ذكاء (Gemini أو Groq)، وهو غير موجود في هذه النسخة');
      return;
    }
    final checkAi = ai.verifier();
    final files = await pickStoredFiles(context,
        kinds: {FileKind.image}, title: 'صور المرجع (صورة واحدة أو مئات، مثل كشوف الرواتب)');
    if (files.isEmpty || !mounted) return;
    // أول شي نفهم الورقة: عنوانها والمكتوب بيها وأعمدة جدولها، ونعرضها حتى تختار
    final paper = await runWithProgress(context, 'جارٍ فهم الورقة…', () async {
      try {
        return await describePaper(ai, await File(files.first.path).readAsBytes());
      } catch (_) {
        return null;
      }
    });
    if (!mounted) return;
    final fields = await _askImageFields(files.length, paper);
    if (fields == null || !mounted) return;

    final store = await FileStore.instance();
    final batch = BatchOcr(
      (b, f) => extractTableFromImage(ai, b, onlyFields: f),
      // كل صورة تنقرا مرتين: الي يختلف بين القراءتين ما يتصحح تلقائياً
      verify: (b, f) => extractTableFromImage(checkAi, b, onlyFields: f, verifyPass: true),
      cacheFile: File('${store.baseDir}${Platform.pathSeparator}ocr_cache.json'),
    );
    final images = <(String, Uint8List)>[for (final f in files) (f.name, await File(f.path).readAsBytes())];
    final before = batch.cachedCount([for (final i in images) i.$2], fields);
    if (!mounted) return;
    final status = ValueNotifier<(int, int, String)>((before, images.length, 'نبدأ...'));
    var stop = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('قراءة صور المرجع'),
          content: ValueListenableBuilder<(int, int, String)>(
            valueListenable: status,
            builder: (_, v, __) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              LinearProgressIndicator(value: v.$2 == 0 ? null : v.$1 / v.$2),
              const SizedBox(height: 12),
              Text(v.$3),
              const SizedBox(height: 8),
              Text('تُحفظ الصور المقروءة أولاً بأول. إذا توقفت أو انقطع الإنترنت، اختر الصور نفسها مجدداً ويكمل من حيث توقف.',
                  style: Theme.of(ctx).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () {
                stop = true;
                status.value = (status.value.$1, status.value.$2, 'جارٍ الإيقاف بعد الصورة الحالية...');
              },
              child: const Text('أوقف واعتمد ما قُرئ'),
            ),
          ],
        ),
      ),
    );
    List<BatchImageResult> results = const [];
    try {
      results = await batch.run(images, fields,
          onProgress: (d, t, m) => status.value = (d, t, m), cancelled: () => stop);
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted) return;
    final merged = mergeImageTables(results);
    final failed = results.where((r) => !r.ok).toList();
    if (merged.length < 2) {
      _snack(failed.isEmpty ? 'لم يُقرأ أي جدول من الصور' : 'لم يُقرأ شيء: ${failed.first.error}');
      return;
    }
    final paperNote = [
      if (paper != null && paper.title.isNotEmpty) 'عنوان الورقة: ${paper.title}',
      if (paper != null && paper.notes.isNotEmpty) 'مكتوب بالورقة: ${paper.notes}',
      if (paper != null && paper.requested.isNotEmpty) 'الورقة تطلب تصحيح: ${paper.requested.join('، ')}',
    ].join('\n');
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _ConfirmTable(
          rows: merged,
          name: '${counted(results.where((r) => r.ok).length, 'صورة')}',
          note: [
            if (paperNote.isNotEmpty) paperNote,
            'قُرئت ${counted(results.where((r) => r.ok).length, 'صورة')} من ${images.length} • ${counted(merged.length - 1, 'صف')}.',
            if (failed.isNotEmpty)
              '⚠️ لم تُقرأ ${failed.length}: ${failed.take(20).map((f) => prettyName(f.name)).join('، ')}${failed.length > 20 ? '...' : ''}\n'
                  'يمكنك اعتماد هذا وإضافة الصور الفاشلة لاحقاً (المقروءة لا تُعاد).',
            if (images.length - results.length > 0) 'توقفت قبل ${counted(images.length - results.length, 'صورة', gen: true)}.',
          ].join('\n'),
        ),
      ),
    );
    if (ok == true) {
      if (mounted) setState(() => _refs.add(TableFile(
            name: 'صور المرجع (${counted(results.where((r) => r.ok).length, 'صورة')})',
            kind: SourceKind.image,
            bytes: Uint8List(0),
            sheets: [
              TableSheet(name: paper != null && paper.title.isNotEmpty ? paper.title : 'الصور', rows: merged, index: 0),
            ],
            note: paperNote,
            requested: {
              if (paper != null)
                for (final r in paper.requested)
                  if (canonicalField(r).isNotEmpty) canonicalField(r),
            },
          )));
    }
  }

  /// يعرض محتوى الورقة (العنوان، المكتوب، أعمدة الجدول) ويختار شنو ياخذ منها.
  /// إذا ما انفهمت الورقة يعرض حقول جاهزة.
  Future<List<String>?> _askImageFields(int count,
      ({String title, String notes, List<String> columns, List<String> requested})? paper) {
    const ready = ['الرقم الإحصائي', 'الاسم', 'الرتبة', 'الرقم الوظيفي', 'رقم الهوية', 'العنوان', 'المحافظة', 'الوحدة', 'المنصب', 'الراتب', 'الشهادة'];
    final fromPaper = paper != null && paper.columns.isNotEmpty;
    final options = fromPaper ? [for (final c in paper.columns) if (canonicalField(c) != 'seq') c] : ready;
    // من الورقة: كل أعمدتها مأشرة (حتى تشوف كل التفاصيل)، وتشيل الي ما تحتاجه
    final chosen = fromPaper ? {...options} : <String>{'الرقم الإحصائي', 'الاسم', 'الرتبة'};
    final extra = TextEditingController();
    final theme = Theme.of(context);
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(count == 1 ? 'محتوى الورقة' : 'محتوى الورقة (${counted(count, 'صورة')})'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (paper != null && paper.title.isNotEmpty)
                Text(paper.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (paper != null && paper.notes.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('مكتوب بالورقة: ${paper.notes}', style: const TextStyle(height: 1.5)),
              ],
              if (paper != null && paper.requested.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('الورقة تطلب تصحيح: ${paper.requested.join('، ')}',
                    style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
              ],
              const SizedBox(height: 8),
              Text(fromPaper
                  ? 'أعمدة جدول الورقة (ستُقرأ كلها، أزل ما لا تحتاجه):'
                  : 'لم نتمكن من فهم الورقة. اختر الأعمدة التي تحتاجها (القراءة أسرع وأدق كلما قلّت):'),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in options)
                  FilterChip(
                    label: Text(f),
                    selected: chosen.contains(f),
                    onSelected: (v) => setD(() => v ? chosen.add(f) : chosen.remove(f)),
                  ),
              ]),
              const SizedBox(height: 8),
              TextField(
                controller: extra,
                decoration: const InputDecoration(
                  labelText: 'حقول أخرى (اختياري)',
                  hintText: 'مثلاً: اسم الأم، المواليد',
                ),
              ),
              const SizedBox(height: 8),
              Text(count > 30 ? 'تقريباً ${counted((count * 12 / 60).ceil(), 'دقيقة')} (كل صورة تُقرأ مرتين للتأكد). أبقِ الشاشة مفتوحة والإنترنت متصلاً.' : '',
                  style: theme.textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            if (!fromPaper) TextButton(onPressed: () => Navigator.pop(ctx, <String>[]), child: const Text('كل الأعمدة')),
            FilledButton(
              onPressed: chosen.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, [
                        ...options.where(chosen.contains),
                        ...extra.text.split(RegExp(r'[,،]')).map((e) => e.trim()).where((e) => e.isNotEmpty),
                      ]),
              child: const Text('ابدأ القراءة'),
            ),
          ],
        ),
      ),
    );
  }

  void _snack(String t) => messengerOf(mounted ? context : null)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _run() async {
    final opt = await Navigator.push<CheckOptions>(
      context,
      MaterialPageRoute(builder: (_) => CheckSetupScreen(refs: _refs, targets: _targets, initialKey: _key)),
    );
    if (opt == null || !mounted) return;
    // التدقيق بخيط منفصل: آلاف الصفوف ما توكّف الشاشة
    final refs = [..._refs], targets = [..._targets];
    final report = await runWithProgress(context, 'جارٍ التدقيق...', () => checkInBackground(refs, targets, opt));
    if (report == null || !mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CheckResultsScreen(
          report: report,
          refs: _refs,
          rerunWith: (keys) => checkInBackground(refs, targets,
              CheckOptions(
                keyFields: keys,
                compareFields: opt.compareFields,
                fileFields: opt.fileFields,
                refSheets: opt.refSheets,
                columnMap: opt.columnMap,
                targetSheets: opt.targetSheets,
                sheetPairs: opt.sheetPairs,
              )),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget list(String title, List<TableFile> files, List<Widget> actions) => Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                for (final f in files)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(f.kind == SourceKind.image ? Icons.image_rounded : Icons.table_chart_rounded),
                    title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(_describe(f)),
                    trailing: IconButton(tooltip: 'إزالة الملف من القائمة', 
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => removeWithUndo(context, files, files.indexOf(f), () => setState(() {}), message: 'أُزيل الملف من القائمة'),
                    ),
                  ),
                Wrap(spacing: 8, runSpacing: 6, children: actions),
              ],
            ),
          ),
        );

    final allFields = <String>{
      for (final f in [..._refs, ..._targets])
        for (final s in f.sheets.expand(sheetBlocks)) ...s.frame.fields.where((x) => keyPriority.contains(x)),
    };

    return Scaffold(
      appBar: AppBar(title: const Text('المدقق الذكي')),
      body: WideSplit(
        sideWidth: 440,
        side: [
          list('١. المراجع (الصحيحة)', _refs, [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add_rounded),
              label: const Text('ملف مرجع'),
              onPressed: () => _addFiles(_refs),
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.photo_camera_rounded),
              label: const Text('صور مرجع (واحدة أو مئات، بالذكاء)'),
              onPressed: _addImageRef,
            ),
          ]),
          const SizedBox(height: 8),
          list('٢. الملفات التي تريد تدقيقها', _targets, [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.add_rounded),
              label: const Text('إضافة ملفات'),
              onPressed: () => _addFiles(_targets),
            ),
          ]),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Text('المطابقة على: '),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButton<String?>(
                    isExpanded: true,
                    value: allFields.contains(_key) ? _key : null,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('تلقائي (الرقم الإحصائي أولاً)')),
                      for (final f in keyPriority)
                        if (allFields.contains(f)) DropdownMenuItem(value: f, child: Text(fieldLabel(f))),
                    ],
                    onChanged: (v) => setState(() => _key = v),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          BlockedReason(_refs.isEmpty
              ? 'اختر ملف المرجع أولاً (الخطوة ١)'
              : _targets.isEmpty
                  ? 'اختر الملفات التي تريد تدقيقها (الخطوة ٢)'
                  : null),
          FilledButton.icon(
            style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
            icon: const Icon(Icons.tune_rounded),
            label: const Text('التالي: إعداد التدقيق', style: TextStyle(fontSize: 18)),
            onPressed: (_refs.isEmpty || _targets.isEmpty) ? null : _run,
          ),
        ],
        main: const [],
        empty: const EmptyPanel(
          icon: Icons.fact_check_rounded,
          title: 'تدقيق الملفات على مرجع صحيح',
          subtitle: 'اختر المرجع ثم الملفات، فتظهر الفروق خلية بخلية مع التصحيح المقترح.',
          cards: [
            InfoTile(icon: Icons.palette_rounded, title: 'الألوان', text: '🟢 مطابق  🟡 مختلف  🔴 غير موجود في المرجع  🟠 يحتاج قرارك'),
            InfoTile(icon: Icons.spellcheck_rounded, title: 'يفهم الكتابات المختلفة', text: 'حمزة/حمزه، عبد الأمير/عبدالامير، ١٢٣/123'),
            InfoTile(icon: Icons.content_copy_rounded, title: 'لا يتغير الأصل', text: 'التصحيح ينشئ نسخ جديدة مظللة بالأصفر'),
            InfoTile(icon: Icons.privacy_tip_rounded, title: 'الخصوصية', text: 'لا ترسل صور مستمسكات للذكاء الاصطناعي'),
          ],
        ),
      ),
    );
  }

  String _describe(TableFile f) {
    final ok = f.sheets.where((s) => s.frame.headerRow >= 0).toList();
    if (ok.isEmpty) return 'لم نجد جدولاً بعناوين واضحة';
    final keys = {for (final s in ok) ...s.frame.fields.where(keyPriority.contains)}.map(fieldLabel);
    return '${counted(ok.length, 'جدول')} • ${keys.isEmpty ? 'بدون حقول مطابقة معروفة' : keys.join('، ')}';
  }
}

/// تأكيد جدول مقروء من صورة قبل استخدامه.
class _ConfirmTable extends StatelessWidget {
  const _ConfirmTable({required this.rows, required this.name, this.note = ''});
  final List<List<String>> rows;
  final String name;
  final String note;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تأكد من القراءة')),
      body: Column(children: [
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('قارن هذا الجدول مع الصور. إذا كان كل شيء صحيحاً فاعتمده مرجعاً، وإذا كان فيه خطأ فارجع وصوّر الورقة بوضوح أكبر.',
              style: TextStyle(height: 1.6)),
        ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(note, style: const TextStyle(height: 1.6, fontWeight: FontWeight.w600)),
          ),
        Expanded(child: DataTableView(rows: rows)),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('رجوع')),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('صحيح، اعتمده')),
            ),
          ]),
        ),
      ),
    );
  }
}

// ======================= النتائج =======================

Color statusColor(RowStatus s) => switch (s) {
      RowStatus.match => const Color(0xFF16A34A),
      RowStatus.diff => const Color(0xFFEAB308),
      RowStatus.missing => const Color(0xFFDC2626),
      RowStatus.conflict => const Color(0xFFEA580C),
    };

String statusLabel(RowStatus s) => switch (s) {
      RowStatus.match => 'مطابق',
      RowStatus.diff => 'مختلف',
      RowStatus.missing => 'غير موجود في المرجع',
      RowStatus.conflict => 'يحتاج قرارك',
    };

class CheckResultsScreen extends StatefulWidget {
  const CheckResultsScreen({required this.report, required this.refs, this.rerunWith});
  final CheckReport report;
  final List<TableFile> refs;

  /// إعادة التدقيق بحقول مطابقة ثانية (نفس الملفات والأوراق والربط، وكل الحقول تتقارن).
  final Future<CheckReport> Function(List<String> keys)? rerunWith;
  @override
  State<CheckResultsScreen> createState() => _CheckResultsScreenState();
}

class _CheckResultsScreenState extends State<CheckResultsScreen> {
  RowStatus? _filter;
  late final Set<String> _fields = {
    for (final s in widget.report.sheets)
      for (final r in s.rows) ...r.diffs.map((d) => d.field),
  };
  late final Set<String> _chosen = {..._fields};
  // لكل حقل: كم اختلاف حقيقي، وكم اختلاف كتابة بس، واسمه مثل ما مكتوب بالملف
  late final Map<String, int> _fieldCounts = {}, _spellCounts = {}, _moreCounts = {};
  late final Map<String, String> _fieldNames = () {
    final names = <String, String>{};
    for (final s in widget.report.sheets) {
      for (final r in s.rows) {
        for (final d in r.diffs) {
          final m = d.fileMore ? _moreCounts : (d.spellingOnly ? _spellCounts : _fieldCounts);
          m[d.field] = (m[d.field] ?? 0) + 1;
          names.putIfAbsent(d.field, () => d.label);
        }
      }
    }
    return names;
  }();

  /// أسماء حالة وحدة (مطابق، مختلف، غير موجود، يحتاج قرارك)، أو [st] = null: الموجودون بالمرجع بس.
  /// كل اسم وياه رقمه الإحصائي وملفه وصفه، وبحث.
  Future<void> _showNames(RowStatus? st) async {
    final items = <(String, String, String)>[]; // الاسم، الرقم، المكان
    if (st == null) {
      for (final r in widget.report.refNotFound) {
        items.add((r.values['name'] ?? r.values.values.first, r.values['stat'] ?? '', r.source));
      }
    } else {
      for (final s in widget.report.sheets) {
        final row0 = s.sheet.frame;
        final nameCol = row0.col('name'), statCol = row0.col('stat');
        for (final r in s.rows.where((r) => r.status == st)) {
          final v = s.sheet.rows[r.row];
          String at(int c) => c >= 0 && c < v.length ? v[c].trim() : '';
          final name = at(nameCol);
          items.add((name.isEmpty ? r.key : name, at(statCol), '${prettyName(s.file.name)}${s.file.sheets.length > 1 ? ' / ${s.sheet.name}' : ''} • صف ${r.row + 1}${r.note.isEmpty ? '' : ' • ${r.note}'}'));
        }
      }
    }
    var q = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final shown = q.isEmpty ? items : items.where((e) => compareKey('${e.$1} ${e.$2}').contains(compareKey(q))).toList();
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.75,
              child: Column(children: [
                ListTile(
                  leading: st == null ? const Icon(Icons.person_search_rounded) : CircleAvatar(backgroundColor: statusColor(st), radius: 9),
                  title: Text('${st == null ? 'موجودون في المرجع فقط' : statusLabel(st)} (${items.length})',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SearchBox(fieldKey: const Key('checker_names_search'), hint: 'ابحث باسم أو رقم', onChanged: (v) => set(() => q = v)),
                ),
                Expanded(
                  child: ListView.builder(
                    key: const Key('checker_names_list'),
                    itemCount: shown.length,
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      leading: Text('${i + 1}'),
                      title: Text(shown[i].$1),
                      subtitle: Text([if (shown[i].$2.isNotEmpty) shown[i].$2, shown[i].$3].join(' • ')),
                    ),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  /// «ما يتصحح لأنك ما أشّرته بالإعداد»: لكل ملف، الحقول المختلفة الي مو ضمن «ما يُصحَّح في هذا الملف».
  String? _blockedHint() {
    final parts = <String, int>{};
    for (final s in widget.report.sheets) {
      final ff = s.fixFields;
      if (ff == null) continue;
      for (final r in s.rows) {
        for (final d in r.diffs) {
          if (ff.contains(d.field) || _forced.contains(cellId(s, r, d))) continue;
          final k = '${_fieldNames[d.field] ?? fieldLabel(d.field)} بـ«${prettyName(s.file.name)}»';
          parts[k] = (parts[k] ?? 0) + 1;
        }
      }
    }
    if (parts.isEmpty) return null;
    final n = parts.values.fold(0, (a, b) => a + b);
    return 'ⓘ $n اختلاف لا يُحتسب في التصحيح لأن حقله غير محدد بـ«يُصحَّح» في إعداد ملفه: ${parts.keys.join('، ')}. '
        'وإن أردت تصحيحه فارجع إلى إعداد التدقيق وحدّده، أو صحّحه خليةً من «اعرض الملف».';
  }

  String _chipText(String f) {
    final name = _fieldNames[f] ?? fieldLabel(f); // أول قراءة تحسب العدادات
    final real = _fieldCounts[f] ?? 0, spell = _spellCounts[f] ?? 0, more = _moreCounts[f] ?? 0;
    final parts = [
      if (real > 0 || (spell == 0 && more == 0)) '$real',
      if (spell > 0) 'كتابة $spell',
      if (more > 0) 'الملف أكمل $more',
    ];
    return '$name (${parts.join(' + ')})';
  }

  /// "الملف أكمل من المرجع" (اسم أطول): ما يتصحح إلا إذا أشرت عليه.
  bool _fileMore = false;
  late final int _moreCount = [
    for (final s in widget.report.sheets) for (final r in s.rows) ...r.diffs.where((d) => d.fileMore),
  ].length;
  bool _spelling = true;
  bool _conflicts = false;

  /// القراءات المشكوك بيها من صور المرجع (فرق حرف أو حرفين): ما تتصحح إلا إذا اختارها.
  bool _doubtful = false;
  late final int _doubtCount = [
    for (final s in widget.report.sheets) for (final r in s.rows) ...r.diffs.where((d) => d.doubtful),
  ].length;

  /// شنو يسوي زر التطبيق: 0 صحح وظلل، 1 صحح بدون تظليل، 2 ظلل بس بدون تصحيح
  int _mode = 0;

  /// من المعاينة: خلايا لغيت تصحيحها، وخلايا اخترت تصححها بنفسك (cellId).
  final Set<String> _excluded = {};
  final Set<String> _forced = {};

  /// الخلايا الي راح تتصحح بالاختيارات الحالية.
  Set<String> _appliedIds() => {
        for (final (s, r, d) in selectCorrections(
          widget.report,
          fields: _chosen,
          includeSpelling: _spelling,
          includeConflicts: _conflicts,
          includeDoubtful: _doubtful,
          includeFileMore: _fileMore,
          allow: _ins?.allow,
          excluded: _excluded,
          forced: _forced,
        ))
          cellId(s, r, d),
      };

  Future<void> _preview() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => CheckPreviewScreen(
            report: widget.report,
            applied: _appliedIds,
            excluded: _excluded,
            forced: _forced,
            onChanged: () => setState(() {}),
            onApply: _apply,
            applyLabel: _mode == 2 ? 'ظلّل الاختلافات' : 'طبّق التصحيحات',
          ),
        ),
      );

  /// إذا المطابقة كانت على عدة حقول سوة: يرجع الحقل المقترح للمطابقة لوحده (الرقم الإحصائي أول).
  String? get _compositeKey {
    final multi = widget.report.sheets.map((s) => s.keyField).where((k) => k.contains('+')).toList();
    if (multi.isEmpty) return null;
    final parts = multi.first.split('+');
    for (final pref in keyPriority) {
      if (parts.contains(pref)) return pref;
    }
    return parts.first;
  }

  Widget _compositeBanner(BuildContext context) {
    final k = _compositeKey!;
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.tertiaryContainer,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('كانت المطابقة على عدة حقول معاً، فأي شخص يختلف اسمه أو رتبته عن المرجع يظهر "غير موجود" ولا يُصحَّح.',
              style: TextStyle(color: cs.onTertiaryContainer, height: 1.5)),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.auto_fix_high_rounded),
            label: Text('طابق على ${fieldLabel(k)} فقط وصحّح الباقي'),
            onPressed: () async {
              final rep = await runWithProgress(context, 'جارٍ التدقيق...', () => widget.rerunWith!([k]));
              if (rep == null || !context.mounted) return;
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (_) => CheckResultsScreen(report: rep, refs: widget.refs, rerunWith: widget.rerunWith),
                ),
              );
            },
          ),
        ]),
      ),
    );
  }

  int _count(RowStatus st) => widget.report.sheets.fold(0, (a, s) => a + s.count(st));

  /// تعليمات المستخدم (ملاحظاته بكلامه) بعد ما فهمها الذكاء.
  CheckInstructions? _ins;
  String _insText = '';

  @override
  void initState() {
    super.initState();
    // آخر ملاحظات كتبتها تنعرض جاهزة للتعديل
    SharedPreferences.getInstance().then((p) {
      final t = p.getString('checker_notes');
      if (t != null && mounted) _insText = t;
    }).catchError((_) {});
  }

  /// عينة من المرجع والملفات (العناوين + أول صفوف + بعض الاختلافات) حتى الذكاء يفهم المحتوى.
  String _sample() {
    final b = StringBuffer();
    final rep = widget.report;
    final refs = rep.sheets.isEmpty ? <RefRecord>[] : [for (final s in rep.sheets) for (final r in s.rows) if (r.refRecord != null) r.refRecord!];
    if (refs.isNotEmpty) {
      b.writeln('المرجع (أمثلة):');
      for (final r in refs.take(4)) {
        b.writeln('  ${r.values.entries.where((e) => e.value.trim().isNotEmpty).take(10).map((e) => '${_fieldNames[e.key] ?? fieldLabel(e.key)}: ${e.value}').join(' | ')}');
      }
    }
    for (final s in rep.sheets.take(6)) {
      b.writeln('ملف "${s.file.name}" ورقة "${s.sheet.name}": الأعمدة ${s.sheet.frame.headers.where((h) => h.isNotEmpty).join('، ')}');
      var n = 0;
      for (final r in s.rows) {
        for (final d in r.diffs) {
          if (n++ >= 5) break;
          b.writeln('  اختلاف ${d.label}: في الملف "${d.target}" / في المرجع "${d.reference}"${d.spellingOnly ? ' (كتابة فقط)' : ''}');
        }
      }
    }
    final t = b.toString();
    return t.length > 5000 ? t.substring(0, 5000) : t;
  }

  Future<void> _command() async {
    final ai = GroqClient();
    if (!ai.hasKey) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('التعليمات النصية تحتاج مفتاح ذكاء (Gemini أو Groq)')));
      return;
    }
    final c = TextEditingController(text: _insText);
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ملاحظاتك وتعليماتك للتدقيق'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
              'اكتب بكلامك ما الذي تريد تصحيحه وما الذي تتركه، وبأي شروط. مثلاً:\n'
              '• لا تغيّر الأسماء إذا كان الفرق لقباً فقط\n'
              '• المحافظة: املأ الفارغ فقط\n'
              '• لا تلمس المنصب في ملف الجرد\n'
              '• صحّح الرتب، وظلّل الأسماء المختلفة دون تغييرها',
              style: TextStyle(fontSize: 13, height: 1.6),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('ins_text'),
              controller: c,
              maxLines: 6,
              minLines: 3,
              decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'اكتب ملاحظاتك هنا...'),
            ),
          ]),
        ),
        actions: [
          if (_ins != null)
            TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('إلغاء التعليمات')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('افهم التعليمات')),
        ],
      ),
    );
    if (text == null || !mounted) return;
    if (text.trim().isEmpty) {
      setState(() {
        _ins = null;
        _insText = '';
      });
      return;
    }
    final rep = widget.report;
    final ins = await runWithProgress(
      context,
      'جارٍ فهم التعليمات...',
      () => parseCheckInstructions(
        ai,
        text,
        fields: _fields.toList(),
        files: {for (final s in rep.sheets) s.file.name}.toList(),
        sheets: {for (final s in rep.sheets) s.sheet.name}.toList(),
        names: _fieldNames,
        sample: _sample(),
      ),
    );
    if (ins == null || !mounted) return;
    // نعرض شنو فهم، وكم خلية تتأثر، قبل الاعتماد
    final fields = ins.fields ?? _chosen;
    int countWith(CheckInstructions? x) => buildCorrections(
          rep,
          fields: fields,
          includeSpelling: ins.spelling ?? _spelling,
          includeConflicts: ins.conflicts ?? _conflicts,
          includeDoubtful: _doubtful,
          allow: x?.allow,
          excluded: _excluded,
          forced: _forced,
        ).values.fold(0, (a, l) => a + l.length);
    final withRules = countWith(ins), without = countWith(null);
    String lbl(String f) => _fieldNames[f] ?? fieldLabel(f);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('هذا ما فهمته من تعليماتك'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (ins.fields != null) Text('• الحقول التي تُصحَّح: ${ins.fields!.map(lbl).join('، ')}'),
              if (ins.spelling != null) Text(ins.spelling! ? '• تصحيح الكتابة حسب المرجع: نعم' : '• تصحيح الكتابة حسب المرجع: لا'),
              if (ins.conflicts != null) Text(ins.conflicts! ? '• يشمل الحالات البرتقالية: نعم' : '• يشمل الحالات البرتقالية: لا'),
              if (ins.mode != null) Text('• الطريقة: ${const ['صحّح وظلّل', 'صحّح دون تظليل', 'ظلّل فقط دون تصحيح'][ins.mode!]}'),
              for (final r in ins.rules)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('${r.skip ? '⛔ اترك' : '✅ صحّح'}: ${r.explain.isNotEmpty ? r.explain : (r.fields.isEmpty ? 'كل الحقول' : r.fields.map(lbl).join('، '))}'),
                ),
              if (ins.isEmpty) const Text('لم أستخرج أي قاعدة قابلة للتطبيق.'),
              if (ins.unclear.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('⚠️ لم أفهم: ${ins.unclear}', style: const TextStyle(color: Colors.orange)),
                ),
              const Divider(),
              Text('ستتغيّر ${counted(withRules, 'خلية')} (بدون التعليمات: $without).', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('عدّل التعليمات')),
          FilledButton(onPressed: ins.isEmpty ? null : () => Navigator.pop(ctx, true), child: const Text('اعتمد')),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      _insText = text;
      return _command();
    }
    setState(() {
      _ins = ins;
      _insText = text;
      if (ins.fields != null) {
        _chosen
          ..clear()
          ..addAll(ins.fields!);
      }
      if (ins.spelling != null) _spelling = ins.spelling!;
      if (ins.conflicts != null) _conflicts = ins.conflicts!;
      if (ins.mode != null) _mode = ins.mode!;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('checker_notes', text);
    } catch (_) {}
  }

  Future<void> _apply() async {
    final edits = buildCorrections(
      widget.report,
      fields: _chosen,
      includeSpelling: _spelling,
      includeConflicts: _conflicts,
      markOnly: _mode == 2,
      includeDoubtful: _doubtful,
      includeFileMore: _fileMore,
      allow: _ins?.allow,
      excluded: _excluded,
      forced: _forced,
    );
    if (edits.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد ما يُصحَّح بالاختيارات الحالية')));
      return;
    }
    final total = edits.values.fold<int>(0, (a, l) => a + l.length);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_mode == 2 ? 'تأكيد التظليل' : 'تأكيد التصحيح'),
        content: Text(switch (_mode) {
          2 => 'ستُظلَّل ${counted(total, 'خلية', adj: 'مختلف')} بالأصفر في ${counted(edits.length, 'ملف', gen: true)}، دون تغيير قيمها.\n'
              'تُنشأ نسخ جديدة، والأصلية لا تتغير.',
          1 => 'ستتغير ${counted(total, 'خلية')} في ${counted(edits.length, 'ملف', gen: true)}، دون تظليل.\n'
              'تُنشأ نسخ جديدة، والأصلية لا تتغير.',
          _ => 'ستتغير ${counted(total, 'خلية')} في ${counted(edits.length, 'ملف', gen: true)}.\n'
              'تُنشأ نسخ جديدة مظللة بالأصفر، والأصلية لا تتغير.',
        }),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('طبّق')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final suffix = _mode == 2 ? 'مظلل' : 'مصحح';
    final highlight = _mode != 1;
    final out = await runWithProgress(context, _mode == 2 ? 'جارٍ التظليل...' : 'جارٍ التصحيح...', () async {
      return [
        for (final e in edits.entries)
          if (e.key.kind != SourceKind.image)
            // كل ملف يتصحح بخيط منفصل (الشاشة ما توكف بالملفات الكبيرة)
            if (await applyInBackground(e.key, e.value, highlight) case final bytes)
              ('${baseName(e.key.name)} ($suffix).${outputExtension(e.key, bytes)}', bytes),
      ];
    });
    if (out != null && mounted) {
      await deliverOutputs(
        context,
        out,
        title: _mode == 2 ? 'اكتمل التظليل ✅' : 'اكتمل التصحيح ✅',
        op: '${_mode == 2 ? 'تظليل' : 'تصحيح'} ${counted(edits.length, 'ملف')} من المرجع (${counted(total, 'خلية')})',
        changes: [
          for (final e in edits.entries)
            if (e.key.kind != SourceKind.image) ...describeEdits(e.key, e.value),
        ],
      );
    }
  }

  Future<void> _exportReport() async {
    final rows = <List<String>>[
      ['الملف', 'الجدول', 'الصف', 'الحالة', 'المفتاح', 'الحقل', 'القيمة في الملف', 'القيمة في المرجع', 'ملاحظة'],
    ];
    for (final s in widget.report.sheets) {
      for (final r in s.rows) {
        if (r.diffs.isEmpty) {
          rows.add([s.file.name, s.sheet.name, '${r.row + 1}', statusLabel(r.status), r.key, '', '', '', r.note]);
        }
        for (final d in r.diffs) {
          rows.add([
            s.file.name, s.sheet.name, '${r.row + 1}', statusLabel(r.status), r.key, d.label, d.target, d.reference,
            d.fileMore ? 'الملف أكمل من المرجع' : (d.spellingOnly ? 'كتابة فقط' : r.note),
          ]);
        }
      }
    }
    final missing = <List<String>>[
      ['المصدر', 'البيانات'],
      for (final r in widget.report.refNotFound)
        [r.source, r.values.entries.map((e) => '${fieldLabel(e.key)}: ${e.value}').join(' | ')],
    ];
    final x = buildXlsx([('نتائج التدقيق', rows), ('في المرجع فقط', missing)], grid: true);
    await deliverOutputs(context, [('تقرير التدقيق.xlsx', x)], title: 'التقرير جاهز ✅');
  }

  @override
  Widget build(BuildContext context) {
    final rep = widget.report;
    final skipped = rep.sheets.where((s) => s.keyField.isEmpty).toList();
    final visible = rep.sheets.where((s) => s.keyField.isNotEmpty).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('نتائج التدقيق'),
        actions: [
          if (_fields.isNotEmpty)
            IconButton(
              key: const Key('preview_open_bar'),
              tooltip: 'اعرض الملف وراجع التصحيحات',
              icon: const Icon(Icons.table_view_rounded),
              onPressed: _preview,
            ),
          IconButton(tooltip: 'تقرير إكسل', icon: const Icon(Icons.summarize_rounded), onPressed: _exportReport),
        ],
      ),
      // القائمة تنبني بالتدريج (ListView.builder): آلاف الصفوف ما تثقّل الشاشة
      body: Builder(builder: (context) {
        final items = <Widget Function()>[
          () => Wrap(spacing: 6, runSpacing: 6, children: [
            // ضغطة على أي دائرة: قائمة أسمائهم (طلب عباس)، والقائمة تحت تتصفّى عليهم
            for (final st in RowStatus.values)
              FilterChip(
                key: Key('checker_status_${st.name}'),
                avatar: CircleAvatar(backgroundColor: statusColor(st), radius: 7),
                label: Text('${statusLabel(st)} (${_count(st)})'),
                selected: _filter == st,
                onSelected: (v) {
                  setState(() => _filter = v ? st : null);
                  if (v && _count(st) > 0) _showNames(st);
                },
              ),
            ActionChip(
              key: const Key('checker_status_refonly'),
              label: Text('في المرجع فقط: ${rep.refNotFound.length} من ${rep.refCount}'),
              onPressed: rep.refNotFound.isEmpty ? null : () => _showNames(null),
            ),
          ]),
          if (_compositeKey != null && widget.rerunWith != null) () => _compositeBanner(context),
          if (skipped.isNotEmpty)
            () => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'لم تُدقَّق (لا يوجد فيها عمود رقم إحصائي أو اسم أو غيره مشترك مع المرجع):\n'
                '${skipped.map((s) => '• ${s.file.name} / ${s.sheet.name}').join('\n')}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          for (final s in visible) ...[
            () => Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
              child: Text('${prettyName(s.file.name)} • ${s.sheet.name}  (المطابقة على: ${keyLabel(s.keyField)})',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final r in s.rows)
              if (_filter == null || r.status == _filter) () => _RowCard(key: ValueKey('${sheetId(s.file, s.sheet)}#${r.row}'), row: r, sheet: s),
          ],
          if (rep.refNotFound.isNotEmpty && (_filter == null)) ...[
            () => const Padding(
              padding: EdgeInsets.fromLTRB(4, 16, 4, 4),
              child: Text('موجودون في المرجع فقط (لم يُعثر عليهم في الملفات)', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final r in rep.refNotFound.take(300))
              () => ListTile(
                dense: true,
                leading: const Icon(Icons.person_search_rounded),
                title: Text(r.values['name'] ?? r.values.values.first),
                subtitle: Text(r.source),
              ),
          ],
          () => const SizedBox(height: 120),
        ];
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: items.length,
          itemBuilder: (_, i) => items[i](),
        );
      }),
      bottomNavigationBar: _fields.isEmpty
          ? SafeArea(
              child: Card(
                margin: const EdgeInsets.all(8),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    _count(RowStatus.match) > 0 && _count(RowStatus.missing) == 0
                        ? 'كل شيء مطابق للمرجع ✅ لا يوجد ما يُصحَّح'
                        : 'لا توجد فروقات في الحقول لتُطبَّق من المرجع. يعمل التصحيح على الأشخاص الموجودين في المرجع ولديهم اختلاف (الأصفر)',
                    style: const TextStyle(height: 1.5),
                  ),
                ),
              ),
            )
          : SafeArea(
              child: ConstrainedBox(
                // بالهاتف اللوحة ما تاخذ أكثر من نص الشاشة وتنسحب، حتى الأزرار ما تنكص
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.55),
                child: Card(
                margin: const EdgeInsets.all(8),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(10),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text('ماذا تريد أن تأخذ من المرجع وتطبّقه على الملفات؟',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final f in _fields)
                        FilterChip(
                          label: Text(_chipText(f)),
                          selected: _chosen.contains(f),
                          onSelected: (v) => setState(() => v ? _chosen.add(f) : _chosen.remove(f)),
                        ),
                    ]),
                    // اختلافات ما تنطبق لأن حقلها مو مؤشر «يُصحَّح» بإعداد ملفها (مثل الرقم الإحصائي): نوضّح ليش العدد أقل
                    if (_blockedHint() case final hint?)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(hint,
                            key: const Key('checker_blocked_hint'),
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.tertiary)),
                      ),
                    Row(children: [
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _spelling,
                          onChanged: (v) => setState(() => _spelling = v ?? true),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('صحّح الكتابة حسب المرجع'),
                        ),
                      ),
                      Expanded(
                        child: CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _conflicts,
                          onChanged: (v) => setState(() => _conflicts = v ?? false),
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('بما فيها الحالات البرتقالية'),
                        ),
                      ),
                    ]),
                    if (_ins != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InputChip(
                          key: const Key('ins_chip'),
                          avatar: const Icon(Icons.rule_rounded, size: 18),
                          label: Text('تعليماتك مفعّلة (${_ins!.rules.length} قاعدة) — اضغط للتعديل'),
                          onPressed: _command,
                          onDeleted: () => setState(() => _ins = null),
                        ),
                      ),
                    if (_moreCount > 0)
                      CheckboxListTile(
                        key: const Key('file_more'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _fileMore,
                        onChanged: (v) => setState(() => _fileMore = v ?? false),
                        title: Text('بما فيها ما هو في الملف أكمل من المرجع ($_moreCount)'),
                        subtitle: const Text('مثلاً اسم الأم ثلاثي في الملف وثنائي في المرجع: إذا أشّرت عليه يُختصر مثل المرجع'),
                      ),
                    if (_doubtCount > 0)
                      CheckboxListTile(
                        key: const Key('doubtful'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _doubtful,
                        onChanged: (v) => setState(() => _doubtful = v ?? false),
                        title: Text('بما فيها القراءات المشكوك فيها من صور المرجع ($_doubtCount)'),
                        subtitle: const Text('فرق حرف أو حرفين قد يكون خطأ في قراءة الصورة وليس في ملفك؛ راجعها قبل تفعيلها'),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Wrap(spacing: 6, runSpacing: 4, children: [
                        for (final (i, t) in const [(0, 'صحّح وظلّل'), (1, 'صحّح دون تظليل'), (2, 'ظلّل فقط دون تصحيح')])
                          ChoiceChip(
                            key: Key('apply_mode_$i'),
                            label: Text(t),
                            selected: _mode == i,
                            onSelected: (_) => setState(() => _mode = i),
                          ),
                      ]),
                    ),
                    if (_excluded.isNotEmpty || _forced.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(children: [
                          Expanded(
                            child: Text(
                              'من المعاينة: ${_excluded.isEmpty ? '' : 'ألغيت ${counted(_excluded.length, 'خلية')}'}'
                              '${_excluded.isNotEmpty && _forced.isNotEmpty ? ' • ' : ''}'
                              '${_forced.isEmpty ? '' : 'أضفت ${counted(_forced.length, 'خلية')}'}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _excluded.clear();
                              _forced.clear();
                            }),
                            child: const Text('أرجِعها'),
                          ),
                        ]),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: OutlinedButton.icon(
                        key: const Key('preview_open'),
                        icon: const Icon(Icons.table_view_rounded),
                        label: Text('اعرض الملف وراجع التصحيحات (${counted(_appliedIds().length, 'خلية')})'),
                        onPressed: _preview,
                      ),
                    ),
                    Row(children: [
                      IconButton.filledTonal(
                        tooltip: 'ملاحظاتك وتعليماتك',
                        icon: Icon(_ins == null ? Icons.edit_note_rounded : Icons.rule_rounded),
                        onPressed: _command,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          icon: const Icon(Icons.done_all_rounded),
                          label: Text(_mode == 2 ? 'ظلّل الاختلافات' : 'طبّق التصحيحات'),
                          onPressed: _chosen.isEmpty && _forced.isEmpty ? null : _apply,
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
              ),
            ),
    );
  }
}

class _RowCard extends StatelessWidget {
  const _RowCard({super.key, required this.row, required this.sheet});
  final RowResult row;
  final SheetResult sheet;

  @override
  Widget build(BuildContext context) {
    final values = sheet.sheet.rows[row.row];
    final nameCol = sheet.sheet.frame.col('name');
    final name = nameCol >= 0 && nameCol < values.length ? values[nameCol] : '';
    final color = statusColor(row.status);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: color, width: 1.4),
      ),
      child: ExpansionTile(
        leading: CircleAvatar(backgroundColor: color, radius: 8),
        title: Text(name.isEmpty ? row.key : name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('صف ${row.row + 1} • ${statusLabel(row.status)}'
            '${row.diffs.where((d) => !d.spellingOnly && !d.fileMore).isEmpty ? '' : ' • ${row.diffs.where((d) => !d.spellingOnly && !d.fileMore).length} اختلاف'}'
            '${row.note.isEmpty ? '' : ' • ${row.note}'}'),
        children: [
          if (row.diffs.isEmpty)
            const Padding(padding: EdgeInsets.all(12), child: Text('لا توجد اختلافات')),
          for (final d in row.diffs)
            ListTile(
              dense: true,
              title: Text(d.label +
                  (d.fileMore
                      ? ' (الملف أكمل من المرجع، لا يُصحَّح)'
                      : d.spellingOnly
                          ? ' (كتابة فقط)'
                          : (d.doubtful ? ' (قراءة مشكوك فيها من الصورة)' : ''))),
              subtitle: Text.rich(TextSpan(children: [
                const TextSpan(text: 'في الملف: '),
                TextSpan(text: d.target.isEmpty ? '(فارغ)' : d.target, style: const TextStyle(color: Color(0xFFDC2626))),
                const TextSpan(text: '\nفي المرجع: '),
                TextSpan(text: d.reference, style: const TextStyle(color: Color(0xFF16A34A))),
              ])),
            ),
          if (row.refRecord != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('المصدر: ${row.refRecord!.source}', style: Theme.of(context).textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}


// ======================= إعداد التدقيق =======================
/// الحقل مع اسمه المعروض.

class CheckSetupScreen extends StatefulWidget {
  const CheckSetupScreen({super.key, required this.refs, required this.targets, this.initialKey});
  final List<TableFile> refs, targets;
  final String? initialKey;
  @override
  State<CheckSetupScreen> createState() => _CheckSetupScreenState();
}

/// جدول (ورقة أو جزء منها) من ملف.
class _Tbl {
  _Tbl(this.file, this.sheet) : id = sheetId(file, sheet);
  final TableFile file;
  final TableSheet sheet;
  final String id;
  late final int count = dataRowCount(sheet);
}

/// يفتح الجدول كامل حتى تشوفه قبل التدقيق.
void showFullTable(BuildContext context, String title, TableSheet s) {
  final fr = s.frame;
  final known = <String>[
    for (var i = 0; i < fr.fields.length; i++)
      if (fr.fields[i].isNotEmpty && fr.fields[i] != 'seq') fr.labels[i],
  ];
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Text(
              fr.headerRow < 0
                  ? 'لم نجد صف عناوين في هذا الجدول'
                  : '${counted(dataRowCount(s), 'صف')} • الحقول: ${known.join('، ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(child: DataTableView(rows: s.rows)),
        ]),
      ),
    ),
  );
}

class _CheckSetupScreenState extends State<CheckSetupScreen> {
  late final List<_Tbl> _refTables = [
    for (final f in widget.refs)
      for (final s in f.sheets.expand(sheetBlocks))
        if (!s.hidden) _Tbl(f, s),
  ];
  late final List<_Tbl> _targetTables = [
    for (final f in widget.targets)
      for (final s in f.sheets.expand(sheetBlocks))
        if (!s.hidden) _Tbl(f, s),
  ];

  /// جداول المرجع المعتمدة.
  late final Set<String> _sheets = {for (final t in _refTables) if (t.sheet.frame.headerRow >= 0) t.id};

  /// جداول الملفات الي تتدقق.
  late final Set<String> _targets = {for (final t in _targetTables) if (t.sheet.frame.headerRow >= 0) t.id};

  /// جدول الملف ← جدول المرجع (null = كل المرجع).
  late final Map<String, String?> _pairs = {for (final t in _targetTables) t.id: _autoPair(t)};

  final _map = <String, String>{}; // عمود الملف ← حقل المرجع
  final _keys = <String>[];

  /// حقول التصحيح لكل ملف (اسم الملف). null = الافتراضي (كل المشترك عدا حقل المطابقة).
  final _fileFields = <String, Set<String>>{};

  /// اسم الجدول بدون "- الوجبة الأولى" وبدون رموز، حتى "ضباط" = "الضباط".
  static String _base(String n) {
    var k = compareKey(n.split(' - ').first);
    if (k.startsWith('ال') && k.length > 3) k = k.substring(2);
    return k;
  }

  /// إذا جدول بالمرجع بنفس الاسم (ضباط ← ضباط) يترابطون تلقائياً.
  String? _autoPair(_Tbl t) {
    final same = _refTables.where((r) => r.sheet.frame.headerRow >= 0 && _base(r.sheet.name) == _base(t.sheet.name)).toList();
    return same.length == 1 ? same.first.id : null;
  }

  /// حقول المرجع (من الجداول المعتمدة) مع أسمائها، ويّا الحقول المجمّعة (عنوان مدموج).
  Map<String, String> get _refFields {
    final out = <String, String>{};
    for (final t in _refTables) {
      if (!_sheets.contains(t.id)) continue;
      final fr = t.sheet.frame;
      for (final g in fr.groups.keys) {
        final c = fr.groups[g]!.first;
        out.putIfAbsent(g, () => fr.headers[c].trim());
      }
      for (var i = 0; i < fr.fields.length; i++) {
        final id = fr.fields[i];
        if (id.isEmpty || id == 'seq') continue;
        // اسم العمود مثل ما مكتوب بالمرجع (التحصيل الدراسي، محافظة السكن…)
        out.putIfAbsent(id, () => fr.labels[i].trim().isEmpty ? fieldLabel(id) : fr.labels[i].trim());
      }
    }
    return out;
  }

  /// أعمدة جدول بالملف: (مفتاح الربط، الاسم، الحقل بعد الربط اليدوي).
  List<(String key, String header, String field)> _cols(_Tbl t) {
    final fr = t.sheet.frame;
    if (fr.headerRow < 0) return const [];
    return [
      for (var i = 0; i < fr.headers.length; i++)
        if (fr.headers[i].trim().isNotEmpty && fr.fields[i] != 'seq' && fr.fields[i].isNotEmpty)
          (compareKey(fr.headers[i]), fr.labels[i], _map[compareKey(fr.headers[i])] ?? fr.fields[i]),
    ];
  }

  /// الحقول المشتركة بين ملف (جداوله المختارة) والمرجع.
  List<String> _commonFor(TableFile f, Set<String> refIds) {
    final out = <String>[];
    for (final t in _targetTables) {
      if (t.file != f || !_targets.contains(t.id)) continue;
      for (final c in _cols(t)) {
        if (refIds.contains(c.$3) && !out.contains(c.$3)) out.add(c.$3);
      }
    }
    return out;
  }

  /// الحقول الي الورقة (مرجع الصور) تطلب تصحيحها.
  late final Set<String> _requested = {for (final r in widget.refs) ...r.requested};

  Set<String> _fieldsFor(TableFile f, List<String> common) {
    final chosen = _fileFields[f.name];
    if (chosen != null) return chosen;
    // إذا الورقة تطلب تصحيح حقول معينة، هي الي تنأشر أول مرة
    final asked = {for (final c in common) if (_requested.contains(c)) c};
    if (asked.isNotEmpty) return asked;
    return {for (final c in common) if (!_keys.contains(c)) c};
  }

  @override
  void initState() {
    super.initState();
    final refIds = _refFields.keys.toSet();
    final common = {for (final f in widget.targets) ..._commonFor(f, refIds)};
    if (widget.initialKey != null && common.contains(widget.initialKey)) {
      _keys.add(widget.initialKey!);
    } else {
      final k = keyPriority.where(common.contains).firstOrNull;
      if (k != null) _keys.add(k);
    }
  }

  @override
  Widget build(BuildContext context) {
    final refFields = _refFields;
    final refIds = refFields.keys.toSet();
    String labelOf(String id) => refFields[id] ?? fieldLabel(id);
    final commonAll = <String>[
      for (final f in widget.targets)
        for (final c in _commonFor(f, refIds)) c,
    ].toSet().toList();
    _keys.removeWhere((k) => !commonAll.contains(k));
    final theme = Theme.of(context);
    final unmatched = <String, (String, String)>{};
    for (final t in _targetTables) {
      if (!_targets.contains(t.id)) continue;
      for (final c in _cols(t)) {
        if (!refIds.contains(c.$3)) unmatched.putIfAbsent(c.$1, () => (c.$1, c.$2));
      }
    }
    final perFile = {
      for (final f in widget.targets) f.name: _fieldsFor(f, _commonFor(f, refIds)),
    };
    final anyField = perFile.values.any((s) => s.isNotEmpty);

    Widget section(String title, String hint, List<Widget> children) => Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(hint, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              ...children,
            ]),
          ),
        );

    Widget tableTile(_Tbl t, {required bool on, required ValueChanged<bool>? onChanged, Widget? extra}) {
      final fr = t.sheet.frame;
      final names = [
        for (var i = 0; i < fr.fields.length; i++)
          if (fr.fields[i].isNotEmpty && fr.fields[i] != 'seq') fr.labels[i],
      ];
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Checkbox(value: on, onChanged: onChanged == null ? null : (v) => onChanged(v == true)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.sheet.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  fr.headerRow < 0 ? 'لا يحتوي على جدول بعناوين' : '${counted(t.count, 'صف')} • ${names.join('، ')}',
                  style: theme.textTheme.bodySmall,
                ),
              ]),
            ),
            TextButton.icon(
              icon: const Icon(Icons.table_view_rounded, size: 18),
              label: const Text('عرض'),
              onPressed: () => showFullTable(context, '${prettyName(t.file.name)} • ${t.sheet.name}', t.sheet),
            ),
          ]),
          if (extra != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: extra),
        ]),
      );
    }

    final usedRefTables = [for (final t in _refTables) if (_sheets.contains(t.id)) t];

    return Scaffold(
      appBar: AppBar(title: const Text('إعداد التدقيق')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          section('١. المرجع (الصحيح)',
              'كل جداول المرجع وحقولها. إذا كان المرجع مقسوماً على أكثر من ملف، يأخذ كل شخص حقوله منها جميعاً (المطابقة على ${labelOf(_keys.firstOrNull ?? 'stat')})', [
            for (final f in widget.refs) ...[
              Text(prettyName(f.name), style: theme.textTheme.labelLarge),
              if (f.note.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(f.note, style: TextStyle(color: theme.colorScheme.primary, height: 1.5)),
                ),
              const SizedBox(height: 4),
              for (final t in _refTables.where((t) => t.file == f))
                tableTile(t,
                    on: _sheets.contains(t.id),
                    onChanged: t.sheet.frame.headerRow < 0
                        ? null
                        : (v) => setState(() => v ? _sheets.add(t.id) : _sheets.remove(t.id))),
            ],
            if (refFields.isNotEmpty)
              Text('حقول المرجع: ${refFields.values.join('، ')}', style: theme.textTheme.bodySmall),
          ]),
          section('٢. المطابقة على',
              'الحقل الذي يميّز الشخص في الملفين (الأفضل الرقم الإحصائي). إذا كان الرقم خاطئاً في الملف، يُبحث عن الشخص بالاسم الكامل', [
            if (commonAll.isEmpty)
              Text('لا توجد أعمدة مشتركة بين المرجع وملفاتك. اربط الأعمدة في الخطوة ٤.', style: TextStyle(color: theme.colorScheme.error)),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in commonAll)
                FilterChip(
                  label: Text(labelOf(c)),
                  selected: _keys.contains(c),
                  onSelected: (v) => setState(() => v ? _keys.add(c) : _keys.remove(c)),
                ),
            ]),
            if (_keys.length > 1)
              Text('يجب أن تتطابق كلها معاً: ${_keys.map(labelOf).join(' + ')}\n'
                  '⚠️ إذا اختلف أحدها، يظهر الشخص "غير موجود" ولا يُصحَّح.',
                  style: TextStyle(color: theme.colorScheme.error, height: 1.5)),
          ]),
          section('٣. الملفات وما يُصحَّح في كل ملف',
              'كل ملف بجداوله: اختر الجداول، وعلى أي جدول من المرجع يُدقَّق كل جدول، وأشّر على الحقول التي تُصحَّح في هذا الملف', [
            for (final f in widget.targets) ...[
              Builder(builder: (context) {
                final common = _commonFor(f, refIds);
                final chosen = perFile[f.name]!;
                return Card(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(prettyName(f.name), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      for (final t in _targetTables.where((t) => t.file == f))
                        tableTile(
                          t,
                          on: _targets.contains(t.id),
                          onChanged: t.sheet.frame.headerRow < 0
                              ? null
                              : (v) => setState(() => v ? _targets.add(t.id) : _targets.remove(t.id)),
                          extra: t.sheet.frame.headerRow < 0 || usedRefTables.length < 2
                              ? null
                              : Row(children: [
                                  Text('يُدقَّق على: ', style: theme.textTheme.bodySmall),
                                  Expanded(
                                    child: DropdownButton<String?>(
                                      isExpanded: true,
                                      value: usedRefTables.any((r) => r.id == _pairs[t.id]) ? _pairs[t.id] : null,
                                      items: [
                                        const DropdownMenuItem(value: null, child: Text('كل المرجع')),
                                        for (final r in usedRefTables)
                                          DropdownMenuItem(value: r.id, child: Text('${prettyName(r.file.name)} • ${r.sheet.name}', overflow: TextOverflow.ellipsis)),
                                      ],
                                      onChanged: (v) => setState(() => _pairs[t.id] = v),
                                    ),
                                  ),
                                ]),
                        ),
                      const SizedBox(height: 4),
                      Text('ما يُصحَّح في هذا الملف:', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 4),
                      if (common.isEmpty)
                        Text('لا توجد حقول مشتركة مع المرجع.', style: TextStyle(color: theme.colorScheme.error)),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final c in common)
                          FilterChip(
                            label: Text(labelOf(c)),
                            selected: chosen.contains(c),
                            onSelected: (v) => setState(() {
                              final n = {...chosen};
                              v ? n.add(c) : n.remove(c);
                              _fileFields[f.name] = n;
                            }),
                          ),
                      ]),
                      if (chosen.any(_keys.contains))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                              '${chosen.where(_keys.contains).map(labelOf).join('، ')}: يُصحَّح فقط لمن عُثر عليه بالاسم الكامل مطابقاً حرفياً ووحيداً في المرجع',
                              style: theme.textTheme.bodySmall),
                        ),
                    ]),
                  ),
                );
              }),
            ],
          ]),
          if (unmatched.isNotEmpty)
            section('٤. ربط الأعمدة (اختياري)', 'أعمدة في ملفاتك لم نجد مثلها في المرجع. إذا كانت المعلومة نفسها باسم آخر فاربطها', [
              for (final c in unmatched.values)
                Row(children: [
                  Expanded(child: Text(c.$2)),
                  const Icon(Icons.arrow_back_rounded, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: DropdownButton<String?>(
                      isExpanded: true,
                      value: _map[c.$1],
                      hint: const Text('بدون ربط'),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('بدون ربط')),
                        for (final e in refFields.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => setState(() => v == null ? _map.remove(c.$1) : _map[c.$1] = v),
                    ),
                  ),
                ]),
            ]),
          const SizedBox(height: 80),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_sheets.isEmpty || _keys.isEmpty || _targets.isEmpty || !anyField)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _sheets.isEmpty
                      ? 'اختر جدولاً واحداً على الأقل من المرجع (الخطوة ١)'
                      : _keys.isEmpty
                          ? 'اختر حقل المطابقة في الخطوة ٢ (مثلاً الرقم الإحصائي)'
                          : _targets.isEmpty
                              ? 'اختر جدولاً واحداً على الأقل من ملفاتك (الخطوة ٣)'
                              : 'أشّر على حقل واحد على الأقل ليُصحَّح (الخطوة ٣)',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w700),
                ),
              ),
            FilledButton.icon(
              key: const Key('check_run'),
              style: FilledButton.styleFrom(padding: const EdgeInsets.all(14), minimumSize: const Size.fromHeight(52)),
              icon: const Icon(Icons.fact_check_rounded),
              label: const Text('دقّق', style: TextStyle(fontSize: 18)),
              onPressed: _keys.isEmpty || _sheets.isEmpty || _targets.isEmpty || !anyField
                  ? null
                  : () => Navigator.pop(
                        context,
                        CheckOptions(
                          keyFields: [..._keys],
                          compareFields: {for (final v in perFile.values) ...v},
                          fileFields: {for (final e in perFile.entries) e.key: {...e.value}},
                          refSheets: {..._sheets},
                          columnMap: {..._map},
                          targetSheets: {..._targets},
                          sheetPairs: {
                            for (final e in _pairs.entries)
                              if (e.value != null && _sheets.contains(e.value)) e.key: {e.value!},
                          },
                        ),
                      ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ───────── الشغل الثقيل بخيط منفصل (Isolate) ─────────

CheckReport _checkJob((List<TableFile>, List<TableFile>, CheckOptions) a) => runCheck(a.$1, a.$2, options: a.$3);
Uint8List _applyJob((TableFile, List<CellEdit>, bool) a) => applyEdits(a.$1, a.$2, highlight: a.$3);

/// التدقيق بخيط منفصل حتى الشاشة تبقى تتحرك (آلاف الصفوف تاخذ ثواني).
Future<CheckReport> checkInBackground(List<TableFile> refs, List<TableFile> targets, CheckOptions opt) =>
    compute(_checkJob, (refs, targets, opt));

/// تطبيق التصحيحات على ملف بخيط منفصل.
Future<Uint8List> applyInBackground(TableFile f, List<CellEdit> edits, bool highlight) => compute(_applyJob, (f, edits, highlight));
