import 'package:erp_mobile/core/session/models.dart';
import 'package:erp_mobile/core/widgets/lookup_kit.dart';
import 'package:erp_mobile/features/auth/data/erp_auth_handler.dart';
import 'package:erp_mobile/features/auth/state/session_state.dart';
import 'package:erp_mobile/features/modules/inhyma/contacts_extra_screens.dart';
import 'package:erp_mobile/features/modules/inhyma/forms/sales_forms.dart';
import 'package:erp_mobile/features/shell/module_registry.dart';
import 'package:erp_mobile/features/shell/nav_models.dart';
import 'package:erp_mobile/core/network/api_client.dart';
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
}

class _DummyBuildContext extends BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
