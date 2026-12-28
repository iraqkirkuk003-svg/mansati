import 'package:flutter/material.dart';
import '../features/common/ui.dart' show WideColumns;
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import 'developer_panel.dart';
import '../core/ai/gemini_client.dart';
import '../core/ai/groq_client.dart';
import '../core/output_style.dart';
import '../features/backup/backup_screen.dart';
import '../core/errors.dart';
import '../features/history/history_screen.dart';
import '../features/common/update_ui.dart';

/// رقم الإصدار ينضاف تلقائياً وقت البناء على GitHub.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'تجريبي');

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _taps = 0;
  DateTime _tapStart = DateTime(2000);

  final _auth = LocalAuthentication();
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    _checkBio();
  }

  Future<void> _checkBio() async {
    try {
      final supported = await _auth.isDeviceSupported();
      if (mounted) setState(() => _bioAvailable = supported);
    } catch (_) {
      // الجهاز ما يدعم البصمة
    }
  }

  Future<String?> _askPin(String title) async {
    final c1 = TextEditingController();
    final c2 = TextEditingController();
    String? error;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: c1,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'الرمز (4 إلى 8 أرقام)'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: c2,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: 'أعد كتابة الرمز', errorText: error),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                if (c1.text.length < 4) {
                  setD(() => error = 'يجب أن يكون الرمز 4 أرقام على الأقل');
                } else if (c1.text != c2.text) {
                  setD(() => error = 'الرمزان غير متطابقين');
                } else {
                  Navigator.pop(ctx, c1.text);
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleBio(AppState state, bool v) async {
    if (!v) {
      await state.setBiometric(false);
      return;
    }
    try {
      final ok = await _auth.authenticate(localizedReason: 'تأكيد تفعيل البصمة أو الوجه');
      if (ok) await state.setBiometric(true);
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر تفعيل البصمة: ${e.message ?? e.code}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        // ٧ ضغطات على العنوان: دخول المطور (مخفي عن الباقين)
        title: GestureDetector(
          key: const Key('settings_title'),
          onTap: () async {
            final lic = state.license;
            if (lic == null || lic.isAdmin) return;
            final now = DateTime.now();
            if (_taps == 0 || now.difference(_tapStart).inSeconds > 5) _tapStart = now;
            _taps++;
            if (_taps < 7) return;
            _taps = 0;
            if (await showAdminLogin(context, lic)) state.licenseChanged();
          },
          child: const Column(mainAxisSize: MainAxisSize.min, children: [
            Text('الإعدادات'),
            Text('نيكسا • الإصدار $appVersion', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400)),
          ]),
        ),
      ),
      body: _groups([
          const _Header('المظهر'),
          // ثلاث ألوان: ليلي، الحالي، خاكي (بيج وبني)
          for (final (v, name, icon) in [
            ('dark', 'ليلي', Icons.dark_mode_rounded),
            ('light', 'الحالي (نيلي فاتح)', Icons.light_mode_rounded),
            ('khaki', 'خاكي (بيج وبني)', Icons.palette_rounded),
          ])
            RadioListTile<String>(
              key: Key('appearance_$v'),
              value: v,
              groupValue: state.appearance,
              onChanged: (x) => state.setAppearance(x!),
              title: Text(name),
              secondary: Icon(icon),
            ),
          const Divider(),
          const _Header('القفل والأمان'),
          // تبين بس بجهاز المطور (بعد دخوله)
          if (state.license?.isAdmin == true)
            ListTile(
              key: const Key('settings_dev_panel'),
              leading: const Icon(Icons.admin_panel_settings_rounded),
              title: const Text('لوحة المطور'),
              subtitle: const Text('الأجهزة الي يشتغل عليها نيكسا وكلمة السر'),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeveloperPanel())),
            ),
          SwitchListTile(
            secondary: const Icon(Icons.pin_rounded),
            title: const Text('قفل بالرمز السري'),
            subtitle: Text(state.lockEnabled ? 'مفعّل' : 'غير مفعّل'),
            value: state.lockEnabled,
            onChanged: (v) async {
              if (v) {
                final pin = await _askPin('رمز سري جديد');
                if (pin != null) {
                  await state.setPin(pin);
                  state.unlock();
                }
              } else {
                await state.removeLock();
              }
            },
          ),
          if (state.lockEnabled)
            ListTile(
              leading: const Icon(Icons.password_rounded),
              title: const Text('تغيير الرمز السري'),
              onTap: () async {
                final pin = await _askPin('تغيير الرمز');
                if (pin != null) await state.setPin(pin);
              },
            ),
          SwitchListTile(
            secondary: const Icon(Icons.fingerprint_rounded),
            title: const Text('البصمة أو الوجه'),
            subtitle: Text(!state.lockEnabled
                ? 'فعّل الرمز السري أولاً'
                : (_bioAvailable ? 'افتح دون كتابة الرمز' : 'الجهاز لا يدعمها')),
            value: state.biometricEnabled,
            onChanged: (state.lockEnabled && _bioAvailable)
                ? (v) => _toggleBio(state, v)
                : null,
          ),
          const Divider(),
          const _Header('الملفات التي يُنشئها البرنامج'),
          SwitchListTile(
            secondary: const Icon(Icons.pin_outlined),
            title: const Text('الأرقام في الملفات ١٢٣ (هندية)'),
            subtitle: Text(OutputStyle.arabicDigits
                ? 'وورد، PDF، بوربوينت، إكسل وCSV: ٨١١٥٨٨١٣ (في الإكسل تصبح نصاً)'
                : 'تُكتب الأرقام 123'),
            value: OutputStyle.arabicDigits,
            onChanged: (v) async {
              OutputStyle.arabicDigits = v;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool(kArabicDigits, v);
              setState(() {});
            },
          ),
          const ListTile(
            leading: Icon(Icons.format_textdirection_r_to_l_rounded),
            title: Text('اتجاه المحتوى: من اليمين إلى اليسار'),
            subtitle: Text('تبدأ الجداول والفقرات والشرائح وأوراق الإكسل من اليمين'),
          ),
          const Divider(),
          const _Header('السجل'),
          ListTile(
            key: const Key('open_history'),
            leading: const Icon(Icons.history_rounded),
            title: const Text('سجل العمليات'),
            subtitle: const Text('كل تصحيح وتحويل وتعديل: متى حدث، وما الذي تغيّر، مع زر للتراجع'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HistoryScreen())),
          ),
          const Divider(),
          const _Header('حساب Google'),
          ListTile(
            leading: const Icon(Icons.account_circle_rounded),
            title: const Text('تسجيل الدخول بحساب Google والنسخ إلى Google Drive'),
            subtitle: const Text('دخول/خروج، رفع واسترجاع، نسخ تلقائي يومي'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupScreen())),
          ),
          const Divider(),
          const _Header('الذكاء الاصطناعي'),
          Builder(builder: (context) {
            final on = GroqClient.hasBuiltInKey || GroqClient.hasGemini;
            final which = [if (GroqClient.hasGemini) 'Gemini للصور', if (GroqClient.hasBuiltInKey) 'Groq للنص'].join(' + ');
            Future<void> test(String label, Future<String> Function() run) async {
              final messenger = ScaffoldMessenger.of(context);
              messenger.showSnackBar(SnackBar(content: Text('جارٍ تجربة $label...')));
              try {
                final r = await run();
                messenger.showSnackBar(SnackBar(content: Text('$label يعمل ✅ ($r)')));
              } catch (e) {
                messenger.showSnackBar(SnackBar(content: Text('$label لم يعمل: ${friendlyError(e)}')));
              }
            }

            return Column(children: [
              ListTile(
                leading: Icon(on ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    color: on ? Colors.green : Theme.of(context).colorScheme.error),
                title: Text(on ? 'مفعّل ($which)' : 'غير مفعّل (لا يوجد مفتاح في هذه النسخة)'),
                subtitle: Text(on ? 'إذا توقفت إحداهما (حد استخدام أو خطأ) تُكمل الأخرى' : ''),
              ),
              if (GroqClient.hasGemini)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.wifi_tethering_rounded),
                  title: const Text('جرّب Gemini'),
                  onTap: () => test('Gemini', () => GeminiClient().ask('أجب بكلمة واحدة: تمام')),
                ),
              if (GroqClient.hasBuiltInKey)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.wifi_tethering_rounded),
                  title: const Text('جرّب Groq'),
                  onTap: () => test('Groq', () => GroqClient(apiKey: '').ask('أجب بكلمة واحدة: تمام')),
                ),
            ]);
          }),
          const Divider(),
          const _Header('حول'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Image.asset('assets/brand/banner.jpg', fit: BoxFit.cover),
              ),
            ),
          ),
          const ListTile(
            leading: Icon(Icons.info_outline_rounded),
            title: Text('NEXA نيكسا'),
            subtitle: Text('الإصدار $appVersion'),
          ),
          ListTile(
            key: const Key('check_update'),
            leading: const Icon(Icons.system_update_rounded),
            title: const Text('التحقق من وجود تحديث'),
            subtitle: const Text('يقارن إصدارك بآخر إصدار منشور، وينزّل التحديث ويثبّته من داخل البرنامج'),
            onTap: () => checkUpdateInteractive(context, appVersion),
          ),
          const ListTile(
            key: Key('developer'),
            leading: Icon(Icons.code_rounded),
            title: Text('تطوير: Abbas'),
            subtitle: Text('© 2026 Abbas • جميع الحقوق محفوظة'),
          ),
      ]),
    );
  }
}

/// كل عنوان ويّه أسطره ببطاقة؛ بالحاسبة البطاقات بعمودين.
Widget _groups(List<Widget> items) {
  final groups = <List<Widget>>[];
  for (final w in items) {
    if (w is Divider) continue;
    if (w is _Header || groups.isEmpty) groups.add([]);
    groups.last.add(w);
  }
  return WideColumns(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
    children: [
      for (final g in groups)
        Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: g),
        ),
    ],
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(text,
            style: TextStyle(
                color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
      );
}
