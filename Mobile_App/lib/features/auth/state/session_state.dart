import '../../../core/network/api_client.dart';
import '../../../core/permissions/permission_policy.dart';
import '../../../core/session/models.dart';
import '../../../core/utils/version.dart';
import '../data/erp_auth_handler.dart';

enum SessionStatus { starting, misconfigured, signedOut, choosingErp, ready }

/// Everything the app holds for one system the user is signed in to.
class ErpContext {
  ErpContext({required this.target, required this.api, required this.handler, this.bootstrap})
      : policy = PermissionPolicy.forErp(target.key);

  final ErpTarget target;
  final ApiClient api;
  final ErpAuthHandler handler;
  final ErpBootstrap? bootstrap;
  final PermissionPolicy policy;

  UserProfile? get profile => bootstrap?.profile;

  bool can(String? code) => profile != null && policy.has(profile!, code);
  bool canAny(Iterable<String> codes) => profile != null && policy.hasAny(profile!, codes);
  bool get isSuperAdmin => profile != null && policy.isSuperAdmin(profile!);

  /// Inhyma HRMS approver (web Leave / Expenses / Attendance pages): reporting manager (server flag
  /// hrms_is_manager), a manager role, or an approve permission for [module] ('leave', 'expenses',
  /// 'attendance'). The server still decides which requests each approver actually sees.
  bool isHrmsApprover([String? module]) {
    final p = profile;
    if (p == null) return false;
    if (isSuperAdmin || p.hrmsIsManager) return true;
    final roles = p.roles.map((r) => r.toLowerCase());
    if (roles.any((r) => r == 'admin' || r == 'manager' || r == 'department_manager')) return true;
    return canAny([
      'hrms.manage',
      'hrms.approve',
      'hrms:approval',
      if (module != null) 'hrms.$module.approve',
      if (module == 'expenses') 'hrms.expense.approve',
      if (module == null) ...['hrms.leave.approve', 'hrms.expenses.approve', 'hrms.attendance.approve'],
    ]);
  }

  /// Inhyma `Auth.isActiveSalesperson(scope)` ('leads' or 'pipelines'); always false elsewhere.
  bool isActiveSalesperson([String? scope]) {
    final p = profile, pol = policy;
    return p != null && pol is InhymaPermissionPolicy && pol.isActiveSalesperson(p, scope);
  }

  ErpContext withBootstrap(ErpBootstrap b) => ErpContext(target: target, api: api, handler: handler, bootstrap: b);
}

class SessionState {
  const SessionState({
    required this.status,
    this.central,
    this.targets = const [],
    this.contexts = const {},
    this.activeKey,
    this.busy = false,
    this.notice,
    this.update = UpdateNeed.none,
    this.offline = false,
  });

  const SessionState.initial() : this(status: SessionStatus.starting);

  final SessionStatus status;
  final CentralSession? central;

  /// Every system the app knows about (control plane first, then spokes).
  final List<ErpTarget> targets;
  final Map<String, ErpContext> contexts;
  final String? activeKey;
  final bool busy;

  /// One-shot message for the user (e.g. "Your session ended").
  final String? notice;
  final UpdateNeed update;

  /// True while the backend could not be reached and cached data is shown.
  final bool offline;

  ErpContext? get active => activeKey == null ? null : contexts[activeKey];

  /// Systems this user may switch to (ERP_Main's allowed-ERP list / landing).
  List<ErpTarget> get availableTargets {
    final c = central;
    if (c == null) return const [];
    return targets.where(c.mayUse).toList();
  }

  SessionState copyWith({
    SessionStatus? status,
    CentralSession? central,
    bool clearCentral = false,
    List<ErpTarget>? targets,
    Map<String, ErpContext>? contexts,
    String? activeKey,
    bool clearActive = false,
    bool? busy,
    String? notice,
    bool clearNotice = false,
    UpdateNeed? update,
    bool? offline,
  }) =>
      SessionState(
        status: status ?? this.status,
        central: clearCentral ? null : (central ?? this.central),
        targets: targets ?? this.targets,
        contexts: contexts ?? this.contexts,
        activeKey: clearActive ? null : (activeKey ?? this.activeKey),
        busy: busy ?? this.busy,
        notice: clearNotice ? null : (notice ?? this.notice),
        update: update ?? this.update,
        offline: offline ?? this.offline,
      );
}
