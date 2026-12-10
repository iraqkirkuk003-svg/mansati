/// قارئ CSV حسب المعيار (RFC 4180): يدعم الحقول بين علامات تنصيص، وأسطر داخل الحقل،
/// ويكتشف الفاصل تلقائياً ( , ; تاب | ).
List<List<String>> parseCsv(String text) {
  if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) text = text.substring(1);
  final delim = detectDelimiter(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == delim) {
      row.add(field.toString());
      field.clear();
    } else if (ch == '\r' || ch == '\n') {
      row.add(field.toString());
      field.clear();
      rows.add(row);
      row = <String>[];
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
    } else {
      field.write(ch);
    }
    i++;
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  // توحيد طول الصفوف
  var maxLen = 0;
  for (final r in rows) {
    if (r.length > maxLen) maxLen = r.length;
  }
  for (final r in rows) {
    while (r.length < maxLen) {
      r.add('');
    }
  }
  return rows;
}

String detectDelimiter(String text) {
  const candidates = [',', ';', '\t', '|'];
  // نفحص أول سطر (خارج علامات التنصيص)
  final counts = {for (final c in candidates) c: 0};
  var inQ = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (ch == '"') inQ = !inQ;
    if (!inQ && (ch == '\n' || ch == '\r')) break;
    if (!inQ && counts.containsKey(ch)) counts[ch] = counts[ch]! + 1;
  }
  var best = ',';
  var bestN = 0;
  counts.forEach((k, v) {
    if (v > bestN) {
      best = k;
      bestN = v;
    }
  });
  return best;
}
