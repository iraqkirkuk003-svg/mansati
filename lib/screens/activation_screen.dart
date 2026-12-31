import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/license/license.dart';
import '../core/owner_lock.dart';
import 'developer_panel.dart';
import '../core/ar_text.dart';

/// تفعيل نيكسا على الجهاز: يشتغل بس بكلمة مرور صاحبه (مرة وحدة بكل جهاز، وبدون إنترنت).
class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key});

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final _ctl = TextEditingController();
  bool _busy = false, _hide = true;
  String? _error;
  int _wrong = 0;
  DateTime? _waitUntil;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final w = _waitUntil;
    if (w != null && DateTime.now().isBefore(w)) {
      setState(() => _error = 'انتظر ${counted(w.difference(DateTime.now()).inSeconds + 1, 'ثانية', gen: true)} ثم حاول');
      return;
    }
    if (_ctl.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final state = AppScope.read(context);
    final lic = state.license;
    if (lic != null) {
      // التفعيل ويا السيرفر (يحتاج نت مرة وحدة)
      final err = await lic.activate(_ctl.text, verify: (p, h) => compute(checkOwnerPasswordArgs, [p, h]));
      if (!mounted) return;
      if (err == null) {
        state.licenseChanged();
        return;
      }
      if (err == 'كلمة السر خاطئة') {
        _wrong++;
        if (_wrong >= 5) _waitUntil = DateTime.now().add(Duration(seconds: 30 * (_wrong - 4)));
      }
      setState(() {
        _busy = false;
        _error = err;
      });
      return;
    }
    final ok = await compute(checkOwnerPasswordArgs, [_ctl.text, ownerHash]);
    if (!mounted) return;
    if (ok) {
      await state.activateOwner();
      return;
    }
    _wrong++;
    // بعد ٥ محاولات غلط: انتظار يطول كل مرة
    if (_wrong >= 5) _waitUntil = DateTime.now().add(Duration(seconds: 30 * (_wrong - 4)));
    setState(() {
      _busy = false;
      _error = 'كلمة المرور خاطئة';
    });
  }

  Future<void> _retry() async {
    setState(() => _busy = true);
    await AppScope.read(context).recheckLicense(force: true);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _admin() async {
    final state = AppScope.read(context);
    final lic = state.license;
    if (lic == null) return;
    if (await showAdminLogin(context, lic)) state.licenseChanged();
  }

  @override
  Widget build(BuildContext context) {
    final status = AppScope.of(context).licenseStatus;
    if (status == LicenseStatus.blocked || status == LicenseStatus.needsInternet) {
      final blocked = status == LicenseStatus.blocked;
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                GestureDetector(
                  onLongPress: _admin,
                  child: Icon(blocked ? Icons.block_rounded : Icons.wifi_off_rounded, size: 64),
                ),
                const SizedBox(height: 12),
                Text(blocked ? 'نيكسا موقوف على هذا الجهاز' : 'نيكسا يحتاج إلى الإنترنت', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                    blocked
                        ? 'أوقف صاحب نيكسا التشغيل على هذا الجهاز.'
                        : 'مضت مدة دون اتصال بالإنترنت. اتصل بالإنترنت ليتأكد نيكسا أن هذا الجهاز ما زال مسموحاً.',
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('owner_retry'),
                  onPressed: _busy ? null : _retry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('تحقق الآن'),
                ),
              ]),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // ضغطة طويلة: دخول المطور (مخفي)
                GestureDetector(onLongPress: _admin, child: const Icon(Icons.verified_user_rounded, size: 64)),
                const SizedBox(height: 12),
                Text('تفعيل نيكسا', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                    AppScope.of(context).license != null
                        ? 'لا يعمل نيكسا على هذا الجهاز إلا بكلمة مرور صاحبه. تُكتب مرة واحدة فقط (وتحتاج إلى الإنترنت في المرة الأولى).'
                        : 'لا يعمل نيكسا على هذا الجهاز إلا بكلمة مرور صاحبه. تُكتب مرة واحدة فقط.',
                    textAlign: TextAlign.center),
                const SizedBox(height: 20),
                TextField(
                  key: const Key('owner_pass'),
                  controller: _ctl,
                  obscureText: _hide,
                  enabled: !_busy,
                  autofocus: true,
                  onSubmitted: (_) => _check(),
                  decoration: InputDecoration(
                    labelText: 'كلمة المرور',
                    errorText: _error,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(tooltip: 'إظهار كلمة المرور أو إخفاؤها', 
                      icon: Icon(_hide ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const Key('owner_activate'),
                  onPressed: _busy ? null : _check,
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.lock_open_rounded),
                  label: const Text('تفعيل'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
