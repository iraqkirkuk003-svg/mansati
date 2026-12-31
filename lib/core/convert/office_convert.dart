import 'dart:typed_data';

import '../ooxml/docx_parser.dart';
import '../ooxml/pptx_parser.dart';
import '../ooxml/spreadsheet.dart';
import '../pdf/pdf_layout.dart' show LayoutPara;
import '../pdf/pdf_tables.dart';
import '../tables/docx_builder.dart';
import '../tables/pptx_builder.dart';
import '../tables/table_source.dart' show docxTables;
import '../tables/xlsx_builder.dart';

/// تحويلات بين وورد وإكسل وبوربوينت (على الجهاز، بدون نت).
/// الجداول تنتقل كجداول، والنصوص كفقرات/نقاط.

typedef NamedTable = (String name, List<List<String>> rows);

List<List<String>> _trim(List<List<String>> rows) {
  // نشيل الصفوف الفارغة بالآخر والأعمدة الفارغة باليسار
  final r = [...rows];
  while (r.isNotEmpty && r.last.every((c) => c.trim().isEmpty)) {
    r.removeLast();
  }
  var cols = 0;
  for (final row in r) {
    for (var c = row.length - 1; c >= 0; c--) {
      if (row[c].trim().isNotEmpty) {
        if (c + 1 > cols) cols = c + 1;
        break;
      }
    }
  }
  return [for (final row in r) [for (var c = 0; c < cols; c++) c < row.length ? row[c] : '']];
}

/// أوراق إكسل (xlsx / xls) الظاهرة.
List<NamedTable> spreadsheetTables(Uint8List bytes) {
  final wb = parseSpreadsheet(bytes);
  return [
    for (final s in wb.sheets)
      if (!s.hidden && _trim(s.rows).isNotEmpty) (s.name, _trim(s.rows)),
  ];
}

// ───────── إلى وورد ─────────
Uint8List tablesToDocx(String title, List<NamedTable> tables) => buildDocx(
      title: title,
      sections: [
        for (var i = 0; i < tables.length; i++)
          DocxSection(heading: tables.length > 1 ? tables[i].$1 : '', table: tables[i].$2, newPage: i > 0),
      ],
    );

Uint8List linesToDocx(String title, List<String> lines) => buildDocx(title: title, paragraphs: lines);

