import 'package:flutter/material.dart';

import '../../core/account/accounts.dart';
import '../../core/cloud/google_account.dart';
import '../../core/errors.dart';

/// دخول حساب نيكسا: إيميل وكلمة سر (أو حساب جديد)، أو حساب Google، و«نسيت كلمة السر» بالإيميل.
/// كل حساب أرشيفه ودرايفه الخاص. [onDone] بعد الدخول.
class AccountForm extends StatefulWidget {
  const AccountForm({super.key, required this.accounts, required this.onDone, this.title = 'حسابك في نيكسا', this.register = false});
  final Accounts accounts;
  final VoidCallback onDone;
  final String title;

  /// يبدأ على «حساب جديد».
  final bool register;

  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  late bool _register = widget.register;
  bool _busy = false;
  bool _show = false;
  String? _err;
  String? _info;
  final _email = TextEditingController(), _pass = TextEditingController(), _pass2 = TextEditingController(), _name = TextEditingController();

  @override
  void dispose() {
    for (final c in [_email, _pass, _pass2, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _err = null;
      _info = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _err = e is AccountError ? e.message : friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() => _run(() async {
        if (_register) {
          await widget.accounts.register(_email.text, _pass.text, name: _name.text, confirm: _pass2.text);
        } else {
          await widget.accounts.signIn(_email.text, _pass.text);
        }
        widget.onDone();
      });

  Future<void> _google() => _run(() async {
        final (token, mail) = await GoogleAccount.instance.loginIdToken();
        await widget.accounts.signInGoogle(token, email: mail);
        widget.onDone();
      });

  Future<void> _forgot() => _run(() async {
        await widget.accounts.resetPassword(_email.text);
        if (mounted) {
          setState(() => _info = 'إذا كان لهذا البريد حساب في نيكسا فقد وصلك رابط لتغيير كلمة السر. افتح بريدك (وتحقق من الرسائل غير المرغوب فيها)، وغيّرها، ثم سجّل الدخول بالكلمة الجديدة.');
        }
      });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: ListView(padding: const EdgeInsets.all(20), shrinkWrap: true, children: [
          Icon(Icons.account_circle_rounded, size: 64, color: t.colorScheme.primary),
          const SizedBox(height: 8),
          Text(widget.title, textAlign: TextAlign.center, style: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('لكل حساب أرشيفه ومساحة Drive الخاصة به، ولا يتداخل مع عمل غيرك.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            key: const Key('acc_mode'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.login_rounded), label: Text('دخول')),
              ButtonSegment(value: true, icon: Icon(Icons.person_add_alt_1_rounded), label: Text('حساب جديد')),
            ],
            selected: {_register},
            onSelectionChanged: _busy ? null : (v) => setState(() => _register = v.first),
          ),
          const SizedBox(height: 14),
          if (_register) ...[
            TextField(key: const Key('acc_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسمك (اختياري)', prefixIcon: Icon(Icons.badge_rounded))),
            const SizedBox(height: 10),
          ],
          TextField(
            key: const Key('acc_email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'البريد الإلكتروني', prefixIcon: Icon(Icons.alternate_email_rounded)),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('acc_pass'),
            controller: _pass,
            obscureText: !_show,
            textDirection: TextDirection.ltr,
            autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'كلمة السر',
              prefixIcon: const Icon(Icons.lock_rounded),
              suffixIcon: IconButton(
                tooltip: _show ? 'إخفاء' : 'إظهار',
                icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                onPressed: () => setState(() => _show = !_show),
              ),
              helperText: _register ? '8 أحرف أو أكثر' : null,
            ),
            onSubmitted: (_) => _register ? null : _submit(),
          ),
          if (_register) ...[
            const SizedBox(height: 10),
            TextField(
              key: const Key('acc_pass2'),
              controller: _pass2,
              obscureText: !_show,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(labelText: 'أعد كلمة السر', prefixIcon: Icon(Icons.lock_outline_rounded)),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: 10),
            Text(_err!, key: const Key('acc_error'), style: TextStyle(color: t.colorScheme.error, fontWeight: FontWeight.w600)),
          ],
          if (_info != null) ...[
            const SizedBox(height: 10),
            Text(_info!, key: const Key('acc_info'), style: TextStyle(color: t.colorScheme.primary)),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const Key('acc_submit'),
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(_register ? Icons.person_add_alt_1_rounded : Icons.login_rounded),
            label: Text(_register ? 'إنشاء الحساب' : 'دخول'),
            onPressed: _busy ? null : _submit,
          ),
          if (!_register)
            TextButton(key: const Key('acc_forgot'), onPressed: _busy ? null : _forgot, child: const Text('نسيت كلمة السر؟')),
          const SizedBox(height: 6),
          Row(children: [
            const Expanded(child: Divider()),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('أو', style: t.textTheme.bodySmall)),
            const Expanded(child: Divider()),
          ]),
          const SizedBox(height: 6),
          if (GoogleAccount.supported)
            OutlinedButton.icon(
              key: const Key('acc_google'),
              icon: const Icon(Icons.g_mobiledata_rounded, size: 30),
              label: const Text('الدخول بحساب Google'),
              onPressed: _busy ? null : _google,
            ),
        ]),
      ),
    );
  }
}
