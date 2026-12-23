import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/utils/version.dart';
import 'features/auth/state/session_controller.dart';
import 'features/auth/state/session_state.dart';
import 'features/auth/ui/choose_erp_screen.dart';
import 'features/auth/ui/login_screen.dart';
import 'features/auth/ui/setup_screen.dart';
import 'features/auth/ui/splash_screen.dart';
import 'features/auth/ui/update_required_screen.dart';
import 'features/home/home_screen.dart';
import 'features/modules/module_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/offline/offline_queue_screen.dart';
import 'features/search/global_search_screen.dart';
import 'features/profile/profile_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen<SessionState>(sessionProvider, (prev, next) {
    if (prev?.status != next.status || prev?.activeKey != next.activeKey || prev?.update != next.update) refresh.value++;
  });
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) {
      final s = ref.read(sessionProvider);
      final at = state.matchedLocation;
      String? go(String path) => at == path ? null : path;
      switch (s.status) {
        case SessionStatus.starting:
          return go('/splash');
        case SessionStatus.misconfigured:
          return go('/setup');
        case SessionStatus.signedOut:
          return go('/login');
        case SessionStatus.choosingErp:
          return go('/choose-erp');
        case SessionStatus.ready:
          if (s.update == UpdateNeed.required) return go('/update');
          if (at == '/splash' || at == '/login' || at == '/choose-erp' || at == '/setup' || at == '/update') return '/home';
          return null;
      }
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
      GoRoute(path: '/setup', builder: (_, __) => const SetupScreen()),
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/choose-erp', builder: (_, __) => const ChooseErpScreen()),
      GoRoute(path: '/update', builder: (_, __) => const UpdateRequiredScreen()),
      GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
      GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
      GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
      GoRoute(path: '/search', builder: (_, __) => const GlobalSearchScreen()),
      GoRoute(path: '/offline', builder: (_, __) => const OfflineQueueScreen()),
      GoRoute(path: '/m/:key', builder: (_, st) => ModuleScreen(navKey: st.pathParameters['key'] ?? '', query: st.uri.queryParameters)),
    ],
  );
});
