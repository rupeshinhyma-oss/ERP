import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

import 'secure_store.dart';

/// Stable per-install id + device/app descriptors sent to POST /mobile/devices.
class DeviceIdentity {
  DeviceIdentity(this._store);

  final SecureStore _store;
  String? _installId;
  String appVersion = '0.0.0';
  String buildNumber = '0';
  String platform = Platform.isIOS ? 'ios' : 'android';
  String deviceName = 'Mobile';
  String osVersion = '';

  Future<void> load() async {
    _installId = await _store.read(StoreKeys.installId);
    if (_installId == null || _installId!.length < 8) {
      _installId = const Uuid().v4();
      await _store.write(StoreKeys.installId, _installId);
    }
    try {
      final info = await PackageInfo.fromPlatform();
      appVersion = info.version;
      buildNumber = info.buildNumber;
    } catch (_) {}
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await plugin.androidInfo;
        deviceName = '${a.manufacturer} ${a.model}'.trim();
        osVersion = 'Android ${a.version.release}';
      } else if (Platform.isIOS) {
        final i = await plugin.iosInfo;
        deviceName = i.name;
        osVersion = '${i.systemName} ${i.systemVersion}';
      }
    } catch (_) {}
  }

  String get installId => _installId ?? 'unknown-install';

  Map<String, dynamic> registrationPayload({String? pushToken}) => {
        'device_id': installId,
        'platform': platform,
        'device_name': deviceName,
        'os_version': osVersion,
        'app_version': appVersion,
        if (pushToken != null) 'push_token': pushToken,
      };
}
