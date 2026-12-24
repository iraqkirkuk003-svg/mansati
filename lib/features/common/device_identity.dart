import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/license/license.dart';

const _appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'تجريبي');

/// اسم الجهاز ونوعه حتى المطور يميّزه باللوحة.
Future<DeviceInfo> currentDeviceInfo() async {
  if (Platform.isAndroid) {
    var model = '', release = '';
    try {
      final m = await const MethodChannel('nexa/storage').invokeMapMethod<String, dynamic>('info');
      model = '${m?['model'] ?? ''}'.trim();
      release = '${m?['release'] ?? ''}'.trim();
    } catch (_) {}
    return DeviceInfo(
        name: model.isEmpty ? 'هاتف أندرويد' : model,
        platform: 'android',
        model: release.isEmpty ? model : '$model (أندرويد $release)',
        version: _appVersion);
  }
  final host = Platform.localHostname;
  return DeviceInfo(
      name: Platform.isWindows ? 'ويندوز $host' : '${Platform.operatingSystem} $host',
      platform: Platform.operatingSystem,
      model: Platform.operatingSystemVersion,
      version: _appVersion);
}
