import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';
import '../modules/inhyma/feed_screen.dart';
import '../modules/inhyma/tasks_screen.dart';
import '../modules/inhyma/technical_tasks_screen.dart';
import '../shell/module_registry.dart';
import '../shell/nav_icons.dart';
import '../shell/nav_models.dart';

/// Opens a menu entry: the native screen when it exists, otherwise a placeholder
/// that opens the same page in the web app with automatic sign-in (SSO handover).
class ModuleScreen extends ConsumerWidget {
  const ModuleScreen({super.key, required this.navKey, this.query = const {}});
  final String navKey;
  final Map<String, String> query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctx = ref.watch(sessionProvider.select((s) => s.active));
    if (ctx == null) return const Scaffold(body: SizedBox.shrink());
    final item = findNavItem(ctx.target.key, navKey);
    if (item == null || !isNavItemVisible(item, ctx)) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.lock_outline, title: 'Not available', message: 'You do not have access to this module.'),
      );
    }
    if (ctx.target.key == 'inhyma' && navKey == 'feed' && (query['tab'] != null || query['conversation_id'] != null)) {
      return FeedScreen(
        ctx: ctx,
        initialTab: query['tab'] == 'messages' || query['tab'] == 'chats' || query['conversation_id'] != null ? 1 : 0,
        initialConversationId: query['conversation_id'],
      );
    }
    if (ctx.target.key == 'inhyma' && navKey == 'tasks' && query['task_id'] != null) {
      return TasksScreen(ctx: ctx, initialTaskId: query['task_id']);
    }
    if (ctx.target.key == 'inhyma' && navKey == 'technical-tasks' && (query['id'] ?? query['task_id']) != null) {
      return TechnicalTasksScreen(ctx: ctx, initialTaskId: query['id'] ?? query['task_id']);
    }
    final native = nativeModuleFor(ctx.target.key, navKey);
    if (native != null) return native(context, ctx, item);

    final session = ref.read(sessionProvider.notifier);
    final hasLink = session.hasWebLink(ctx.target.key);
    return Scaffold(
      appBar: AppBar(title: Text(item.label)),
      body: EmptyState(
        icon: navIcon(item.icon),
        title: '${item.label} is coming to the app soon',
        message: !hasLink
            ? 'Use the web version for now.'
            : 'Until then you can open it in the web version — you will be signed in automatically.',
        action: !hasLink
            ? null
            : FilledButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open in web'),
                onPressed: () async {
                  final link = await session.webLink(ctx.target.key, item.path);
                  if (link != null) await launchUrl(link, mode: LaunchMode.externalApplication);
                },
              ),
      ),
    );
  }
}
