import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../common/hint.dart';
import '../../app_state.dart';
import '../../core/account/accounts.dart';
import '../../core/account/avatar.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../common/pick.dart';
import 'account_screen.dart';
import 'avatar_ui.dart';
import '../common/danger.dart';

/// الملف الشخصي: كل ما يخص الحساب في مكان واحد. الصورة والاسم، وكلمة السر، وحسابات الجهاز، والدخول والخروج وإنشاء حساب.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

/// يفتح الملف الشخصي. ترجع true إذا تغيّر الحساب الشغّال.
Future<bool> openProfile(BuildContext context) async {
  final st = AppScope.maybeRead(context);
  final acc = st?.accounts;
  if (st == null || acc == null) return false;
  final before = acc.active?.uid;
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));
  return acc.active?.uid != before;
}

/// شاشة الدخول أو إنشاء الحساب. ترجع true عند النجاح.
Future<bool> openAccountForm(BuildContext context, AppState st, {bool register = false, String title = 'حسابك في نيكسا'}) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (pctx) => Scaffold(
        appBar: AppBar(title: const Text('حساب نيكسا')),
        body: AccountForm(accounts: st.accounts!, title: title, register: register, onDone: () => Navigator.pop(pctx, true)),
      ),
    ),
  );
  if (ok != true) return false;
  st.applyAccount();
  st.accountChanged();
  return true;
}

