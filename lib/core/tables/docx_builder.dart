import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../output_style.dart';

String _e(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

bool _isRtl(String s) {
  for (final r in s.runes) {
    if (r >= 0x0590 && r <= 0x08FF) return true;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return false;
  }
  return true;
}

String _para(String text, {bool bold = false, bool center = false, int sizeHalfPt = 24}) {
  text = outDigits(text);
  final rtl = _isRtl(text);
  final lines = text.split('\n');
  final runs = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) runs.write('<w:r><w:br/></w:r>');
    runs.write('<w:r><w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}'
        '<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
        '<w:sz w:val="$sizeHalfPt"/><w:szCs w:val="$sizeHalfPt"/>${rtl ? '<w:rtl/>' : ''}</w:rPr>'
        '<w:t xml:space="preserve">${_e(lines[i])}</w:t></w:r>');
  }
  return '<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}${center ? '<w:jc w:val="center"/>' : ''}</w:pPr>$runs</w:p>';
}

/// قسم بملف وورد: عنوان فرعي + فقرات + جدول، ويبدأ بصفحة جديدة إذا تريد.
class DocxSection {
  DocxSection({this.heading = '', this.paragraphs = const [], this.table = const [], this.newPage = false});
  final String heading;
  final List<String> paragraphs;
  final List<List<String>> table;
  final bool newPage;
}

void _writeTable(StringBuffer body, List<List<String>> table) {
  if (table.isNotEmpty) {
    final cols = table.fold<int>(0, (a, r) => r.length > a ? r.length : a);
    final rtl = table.any((r) => r.any((c) => c.trim().isNotEmpty && _isRtl(c)));
    final colW = (9600 / (cols == 0 ? 1 : cols)).floor();
    body.write('<w:tbl><w:tblPr>${rtl ? '<w:bidiVisual/>' : ''}<w:tblW w:w="5000" w:type="pct"/>'
        '<w:tblBorders>${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((b) => '<w:$b w:val="single" w:sz="4" w:space="0" w:color="000000"/>').join()}</w:tblBorders>'
        '</w:tblPr><w:tblGrid>${List.filled(cols, '<w:gridCol w:w="$colW"/>').join()}</w:tblGrid>');
    for (var r = 0; r < table.length; r++) {
      body.write('<w:tr>');
      for (var c = 0; c < cols; c++) {
        final v = c < table[r].length ? table[r][c] : '';
        body.write('<w:tc><w:tcPr><w:tcW w:w="$colW" w:type="dxa"/>'
            '${r == 0 ? '<w:shd w:val="clear" w:color="auto" w:fill="D9D9D9"/>' : ''}</w:tcPr>'
            '${_para(v, bold: r == 0, center: true, sizeHalfPt: 22)}</w:tc>');
      }
      body.write('</w:tr>');
    }
    body.write('</w:tbl>');
    body.write('<w:p/>');
  }
}

/// ينشئ ملف وورد: عنوان (اختياري) + فقرات + جدول (الصف الأول عناوين) + أقسام إضافية.
Uint8List buildDocx({
  String title = '',
  List<String> paragraphs = const [],
  List<List<String>> table = const [],
  List<DocxSection> sections = const [],
}) {
  final body = StringBuffer();
  if (title.isNotEmpty) body.write(_para(title, bold: true, center: true, sizeHalfPt: 32));
  for (final p in paragraphs) {
    body.write(_para(p));
  }
  _writeTable(body, table);
  for (final sec in sections) {
    if (sec.newPage) body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    if (sec.heading.isNotEmpty) body.write(_para(sec.heading, bold: true, sizeHalfPt: 28));
    for (final p in sec.paragraphs) {
      body.write(_para(p));
    }
    _writeTable(body, sec.table);
  }

  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>');
  add('word/document.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="709" w:footer="709" w:gutter="0"/>'
      '<w:bidi/></w:sectPr></w:body></w:document>');
  return ZipEncoder().encodeBytes(a);
}
