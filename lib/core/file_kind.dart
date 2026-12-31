import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'ar_text.dart';
import 'ole/xls_parser.dart' show isXlsBytes;
import 'ooxml/package.dart';

enum FileKind {
  pdf('PDF', Icons.picture_as_pdf_rounded, Color(0xFFEF4444)),
  word('وورد', Icons.description_rounded, Color(0xFF2563EB)),
  excel('إكسل', Icons.grid_on_rounded, Color(0xFF16A34A)),
  powerpoint('بوربوينت', Icons.slideshow_rounded, Color(0xFFEA580C)),
  csv('CSV', Icons.table_rows_rounded, Color(0xFF0D9488)),
  image('صورة', Icons.image_rounded, Color(0xFFDB2777)),
  text('نص', Icons.notes_rounded, Color(0xFF64748B)),
  video('فيديو', Icons.movie_rounded, Color(0xFF7C3AED)),
  audio('صوت', Icons.audiotrack_rounded, Color(0xFF0891B2)),
  legacyOffice('أوفيس قديم', Icons.history_rounded, Color(0xFFA16207)),
  unknown('ملف', Icons.insert_drive_file_rounded, Color(0xFF6B7280));

  const FileKind(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;

  /// أشهر الصيغ، لتوضيح المطلوب عند اختيار الملفات.
  String get examples => switch (this) {
        pdf => 'PDF',
        word => 'وورد (DOCX)',
        excel => 'إكسل (XLSX أو XLS)',
        powerpoint => 'بوربوينت (PPTX)',
        csv => 'CSV',
        image => 'صورة (JPG أو PNG أو HEIC…)',
        text => 'ملف نصي (TXT)',
        video => 'فيديو (MP4 أو MOV أو MKV أو AVI…)',
        audio => 'صوت (MP3 أو M4A أو WAV…)',
        legacyOffice => 'أوفيس قديم (DOC أو PPT)',
        unknown => 'ملف آخر',
      };

  /// يُطبع من شاشة الطباعة.
  bool get printable => !const {FileKind.video, FileKind.audio, FileKind.legacyOffice, FileKind.unknown}.contains(this);
}

const _images = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif', 'tif', 'tiff'};
const _texts = {'txt', 'log', 'md', 'json', 'xml', 'html', 'htm', 'srt'};
const videoExts = {'mp4', 'm4v', 'mov', 'mkv', 'avi', 'webm', '3gp', 'wmv', 'flv', 'mpg', 'mpeg', 'ts', 'mts'};
const audioExts = {'mp3', 'wav', 'aac', 'm4a', 'flac', 'ogg', 'oga', 'opus', 'wma', 'amr', 'aiff', 'aif'};

/// يحدد نوع الملف من الامتداد، ويتأكد من محتواه إذا الامتداد مفقود أو غلط.
FileKind detectKind(String fileName, Uint8List head) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
  switch (ext) {
    case 'pdf':
      return FileKind.pdf;
    case 'docx' || 'docm' || 'dotx':
      return FileKind.word;
    case 'xlsx' || 'xlsm' || 'xltx' || 'xls' || 'xlt':
      return FileKind.excel;
    case 'pptx' || 'pptm' || 'ppsx':
      return FileKind.powerpoint;
    case 'csv' || 'tsv':
      return FileKind.csv;
    case 'doc' || 'ppt' || 'dot' || 'pps':
      return FileKind.legacyOffice;
  }
  if (_images.contains(ext)) return FileKind.image;
  if (_texts.contains(ext)) return FileKind.text;
  if (videoExts.contains(ext)) return FileKind.video;
  if (audioExts.contains(ext)) return FileKind.audio;
  return sniffKind(head);
}

/// يتعرف على الملف من أول بايتات.
FileKind sniffKind(Uint8List b) {
  bool starts(List<int> sig) {
    if (b.length < sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (b[i] != sig[i]) return false;
    }
    return true;
  }

  if (starts([0x25, 0x50, 0x44, 0x46])) return FileKind.pdf; // %PDF
  if (starts([0x89, 0x50, 0x4E, 0x47]) || starts([0xFF, 0xD8, 0xFF]) ||
      starts([0x47, 0x49, 0x46]) || starts([0x42, 0x4D])) {
    return FileKind.image;
  }
  if (starts([0x52, 0x49, 0x46, 0x46]) && b.length > 12 && b[8] == 0x57 && b[9] == 0x45) {
    return FileKind.image; // WEBP
  }
  // وسائط بلا امتداد (المعرض وبعض البرامج تعطي الملف رقماً بلا امتداد)
  String at(int i, int n) => b.length < i + n ? '' : String.fromCharCodes(b, i, i + n);
  if (at(4, 4) == 'ftyp') {
    final brand = at(8, 4);
    if (const {'heic', 'heix', 'mif1', 'msf1', 'hevc', 'avif'}.contains(brand)) return FileKind.image;
    return brand.startsWith('M4A') || brand.startsWith('M4B') ? FileKind.audio : FileKind.video;
  }
  if (starts([0x1A, 0x45, 0xDF, 0xA3]) || at(0, 4) == 'RIFF' && at(8, 4) == 'AVI ' || at(0, 3) == 'FLV' || starts([0x00, 0x00, 0x01, 0xBA])) return FileKind.video;
  if (at(0, 4) == 'RIFF' && at(8, 4) == 'WAVE' || at(0, 3) == 'ID3' || at(0, 4) == 'OggS' || at(0, 4) == 'fLaC' || at(0, 5) == '#!AMR' || b.length > 1 && b[0] == 0xFF && (b[1] & 0xE6) == 0xE2) return FileKind.audio;
  if (starts([0xD0, 0xCF, 0x11, 0xE0])) return isXlsBytes(b) ? FileKind.excel : FileKind.legacyOffice;
  if (starts([0x50, 0x4B, 0x03, 0x04])) {
    try {
      final pkg = OoxmlPackage(b);
      if (pkg.has('word/document.xml')) return FileKind.word;
      if (pkg.has('xl/workbook.xml')) return FileKind.excel;
      if (pkg.has('ppt/presentation.xml')) return FileKind.powerpoint;
    } catch (_) {}
  }
  return FileKind.unknown;
}

String formatSize(int bytes) {
  if (bytes < 1024) return '\u200F$bytes بايت\u200F';
  if (bytes < 1024 * 1024) return ltr('${(bytes / 1024).toStringAsFixed(1)} KB');
  return ltr('${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB');
}

/// اسم الملف للعرض: "كشف الرواتب 2 (XLSX)" بدل ما ينقلب الامتداد بالكتابة العربية ("xlsx.2").
String prettyName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1 || name.length - dot > 6) return name;
  final ext = name.substring(dot + 1);
  if (!RegExp(r'^[A-Za-z0-9]+$').hasMatch(ext)) return name;
  return '${name.substring(0, dot)} (${ext.toUpperCase()})';
}
