import 'package:erp_mobile/core/network/api_client.dart';
import 'package:erp_mobile/core/session/models.dart';
import 'package:erp_mobile/features/auth/data/erp_auth_handler.dart';
import 'package:erp_mobile/features/auth/state/session_state.dart';
import 'package:erp_mobile/features/modules/inhyma/sales_process_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/technical_tasks_screen.dart';
import 'package:flutter_test/flutter_test.dart';

ErpContext inhyma(List<String> perms, {List<String> roles = const []}) {
  const target = ErpTarget(key: 'inhyma', name: 'Inhyma', apiBase: 'http://x', kind: ErpKind.spoke);
  final handler = ErpAuthHandler(
    target: target,
    auth: const ErpAuth(accessToken: 't'),
    renewer: (_) async => null,
    onChanged: (_) async {},
    onLost: () {},
  );
  return ErpContext(
    target: target,
    api: ApiClient(apiV1: target.apiV1, auth: handler),
    handler: handler,
    bootstrap: ErpBootstrap(
      profile: UserProfile(id: '1', displayName: 'U', username: 'u', email: 'u@x', permissions: perms, roles: roles),
      branding: const Branding(companyName: 'Inhyma'),
    ),
  );
}

void main() {
  group('Sale stage visibility (SaleProcessList.tsx canViewStage)', () {
    test('saleorder.view opens the All tab only; stage tabs need their own permission', () {
      // Matches the web: hasPermission() in lib/auth.ts does not derive
      // saleorder.<stage>.view from saleorder.view.
      final a = SaleStageAccess(inhyma(['saleorder.view']));
      expect(a.canViewAll, isTrue);
      expect(a.canViewStage('all'), isTrue);
      expect(a.canViewStage('pending'), isFalse);
      expect(a.canViewStage('dispatched'), isFalse);
    });
    test('saleorder.manage sees every stage', () {
      final a = SaleStageAccess(inhyma(['saleorder.manage']));
      expect(saleStages.every((s) => a.canViewStage(s.$1)), isTrue);
    });
    test('explicit stage permission sees only that stage', () {
      final a = SaleStageAccess(inhyma(['saleorder.dispatched.view']));
      expect(a.canViewStage('dispatched'), isTrue);
      expect(a.canViewStage('all'), isFalse);
      expect(a.canViewStage('pending'), isFalse);
    });
    test('legacy accounts queue', () {
      final a = SaleStageAccess(inhyma(['saleorder.accounts']));
      expect(a.canViewStage('acc_confirmed'), isTrue);
      expect(a.canViewStage('pending'), isFalse);
      expect(a.canViewStage('gatepass_cancelled'), isFalse);
    });
    test('legacy approve queue sees all', () {
      final a = SaleStageAccess(inhyma(['saleorder.approve']));
      expect(a.canViewStage('all'), isTrue);
      expect(a.canViewStage('cancelled'), isTrue);
    });
  });

  group('Technical task workflow', () {
    test('transitions follow service.py and permissions', () {
      final approver = TechTaskAccess(inhyma(['technicaltask.view', 'technicaltask.approve']));
      expect(approver.nextStatuses('Pending'), ['Approved']);
      expect(approver.nextStatuses('Completed'), isEmpty);
      final admin = TechTaskAccess(inhyma([], roles: ['super_admin']));
      expect(admin.nextStatuses('Approved'), ['Approved', 'Pending', 'Completed', 'Cancel']);
      expect(admin.nextStatuses('Cancel'), ['Approved', 'Pending']);
    });
    test('tab permissions', () {
      final a = TechTaskAccess(inhyma(['technicaltask.pending.view']));
      expect(a.canViewTab('pending'), isTrue);
      expect(a.canViewTab('all'), isFalse);
      expect(a.canViewTab('completed'), isFalse);
    });
    test('status normalisation', () {
      expect(normalizeTaskStatus('Payment Pending'), 'Completed');
      expect(normalizeTaskStatus('cancelled'), 'Cancel');
    });
  });
}
