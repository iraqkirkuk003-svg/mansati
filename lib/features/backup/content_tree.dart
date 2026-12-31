import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_pick.dart';
import '../../core/archive/archive_text.dart' show arabicKey, showNumber;
import '../../core/cloud/backup_content.dart';
import '../../core/file_kind.dart';

/// بند في محتوى نسخة: مجموعة (وورد، سنة، قسم) أو عنصر يُختار (ملف، شخص، قالب، إضبارة).
class PickNode {
  PickNode({required this.key, required this.title, this.subtitle = '', required this.icon, this.color, this.tag = '', this.tagGood = false, this.locked = false, this.children = const [], this.files = 0, this.persons = 0, this.templates = 0, this.folders = 0, this.docs = 0, this.images = 0, this.bytes = 0});

  /// فريد في الشجرة. مفتاح العنصر: «f:» ملف، «p:» شخص، «t:» قالب، «s» الإعدادات، «a:» إضبارة.
  final String key, title, subtitle, tag;
  final IconData icon;
  final Color? color;

  /// علامة إيجابية (جديد، أُضيف) أو عادية (موجود).
  final bool tagGood;

  /// يُعرض ولا يُختار (موجود هنا ولا معنى لاستعادته).
  final bool locked;
  final List<PickNode> children;
  final int files, persons, templates, folders, docs, images, bytes;

  bool get isGroup => children.isNotEmpty;
  Iterable<PickNode> get leaves => isGroup ? children.expand((c) => c.leaves) : [this];

  /// للبحث: الاسم والرقم بلا فرق في الهمزات والتاء.
  late final String searchKey = arabicKey('$title $subtitle');
}

/// أعداد مجموعة عناصر: «12 ملفاً • 3 أشخاص • 5 أضابير • 40 وثيقة • 82 صورة • 13.8 MB».
class PickTotals {
  PickTotals(Iterable<PickNode> leaves) {
    for (final n in leaves) {
      items++;
      files += n.files;
      persons += n.persons;
      templates += n.templates;
      folders += n.folders;
      docs += n.docs;
      images += n.images;
      bytes += n.bytes;
    }
  }
  int items = 0, files = 0, persons = 0, templates = 0, folders = 0, docs = 0, images = 0, bytes = 0;

  List<(IconData, String)> get parts => [
        if (files > 0) (Icons.insert_drive_file_rounded, counted(files, 'ملف')),
        if (persons > 0) (Icons.person_rounded, counted(persons, 'شخص')),
        if (templates > 0) (Icons.badge_rounded, counted(templates, 'قالب')),
        if (folders > 0) (Icons.folder_rounded, counted(folders, 'إضبارة')),
        if (docs > 0) (Icons.article_rounded, counted(docs, 'وثيقة')),
        if (images > 0) (Icons.image_rounded, counted(images, 'صورة')),
        if (bytes > 0) (Icons.sd_storage_rounded, formatSize(bytes)),
      ];

  @override
  String toString() => parts.map((p) => p.$2).join(' • ');
}

String _date(DateTime? d) => d == null ? '' : ltr('${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}');

const _kindPlural = {
  FileKind.word: 'ملفات وورد', FileKind.excel: 'ملفات إكسل', FileKind.powerpoint: 'عروض بوربوينت', FileKind.pdf: 'ملفات PDF', FileKind.csv: 'ملفات CSV', //
  FileKind.image: 'الصور', FileKind.text: 'ملفات نصية', FileKind.video: 'الفيديو', FileKind.audio: 'الصوت', FileKind.legacyOffice: 'أوفيس قديم', FileKind.unknown: 'ملفات أخرى',
};

