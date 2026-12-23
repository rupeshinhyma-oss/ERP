import 'package:erp_mobile/core/config/app_config.dart';
import 'package:erp_mobile/core/network/api_exception.dart';
import 'package:erp_mobile/core/providers.dart';
import 'package:erp_mobile/core/storage/secure_store.dart';
import 'package:erp_mobile/features/auth/data/ecosystem_api.dart';
import 'package:erp_mobile/features/auth/state/session_controller.dart';
import 'package:erp_mobile/features/auth/state/session_state.dart';
import 'package:erp_mobile/features/auth/ui/setup_screen.dart';
import 'package:erp_mobile/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemorySecureStore extends SecureStore {
  final Map<String, String> _secrets = {};

  @override
  Future<String?> read(String key) async => _secrets[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _secrets.remove(key);
    } else {
      _secrets[key] = value;
    }
  }

  @override
  Future<void> deleteByPrefix(String prefix) async {
    _secrets.removeWhere((k, _) => k.startsWith(prefix));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppConfig.allowBundledEnv = false;
    AppConfig.resetBundledForTest();
    AppConfig.setRuntimeErpMainApiUrl(null);
  });

  tearDown(() {
    AppConfig.allowBundledEnv = true;
    AppConfig.resetBundledForTest();
    AppConfig.setRuntimeErpMainApiUrl(null);
  });

  test('isValidApiBase rejects empty, relative, or non-http URLs', () {
    expect(AppConfig.isValidApiBase(''), isFalse);
    expect(AppConfig.isValidApiBase('/api/v1'), isFalse);
    expect(AppConfig.isValidApiBase('localhost:8000'), isFalse);
    expect(AppConfig.isValidApiBase('ftp://example.com'), isFalse);
    expect(AppConfig.isValidApiBase('http://'), isFalse);
    expect(AppConfig.isValidApiBase('http://192.168.1.10:8000'), isTrue);
    expect(AppConfig.isValidApiBase('https://erp-main.onrender.com/api/v1/'), isTrue);
  });

  test('EcosystemApi construction does not throw invalid baseUrl when unconfigured', () {
    expect(AppConfig.isConfigured, isFalse);
    final api = EcosystemApi();
    expect(() => api.central, throwsA(isA<ApiException>()));

    AppConfig.setRuntimeErpMainApiUrl('https://erp-main.example.com/api/v1/');
    expect(AppConfig.isConfigured, isTrue);
    expect(api.central.apiV1, 'https://erp-main.example.com/api/v1');
  });

  test('applyBundledEnvMap populates ERP_Main and fallback spoke URLs from env/production.json', () {
    AppConfig.applyBundledEnvMap({
      'APP_ENV': 'production',
      'ERP_MAIN_API_URL': 'https://erp-main-backend-ti6d.onrender.com/',
      'INHYMA_API_URL': 'https://inhyma.onrender.com/api/v1',
      'YINGLIMA_API_URL': '',
    });
    expect(AppConfig.isConfigured, isTrue);
    expect(AppConfig.hasBuildTimeConfig, isTrue);
    expect(AppConfig.erpMainApiBase, 'https://erp-main-backend-ti6d.onrender.com');
    expect(AppConfig.fallbackErpApis, {'inhyma': 'https://inhyma.onrender.com'});
  });

  testWidgets('unconfigured startup routes cleanly to SetupScreen without baseUrl crash', (tester) async {
    final store = _MemorySecureStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(store),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final router = ref.watch(routerProvider);
            return MaterialApp.router(routerConfig: router);
          },
        ),
      ),
    );

    final element = tester.element(find.byType(MaterialApp));
    final container = ProviderScope.containerOf(element);
    await container.read(sessionProvider.notifier).start();
    await tester.pumpAndSettle();

    expect(container.read(sessionProvider).status, SessionStatus.misconfigured);
    expect(find.byType(SetupScreen), findsOneWidget);
    expect(find.text('App not configured'), findsOneWidget);
  });
}
