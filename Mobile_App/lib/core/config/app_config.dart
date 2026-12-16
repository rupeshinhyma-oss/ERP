/// Build-time configuration.  Nothing is hard-coded: every address comes from
/// `--dart-define` / `--dart-define-from-file=env/<name>.json` (see README).
///
/// Only the ERP_Main address is required.  The Inhyma / Yinglima addresses are
/// normally discovered at runtime from ERP_Main (`GET /api/v1/mobile/config`);
/// the optional INHYMA_API_URL / YINGLIMA_API_URL values are used only as a
/// fallback while an older ERP_Main without that endpoint is still deployed.
class AppConfig {
  AppConfig._();

  static const String environment = String.fromEnvironment('APP_ENV', defaultValue: 'production');
  static const String _erpMainApiUrl = String.fromEnvironment('ERP_MAIN_API_URL');
  static const String _inhymaApiUrl = String.fromEnvironment('INHYMA_API_URL');
  static const String _yinglimaApiUrl = String.fromEnvironment('YINGLIMA_API_URL');

  /// Store pages for the "update required / available" prompts (optional).
  static const String playStoreUrl = String.fromEnvironment('PLAY_STORE_URL');
  static const String appStoreUrl = String.fromEnvironment('APP_STORE_URL');

  static String? _runtimeErpMainApiUrl;

  /// Whether a valid `ERP_MAIN_API_URL` was baked in at build time.
  static bool get hasBuildTimeConfig => isValidApiBase(_erpMainApiUrl);

  /// Sets a runtime fallback URL when no build-time `ERP_MAIN_API_URL` was supplied.
  /// Ignored when [hasBuildTimeConfig] is true so production builds remain locked.
  static void setRuntimeErpMainApiUrl(String? raw) {
    if (hasBuildTimeConfig) return;
    final cleaned = raw == null ? '' : cleanApiBase(raw);
    _runtimeErpMainApiUrl = isValidApiBase(cleaned) ? cleaned : null;
  }

  static String get erpMainApiBase {
    final buildTime = cleanApiBase(_erpMainApiUrl);
    if (isValidApiBase(buildTime)) return buildTime;
    return _runtimeErpMainApiUrl ?? '';
  }

  static bool get isConfigured => isValidApiBase(erpMainApiBase);

  static bool get isProduction => environment == 'production';

  /// Build-time fallback addresses keyed by ERP key (empty/invalid entries removed).
  static Map<String, String> get fallbackErpApis => {
        if (isValidApiBase(_inhymaApiUrl)) 'inhyma': cleanApiBase(_inhymaApiUrl),
        if (isValidApiBase(_yinglimaApiUrl)) 'yinglima': cleanApiBase(_yinglimaApiUrl),
      };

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
