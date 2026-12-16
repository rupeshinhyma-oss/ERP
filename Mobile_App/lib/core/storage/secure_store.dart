import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Secrets (tokens, saved password) live in the OS keystore / keychain via
/// flutter_secure_storage.  Non-secret preferences live in SharedPreferences.
class SecureStore {
  SecureStore({FlutterSecureStorage? secure}) : _secure = secure ?? const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

  final FlutterSecureStorage _secure;
  SharedPreferences? _prefs;

  Future<SharedPreferences> get prefs async => _prefs ??= await SharedPreferences.getInstance();

  Future<String?> read(String key) async {
    try {
      return await _secure.read(key: key);
    } catch (_) {
      return null; // corrupted keystore entry (e.g. after a backup restore) -> treat as missing
    }
  }

  Future<void> write(String key, String? value) async {
    if (value == null) {
      await _secure.delete(key: key);
    } else {
      await _secure.write(key: key, value: value);
    }
  }

  Future<Map<String, dynamic>?> readJson(String key) async {
    final raw = await read(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeJson(String key, Map<String, dynamic>? value) => write(key, value == null ? null : jsonEncode(value));

  Future<void> deleteByPrefix(String prefix) async {
    final all = await _secure.readAll();
    for (final key in all.keys.where((k) => k.startsWith(prefix))) {
      await _secure.delete(key: key);
    }
  }

  // ---- non-secret preferences ----
  Future<String?> getPref(String key) async => (await prefs).getString(key);
  Future<void> setPref(String key, String? value) async {
    final p = await prefs;
    if (value == null) {
      await p.remove(key);
    } else {
      await p.setString(key, value);
    }
  }

  Future<bool> getFlag(String key, {bool fallback = false}) async => (await prefs).getBool(key) ?? fallback;
  Future<void> setFlag(String key, bool value) async => (await prefs).setBool(key, value);
}

/// Storage keys in one place.
class StoreKeys {
  StoreKeys._();
  static const central = 'session.central';

  /// ERP_Main's signed session cookie (`ihm_eco_sid=...`) that authorizes session checks, sign-out
  /// and exchange codes for THIS login.
  static const centralCookie = 'session.central_cookie';
  static String erpAuth(String erpKey) => 'session.erp.$erpKey';
  static const erpAuthPrefix = 'session.erp.';
  static const lastErp = 'session.last_erp';
  static const loginIdentifier = 'login.identifier';
  static const loginPassword = 'login.password';
  static const rememberMe = 'login.remember';
  static const biometricLock = 'security.biometric_lock';
  static const installId = 'device.install_id';
  static const mobileConfigCache = 'cache.mobile_config';
  static const erpMainApiOverride = 'config.erp_main_api_url';
  static const themeMode = 'ui.theme_mode';
}
