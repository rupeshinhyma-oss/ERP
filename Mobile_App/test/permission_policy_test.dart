import 'package:erp_mobile/core/permissions/permission_policy.dart';
import 'package:erp_mobile/core/session/models.dart';
import 'package:flutter_test/flutter_test.dart';

UserProfile user({List<String> perms = const [], List<String> roles = const [], String username = 'u'}) =>
    UserProfile(id: '1', displayName: 'U', username: username, email: 'u@x.com', permissions: perms, roles: roles);

void main() {
  group('Inhyma policy (mirrors Inhyma_ERP/frontend/src/lib/auth.ts)', () {
    const p = InhymaPermissionPolicy();
    test('deny beats super admin', () {
      expect(p.has(user(roles: ['super_admin'], perms: ['deny:company.view']), 'company.view'), isFalse);
      expect(p.has(user(roles: ['super_admin']), 'company.view'), isTrue);
    });
    test('view accepts read / manage aliases', () {
      expect(p.has(user(perms: ['company.read']), 'company.view'), isTrue);
      expect(p.has(user(perms: ['company.manage']), 'company.view'), isTrue);
      expect(p.has(user(perms: ['company.view']), 'company.read'), isTrue);
    });
    test('legacy leads permissions', () {
      expect(p.has(user(perms: ['leads.view']), 'crm.leads.view'), isTrue);
      expect(p.has(user(perms: ['leads.view', 'deny:crm.leads.view']), 'crm.leads.create'), isFalse);
    });
    test('self-service HRMS for everyone, setup only with a grant', () {
      expect(p.has(user(), 'hrms.attendance'), isTrue);
      expect(p.has(user(), 'hrms.setup'), isFalse);
      expect(p.has(user(roles: ['HR'], perms: ['hrms.setup']), 'hrms.setup'), isTrue);
      expect(p.has(user(roles: ['HR']), 'company.view'), isFalse);
    });
    test('username admin is super admin; the "admin" role no longer is', () {
      expect(p.isSuperAdmin(user(username: 'admin')), isTrue);
      expect(p.isSuperAdmin(user(roles: ['admin'])), isFalse);
    });
    test('feed is universal unless explicitly denied', () {
      expect(p.has(user(), 'feed.view'), isTrue);
      expect(p.has(user(), 'feed.interact'), isTrue);
      expect(p.has(user(), 'feed.create'), isFalse);
      expect(p.has(user(perms: ['deny:feed.view']), 'feed.interact'), isFalse);
    });
    test('site visits and assets are no longer baseline self-service', () {
      expect(p.has(user(), 'hrms.site_visits'), isFalse);
      expect(p.has(user(), 'hrms.assets'), isFalse);
      expect(p.has(user(perms: ['hrms.assets.own_view']), 'hrms.assets'), isTrue);
      final assigned = UserProfile(id: '1', displayName: 'U', username: 'u', email: 'u@x', hrmsHasAssignedSiteVisits: true);
      expect(p.has(assigned, 'hrms.site_visits'), isTrue);
    });
    test('hrms_effective_modules from the server is authoritative', () {
      final u = UserProfile(id: '1', displayName: 'U', username: 'u', email: 'u@x', hrmsEffectiveModules: const ['leave']);
      expect(p.has(u, 'hrms.leave'), isTrue);
      expect(p.has(u, 'hrms.attendance'), isFalse);
    });
    test('approve / configure codes need an explicit grant', () {
      expect(p.has(user(perms: ['hrms.leave']), 'hrms.leave.approve'), isFalse);
      expect(p.has(user(perms: ['hrms.leave.approve']), 'hrms.leave.approve'), isTrue);
      expect(p.has(user(perms: ['hrms.manage']), 'hrms.payroll.approve'), isTrue);
      expect(p.has(user(perms: ['hrms.leave.configure']), 'hrms.setup'), isTrue);
    });
    test('active CRM salesperson unless denied', () {
      final sp = UserProfile(id: '1', displayName: 'U', username: 'u', email: 'u@x', crmIsActiveSalesperson: true);
      expect(p.isActiveSalesperson(sp, 'leads'), isTrue);
      final denied = UserProfile(
          id: '1', displayName: 'U', username: 'u', email: 'u@x', crmIsActiveSalesperson: true, permissions: const ['deny:crm.leads.view']);
      expect(p.isActiveSalesperson(denied, 'leads'), isFalse);
      expect(p.isActiveSalesperson(denied, 'pipelines'), isTrue);
      expect(p.isActiveSalesperson(user(), 'leads'), isFalse);
    });
  });

  group('Yinglima policy', () {
    const p = YinglimaPermissionPolicy();
    test('super_admin role only', () {
      expect(p.has(user(roles: ['admin']), 'buyer.view'), isFalse);
      expect(p.has(user(roles: ['super_admin']), 'buyer.view'), isTrue);
      expect(p.has(user(perms: ['buyer.read']), 'buyer.view'), isTrue);
      expect(p.has(user(perms: ['buyer.manage']), 'buyer.view'), isFalse);
    });
  });

  group('Control plane policy', () {
    const p = ControlPlanePermissionPolicy();
    test('platform admin roles', () {
      final auditor = UserProfile(id: '1', displayName: 'A', username: 'a', email: 'a@x', platformRole: 'AUDITOR');
      expect(p.has(auditor, 'platform.audit.view'), isTrue);
      expect(p.has(auditor, 'platform.system.manage'), isFalse);
      final operator = UserProfile(id: '1', displayName: 'O', username: 'o', email: 'o@x', platformRole: 'OPERATOR');
      expect(p.has(operator, 'platform.user.disable'), isFalse);
      expect(p.has(operator, 'platform.user.update'), isTrue);
      expect(p.has(operator, 'platform.settings.view'), isFalse);
      final admin = UserProfile(id: '1', displayName: 'P', username: 'p', email: 'p@x', platformRole: 'PLATFORM_ADMIN');
      expect(p.has(admin, 'platform.settings.view'), isTrue);
    });
    test('global user without role has nothing', () {
      expect(p.has(user(), 'platform.user.read'), isFalse);
      expect(p.has(user(roles: ['PLATFORM_VIEWER']), 'platform.user.read'), isTrue);
    });
  });
}
