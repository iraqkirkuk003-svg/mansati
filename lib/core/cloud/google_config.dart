/// إعدادات حساب Google لنيكسا (مشروع Google Cloud: mansati).
///
/// - الأندرويد: يتعرف بالحزمة com.mansati.mansati + بصمة SHA-1 لمفتاح التوقيع،
///   ويحتاج معرّف عميل الويب كـ serverClientId.
/// - الويندوز: عميل "Desktop app" بتسجيل عبر المتصفح (loopback).
///   سر عميل سطح المكتب حسب Google مو سر فعلي (ينحط داخل البرامج المثبتة).
class GoogleConfig {
  static const webClientId =
      '770893174725-ghg85tkmtga8eib4lacpahivvtcid5di.apps.googleusercontent.com';
  static const desktopClientId =
      '770893174725-8vc4un55gfrt9lj0jj2kvnq3sn41ski9.apps.googleusercontent.com';
  static const desktopClientSecret = 'GOCSPX-REMOVED';

  /// drive.file = يشوف ويعدل بس الملفات الي نيكسا سوّتها (ما يوصل لباقي ملفاتك).
  static const driveScope = 'https://www.googleapis.com/auth/drive.file';
  static const scopes = ['openid', 'email', driveScope];

  static const backupFolderName = 'نيكسا - نسخ احتياطية';

  /// مجلد النسخ بالاسم القديم (قبل تغيير الاسم لنيكسا) — الاسترجاع يقرا منه هم.
  static const oldBackupFolderName = 'منصتي - نسخ احتياطية';
}
