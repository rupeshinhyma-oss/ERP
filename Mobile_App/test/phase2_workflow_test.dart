import 'package:erp_mobile/core/widgets/workflow.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phase1_access_test.dart' show inhyma;

/// Sale-order rules exactly as seeded by s1b2c3d4e5fa_sale_order_workflow.py.
final soRules = WorkflowRules.from({
  'pending': {'label': 'Pending', 'next': ['sales_confirmed', 'cancelled'], 'reason_required_to': ['cancelled'], 'initial': true},
  'sales_confirmed': {
    'label': 'Sales Confirmed',
    'next': ['admin_approved', 'cancelled'],
    'perm_to': {'admin_approved': 'saleorder.approve'},
    'reason_required_to': ['cancelled'],
  },
  'admin_approved': {'label': 'Admin Approved', 'next': ['acc_confirmed', 'cancelled'], 'perm_to': {'acc_confirmed': 'saleorder.accounts'}},
  'lr': {'label': 'LR', 'next': []},
})!;

void main() {
  test('next steps and labels come from the configured rules', () {
    expect(soRules.next('pending'), ['sales_confirmed', 'cancelled']);
    expect(soRules.label('sales_confirmed'), 'Sales Confirmed');
    expect(soRules.next('lr'), isEmpty);
  });

  test('reason required only where configured', () {
    expect(soRules.reasonRequired('pending', 'cancelled'), isTrue);
    expect(soRules.reasonRequired('pending', 'sales_confirmed'), isFalse);
  });

  test('perm_to gates a step; admins pass', () {
    final sales = inhyma(['saleorder.view']);
    expect(soRules.allowed(sales, 'sales_confirmed', 'admin_approved', adminPermission: 'saleorder.manage'), isFalse);
    final approver = inhyma(['saleorder.approve']);
    expect(soRules.allowed(approver, 'sales_confirmed', 'admin_approved', adminPermission: 'saleorder.manage'), isTrue);
    final admin = inhyma(['saleorder.manage']);
    expect(soRules.allowed(admin, 'admin_approved', 'acc_confirmed', adminPermission: 'saleorder.manage'), isTrue);
  });
}
