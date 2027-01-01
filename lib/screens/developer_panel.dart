import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../app_state.dart';
import '../core/license/license.dart';
import '../core/ar_text.dart';
import '../features/common/ui.dart' show OnBar;
import '../features/common/danger.dart';
import '../core/license/section_rule.dart';
import 'device_sections_screen.dart';

/// دخول المطور (مخفي): إيميل وكلمة مرور حساب Firebase مالته. يرجع true إذا دخل.
Future<bool> showAdminLogin(BuildContext context, License license) async {
  final email = TextEditingController(), pass = TextEditingController();
  String? err;
  var busy = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('دخول المطور'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              key: const Key('admin_email'),
              controller: email,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'الإيميل')),
          const SizedBox(height: 12),
          TextField(
              key: const Key('admin_pass'),
              controller: pass,
              obscureText: true,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: 'كلمة المرور', errorText: err)),
        ]),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('admin_login'),
            onPressed: busy
                ? null
                : () async {
                    setD(() {
                      busy = true;
                      err = null;
                    });
                    final r = await license.adminLogin(email.text, pass.text);
                    if (!ctx.mounted) return;
                    if (r == null) {
                      Navigator.pop(ctx, true);
                    } else {
                      setD(() {
                        busy = false;
                        err = r;
                      });
                    }
                  },
            child: const Text('دخول'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

/// لوحة المطور: الأجهزة الي يشتغل عليها نيكسا (الأقسام الظاهرة، إيقاف، سماح، تسمية، حذف) وكلمة السر.
class DeveloperPanel extends StatefulWidget {
  const DeveloperPanel({super.key});

  @override
  State<DeveloperPanel> createState() => _DeveloperPanelState();
}

class _DeveloperPanelState extends State<DeveloperPanel> {
  List<LicensedDevice>? _devices;
  bool? _hasPass;
  SectionRule _newRule = const SectionRule.all();
  String? _error;
  bool _busy = false;

  License get _lic => AppScope.read(context).license!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await _lic.listDevices();
      final h = await _lic.hasPassword();
      final n = await _lic.newDeviceSections();
      if (!mounted) return;
      setState(() {
        _devices = d;
        _hasPass = h;
        _newRule = n;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      await f();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('لم يتم: ${friendlyError(e)}')));
      }
    }
  }

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(style: dangerFilled(ctx), onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
          ],
        ),
      ) ==
      true;

  Future<void> _password() async {
    final a = TextEditingController(), b = TextEditingController();
    var all = false;
    String? err;
    final r = await showDialog<(String, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(_hasPass == true ? 'تغيير كلمة السر' : 'تحديد كلمة السر'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                key: const Key('dev_pass1'),
                controller: a,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'كلمة السر الجديدة (8 أو أكثر)')),
            const SizedBox(height: 12),
            TextField(
                key: const Key('dev_pass2'),
                controller: b,
                obscureText: true,
                decoration: InputDecoration(labelText: 'أعد كتابتها', errorText: err)),
            if (_hasPass == true)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: all,
                onChanged: (v) => setD(() => all = v ?? false),
                title: const Text('اطلبها من كل الأجهزة العاملة'),
                subtitle: const Text('بدون هذا الخيار: تبقى الأجهزة العاملة، وتحتاج الأجهزة الجديدة إلى الكلمة الجديدة'),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('dev_pass_save'),
              onPressed: () {
                if (a.text.trim().length < 8) return setD(() => err = 'يجب أن تكون 8 أحرف أو أكثر');
                if (a.text.trim() != b.text.trim()) return setD(() => err = 'الكلمتان غير متطابقتين');
                Navigator.pop(ctx, (a.text, all));
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (r == null) return;
    await _run(() => _lic.setPassword(r.$1, requireAll: r.$2), r.$2 ? 'تغيّرت، وستطلبها كل الأجهزة' : 'حُفظت كلمة السر');
  }

  /// أقسام جهاز واحد (أو الأجهزة الجديدة إذا [d] فارغ).
  Future<void> _sections(LicensedDevice? d) async {
    final rule = await Navigator.push<SectionRule>(
        context, MaterialPageRoute(builder: (_) => DeviceSectionsScreen(name: d?.name ?? 'الأجهزة الجديدة', rule: d?.sections ?? _newRule, newDevices: d == null)));
    if (rule == null || !mounted) return;
    final state = AppScope.read(context);
    await _run(() => d == null ? _lic.setNewDeviceSections(rule) : _lic.setSections(d.id, rule),
        d == null ? 'حُفظ: كل جهاز جديد يبدأ بهذه الأقسام' : 'حُفظ، ويصل إلى «${d.name}» خلال دقائق من اتصاله بالإنترنت');
    state.licenseChanged();
  }

  String _ago(DateTime? t) {
    if (t == null) return '—';
    final d = DateTime.now().difference(t.toLocal());
    if (d.inMinutes < 2) return 'الآن';
    if (d.inHours < 1) return 'قبل ${counted(d.inMinutes, 'دقيقة', gen: true)}';
    if (d.inDays < 1) return 'قبل ${counted(d.inHours, 'ساعة', gen: true)}';
    return 'قبل ${counted(d.inDays, 'يوم', gen: true)}';
  }

  Widget _tile(LicensedDevice d) {
    final me = d.id == _lic.deviceId;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
       ListTile(
        leading: Icon(d.platform == 'android' ? Icons.phone_android_rounded : Icons.laptop_windows_rounded,
            color: d.blocked ? Theme.of(context).colorScheme.error : null),
        title: Text('${d.name}${me ? ' (هذا الجهاز)' : ''}'),
        subtitle: Text([
          if (d.model.isNotEmpty) d.model,
          'الإصدار ${d.version}',
          'آخر اتصال: ${_ago(d.lastSeen)}',
          if (d.blocked) '⛔ موقوف',
          if (d.loggedOut && !d.blocked) '🚪 مسجّل الخروج (يطلب كلمة السر)',
        ].join('\n')),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(tooltip: 'إجراءات الجهاز', 
          onSelected: (v) async {
            switch (v) {
              case 'rename':
                final c = TextEditingController(text: d.name);
                final n = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('اسم الجهاز'),
                    content: TextField(controller: c, autofocus: true),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('حفظ')),
                    ],
                  ),
                );
                if (n != null && n.trim().isNotEmpty) await _run(() => _lic.rename(d.id, n), 'تغيّر الاسم');
              case 'block':
                if (await _confirm('إيقاف ${d.name}؟', 'يتوقف نيكسا عليه بمجرد اتصاله بالإنترنت، ولا يعود حتى بكلمة السر إلا إذا سمحت له.', 'إيقاف')) {
                  await _run(() => _lic.setBlocked(d.id, true), 'أُوقف');
                }
              case 'allow':
                await _run(() => _lic.setBlocked(d.id, false), 'عاد مسموحاً');
              case 'logout':
                if (await _confirm('تسجيل خروج ${d.name}؟', 'بمجرد اتصاله بالإنترنت يطلب كلمة السر من جديد، ويبقى في القائمة.', 'تسجيل خروج')) {
                  await _run(() => _lic.logoutDevice(d.id), 'سُجّل خروجه');
                }
              case 'delete':
                if (await _confirm('حذف ${d.name}؟', 'يُزال من القائمة، وإذا عاد فسيحتاج إلى كلمة السر من جديد.', 'حذف')) {
                  await _run(() => _lic.deleteDevice(d.id), 'حُذف');
                }
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'rename', child: Text('تسمية')),
            if (!me && !d.loggedOut) PopupMenuItem(key: Key('dev_logout_${d.id}'), value: 'logout', child: const Text('تسجيل خروج')),
            if (!me && !d.blocked) const PopupMenuItem(value: 'block', child: Text('إيقاف')),
            if (d.blocked) const PopupMenuItem(value: 'allow', child: Text('سماح')),
            if (!me) const PopupMenuItem(value: 'delete', child: DangerText('حذف')),
          ],
        ),
       ),
       const Divider(height: 1),
       _sectionsRow(Key('dev_sections_${d.id}'), d.sections, () => _sections(d)),
      ]),
    );
  }

  Widget _sectionsRow(Key key, SectionRule r, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      key: key,
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          Icon(r.isAll ? Icons.visibility_rounded : Icons.tune_rounded, size: 20, color: cs.primary),
          const SizedBox(width: 12),
          Expanded(child: Text('الأقسام الظاهرة: ${ruleText(r)}', style: const TextStyle(fontWeight: FontWeight.w700))),
          Text('تغيير', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _devices;
    return Scaffold(
      appBar: AppBar(title: const Text('لوحة المطور'), actions: [
        OnBar(child: IconButton(tooltip: 'تحديث قائمة الأجهزة', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh_rounded))),
        PopupMenuButton<String>(tooltip: 'المزيد', 
          onSelected: (v) async {
            if (v == 'logout') {
              await _lic.adminLogout();
              if (!context.mounted) return;
              AppScope.read(context).licenseChanged();
              Navigator.pop(context);
            }
          },
          itemBuilder: (_) => const [PopupMenuItem(value: 'logout', child: Text('خروج المطور من هذا الجهاز'))],
        ),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(12), children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Card(child: ListTile(leading: const Icon(Icons.error_outline_rounded), title: Text(_error!))),
          Card(
            child: ListTile(
              key: const Key('dev_password'),
              leading: const Icon(Icons.password_rounded),
              title: Text(_hasPass == false ? 'حدّد كلمة السر (غير محددة بعد)' : 'تغيير كلمة السر'),
              subtitle: const Text('الكلمة التي تُطلب في أي جهاز جديد'),
              onTap: _busy ? null : _password,
            ),
          ),
          if (d != null) ...[
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const ListTile(leading: Icon(Icons.fiber_new_rounded), title: Text('الأجهزة الجديدة'), subtitle: Text('ما يظهر على أي جهاز بمجرد تفعيله لأول مرة، ثم تغيّره لكل جهاز وحده')),
                const Divider(height: 1),
                _sectionsRow(const Key('dev_sections_new'), _newRule, () => _sections(null)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: Text('الأجهزة (${d.length}) • الموقوفة ${d.where((x) => x.blocked).length}', style: Theme.of(context).textTheme.titleSmall),
            ),
            if (d.any((x) => x.id != _lic.deviceId))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('dev_logout_all'),
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('تسجيل خروج من كل الأجهزة'),
                  onPressed: _busy
                      ? null
                      : () async {
                          if (await _confirm('تسجيل خروج كل الأجهزة؟', 'كل جهاز (غير هذا) يطلب كلمة السر بمجرد اتصاله. ولا تتغيّر الكلمة.', 'تسجيل خروج')) {
                            await _run(() => _lic.logoutAll(), 'سُجّل خروج كل الأجهزة');
                          }
                        },
                ),
              ),
            for (final x in d) _tile(x),
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('يُضاف الجهاز الجديد تلقائياً بمجرد تفعيله بكلمة السر.', textAlign: TextAlign.center),
            ),
          ],
        ]),
      ),
    );
  }
}
