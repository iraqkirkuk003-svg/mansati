import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ar_text.dart';

/// الحذف في كل نيكسا (طلب عباس 1 يناير 2027): أيقونته وكلمته حمراء، وقبله تأكيد يقول ما يُحذف، وزر التأكيد أحمر.

const _onDark = Color(0xFFFF8A80);

/// الأحمر المقروء فوق ما حوله: شريط العنوان داكن دائماً حتى في المظهر الفاتح.
Color dangerOn(BuildContext context, Color? around) {
  final cs = Theme.of(context).colorScheme;
  return around != null && cs.brightness == Brightness.light && around.computeLuminance() > 0.35 ? _onDark : cs.error;
}

final deleteIcons = {Icons.delete_outline_rounded, Icons.delete_rounded, Icons.delete_forever_rounded, Icons.delete_sweep_rounded};

/// أيقونة حذف حمراء. الزر المعطّل يبقى باهتاً كغيره.
class DangerIcon extends StatelessWidget {
  const DangerIcon(this.icon, {super.key, this.size});
  final IconData icon;
  final double? size;
  @override
  Widget build(BuildContext context) {
    final around = IconTheme.of(context).color;
    return Icon(icon, size: size, color: around != null && around.a < 0.6 ? null : dangerOn(context, around));
  }
}

/// كلمة حذف حمراء داخل قائمة أو زر.
class DangerText extends StatelessWidget {
  const DangerText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final around = DefaultTextStyle.of(context).style.color;
    return Text(text, style: (style ?? const TextStyle()).copyWith(color: around != null && around.a < 0.6 ? null : dangerOn(context, around)));
  }
}

/// زر التأكيد الأحمر.
ButtonStyle dangerFilled(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, iconColor: cs.onError);
}

/// زر نصي أو بإطار، أحمر.
ButtonStyle dangerPlain(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return ButtonStyle(
    foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : cs.error),
    iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : cs.error),
  );
}

/// تأكيد قبل الحذف: ماذا يُحذف، وهل يمكن إرجاعه.
Future<bool> confirmDanger(BuildContext context, {required String title, String note = '', String yes = 'حذف', Key yesKey = const Key('danger_yes')}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.warning_amber_rounded, color: Theme.of(ctx).colorScheme.error),
        title: Text(title),
        content: note.isEmpty ? null : SingleChildScrollView(child: Text(note, style: const TextStyle(height: 1.6))),
        actions: [
          TextButton(key: const Key('danger_no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: yesKey, style: dangerFilled(ctx), onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
        ],
      ),
    ) ==
    true;

const editorAskKey = 'ask_before_editor_delete';

/// داخل المحررات (شريحة، جدول، فقرة، صف…): تأكيد أيضاً، ومن يعتمد على زر «تراجع» يستطيع إيقافه من النافذة نفسها أو الإعدادات.
Future<bool> confirmEditorDelete(BuildContext context, String what) async {
  SharedPreferences? p;
  try {
    p = await SharedPreferences.getInstance();
  } catch (_) {
    // الإعدادات لا تُقرأ: الأسلم أن يُسأل
  }
  if (!(p?.getBool(editorAskKey) ?? true)) return true;
  if (!context.mounted) return false;
  var again = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        icon: Icon(Icons.warning_amber_rounded, color: Theme.of(ctx).colorScheme.error),
        title: Text('حذف $what؟'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('يمكن إرجاعه بزر «تراجع» في المحرر.'),
          CheckboxListTile(
            key: const Key('danger_no_more'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: !again,
            onChanged: (v) => set(() => again = !(v ?? false)),
            title: const Text('لا تسألني مرة أخرى داخل المحررات'),
          ),
        ]),
        actions: [
          TextButton(key: const Key('danger_no'), onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('danger_yes'), style: dangerFilled(ctx), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    ),
  );
  if (ok == true && !again) await p?.setBool(editorAskKey, false);
  return ok == true;
}

/// تأكيد حذف عدة عناصر.
Future<bool> confirmDelete(BuildContext context, int n, {String what = 'من نيكسا', String note = ''}) =>
    confirmDanger(context, title: 'حذف ${counted(n, 'عنصر', gen: true)} $what؟', note: note, yesKey: const Key('sel_delete_ok'));

/// زر حذف داخل محرر: تأكيد ثم [f].
void askEditorDelete(BuildContext context, String what, VoidCallback f) => confirmEditorDelete(context, what).then((ok) {
      if (ok && context.mounted) f();
    });
