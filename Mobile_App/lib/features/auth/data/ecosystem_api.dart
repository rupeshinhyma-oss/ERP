import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/session/models.dart';

/// Result of POST /global/user-auth/login or /global/auth/login.
class CentralLoginResult {
  const CentralLoginResult({required this.accessToken, required this.sessionId, required this.principalType});
  final String accessToken;
  final String sessionId;
  final String principalType; // global_user | platform_admin
}

/// Result of a spoke sign-in (password login or SSO handover).
class SpokeLoginResult {
  const SpokeLoginResult({
    required this.auth,
    required this.profile,
    this.sessionId,
    this.sessionMode,
    this.centralExchangeCode,
    this.centralEmail,
  });
  final ErpAuth auth;
  final UserProfile? profile;
  final String? sessionId;
  final String? sessionMode; // central | local

  /// Single-use code (≈60 s) from a direct ERP sign-in that lets the app bind ERP_Main's session
  /// cookie for this login (POST /global/ecosystem-session/exchange with bind_only).
  final String? centralExchangeCode;
  final String? centralEmail;
}

/// Unauthenticated calls to ERP_Main (control plane) and the spokes' auth endpoints.
/// Exactly the endpoints the web apps use -- no mobile-only auth backend.
class EcosystemApi {
  EcosystemApi({ApiClient? central}) : _injectedCentral = central {
    if (_injectedCentral != null) {
      _injectedCentral.dio.interceptors.add(InterceptorsWrapper(onRequest: _attachSessionAuth, onResponse: _captureCookie));
    }
  }

  final ApiClient? _injectedCentral;
  ApiClient? _central;
  String? _centralApiV1;
  final Map<String, ApiClient> _spokeClients = {};

  /// Lazily builds the ERP_Main client so constructing [EcosystemApi] never crashes
  /// when the app starts unconfigured (e.g. without `--dart-define-from-file`).
  ApiClient get central {
    if (_injectedCentral != null) return _injectedCentral;
    final base = AppConfig.erpMainApiBase;
    if (!AppConfig.isValidApiBase(base)) {
      throw ApiException(message: 'ERP_Main server address is not configured.');
    }
    final apiV1 = '$base/api/v1';
    if (_central == null || _centralApiV1 != apiV1) {
      _centralApiV1 = apiV1;
      _central = ApiClient(apiV1: apiV1)
        ..dio.interceptors.add(InterceptorsWrapper(onRequest: _attachSessionAuth, onResponse: _captureCookie));
    }
    return _central!;
  }

  void reset() {
    _central = null;
    _centralApiV1 = null;
    _spokeClients.clear();
  }

  // ------------------------------------------------------- ERP_Main session auth
  // ERP_Main only answers session checks, sign-out and exchange codes for the session's owner
  // (BUG-003): an ERP_Main token for that session, or its signed HttpOnly cookie. The app keeps
  // that cookie itself (no browser cookie jar) and sends it on /global/ecosystem-session calls.

  /// `name=value` of ERP_Main's session cookie, or null.
  String? sessionCookie;

  /// Called whenever ERP_Main sets or clears the cookie, so it can be stored securely.
  void Function(String? cookie)? onSessionCookie;

  /// Current ERP_Main access token (if the user holds one): a second way to authorize session calls.
  String? Function()? centralBearer;

  static bool _isSessionPath(String path) => path.contains('/global/ecosystem-session');

  void _attachSessionAuth(RequestOptions o, RequestInterceptorHandler h) {
    if (_isSessionPath(o.path)) {
      final cookie = sessionCookie;
      if (cookie != null && cookie.isNotEmpty) o.headers['Cookie'] = cookie;
      final bearer = centralBearer?.call();
      if (!o.headers.containsKey('Authorization') && bearer != null && bearer.isNotEmpty) {
        o.headers['Authorization'] = 'Bearer $bearer';
      }
    }
    h.next(o);
  }

  void _captureCookie(Response<dynamic> r, ResponseInterceptorHandler h) {
    if (_isSessionPath(r.requestOptions.path)) {
      for (final raw in r.headers.map['set-cookie'] ?? const <String>[]) {
        final parts = raw.split(';').map((e) => e.trim()).toList();
        final pair = parts.first;
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;
        final name = pair.substring(0, eq);
        if (!name.startsWith('ihm_eco')) continue; // ECOSYSTEM_SESSION_COOKIE_NAME (default ihm_eco_sid)
        final value = pair.substring(eq + 1).replaceAll('"', '');
        final cleared = value.isEmpty || parts.any((a) => a.toLowerCase() == 'max-age=0');
        sessionCookie = cleared ? null : '$name=$value';
        onSessionCookie?.call(sessionCookie);
      }
    }
    h.next(r);
  }

