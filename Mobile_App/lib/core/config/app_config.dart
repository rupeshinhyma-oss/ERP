import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Build-time configuration (`--dart-define` / `--dart-define-from-file=env/<name>.json`)
/// with automatic fallback to a bundled `env/production.json` asset when launched via plain `flutter run`.
///
/// Only the ERP_Main address is required. The Inhyma / Yinglima addresses are
/// normally discovered at runtime from ERP_Main (`GET /api/v1/mobile/config`);
/// the optional INHYMA_API_URL / YINGLIMA_API_URL values are used only as a
/// fallback while an older ERP_Main without that endpoint is still deployed.
class AppConfig {
  AppConfig._();

  static const String _envDefine = String.fromEnvironment('APP_ENV', defaultValue: '');
  static const String _erpMainApiUrl = String.fromEnvironment('ERP_MAIN_API_URL');
  static const String _inhymaApiUrl = String.fromEnvironment('INHYMA_API_URL');
  static const String _yinglimaApiUrl = String.fromEnvironment('YINGLIMA_API_URL');
  static const String _playStoreDefine = String.fromEnvironment('PLAY_STORE_URL');
  static const String _appStoreDefine = String.fromEnvironment('APP_STORE_URL');

  @visibleForTesting
  static bool allowBundledEnv = true;

  static bool _bundledLoaded = false;
  static String? _bundledEnv;
  static String? _bundledErpMainApiUrl;
  static String? _bundledInhymaApiUrl;
  static String? _bundledYinglimaApiUrl;
  static String? _bundledPlayStoreUrl;
  static String? _bundledAppStoreUrl;
  static String? _runtimeErpMainApiUrl;

  /// Loads `env/production.json` from bundled assets when `--dart-define-from-file` was not passed.
  /// Safe no-op if the file is missing (e.g. a fresh clone without `env/production.json`).
  static Future<void> loadBundledEnv() async {
    if (!allowBundledEnv || _bundledLoaded || isValidApiBase(_erpMainApiUrl)) return;
    _bundledLoaded = true;
    try {
      final raw = await rootBundle.loadString('env/production.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        applyBundledEnvMap(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Optional asset: ignore if env/production.json wasn't created yet.
    }
  }

  @visibleForTesting
  static void applyBundledEnvMap(Map<String, dynamic> map) {
    String? str(String k) {
      final v = map[k]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    _bundledEnv = str('APP_ENV');
    final mainUrl = str('ERP_MAIN_API_URL');
    _bundledErpMainApiUrl = mainUrl != null && isValidApiBase(mainUrl) ? cleanApiBase(mainUrl) : null;
    final inhUrl = str('INHYMA_API_URL');
    _bundledInhymaApiUrl = inhUrl != null && isValidApiBase(inhUrl) ? cleanApiBase(inhUrl) : null;
    final ylmUrl = str('YINGLIMA_API_URL');
    _bundledYinglimaApiUrl = ylmUrl != null && isValidApiBase(ylmUrl) ? cleanApiBase(ylmUrl) : null;
    _bundledPlayStoreUrl = str('PLAY_STORE_URL');
    _bundledAppStoreUrl = str('APP_STORE_URL');
  }

  @visibleForTesting
  static void resetBundledForTest() {
    _bundledLoaded = false;
    _bundledEnv = null;
    _bundledErpMainApiUrl = null;
    _bundledInhymaApiUrl = null;
    _bundledYinglimaApiUrl = null;
    _bundledPlayStoreUrl = null;
    _bundledAppStoreUrl = null;
  }

  static String get environment {
    if (_envDefine.isNotEmpty) return _envDefine;
    return _bundledEnv ?? 'production';
  }

  /// Store pages for the "update required / available" prompts (optional).
  static String get playStoreUrl => _playStoreDefine.isNotEmpty ? _playStoreDefine : (_bundledPlayStoreUrl ?? '');
  static String get appStoreUrl => _appStoreDefine.isNotEmpty ? _appStoreDefine : (_bundledAppStoreUrl ?? '');

  /// Whether a valid `ERP_MAIN_API_URL` came from `--dart-define` or bundled `env/production.json`.
  static bool get hasBuildTimeConfig => isValidApiBase(_erpMainApiUrl) || isValidApiBase(_bundledErpMainApiUrl ?? '');

  /// Sets a runtime fallback URL when no `ERP_MAIN_API_URL` was supplied via build defines or `env/production.json`.
  static void setRuntimeErpMainApiUrl(String? raw) {
    if (hasBuildTimeConfig) return;
    final cleaned = raw == null ? '' : cleanApiBase(raw);
    _runtimeErpMainApiUrl = isValidApiBase(cleaned) ? cleaned : null;
  }

  static String get erpMainApiBase {
    final buildTime = cleanApiBase(_erpMainApiUrl);
    if (isValidApiBase(buildTime)) return buildTime;
    if (isValidApiBase(_bundledErpMainApiUrl ?? '')) return _bundledErpMainApiUrl!;
    return _runtimeErpMainApiUrl ?? '';
  }

  static bool get isConfigured => isValidApiBase(erpMainApiBase);

  static bool get isProduction => environment == 'production';

  /// Fallback addresses keyed by ERP key (build defines override bundled `env/production.json`).
  static Map<String, String> get fallbackErpApis {
    final inhyma = isValidApiBase(_inhymaApiUrl) ? cleanApiBase(_inhymaApiUrl) : _bundledInhymaApiUrl;
    final yinglima = isValidApiBase(_yinglimaApiUrl) ? cleanApiBase(_yinglimaApiUrl) : _bundledYinglimaApiUrl;
    return {
      if (inhyma != null && isValidApiBase(inhyma)) 'inhyma': inhyma,
      if (yinglima != null && isValidApiBase(yinglima)) 'yinglima': yinglima,
    };
  }

  /// True when [raw] cleans to a valid http/https origin (e.g. `https://example.com`).
  static bool isValidApiBase(String raw) {
    final cleaned = cleanApiBase(raw);
    if (cleaned.isEmpty) return false;
    final uri = Uri.tryParse(cleaned);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.hasAuthority && uri.host.isNotEmpty;
  }

  /// Strips spaces, trailing slashes and a trailing `/api/v1`, so values may be
  /// written either way in the env file.
  static String cleanApiBase(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/api/v1')) s = s.substring(0, s.length - '/api/v1'.length);
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
