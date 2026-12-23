/// Session data models.  Parsed by hand from the backend JSON (no code generation),
/// tolerant of missing fields so an older backend never crashes the app.
library;

String _s(dynamic v, [String fallback = '']) => v == null ? fallback : v.toString();
List<String> _list(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : const [];

/// Which kind of system an ERP target is.
enum ErpKind { controlPlane, spoke }

/// A system the user can switch to: ERP_Main (control plane) or a spoke ERP.
class ErpTarget {
  const ErpTarget({required this.key, required this.name, required this.apiBase, required this.kind, this.webUrl});

  static const controlPlaneKey = 'control-plane';

  final String key;
  final String name;

  /// API origin without `/api/v1`.
  final String apiBase;
  final ErpKind kind;

  /// Web dashboard address (from ERP_Main's landing decision), used to open
  /// modules not yet available in the app in the browser with SSO.
  final String? webUrl;

  String get apiV1 => '$apiBase/api/v1';
  bool get isControlPlane => kind == ErpKind.controlPlane;

  /// Instance ids used by the ERPs' access checks (erp_keys.py), besides the key.
  List<String> get accessKeys => switch (key) {
        'inhyma' => ['inhyma', 'erp-01'],
        'yinglima' => ['yinglima', 'erp-02'],
        _ => [key],
      };

  ErpTarget copyWith({String? webUrl, String? name}) =>
      ErpTarget(key: key, name: name ?? this.name, apiBase: apiBase, kind: kind, webUrl: webUrl ?? this.webUrl);

  Map<String, dynamic> toJson() => {'key': key, 'name': name, 'api_base': apiBase, 'kind': kind.name, 'web_url': webUrl};

  factory ErpTarget.fromJson(Map<String, dynamic> j) => ErpTarget(
        key: _s(j['key']),
        name: _s(j['name']),
        apiBase: _s(j['api_base']),
        kind: j['kind'] == 'controlPlane' ? ErpKind.controlPlane : ErpKind.spoke,
        webUrl: j['web_url']?.toString(),
      );
}

/// ERP_Main's decision about where a person belongs (global_auth/landing.py).
class Landing {
  const Landing({required this.mode, this.targetKey, this.erps = const [], this.controlPlaneUrl});

  /// "admin" | "dashboard" | "single" | "multi"
  final String mode;
  final String? targetKey;
  final List<LandingErp> erps;
  final String? controlPlaneUrl;

  factory Landing.fromJson(Map<String, dynamic> j) {
    final target = j['target'];
    final erps = (j['erps'] is List ? j['erps'] as List : const [])
        .whereType<Map>()
        .map((e) => LandingErp.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    if (target is Map && !erps.any((e) => e.key == _s(target['key']).toLowerCase())) {
      erps.add(LandingErp.fromJson(Map<String, dynamic>.from(target)));
    }
    return Landing(
      mode: _s(j['mode'], 'multi'),
      targetKey: target is Map ? _s(target['key']).toLowerCase() : null,
      erps: erps,
      controlPlaneUrl: j['control_plane_url']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'target': targetKey == null ? null : {'key': targetKey},
        'erps': erps.map((e) => e.toJson()).toList(),
        'control_plane_url': controlPlaneUrl,
      };
}

class LandingErp {
  const LandingErp({required this.key, required this.name, this.url});
  final String key;
  final String name;
  final String? url;
  factory LandingErp.fromJson(Map<String, dynamic> j) =>
      LandingErp(key: _s(j['key']).toLowerCase(), name: _s(j['name']), url: j['url']?.toString());
  Map<String, dynamic> toJson() => {'key': key, 'name': name, 'url': url};
}

/// The one central (ecosystem) login shared by every ERP -- ERP_Main's
/// `/global/ecosystem-session` record.  A session id starting with `ihm-sess-`
/// or `loc-` is local to one ERP (ERP_Main was unreachable at sign-in).
class CentralSession {
  const CentralSession({
    required this.sessionId,
    required this.email,
    required this.displayName,
    required this.role,
    required this.userType,
    required this.allowedErps,
    this.landing,
    this.localOnlyErp,
  });

  final String sessionId;
  final String email;
  final String displayName;

  /// "super_admin" | "admin" | "global_user"
  final String role;

  /// "platform_admin" | "global_user"
  final String userType;
  final List<String> allowedErps;
  final Landing? landing;

  /// Set when the login is local to one ERP (no central session).
  final String? localOnlyErp;

  bool get isLocalOnly => localOnlyErp != null || sessionId.startsWith('ihm-sess-') || sessionId.startsWith('loc-');
  bool get isSuperAdmin => role == 'super_admin';
  bool get hasWildcard => allowedErps.contains('*');

  bool mayUse(ErpTarget target) {
    if (target.isControlPlane) {
      if (isLocalOnly) return false;
      return userType == 'platform_admin' || role == 'super_admin' || role == 'admin' || landing?.mode == 'dashboard' || landing?.mode == 'admin';
    }
    if (isLocalOnly) return localOnlyErp == target.key;
    if (isSuperAdmin || hasWildcard) return true;
    final allowed = allowedErps.map((e) => e.toLowerCase()).toSet();
    return target.accessKeys.any(allowed.contains);
  }

  factory CentralSession.fromJson(Map<String, dynamic> j) => CentralSession(
        sessionId: _s(j['session_id']),
        email: _s(j['email']).toLowerCase(),
        displayName: _s(j['display_name']),
        role: _s(j['role'], 'global_user'),
        userType: _s(j['user_type'], 'global_user'),
        allowedErps: _list(j['allowed_erps']).map((e) => e.toLowerCase()).toList(),
        landing: j['landing'] is Map ? Landing.fromJson(Map<String, dynamic>.from(j['landing'] as Map)) : null,
        localOnlyErp: j['local_only_erp']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'session_id': sessionId,
        'email': email,
        'display_name': displayName,
        'role': role,
        'user_type': userType,
        'allowed_erps': allowedErps,
        'landing': landing?.toJson(),
        'local_only_erp': localOnlyErp,
      };

  CentralSession withLanding(Landing? l, List<String>? allowed) => CentralSession(
        sessionId: sessionId,
        email: email,
        displayName: displayName,
        role: role,
        userType: userType,
        allowedErps: allowed ?? allowedErps,
        landing: l ?? landing,
        localOnlyErp: localOnlyErp,
      );
}

/// Credentials for one ERP.  Spokes rotate `refreshToken`; the control plane has
/// none (it is re-exchanged from the central session instead).
class ErpAuth {
  const ErpAuth({required this.accessToken, this.refreshToken, this.principalType});
  final String accessToken;
  final String? refreshToken;

  /// Control plane only: "global_user" | "platform_admin".
  final String? principalType;

  Map<String, dynamic> toJson() => {'access_token': accessToken, 'refresh_token': refreshToken, 'principal_type': principalType};
  factory ErpAuth.fromJson(Map<String, dynamic> j) => ErpAuth(
        accessToken: _s(j['access_token']),
        refreshToken: j['refresh_token']?.toString(),
        principalType: j['principal_type']?.toString(),
      );
}

/// The signed-in user as seen by ONE system (each ERP has its own user row,
/// roles and permissions).
class UserProfile {
  const UserProfile({
    required this.id,
    required this.displayName,
    required this.username,
    required this.email,
    this.fullName = '',
    this.phone,
    this.employeeCode,
    this.roles = const [],
    this.permissions = const [],
    this.mustChangePassword = false,
    this.platformRole,
    this.hrmsEffectiveModules,
    this.hrmsAssignedLocationIds = const [],
    this.hrmsIsManager = false,
    this.hrmsHasAssignedSiteVisits = false,
    this.crmIsActiveSalesperson = false,
  });

  final String id;
  final String displayName;
  final String fullName;
  final String username;
  final String email;
  final String? phone;
  final String? employeeCode;
  final List<String> roles;
  final List<String> permissions;
  final bool mustChangePassword;

  /// Control plane only: PlatformAdmin role (SUPER_ADMIN, PLATFORM_ADMIN, OPERATOR, AUDITOR).
  final String? platformRole;

  /// Inhyma only (server-computed in /auth/profile): HRMS modules this user may open
  /// (attendance, leave, expenses, site_visits, payroll, assets, setup). `null` when the
  /// server did not send it — the permission policy then falls back to the role rules.
  final List<String>? hrmsEffectiveModules;
  final List<String> hrmsAssignedLocationIds;
  final bool hrmsIsManager;
  final bool hrmsHasAssignedSiteVisits;

  /// Inhyma only: enabled in CRM Salesperson Configuration (opens Leads / Pipelines
  /// without an explicit RBAC grant, unless explicitly denied).
  final bool crmIsActiveSalesperson;

  String get bestName => displayName.isNotEmpty ? displayName : (fullName.isNotEmpty ? fullName : (username.isNotEmpty ? username : email));

  String get initials {
    final parts = bestName.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) return (parts.first[0] + parts.last[0]).toUpperCase();
    return bestName.isEmpty ? 'U' : bestName.substring(0, bestName.length >= 2 ? 2 : 1).toUpperCase();
  }

  factory UserProfile.fromSpoke(Map<String, dynamic> j) => UserProfile(
        id: _s(j['id']),
        displayName: _s(j['display_name']),
        fullName: _s(j['full_name']),
        username: _s(j['username']),
        email: _s(j['email']),
        phone: j['phone']?.toString(),
        employeeCode: j['employee_code']?.toString(),
        roles: _list(j['roles']),
        permissions: _list(j['permissions']),
        mustChangePassword: j['must_change_password'] == true,
        hrmsEffectiveModules: j['hrms_effective_modules'] is List ? _list(j['hrms_effective_modules']) : null,
        hrmsAssignedLocationIds: _list(j['hrms_assigned_location_ids']),
        hrmsIsManager: j['hrms_is_manager'] == true,
        hrmsHasAssignedSiteVisits: j['hrms_has_assigned_site_visits'] == true,
        crmIsActiveSalesperson: j['crm_is_active_salesperson'] == true,
      );

  /// GlobalUser (/global/user-auth/me) or PlatformAdmin (/global/auth/me).
  factory UserProfile.fromControlPlane(Map<String, dynamic> j, {required bool platformAdmin}) => UserProfile(
        id: _s(j['id']),
        displayName: _s(j['display_name'] ?? j['full_name']),
        fullName: _s(j['full_name']),
        username: _s(j['username'] ?? j['email'] ?? j['primary_email']),
        email: _s(j['primary_email'] ?? j['email']),
        roles: [if (j['role'] != null) _s(j['role'])],
        permissions: _list(j['permissions']),
        platformRole: platformAdmin ? _s(j['role']) : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'display_name': displayName,
        'full_name': fullName,
        'username': username,
        'email': email,
        'phone': phone,
        'employee_code': employeeCode,
        'roles': roles,
        'permissions': permissions,
        'must_change_password': mustChangePassword,
        'platform_role': platformRole,
        'hrms_effective_modules': hrmsEffectiveModules,
        'hrms_assigned_location_ids': hrmsAssignedLocationIds,
        'hrms_is_manager': hrmsIsManager,
        'hrms_has_assigned_site_visits': hrmsHasAssignedSiteVisits,
        'crm_is_active_salesperson': crmIsActiveSalesperson,
      };

  factory UserProfile.fromCache(Map<String, dynamic> j) => UserProfile(
        id: _s(j['id']),
        displayName: _s(j['display_name']),
        fullName: _s(j['full_name']),
        username: _s(j['username']),
        email: _s(j['email']),
        phone: j['phone']?.toString(),
        employeeCode: j['employee_code']?.toString(),
        roles: _list(j['roles']),
        permissions: _list(j['permissions']),
        mustChangePassword: j['must_change_password'] == true,
        platformRole: j['platform_role']?.toString(),
        hrmsEffectiveModules: j['hrms_effective_modules'] is List ? _list(j['hrms_effective_modules']) : null,
        hrmsAssignedLocationIds: _list(j['hrms_assigned_location_ids']),
        hrmsIsManager: j['hrms_is_manager'] == true,
        hrmsHasAssignedSiteVisits: j['hrms_has_assigned_site_visits'] == true,
        crmIsActiveSalesperson: j['crm_is_active_salesperson'] == true,
      );
}

class Branding {
  const Branding({required this.companyName, this.logoUrl});
  final String companyName;
  final String? logoUrl;
  Map<String, dynamic> toJson() => {'company_name': companyName, 'logo_url': logoUrl};
  factory Branding.fromJson(Map<String, dynamic> j) =>
      Branding(companyName: _s(j['company_name'], 'ERP'), logoUrl: j['logo_url']?.toString());
}

/// What the app knows about the user inside one system after sign-in.
class ErpBootstrap {
  const ErpBootstrap({
    required this.profile,
    required this.branding,
    this.minAppVersion = '',
    this.latestAppVersion = '',
    this.pushEnabled = false,
  });

  final UserProfile profile;
  final Branding branding;
  final String minAppVersion;
  final String latestAppVersion;
  final bool pushEnabled;

  Map<String, dynamic> toJson() => {
        'profile': profile.toJson(),
        'branding': branding.toJson(),
        'min_app_version': minAppVersion,
        'latest_app_version': latestAppVersion,
        'push_enabled': pushEnabled,
      };

  factory ErpBootstrap.fromCache(Map<String, dynamic> j) => ErpBootstrap(
        profile: UserProfile.fromCache(Map<String, dynamic>.from(j['profile'] as Map)),
        branding: Branding.fromJson(Map<String, dynamic>.from((j['branding'] ?? const {}) as Map)),
        minAppVersion: _s(j['min_app_version']),
        latestAppVersion: _s(j['latest_app_version']),
        pushEnabled: j['push_enabled'] == true,
      );
}
