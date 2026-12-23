import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/network/live_events.dart';
import '../../../core/network/offline.dart';
import '../../../core/providers.dart';
import '../../../core/session/models.dart';
import '../../../core/storage/secure_store.dart';
import '../../../core/utils/version.dart';
import '../data/ecosystem_api.dart';
import '../data/erp_auth_handler.dart';
import 'session_state.dart';

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// Owns sign-in, ERP switching and token lifecycles for the whole app.
///
/// Flow (identical to the web ecosystem):
///  1. Email -> ERP_Main login (global user, then platform admin) + ecosystem session.
///     Username / phone (or email unknown to ERP_Main) -> each ERP's own /auth/login,
///     which opens the same central session.
///  2. ERP_Main's landing decision picks where to go (single ERP / dashboard / choose).
///  3. Switching to another ERP = SSO handover with the central session; to ERP_Main = exchange.
///  4. Signing out revokes the central session (all ERPs) and each ERP's own session.
class SessionController extends Notifier<SessionState> {
  late SecureStore _store;
  late EcosystemApi _api;
  DateTime? _lastCentralCheck;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<List<ConnectivityResult>>? _netSub;
  Timer? _flushTimer;
  bool _flushing = false;

  /// ERP_Main access token of this login (if any): also authorizes ERP_Main session calls.
  String? _centralToken;

  @override
  SessionState build() {
    _store = ref.read(secureStoreProvider);
    _api = ref.read(ecosystemApiProvider);
    _api.onSessionCookie = (cookie) => unawaited(_store.write(StoreKeys.centralCookie, cookie));
    _api.centralBearer = () => _centralToken;
    ref.onDispose(() {
      _tokenSub?.cancel();
      _netSub?.cancel();
      _flushTimer?.cancel();
    });
    return const SessionState.initial();
  }

