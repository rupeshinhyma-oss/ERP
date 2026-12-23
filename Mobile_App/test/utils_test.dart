import 'package:flutter/material.dart';
import 'package:erp_mobile/core/config/app_config.dart';
import 'package:erp_mobile/core/session/models.dart';
import 'package:erp_mobile/core/utils/version.dart';
import 'package:erp_mobile/core/widgets/date_range_filter.dart';
import 'package:erp_mobile/features/auth/data/ecosystem_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:convert';

void main() {
  test('version comparison', () {
    expect(compareVersions('1.2.10', '1.2.9'), greaterThan(0));
    expect(updateNeed(current: '1.0.0', minSupported: '1.1.0', latest: '1.2.0'), UpdateNeed.required);
    expect(updateNeed(current: '1.1.0', minSupported: '1.1.0', latest: '1.2.0'), UpdateNeed.optional);
    expect(updateNeed(current: '1.2.0', minSupported: '1.1.0', latest: '1.2.0'), UpdateNeed.none);
  });

  test('api base cleaning', () {
    expect(AppConfig.cleanApiBase(' https://x.onrender.com/api/v1/ '), 'https://x.onrender.com');
  });

  test('date presets match the web', () {
    final today = DateTime(2026, 11, 26);
    expect(const DateFilter(preset: RangePreset.last7).resolve(today), DateTimeRange(start: DateTime(2026, 11, 20), end: today));
    expect(const DateFilter(preset: RangePreset.nextMonth).resolve(today), DateTimeRange(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 31)));
    expect(DateFilter.empty.resolve(today), isNull);
  });

  test('handover token has the web format', () {
    const s = CentralSession(sessionId: 'abc', email: 'a@x.com', displayName: 'A', role: 'global_user', userType: 'global_user', allowedErps: ['inhyma']);
    final decoded = jsonDecode(utf8.decode(base64.decode(EcosystemApi.buildHandoverToken(s)))) as Map;
    expect(decoded['sig'], 'ihm_erp_sso_v1');
    expect(decoded['session_id'], 'abc');
    expect(decoded['allowed_erps'], ['inhyma']);
  });

  test('ERP access rules', () {
    const t = ErpTarget(key: 'inhyma', name: 'Inhyma', apiBase: 'x', kind: ErpKind.spoke);
    const y = ErpTarget(key: 'yinglima', name: 'Y', apiBase: 'y', kind: ErpKind.spoke);
    const s = CentralSession(sessionId: 'abc', email: 'a', displayName: '', role: 'global_user', userType: 'global_user', allowedErps: ['erp-01']);
    expect(s.mayUse(t), isTrue);
    expect(s.mayUse(y), isFalse);
  });
}