/// نص من الذكاء (قراءة صورة) ← أقسام وورد: الجدول المكتوب بخطوط | يصير جدول وورد حقيقي،
/// وسطر الفواصل (| --- |) ينشال، والنص قبله وبعده يبقى فقرات بمكانه.
List<DocxSection> aiTextToSections(String text, {String heading = '', bool newPage = false, void Function(int fixes)? onTableFixes}) {
  final out = <DocxSection>[];
  var paras = <String>[];
  var table = <List<String>>[];
  var first = true;
  void flush() {
    if (paras.isEmpty && table.isEmpty) return;
    out.add(DocxSection(
        heading: first ? heading : '', paragraphs: paras, table: table, newPage: first && newPage));
    first = false;
    paras = [];
    table = [];
  }

  bool isRow(String l) => l.startsWith('|') && l.endsWith('|') && l.length > 1;
  // الأرقام الفارسية (۰-۹) الي يكتبها الذكاء أحياناً ← نفس الأرقام العربية (٠-٩) حتى ما تختلط
  text = text.replaceAllMapped(RegExp('[۰-۹]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0x06F0 + 0x0660));
  for (var raw in text.replaceAll('\r', '').split('\n')) {
    // سطر عادي وراه خلايا فارغة («سري | | |»): الخلايا الفارغة تنشال
    if (!raw.trim().startsWith('|')) raw = raw.replaceFirst(RegExp(r'(\s*\|\s*)+$'), '');
    // التصنيف «سري» تحته خط فالنقاط تختفي ويقراه الذكاء «سرى»
    raw = raw.replaceFirstMapped(RegExp(r'^(\s*(?:\*\*)?\s*)سرى(\s+(?:للغاية|جدا|جداً|وشخصي))?(\s*(?:\*\*)?\s*)$'),
        (m) => '${m[1]}سري${m[2] ?? ''}${m[3]}');
    final l = raw.trim();
    if (l.startsWith('```')) continue; // سياج ``` من الذكاء
    if (isRow(l)) {
      if (RegExp(r'^\|[\s:|-]+\|$').hasMatch(l) && l.contains('-')) continue; // سطر | --- |
      if (table.isEmpty && paras.isNotEmpty) {
        // النص الي قبل الجدول بقسم، والجدول بقسم بعده (حتى يبقى الترتيب)
        out.add(DocxSection(heading: first ? heading : '', paragraphs: paras, newPage: first && newPage));
        first = false;
        paras = [];
      }
      table.add([for (final c in l.substring(1, l.length - 1).split('|')) c.trim()]);
    } else {
      if (table.isNotEmpty) flush();
      paras.add(raw.trimRight());
    }
  }
  flush();
  var fixes = 0;
  for (final s in out) {
    fixes += _attachLoneNumbers(s.table);
    _joinContinuationLines(s.table);
  }
  onTableFixes?.call(fixes);
  // أعمدة متساوية بكل صفوف الجدول
  for (final s in out) {
    var n = 0;
    for (final r in s.table) {
      if (r.length > n) n = r.length;
    }
    for (final r in s.table) {
      while (r.length < n) {
        r.add('');
      }
    }
  }
  return out;
}

bool _numCell(String c) => RegExp(r'^[\s0-9٠-٩.,/%()\-]+$').hasMatch(c);

/// الذكاء أحياناً يكتب رقم الخلية (الدرجة) بصف لحاله فوك كلامه، لأن الرقم بنص ارتفاع الخلية
/// والكلام عدة أسطر. صف بيه أرقام بس، والصف الي وراه بيه كلام = نفس الصف: يندمجون. إذا الرقم
/// انكتب بنفس عمود الكلام، يروح لعمود الدرجة (من عنوان الجدول) أو العمود الي بعده. يرجع كم صف اندمج.
int _attachLoneNumbers(List<List<String>> table) {
  int? gradeCol;
  for (final h in table.take(2)) {
    for (var c = 0; c < h.length && gradeCol == null; c++) {
      if (RegExp('درج|عدد|نسبة|المخصص').hasMatch(h[c])) gradeCol = c;
    }
  }
  var fixes = 0;
  for (var i = 0; i + 1 < table.length; i++) {
    final r = table[i], n = table[i + 1];
    final filled = [for (var c = 0; c < r.length; c++) if (r[c].trim().isNotEmpty) c];
    if (filled.isEmpty || !filled.every((c) => _numCell(r[c]))) continue;
    final nText = [for (var c = 0; c < n.length; c++) if (n[c].trim().isNotEmpty && !_numCell(n[c])) c];
    if (nText.isEmpty) continue;
    bool free(int c) => c >= n.length || n[c].trim().isEmpty;
    final moves = <int, int>{};
    for (final c in filled) {
      if (free(c)) {
        moves[c] = c;
      } else if (filled.length == 1 && nText.contains(c)) {
        // الرقم بعمود الكلام نفسه: لعمود الدرجة أو الي بعده
        final to = gradeCol != null && gradeCol != c && free(gradeCol) ? gradeCol : (free(c + 1) ? c + 1 : null);
        if (to != null) moves[c] = to;
      }
    }
    if (moves.length != filled.length) continue;
    for (final e in moves.entries) {
      while (n.length <= e.value) {
        n.add('');
      }
      n[e.value] = r[e.key];
    }
    table.removeAt(i);
    i--;
    fixes++;
  }
  return fixes;
}

/// بداية بند: «أولاً/ثانياً…/احد عشر»، «أ.» «ب-»، «(١)» «(أ)»، «١.» «٢-»، أو «*».
final _itemStart = RegExp(r'^\s*(\*|[(\[]\s*[0-9٠-٩\u0621-\u064A]{1,3}\s*[)\]]|[0-9٠-٩]{1,3}\s*[.\-)]|[\u0621-\u064A]{1,2}\s*[.\-)]\s|'
    r'(أ|ا)ولا|ثانيا|ثالثا|رابعا|خامسا|سادسا|سابعا|ثامنا|تاسعا|عاشرا|(أ|ا|إ)حد عشر|اثنا عشر|ثلاثة عشر|(أ|ا)ربعة عشر|خمسة عشر|ستة عشر|سبعة عشر|ثمانية عشر|تسعة عشر|عشرون)');

/// الذكاء أحياناً يكتب كل سطر من كلام الخلية بصف لحاله. صف بيه كلام بخلية وحدة بس (بلا أرقام)،
/// وما يبدي ببند جديد، وفوكه صف بيه كلام بنفس العمود = تكملة: ينضم للي فوكه.
void _joinContinuationLines(List<List<String>> table) {
  // بس بجداول الدرجات (بيها عمود درجة)؛ جدول أسماء أو غيره يبقى مثل ما انقرى
  if (!table.take(2).any((r) => r.any((c) => RegExp('درج|المخصص').hasMatch(c)))) return;
  for (var i = 2; i < table.length; i++) {
    final r = table[i];
    final filled = [for (var c = 0; c < r.length; c++) if (r[c].trim().isNotEmpty) c];
    if (filled.length != 1) continue;
    final c = filled.single;
    final v = r[c].trim();
    if (_numCell(v) || _itemStart.hasMatch(v) || RegExp(r'^(ال)?مجموع|الكلي|^المجموع').hasMatch(v)) continue;
    final p = table[i - 1];
    if (c >= p.length || p[c].trim().isEmpty || _numCell(p[c])) continue;
    p[c] = '${p[c].trimRight()} $v';
    table.removeAt(i);
    i--;
  }
}


// ───────── تدقيق درجات البنود (قراءة ثانية مركّزة) ─────────

final _ordinals = RegExp(r'^(?:ا|أ|إ)?(?:ولا|ولاً|حد عشر|ثنا عشر)|^ثاني|^ثالث|^رابع|^خامس|^سادس|^سابع|^ثامن|^تاسع|^عاشر|^ثلاث|^اربع|^أربع|^خمس|^ست|^سبع|^ثمان|^تسع|^عشر');

/// علامة البند بأول الكلام: «رابعا.» «(٣)» «(أ)» «ب.» «هـ.» «احد عشر.» — مفتاح موحّد، أو null.
String? itemMarker(String text) {
  var s = text.trim().replaceAll('*', '').replaceAll('ـ', '').replaceAll(RegExp('[\u064B-\u0652]'), '');
  s = s.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');
  final paren = RegExp(r'^\(\s*([0-9]{1,3}|[\u0621-\u064A]{1,2})\s*\)').firstMatch(s);
  if (paren != null) return '(${_normAr(paren[1]!)})';
  final letter = RegExp(r'^([\u0621-\u064A]{1,2})\s*[.\-]').firstMatch(s);
  if (letter != null) return '${_normAr(letter[1]!)}.';
  final num = RegExp(r'^([0-9]{1,3})\s*[.\-)]').firstMatch(s);
  if (num != null) return '${num[1]}.';
  final word = RegExp(r'^([\u0621-\u064A]+(?:\s+عشر)?)\s*[.\-:،]').firstMatch(s);
  if (word != null && _ordinals.hasMatch(_normAr(word[1]!))) return _normAr(word[1]!).replaceAll(RegExp(r'ا$'), '');
  return null;
}

String _normAr(String s) => s.replaceAll(RegExp('[أإآ]'), 'ا').replaceAll('ة', 'ه').replaceAll('ى', 'ي').replaceAll(RegExp(r'[ًٌٍَُِّْ]'), '').trim();

/// يطابق البنود بالجدول ويه القراءة الثانية (بالترتيب) ويصلّح الدرجة الي انزاحت: البند ياخذ درجته،
/// والسطور التكملة تحته (بدون علامة) تنشال منها الدرجة الي انكتبت بيها غلط. يرجع عدد التصليحات.
int applyItemGrades(List<DocxSection> secs, List<(String, String)> verified) {
  final want = [for (final v in verified) (itemMarker(v.$1), v.$2)].where((e) => e.$1 != null).toList();
  if (want.isEmpty) return 0;
  var wi = 0, fixes = 0;
  for (final s in secs) {
    final tb = s.table;
    if (tb.length < 2) continue;
    final cols = tb.fold<int>(0, (a, r) => r.length > a ? r.length : a);
    // عمود الكلام = أطول كلام بالمتوسط، وعمود الدرجة = من العنوان أو أكثر عمود بيه أرقام
    int? gradeCol;
    for (final h in tb.take(2)) {
      for (var c = 0; c < h.length && gradeCol == null; c++) {
        if (RegExp('درج|المخصص').hasMatch(h[c])) gradeCol = c;
      }
    }
    if (gradeCol == null) continue;
    var textCol = 0, best = -1.0;
    for (var c = 0; c < cols; c++) {
      if (c == gradeCol) continue;
      final avg = tb.skip(1).map((r) => c < r.length ? r[c].length : 0).fold<int>(0, (a, b) => a + b) / tb.length;
      if (avg > best) {
        best = avg;
        textCol = c;
      }
    }
    String cell(List<String> r, int c) => c < r.length ? r[c].trim() : '';
    // الدرجات مثل ما انقرت أول مرة (المقارنة عليها، مو على الي تصلّح بهالدور)
    final orig = [for (final r in tb) _digitsKey(cell(r, gradeCol))];
    final itemRows = [for (var i = 1; i < tb.length; i++) if (itemMarker(cell(tb[i], textCol)) != null) i];
    final fixed = <int, String>{}; // صف البند ← الدرجة الجديدة
    for (var n = 0; n < itemRows.length; n++) {
      final i = itemRows[n];
      final m = itemMarker(cell(tb[i], textCol));
      // البند الجاي بالقراءة الثانية بنفس العلامة (نسمح بتجاوز ٣ لو القراءة الثانية زادت/نقصت بند)
      var k = wi;
      while (k < want.length && k < wi + 4 && want[k].$1 != m) {
        k++;
      }
      if (k >= want.length || want[k].$1 != m) continue;
      wi = k + 1;
      final g = want[k].$2;
      if (g.isEmpty || !_numCell(g) || _digitsKey(g) == orig[i]) continue;
      // انزياح بس: الدرجة الصحيحة لازم تكون مكتوبة بصف قريب (البند الي قبله لحد البند الي بعده وتكملته).
      // رقم ما موجود قريب = القراءتين مختلفات بالرقم نفسه: ما نغيّر، بس الصفحة تنعلّم للمراجعة.
      final from = n > 0 ? itemRows[n - 1] : 1;
      final to = n + 2 < itemRows.length ? itemRows[n + 2] - 1 : tb.length - 1;
      final near = [for (var j = from; j <= to; j++) if (j != i) orig[j]].contains(_digitsKey(g));
      fixes++;
      if (!near) continue;
      final r = tb[i];
      while (r.length <= gradeCol) {
        r.add('');
      }
      r[gradeCol] = g;
      fixed[i] = _digitsKey(g);
    }
    // سطور التكملة (بلا علامة): رقمها الي انتقل لبند قريب تصلّح = منزاح، ينشال
    for (var n = 0; n < itemRows.length; n++) {
      final i = itemRows[n];
      final end = n + 1 < itemRows.length ? itemRows[n + 1] : tb.length;
      final moved = {
        for (var x = n - 2; x <= n + 2; x++)
          if (x >= 0 && x < itemRows.length && fixed.containsKey(itemRows[x])) fixed[itemRows[x]]!,
      };
      if (moved.isEmpty) continue;
      for (var j = i + 1; j < end; j++) {
        final cont = tb[j];
        final others = [for (var c = 0; c < cont.length; c++) if (c != textCol && c != gradeCol && cont[c].trim().isNotEmpty) c];
        if (others.isEmpty && moved.contains(orig[j]) && _numCell(cell(cont, gradeCol))) {
          cont[gradeCol] = '';
          fixes++;
        }
      }
    }
    // صفوف قبل أول بند (تكملة بند من الصفحة/الجدول السابق) ما نلمسها
  }
  return fixes;
}

String _digitsKey(String s) => s.trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');

Uint8List pagesToDocx(String title, List<String> pages) => buildDocx(
      title: title,
      sections: [
        for (var i = 0; i < pages.length; i++)
          DocxSection(
            heading: pages.length > 1 ? 'صفحة ${i + 1}' : '',
            paragraphs: pages[i].split('\n'),
            newPage: i > 0,
          ),
      ],
    );

Uint8List pptxToDocx(String title, PptxPresentation p) => buildDocx(
      title: title,
      sections: [
        for (var i = 0; i < p.slides.length; i++)
          ..._slideSections(i, p.slides[i]),
      ],
    );

List<DocxSection> _slideSections(int i, PptxSlide s) {
  final out = <DocxSection>[];
  final texts = <String>[];
  final tables = <List<List<String>>>[];
  for (final it in s.items) {
    switch (it) {
      case SlideText(:final text, :final isTitle):
        if (!isTitle && text.trim().isNotEmpty) texts.add(text);
      case SlideTable(:final rows):
        tables.add(rows);
      case SlideImage():
        break;
    }
  }
  final head = 'شريحة ${i + 1}${s.title.trim().isEmpty ? '' : ': ${s.title.trim()}'}';
  out.add(DocxSection(heading: head, paragraphs: texts, table: tables.isEmpty ? const [] : tables.first));
  for (final t in tables.skip(1)) {
    out.add(DocxSection(table: t));
  }
  return out;
}

// ───────── إلى إكسل ─────────
Uint8List tablesToXlsx(List<NamedTable> tables) => buildXlsx(
      [for (final t in tables) (_sheetName(t.$1), t.$2)],
      grid: true,
    );

/// صفحات PDF (نص وجداول) ← إكسل: ورقة لكل صفحة بترتيبها، والجدول الممتد على عدة صفحات بالأعمدة نفسها ورقة واحدة.
Uint8List pdfPartsToXlsx(List<List<Object>> pages) {
  final sheets = <(String, List<List<String>>)>[], looks = <int, SheetLook>{};
  final rows = <List<String>>[], table = <int, int>{}, head = <int>{}, title = <int>{}, merges = <(int, int, int, int)>[];
  var from = 0;
  void close(int to) {
    if (rows.isEmpty) return;
    looks[sheets.length] = SheetLook(table: {...table}, head: {...head}, title: {...title}, merges: [...merges]);
    sheets.add((from == to ? 'صفحة ${from + 1}' : 'الصفحات ${from + 1}-${to + 1}', [...rows]));
    for (final x in [rows, merges]) {
      x.clear();
    }
    table.clear();
    head.clear();
    title.clear();
  }

  PageTable? lastTable;
  var headRows = const <String>[];
  for (var i = 0; i < pages.length; i++) {
    final parts = pages[i], first = parts.whereType<PageTable>().firstOrNull;
    // تكملة جدول الصفحة السابقة: أول ما في الصفحة، وبعدد الأعمدة نفسه
    final goes = lastTable != null && first != null && first.colW.length == lastTable.colW.length && parts.indexOf(first) == 0;
    if (!goes) {
      close(i - 1);
      from = i;
    }
    for (final x in parts) {
      if (x is PageTable) {
        var tr = x.rows, drop = 0;
        final more = goes && x == first;
        if (!more) {
          final n = x.cells.where((c) => c.r == 0).fold(1, (a, c) => c.rs > a ? c.rs : a);
          headRows = [for (final r in tr.take(n)) r.join('|')];
          // صف واحد (ترويسة كتاب مثلاً) أو كلام بلا خطوط: ليس له صف عناوين
          if (x.ruled && tr.length > n) head.addAll([for (var r = 0; r < headRows.length; r++) rows.length + r]);
        } else {
          // عناوين مكررة في رأس كل صفحة
          while (drop < headRows.length && drop < tr.length && tr[drop].join('|') == headRows[drop]) {
            drop++;
          }
          // صف انقسم بين الصفحتين: بقيته تلتحق به
          if (drop < tr.length && rows.isNotEmpty && tr[drop].first.isEmpty && tr[drop].where((c) => c.isNotEmpty).length * 2 <= tr[drop].length) {
            for (var c = 0; c < tr[drop].length && c < rows.last.length; c++) {
              if (tr[drop][c].isNotEmpty) rows.last[c] = '${rows.last[c]} ${tr[drop][c]}'.trim();
            }
            drop++;
          }
        }
        final at = rows.length - drop;
        merges.addAll([for (final (r1, c1, r2, c2) in x.merges) if (r1 >= drop) (r1 + at, c1, r2 + at, c2)]);
        tr = tr.sublist(drop);
        if (x.ruled) table.addAll({for (var r = 0; r < tr.length; r++) rows.length + r: x.colW.length});
        rows.addAll(tr);
      } else if (x is LayoutPara) {
        if (x.heading) title.add(rows.length);
        rows.add([x.text]);
      }
    }
    lastTable = parts.isNotEmpty && parts.last is PageTable ? parts.last as PageTable : null;
  }
  close(pages.length - 1);
  return buildXlsx(sheets, looks: looks);
}

/// صفحات PDF ← شرائح: فقرات كل صفحة وجداولها بترتيبها.
Uint8List pdfPartsToPptx(String title, List<List<Object>> pages) {
  final out = <PptSlide>[PptSlide(title: title)];
  for (var i = 0; i < pages.length; i++) {
    var head = 'صفحة ${i + 1}';
    final buf = <String>[];
    void flush() {
      out.addAll(textSlides(head, buf, perSlide: 8));
      buf.clear();
    }

    for (final x in pages[i]) {
      if (x is PageTable) {
        // ترويسة من صف واحد: أسطر لا جدول
        if (x.rows.length < 2) {
          buf.addAll([for (final c in x.rows.first) if (c.trim().isNotEmpty) c.replaceAll('\n', ' · ')]);
          continue;
        }
        flush();
        out.addAll(tableSlides(head, _trim(x.rows)));
      } else if (x is LayoutPara) {
        if (x.heading && x.text.length <= 90) {
          flush();
          head = x.text;
        } else {
          buf.add(x.text);
        }
      }
    }
    flush();
  }
  return buildPptx(out);
}

String _sheetName(String n) {
  final s = n.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
  if (s.isEmpty) return 'ورقة';
  return s.length > 31 ? s.substring(0, 31) : s;
}

/// يكسر سطر نص لأعمدة (تاب، أو فاصلة منقوطة، أو مسافتين أو أكثر).
List<String> splitColumns(String line) {
  if (line.contains('\t')) return line.split('\t').map((c) => c.trim()).toList();
  final parts = line.split(RegExp(r' {2,}|\s*\|\s*'));
  return parts.map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
}

List<List<String>> linesToRows(List<String> lines) =>
    [for (final l in lines) if (l.trim().isNotEmpty) splitColumns(l)];

/// جداول الوورد ← أوراق إكسل. إذا ماكو جداول: الفقرات صف لكل فقرة.
List<NamedTable> docxToTables(Uint8List bytes) {
  final ts = docxTables(bytes);
  final out = <NamedTable>[
    for (var i = 0; i < ts.length; i++)
      if (_trim(ts[i].rows).isNotEmpty) ('جدول ${i + 1}', _trim(ts[i].rows)),
  ];
  // الفقرات (العنوان والنص خارج الجداول) ما تضيع: تروح بورقة "النص" بعد الجداول
  final d = parseDocx(bytes);
  final paras = [
    for (final b in d.blocks)
      if (b is DocParagraph && b.plainText.trim().isNotEmpty) [b.labeledText.trim()],
  ];
  if (paras.isNotEmpty || out.isEmpty) out.add(('النص', paras));
  return out;
}

List<NamedTable> pptxToTables(PptxPresentation p) {
  final text = <List<String>>[
    ['الشريحة', 'العنوان', 'النص'],
    for (var i = 0; i < p.slides.length; i++)
      [
        '${i + 1}',
        p.slides[i].title,
        p.slides[i].items.whereType<SlideText>().where((t) => !t.isTitle).map((t) => t.text).join('\n'),
      ],
  ];
  var n = 0;
  return [
    ('الشرائح', text),
    for (final s in p.slides)
      for (final t in s.items.whereType<SlideTable>()) ('جدول ${++n}', t.rows),
  ];
}

// ───────── إلى بوربوينت ─────────
Uint8List tablesToPptx(String title, List<NamedTable> tables) => buildPptx([
      PptSlide(title: title),
      for (final t in tables) ...tableSlides(tables.length > 1 ? t.$1 : title, t.$2),
    ]);

/// الوورد ← شرائح بنفس الترتيب: كل عنوان أو 8 فقرات شريحة، والجداول شرائح جداول.
Uint8List docxToPptx(String title, Uint8List bytes) {
  final d = parseDocx(bytes);
  final tables = docxTables(bytes);
  final slides = <PptSlide>[PptSlide(title: title)];
  var buf = <String>[];
  var head = title;
  var ti = 0;
  void flush() {
    slides.addAll(textSlides(head, buf, perSlide: 8));
    buf = [];
  }

  for (final b in d.blocks) {
    if (b is DocTable) {
      flush();
      if (ti < tables.length) slides.addAll(tableSlides('$head - جدول ${ti + 1}', _trim(tables[ti].rows)));
      ti++;
    } else if (b is DocParagraph) {
      final t = b.plainText.trim();
      if (t.isEmpty) continue;
      final looksHeading = b.headingLevel > 0 ||
          (t.length <= 60 && b.runs.isNotEmpty && b.runs.every((r) => r.bold || r.text.trim().isEmpty));
      if (looksHeading) {
        flush();
        head = t;
      } else {
        // نقاط الشريحة تغني عن النقطة، والرقم يبقى
        buf.add(RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(b.label) ? '${b.label} $t' : t);
      }
    }
  }
  flush();
  return buildPptx(slides);
}

Uint8List linesToPptx(String title, List<String> lines) => buildPptx([PptSlide(title: title), ...textSlides(title, lines)]);

Uint8List pagesToPptx(String title, List<String> pages) => buildPptx([
      PptSlide(title: title),
      for (var i = 0; i < pages.length; i++) ...textSlides('صفحة ${i + 1}', pages[i].split('\n')),
    ]);
