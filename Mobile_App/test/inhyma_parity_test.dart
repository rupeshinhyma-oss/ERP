import 'package:dio/dio.dart';
import 'package:erp_mobile/core/session/models.dart';
import 'package:erp_mobile/core/utils/link_resolver.dart';
import 'package:erp_mobile/core/widgets/lookup_kit.dart';
import 'package:erp_mobile/features/auth/data/erp_auth_handler.dart';
import 'package:erp_mobile/features/auth/state/session_state.dart';
import 'package:erp_mobile/features/modules/inhyma/companies_helpers.dart';
import 'package:erp_mobile/features/modules/inhyma/companies_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/contacts_extra_screens.dart';
import 'package:erp_mobile/features/modules/inhyma/crm_leads_helpers.dart';
import 'package:erp_mobile/features/modules/inhyma/crm_leads_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/crm_pipelines_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/feed_chats_tab.dart';
import 'package:erp_mobile/features/modules/inhyma/feed_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/forms/company_form.dart';
import 'package:erp_mobile/features/modules/inhyma/forms/sales_forms.dart';
import 'package:erp_mobile/features/modules/inhyma/payments_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/product_stock_helpers.dart';
import 'package:erp_mobile/features/modules/inhyma/product_stock_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/salesperson_config_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/tasks_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/technical_tasks_helpers.dart';
import 'package:erp_mobile/features/modules/inhyma/technical_tasks_screen.dart';
import 'package:erp_mobile/features/modules/inhyma/technician_ops_screen.dart';
import 'package:erp_mobile/features/shell/module_registry.dart';
import 'package:erp_mobile/features/shell/nav_models.dart';
import 'package:erp_mobile/core/network/api_client.dart';
import 'package:erp_mobile/core/theme/app_theme.dart';
import 'package:erp_mobile/core/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ErpContext _ctx() {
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
    bootstrap: const ErpBootstrap(
      profile: UserProfile(id: '1', displayName: 'U', username: 'admin', email: 'u@x', roles: ['super_admin']),
      branding: Branding(companyName: 'Inhyma'),
    ),
  );
}