/// محتوى نسخة الملفات. [have]: ما هو موجود على هذا الجهاز (عند الاستعادة)، فيُعلَّم «موجود».
/// [prefix] يسبق المفاتيح (لعرض مصدرين معاً في شاشة واحدة).
List<PickNode> backupTree(BackupContent c, {BackupContent? have, String prefix = '', String freshTag = 'ناقص عندك', bool allowAgain = true}) {
  final files = {for (final f in have?.files ?? const <BackupFile>[]) f.id}, persons = {for (final p in have?.persons ?? const <BackupEntry>[]) p.id};
  final temps = {for (final t in have?.templates ?? const <BackupEntry>[]) t.id};
  final restoring = have != null;
  return [
    for (final e in c.byKind.entries)
      PickNode(
        key: '${prefix}k:${e.key.name}',
        title: _kindPlural[e.key]!,
        icon: e.key.icon,
        color: e.key.color,
        children: [
          for (final f in e.value)
            PickNode(
              key: '${prefix}f:${f.id}',
              title: prettyName(f.name),
              subtitle: [formatSize(f.size), if (f.added != null) _date(f.added)].join(' • '),
              icon: e.key.icon,
              color: e.key.color,
              files: 1,
              bytes: f.size,
              tag: !restoring ? '' : (files.contains(f.id) ? 'موجود' : freshTag),
              tagGood: restoring && !files.contains(f.id),
              locked: restoring && !allowAgain && files.contains(f.id),
            ),
        ],
      ),
    if (c.persons.isNotEmpty)
      PickNode(key: '${prefix}k:persons', title: 'ملفات الأشخاص', icon: Icons.people_alt_rounded, children: [
        for (final p in c.persons)
          PickNode(
            key: '${prefix}p:${p.id}',
            title: p.name,
            subtitle: p.files == 0 ? 'الاسم والمعلومات' : 'الاسم والمعلومات، ومرتبط بـ${counted(p.files, 'ملف', gen: true)}',
            icon: Icons.person_rounded,
            persons: 1,
            tag: !restoring ? '' : (persons.contains(p.id) ? 'موجود' : freshTag),
            tagGood: restoring && !persons.contains(p.id),
            locked: persons.contains(p.id),
          ),
      ]),
    if (c.templates.isNotEmpty)
      PickNode(key: '${prefix}k:templates', title: 'قوالب المستمسكات', icon: Icons.badge_rounded, children: [
        for (final t in c.templates)
          PickNode(
            key: '${prefix}t:${t.id}',
            title: t.name,
            icon: Icons.badge_rounded,
            templates: 1,
            tag: !restoring ? '' : (temps.contains(t.id) ? 'موجود' : freshTag),
            tagGood: restoring && !temps.contains(t.id),
            locked: temps.contains(t.id),
          ),
      ]),
    if (c.settings)
      PickNode(key: '${prefix}s', title: 'الإعدادات', subtitle: restoring ? 'الشكل والأرقام. ما ضبطته هنا يبقى كما هو' : 'الشكل والأرقام، بدون الرمز السري', icon: Icons.settings_rounded),
  ];
}

/// محتوى الأرشيف: سنة ← قسم ← إضبارة. [haveDocs] و[haveFolders]: معرّفات الموجود هنا (عند الاستعادة)، و[binned]: وثائق في سلة المحذوفات هنا.
List<PickNode> archiveTree(ArchiveContents c, {Set<String>? haveDocs, Set<String> haveFolders = const {}, Set<String> binned = const {}}) => [
      for (final y in c.years)
        if (y.sections.any((s) => s.folders.isNotEmpty))
          PickNode(key: 'y:${y.id}', title: 'أرشيف سنة ${y.year}', icon: Icons.calendar_month_rounded, children: [
            for (final s in y.sections)
              if (s.folders.isNotEmpty)
                PickNode(key: 'c:${s.id}', title: 'قسم ${s.name}', icon: Icons.apartment_rounded, children: [
                  for (final f in s.folders)
                    () {
                      final fresh = haveDocs == null ? 0 : f.docs.where((d) => !haveDocs.contains(d)).length, bin = f.docs.where(binned.contains).length;
                      return PickNode(
                        key: 'a:${f.id}',
                        title: '${f.name} — ${showNumber(f.number)}',
                        subtitle: f.docs.isEmpty
                            ? 'بلا وثائق'
                            : [
                                if (f.outgoing > 0) counted(f.outgoing, 'وثيقة', adj: 'صادر'),
                                if (f.incoming > 0) counted(f.incoming, 'وثيقة', adj: 'وارد'),
                                if (f.images > 0) counted(f.images, 'صورة'),
                                if (f.bytes > 0) formatSize(f.bytes),
                              ].join(' • '),
                        icon: Icons.folder_rounded,
                        folders: 1,
                        docs: f.docs.length,
                        images: f.images,
                        bytes: f.bytes,
                        tag: haveDocs == null ? '' : (fresh > 0 ? 'ناقص عندك: $fresh' : bin > 0 ? 'في السلة: $bin' : (haveFolders.contains(f.id) || f.docs.isNotEmpty ? 'موجودة' : 'جديدة')),
                        tagGood: fresh > 0,
                      );
                    }(),
                ]),
          ]),
    ];

/// ما اختير من [keys] كاختيار نسخة. [again]: الموجود هنا الذي طُلب نسخه ثانيةً.
BackupPick pickOf(Set<String> keys, {String prefix = '', Set<String> have = const {}}) {
  Set<String> ids(String t) => {for (final k in keys) if (k.startsWith('$prefix$t:')) k.substring(prefix.length + t.length + 1)};
  final files = ids('f');
  return BackupPick(files: files, persons: ids('p'), templates: ids('t'), settings: keys.contains('${prefix}s'), again: files.intersection(have));
}

Set<String> foldersOf(Set<String> keys) => {for (final k in keys) if (k.startsWith('a:')) k.substring(2)};
