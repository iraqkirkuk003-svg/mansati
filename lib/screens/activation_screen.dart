import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/owner_lock.dart';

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
      setState(() => _error = 'انتظر ${w.difference(DateTime.now()).inSeconds + 1} ثانية وجرّب');
      return;
    }
    if (_ctl.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await compute(checkOwnerPasswordArgs, [_ctl.text, ownerHash]);
    if (!mounted) return;
    if (ok) {
      await AppScope.read(context).activateOwner();
      return;
    }
    _wrong++;
    // بعد ٥ محاولات غلط: انتظار يطول كل مرة
    if (_wrong >= 5) _waitUntil = DateTime.now().add(Duration(seconds: 30 * (_wrong - 4)));
    setState(() {
      _busy = false;
      _error = 'كلمة المرور غلط';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.verified_user_rounded, size: 64),
                const SizedBox(height: 12),
                Text('تفعيل نيكسا', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                const Text('نيكسا ما يشتغل على هالجهاز إلا بكلمة مرور صاحبه. تنكتب مرة وحدة بس.', textAlign: TextAlign.center),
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
                    suffixIcon: IconButton(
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
