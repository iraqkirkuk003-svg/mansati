import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_mirror.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_sync.dart' show archiveZipPrefix;
import '../../core/cloud/backup_service.dart' show autoDriveKey;
import '../../core/cloud/drive_client.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart' show formatSize;
import '../../core/temp_files.dart' show dropSendFile;
import '../backup/backup_screen.dart';
import '../common/ui.dart';
import 'archive_auto_sync.dart';
import 'archive_ctx.dart';
import 'archive_sync_ui.dart';
import 'archive_transfer_ui.dart' show reviewMerge;
import 'archive_versions_screen.dart';

/// «النسخ والمزامنة»: قسم مستقل في الأرشفة يبيّن أين المشروع، وما في كل مكان وما ينقصه، وماذا يفعل المستخدم
/// (طلب عباس 1 يناير 2027). يرجع 'move_out' أو 'move_in' إذا اختار نقل المشروع (تنفذه شاشة الأرشيف).
class ProjectCopiesScreen extends StatefulWidget {
  const ProjectCopiesScreen({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<ProjectCopiesScreen> createState() => _ProjectCopiesScreenState();
}

/// ما في كل مكان. ✓ = موجود، ↻ = يُكتب هناك من جديد من البيانات، ✗ = لا.
const _where = [
  ('الوثائق وتعديلاتها', '✓✓✓✓'),
  ('صور الكتب والمرفقات', '✓✓✓✓'),
  ('السجلات والفهارس والواجهات', '✓✓↻✓'),
  ('النماذج وربط أعمدتها', '✓✓✓✓'),
  ('المرجع وما تعلّمه البرنامج', '✓✓✓✓'),
  ('سلة المحذوفات وسجل العمليات', '✓✓✓✓'),
  ('ملفات وضعتها أنت في المجلد', '✓✓✗✓'),
  ('نسخ الأيام الثلاثين الماضية', '✗✓✗✗'),
];

class _ProjectCopiesScreenState extends State<ProjectCopiesScreen> {
  ArchiveCtx get c => widget.ctx;
  ArchiveStore get s => c.store;
  String? _busy;
  MirrorStatus? _m;
  bool _deep = false;
  String? _email, _mirrorError, _driveError;
  bool _auto = false, _daily = false, _uploaded = false, _loadingDrive = false;
  DateTime? _last;
  (DateTime, String)? _outside;
  List<SyncPeer>? _peers;
  List<DriveFile>? _copies;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    await Future.wait([_loadMirror(), _loadState()]);
    if (_email != null) await _loadDrive();
  }

  Future<void> _loadMirror({bool deep = false}) async {
    try {
      var m = await c.mirror.status(deep: deep);
      // حُفظ شيء قبل ثوانٍ ولم يُنسخ بعد: يُنسخ الآن، فلا يظهر تنبيه إلا لما تعذّر نسخه فعلاً
      if (m.onlyCopy.isEmpty && !m.same) {
        await c.mirror.now();
        m = await c.mirror.status(deep: deep);
      }
      if (mounted) {
        setState(() {
          _m = m;
          _deep = deep;
          _mirrorError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _mirrorError = friendlyError(e));
    }
  }

  Future<void> _loadState() async {
    final p = await SharedPreferences.getInstance();
    final email = GoogleAccount.supported ? await GoogleAccount.instance.email() : null;
    final auto = await ArchiveAutoSync.enabled(), last = await ArchiveAutoSync.last(), up = await ArchiveAutoSync.uploaded(c), out = await lastOutsideCopy(c);
    if (!mounted) return;
    setState(() {
      _email = email;
      _auto = auto;
      _last = last;
      _uploaded = up;
      _outside = out;
      _daily = p.getBool(autoDriveKey) ?? false;
    });
  }

  Future<void> _loadDrive() async {
    if (_loadingDrive) return;
    setState(() => _loadingDrive = true);
    try {
      final peers = await ArchiveAutoSync.instance.peers(c), d = GoogleAccount.instance.drive(interactive: false), folder = await d.findFolder(archiveDriveFolder);
      final copies = folder == null ? <DriveFile>[] : (await d.list(folder)).where((x) => x.name.startsWith(archiveZipPrefix)).toList();
      if (!mounted) return;
      setState(() {
        _peers = peers;
        _copies = copies;
        _driveError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _driveError = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loadingDrive = false);
    }
  }

  Future<void> _do(String what, Future<String?> Function() f) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    String? msg;
    try {
      msg = await f();
    } catch (e) {
      msg = friendlyError(e);
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (msg != null) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 6)));
    }
    await _load();
  }

