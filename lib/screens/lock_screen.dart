import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../app_state.dart';

/// شاشة القفل: بصمة/وجه (إذا مفعّلة) + رمز سري.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _auth = LocalAuthentication();
  String _pin = '';
  String? _error;
  bool _bioTried = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (state.biometricEnabled && !_bioTried) {
      _bioTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
    }
  }

  Future<void> _tryBiometric() async {
    final state = AppScope.read(context);
    try {
      final ok = await _auth.authenticate(
        localizedReason: 'افتح نيكسا',
        options: const AuthenticationOptions(stickyAuth: true),
      );
      if (ok && mounted) state.unlock();
    } on PlatformException catch (e) {
      if (mounted) setState(() => _error = 'تعذّر استخدام البصمة: ${e.message ?? e.code}');
    }
  }

  void _press(String d) {
    if (_pin.length >= 8) return;
    setState(() {
      _pin += d;
      _error = null;
    });
  }

  void _back() {
    if (_pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _submit() {
    final state = AppScope.read(context);
    if (state.checkPin(_pin)) {
      state.unlock();
    } else {
      setState(() {
        _pin = '';
        _error = 'الرمز خاطئ، حاول مرة أخرى';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset('assets/brand/icon.png', width: 88, height: 88),
                  ),
                  const SizedBox(height: 12),
                  Text('NEXA نيكسا',
                      style: Theme.of(context)
                          .textTheme
                          .headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  const Text('اكتب الرمز السري'),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      _pin.length < 4 ? 4 : _pin.length,
                      (i) => Container(
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? scheme.primary : scheme.outlineVariant,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 40,
                    child: Center(
                      child: _error == null
                          ? null
                          : Text(_error!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.error)),
                    ),
                  ),
                  _Keypad(
                    onDigit: _press,
                    onBack: _back,
                    onOk: _pin.length >= 4 ? _submit : null,
                  ),
                  if (state.biometricEnabled) ...[
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: _tryBiometric,
                      icon: const Icon(Icons.fingerprint_rounded),
                      label: const Text('افتح بالبصمة أو الوجه'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({required this.onDigit, required this.onBack, required this.onOk});

  final void Function(String) onDigit;
  final VoidCallback onBack;
  final VoidCallback? onOk;

  @override
  Widget build(BuildContext context) {
    Widget key(Widget child, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: 72,
            height: 60,
            child: FilledButton.tonal(
              onPressed: onTap,
              style: FilledButton.styleFrom(
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
              child: child,
            ),
          ),
        );
    Widget digit(String d) =>
        key(Text(d, style: const TextStyle(fontSize: 24)), () => onDigit(d));

    // الأرقام دائماً من اليسار لليمين مثل لوحة الهاتف
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
          ])
            Row(mainAxisAlignment: MainAxisAlignment.center, children: row.map(digit).toList()),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              key(const Icon(Icons.backspace_outlined), onBack),
              digit('0'),
              key(const Icon(Icons.check_rounded), onOk),
            ],
          ),
        ],
      ),
    );
  }
}
