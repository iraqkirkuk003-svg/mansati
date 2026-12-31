import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show westernDigits;
import '../word_editor/rich_para_controller.dart' show hexColor;
import 'ribbon.dart' show pickHexColor;
import 'pick.dart' show disposeSoon;

/// نوافذ المحررات بشكل واحد: عنوان، حقول، زر «إلغاء» وزر الموافقة، ورسالة الخطأ داخل النافذة.

Future<bool> editorForm(BuildContext context, String title, {required List<Widget> Function(StateSetter set) body, String? Function()? ok, String okText = 'موافق', double width = 420, List<Widget> Function(BuildContext ctx)? extra}) async {
  String? err;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: width,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ...body(set),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(err!, key: const Key('form_err'), style: TextStyle(color: Theme.of(ctx).colorScheme.error))),
            ]),
          ),
        ),
        actions: [
          ...?extra?.call(ctx),
          TextButton(key: const Key('form_cancel'), onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('form_ok'),
            onPressed: () {
              final e = ok?.call();
              e == null ? Navigator.pop(ctx, true) : set(() => err = e);
            },
            child: Text(okText),
          ),
        ],
      ),
    ),
  );
  return r == true;
}

Widget formField(TextEditingController c, String label, {String? key, String? hint, bool number = false, bool ltr = false, int lines = 1, bool autofocus = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        key: key == null ? null : Key(key),
        controller: c,
        autofocus: autofocus,
        maxLines: lines,
        textDirection: ltr ? TextDirection.ltr : null,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null,
        decoration: InputDecoration(isDense: true, labelText: label, hintText: hint),
      ),
    );

Widget formPick<T>(String label, T value, List<(T, String)> items, ValueChanged<T> on, {String? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DropdownButtonFormField<T>(
        key: key == null ? null : Key(key),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(isDense: true, labelText: label),
        items: [for (final (v, t) in items) DropdownMenuItem(value: v, child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => v == null && null is! T ? null : on(v as T),
      ),
    );

Widget formPair(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 10), Expanded(child: b)]);

Widget formSwitch(String key, String label, bool v, ValueChanged<bool> on) => SwitchListTile(key: Key(key), dense: true, contentPadding: EdgeInsets.zero, value: v, title: Text(label), onChanged: on);

Widget formColor(BuildContext context, String label, String? now, ValueChanged<String?> on, {required String key, required List<String> palette, bool allowNone = true}) => ListTile(
      key: Key(key),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      trailing: Container(width: 34, height: 26, decoration: BoxDecoration(color: now == null ? null : hexColor(now), border: Border.all(color: Colors.black38), borderRadius: BorderRadius.circular(6)), child: now == null ? const Icon(Icons.block_rounded, size: 16) : null),
      onTap: () async {
        final h = await pickHexColor(context, label, palette, allowNone: allowNone, current: now);
        if (h != null) on(h.isEmpty ? null : h);
      },
    );

double? formNum(TextEditingController c) => double.tryParse(westernDigits(c.text.trim()).replaceAll('٫', '.').replaceAll('،', '.').replaceAll(',', '.'));
String formShort(double v) {
  final t = v.toStringAsFixed(2);
  return t.contains('.') ? t.replaceFirst(RegExp(r'\.?0+$'), '') : t;
}

TextEditingController formNumber(double v) => TextEditingController(text: formShort(v));
void formDrop(List<TextEditingController> l) => l.forEach(disposeSoon);

/// معلومات فقط: صفوف «اسم — قيمة».
Future<void> editorInfo(BuildContext context, String title, List<(String, String)> rows) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (k, v) in rows)
                Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 4, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700))), Expanded(flex: 5, child: SelectableText(v))])),
            ]),
          ),
        ),
        actions: [FilledButton(key: const Key('info_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );

/// اختيار رمز من مجموعات.
Future<String?> pickSymbol(BuildContext context) {
  const groups = [
    ('شائعة', '✓✔✗✘☐☑☒•◦▪▫■□●○◆◇★☆►◄▲▼→←↑↓↔⇒⇐'),
    ('عربية', '﷽ﷺ﷼ﷲ؛،؟«»٪٫٬۝۞ـ﴾﴿ٱﷻ'),
    ('رياضيات', '±×÷=≠≈≤≥<>∞√∑∏∫∂∆πθαβγδεμσφω°′″½¼¾⅓⅔'),
    ('عملات ووحدات', r'$€£¥¢₺₹₽℃℉№℗®©™§¶†‡‰'),
    ('علامات', '☎✉✂✎✈☀☂☎⚠♻♥♦♣♠♪♫☺☹'),
  ];
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('رمز'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (n, chars) in groups) ...[
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text(n, style: const TextStyle(fontWeight: FontWeight.w700))),
              Wrap(children: [
                for (final r in {...chars.runes})
                  InkWell(key: Key('wsym_${String.fromCharCode(r)}'), onTap: () => Navigator.pop(ctx, String.fromCharCode(r)), child: SizedBox(width: 42, height: 40, child: Center(child: Text(String.fromCharCode(r), style: const TextStyle(fontSize: 20))))),
              ]),
            ],
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
    ),
  );
}

/// بيانات رسم مكتوبة: أول سطر العناوين، ثم سطر لكل صف، والفاصل جدولة أو ; أو مسافتان.
List<List<String>> parseChartRows(String text) {
  final l = [for (final x in text.split('\n')) if (x.trim().isNotEmpty) [for (final c in x.split(RegExp(r'\t|;|،|\s{2,}|,(?!\d{3}\b)'))) c.trim()]];
  final n = l.fold(0, (m, r) => r.length > m ? r.length : m);
  return [for (final r in l) [...r, ...List.filled(n - r.length, '')]];
}

/// تاريخ اليوم بصيغه المعتادة: (النص، الصيغة).
List<(String, String)> dateChoices(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  const months = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'], days = ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
  return [
    ('${d.year}/${two(d.month)}/${two(d.day)}', 'yyyy/MM/dd'), ('${two(d.day)}/${two(d.month)}/${d.year}', 'dd/MM/yyyy'), ('${d.day} ${months[d.month - 1]} ${d.year}', 'd MMMM yyyy'), //
    ('${days[d.weekday - 1]}، ${d.day} ${months[d.month - 1]} ${d.year}', 'dddd، d MMMM yyyy'), ('${two(d.hour)}:${two(d.minute)}', 'HH:mm'),
  ];
}