class _ProfileScreenState extends State<ProfileScreen> {
  void _snack(String t, {SnackBarAction? action}) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t), action: action));

  void _refresh(AppState st) {
    st.applyAccount();
    st.accountChanged();
    if (mounted) setState(() {});
  }

  // ───── الصورة ─────
  Future<void> _photoSheet(NexaAccount a) async {
    final has = await AvatarStore.load(a.uid) != null;
    if (!mounted) return;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const Key('photo_change'),
            leading: const Icon(Icons.add_a_photo_rounded),
            title: Text(has ? 'تغيير الصورة' : 'إضافة صورة'),
            subtitle: const Text('من الكاميرا أو المعرض أو ملفاتك، ثم تضبطها داخل الدائرة'),
            onTap: () => Navigator.pop(ctx, 'change'),
          ),
          if (has)
            ListTile(
              key: const Key('photo_remove'),
              leading: const DangerIcon(Icons.delete_outline_rounded),
              title: Text('حذف الصورة', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (v == null || !mounted) return;
    if (v == 'remove') {
      if (!await confirmDanger(context, title: 'حذف صورة الحساب؟', note: 'يمكنك إرجاعها بزر «تراجع» بعد الحذف.') || !mounted) return;
      final old = await AvatarStore.remove(a.uid);
      if (!mounted) return;
      _snack('حُذفت الصورة', action: old == null ? null : SnackBarAction(label: 'تراجع', onPressed: () => AvatarStore.save(a.uid, old)));
      return;
    }
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر صورتك');
    if (f.isEmpty || !mounted) return;
    final Uint8List raw = await File(f.first.path).readAsBytes();
    if (!mounted) return;
    final jpg = await Navigator.push<Uint8List>(context, MaterialPageRoute(builder: (_) => AvatarCropScreen(bytes: raw)));
    if (jpg == null) return;
    try {
      await AvatarStore.save(a.uid, jpg);
      if (mounted) _snack('حُفظت الصورة');
    } catch (e) {
      if (mounted) _snack('تعذّر حفظ الصورة: ${friendlyError(e)}');
    }
  }

  // ───── الاسم ─────
  Future<void> _rename(AppState st, NexaAccount a) async {
    final c = TextEditingController(text: a.name);
    final name = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('تعديل الاسم'),
        content: TextField(
          key: const Key('settings_rename_field'),
          controller: c,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'الاسم الذي يظهر في الحساب'),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(key: const Key('settings_rename_ok'), onPressed: () => Navigator.pop(d, c.text), child: const Text('حفظ')),
        ],
      ),
    );
    if (name == null) return;
    await st.accounts!.rename(a.uid, name);
    _refresh(st);
  }

  // ───── كلمة السر ─────
  Future<void> _password(AppState st, NexaAccount a) async {
    final done = await showDialog<bool>(context: context, builder: (_) => _PasswordDialog(accounts: st.accounts!, account: a));
    if (done == true && mounted) _snack('تغيّرت كلمة السر. استخدم الجديدة في أجهزتك الأخرى');
  }

  Future<void> _reset(AppState st, NexaAccount a) async {
    try {
      await st.accounts!.resetPassword(a.email);
      if (mounted) _snack('أُرسل رابط تغيير كلمة السر إلى ${a.email}. افتح بريدك، وتحقق من الرسائل غير المرغوبة');
    } catch (e) {
      if (mounted) _snack(e is AccountError ? e.message : friendlyError(e));
    }
  }

  // ───── الخروج ─────
  Future<void> _logout(AppState st, NexaAccount a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('تسجيل الخروج؟'),
        content: Text('سيُزال «${a.label}» من هذا الجهاز. يبقى أرشيفه وملفاته في مكانها ولا يُحذف شيء، وتعود إليها عندما تسجّل الدخول مرة أخرى.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('acc_logout_ok'), onPressed: () => Navigator.pop(d, true), child: const Text('تسجيل الخروج')),
        ],
      ),
    );
    if (ok != true) return;
    await st.accounts!.signOut(a.uid);
    _refresh(st);
  }

  Widget _group(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
            ),
            ...children,
            const SizedBox(height: 6),
          ]),
        ),
      );

  static const _go = Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr);

  Widget _guest(AppState st) {
    final t = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: AccountAvatar(account: null, radius: 44)),
                const SizedBox(height: 14),
                Text('أهلاً بك في نيكسا', textAlign: TextAlign.center, style: t.textTheme.titleLarge),
                const SizedBox(height: 6),
                const Text('بحسابك يكون لك أرشيفك ومساحة Drive الخاصة بك، وترجع إليهما على أي جهاز.', textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
                const SizedBox(height: 18),
                FilledButton.icon(
                  key: const Key('profile_login'),
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('تسجيل الدخول'),
                  onPressed: () async {
                    if (await openAccountForm(context, st) && mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('profile_register'),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('إنشاء حساب جديد'),
                  onPressed: () async {
                    if (await openAccountForm(context, st, register: true) && mounted) setState(() {});
                  },
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = AppScope.of(context);
    final acc = st.accounts;
    final a = acc?.active;
    if (acc == null) {
      return Scaffold(appBar: AppBar(title: const Text('الملف الشخصي')), body: const Center(child: Text('الحسابات غير متوفرة في هذه النسخة')));
    }
    if (a == null) return Scaffold(appBar: AppBar(title: const Text('الملف الشخصي')), body: _guest(st));
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final google = a.provider == 'google';
    final others = [for (final x in acc.all) if (x.uid != a.uid) x];

    final head = Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
        child: Column(children: [
          Tooltip(
            message: 'تغيير الصورة أو حذفها',
            child: InkWell(
              key: const Key('profile_photo'),
              customBorder: const CircleBorder(),
              onTap: () => _photoSheet(a),
              child: Stack(clipBehavior: Clip.none, children: [
                AccountAvatar(account: a, radius: 52),
                PositionedDirectional(
                  end: -2,
                  bottom: -2,
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)),
                    child: Icon(Icons.photo_camera_rounded, size: 18, color: cs.onPrimaryContainer),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          Text(a.label, key: const Key('profile_name'), textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.titleLarge?.copyWith(fontSize: 22)),
          const SizedBox(height: 2),
          EmailText(a.email, center: true, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 10),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(google ? Icons.g_mobiledata_rounded : Icons.verified_user_rounded, size: google ? 24 : 18, color: cs.primary),
            const SizedBox(width: 5),
            Text(google ? 'حساب Google' : 'حساب نيكسا', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ]),
        ]),
      ),
    );

    final info = _group('معلوماتي', [
      ListTile(
        key: const Key('settings_rename'),
        leading: const Icon(Icons.badge_rounded),
        title: const Text('الاسم'),
        subtitle: Text(a.name.trim().isEmpty ? 'لم يُكتب بعد' : a.name),
        trailing: const Icon(Icons.edit_rounded, size: 20),
        onTap: () => _rename(st, a),
      ),
      ListTile(
        key: const Key('profile_photo_row'),
        leading: const Icon(Icons.account_circle_rounded),
        title: const Text('الصورة الشخصية'),
        subtitle: const Text('إضافة أو تغيير أو حذف. تُحفظ على هذا الجهاز'),
        trailing: _go,
        onTap: () => _photoSheet(a),
      ),
      ListTile(leading: const Icon(Icons.alternate_email_rounded), title: const Text('البريد الإلكتروني'), subtitle: Align(alignment: AlignmentDirectional.centerStart, child: Text(a.email, textDirection: TextDirection.ltr))),
    ]);
    final security = _group('الأمان', [
      if (google)
        const ListTile(leading: Icon(Icons.lock_rounded), title: Text('كلمة السر'), subtitle: Text('تُدار من حساب Google نفسه، ولا يحفظها نيكسا'))
      else ...[
        ListTile(
          key: const Key('profile_password'),
          leading: const Icon(Icons.lock_rounded),
          title: const Text('تغيير كلمة السر'),
          subtitle: const Text('تحتاج كلمة السر الحالية'),
          trailing: _go,
          onTap: () => _password(st, a),
        ),
        ListTile(
          key: const Key('profile_forgot'),
          leading: const Icon(Icons.mark_email_read_rounded),
          title: const Text('نسيت كلمة السر؟'),
          subtitle: const Text('يصلك رابط تغييرها إلى بريدك'),
          trailing: _go,
          onTap: () => _reset(st, a),
        ),
      ],
    ]);
    final device = _group('الحسابات في هذا الجهاز', [
      ListTile(
        key: Key('acc_item_${a.uid}'),
        leading: AccountAvatar(account: a),
        title: Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: const Text('الحساب الحالي'),
        trailing: Icon(Icons.check_circle_rounded, color: cs.primary),
      ),
      for (final x in others)
        ListTile(
          key: Key('acc_item_${x.uid}'),
          leading: AccountAvatar(account: x),
          title: Text(x.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Align(alignment: AlignmentDirectional.centerStart, child: Text(x.email, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis)),
          trailing: OutlinedButton(
            onPressed: () async {
              await acc.switchTo(x.uid);
              _refresh(st);
              if (mounted) _snack('انتقلت إلى حساب «${x.label}»');
            },
            child: const Text('تبديل'),
          ),
        ),
      if (acc.all.length < Accounts.maxAccounts)
        ListTile(
          key: const Key('acc_add'),
          leading: const Icon(Icons.person_add_alt_1_rounded),
          title: const Text('إضافة حساب آخر'),
          subtitle: const Text('دخول بحساب موجود أو إنشاء حساب جديد. لكل حساب أرشيفه الخاص'),
          trailing: _go,
          onTap: () async {
            if (await openAccountForm(context, st, title: 'حساب آخر في هذا الجهاز') && mounted) setState(() {});
          },
        ),
    ]);
    final out = Padding(
      padding: const EdgeInsets.only(top: 14),
      child: OutlinedButton.icon(
        key: const Key('acc_logout'),
        style: OutlinedButton.styleFrom(foregroundColor: cs.error, side: BorderSide(color: cs.error.withValues(alpha: 0.5)), padding: const EdgeInsets.all(14)),
        icon: const Icon(Icons.logout_rounded),
        label: const Text('تسجيل الخروج'),
        onPressed: () => _logout(st, a),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('الملف الشخصي')),
      body: LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 900) return ListView(padding: const EdgeInsets.fromLTRB(14, 10, 14, 24), children: [head, info, security, device, out]);
        // الحاسبة: البطاقة والمعلومات بجهة، والأمان والحسابات بالجهة الثانية
        return ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 24), children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, info])),
                const SizedBox(width: 16),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Transform.translate(offset: const Offset(0, -12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [security, device, out]))])),
              ]),
            ),
          ),
        ]);
      }),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.accounts, required this.account});
  final Accounts accounts;
  final NexaAccount account;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _old = TextEditingController(), _new = TextEditingController(), _again = TextEditingController();
  bool _show = false, _busy = false;
  String? _err;

  @override
  void dispose() {
    for (final c in [_old, _new, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await widget.accounts.changePassword(widget.account.uid, _old.text, _new.text, _again.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = e is AccountError ? e.message : friendlyError(e);
        });
      }
    }
  }

  Widget _field(String key, TextEditingController c, String label, {bool fresh = false, Widget? eye}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          key: Key(key),
          controller: c,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          autofillHints: [fresh ? AutofillHints.newPassword : AutofillHints.password],
          decoration: InputDecoration(labelText: label, suffixIcon: eye),
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('تغيير كلمة السر'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SizedBox(height: 6),
              _field('pw_old', _old, 'كلمة السر الحالية',
                  eye: IconButton(
                      tooltip: _show ? 'إخفاء' : 'إظهار', icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded), onPressed: () => setState(() => _show = !_show))),
              _field('pw_new', _new, 'كلمة السر الجديدة (8 أحرف أو أكثر)', fresh: true),
              _field('pw_again', _again, 'أعد كلمة السر الجديدة', fresh: true),
              if (_err != null) Text(_err!, key: const Key('pw_error'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('pw_ok'),
            onPressed: _busy ? null : _go,
            child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('حفظ'),
          ),
        ],
      );
}
