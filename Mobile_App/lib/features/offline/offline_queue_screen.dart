import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/offline.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';

/// Changes saved without a connection: pending ones are sent automatically; ones the server rejected
/// stay here with its message so nothing is lost silently (retry or discard).
class OfflineQueueScreen extends ConsumerStatefulWidget {
  const OfflineQueueScreen({super.key});
  @override
  ConsumerState<OfflineQueueScreen> createState() => _OfflineQueueScreenState();
}

class _OfflineQueueScreenState extends ConsumerState<OfflineQueueScreen> {
  final store = OfflineStore.instance;

  @override
  Widget build(BuildContext context) {
    final items = store.queue;
    return Scaffold(
      appBar: AppBar(title: const Text('Offline changes'), actions: [
        TextButton(
          onPressed: items.isEmpty
              ? null
              : () async {
                  store.retryFailed();
                  await ref.read(sessionProvider.notifier).flushOffline();
                  if (mounted) setState(() {});
                },
          child: const Text('Send now'),
        ),
      ]),
      body: items.isEmpty
          ? const EmptyState(icon: Icons.cloud_done_outlined, title: 'Everything is sent', message: 'Changes you make without signal appear here until they reach the server.')
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final w = items[i];
                final failed = w.status == 'failed';
                return ListTile(
                  leading: Icon(failed ? Icons.error_outline : Icons.schedule_send, color: failed ? AppColors.danger : AppColors.warning),
                  title: Text(w.label),
                  subtitle: Text('${w.erpKey} · ${Fmt.dateTime(w.createdAt.toIso8601String())}${failed ? '\n${w.error ?? 'Rejected by the server'}' : ''}'),
                  isThreeLine: failed,
                  trailing: IconButton(
                    tooltip: 'Discard',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (d) => AlertDialog(
                          title: const Text('Discard this change?'),
                          content: const Text('It will not be sent to the server.'),
                          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard'))],
                        ),
                      );
                      if (ok == true) setState(() => store.remove(w.id));
                    },
                  ),
                );
              },
            ),
    );
  }
}
