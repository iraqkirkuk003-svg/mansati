import 'package:flutter/services.dart';

import 'archive/archive_text.dart' show westernDigits;

/// خانة أرقام فقط: الأرقام العربية (٠-٩) والفارسية تتحول إلى 0-9 أثناء الكتابة بدل أن تُرفض.
class DigitsInput extends TextInputFormatter {
  const DigitsInput();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final conv = westernDigits(newValue.text);
    if (conv == newValue.text && !RegExp(r'[^0-9]').hasMatch(conv)) return newValue;
    String keep(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');
    final text = keep(conv);
    final at = newValue.selection.end < 0 ? text.length : keep(conv.substring(0, newValue.selection.end.clamp(0, conv.length))).length;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: at));
  }
}