  // =================================================================== start-up
  Future<void> start() async {
    await AppConfig.loadBundledEnv();
    if (!AppConfig.hasBuildTimeConfig) {
      final savedUrl = await _store.getPref(StoreKeys.erpMainApiOverride);
      AppConfig.setRuntimeErpMainApiUrl(savedUrl);
    }
    if (!AppConfig.isConfigured) {
      state = state.copyWith(status: SessionStatus.misconfigured);
      return;
    }
    final device = ref.read(deviceIdentityProvider);
    await device.load();
    await OfflineStore.instance.load();
    _netSub ??= Connectivity().onConnectivityChanged.listen((r) {
      if (r.any((c) => c != ConnectivityResult.none)) {
        OfflineStore.instance.emit(const OfflineEvent(OfflineEventKind.online));
        flushOffline();
      }
    });
    _flushTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (OfflineStore.instance.pendingCount > 0) flushOffline();
    });
    final push = ref.read(pushServiceProvider);
    unawaited(push.init().then((_) {
      _tokenSub ??= push.tokenChanges.listen((_) => _registerAllDevices());
      _registerAllDevices();
    }));

    final targets = await _loadTargets();
    state = state.copyWith(targets: targets);

    _api.sessionCookie = await _store.read(StoreKeys.centralCookie);
    final cpAuth = await _store.readJson(StoreKeys.erpAuth(ErpTarget.controlPlaneKey));
    _centralToken = cpAuth == null ? null : ErpAuth.fromJson(cpAuth).accessToken;

    final saved = await _store.readJson(StoreKeys.central);
    if (saved == null) {
      state = state.copyWith(status: SessionStatus.signedOut);
      return;
    }
    var central = CentralSession.fromJson(saved);
    var offline = false;
    if (!central.isLocalOnly) {
      try {
        final live = await _verifyCentral(central);
        if (live == null) {
          await _clearLocal();
          state = state.copyWith(status: SessionStatus.signedOut, clearCentral: true, notice: 'Your session has ended. Please sign in again.');
          return;
        }
        central = live;
        await _store.writeJson(StoreKeys.central, central.toJson());
      } on ApiException catch (e) {
        offline = e.isOffline || e.isServerError; // fail-open, exactly like the web
      }
    }
    state = state.copyWith(central: central, targets: _withWebUrls(targets, central), offline: offline);

    final target = await _initialTarget(central);
    if (target == null) {
      state = state.copyWith(status: SessionStatus.choosingErp);
      return;
    }
    try {
      await _activate(target, allowCached: true);
      state = state.copyWith(status: SessionStatus.ready);
    } on ApiException catch (e) {
      if (e.isUnauthorized) {
        await _clearLocal();
        state = state.copyWith(status: SessionStatus.signedOut, clearCentral: true, notice: e.message);
      } else {
        state = state.copyWith(status: SessionStatus.choosingErp, notice: e.message);
      }
    }
  }

  /// ERP API addresses: ERP_Main /mobile/config (cached for cold starts), else build-time fallbacks.
  Future<List<ErpTarget>> _loadTargets() async {
    final controlPlane = ErpTarget(
      key: ErpTarget.controlPlaneKey,
      name: 'ERP Dashboard',
      apiBase: AppConfig.erpMainApiBase,
      kind: ErpKind.controlPlane,
    );
    final spokes = <ErpTarget>[];
    Map<String, dynamic>? config;
    try {
      config = await _api.mobileConfig();
      await _store.writeJson(StoreKeys.mobileConfigCache, config);
    } on ApiException catch (e) {
      debugPrint('mobile/config unavailable (${e.statusCode}): using cache / build-time fallback');
      config = await _store.readJson(StoreKeys.mobileConfigCache);
    }
    final erps = config?['erps'];
    if (erps is List) {
      for (final e in erps.whereType<Map>()) {
        final api = AppConfig.cleanApiBase('${e['api_url'] ?? ''}');
        if (!AppConfig.isValidApiBase(api)) continue;
        spokes.add(ErpTarget(key: '${e['key']}'.toLowerCase(), name: '${e['name'] ?? e['key']}', apiBase: api, kind: ErpKind.spoke));
      }
    }
    AppConfig.fallbackErpApis.forEach((key, api) {
      if (!spokes.any((s) => s.key == key)) {
        spokes.add(ErpTarget(key: key, name: key == 'inhyma' ? 'Inhyma ERP' : 'Yinglima ERP', apiBase: api, kind: ErpKind.spoke));
      }
    });
    return [controlPlane, ...spokes];
  }

  List<ErpTarget> _withWebUrls(List<ErpTarget> targets, CentralSession central) {
    final landing = central.landing;
    if (landing == null) return targets;
    return targets.map((t) {
      if (t.isControlPlane) return landing.controlPlaneUrl == null ? t : t.copyWith(webUrl: landing.controlPlaneUrl);
      final match = landing.erps.where((e) => e.key == t.key).toList();
      if (match.isEmpty) return t;
      return t.copyWith(webUrl: match.first.url, name: match.first.name.isNotEmpty ? match.first.name : null);
    }).toList();
  }

  Future<ErpTarget?> _initialTarget(CentralSession central, {ErpTarget? preferred}) async {
    final allowed = state.targets.where(central.mayUse).toList();
    if (preferred != null && allowed.any((t) => t.key == preferred.key)) return preferred;
    if (central.localOnlyErp != null) return _find(central.localOnlyErp!);
    final last = await _store.getPref(StoreKeys.lastErp);
    if (last != null && allowed.any((t) => t.key == last)) return _find(last);
    final landing = central.landing;
    if (landing != null) {
      if (landing.mode == 'single' && landing.targetKey != null && _find(landing.targetKey!) != null) return _find(landing.targetKey!);
      if ((landing.mode == 'dashboard' || landing.mode == 'admin') && allowed.any((t) => t.isControlPlane)) return _find(ErpTarget.controlPlaneKey);
    }
    final spokes = allowed.where((t) => !t.isControlPlane).toList();
    if (allowed.length == 1) return allowed.first;
    if (spokes.length == 1 && !allowed.any((t) => t.isControlPlane)) return spokes.first;
    return null; // let the user choose
  }

  ErpTarget? _find(String key) {
    for (final t in state.targets) {
      if (t.key == key) return t;
    }
    return null;
  }

  // ===================================================================== login
  Future<void> login(String identifier, String password, {required bool remember}) async {
    final id = identifier.trim();
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      if (state.targets.isEmpty) state = state.copyWith(targets: await _loadTargets());
      CentralSession? central;
      ErpTarget? firstTarget;
      SpokeLoginResult? spokeResult;
      ApiException? lastError;

      // 1) Email or phone number -> ERP_Main (control plane) first, like the web control-plane login.
      //    Usernames go straight to the ERPs (ERP_Main does not know them and rate-limits sign-ins).
      if (_isCentralIdentifier(id)) {
        try {
          central = await _centralLogin(id, password);
        } on ApiException catch (e) {
          if (e.isOffline || e.isServerError) {
            lastError = e; // ERP_Main down: still try the ERPs directly below
          } else {
            lastError = e;
          }
        }
      }

      // 2) Username / phone, or ERP_Main didn't know the email -> each ERP's own login.
      if (central == null) {
        for (final target in state.targets.where((t) => !t.isControlPlane)) {
          try {
            final r = await _api.spokeLogin(target, id, password);
            spokeResult = r;
            firstTarget = target;
            central = await _centralFromSpokeLogin(target, r);
            break;
          } on ApiException catch (e) {
            lastError = _preferInformative(lastError, e);
          }
        }
      }

      if (central == null) {
        throw lastError ?? ApiException(message: 'Invalid credentials.', statusCode: 401);
      }

      await _store.writeJson(StoreKeys.central, central.toJson());
      await _store.setFlag(StoreKeys.rememberMe, remember);
      await _store.setPref(StoreKeys.loginIdentifier, remember ? id : null);
      await _store.write(StoreKeys.loginPassword, remember ? password : null);

      final targets = _withWebUrls(state.targets, central);
      state = state.copyWith(central: central, targets: targets, contexts: const {}, clearActive: true);

      if (firstTarget != null && spokeResult != null) {
        await _persistAuth(firstTarget.key, spokeResult.auth);
      }
      final target = await _initialTarget(central, preferred: firstTarget);
      if (target == null) {
        state = state.copyWith(status: SessionStatus.choosingErp, busy: false);
        return;
      }
      await _activate(target, freshProfile: spokeResult?.profile);
      state = state.copyWith(status: SessionStatus.ready, busy: false);
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.message);
      rethrow;
    }
  }

  static bool _isCentralIdentifier(String id) {
    if (id.contains('@')) return true;
    final digits = id.replaceAll(RegExp(r'\D'), '');
    return RegExp(r'^\+?[\d\s\-().]+$').hasMatch(id) && digits.length >= 7;
  }

  ApiException _preferInformative(ApiException? previous, ApiException next) {
    // A "wrong password" from one ERP is more useful than "user not found" from another.
    if (previous == null) return next;
    if (next.isOffline && !previous.isOffline) return previous;
    return next.isUnauthorized || next.isForbidden ? next : previous;
  }

  Future<CentralSession?> _centralLogin(String identifier, String password) async {
    CentralLoginResult result;
    try {
      result = await _api.globalUserLogin(identifier, password);
    } on ApiException catch (e) {
      if (e.isOffline || e.isServerError) rethrow;
      result = await _api.platformAdminLogin(identifier, password); // throws if also wrong
    }
    // The ERP_Main token authorizes the session calls below; establish also sets the session cookie.
    _centralToken = result.accessToken;
    CentralSession? central = await _api.establish(email: identifier, password: password, existingSessionId: result.sessionId);
    central ??= result.sessionId.isEmpty ? null : await _api.verify(result.sessionId);
    if (central == null) {
      _centralToken = null;
      return null;
    }
    await _persistAuth(ErpTarget.controlPlaneKey, ErpAuth(accessToken: result.accessToken, principalType: result.principalType));
    return central;
  }

  Future<CentralSession> _centralFromSpokeLogin(ErpTarget target, SpokeLoginResult r) async {
    final sid = r.sessionId ?? '';
    if (sid.isNotEmpty && r.sessionMode != 'local' && !_isLocalSessionId(sid)) {
      // Bind ERP_Main's session cookie for this login (the web does the same right after an ERP
      // sign-in), so the app may check, switch with and sign out of the central session.
      CentralSession? bound;
      try {
        var code = r.centralExchangeCode;
        code ??= await _api.spokeExchangeCode(target, r.auth.accessToken, sid);
        final email = (r.centralEmail ?? r.profile?.email ?? '').toLowerCase();
        if (code.isNotEmpty && email.isNotEmpty) bound = await _api.bindCentral(sessionId: sid, email: email, exchangeCode: code);
      } on ApiException catch (e) {
        debugPrint('Could not bind the ERP_Main session cookie: ${e.message}');
      }
      try {
        final live = await _api.verify(sid);
        if (live != null) return live;
      } on ApiException {
        // ERP_Main unreachable or the check was refused: fall through
      }
      if (bound != null) return bound;
    }
    final p = r.profile;
    return CentralSession(
      sessionId: sid.isEmpty ? 'loc-${DateTime.now().millisecondsSinceEpoch}' : sid,
      email: (p?.email ?? '').toLowerCase(),
      displayName: p?.bestName ?? '',
      role: 'global_user',
      userType: 'global_user',
      allowedErps: [target.key],
      localOnlyErp: target.key,
    );
  }

  // ================================================================ switching
  Future<void> selectErp(String key) async {
    final target = _find(key);
    if (target == null) return;
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      await _activate(target);
      state = state.copyWith(status: SessionStatus.ready, busy: false);
    } on ApiException catch (e) {
      state = state.copyWith(busy: false, notice: e.message);
      rethrow;
    }
  }

  /// Re-reads profile & permissions of the active ERP (pull-to-refresh on home).
  Future<void> refreshActive() async {
    final ctx = state.active;
    if (ctx == null) return;
    final bootstrap = await _loadBootstrap(ctx.target, ctx.api, ctx.handler);
    _putContext(ctx.withBootstrap(bootstrap));
    _checkVersion(bootstrap);
  }

  Future<void> _activate(ErpTarget target, {bool allowCached = false, UserProfile? freshProfile}) async {
    final central = state.central;
    if (central == null) throw ApiException(message: 'Please sign in.', statusCode: 401);
    if (!central.mayUse(target)) {
      throw ApiException(message: 'You do not have access to ${target.name}.', statusCode: 403);
    }

    final existing = state.contexts[target.key];
    if (existing != null && existing.bootstrap != null) {
      state = state.copyWith(activeKey: target.key);
      if (target.isControlPlane) {
        LiveEvents.instance.disconnect();
      } else {
        LiveEvents.instance.connect(erpKey: target.key, apiBase: target.apiBase, token: () => existing.handler.accessToken, userId: existing.profile?.id);
      }
      await _store.setPref(StoreKeys.lastErp, target.key);
      return;
    }

    final storedJson = await _store.readJson(StoreKeys.erpAuth(target.key));
    final ErpAuth auth = storedJson != null ? ErpAuth.fromJson(storedJson) : await _signInTo(target, central);
    if (storedJson == null) await _persistAuth(target.key, auth);

    final handler = _makeHandler(target, auth);
    final api = ApiClient(
      apiV1: target.apiV1,
      auth: handler,
      clientTag: 'erp-mobile/${ref.read(deviceIdentityProvider).appVersion}',
      offlineKey: target.key,
    );

    ErpBootstrap bootstrap;
    try {
      bootstrap = await _loadBootstrap(target, api, handler);
      state = state.copyWith(offline: false);
    } on ApiException catch (e) {
      final cached = allowCached ? await _cachedBootstrap(target.key) : null;
      if (cached == null || !(e.isOffline || e.isServerError)) rethrow;
      bootstrap = cached;
      state = state.copyWith(offline: true);
    }

    final ctx = ErpContext(target: target, api: api, handler: handler, bootstrap: bootstrap);
    _putContext(ctx);
    state = state.copyWith(activeKey: target.key);
    await _store.setPref(StoreKeys.lastErp, target.key);
    _checkVersion(bootstrap);
    if (!target.isControlPlane) {
      unawaited(_registerDevice(ctx));
      LiveEvents.instance.connect(erpKey: target.key, apiBase: target.apiBase, token: () => handler.accessToken, userId: bootstrap.profile.id);
    } else {
      LiveEvents.instance.disconnect();
    }
    unawaited(flushOffline());
  }

  void _putContext(ErpContext ctx) {
    state = state.copyWith(contexts: {...state.contexts, ctx.target.key: ctx});
  }

  /// New credentials for a system from the central session (no password needed).
  Future<ErpAuth> _signInTo(ErpTarget target, CentralSession central) async {
    if (central.isLocalOnly) {
      throw ApiException(
        message: 'ERP_Main could not be reached when you signed in, so only ${central.localOnlyErp ?? 'one ERP'} is available. Sign in again to switch.',
        statusCode: 403,
      );
    }
    if (target.isControlPlane) return _controlPlaneSignIn(central);
    final r = await _api.handover(target, central);
    return r.auth;
  }

  static bool _isLocalSessionId(String sid) =>
      sid.startsWith('loc-') || sid.startsWith('ihm-sess-') || sid.startsWith('ylm-sess-') || sid.startsWith('local-');

  /// ERP_Main sign-in from the central session: a single-use exchange code, then /exchange.
  Future<ErpAuth> _controlPlaneSignIn(CentralSession central) async {
    final code = await _mintExchangeCode(central);
    return _api.exchange(central, code);
  }

  /// A single-use ERP_Main exchange code for this login: from ERP_Main itself (session cookie /
  /// ERP_Main token), else asked for by an ERP the user is signed in to.
  Future<String> _mintExchangeCode(CentralSession central) async {
    ApiException? last;
    try {
      return await _api.centralExchangeCode(central.sessionId);
    } on ApiException catch (e) {
      if (e.isOffline || e.isServerError) rethrow;
      last = e;
    }
    for (final ctx in state.contexts.values.where((c) => !c.target.isControlPlane)) {
      try {
        final d = await ctx.api.post('/auth/ecosystem-exchange-code', body: {'session_id': central.sessionId});
        final code = d is Map ? '${d['exchange_code'] ?? ''}' : '';
        if (code.isNotEmpty) return code;
      } on ApiException catch (e) {
        last = e;
      }
    }
    for (final t in state.targets.where((t) => !t.isControlPlane && !state.contexts.containsKey(t.key))) {
      final stored = await _store.readJson(StoreKeys.erpAuth(t.key));
      if (stored == null) continue;
      try {
        return await _api.spokeExchangeCode(t, ErpAuth.fromJson(stored).accessToken, central.sessionId);
      } on ApiException catch (e) {
        last = e;
      }
    }
    throw last ?? ApiException(message: 'Could not confirm your ERP_Main session.', statusCode: 401);
  }

  /// GET the central session; when ERP_Main refuses the check (no valid cookie / token on this
  /// phone, e.g. right after an app update) bind the cookie again through an exchange code and retry.
  Future<CentralSession?> _verifyCentral(CentralSession central) async {
    try {
      return await _api.verify(central.sessionId);
    } on ApiException catch (e) {
      if (!e.isUnauthorized) rethrow;
    }
    final code = await _mintExchangeCode(central); // throws (keeps the user signed in) if impossible
    await _api.bindCentral(sessionId: central.sessionId, email: central.email, exchangeCode: code);
    return _api.verify(central.sessionId);
  }

  ErpAuthHandler _makeHandler(ErpTarget target, ErpAuth auth) {
    return ErpAuthHandler(
      target: target,
      auth: auth,
      renewer: (current) async {
        final central = state.central;
        if (target.isControlPlane) {
          // ERP_Main tokens last 30 minutes: renew while the central session is live, else
          // sign in again from the central session with an exchange code.
          try {
            return await _api.centralRefresh(current);
          } on ApiException catch (e) {
            if (!(e.isUnauthorized || e.isForbidden || e.isNotFound)) rethrow;
          }
          if (central == null || central.isLocalOnly) return null;
          try {
            return await _controlPlaneSignIn(central);
          } on ApiException catch (e) {
            if (e.isUnauthorized || e.isForbidden) return null;
            rethrow;
          }
        }
        final refresh = current.refreshToken;
        if (refresh != null && refresh.isNotEmpty) {
          try {
            return await _api.spokeRefresh(target, refresh);
          } on ApiException catch (e) {
            if (!(e.isUnauthorized || e.isForbidden)) rethrow;
          }
        }
        // Refresh token rejected: silent re-sign-in through the central session.
        if (central == null || central.isLocalOnly) return null;
        try {
          return (await _api.handover(target, central)).auth;
        } on ApiException catch (e) {
          if (e.isUnauthorized || e.isForbidden) return null;
          rethrow;
        }
      },
      onChanged: (updated) async {
        await _persistAuth(target.key, updated);
        LiveEvents.instance.refreshToken();
      },
      onLost: () => _onAuthLost(target.key),
    );
  }

  Future<void> _persistAuth(String key, ErpAuth auth) {
    if (key == ErpTarget.controlPlaneKey) _centralToken = auth.accessToken;
    return _store.writeJson(StoreKeys.erpAuth(key), auth.toJson());
  }

  void _onAuthLost(String key) {
    if (state.status != SessionStatus.ready) return;
    unawaited(_clearLocal().then((_) {
      state = SessionState(
        status: SessionStatus.signedOut,
        targets: state.targets,
        notice: 'Your session has ended. Please sign in again.',
      );
    }));
  }

  Future<ErpBootstrap> _loadBootstrap(ErpTarget target, ApiClient api, ErpAuthHandler handler) async {
    ErpBootstrap bootstrap;
    if (target.isControlPlane) {
      final principal = handler.auth.principalType ?? 'global_user';
      final profile = await _api.controlPlaneMe(api, principal);
      bootstrap = ErpBootstrap(profile: profile, branding: const Branding(companyName: 'ERP Dashboard'));
    } else {
      try {
        final d = Map<String, dynamic>.from(await api.get('/mobile/bootstrap') as Map);
        final versions = Map<String, dynamic>.from((d['app_version'] ?? const {}) as Map);
        bootstrap = ErpBootstrap(
          profile: UserProfile.fromSpoke(Map<String, dynamic>.from(d['profile'] as Map)),
          branding: Branding.fromJson(Map<String, dynamic>.from((d['branding'] ?? const {}) as Map)),
          minAppVersion: '${versions['min_supported'] ?? ''}',
          latestAppVersion: '${versions['latest'] ?? ''}',
          pushEnabled: d['push_enabled'] == true,
        );
      } on ApiException catch (e) {
        if (!e.isNotFound) rethrow;
        // Backend without the mobile module yet: same data from the web endpoints.
        final profile = UserProfile.fromSpoke(Map<String, dynamic>.from(await api.get('/auth/profile') as Map));
        Branding branding = Branding(companyName: target.name);
        try {
          branding = Branding.fromJson(Map<String, dynamic>.from(await api.get('/organizations/public', skipAuth: true) as Map));
        } catch (_) {}
        bootstrap = ErpBootstrap(profile: profile, branding: branding);
      }
    }
    await _store.writeJson('cache.bootstrap.${target.key}', bootstrap.toJson());
    return bootstrap;
  }

  Future<ErpBootstrap?> _cachedBootstrap(String key) async {
    final j = await _store.readJson('cache.bootstrap.$key');
    if (j == null) return null;
    try {
      return ErpBootstrap.fromCache(j);
    } catch (_) {
      return null;
    }
  }

  void _checkVersion(ErpBootstrap b) {
    final current = ref.read(deviceIdentityProvider).appVersion;
    final need = updateNeed(current: current, minSupported: b.minAppVersion, latest: b.latestAppVersion);
    if (need != state.update) state = state.copyWith(update: need);
  }

  // ============================================================ devices / push
  Future<void> _registerDevice(ErpContext ctx) async {
    final device = ref.read(deviceIdentityProvider);
    final token = ref.read(pushServiceProvider).token;
    try {
      await ctx.api.post('/mobile/devices', body: device.registrationPayload(pushToken: token));
    } on ApiException catch (e) {
      if (!e.isNotFound) debugPrint('Device registration failed for ${ctx.target.key}: ${e.message}');
    }
  }

  void _registerAllDevices() {
    for (final ctx in state.contexts.values) {
      if (!ctx.target.isControlPlane) unawaited(_registerDevice(ctx));
    }
  }

  // ================================================================== app life
  /// Called when the app returns to the foreground: confirm the central login still exists
  /// (signed out elsewhere / user disabled by an admin), at most once a minute.
  Future<void> onResume() async {
    final central = state.central;
    if (central == null || central.isLocalOnly || state.status != SessionStatus.ready) return;
    final now = DateTime.now();
    if (_lastCentralCheck != null && now.difference(_lastCentralCheck!) < const Duration(minutes: 1)) return;
    _lastCentralCheck = now;
    try {
      final live = await _verifyCentral(central);
      if (live == null) {
        await _clearLocal();
        state = SessionState(status: SessionStatus.signedOut, targets: state.targets, notice: 'You were signed out. Please sign in again.');
      } else {
        final updated = live;
        await _store.writeJson(StoreKeys.central, updated.toJson());
        state = state.copyWith(central: updated, targets: _withWebUrls(state.targets, updated), offline: false);
      }
    } on ApiException catch (e) {
      // Fail open: offline / ERP_Main down, or the check could not be authorized from this phone.
      if (e.isOffline || e.isServerError) state = state.copyWith(offline: true);
    }
  }

  void clearNotice() => state = state.copyWith(clearNotice: true);

  /// Saves a runtime ERP_Main address when the app was launched without `--dart-define-from-file`.
  Future<void> configureServerUrl(String rawUrl) async {
    final cleaned = AppConfig.cleanApiBase(rawUrl);
    if (!AppConfig.isValidApiBase(cleaned)) {
      throw ApiException(message: 'Enter a valid URL starting with http:// or https://');
    }
    await _store.setPref(StoreKeys.erpMainApiOverride, cleaned);
    AppConfig.setRuntimeErpMainApiUrl(cleaned);
    _api.reset();
    state = const SessionState.initial();
    await start();
  }

  /// Clears a runtime ERP_Main address override and returns to setup.
  Future<void> clearServerUrl() async {
    if (AppConfig.hasBuildTimeConfig) return;
    await _store.setPref(StoreKeys.erpMainApiOverride, null);
    AppConfig.setRuntimeErpMainApiUrl(null);
    _api.reset();
    await _clearLocal();
    state = const SessionState(status: SessionStatus.misconfigured);
  }

  /// Sends writes saved while offline, oldest first, for every ERP the user is signed in to.
  /// A write the server rejects (validation, permission, workflow) is kept as "failed" for the user to see.
  Future<void> flushOffline() async {
    final store = OfflineStore.instance;
    if (_flushing || store.pendingCount == 0) return;
    _flushing = true;
    var sent = 0;
    var failed = 0;
    try {
      for (final w in store.queue.where((q) => q.status == 'pending').toList()) {
        final ctx = state.contexts[w.erpKey];
        if (ctx == null) continue; // replayed when the user opens that ERP
        try {
          await ctx.api.replay(w);
          store.remove(w.id);
          sent++;
        } on ApiException catch (e) {
          if (e.isOffline) break;
          store.markFailed(w, e.message);
          failed++;
        }
      }
    } finally {
      _flushing = false;
    }
    if (sent > 0) store.emit(OfflineEvent(OfflineEventKind.flushed, count: sent));
    if (failed > 0) store.emit(OfflineEvent(OfflineEventKind.failed, count: failed));
    if (sent > 0) state = state.copyWith(offline: false);
  }

  /// "Forgot password": sent to every ERP (the server answers the same whether or not the account exists).
  Future<void> requestPasswordReset(String identifier) async {
    if (state.targets.isEmpty) state = state.copyWith(targets: await _loadTargets());
    for (final t in state.targets.where((t) => !t.isControlPlane)) {
      try {
        await _api.spoke(t).post('/auth/forgot-password', body: {'identifier': identifier}, skipAuth: true);
      } catch (_) {}
    }
  }

  // =================================================================== sign-out
  /// Signs out of every ERP (global single sign-out, like the web's logout).
  Future<void> logout() async {
    state = state.copyWith(busy: true);
    final central = state.central;
    for (final ctx in state.contexts.values) {
      try {
        if (ctx.target.isControlPlane) {
          final admin = ctx.handler.auth.principalType == 'platform_admin';
          await ctx.api.post(admin ? '/global/auth/logout' : '/global/user-auth/logout', body: const {});
        } else {
          await ctx.api.post('/auth/logout', body: {'refresh_token': ctx.handler.auth.refreshToken ?? ''});
        }
      } catch (_) {}
    }
    if (central != null) {
      try {
        await _api.revokeCentral(central.sessionId);
      } catch (_) {}
    }
    await _clearLocal();
    state = SessionState(status: SessionStatus.signedOut, targets: state.targets);
  }

  Future<void> _clearLocal() async {
    LiveEvents.instance.disconnect();
    // Another employee may sign in next on this phone: drop this user's cached screens and unsent writes.
    for (final key in state.contexts.keys) {
      OfflineStore.instance.clearFor(key);
    }
    OfflineStore.instance.clearQueue();
    await _store.write(StoreKeys.central, null);
    _api.sessionCookie = null;
    _centralToken = null;
    await _store.write(StoreKeys.centralCookie, null);
    await _store.deleteByPrefix(StoreKeys.erpAuthPrefix);
    await _store.deleteByPrefix('cache.bootstrap.');
  }

  /// Saved credentials for the login form (only when "Remember me" was ticked).
  Future<({String identifier, String password, bool remember})> savedLogin() async {
    final remember = await _store.getFlag(StoreKeys.rememberMe, fallback: true);
    return (
      identifier: await _store.getPref(StoreKeys.loginIdentifier) ?? '',
      password: remember ? (await _store.read(StoreKeys.loginPassword) ?? '') : '',
      remember: remember,
    );
  }

  /// Whether a module can be opened in the web app for [erpKey].
  bool hasWebLink(String erpKey) {
    final target = _find(erpKey);
    return target != null && state.central != null && (target.webUrl ?? '').isNotEmpty && Uri.tryParse(target.webUrl!) != null;
  }

  /// SSO link to open a module in the web app (for modules not yet in the mobile app). Built when
  /// tapped: the handover goes in the URL fragment (#sso_handover=, never sent to servers or logs) and,
  /// for ERP_Main, carries a fresh single-use exchange code (valid about a minute).
  Future<Uri?> webLink(String erpKey, String path) async {
    final target = _find(erpKey);
    final central = state.central;
    if (target == null || central == null || target.webUrl == null || target.webUrl!.isEmpty) return null;
    final base = Uri.tryParse(target.webUrl!);
    if (base == null) return null;
    final page = base.replace(path: path.isEmpty ? base.path : path);
    if (central.isLocalOnly) return page;
    String? code;
    if (target.isControlPlane) {
      try {
        code = await _mintExchangeCode(central);
      } on ApiException catch (e) {
        debugPrint('No ERP_Main exchange code for the web link: ${e.message}');
      }
    }
    final token = EcosystemApi.buildHandoverToken(central, exchangeCode: code);
    return page.replace(fragment: 'sso_handover=${Uri.encodeQueryComponent(token)}');
  }
}
