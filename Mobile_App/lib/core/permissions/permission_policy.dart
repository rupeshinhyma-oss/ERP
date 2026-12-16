import '../session/models.dart';

/// Permission checks ported line-by-line from each web app's `Auth.hasPermission`
/// (src/lib/auth.ts).  The backend still enforces every rule; these only decide
/// what the app SHOWS, so they must match the web exactly.
abstract class PermissionPolicy {
  const PermissionPolicy();

  bool isSuperAdmin(UserProfile p);
  bool has(UserProfile p, String? code);

  bool hasAny(UserProfile p, Iterable<String> codes) => codes.any((c) => has(p, c));

  static PermissionPolicy forErp(String erpKey) => switch (erpKey) {
        'inhyma' => const InhymaPermissionPolicy(),
        'yinglima' => const YinglimaPermissionPolicy(),
        ErpTarget.controlPlaneKey => const ControlPlanePermissionPolicy(),
        _ => const YinglimaPermissionPolicy(),
      };
}

/// Inhyma_ERP/frontend/src/lib/auth.ts
class InhymaPermissionPolicy extends PermissionPolicy {
  const InhymaPermissionPolicy();

  /// profile.hrms_effective_modules is server-authoritative for these codes.
  static const _hrmsModuleMap = {
    'hrms.attendance': 'attendance',
    'hrms.leave': 'leave',
    'hrms.expenses': 'expenses',
    'hrms.site_visits': 'site_visits',
    'hrms.payroll': 'payroll',
    'hrms.assets': 'assets',
    'hrms.setup': 'setup',
  };

  /// Never implicitly conferred by broad module/view codes.
  static const _explicitOnlyHrms = {
    'hrms.location_assignments.manage',
    'hrms.attendance.approve',
    'hrms.attendance.configure',
    'hrms.leave.approve',
    'hrms.leave.configure',
    'hrms.expenses.approve',
    'hrms.expenses.configure',
    'hrms.payroll.review',
    'hrms.payroll.configure',
    'hrms.payroll.approve',
    'hrms.site_visits.manage',
    'hrms.setup.view',
    'hrms.setup.manage',
    'hrms.employees.manage',
  };

  /// Baseline self-service modules for every employee (site visits and assets are NOT
  /// baseline any more — RBAC-BUG-003 / RBAC-BUG-006).
  static const _hrmsBaseline = {'hrms.attendance', 'hrms.leave', 'hrms.expenses', 'hrms.payroll'};

  @override
  bool isSuperAdmin(UserProfile p) {
    if (p.username == 'admin') return true;
    if (p.roles.contains('super_admin')) return true;
    return p.permissions.contains('*');
  }

  /// Auth.isActiveSalesperson(scope): configured CRM salesperson, not explicitly denied.
  bool isActiveSalesperson(UserProfile p, [String? scope]) {
    if (!p.crmIsActiveSalesperson) return false;
    final raw = p.permissions;
    if (scope == 'leads' &&
        (raw.contains('deny:crm.leads.view') ||
            raw.contains('block:crm.leads.view') ||
            raw.contains('deny:leads.view') ||
            raw.contains('block:leads.view'))) {
      return false;
    }
    if (scope == 'pipelines' && (raw.contains('deny:crm.pipelines.view') || raw.contains('block:crm.pipelines.view'))) {
      return false;
    }
    return true;
  }