  Future<String?> _match() async {
    await c.mirror.now();
    return null;
  }

  Future<String?> _bringBack() async {
    final back = await c.mirror.repair();
    await c.commit(registers: s.folders);
    await c.mirror.now();
    return back.isEmpty ? 'لا يوجد ملف ناقص' : 'رجع إلى مجلد الجهاز: ${counted(back.length, 'ملف')}';
  }

  Future<void> _open(Widget w) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => w));
    await _load();
  }

  static String _when(DateTime? d) {
    if (d == null) return 'لا يوجد';
    final n = DateTime.now().difference(d);
    if (n.inMinutes < 1) return 'الآن';
    if (n.inMinutes < 60) return 'قبل ${counted(n.inMinutes, 'دقيقة', gen: true)}';
    if (n.inHours < 24) return 'قبل ${counted(n.inHours, 'ساعة', gen: true)}';
    return '${d.year}/${d.month}/${d.day} (قبل ${counted(n.inDays, 'يوم', gen: true)})';
  }

  /// آخر نسخة كاملة خارج هذا الجهاز: ملف أو Drive أو جهاز آخر دمج آخر ما رُفع.
  DateTime? get _safeAt {
    final all = [
      _outside?.$1,
      _copies?.firstOrNull?.modified,
      for (final p in _peers ?? const <SyncPeer>[])
        if (p.me) p.file.modified,
    ].whereType<DateTime>();
    return all.isEmpty ? null : all.reduce((a, b) => b.isAfter(a) ? b : a);
  }

  /// ماذا يفعل المستخدم الآن، بالأهم أولاً. فارغة = كل شيء محفوظ.
  List<({IconData icon, String text, String? button, String key, VoidCallback? run})> get _todo {
    final m = _m, out = <({IconData icon, String text, String? button, String key, VoidCallback? run})>[];
    void add(IconData i, String t, String? b, String k, VoidCallback? f) => out.add((icon: i, text: t, button: b, key: k, run: f));
    if (m != null && m.onlyCopy.isNotEmpty) {
      add(Icons.restore_page_rounded, '${counted(m.onlyCopy.length, 'ملف')} مُسحت من مجلد الجهاز وما زالت في نسخة نيكسا.', 'أرجعها إلى المجلد', 'todo_back', () => _do('استعادة الملفات', _bringBack));
    }
    if (m != null && (m.notCopied.isNotEmpty || m.differ.isNotEmpty)) {
      add(Icons.sync_problem_rounded, '${counted(m.notCopied.length + m.differ.length, 'ملف')} لم تصل نسخة نيكسا بعد.', 'طابق الآن', 'todo_match', () => _do('المطابقة', _match));
    }
    if (_peers != null && _peers!.any((p) => !p.me && p.linked && !p.merged)) {
      add(Icons.download_rounded, 'في الجهاز الآخر عمل جديد لم يصل إلى هنا.', 'زامن الآن', 'todo_sync', _syncNow);
    }
    if (_peers != null && _peers!.any((p) => !p.linked)) add(Icons.link_rounded, 'جهاز آخر بحسابك عليه مشروع غير مربوط بهذا. إذا كان المشروع نفسه فاربطه من «الأجهزة الأخرى».', null, 'todo_link', null);
    final at = _safeAt;
    if (at == null || DateTime.now().difference(at).inDays >= 7) {
      add(
          Icons.shield_outlined,
          at == null
              ? 'مشروعك على هذا الجهاز فقط: إذا ضاع الجهاز أو تعطّل يضيع. احفظ نسخة خارجه.'
              : 'آخر نسخة خارج هذا الجهاز ${_when(at)}. احفظ نسخة جديدة.',
          _email != null ? 'ارفع إلى Drive' : 'احفظ نسخة',
          'todo_outside',
          () => _email != null ? _do('الرفع إلى Drive', () => uploadArchiveDrive(c)) : _do('حفظ نسخة', () => saveArchiveCopy(context, c)));
    } else if (_auto && !_uploaded) {
      add(Icons.upload_rounded, 'عملك الأخير لم يُرفع إلى الجهاز الآخر بعد (يُرفع وحده خلال دقائق).', 'زامن الآن', 'todo_up', _syncNow);
    }
    return out;
  }

  void _syncNow() => _do('المزامنة', () async => '${await ArchiveAutoSync.instance.syncNow()}');

  /// ما في الجهاز الآخر وليس هنا، وما يختلف. المربوط: مزامنة بعدها؛ وغير المربوط: يُدمج المحدد وحده بلا ربط.
  Future<String?> _compare(SyncPeer p) async {
    final zip = (await ArchiveAutoSync.fetch(c, p.file, all: true)).zip;
    try {
      if (!mounted) return null;
      final r = await reviewMerge(context, c, zip, p.name, linked: p.linked);
      if (r == null) return null;
      return p.linked ? '$r • ${await ArchiveAutoSync.instance.syncNow()}' : 'دمج من «${p.name}»: $r';
    } finally {
      await dropSendFile(zip);
    }
  }

  Future<void> _link(SyncPeer p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ربط المشروعين؟'),
        content: Text('المشروع على «${p.name}»${p.what.isEmpty ? '' : ' (${p.what})'} يُدمج بهذا المشروع، ويصيران مشروعاً واحداً يتزامن بين الجهازين.\n\nلا يُحذف شيء. لا تربطهما إذا كانا مشروعين مختلفين.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('copies_link_go'), onPressed: () => Navigator.pop(ctx, true), child: const Text('اربط وادمج')),
        ],
      ),
    );
    if (ok == true) await _do('الربط', () async => '${await ArchiveAutoSync.instance.link(c, p)}');
  }

  Widget _line(IconData i, String t, {Color? color, bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, size: 19, color: color ?? Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: TextStyle(height: 1.45, color: color, fontWeight: bold ? FontWeight.w700 : null))),
        ]),
      );

  Widget _btn(String key, IconData i, String t, VoidCallback f) =>
      OutlinedButton.icon(key: Key(key), icon: Icon(i, size: 18), label: Text(t), onPressed: _busy == null ? f : null);

  Widget _files(String title, List<String> l) => l.isEmpty
      ? const SizedBox.shrink()
      : ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('$title (${l.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          children: [
            for (final f in l.take(100)) Align(alignment: AlignmentDirectional.centerStart, child: Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(f, style: Theme.of(context).textTheme.bodySmall))),
            if (l.length > 100) Text('و${l.length - 100} غيرها'),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, m = _m, live = s.docs.where((d) => !d.isDeleted).toList();
    final wait = live.where((d) => d.status == DocStatus.pending).length, pages = live.fold<int>(0, (a, d) => a + d.pages.length), bin = s.docs.length - live.length;
    final todo = _todo, mobile = Platform.isAndroid;
    final peers = _peers ?? const <SyncPeer>[], mine = peers.where((p) => p.me).firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: const Text('النسخ والمزامنة'),
        actions: [IconButton(key: const Key('copies_refresh'), tooltip: 'تحديث', icon: const Icon(Icons.refresh_rounded), onPressed: _busy == null ? _load : null)],
        bottom: _busy == null ? null : const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            FormGroup(title: 'ماذا أفعل الآن؟', icon: Icons.checklist_rounded, children: [
              if (_busy != null) _line(Icons.hourglass_top_rounded, 'جارٍ: $_busy… لا تغلق البرنامج.', bold: true),
              if (m == null && _mirrorError == null) const LinearProgressIndicator(),
              if (m != null && todo.isEmpty) _line(Icons.verified_rounded, 'لا شيء. مشروعك محفوظ في مجلد الجهاز ونسخة نيكسا وخارج هذا الجهاز.', bold: true),
              for (final t in todo)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(t.icon, color: cs.error),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.text, key: Key(t.key), style: const TextStyle(fontWeight: FontWeight.w700, height: 1.45)),
                      if (t.button != null) Padding(padding: const EdgeInsets.only(top: 6), child: FilledButton(key: Key('${t.key}_go'), onPressed: _busy == null ? t.run : null, child: Text(t.button!))),
                    ]),
                  ),
                ]),
            ]),
            FormGroup(
              title: 'مجلد الجهاز (الأصل)',
              icon: Icons.folder_rounded,
              children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _line(Icons.place_rounded, s.root.path),
                  _line(Icons.description_rounded,
                      '${counted(s.years.length, 'سنة')}، ${counted(s.sections.length, 'قسم')}، ${counted(s.folders.length, 'إضبارة')}، ${counted(live.length, 'وثيقة')}${wait > 0 ? ' (منها $wait لم تُرحّل)' : ''}، ${counted(pages, 'صورة')}${bin > 0 ? '، وفي السلة $bin' : ''}'),
                  if (m != null) _line(Icons.sd_storage_rounded, '${counted(m.here, 'ملف')}، ${formatSize(m.hereBytes)}'),
                ]),
              ],
            ),
            FormGroup(
              title: 'نسخة نيكسا (على هذا الجهاز)',
              icon: Icons.copy_all_rounded,
              subtitle: 'تتحدّث وحدها بعد كل حفظ. وعند فتح الأرشيف يرجع منها أي ملف ضاع أو تلف في المجلد. إذا حُذف البرنامج تُحذف معه، ويبقى مجلد الجهاز.',
              children: [
                if (_mirrorError != null) _line(Icons.error_outline_rounded, _mirrorError!, color: cs.error),
                if (m != null)
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    KeyedSubtree(
                        key: const Key('copies_mirror_state'),
                        child: m.same
                            ? _line(Icons.verified_rounded, _deep ? 'مطابقة: قورن محتوى كل ملف.' : 'مطابقة لمجلد الجهاز.', bold: true)
                            : _line(Icons.warning_amber_rounded, 'غير مطابقة: التفاصيل أدناه.', color: cs.error, bold: true)),
                    _line(Icons.sd_storage_rounded, '${counted(m.copy, 'ملف')}، ${formatSize(m.copyBytes)}. آخر تحديث: ${_when(m.at)}'),
                    _line(Icons.calendar_month_rounded, m.days.isEmpty ? 'لا توجد نسخ يومية بعد' : 'نسخ يومية: ${counted(m.days.length, 'يوم')}، أقدمها ${m.days.last.year}/${m.days.last.month}/${m.days.last.day}'),
                    if (m.kept > 0) _line(Icons.delete_outline_rounded, 'ملفات محذوفة أو قديمة محفوظة 30 يوماً: ${m.kept} (${formatSize(m.keptBytes)})'),
                    _files('في المجلد ولم تُنسخ بعد', m.notCopied),
                    _files('مختلفة بين المكانين', m.differ),
                    _files('في نسخة نيكسا فقط', m.onlyCopy),
                  ]),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  _btn('copies_match', Icons.sync_rounded, 'طابق الآن', () => _do('المطابقة', _match)),
                  _btn('copies_deep', Icons.fact_check_rounded, 'افحص كل ملف', () async {
                    setState(() => _busy = 'فحص محتوى كل ملف');
                    await c.mirror.now();
                    await _loadMirror(deep: true);
                    if (mounted) setState(() => _busy = null);
                  }),
                  _btn('copies_versions', Icons.restore_rounded, 'النسخ اليومية', () => _open(ArchiveVersionsScreen(ctx: c))),
                ]),
              ],
            ),
            FormGroup(
              title: 'الأجهزة الأخرى (مزامنة عبر Google Drive)',
              icon: Icons.devices_rounded,
              subtitle: 'بحساب Google نفسه على كل الأجهزة، في أقسام مختلفة أو في القسم نفسه. ما يُضاف في أي جهاز يجتمع، وتعديل الكتاب نفسه للأحدث، وما تحذفه نهائياً على جهاز يذهب إلى السلة على الآخر.',
              children: [
                if (!GoogleAccount.supported)
                  _line(Icons.cloud_off_rounded, 'هذا الجهاز لا يدعم Google Drive.')
                else if (_email == null) ...[
                  _line(Icons.cloud_off_rounded, 'لم تسجّل الدخول بحساب Google على هذا الجهاز، فلا مزامنة.', bold: true),
                  Align(alignment: AlignmentDirectional.centerStart, child: _btn('copies_login', Icons.login_rounded, 'تسجيل الدخول', () => _open(const BackupScreen()))),
                ] else ...[
                  _line(Icons.account_circle_rounded, _email!),
                  SwitchListTile(
                    key: const Key('sync_auto'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('مزامنة تلقائية'),
                    subtitle: const Text('عملك يُرفع بعد ثوانٍ، وعمل الأجهزة الأخرى يصل خلال دقيقة والبرنامج مفتوح. شغّلها على كل الأجهزة.'),
                    value: _auto,
                    onChanged: _busy != null
                        ? null
                        : (v) async {
                            await ArchiveAutoSync.setEnabled(v);
                            v ? await ArchiveAutoSync.instance.start() : ArchiveAutoSync.instance.stop();
                            if (mounted) setState(() => _auto = v);
                          },
                  ),
                  _line(Icons.schedule_rounded, 'آخر مزامنة: ${_when(_last)}'),
                  if (_loadingDrive) const LinearProgressIndicator(),
                  if (_driveError != null) _line(Icons.wifi_off_rounded, 'تعذّرت قراءة Drive: $_driveError', color: cs.error),
                  if (_peers != null)
                    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _line(mine == null || !_uploaded ? Icons.upload_rounded : Icons.verified_rounded,
                          'هذا الجهاز: ${mine == null ? 'لم يُرفع منه شيء بعد' : 'رُفع ${_when(mine.file.modified)}${_uploaded ? '، وفيه آخر عملك' : '، وعندك عمل بعده لم يُرفع'}'}'),
                      for (final p in peers.where((p) => !p.me && p.linked))
                        Row(children: [
                          Expanded(
                            child: _line(p.merged ? Icons.verified_rounded : Icons.download_rounded,
                                '${p.name}: رفع ${_when(p.file.modified)}${p.what.isEmpty ? '' : ' (${p.what})'}. ${p.merged ? 'كل ما رفعه موجود هنا.' : 'فيه جديد لم يصل إلى هنا.'}',
                                bold: !p.merged),
                          ),
                          _btn('copies_diff_${p.device}', Icons.compare_arrows_rounded, 'الفروقات', () => _do('قراءة الفروقات', () => _compare(p))),
                        ]),
                      if (!peers.any((p) => !p.me)) _line(Icons.info_outline_rounded, 'لا يوجد جهاز آخر يزامن هذا المشروع بعد. افتح نيكسا على الجهاز الآخر بالحساب نفسه وشغّل المزامنة.'),
                      for (final p in peers.where((p) => !p.linked))
                        Row(children: [
                          Expanded(child: _line(Icons.link_off_rounded, '${p.name}: مشروع غير مربوط${p.what.isEmpty ? '' : ' (${p.what})'}، رفع ${_when(p.file.modified)}', color: cs.error)),
                          Column(mainAxisSize: MainAxisSize.min, children: [
                            _btn('copies_link_${p.device}', Icons.link_rounded, 'اربط', () => _link(p)),
                            const SizedBox(height: 6),
                            _btn('copies_diff_${p.device}', Icons.compare_arrows_rounded, 'الفروقات', () => _do('قراءة الفروقات', () => _compare(p))),
                          ]),
                        ]),
                    ]),
                  Align(alignment: AlignmentDirectional.centerStart, child: _btn('sync_now', Icons.sync_alt_rounded, 'زامن الآن', _syncNow)),
                ],
              ],
            ),
            FormGroup(
              title: 'النقل المباشر بين جهازين',
              icon: Icons.wifi_rounded,
              subtitle: 'بلا إنترنت: واي فاي، أو ملف على فلاش أو قرص. «الدمج» يضيف الناقص ويأخذ أحدث نسخة من كل وثيقة، وتبقى الأسماء والنماذج هنا كما هي، ولا يحذف شيئاً. «النقل» يأخذ المشروع كاملاً كما هو.',
              children: [
                Wrap(spacing: 8, runSpacing: 6, children: [
                  _btn('sync_lan_send', Icons.wifi_rounded, 'إرسال بالواي فاي', () => _do('الإرسال', () async {
                        await sendArchiveLan(context, c);
                        return null;
                      })),
                  _btn('sync_file_merge', Icons.merge_rounded, 'دمج حزمة (zip)', () => _do('الدمج', () => mergeArchiveFile(context, c))),
                  _btn('copies_move_out', Icons.move_up_rounded, 'نقل إلى جهاز جديد', () => Navigator.pop(context, 'move_out')),
                  _btn('copies_move_in', Icons.move_down_rounded, 'نقل من جهاز آخر', () => Navigator.pop(context, 'move_in')),
                ]),
              ],
            ),
            FormGroup(
              title: 'نسخ كاملة على Google Drive',
              icon: Icons.cloud_rounded,
              subtitle: 'كل نسخة تضم المشروع كله. تبقى آخر 10 نسخ.',
              children: [
                if (_email == null)
                  _line(Icons.cloud_off_rounded, 'سجّل الدخول بحساب Google لتستخدمه.')
                else ...[
                  _line(_daily ? Icons.event_available_rounded : Icons.event_busy_rounded, _daily ? 'النسخ اليومي التلقائي يعمل.' : 'النسخ اليومي التلقائي متوقف. شغّله من «النسخ الاحتياطي».', bold: !_daily),
                  if (_copies != null)
                    _copies!.isEmpty
                        ? _line(Icons.info_outline_rounded, 'لا توجد نسخة على Drive بعد.')
                        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            _line(Icons.inventory_2_rounded, '${counted(_copies!.length, 'نسخة')}. الأحدث: ${_when(_copies!.first.modified)}${_copies!.first.size == null ? '' : '، ${formatSize(_copies!.first.size!)}'}'),
                          ]),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    _btn('copies_drive_up', Icons.cloud_upload_rounded, 'ارفع نسخة الآن', () => _do('الرفع إلى Drive', () => uploadArchiveDrive(c))),
                    _btn('copies_drive_merge', Icons.cloud_download_rounded, 'دمج نسخة من Drive', () => _do('الدمج', () => mergeFromDrive(context, c))),
                    _btn('copies_backup', Icons.settings_rounded, 'النسخ الاحتياطي', () => _open(const BackupScreen())),
                  ]),
                ],
              ],
            ),
            FormGroup(
              title: 'MEGA أو فلاش أو قرص خارجي',
              icon: Icons.usb_rounded,
              subtitle: mobile
                  ? 'لا يوجد ربط تلقائي مع MEGA: «مشاركة إلى MEGA» تفتح قائمة التطبيقات، فاختر MEGA وتأكد من اكتمال الرفع.'
                  : 'لا يوجد ربط تلقائي مع MEGA: احفظ النسخة في مجلد MEGA على الحاسوب فيرفعها برنامجه.',
              children: [
                _line(_outside == null ? Icons.info_outline_rounded : Icons.inventory_2_rounded, _outside == null ? 'لم تُحفظ نسخة خارج هذا الجهاز بعد.' : 'آخر نسخة أخرجتها: ${_when(_outside!.$1)} (${_outside!.$2}).'),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  _btn('copies_save', Icons.save_alt_rounded, 'حفظ نسخة', () => _do('حفظ نسخة', () => saveArchiveCopy(context, c))),
                  if (mobile) _btn('copies_share', Icons.share_rounded, 'مشاركة إلى MEGA', () => _do('المشاركة', () => shareArchiveCopy(c))),
                ]),
              ],
            ),
            FormGroup(
              title: 'ماذا يوجد في كل مكان؟',
              icon: Icons.table_chart_rounded,
              children: [
                Table(
                  key: const Key('copies_table'),
                  border: TableBorder.all(color: cs.outlineVariant),
                  columnWidths: const {0: FlexColumnWidth(2.4)},
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(decoration: BoxDecoration(color: cs.primaryContainer), children: [
                      for (final h in ['', 'مجلد الجهاز', 'نسخة نيكسا', 'الجهاز الآخر', 'ملف أو Drive'])
                        Padding(padding: const EdgeInsets.all(5), child: Text(h, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: cs.onPrimaryContainer))),
                    ]),
                    for (final (t, w) in _where)
                      TableRow(children: [
                        Padding(padding: const EdgeInsets.all(6), child: Text(t, style: const TextStyle(fontSize: 13.5))),
                        for (final x in w.split(''))
                          Icon(x == '✓' ? Icons.check_rounded : (x == '✗' ? Icons.close_rounded : Icons.autorenew_rounded),
                              size: 20, color: x == '✗' ? cs.error : cs.primary, semanticLabel: x == '✓' ? 'موجود' : (x == '✗' ? 'غير موجود' : 'يُكتب من جديد')),
                      ]),
                  ],
                ),
                Row(children: [
                  Icon(Icons.autorenew_rounded, size: 18, color: cs.primary),
                  const SizedBox(width: 6),
                  const Expanded(child: Text('يكتبه الجهاز الآخر من جديد من الوثائق نفسها.')),
                ]),
                _line(Icons.edit_off_rounded, 'لا تعدّل السجل أو الفهرس بيدك في إكسل أو وورد: البرنامج يعيد كتابته من الوثائق فيضيع تعديلك. عدّل الوثيقة من البرنامج.', bold: true),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}
