/// مسار نسبي داخل مجلد البرنامج فقط: يرفض الخروج منه (..) والمسارات المطلقة ومسارات الأقراص (C:).
bool isInsidePath(String rel) {
  final p = rel.replaceAll('\\', '/');
  if (p.isEmpty || p.startsWith('/') || p.contains(':') || p.contains('\x00')) return false;
  return !p.split('/').any((x) => x.trim() == '..');
}