  @override
  bool has(UserProfile p, String? code) {
    if (code == null || code.isEmpty) return true;
    final raw = p.permissions;
    bool denied(String c) => raw.contains('deny:$c') || raw.contains('block:$c');

    // Explicit deny / block always wins, even over super admin.
    if (denied(code)) return false;
    if (code.startsWith('feed.') && denied('feed.view')) return false;
    if ((code.startsWith('crm.leads.') || code.startsWith('leads.')) && (denied('crm.leads.view') || denied('leads.view'))) {
      return false;
    }
    if (code.startsWith('crm.pipelines.') && denied('crm.pipelines.view')) return false;
    if (code.startsWith('crm.distribution.') && denied('crm.distribution.view')) return false;

    if (isSuperAdmin(p)) return true;

    // Universal feed access for every signed-in Inhyma user (unless denied above).
    if (code == 'feed.view' || code == 'feed.interact') return true;

    final perms = raw;

    final mapped = _hrmsModuleMap[code];
    final effective = p.hrmsEffectiveModules;
    if (mapped != null && effective != null) return effective.contains(mapped);

    if (perms.contains('*') || perms.contains(code)) return true;

    // Legacy Leads <-> modern CRM Leads.
    if (code == 'crm.leads.view' && (perms.contains('leads.view') || perms.contains('leads.manage'))) return true;
    if (code == 'crm.leads.manage' && perms.contains('leads.manage')) return true;

    // view <-> read / manage aliases.
    if (code.endsWith('.view')) {
      final base = code.substring(0, code.length - '.view'.length);
      if (perms.contains('$base.read') || perms.contains('$base.manage')) return true;
    }
    if (code.endsWith('.read')) {
      final base = code.substring(0, code.length - '.read'.length);
      if (perms.contains('$base.view')) return true;
    }

    if (_explicitOnlyHrms.contains(code)) {
      if (code == 'hrms.location_assignments.manage') return perms.contains(code);
      if (code == 'hrms.setup.view') {
        return perms.contains('hrms.setup.view') ||
            perms.contains('hrms.setup.manage') ||
            perms.contains('hrms.setup') ||
            perms.contains('hrms.manage');
      }
      if (code == 'hrms.setup.manage') {
        return perms.contains('hrms.setup.manage') || perms.contains('hrms.setup') || perms.contains('hrms.manage');
      }
      return perms.contains(code) || perms.contains('hrms.manage');
    }

    if (code == 'hrms.site_visits') {
      return perms.contains('hrms.site_visits') ||
          perms.contains('hrms.site_visits.manage') ||
          perms.contains('hrms.site_visits.own_view') ||
          perms.contains('hrms.manage') ||
          p.hrmsHasAssignedSiteVisits;
    }
    if (code == 'hrms.assets') {
      return perms.contains('hrms.assets') || perms.contains('hrms.assets.own_view') || perms.contains('hrms.manage');
    }
    if (code == 'hrms.setup') {
      return perms.contains('hrms.setup') ||
          perms.contains('hrms.setup.view') ||
          perms.contains('hrms.setup.manage') ||
          perms.contains('hrms.manage') ||
          perms.contains('hrms.location_assignments.manage') ||
          perms.contains('hrms.leave.configure') ||
          perms.contains('hrms.expenses.configure') ||
          perms.contains('hrms.attendance.configure');
    }

    // HRMS fallbacks when the server did not send hrms_effective_modules.
    final isHr = p.roles.any((r) => r == 'HR' || r.toLowerCase() == 'hr');
    if (isHr) {
      if (code.startsWith('hrms.')) {
        final base = code.replaceAll(RegExp(r'\.view$'), '').replaceAll(RegExp(r'\.read$'), '');
        return perms.contains(code) || perms.contains(base) || perms.contains('${base}s');
      }
      return false;
    }

    if (_hrmsBaseline.contains(code)) return true;
    return false;
  }
}

/// Yinglima_ERP/frontend/src/lib/auth.ts
class YinglimaPermissionPolicy extends PermissionPolicy {
  const YinglimaPermissionPolicy();

  @override
  bool isSuperAdmin(UserProfile p) => p.roles.contains('super_admin');

  @override
  bool has(UserProfile p, String? code) {
    if (code == null || code.isEmpty) return true;
    if (isSuperAdmin(p)) return true;
    final perms = p.permissions;
    if (perms.contains(code)) return true;
    if (code.endsWith('.view') && perms.contains('${code.substring(0, code.length - 5)}.read')) return true;
    if (code.endsWith('.read') && perms.contains('${code.substring(0, code.length - 5)}.view')) return true;
    return false;
  }
}

/// ERP_Main/frontend/src/lib/auth.ts (global users and platform admins).
class ControlPlanePermissionPolicy extends PermissionPolicy {
  const ControlPlanePermissionPolicy();

  @override
  bool isSuperAdmin(UserProfile p) {
    final role = p.platformRole ?? (p.roles.isNotEmpty ? p.roles.first : '');
    if (role == 'SUPER_ADMIN' || role == 'PLATFORM_SUPER_ADMIN') return true;
    return p.permissions.contains('*');
  }

  @override
  bool has(UserProfile p, String? code) {
    if (code == null || code.isEmpty) return true;
    if (isSuperAdmin(p)) return true;
    if (p.permissions.contains('*') || p.permissions.contains(code)) return true;
    // PlatformAdmin principal (roles: SUPER_ADMIN, PLATFORM_ADMIN, OPERATOR, AUDITOR).
    if (p.platformRole != null) {
      switch (p.platformRole) {
        case 'PLATFORM_ADMIN':
          return code.startsWith('platform.user.') || code == 'platform.audit.view' || code == 'platform.settings.view';
        case 'OPERATOR':
          return (code.startsWith('platform.user.') && code != 'platform.user.disable') || code == 'platform.audit.view';
        case 'AUDITOR':
          return code == 'platform.user.read' || code == 'platform.audit.view';
      }
      return false;
    }
    // GlobalUser principal (roles: none, PLATFORM_ADMIN, PLATFORM_OPERATOR, PLATFORM_VIEWER).
    final role = p.roles.isNotEmpty ? p.roles.first : '';
    if (role.isEmpty || role.toUpperCase() == 'NONE') return false;
    switch (role) {
      case 'PLATFORM_ADMIN':
        return code.startsWith('platform.user.') || code == 'platform.audit.view' || code == 'platform.settings.view';
      case 'PLATFORM_OPERATOR':
        return (code.startsWith('platform.user.') && code != 'platform.user.disable') || code == 'platform.audit.view';
      case 'PLATFORM_VIEWER':
        return code == 'platform.user.read' || code == 'platform.audit.view';
    }
    return false;
  }
}