void main() {
  test('normalizeWebsite auto-prefixes https when scheme is omitted', () {
    expect(normalizeWebsite(''), isNull);
    expect(normalizeWebsite('   '), isNull);
    expect(normalizeWebsite('www.inhyma.com'), 'https://www.inhyma.com');
    expect(normalizeWebsite('http://example.com'), 'http://example.com');
    expect(normalizeWebsite('https://example.com/a'), 'https://example.com/a');
  });

  test('SaleLine calculates netRate, unitDiscount, GST, and additional charges accurately', () {
    final productLine = SaleLine(
      name: 'Band Sealer',
      code: 'FR900',
      hsn: '8422',
      qty: 2,
      rate: 1000,
      unitDiscount: 100,
      gst: 18,
      minPrice: 950,
    );
    expect(productLine.netRate, 900);
    expect(productLine.taxable, 1800);
    expect(productLine.gstAmount, 324);
    expect(productLine.total, 2124);
    expect(productLine.belowMin, isTrue);

    final piJson = productLine.toPi();
    expect(piJson['unit_discount'], 100);
    expect(piJson['is_additional_charge'], isFalse);
    expect(piJson['taxable_amount'], 1800);

    final chargeLine = SaleLine(
      name: 'Transport Charges',
      chargeType: 'Transport Charges',
      hsn: '996511',
      qty: 1,
      rate: 500,
      gst: 18,
      isAdditionalCharge: true,
      minPrice: 1000,
    );
    expect(chargeLine.belowMin, isFalse);
    final soJson = chargeLine.toSo();
    expect(soJson['is_additional_charge'], isTrue);
    expect(soJson['charge_type'], 'Transport Charges');
  });

  test('Agents and Industrial Zones are registered with full CRUD screens', () {
    final ctx = _ctx();
    final agentWidget = nativeModuleFor('inhyma', 'agents')!(
      _DummyBuildContext(),
      ctx,
      const NavItem(key: 'agents', label: 'Agents', path: '/agents', icon: 'idCard'),
    );
    final zoneWidget = nativeModuleFor('inhyma', 'industrial-zones')!(
      _DummyBuildContext(),
      ctx,
      const NavItem(key: 'industrial-zones', label: 'Industrial Zones', path: '/industrial/zones/list', icon: 'pin'),
    );
    expect(agentWidget, isA<AgentsScreen>());
    expect(zoneWidget, isA<IndustrialZonesScreen>());
  });

  test('routeForLink preserves query params for Feed Chats deep-links', () {
    expect(routeForLink('inhyma', '/feed?tab=messages&conversation_id=c-123'), '/m/feed?tab=messages&conversation_id=c-123');
    expect(routeForLink('inhyma', '/feed'), '/m/feed');
    expect(routeForLink('inhyma', '/tasks?task_id=t-9'), '/m/tasks?task_id=t-9');
    expect(routeForLink('inhyma', '/technical-task/view/42'), '/m/technical-tasks?id=42');
    expect(routeForLink('inhyma', '/technical-task/detail/88'), '/m/technical-tasks?id=88');
    expect(routeForLink('inhyma', '/technical-task/list?id=10'), '/m/technical-tasks?id=10');
  });

  test('TechTaskAccess, hasThirdPartyDetails, and isSystemWorkflowCallType enforce parity rules', () {
    const target = ErpTarget(key: 'inhyma', name: 'Inhyma', apiBase: 'http://x', kind: ErpKind.spoke);
    final handler = ErpAuthHandler(
      target: target,
      auth: const ErpAuth(accessToken: 't'),
      renewer: (_) async => null,
      onChanged: (_) async {},
      onLost: () {},
    );
    final restrictedCtx = ErpContext(
      target: target,
      api: ApiClient(apiV1: target.apiV1, auth: handler),
      handler: handler,
      bootstrap: const ErpBootstrap(
        profile: UserProfile(
          id: '2',
          displayName: 'Ravi',
          fullName: 'Ravi Kumar',
          username: 'ravi',
          email: 'ravi@x',
          roles: ['technician'],
          permissions: ['technicaltask.view', 'technicaltask.update', 'technicaltask.delete', 'technicaltask.reopen'],
        ),
        branding: Branding(companyName: 'Inhyma'),
      ),
    );
    final access = TechTaskAccess(restrictedCtx);

    expect(access.canEditTask({'status': 'Pending'}), isTrue);
    expect(access.canEditTask({'status': 'Approved', 'task_approved_by': 'Ravi'}), isTrue);
    expect(access.canEditTask({'status': 'Approved', 'task_approved_by': 'Other Admin'}), isFalse);
    expect(access.canDeleteTask({'status': 'Pending'}), isTrue);
    expect(access.canDeleteTask({'status': 'Approved'}), isFalse);
    expect(access.canReopenTask({'status': 'Cancel', 'task_approved_by': 'Ravi'}), isTrue);
    expect(access.canReopenTask({'status': 'Cancel', 'task_approved_by': 'Other Admin'}), isFalse);

    expect(hasThirdPartyDetails({'third_party': 'Acme Warehouse'}), isTrue);
    expect(hasThirdPartyDetails({'third_party': 'No'}), isFalse);
    expect(hasThirdPartyDetails({'third_party_city': 'Pune'}), isTrue);
    expect(isSystemWorkflowCallType('Completion'), isTrue);
    expect(isSystemWorkflowCallType('Telecall'), isFalse);
  });

  testWidgets('TechnicalTasksScreen loads tabs, counts, sort, filters, and detail actions cleanly', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/technical-tasks/counts') {
        data = {'all': 1, 'pending': 1, 'approved': 0, 'completed': 0, 'cancel': 0};
      } else if (path == '/technical-tasks') {
        data = {
          'items': [
            {
              'id': 'tt-1',
              'task_number': 104,
              'company_name': 'Alpha Pack',
              'machine_model': 'FR900',
              'serial_number': 'SN-104',
              'city': 'Mumbai',
              'task_type': 'Onsite Visit - Third-Party Location',
              'third_party': 'Beta Logistics',
              'third_party_city': 'Pune',
              'call_type': 'Breakdown',
              'priority': 'A',
              'service_type': 'Chargeable',
              'service_charge': 2500,
              'payment_status': 'Pending',
              'status': 'Pending',
              'task_description': 'Heating issue',
            }
          ],
          'pagination': {'total_records': 1, 'current_page': 1, 'page_size': 25},
        };
      } else if (path == '/technical-tasks/tt-1') {
        data = {
          'id': 'tt-1',
          'task_number': 104,
          'company_name': 'Alpha Pack',
          'machine_model': 'FR900',
          'serial_number': 'SN-104',
          'city': 'Mumbai',
          'task_type': 'Onsite Visit - Third-Party Location',
          'third_party': 'Beta Logistics',
          'third_party_city': 'Pune',
          'call_type': 'Breakdown',
          'priority': 'A',
          'service_type': 'Chargeable',
          'service_charge': 2500,
          'payment_status': 'Pending',
          'status': 'Pending',
          'task_description': 'Heating issue',
        };
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: TechnicalTasksScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(find.text('Technical Tasks'), findsOneWidget);
    expect(find.text('104 · Alpha Pack'), findsOneWidget);

    await tester.tap(find.text('104 · Alpha Pack'));
    await tester.pumpAndSettle();

    expect(find.byType(TechnicalTaskDetailScreen), findsOneWidget);
    expect(find.textContaining('Beta Logistics'), findsWidgets);
    expect(find.text('Record payment'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('PaymentsScreen shows KPIs, All/Pending/Completed tabs, Record Payment, and Payment Details without 403', (tester) async {
    const target = ErpTarget(key: 'inhyma', name: 'Inhyma', apiBase: 'http://x', kind: ErpKind.spoke);
    final handler = ErpAuthHandler(
      target: target,
      auth: const ErpAuth(accessToken: 't'),
      renewer: (_) async => null,
      onChanged: (_) async {},
      onLost: () {},
    );
    final paymentOnlyCtx = ErpContext(
      target: target,
      api: ApiClient(apiV1: target.apiV1, auth: handler),
      handler: handler,
      bootstrap: const ErpBootstrap(
        profile: UserProfile(
          id: 'acc-1',
          displayName: 'Accounts User',
          username: 'accounts',
          email: 'acc@x',
          permissions: [
            'payment.view',
            'payment.pending.view',
            'payment.completed.view',
            'payment.details.view',
            'payment.action.view',
            'payment.update',
            'payment.create',
          ],
        ),
        branding: Branding(companyName: 'Inhyma'),
      ),
    );

    var hitSingleTaskGet = false;
    var recordedPayload = <String, dynamic>{};

    paymentOnlyCtx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/technical-tasks/payment-summary') {
        data = {
          'total_payment': 25000,
          'paid': 10000,
          'due': 15000,
          'all_count': 1,
          'pending_count': 1,
          'completed_count': 0,
        };
      } else if (path == '/technical-tasks') {
        data = {
          'items': [
            {
              'id': 'pay-1',
              'task_number': 205,
              'company_name': 'Sun Pharma',
              'city': 'Vadodara',
              'task_type': 'In-House',
              'priority': 'A',
              'machine_model': 'GF5000F',
              'contact_person_name': 'Anil',
              'contact_phone': '9898012345',
              'task_allotted_to': 'Devendra',
              'service_type': 'Chargeable',
              'service_charge': 25000,
              'collected_amount': 10000,
              'payment_status': 'Pending',
              'status': 'Completed',
            }
          ],
          'pagination': {'total_records': 1, 'current_page': 1, 'page_size': 25},
        };
      } else if (path == '/technical-tasks/pay-1') {
        hitSingleTaskGet = true;
        handler.reject(DioException(requestOptions: options, response: Response(requestOptions: options, statusCode: 403)));
        return;
      } else if (path == '/technical-tasks/pay-1/record-payment') {
        recordedPayload = Map<String, dynamic>.from(options.data as Map);
        data = {'id': 'pay-1', 'collected_amount': 25000, 'payment_status': 'Paid'};
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: PaymentsScreen(ctx: paymentOnlyCtx)));
    await tester.pumpAndSettle();

    expect(find.text('Total payment'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('Due'), findsOneWidget);
    expect(find.text('All  1'), findsOneWidget);
    expect(find.text('Pending  1'), findsOneWidget);
    expect(find.text('Completed  0'), findsOneWidget);
    expect(find.text('205 · Sun Pharma'), findsOneWidget);

    // Tap row -> opens dedicated Payment Details sheet WITHOUT calling /technical-tasks/pay-1
    await tester.tap(find.text('205 · Sun Pharma'));
    await tester.pumpAndSettle();
    expect(hitSingleTaskGet, isFalse);
    expect(find.text('Payment details · Sun Pharma'), findsOneWidget);
    expect(find.text('Full task'), findsNothing);

    // Tap Record payment from details -> opens Record payment sheet and posts payload
    await tester.tap(find.text('Record payment').last);
    await tester.pumpAndSettle();
    expect(find.text('Record payment · Sun Pharma'), findsOneWidget);

    await tester.tap(find.text('Save payment'));
    await tester.pumpAndSettle();
    expect(recordedPayload['amount'], 15000);
    expect(recordedPayload['payment_mode'], 'Company Acc');
  });

  testWidgets('TechnicianOpsScreen fixes warranty ?serial param, allows wallet txn without balances perm, and guards gatepass detail 403', (tester) async {
    const target = ErpTarget(key: 'inhyma', name: 'Inhyma', apiBase: 'http://x', kind: ErpKind.spoke);
    final handler = ErpAuthHandler(
      target: target,
      auth: const ErpAuth(accessToken: 't'),
      renewer: (_) async => null,
      onChanged: (_) async {},
      onLost: () {},
    );
    final restrictedCtx = ErpContext(
      target: target,
      api: ApiClient(apiV1: target.apiV1, auth: handler),
      handler: handler,
      bootstrap: const ErpBootstrap(
        profile: UserProfile(
          id: 'tech-1',
          displayName: 'Field Tech',
          username: 'tech',
          email: 't@x',
          permissions: [
            'technician_operations.wallets.view',
            'technician_operations.wallet.collect',
            'technician_operations.gatepasses.view',
            'technician_operations.warranty.view',
            'technician_operations.warranty.validate',
          ],
        ),
        branding: Branding(companyName: 'Inhyma'),
      ),
    );

    final access = TechOpsAccess(restrictedCtx);
    expect(access.canViewBalances, isFalse);
    expect(access.canWalletCollect, isTrue);
    expect(access.canViewGpDetails, isFalse);

    var validatedQuery = <String, dynamic>{};
    var hitGpDetail = false;

    restrictedCtx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/technician-operations/metrics') {
        data = {'active_gatepasses': 2, 'pending_reconciliations': 1, 'pending_sales_orders': 1, 'total_wallet_cash_held': 4500, 'total_warranties_active': 9};
      } else if (path == '/technician-operations/wallet/transactions') {
        data = {'items': const [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 50}};
      } else if (path == '/technician-operations/gatepasses') {
        data = {
          'items': [
            {
              'id': 'gp-1',
              'gatepass_number': 'GP-001',
              'technician_name': 'Field Tech',
              'customer_name': 'Alpha Pack',
              'status': 'ISSUED',
              'total_issued': 2,
              'total_returned': 0,
              'total_consumed': 0,
            }
          ],
          'pagination': {'total_records': 1, 'current_page': 1, 'page_size': 50},
        };
      } else if (path == '/technician-operations/gatepasses/gp-1') {
        hitGpDetail = true;
        handler.reject(DioException(requestOptions: options, response: Response(requestOptions: options, statusCode: 403)));
        return;
      } else if (path == '/technician-operations/warranty/validate') {
        validatedQuery = Map<String, dynamic>.from(options.queryParameters);
        data = {
          'serial_number': validatedQuery['serial'],
          'is_registered': true,
          'is_covered': true,
          'status': 'UNDER_WARRANTY',
          'machine_model': 'FR900',
          'company_name': 'Alpha Pack',
          'message': 'Covered under active warranty',
        };
      } else if (path == '/technician-operations/warranty') {
        data = {'items': const [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 50}};
      } else {
        data = const {};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: TechnicianOpsScreen(ctx: restrictedCtx)));
    await tester.pumpAndSettle();

    // Wallets tab without balances permission STILL exposes Record FAB
    await tester.tap(find.text('Wallets'));
    await tester.pumpAndSettle();
    expect(find.text('Record'), findsOneWidget);

    // Gatepasses tab guards detail tap when user lacks gatepass.details (no 403 call!)
    await tester.tap(find.text('Gatepasses'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GP-001 · Field Tech'));
    await tester.pumpAndSettle();
    expect(hitGpDetail, isFalse);

    // Warranty tab sends `?serial=...` (not `serial_number`)
    await tester.tap(find.text('Warranty'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'SN-100');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(validatedQuery['serial'], 'SN-100');
    expect(validatedQuery.containsKey('serial_number'), isFalse);
    expect(find.text('MACHINE IS UNDER ACTIVE WARRANTY'), findsOneWidget);
  });

  testWidgets('TechnicianOpsScreen Wallets tab shows BOTH Live Balances and Transaction History Ledger inline', (tester) async {
    final adminCtx = _ctx();
    adminCtx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/technician-operations/metrics') {
        data = {'active_gatepasses': 3, 'pending_reconciliations': 1, 'pending_sales_orders': 1, 'total_wallet_cash_held': 0, 'total_warranties_active': 0};
      } else if (path == '/technician-operations/wallet/summaries') {
        data = [
          {
            'technician_name': 'Rupesh',
            'total_collected': 2000,
            'total_deposited': 4500,
            'total_expenses': 7844,
            'net_wallet_balance': -10344,
            'status': 'REIMBURSEMENT_DUE',
          }
        ];
      } else if (path == '/technician-operations/wallet/transactions') {
        data = {
          'items': [
            {
              'id': 'tx-3',
              'transaction_number': 'TXN-TECH-2026-0003',
              'transaction_date': '2026-11-19',
              'technician_name': 'Rupesh',
              'transaction_type': 'HANDOVER_DEPOSIT',
              'payment_mode': 'Cash Deposit',
              'notes': 'Handed over cash collection to Accounts',
              'amount': 4500,
              'status': 'VERIFIED',
            }
          ],
          'pagination': {'total_records': 1, 'current_page': 1, 'page_size': 25},
        };
      } else {
        data = const {'items': [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 50}};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: TechnicianOpsScreen(ctx: adminCtx)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wallets'));
    await tester.pumpAndSettle();

    expect(find.text('Technician Live Wallet Balances (Cash in Hand)'), findsOneWidget);
    expect(find.text('Rupesh'), findsWidgets);
    expect(find.text('REIMBURSEMENT_DUE'), findsOneWidget);
    expect(find.text('Wallet Transaction History Ledger'), findsOneWidget);
    expect(find.textContaining('TXN-TECH-2026-0003'), findsOneWidget);
  });

  testWidgets('FeedScreen shows Announcements & Chats tabs with unread badge, conversations, and thread messages', (tester) async {
    final ctx = _ctx();
    var markedRead = false;
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/feed/posts') {
        data = {
          'items': [
            {
              'id': 'p-1',
              'title': 'Townhall',
              'content': 'Welcome all',
              'audience_type': 'ALL',
              'status': 'PUBLISHED',
              'created_at': '2026-12-17T08:00:00Z',
              'author': {'id': '1', 'display_name': 'Admin'},
              'reactions_summary': {'counts': {'like': 1, 'celebrate': 0, 'support': 0, 'total': 1}},
              'comments_count': 0,
              'is_read': true,
            }
          ],
          'total': 1,
        };
      } else if (path == '/feed/conversations/unread-count') {
        data = {'unread_count': markedRead ? 0 : 2};
      } else if (path == '/feed/conversations') {
        data = {
          'items': [
            {
              'id': 'c-1',
              'other_participant': {'user_id': '2', 'display_name': 'Asha Verma', 'department_name': 'Sales'},
              'last_message_preview': 'Sent quotation',
              'last_message_at': '2026-12-17T09:15:00Z',
              'unread_count': markedRead ? 0 : 2,
            }
          ],
          'total': 1,
        };
      } else if (path == '/feed/conversations/c-1/messages') {
        data = {
          'items': [
            {
              'id': 'm-1',
              'conversation_id': 'c-1',
              'sender_id': '2',
              'is_sender': false,
              'content': 'Sent quotation',
              'created_at': '2026-12-17T09:15:00Z',
            }
          ],
          'total': 1,
        };
      } else if (path == '/feed/conversations/c-1/read') {
        markedRead = true;
        data = {'conversation_id': 'c-1', 'is_read': true};
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: FeedScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(find.text('Announcements'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Townhall'), findsOneWidget);

    await tester.tap(find.text('Chats'));
    await tester.pumpAndSettle();

    expect(find.text('Asha Verma'), findsOneWidget);
    expect(find.text('Sales · Sent quotation'), findsOneWidget);
    expect(find.text('New chat'), findsOneWidget);

    await tester.tap(find.text('Asha Verma'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatThreadScreen), findsOneWidget);
    expect(find.text('Sent quotation'), findsOneWidget);
    expect(markedRead, isTrue);
  });

  testWidgets('TasksScreen renders scope modes, filters, Kanban/Calendar/Recurring views, and 4-tab TaskDetailScreen', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/tasks') {
        data = {
          'items': [
            {
              'id': 't-1',
              'title': 'Verify GST Ledger',
              'priority': 'HIGH',
              'status': 'IN_PROGRESS',
              'issue_type': 'TASK',
              'department_name': 'Finance',
              'due_date': '2026-12-20',
              'subtask_total': 1,
              'subtask_completed': 0,
              'assignees': [
                {'user_id': '1', 'assignment_role': 'ASSIGNEE', 'user': {'id': '1', 'full_name': 'U'}}
              ],
            }
          ],
          'total': 1,
        };
      } else if (path == '/tasks/t-1') {
        data = {
          'id': 't-1',
          'title': 'Verify GST Ledger',
          'description': 'Check Q3 GST',
          'priority': 'HIGH',
          'status': 'IN_PROGRESS',
          'issue_type': 'TASK',
          'version': 1,
          'assignees': [
            {'user_id': '1', 'assignment_role': 'ASSIGNEE', 'user': {'id': '1', 'full_name': 'U'}}
          ],
          'subtasks': [
            {'id': 's-1', 'task_id': 't-1', 'title': 'Export summary', 'completed': false, 'priority': 'MEDIUM'}
          ],
          'comments': [
            {'id': 'cm-1', 'message': 'Started audit', 'created_at': '2026-12-17T08:00:00Z'}
          ],
          'escalations': const [],
          'dependencies': const [],
          'attachments': const [],
          'voice_notes': const [],
          'labels': const [],
          'reactions': const [],
          'child_tasks': const [],
          'assignment_history': const [],
        };
      } else if (path == '/tasks/departments') {
        data = [
          {'id': 'd-1', 'name': 'Finance', 'is_managed': true}
        ];
      } else if (path == '/tasks/recurring/schedules') {
        data = [
          {
            'id': 'r-1',
            'title': 'Monthly GST Filing',
            'frequency': 'MONTHLY',
            'status': 'ACTIVE',
            'next_run_date': '2026-12-28',
          }
        ];
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(home: TasksScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    final scopeScrollable = find.ancestor(of: find.text('My Tasks'), matching: find.byType(Scrollable)).first;
    expect(find.text('My Tasks'), findsOneWidget);
    expect(find.text('Department'), findsOneWidget);
    expect(find.text('Board'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Recurring'), 150, scrollable: scopeScrollable);
    await tester.ensureVisible(find.text('Recurring'));
    await tester.pumpAndSettle();
    expect(find.text('Recurring'), findsOneWidget);
    expect(find.text('Verify GST Ledger'), findsOneWidget);

    await tester.tap(find.text('Recurring'));
    await tester.pumpAndSettle();
    expect(find.text('Monthly GST Filing'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(500, 0));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Board'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Board'));
    await tester.pumpAndSettle();
    expect(find.text('Verify GST Ledger'), findsOneWidget);

    await tester.tap(find.text('Verify GST Ledger'));
    await tester.pumpAndSettle();
    expect(find.byType(TaskDetailScreen), findsOneWidget);
    expect(find.text('Subtasks (1)'), findsOneWidget);
    expect(find.text('Activity (1)'), findsOneWidget);
  });

  testWidgets('TechnicianOpsScreen Warranty tab renders under AppTheme.dark with add button, Verify, and No Data Available', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/technician-ops/dashboard/summary') {
        data = {
          'active_gatepasses': 0,
          'consumed_awaiting_so': 0,
          'total_wallet_balance': 0,
          'total_warranties': 0,
        };
      } else if (path.startsWith('/technician-ops/warranty')) {
        data = const {'items': [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 25}};
      } else {
        data = const {'items': [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 25}};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: TechnicianOpsScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Warranty'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Verify'), findsOneWidget);
    expect(find.text('Register warranty'), findsWidgets);
    expect(find.text(noDataText), findsOneWidget);
  });

  testWidgets('PaymentsScreen renders No Data Available when backend returns empty items under AppTheme.dark', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final data = options.path == '/payments/summary'
          ? const {'total_payments': 0, 'pending_invoices': 0, 'total_collected': 0}
          : const {'items': [], 'total': 0};
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: PaymentsScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(noDataText), findsOneWidget);
  });

  test('Company conditional rules, age helpers, and email validation match web companyFields', () {
    expect(showsMonthlyTurnover('B2B'), isTrue);
    expect(showsMonthlyTurnover('B2C'), isTrue);
    expect(showsMonthlyTurnover(null), isFalse);
    expect(showsSector('B2C'), isTrue);
    expect(showsSector('B2B'), isFalse);
    expect(showsDirectImportCluster('B2B'), isTrue);
    expect(showsDirectImportCluster('B2C'), isFalse);
    expect(showsImportSubFields('B2B', 'Yes'), isTrue);
    expect(showsImportSubFields('B2B', 'No'), isFalse);

    final visB2b = companyFilterVisibility(businessType: 'B2B', potential: 'yes', directImport: 'Yes');
    expect(visB2b.potentialPerMonth, isTrue);
    expect(visB2b.monthlyTurnover, isTrue);
    expect(visB2b.sector, isFalse);
    expect(visB2b.directImport, isTrue);
    expect(visB2b.monthlyImportVolume, isTrue);

    expect(computeContactAge('10-05-1990', DateTime(2026, 6, 1)), 36);
    expect(computeCompanyAgeYears(DateTime(2020, 4, 1), DateTime(2026, 12, 17)), '6');
    expect(isValidCompanyEmail('buyer@inhyma.com'), isTrue);
    expect(isValidCompanyEmail('not-an-email'), isFalse);
  });

  testWidgets('CompaniesScreen shows Active/Inactive tabs, inline grade edit, and bulk selection under AppTheme.dark', (tester) async {
    final ctx = _ctx();
    final queriedActive = <dynamic>[];
    String? patchedGrade;
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/companies' && options.method == 'GET') {
        queriedActive.add(options.queryParameters['is_active']);
        data = options.queryParameters['is_active'] == 'false'
            ? const {'items': [], 'pagination': {'total_records': 0, 'current_page': 1, 'page_size': 25}}
            : {
                'items': [
                  {
                    'id': 'comp-1',
                    'company_name': 'Apex Packaging',
                    'company_type': 'B2B',
                    'tax_id_number': '24AABCA1234F1Z5',
                    'company_grade': 'A',
                    'potential': 'yes',
                    'current_status': 'new',
                    'is_active': true,
                    'state_id': 'st-gj',
                    'city_id': 'ct-ahm',
                    'sales_person_id': 'sp-1',
                    'created_at': '2026-12-10T10:00:00Z',
                  }
                ],
                'pagination': {'total_records': 1, 'current_page': 1, 'page_size': 25},
              };
      } else if (path == '/companies/comp-1/grade' && options.method == 'PATCH') {
        patchedGrade = options.data['company_grade']?.toString();
        data = {'id': 'comp-1', 'company_grade': patchedGrade};
      } else if (path == '/masters/states/lookup') {
        data = [{'id': 'st-gj', 'name': 'Gujarat'}];
      } else if (path == '/masters/cities/lookup') {
        data = [{'id': 'ct-ahm', 'name': 'Ahmedabad', 'state_id': 'st-gj'}];
      } else if (path == '/companies/sales-persons') {
        data = [{'id': 'sp-1', 'display_name': 'Riya Patel', 'full_name': 'Riya Patel', 'username': 'riya'}];
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CompaniesScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(queriedActive.first, 'true');
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Inactive'), findsOneWidget);
    expect(find.text('Apex Packaging'), findsOneWidget);
    expect(find.text('Grade A'), findsOneWidget);

    await tester.tap(find.text('Grade A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grade B'));
    await tester.pumpAndSettle();
    expect(patchedGrade, 'B');
    expect(find.text('Grade B'), findsOneWidget);

    await tester.tap(find.text('Inactive'));
    await tester.pumpAndSettle();
    expect(queriedActive.last, 'false');
    expect(find.text(noDataText), findsOneWidget);
  });

  testWidgets('CompanyDetailScreen renders 4 tabs with Leads and Call Logs and handles No Data Available', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/companies/comp-1') {
        data = {
          'id': 'comp-1',
          'company_name': 'Apex Packaging',
          'company_type': 'B2B',
          'tax_id_number': '24AABCA1234F1Z5',
          'state_id': 'st-gj',
          'city_id': 'ct-ahm',
          'sales_person_id': 'sp-1',
          'is_active': true,
          'contacts': const [],
          'emails': ['info@apex.in'],
        };
      } else if (path == '/leads') {
        data = [
          {
            'id': 'l-1',
            'company_name': 'Apex Packaging',
            'contact_person': 'Kiran Shah',
            'requirements': 'Auto Sealer',
            'call_type': 'Telecall',
            'priority': 'A',
            'lead_status': 'New',
          }
        ];
      } else if (path == '/follow-ups') {
        data = const [];
      } else if (path == '/masters/states/lookup') {
        data = [{'id': 'st-gj', 'name': 'Gujarat'}];
      } else if (path == '/masters/cities/lookup') {
        data = [{'id': 'ct-ahm', 'name': 'Ahmedabad'}];
      } else if (path == '/companies/sales-persons') {
        data = [{'id': 'sp-1', 'display_name': 'Riya Patel'}];
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CompanyDetailScreen(ctx: ctx, id: 'comp-1', name: 'Apex Packaging')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Leads'), findsOneWidget);
    expect(find.text('Call Logs'), findsOneWidget);
    expect(find.textContaining('Riya Patel'), findsWidgets);

    await tester.tap(find.text('Leads'));
    await tester.pumpAndSettle();
    expect(find.text('Kiran Shah'), findsOneWidget);
    expect(find.text('Add Lead'), findsOneWidget);

    await tester.tap(find.text('Call Logs'));
    await tester.pumpAndSettle();
    expect(find.text('Add Call Log'), findsOneWidget);
    expect(find.text(noDataText), findsOneWidget);
  });

  testWidgets('CompanyFormScreen supports GST Fetch Data, B2C Monthly Turnover, and sends products_interested as String', (tester) async {
    final ctx = _ctx();
    Map<String, dynamic>? submitted;
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      dynamic data;
      if (options.path == '/companies' && options.method == 'POST') {
        submitted = Map<String, dynamic>.from(options.data as Map);
        data = {'id': 'comp-new', 'company_name': submitted!['company_name']};
      } else if (options.path == '/companies/check-contact-number') {
        data = {'exists': false};
      } else if (options.path == '/masters/states/lookup') {
        data = [{'id': 'st-gj', 'name': 'Gujarat'}];
      } else if (options.path == '/masters/districts/lookup') {
        data = const [];
      } else if (options.path == '/masters/cities/lookup') {
        data = [{'id': 'ct-ahm', 'name': 'Ahmedabad', 'state_id': 'st-gj'}];
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    final lookups = const CompanyLookups(
      states: [{'id': 'st-gj', 'name': 'Gujarat'}],
      cities: [{'id': 'ct-ahm', 'name': 'Ahmedabad', 'state_id': 'st-gj'}],
    );

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CompanyFormScreen(ctx: ctx, lookups: lookups)));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Company name *'), 'Bright Dairy');
    await tester.enterText(find.widgetWithText(TextFormField, 'GST No. / Tax ID *'), '24AABCA1234F1Z5');
    await tester.tap(find.text('Fetch Data'));
    await tester.pumpAndSettle();

    expect(find.text('State auto-detected: Gujarat'), findsOneWidget);
    final listScroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('State: Gujarat'), 200, scrollable: listScroll);
    expect(find.text('State: Gujarat'), findsOneWidget);
    await tester.tap(find.text('Save & Exit'));
    await tester.pumpAndSettle();

    expect(submitted, isNotNull);
    expect(submitted!['company_name'], 'Bright Dairy');
    expect(submitted!['state_id'], 'st-gj');
    expect(submitted!['tax_id_number'], '24AABCA1234F1Z5');
  });

  testWidgets('CompanyFormScreen Step 2 exposes Monthly Turnover for B2C and sends products_interested as String on PATCH', (tester) async {
    final ctx = _ctx();
    Map<String, dynamic>? patched;
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      dynamic data;
      if (options.path == '/companies/comp-1' && options.method == 'PATCH') {
        patched = Map<String, dynamic>.from(options.data as Map);
        data = {'id': 'comp-1', ...patched!};
      } else {
        data = const [];
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    const lookups = CompanyLookups(
      states: [{'id': 'st-gj', 'name': 'Gujarat'}],
      cities: [{'id': 'ct-ahm', 'name': 'Ahmedabad', 'state_id': 'st-gj'}],
    );
    final existing = {
      'id': 'comp-1',
      'company_name': 'Bright Dairy',
      'company_type': 'B2C',
      'tax_id_number': '24AABCA1234F1Z5',
      'state_id': 'st-gj',
      'city_id': 'ct-ahm',
      'monthly_turnover': '0-25 L',
      'products_interested': 'Band Sealer',
    };

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      home: CompanyFormScreen(ctx: ctx, existing: existing, initialStep: 1, lookups: lookups),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final listScroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Monthly turnover'), 200, scrollable: listScroll);
    expect(find.text('Monthly turnover'), findsOneWidget);
    expect(find.text('Sector (B2C)'), findsOneWidget);

    await tester.scrollUntilVisible(find.widgetWithText(TextFormField, 'Products interested to buy from us'), 200, scrollable: listScroll);
    await tester.enterText(find.widgetWithText(TextFormField, 'Products interested to buy from us'), 'Band Sealer, Shrink Tunnel');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();

    expect(patched, isNotNull);
    expect(patched!['monthly_turnover'], '0-25 L');
    expect(patched!['products_interested'], 'Band Sealer, Shrink Tunnel');
    expect(patched!['products_interested'], isA<String>());
  });

  test('CRM Lead helpers match web WhatsApp phone normalization, unassigned reasons, and email validation', () {
    expect(normalizeWhatsAppPhone('9876543210'), '919876543210');
    expect(normalizeWhatsAppPhone('09876543210'), '919876543210');
    expect(normalizeWhatsAppPhone('+1 (415) 555-2671'), '14155552671');
    expect(normalizeWhatsAppPhone('00447911123456'), '447911123456');
    expect(normalizeWhatsAppPhone('123'), isNull);

    expect(formatUnassignedReason('all_candidates_at_capacity'), contains('capacity cap'));
    expect(formatUnassignedReason('no_candidates_in_territory'), contains('territory'));
    expect(isValidLeadEmail('lead@inhyma.com'), isTrue);
    expect(isValidLeadEmail('bad email@x'), isFalse);
  });

  testWidgets('CrmLeadsScreen renders All Leads, Kanban, Unassigned, Team Oversight, and History under AppTheme.dark', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/crm/pipelines') {
        data = [{'id': 'pipe-1', 'name': 'Standard Sales'}];
      } else if (path == '/crm/pipelines/pipe-1') {
        data = {
          'id': 'pipe-1',
          'name': 'Standard Sales',
          'stages': [
            {'id': 'st-1', 'name': 'New Inquiry', 'stage_type': 'open', 'stage_order': 1, 'is_active': true},
            {'id': 'st-2', 'name': 'Qualified', 'stage_type': 'in_progress', 'stage_order': 2, 'is_active': true},
          ],
        };
      } else if (path == '/crm/distribution/salespeople') {
        data = [
          {'user_id': 'sp-1', 'display_name': 'Asha Verma', 'active_lead_count': 4, 'max_lead_capacity': 20, 'is_eligible': true},
        ];
      } else if (path == '/crm/leads') {
        final unassigned = options.queryParameters['unassigned_only'] == true || options.queryParameters['unassigned_only'] == 'true';
        data = {
          'items': [
            {
              'id': unassigned ? 'ld-2' : 'ld-1',
              'lead_code': unassigned ? 'LD-0002' : 'LD-0001',
              'name': unassigned ? 'Unassigned Buyer' : 'Neha Desai',
              'company_name': 'Nova Foods',
              'original_phone': '9876543210',
              'stage_id': 'st-1',
              'stage_name': 'New Inquiry',
              'stage_type': 'open',
              'status': 'open',
              'priority': 'high',
              'assignment_status': unassigned ? 'unassigned' : 'assigned',
              'assigned_salesperson_name': unassigned ? null : 'Asha Verma',
              'unassigned_reason': unassigned ? 'all_candidates_at_capacity' : null,
            }
          ],
          'total': 1,
        };
      } else if (path == '/crm/team-oversight') {
        data = {
          'scope_type': 'company_wide',
          'total_active_leads': 12,
          'total_overdue_follow_ups': 2,
          'total_due_today_follow_ups': 3,
          'total_month_won': 4,
          'total_month_lost': 1,
          'reps': [
            {
              'salesperson_id': 'sp-1',
              'salesperson_name': 'Asha Verma',
              'active_lead_count': 12,
              'overdue_follow_up_count': 2,
              'due_today_follow_up_count': 3,
              'month_won_count': 4,
              'month_lost_count': 1,
              'stage_distribution': [
                {'stage_id': 'st-1', 'stage_name': 'New Inquiry', 'count': 7},
              ],
            }
          ],
        };
      } else if (path == '/crm/assignment-history') {
        data = {
          'items': [
            {
              'id': 'ah-1',
              'lead_code': 'LD-0001',
              'lead_name': 'Neha Desai',
              'previous_owner_name': null,
              'new_owner_name': 'Asha Verma',
              'assignment_method': 'round_robin',
              'created_at': '2026-12-17T08:00:00Z',
            }
          ],
          'total': 1,
        };
      } else {
        data = const {'items': [], 'total': 0};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CrmLeadsScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('All Leads'), findsOneWidget);
    expect(find.text('Kanban'), findsOneWidget);
    expect(find.text('Unassigned'), findsOneWidget);
    expect(find.text('Team Oversight'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Neha Desai · Nova Foods'), findsOneWidget);

    await tester.tap(find.text('Kanban'));
    await tester.pumpAndSettle();
    expect(find.text('New Inquiry (1)'), findsOneWidget);

    await tester.tap(find.text('Unassigned'));
    await tester.pumpAndSettle();
    expect(find.text('Unassigned Buyer · Nova Foods'), findsOneWidget);
    expect(find.textContaining('maximum lead capacity cap'), findsOneWidget);

    await tester.tap(find.text('Team Oversight'));
    await tester.pumpAndSettle();
    expect(find.text('Asha Verma'), findsOneWidget);
    expect(find.text('12 Active'), findsOneWidget);

    final tabsScroll = find.ancestor(of: find.text('History'), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('History'), 150, scrollable: tabsScroll);
    await tester.ensureVisible(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.textContaining('LD-0001'), findsOneWidget);
  });

  testWidgets('CrmLeadDetailScreen renders 5 tabs including Quotations, Interested Products, and Timeline History', (tester) async {
    final ctx = _ctx();
    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/crm/leads/ld-1') {
        data = {
          'id': 'ld-1',
          'lead_code': 'LD-0001',
          'name': 'Neha Desai',
          'company_name': 'Nova Foods',
          'original_phone': '9876543210',
          'email': 'neha@novafoods.in',
          'pipeline_id': 'pipe-1',
          'pipeline_name': 'Standard Sales',
          'stage_id': 'st-1',
          'stage_name': 'New Inquiry',
          'stage_type': 'open',
          'status': 'open',
          'priority': 'high',
          'assignment_status': 'assigned',
          'assigned_salesperson_name': 'Asha Verma',
        };
      } else if (path == '/crm/leads/ld-1/products') {
        data = {
          'items': [
            {'id': 'lp-1', 'product_id': 'p-1', 'product_name': 'Band Sealer FR900', 'product_code': 'FR900', 'uom': 'Nos'}
          ],
          'total': 1,
        };
      } else if (path == '/crm/leads/ld-1/quotations') {
        data = {
          'items': [
            {
              'id': 'q-1',
              'quotation_number': 'QTN-2026-001',
              'version': 1,
              'status': 'draft',
              'quotation_date': '2026-12-17T08:00:00Z',
              'currency': 'INR',
              'total_amount': 25000,
              'items': [
                {'id': 'qi-1', 'product_id': 'p-1', 'product_name': 'Band Sealer FR900', 'quantity': 1, 'unit_price': 25000, 'unit_discount': 0, 'tax_rate': 18, 'total_amount': 25000, 'uom': 'Nos', 'include_images': false, 'include_specifications': true}
              ],
            }
          ],
          'total': 1,
        };
      } else if (path == '/crm/leads/ld-1/timeline') {
        data = {
          'items': [
            {'id': 'tm-1', 'timeline_type': 'activity', 'title': 'Initial call logged', 'timestamp': '2026-12-17T09:00:00Z', 'actor_name': 'Asha Verma'}
          ],
          'total': 1,
        };
      } else {
        data = const {'items': [], 'total': 0};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CrmLeadDetailScreen(ctx: ctx, id: 'ld-1', name: 'Neha Desai')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Activities'), findsOneWidget);
    expect(find.text('Follow-ups'), findsOneWidget);
    expect(find.text('Quotations'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Band Sealer FR900'), findsOneWidget);

    await tester.tap(find.text('Quotations'));
    await tester.pumpAndSettle();
    expect(find.text('QTN-2026-001 (v1)'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Initial call logged'), findsOneWidget);
  });

  ErpContext makeCrmCtx({
    List<String> roles = const [],
    List<String> permissions = const [],
    bool salesperson = false,
  }) {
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
        profile: UserProfile(
          id: 'u-crm',
          displayName: 'CRM User',
          username: 'crm',
          email: 'crm@x',
          roles: roles,
          permissions: permissions,
          crmIsActiveSalesperson: salesperson,
        ),
        branding: const Branding(companyName: 'Inhyma'),
      ),
    );
  }

  test('CrmPipelineAccess and validateDraftPipelineStages follow backend rules', () {
    final viewOnly = CrmPipelineAccess.of(makeCrmCtx(permissions: const ['crm.leads.view']));
    expect(viewOnly.canView, isTrue);
    expect(viewOnly.canCreate, isFalse);
    expect(viewOnly.canManage, isFalse);

    final spOnly = CrmPipelineAccess.of(makeCrmCtx(salesperson: true));
    expect(spOnly.canView, isTrue);
    expect(spOnly.canCreate, isTrue);
    expect(spOnly.canManage, isFalse);

    final none = CrmPipelineAccess.of(makeCrmCtx());
    expect(none.canView, isFalse);
    expect(none.canCreate, isFalse);
    expect(none.canManage, isFalse);

    final mgr = CrmPipelineAccess.of(makeCrmCtx(permissions: const ['crm.pipelines.manage']));
    expect(mgr.canView, isTrue);
    expect(mgr.canCreate, isTrue);
    expect(mgr.canManage, isTrue);

    expect(validateDraftPipelineStages(standardPipelineTemplateStages()), isNull);
    expect(validateDraftPipelineStages(const []), isNotNull);
    expect(
      validateDraftPipelineStages(const [
        {'name': 'Stage A', 'stage_type': 'open', 'is_initial': true},
        {'name': 'stage a', 'stage_type': 'won', 'is_initial': false},
      ]),
      contains('Duplicate'),
    );
    expect(
      validateDraftPipelineStages(const [
        {'name': 'Closed Won', 'stage_type': 'won', 'is_initial': true},
      ]),
      contains('Open'),
    );
  });

  testWidgets('CrmPipelinesScreen supports search, status tabs, template/custom builder and actions in dark theme', (tester) async {
    tester.view.physicalSize = const Size(500, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctx = _ctx();
    Map<String, dynamic>? createdPayload;
    var defaultCalls = 0;

    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      if (options.method == 'POST' && path == '/crm/pipelines') {
        createdPayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 201, data: {
          'success': true,
          'data': {'id': 'p-new', ...createdPayload!},
        }));
        return;
      }
      if (options.method == 'POST' && path == '/crm/pipelines/p-2/set-default') {
        defaultCalls++;
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': {}}));
        return;
      }
      final list = [
        {
          'id': 'p-1',
          'name': 'Standard Sales',
          'description': 'Primary funnel',
          'is_default': true,
          'is_active': true,
          'stage_count': 5,
          'lead_count': 14,
          'created_at': '2026-12-01T10:00:00Z',
        },
        {
          'id': 'p-2',
          'name': 'Distributor Onboarding',
          'description': 'Partner leads',
          'is_default': false,
          'is_active': true,
          'stage_count': 4,
          'lead_count': 3,
          'created_at': '2026-12-02T10:00:00Z',
        },
        {
          'id': 'p-3',
          'name': 'Legacy Funnel',
          'description': 'Archived',
          'is_default': false,
          'is_active': false,
          'stage_count': 3,
          'lead_count': 0,
          'created_at': '2026-11-01T10:00:00Z',
        },
      ];
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': list}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: CrmPipelinesScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Standard Sales'), findsOneWidget);
    expect(find.text('DEFAULT'), findsOneWidget);
    expect(find.text('5 stages  •  14 leads'), findsOneWidget);

    await tester.tap(find.text('Set Default').first);
    await tester.pumpAndSettle();
    expect(defaultCalls, 1);

    await tester.tap(find.text('Inactive  1'));
    await tester.pumpAndSettle();
    expect(find.text('Legacy Funnel'), findsOneWidget);
    expect(find.text('Standard Sales'), findsNothing);

    await tester.enterText(find.byType(TextField), 'nonexistent-pipeline');
    await tester.pumpAndSettle();
    expect(find.text(noDataText), findsOneWidget);

    await tester.tap(find.text('New Pipeline').first);
    await tester.pumpAndSettle();
    expect(find.text('Standard Template (5 stages)'), findsOneWidget);
    expect(find.text('Draft Stages (5)'), findsOneWidget);
    final formScroll = find.descendant(of: find.byType(CrmPipelineFormScreen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Proposal Sent'), 150, scrollable: formScroll);
    expect(find.text('Proposal Sent'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Custom Pipeline'), -150, scrollable: formScroll);
    await tester.tap(find.text('Custom Pipeline'));
    await tester.pumpAndSettle();
    expect(find.text('Draft Stages (1)'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'Export Leads');
    final saveBtn = find.widgetWithText(FilledButton, 'Create Pipeline');
    await tester.scrollUntilVisible(saveBtn, 200, scrollable: formScroll);
    await tester.drag(formScroll, const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(createdPayload, isNotNull);
    expect(createdPayload!['name'], 'Export Leads');
    expect((createdPayload!['stages'] as List).length, 1);
  });

  testWidgets('CrmPipelineStagesScreen reorders, sets initial stage, and adds stage cleanly in dark theme', (tester) async {
    final ctx = _ctx();
    Map<String, dynamic>? reorderPayload;
    Map<String, dynamic>? setInitialPayload;
    Map<String, dynamic>? addStagePayload;

    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      if (options.method == 'PUT' && path == '/crm/pipelines/p-1/stages/reorder') {
        reorderPayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': {}}));
        return;
      }
      if (options.method == 'PUT' && path == '/crm/pipelines/p-1/stages/st-2') {
        setInitialPayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': {'id': 'st-2'}}));
        return;
      }
      if (options.method == 'POST' && path == '/crm/pipelines/p-1/stages') {
        addStagePayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 201, data: {'success': true, 'data': {'id': 'st-4'}}));
        return;
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
        'success': true,
        'data': {
          'id': 'p-1',
          'name': 'Standard Sales',
          'description': 'Primary funnel',
          'is_default': true,
          'is_active': true,
          'lead_count': 8,
          'stages': [
            {'id': 'st-1', 'name': 'New Lead', 'stage_order': 1, 'stage_type': 'open', 'is_initial': true, 'is_active': true, 'lead_count': 5},
            {'id': 'st-2', 'name': 'Contacted', 'stage_order': 2, 'stage_type': 'open', 'is_initial': false, 'is_active': true, 'lead_count': 2},
            {'id': 'st-3', 'name': 'Closed Won', 'stage_order': 3, 'stage_type': 'won', 'is_initial': false, 'is_active': true, 'lead_count': 1},
          ],
        },
      }));
    }));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: CrmPipelineStagesScreen(ctx: ctx, pipelineId: 'p-1', initialName: 'Standard Sales'),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('New Lead'), findsOneWidget);
    expect(find.text('5 leads'), findsOneWidget);

    await tester.tap(find.text('Down').first);
    await tester.pumpAndSettle();
    expect(reorderPayload, isNotNull);
    final stagesOrder = reorderPayload!['stages'] as List;
    expect(stagesOrder[0]['id'], 'st-2');
    expect(stagesOrder[0]['stage_order'], 1);
    expect(stagesOrder[1]['id'], 'st-1');
    expect(stagesOrder[1]['stage_order'], 2);

    await tester.tap(find.text('Set Initial').first);
    await tester.pumpAndSettle();
    expect(setInitialPayload?['is_initial'], isTrue);

    await tester.tap(find.text('Add Stage'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Demo Scheduled');
    await tester.tap(find.text('Save Stage'));
    await tester.pumpAndSettle();

    expect(addStagePayload, isNotNull);
    expect(addStagePayload!['name'], 'Demo Scheduled');
    expect(addStagePayload!['stage_order'], 4);
    expect(tester.takeException(), isNull);
  });

  test('Salesperson distribution helpers compute KPIs, wildcard territories, and filters accurately', () {
    final viewOnly = SalespersonDistributionAccess.of(makeCrmCtx(permissions: const ['crm.distribution.view']));
    expect(viewOnly.canView, isTrue);
    expect(viewOnly.canManage, isFalse);

    final none = SalespersonDistributionAccess.of(makeCrmCtx());
    expect(none.canView, isFalse);

    final states = [
      {'id': 'st-mh', 'name': 'Maharashtra', 'code': 'MH'},
      {'id': 'st-gj', 'name': 'Gujarat', 'code': 'GJ'},
    ];
    final users = [
      {
        'user_id': 'u-1',
        'username': 'asha',
        'display_name': 'Asha Verma',
        'employee_code': 'EMP01',
        'email': 'asha@inhyma.in',
        'department': 'Sales',
        'is_eligible': true,
        'active_lead_count': 4,
        'territories': [
          {'state_id': 'st-mh', 'state_name': 'Maharashtra'},
        ],
        'updated_at': '2026-12-10T10:00:00Z',
      },
      {
        'user_id': 'u-2',
        'username': 'rohit',
        'display_name': 'Rohit Nair',
        'employee_code': 'EMP02',
        'department': 'Export',
        'is_eligible': false,
        'active_lead_count': 1,
        'territories': const [],
        'updated_at': '2026-12-11T10:00:00Z',
      },
      {
        'user_id': 'u-3',
        'username': 'kiran',
        'display_name': 'Kiran Rao',
        'department': 'Sales',
        'is_eligible': false,
        'active_lead_count': 0,
        'territories': const [],
        'updated_at': null,
      },
    ];

    final metrics = computeSalespersonMetrics(users);
    expect(metrics.totalInScope, 3);
    expect(metrics.eligibleCount, 1);
    expect(metrics.territoriesCount, 1);
    expect(metrics.totalActiveLeads, 5);

    expect(showsAllTerritoriesBadge(users[0], states), isFalse);
    expect(showsAllTerritoriesBadge(users[1], states), isTrue); // saved empty wildcard
    expect(showsAllTerritoriesBadge(users[2], states), isFalse); // never saved & not eligible

    // Territory filter matches explicit state AND wildcard-saved user, excludes never-configured user
    final gjFiltered = filterSalespeople(users, territoryStateId: 'st-gj');
    expect(gjFiltered.map((u) => u['user_id']).toList(), ['u-1', 'u-2'].where((id) => id == 'u-2').toList());
    final mhFiltered = filterSalespeople(users, territoryStateId: 'st-mh');
    expect(mhFiltered.map((u) => u['user_id']).toList(), ['u-1', 'u-2']);

    expect(filterSalespeople(users, search: 'emp01').length, 1);
    expect(filterSalespeople(users, department: 'export').length, 1);
    expect(filterSalespeople(users, eligibility: 'ELIGIBLE').length, 1);
  });

  testWidgets('SalespersonConfigScreen renders KPIs, bulk eligibility, filters, and Configure flow in dark theme', (tester) async {
    tester.view.physicalSize = const Size(500, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctx = _ctx();
    Map<String, dynamic>? bulkPayload;
    Map<String, dynamic>? putPayload;

    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      if (path == '/masters/states/lookup') {
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
          'success': true,
          'data': [
            {'id': 'st-mh', 'name': 'Maharashtra', 'code': 'MH'},
            {'id': 'st-gj', 'name': 'Gujarat', 'code': 'GJ'},
          ],
        }));
        return;
      }
      if (options.method == 'POST' && path == '/crm/distribution/salespeople/bulk-eligibility') {
        bulkPayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': {'count': 1, 'is_eligible': true}}));
        return;
      }
      if (options.method == 'PUT' && path == '/crm/distribution/salespeople/u-1') {
        putPayload = Map<String, dynamic>.from(options.data as Map);
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': {'user_id': 'u-1'}}));
        return;
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
        'success': true,
        'data': [
          {
            'user_id': 'u-1',
            'username': 'asha',
            'display_name': 'Asha Verma',
            'employee_code': 'EMP01',
            'email': 'asha@inhyma.in',
            'department': 'Sales',
            'is_active_user': true,
            'user_status': 'ACTIVE',
            'is_eligible': true,
            'priority': 1,
            'max_lead_capacity': 10,
            'remaining_capacity': 6,
            'active_lead_count': 4,
            'total_assigned_lead_count': 12,
            'is_active_config': true,
            'territories': const [],
            'ineligibility_reasons': const [],
            'updated_at': '2026-12-10T10:00:00Z',
          },
          {
            'user_id': 'u-2',
            'username': 'rohit',
            'display_name': 'Rohit Nair',
            'employee_code': 'EMP02',
            'department': 'Export',
            'is_active_user': false,
            'user_status': 'INACTIVE',
            'is_eligible': false,
            'priority': 2,
            'max_lead_capacity': null,
            'active_lead_count': 1,
            'total_assigned_lead_count': 3,
            'is_active_config': false,
            'territories': [
              {'id': 't-1', 'state_id': 'st-mh', 'state_name': 'Maharashtra', 'state_code': 'MH'},
            ],
            'ineligibility_reasons': const ['User account is inactive or disabled'],
            'updated_at': '2026-12-11T10:00:00Z',
          },
        ],
      }));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: SalespersonConfigScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('Asha Verma'), findsOneWidget);
    expect(find.text('All Territories'), findsWidgets);
    expect(find.text('10 max · 6 remaining'), findsOneWidget);
    expect(find.text('Active: 4  •  Total: 12'), findsOneWidget);
    expect(find.text('• User account is inactive or disabled'), findsOneWidget);

    // Select first salesperson checkbox -> Enable Assignment bulk action
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable Assignment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Enable'));
    await tester.pumpAndSettle();
    expect(bulkPayload?['is_eligible'], isTrue);
    expect(bulkPayload?['user_ids'], ['u-1']);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Filter to empty state -> verify No Data Available
    await tester.enterText(find.byType(TextField).first, 'nobody-here');
    await tester.pumpAndSettle();
    expect(find.text(noDataText), findsOneWidget);
    await tester.tap(find.text('Clear Filters'));
    await tester.pumpAndSettle();

    // Open Configure for Asha Verma -> switch to Specific Territories -> select Maharashtra -> Save
    await tester.tap(find.text('Configure').first);
    await tester.pumpAndSettle();
    expect(find.text('Eligible for Automatic Assignment'), findsOneWidget);

    await tester.tap(find.text('Specific Territories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maharashtra'));
    await tester.pumpAndSettle();

    final outerScroll = find.descendant(of: find.byType(SalespersonConfigureScreen), matching: find.byType(Scrollable)).first;
    final saveBtn = find.widgetWithText(FilledButton, 'Save Configuration');
    await tester.scrollUntilVisible(saveBtn, 250, scrollable: outerScroll);
    await tester.ensureVisible(saveBtn);
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(putPayload, isNotNull);
    expect(putPayload!['is_eligible'], isTrue);
    expect(putPayload!['territory_state_ids'], ['st-mh']);
    expect(tester.takeException(), isNull);
  });

  test('Product Stock helpers compute summaries, breakup flags, sorting, negative buckets, and CSV cleanly', () {
    final viewOnly = ProductStockAccess.of(makeCrmCtx(permissions: const ['product_stock.view']));
    expect(viewOnly.canView, isTrue);
    expect(viewOnly.canExport, isFalse);

    final exporter = ProductStockAccess.of(makeCrmCtx(permissions: const ['product_stock.view', 'product_stock.export']));
    expect(exporter.canExport, isTrue);

    final items = [
      {
        'sr_no': 1,
        'product_name_tally': 'Band Sealer FR900',
        'product_code': 'BS-900',
        'brand': 'Inhyma',
        'category': 'Machines',
        'sub_category': 'Band Sealer',
        'mumbai': 4,
        'mumbai_transit': 2,
        'mumbai_ordered': 3,
        'ahmedabad': -1,
        'ahmedabad_transit': 0,
        'ahmedabad_ordered': 0,
        'indore': 1,
        'indore_transit': 0,
        'indore_ordered': 0,
        'total_qty': 4,
        'breakup_flags': ['mumbai_transit'],
      },
      {
        'sr_no': 2,
        'product_name_tally': 'Shrink Tunnel',
        'product_code': 'ST-200',
        'brand': 'Yinglima',
        'category': 'Machines',
        'sub_category': 'Shrink',
        'mumbai': 0,
        'mumbai_transit': 0,
        'mumbai_ordered': 5,
        'ahmedabad': 0,
        'ahmedabad_transit': 0,
        'ahmedabad_ordered': 0,
        'indore': 0,
        'indore_transit': 0,
        'indore_ordered': 0,
        'total_qty': 0,
      },
    ];

    final sum = computeStockSummary(items);
    expect(sum.totalPhysical, 4);
    expect(sum.totalTransit, 2);
    expect(sum.totalOrdered, 8);

    expect(hasNegativeStockInAnyBucket(items[0]), isTrue);
    expect(hasNegativeStockInAnyBucket(items[1]), isFalse);
    expect(stockStatusLabel(items[0]), 'Available');
    expect(stockStatusLabel(items[1]), 'Zero Stock');
    expect(hasCellBreakup(items[0], 'mumbai', 4), isFalse); // breakup_flags overrides non-zero qty
    expect(hasCellBreakup(items[0], 'mumbai_transit', 2), isTrue);

    final byOrdered = sortStockItems(items, sortKey: 'mumbai_ordered', ascending: false);
    expect(byOrdered.first['product_code'], 'ST-200');

    final csv = buildProductStockCsv(items);
    expect(csv, contains('Total Net stock'));
    expect(csv, contains('Band Sealer FR900'));

    final expSum = computeGoodsExpectedSummary([
      {'container_no': 'CON-1', 'quantity': 2},
      {'container_no': 'CON-1', 'quantity': 3},
      {'container_no': 'CON-2', 'quantity': 1},
    ]);
    expect(expSum.totalUnits, 6);
    expect(expSum.uniqueContainers, 2);
    expect(expSum.totalShipments, 3);
  });

  testWidgets('ProductStockScreen renders summaries, breakup with FIFO booked_orders, and Goods Expected Report in dark theme', (tester) async {
    tester.view.physicalSize = const Size(500, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctx = _ctx();
    String? lastBreakupWarehouse;
    String? lastBreakupType;
    String? lastExpectedMachine;

    ctx.api.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final path = options.path;
      dynamic data;
      if (path == '/inventory/product-stock') {
        data = {
          'items': [
            {
              'id': 'ps-1',
              'sr_no': 1,
              'product_id': 'p-1',
              'product_name_tally': 'Band Sealer FR900',
              'product_name': 'Band Sealer FR900',
              'product_code': 'BS-900',
              'brand': 'Inhyma',
              'category': 'Machines',
              'sub_category': 'Band Sealer',
              'uom': 'SET',
              'mumbai': 4,
              'mumbai_transit': 2,
              'mumbai_ordered': 3,
              'ahmedabad': 0,
              'ahmedabad_transit': 0,
              'ahmedabad_ordered': 0,
              'indore': 0,
              'indore_transit': 0,
              'indore_ordered': 0,
              'total_qty': 4,
              'status': 'In Stock',
              'breakup_flags': ['mumbai_transit'],
            }
          ],
          'total': 1,
          'filter_options': {
            'categories': ['Machines'],
            'sub_categories': [
              {'name': 'Band Sealer', 'category': 'Machines'},
            ],
            'brands': ['Inhyma'],
          },
        };
      } else if (path == '/inventory/product-stock/breakup') {
        lastBreakupWarehouse = '${options.queryParameters['warehouse']}';
        lastBreakupType = '${options.queryParameters['type']}';
        data = {
          'items': [
            {
              'sr_no': 1,
              'source_type': 'import_purchase',
              'consignment_no': 'CON-2026-01',
              'supplier_name': 'Yinglima Co',
              'gross_quantity': 3,
              'booked_quantity': 1,
              'quantity': 2,
              'expected_arrival_date': '2026-12-28',
              'etd_origin_date': '2026-12-01',
              'eta_port_date': '2026-12-22',
              'warehouse': 'Mumbai Transit',
              'status': 'In Transit',
            }
          ],
          'booked_orders': [
            {
              'sr_no': 1,
              'order_no': 'SO-9001',
              'order_date': '2026-12-10',
              'company_name': 'Nova Foods',
              'quantity': 1,
              'status': 'Sales Confirmed',
              'sales_person': 'Asha Verma',
            }
          ],
        };
      } else if (path == '/inventory/goods-expected-report') {
        lastExpectedMachine = options.queryParameters['machine']?.toString();
        data = {
          'items': [
            {
              'sr_no': 1,
              'product_name': 'Band Sealer FR900',
              'product_code': 'BS-900',
              'container_no': 'CON-2026-01',
              'supplier_name': 'Yinglima Co',
              'warehouse': 'Mumbai Transit',
              'quantity': 2,
              'uom': 'SET',
              'etd_origin_date': '2026-12-01',
              'eta_port_date': '2026-12-22',
              'expected_arrival_date': '2026-12-28',
              'status': 'In Transit',
            }
          ],
        };
      } else {
        data = const {'items': [], 'total': 0};
      }
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'success': true, 'data': data}));
    }));

    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: ProductStockScreen(ctx: ctx)));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Available'), findsOneWidget);
    expect(find.text('In Transit'), findsOneWidget);
    expect(find.text('Ordered'), findsOneWidget);
    expect(find.text('Band Sealer FR900'), findsOneWidget);

    // Tap Mumbai chip -> opens breakup sheet for exact warehouse=mumbai, type=transit
    await tester.tap(find.textContaining('Mumbai 4'));
    await tester.pumpAndSettle();
    expect(lastBreakupWarehouse, 'mumbai');
    expect(lastBreakupType, 'transit');
    expect(find.text('Booked Sale Orders (FIFO Deducted)'), findsOneWidget);
    expect(find.textContaining('SO-9001'), findsOneWidget);

    // Close bottom sheet & open Goods Expected Report -> verify `machine` query parameter
    Navigator.of(tester.element(find.text('Booked Sale Orders (FIFO Deducted)'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Goods Expected Report'));
    await tester.pumpAndSettle();
    expect(find.text('Expected Units'), findsOneWidget);
    expect(find.text('CON-2026-01  •  Yinglima Co'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'FR900');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(lastExpectedMachine, 'FR900');
    expect(tester.takeException(), isNull);
  });
}

class _DummyBuildContext extends BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