  ApiClient spoke(ErpTarget target) {
    if (!AppConfig.isValidApiBase(target.apiBase)) {
      throw ApiException(message: '${target.name} server address is invalid.');
    }
    final existing = _spokeClients[target.key];
    if (existing != null && existing.apiV1 == target.apiV1) return existing;
    return _spokeClients[target.key] = ApiClient(apiV1: target.apiV1);
  }

  // ---------------------------------------------------------------- discovery
  /// GET /mobile/config on ERP_Main: API address of every connected ERP.
  Future<Map<String, dynamic>> mobileConfig() async {
    final data = await central.get('/mobile/config', skipAuth: true);
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  // ---------------------------------------------------------------- ERP_Main
  /// Email or phone number (ERP_Main accepts either as `identifier`).
  Future<CentralLoginResult> globalUserLogin(String identifier, String password) async {
    final d = await central.post('/global/user-auth/login',
        body: {'identifier': identifier, 'email': identifier, 'password': password}, skipAuth: true);
    return CentralLoginResult(accessToken: '${d['access_token']}', sessionId: '${d['session_id'] ?? ''}', principalType: 'global_user');
  }

  Future<CentralLoginResult> platformAdminLogin(String identifier, String password) async {
    final d = await central.post('/global/auth/login',
        body: {'identifier': identifier, 'email': identifier, 'password': password}, skipAuth: true);
    return CentralLoginResult(accessToken: '${d['access_token']}', sessionId: '${d['session_id'] ?? ''}', principalType: 'platform_admin');
  }

  /// POST /global/auth/refresh -- swaps an (expired) ERP_Main token for a fresh one while the
  /// central session is live (tokens last 30 minutes; the session lasts much longer).
  Future<ErpAuth> centralRefresh(ErpAuth current) async {
    final d = await _raw(() => central.dio.post<dynamic>('/global/auth/refresh',
        options: Options(headers: {'Authorization': 'Bearer ${current.accessToken}'}, extra: {'skipAuth': true})));
    return ErpAuth(accessToken: '${d['access_token']}', principalType: '${d['principal_type'] ?? current.principalType ?? 'global_user'}');
  }

  /// POST /global/ecosystem-session/establish -- the shared session + landing decision.
  /// Sets ERP_Main's session cookie for this login.
  Future<CentralSession?> establish({required String email, String? password, String? existingSessionId}) async {
    try {
      final d = await central.post('/global/ecosystem-session/establish',
          body: {
            'email': email,
            if (password != null) 'password': password,
            'source_erp': ErpTarget.controlPlaneKey,
            if (existingSessionId != null && existingSessionId.isNotEmpty) 'existing_session_id': existingSessionId,
          },
          skipAuth: true);
      if (d is Map && (d['session_id'] ?? '').toString().isNotEmpty) {
        return CentralSession.fromJson(Map<String, dynamic>.from(d));
      }
    } on ApiException catch (e) {
      if (e.isServerError || e.isOffline) rethrow;
    }
    return null;
  }

  /// GET /global/ecosystem-session/{id} (authorized by the session cookie or an ERP_Main token;
  /// a 401 means this phone cannot prove the session, NOT that it ended).  Returns null when ERP_Main says the session
  /// ended; throws [ApiException] (offline) when ERP_Main cannot be reached, so the
  /// caller can stay signed in (fail-open, like the web).
  Future<CentralSession?> verify(String sessionId) async {
    final d = await central.get('/global/ecosystem-session/$sessionId', skipAuth: true);
    if (d is! Map) return null;
    if (d['active'] != true) {
      if (d['transient_error'] == true) {
        throw ApiException(message: 'ERP_Main is temporarily unavailable.', isNetwork: true);
      }
      return null;
    }
    return CentralSession.fromJson(Map<String, dynamic>.from(d));
  }

  /// POST /global/ecosystem-session/exchange-code -- single-use code (≈60 s) for this login,
  /// authorized by the session cookie or an ERP_Main token.
  Future<String> centralExchangeCode(String sessionId) async {
    final d = await central.post('/global/ecosystem-session/exchange-code', body: {'session_id': sessionId}, skipAuth: true);
    return '${d['exchange_code']}';
  }

  /// POST /auth/ecosystem-exchange-code on an ERP -- the same code, asked for by the ERP on the
  /// user's behalf (needs that ERP's access token).
  Future<String> spokeExchangeCode(ErpTarget target, String accessToken, String sessionId) async {
    final d = await _raw(() => spoke(target).dio.post<dynamic>('/auth/ecosystem-exchange-code',
        data: {'session_id': sessionId}, options: Options(headers: {'Authorization': 'Bearer $accessToken'}, extra: {'skipAuth': true})));
    return '${d['exchange_code']}';
  }

  /// POST /global/ecosystem-session/exchange -- ERP_Main token for the central session.
  /// Needs a single-use [exchangeCode] bound to this session and email.
  Future<ErpAuth> exchange(CentralSession session, String exchangeCode) async {
    final d = await central.post('/global/ecosystem-session/exchange',
        body: {'session_id': session.sessionId, 'email': session.email, 'exchange_code': exchangeCode}, skipAuth: true);
    return ErpAuth(accessToken: '${d['access_token']}', principalType: '${d['principal_type'] ?? 'global_user'}');
  }

  /// Same call with `bind_only`: after signing in directly to an ERP, binds ERP_Main's session
  /// cookie for this login without an ERP_Main sign-in. Returns the session ERP_Main confirmed
  /// (without the landing decision; [verify] adds that).
  Future<CentralSession?> bindCentral({required String sessionId, required String email, required String exchangeCode}) async {
    final d = await central.post('/global/ecosystem-session/exchange',
        body: {'session_id': sessionId, 'email': email, 'exchange_code': exchangeCode, 'bind_only': true}, skipAuth: true);
    final s = d is Map ? d['session'] : null;
    if (s is! Map || (s['session_id'] ?? '').toString().isEmpty) return null;
    return CentralSession.fromJson(Map<String, dynamic>.from(s));
  }

  /// A call made with its own Authorization header (not the client's token handling).
  static Future<Map<String, dynamic>> _raw(Future<Response<dynamic>> Function() send) async {
    try {
      return _data(await send());
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  static Map<String, dynamic> _data(Response<dynamic> r) {
    final body = r.data;
    if (body is Map && body['success'] == false) throw ApiException.fromBody(r.statusCode, body);
    final d = ApiClient.unwrap(body);
    return d is Map ? Map<String, dynamic>.from(d) : const {};
  }

  Future<UserProfile> controlPlaneMe(ApiClient authed, String principalType) async {
    final isAdmin = principalType == 'platform_admin';
    final d = await authed.get(isAdmin ? '/global/auth/me' : '/global/user-auth/me');
    return UserProfile.fromControlPlane(Map<String, dynamic>.from(d as Map), platformAdmin: isAdmin);
  }

  /// Global single sign-out: ends THIS login in every ERP (authorized by the session cookie /
  /// ERP_Main token).
  Future<void> revokeCentral(String sessionId) async {
    if (sessionId.isEmpty || sessionId.startsWith('ihm-sess-') || sessionId.startsWith('loc-')) return;
    await central.post('/global/ecosystem-session/$sessionId/revoke', skipAuth: true);
  }

  // ---------------------------------------------------------------- spokes
  Future<SpokeLoginResult> spokeLogin(ErpTarget target, String identifier, String password) async {
    final d = await spoke(target).post('/auth/login', body: {'identifier': identifier, 'password': password}, skipAuth: true);
    return _spokeResult(d);
  }

  /// Same handover token the web builds (ERP_Main ssoBridge.ts), verified by the spoke
  /// against ERP_Main within 10 minutes.
  static String buildHandoverToken(CentralSession s, {String? displayName, String? exchangeCode}) {
    final payload = {
      'role': s.role.isEmpty ? 'global_user' : s.role,
      'user': (displayName ?? s.displayName).isNotEmpty ? (displayName ?? s.displayName) : s.email.split('@').first,
      'email': s.email,
      'session_id': s.sessionId,
      'allowed_erps': s.allowedErps.isEmpty ? ['*'] : s.allowedErps,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'sig': 'ihm_erp_sso_v1',
      if (exchangeCode != null && exchangeCode.isNotEmpty) 'exchange_code': exchangeCode,
    };
    return base64.encode(utf8.encode(jsonEncode(payload)));
  }

  Future<SpokeLoginResult> handover(ErpTarget target, CentralSession session) async {
    final d = await spoke(target).post('/auth/sso-handover',
        body: {'email': session.email, 'sso_token': buildHandoverToken(session), 'target_erp': target.key}, skipAuth: true);
    return _spokeResult(d);
  }

  /// POST /auth/refresh -- rotates the refresh token (single use).
  Future<ErpAuth> spokeRefresh(ErpTarget target, String refreshToken) async {
    final d = await spoke(target).post('/auth/refresh', body: {'refresh_token': refreshToken}, skipAuth: true);
    return ErpAuth(accessToken: '${d['access_token']}', refreshToken: '${d['refresh_token']}');
  }

  SpokeLoginResult _spokeResult(dynamic d) {
    final m = Map<String, dynamic>.from(d as Map);
    return SpokeLoginResult(
      auth: ErpAuth(accessToken: '${m['access_token']}', refreshToken: m['refresh_token']?.toString()),
      profile: m['user'] is Map ? UserProfile.fromSpoke(Map<String, dynamic>.from(m['user'] as Map)) : null,
      sessionId: m['session_id']?.toString(),
      sessionMode: m['session_mode']?.toString(),
      centralExchangeCode: (m['central_exchange_code'] ?? '').toString().isEmpty ? null : m['central_exchange_code'].toString(),
      centralEmail: (m['central_email'] ?? '').toString().isEmpty ? null : m['central_email'].toString(),
    );
  }
}
