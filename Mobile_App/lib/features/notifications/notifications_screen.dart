import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../core/network/live_events.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/utils/link_resolver.dart';
import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';
import '../auth/state/session_state.dart';

/// Unread count for the active ERP (GET /notifications/unread-count), refreshed every minute and on demand.
final unreadCountProvider = StateNotifierProvider<UnreadCount, int>((ref) => UnreadCount(ref));

class UnreadCount extends StateNotifier<int> {
  UnreadCount(this.ref) : super(0) {
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => refresh());
    _live = LiveEvents.instance.events.where((e) => e.entity == 'notification').listen((_) => refresh());
    ref.listen<String?>(sessionProvider.select((s) => s.activeKey), (_, __) => refresh(), fireImmediately: true);
  }
  final Ref ref;
  Timer? _timer;
  StreamSubscription<LiveEvent>? _live;

  Future<void> refresh() async {
    final ctx = ref.read(sessionProvider).active;
    if (ctx == null || ctx.target.isControlPlane) {
      state = 0;
      return;
    }
    try {
      final d = await ctx.api.get('/notifications/unread-count');
      if (d is Map) state = (d['unread_count'] as num?)?.toInt() ?? 0;
    } on ApiException {
      // keep last value
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live?.cancel();
    super.dispose();
  }
}

/// Bell with unread badge for app bars.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctx = ref.watch(sessionProvider.select((s) => s.active));
    if (ctx == null || ctx.target.isControlPlane) return const SizedBox.shrink();
    final count = ref.watch(unreadCountProvider);
    return IconButton(
      tooltip: 'Notifications',
      onPressed: () => context.push('/notifications'),
      icon: Badge(isLabelVisible: count > 0, label: Text(count > 99 ? '99+' : '$count'), child: const Icon(Icons.notifications_none)),
    );
  }
}

/// Inbox of the active ERP: GET /notifications (latest 100), tap = mark read + open the linked module,
/// "Mark all read" = POST /notifications/read-all.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});
  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  List<Map<String, dynamic>>? _items;
  String? _error;
  bool _unreadOnly = false;

  ErpContext? get _ctx => ref.read(sessionProvider).active;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ctx = _ctx;
    if (ctx == null) return;
    try {
      final d = await ctx.api.get('/notifications', query: {'limit': 100, 'unread_only': _unreadOnly});
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      if (mounted) {
        setState(() {
          _items = (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
    ref.read(unreadCountProvider.notifier).refresh();
  }

  Future<void> _open(Map<String, dynamic> n) async {
    final ctx = _ctx;
    if (ctx == null) return;
    if (n['is_read'] != true) {
      try {
        await ctx.api.post('/notifications/${n['id']}/read', body: const {});
      } on ApiException {
        // opening still works
      }
    }
    if (!mounted) return;
    final route = routeForLink(ctx.target.key, n['link']?.toString());
    if (route != '/home') {
      await context.push(route);
    }
    _load();
  }

  Future<void> _readAll() async {
    try {
      await _ctx?.api.post('/notifications/read-all', body: const {});
      _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: _unreadOnly ? 'Show all' : 'Unread only',
            icon: Icon(_unreadOnly ? Icons.filter_alt : Icons.filter_alt_outlined),
            onPressed: () {
              setState(() => _unreadOnly = !_unreadOnly);
              _load();
            },
          ),
          TextButton(onPressed: _readAll, child: const Text('Mark all read')),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _error != null && items == null
            ? ListView(children: [Padding(padding: const EdgeInsets.all(16), child: ErrorBanner(_error!))])
            : items == null
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? ListView(children: const [SizedBox(height: 120), EmptyState(icon: Icons.notifications_none, title: noDataText, message: 'No notifications')])
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final n = items[i];
                          final unread = n['is_read'] != true;
                          return ListTile(
                            tileColor: unread ? AppColors.primary.withValues(alpha: 0.05) : null,
                            leading: Icon(unread ? Icons.circle : Icons.circle_outlined, size: 12, color: unread ? AppColors.primary : AppColors.slate300),
                            title: Text('${n['title'] ?? ''}', style: TextStyle(fontWeight: unread ? FontWeight.w700 : FontWeight.w500)),
                            subtitle: Text('${n['message'] ?? ''}\n${Fmt.dateTime(n['created_at'])}', maxLines: 3, overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            onTap: () => _open(n),
                          );
                        },
                      ),
      ),
    );
  }
}
