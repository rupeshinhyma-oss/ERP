import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';
import '../auth/ui/choose_erp_screen.dart';

/// Bottom sheet listing the systems this user may use (same as the web's EcosystemSwitcher).
Future<void> showErpSwitcher(BuildContext context, WidgetRef ref) async {
  final s = ref.read(sessionProvider);
  final key = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Switch ERP', style: TextStyle(fontWeight: FontWeight.w600))),
        for (final t in s.availableTargets)
          ListTile(
            leading: Icon(erpIcon(t)),
            title: Text(t.name),
            trailing: t.key == s.activeKey ? const Icon(Icons.check_circle, color: Colors.green) : null,
            onTap: () => Navigator.pop(ctx, t.key),
          ),
      ]),
    ),
  );
  if (key == null || key == s.activeKey || !context.mounted) return;
  try {
    await ref.read(sessionProvider.notifier).selectErp(key);
    if (context.mounted) context.go('/home');
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
  }
}
