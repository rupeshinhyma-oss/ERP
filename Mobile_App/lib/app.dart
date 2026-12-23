import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/network/offline.dart';
import 'core/providers.dart';
import 'core/push/push_service.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/link_resolver.dart';
import 'features/auth/state/session_controller.dart';
import 'features/auth/state/session_state.dart';
import 'features/auth/ui/app_lock.dart';
import 'features/notifications/notifications_screen.dart';
import 'router.dart';

class ErpApp extends ConsumerStatefulWidget {
  const ErpApp({super.key});
  @override
  ConsumerState<ErpApp> createState() => _ErpAppState();
}

class _ErpAppState extends ConsumerState<ErpApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<PushMessage>? _pushSub;
  StreamSubscription<OfflineEvent>? _offlineSub;
  DateTime? _lastCacheNote;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(sessionProvider.notifier).start());
    _pushSub = ref.read(pushServiceProvider).messages.listen(_onPush);
    _offlineSub = OfflineStore.instance.events.listen(_onOffline);
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    _offlineSub?.cancel();
    super.dispose();
  }

  void _onOffline(OfflineEvent e) {
    final m = _messenger.currentState;
    if (m == null) return;
    String? text;
    switch (e.kind) {
      case OfflineEventKind.queued:
        text = 'No connection — saved on this phone. It will be sent automatically.';
      case OfflineEventKind.flushed:
        text = '${e.count} offline change${e.count == 1 ? '' : 's'} sent.';
      case OfflineEventKind.failed:
        text = '${e.count} offline change${e.count == 1 ? ' was' : 's were'} rejected by the server — see Profile › Offline changes.';
      case OfflineEventKind.servedFromCache:
        final now = DateTime.now();
        if (_lastCacheNote != null && now.difference(_lastCacheNote!) < const Duration(minutes: 2)) return;
        _lastCacheNote = now;
        text = 'Offline — showing the last saved copy.';
      case OfflineEventKind.online:
        return;
    }
    m.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
  }

  Future<void> _onPush(PushMessage m) async {
    ref.read(unreadCountProvider.notifier).refresh();
    if (m.tapped) {
      // Open the ERP the notification came from (switching if needed), then the linked module.
      final session = ref.read(sessionProvider);
      if (session.status != SessionStatus.ready) return;
      final erp = m.erpKey.isNotEmpty ? m.erpKey : (session.activeKey ?? '');
      if (erp.isNotEmpty && erp != session.activeKey && session.availableTargets.any((t) => t.key == erp)) {
        try {
          await ref.read(sessionProvider.notifier).selectErp(erp);
        } catch (_) {
          return;
        }
      }
      final route = routeForLink(erp, m.link);
      final router = ref.read(routerProvider);
      router.go('/home');
      if (route != '/home') router.push(route);
      return;
    }
    _messenger.currentState?.showSnackBar(SnackBar(
      content: Text(m.body.isEmpty ? m.title : '${m.title}\n${m.body}'),
      duration: const Duration(seconds: 5),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Inhyma ERP',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      routerConfig: router,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en', 'IN'), Locale('en', 'GB'), Locale('en', 'US')],
      builder: (context, child) => AppLock(child: child ?? const SizedBox.shrink()),
    );
  }
}
