import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/version.dart';
import '../../core/widgets/common.dart';
import '../auth/state/session_controller.dart';
import '../auth/ui/update_required_screen.dart';
import '../notifications/notifications_screen.dart';
import '../shell/app_drawer.dart';
import 'dashboard_cards.dart';
import '../shell/erp_switcher.dart';
import '../shell/nav_icons.dart';
import '../shell/nav_models.dart';

/// Home of the active ERP: every module the user may open, grouped like the web
/// sidebar, with instant search (≈60 modules in Inhyma is a lot to scroll).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _query = '';
  int _refreshTick = 0;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionProvider);
    final ctx = s.active;
    if (ctx == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final sections = visibleNav(ctx);
    final q = _query.trim().toLowerCase();
    final firstName = (ctx.profile?.bestName ?? '').split(' ').first;

    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppBar(
        title: InkWell(
          onTap: s.availableTargets.length > 1 ? () => showErpSwitcher(context, ref) : null,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(ctx.target.name, overflow: TextOverflow.ellipsis)),
            if (s.availableTargets.length > 1) const Icon(Icons.expand_more),
          ]),
        ),
        actions: [
          IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: () => context.push('/search')),
          const NotificationBell(),
          IconButton(
            icon: CircleAvatar(radius: 15, child: Text(ctx.profile?.initials ?? 'U', style: const TextStyle(fontSize: 11))),
            onPressed: () => context.push('/profile'),
          ),
        ],
      ),
      body: Column(children: [
        if (s.offline)
          const InfoBanner(icon: Icons.cloud_off, text: 'Offline — showing saved data. Changes need a connection.'),
        if (s.update == UpdateNeed.optional)
          InfoBanner(
            icon: Icons.system_update,
            text: 'A new version of the app is available.',
            color: AppColors.info,
            action: UpdateRequiredScreen.storeUrl.isEmpty
                ? null
                : TextButton(onPressed: () => launchUrl(Uri.parse(UpdateRequiredScreen.storeUrl), mode: LaunchMode.externalApplication), child: const Text('Update')),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              setState(() => _refreshTick++);
              await ref.read(sessionProvider.notifier).refreshActive();
            },
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
              Text('Hello${firstName.isEmpty ? '' : ', $firstName'}', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(ctx.bootstrap?.branding.companyName ?? '', style: const TextStyle(color: AppColors.slate500)),
              const SizedBox(height: 14),
              if (q.isEmpty) ...[DashboardCards(key: ValueKey(ctx.target.key), ctx: ctx, refreshTick: _refreshTick), const SizedBox(height: 14)],
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(hintText: 'Search modules', prefixIcon: Icon(Icons.search), isDense: true),
              ),
              const SizedBox(height: 8),
              for (final section in sections) ..._section(context, section, q),
            ]),
          ),
        ),
      ]),
    );
  }

  List<Widget> _section(BuildContext context, NavSection section, String q) {
    final leaves = [
      for (final i in section.items) ...(i.isGroup ? i.children! : [i]),
    ].where((i) => i.key != 'dashboard' && (q.isEmpty || i.label.toLowerCase().contains(q) || section.label.toLowerCase().contains(q))).toList();
    if (leaves.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(section.label, style: const TextStyle(fontSize: 12, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: AppColors.slate500)),
      ),
      GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.0,
        children: [
          for (final item in leaves)
            Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.push('/m/${item.key}'),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(navIcon(item.icon), color: AppColors.primary, size: 28),
                    const SizedBox(height: 8),
                    Text(item.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2)),
                  ]),
                ),
              ),
            ),
        ],
      ),
    ];
  }
}
