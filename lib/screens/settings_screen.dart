import 'package:flutter/material.dart';
import '../features/common/pick.dart';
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
import '../features/transfer/transfer_screen.dart';
import '../core/digits_input.dart';
import '../core/errors.dart';
import '../features/history/history_screen.dart';
import '../features/account/avatar_ui.dart';
import '../features/account/profile_screen.dart';
import '../features/common/update_ui.dart';
import '../core/ar_text.dart';
import '../features/common/danger.dart' show editorAskKey;
import '../features/trash/app_trash_screen.dart';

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
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('pin_new'),
                controller: c1,
                autofocus: true,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 8,
                inputFormatters: const [DigitsInput()],
                decoration: const InputDecoration(labelText: 'الرمز (4 إلى 8 أرقام)'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('pin_again'),
                controller: c2,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 8,
                inputFormatters: const [DigitsInput()],
                decoration: InputDecoration(labelText: 'أعد كتابة الرمز', errorText: error),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('pin_save'),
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
    disposeSoon(c1);
    disposeSoon(c2);
    return pin;
  }

  /// قبل إيقاف القفل أو تغيير الرمز: البصمة (إن كانت مفعّلة) أو الرمز الحالي.
  Future<bool> _confirmOwner(AppState state) async {
    if (state.biometricEnabled) {
      try {
        if (await _auth.authenticate(localizedReason: 'تأكيد صاحب الجهاز')) return true;
      } on PlatformException catch (_) {
        // البصمة غير متاحة الآن: يُطلب الرمز
      }
    }
    if (!mounted) return false;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        String? error;
        var busy = false;
        return StatefulBuilder(builder: (ctx, setD) {
          Future<void> check() async {
            if (busy) return;
            busy = true;
            final good = await state.checkPin(c.text);
            busy = false;
            if (!ctx.mounted) return;
            if (good) return Navigator.pop(ctx, true);
            final wait = state.pinWait();
            setD(() => error = wait > Duration.zero ? 'محاولات خاطئة كثيرة. حاول بعد ${counted((wait.inMilliseconds / 1000).ceil(), 'ثانية', gen: true)}' : 'الرمز خاطئ');
          }

          return AlertDialog(
            title: const Text('الرمز الحالي'),
            content: TextField(
              key: const Key('pin_current'),
              controller: c,
              autofocus: true,
              obscureText: true,
              maxLength: 8,
              keyboardType: TextInputType.number,
              inputFormatters: const [DigitsInput()],
              decoration: InputDecoration(labelText: 'اكتب الرمز السري الحالي', errorText: error, errorMaxLines: 2),
              onSubmitted: (_) => check(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(key: const Key('pin_current_ok'), onPressed: check, child: const Text('متابعة')),
            ],
          );
        });
      },
    );
    disposeSoon(c);
    return ok == true;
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

  /// بطاقة الملف الشخصي: ضغطة عليها تفتح كل ما يخص الحساب (الصورة، الاسم، كلمة السر، الحسابات، الخروج).
  Widget _profile(BuildContext context, AppState state) {
    final acc = state.accounts;
    if (acc == null) {
      return const ListTile(leading: Icon(Icons.cloud_off_rounded), title: Text('الحسابات غير متوفرة في هذه النسخة'));
    }
    final a = acc.active;
    final t = Theme.of(context);
    if (a == null) {
      return Padding(
        key: const Key('settings_profile'),
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            AccountAvatar(account: null, radius: 28),
            SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('غير مسجّل الدخول', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                SizedBox(height: 2),
                Text('بحسابك يكون لك أرشيفك ومساحة Drive الخاصة بك'),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: FilledButton(key: const Key('settings_login'), onPressed: () => openAccountForm(context, state), child: const Text('تسجيل الدخول'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(key: const Key('settings_register'), onPressed: () => openAccountForm(context, state, register: true), child: const Text('إنشاء حساب'))),
          ]),
        ]),
      );
    }
    return InkWell(
      key: const Key('settings_profile'),
      onTap: () => openProfile(context),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
        child: Row(children: [
          AccountAvatar(account: a, radius: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(a.label, key: const Key('settings_profile_name'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(a.email, textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textTheme.bodySmall),
              const SizedBox(height: 4),
              Text('الصورة، الاسم، كلمة السر، الحسابات، وتسجيل الخروج', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w600)),
            ]),
          ),
          const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
        ]),
      ),
    );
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
          // ١. الحساب: الملف الشخصي فوك كلشي
          const _Header('الحساب', Icons.person_rounded),
          _profile(context, state),
          ListTile(
            key: const Key('settings_drive'),
            leading: const Icon(Icons.add_to_drive_rounded),
            title: const Text('النسخ إلى Google Drive'),
            subtitle: Text(state.accounts?.active == null
                ? 'رفع واسترجاع، ونسخ تلقائي يومي'
                : 'Drive هذا الحساب فقط: رفع واسترجاع، ونسخ تلقائي يومي'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupScreen())),
          ),
          ListTile(
            key: const Key('settings_transfer'),
            leading: const Icon(Icons.devices_rounded),
            title: const Text('النقل بين الأجهزة'),
            subtitle: const Text('هاتف ↔ حاسوب عبر الواي فاي (للأرشفة مزامنتها الخاصة داخلها)'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TransferScreen())),
          ),
          // ٢. المطور (يبين بس بجهاز المطور بعد دخوله)
          if (state.license?.isAdmin == true) ...[
            const _Header('المطور', Icons.admin_panel_settings_rounded),
            ListTile(
              key: const Key('settings_dev_panel'),
              leading: const Icon(Icons.admin_panel_settings_rounded),
              title: const Text('لوحة المطور'),
              subtitle: const Text('الأجهزة التي يعمل عليها نيكسا، وأقسام كل جهاز، وكلمة السر'),
              trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DeveloperPanel())),
            ),
            // الذكاء الاصطناعي وأزرار تجربة Gemini وGroq: للمطور بس
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text('الذكاء الاصطناعي', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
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
          ],
          // ٣. القفل والأمان
          const _Header('القفل والأمان', Icons.lock_rounded),
          const _EditorAsk(),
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
                if (await _confirmOwner(state)) await state.removeLock();
              }
            },
          ),
          if (state.lockEnabled)
            ListTile(
              leading: const Icon(Icons.password_rounded),
              title: const Text('تغيير الرمز السري'),
              onTap: () async {
                if (!await _confirmOwner(state) || !mounted) return;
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
          const _Header('الملفات التي يُنشئها البرنامج', Icons.description_rounded),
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
              if (mounted) setState(() {});
            },
          ),
          const ListTile(
            leading: Icon(Icons.format_textdirection_r_to_l_rounded),
            title: Text('اتجاه المحتوى: من اليمين إلى اليسار'),
            subtitle: Text('تبدأ الجداول والفقرات والشرائح وأوراق الإكسل من اليمين'),
          ),
          const Divider(),
          const _Header('السجل وسلة المهملات', Icons.history_rounded),
          ListTile(
            key: const Key('open_trash'),
            leading: const Icon(Icons.restore_from_trash_rounded),
            title: const Text('سلة المهملات'),
            subtitle: const Text('ما حُذف من نيكسا يبقى فيها 30 يوماً: استرجاع أو حذف نهائي. سلة الأرشفة منفصلة داخل الأرشفة'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppTrashScreen())),
          ),
          ListTile(
            key: const Key('open_history'),
            leading: const Icon(Icons.history_rounded),
            title: const Text('سجل العمليات'),
            subtitle: const Text('كل تصحيح وتحويل وتعديل: متى حدث، وما الذي تغيّر، مع زر للتراجع'),
            trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HistoryScreen())),
          ),
          const Divider(),
          // المظهر: تحت، بأزرار صغيرة بسطر واحد
          const _Header('المظهر', Icons.palette_rounded),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (v, name, icon) in [
                ('dark', 'ليلي', Icons.dark_mode_rounded),
                ('light', 'نيلي فاتح', Icons.light_mode_rounded),
                ('khaki', 'خاكي (بيج وبني)', Icons.palette_rounded),
                ('gold', 'فحمي وذهبي ليلي', Icons.nightlight_round),
                ('goldLight', 'فحمي وذهبي نهاري', Icons.wb_sunny_rounded),
              ])
                ChoiceChip(
                  key: Key('appearance_$v'),
                  avatar: Icon(icon, size: 18),
                  label: Text(name),
                  selected: state.appearance == v,
                  onSelected: (_) => state.setAppearance(v),
                ),
            ]),
          ),
          SwitchListTile(
            key: const Key('glass_on'),
            secondary: const Icon(Icons.blur_on_rounded),
            title: const Text('الشكل الزجاجي'),
            subtitle: const Text('خلفية ملوّنة وبطاقات شفافة، ويعمل مع كل الألوان'),
            value: state.glass,
            onChanged: state.setGlass,
          ),
          if (state.glass)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final e in AppState.glassPresets.entries)
                    ChoiceChip(key: Key('glass_preset_${e.key}'), label: Text(e.key), selected: state.isGlassPreset(e.value), onSelected: (_) => state.setGlassPreset(e.value)),
                ]),
                const SizedBox(height: 10),
                for (final (k, title, from, to) in const [
                  ('level', 'درجة الشفافية', 'معتم', 'شفاف'),
                  ('shine', 'لمعان الحواف والعمق', 'بلا لمعان', 'لامع'),
                  ('color', 'ألوان الخلفية', 'هادئة', 'زاهية'),
                  ('blur', 'ضبابية الأشرطة', 'واضح', 'ضبابي'),
                ]) ...[
                  Row(children: [
                    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
                    Text('${(state.glassPart(k) * 100).round()}٪', key: Key(k == 'level' ? 'glass_value' : 'glass_value_$k'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]),
                  Slider(
                    key: Key('glass_$k'),
                    value: state.glassPart(k),
                    divisions: 20,
                    onChanged: (v) => state.setGlassPart(k, v, save: false),
                    onChangeEnd: (v) => state.setGlassPart(k, v),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(from, style: Theme.of(context).textTheme.bodySmall),
                    Text(to, style: Theme.of(context).textTheme.bodySmall),
                  ]),
                  const SizedBox(height: 6),
                ],
              ]),
            ),
          const _Header('حول', Icons.info_rounded),
          // شعار صغير بدل الصورة الكبيرة (كانت تملأ الشاشة بالحاسبة)
          ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset('assets/brand/icon.png', width: 40, height: 40),
            ),
            title: const Text('NEXA نيكسا', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text('الإصدار $appVersion'),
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
  const _Header(this.text, [this.icon]);
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
      child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 18, color: c), const SizedBox(width: 8)],
        Expanded(child: Text(text, style: TextStyle(color: c, fontWeight: FontWeight.w700))),
      ]),
    );
  }
}

/// التأكيد قبل الحذف داخل المحررات (يُوقف من نافذته أيضاً). الملفات والوثائق والأشخاص لها تأكيد دائماً.
class _EditorAsk extends StatefulWidget {
  const _EditorAsk();
  @override
  State<_EditorAsk> createState() => _EditorAskState();
}

class _EditorAskState extends State<_EditorAsk> {
  bool _on = true;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) => mounted ? setState(() => _on = p.getBool(editorAskKey) ?? true) : null);
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        key: const Key('set_editor_ask'),
        secondary: const Icon(Icons.warning_amber_rounded),
        title: const Text('تأكيد قبل الحذف داخل المحررات'),
        subtitle: const Text('شريحة، جدول، فقرة، صف… وحذف الملفات والوثائق يُسأل عنه دائماً'),
        value: _on,
        onChanged: (v) async {
          await (await SharedPreferences.getInstance()).setBool(editorAskKey, v);
          if (mounted) setState(() => _on = v);
        },
      );
}
