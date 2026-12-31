import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// كل مجلدات الجهاز في مجلد مؤقت واحد (للاختبار).
class FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  FakePaths(this.d);
  final String d;
  @override
  Future<String?> getApplicationSupportPath() async => d;
  @override
  Future<String?> getApplicationDocumentsPath() async => d;
  @override
  Future<String?> getDownloadsPath() async => d;
  @override
  Future<String?> getTemporaryPath() async => d;
}
