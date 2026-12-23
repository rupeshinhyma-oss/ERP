import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/session/models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../state/session_controller.dart';

IconData erpIcon(ErpTarget t) => t.isControlPlane
    ? Icons.dashboard_customize_outlined
    : (t.key == 'yinglima' ? Icons.public : Icons.precision_manufacturing_outlined);

class ChooseErpScreen extends ConsumerWidget {
  const ChooseErpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final targets = s.availableTargets;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose ERP'),
        actions: [TextButton(onPressed: () => ref.read(sessionProvider.notifier).logout(), child: const Text('Sign out'))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (s.notice != null) ...[ErrorBanner(s.notice!, onClose: ref.read(sessionProvider.notifier).clearNotice), const SizedBox(height: 12)],
        Text('Hi ${s.central?.displayName.isNotEmpty == true ? s.central!.displayName : s.central?.email ?? ''}',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text('Where do you want to work?', style: TextStyle(color: AppColors.slate500)),
        const SizedBox(height: 16),
        if (targets.isEmpty)
          const EmptyState(icon: Icons.lock_outline, title: 'No ERP access yet', message: 'Ask an administrator to give you access in ERP_Main.'),
        for (final t in targets) ...[
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: CircleAvatar(backgroundColor: AppColors.primary.withValues(alpha: 0.1), child: Icon(erpIcon(t), color: AppColors.primary)),
              title: Text(t.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(t.isControlPlane ? 'Control plane' : t.key.toUpperCase()),
              trailing: s.busy ? null : const Icon(Icons.chevron_right),
              onTap: s.busy
                  ? null
                  : () async {
                      try {
                        await ref.read(sessionProvider.notifier).selectErp(t.key);
                      } on ApiException catch (e) {
                        if (context.mounted) showSnack(context, e.message, error: true);
                      }
                    },
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (s.busy) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      ]),
    );
  }
}
