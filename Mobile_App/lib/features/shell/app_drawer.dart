import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/brand_logo.dart';
import '../auth/state/session_controller.dart';
import 'erp_switcher.dart';
import 'nav_icons.dart';
import 'nav_models.dart';

/// Side menu: the web sidebar for the active ERP, filtered by permissions.
class AppDrawer extends ConsumerWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    final ctx = s.active;
    if (ctx == null) return const Drawer();
    final profile = ctx.profile;
    final sections = visibleNav(ctx);
    return Drawer(
      child: SafeArea(
        child: Column(children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            leading: BrandLogo(apiBase: ctx.target.apiBase, logoUrl: ctx.bootstrap?.branding.logoUrl, name: ctx.bootstrap?.branding.companyName ?? ctx.target.name),
            title: Text(ctx.bootstrap?.branding.companyName ?? ctx.target.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(ctx.target.name),
            trailing: s.availableTargets.length > 1
                ? IconButton(
                    tooltip: 'Switch ERP',
                    icon: const Icon(Icons.swap_horiz),
                    onPressed: () {
                      Navigator.pop(context);
                      showErpSwitcher(context, ref);
                    },
                  )
                : null,
          ),
          const Divider(),
          Expanded(
            child: ListView(padding: EdgeInsets.zero, children: [
              for (final section in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
                  child: Text(section.label, style: const TextStyle(fontSize: 11.5, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: AppColors.slate500)),
                ),
                for (final item in section.items)
                  if (item.isGroup)
                    ExpansionTile(
                      leading: Icon(navIcon(item.icon)),
                      title: Text(item.label),
                      childrenPadding: const EdgeInsets.only(left: 16),
                      children: [for (final c in item.children!) _tile(context, c)],
                    )
                  else
                    _tile(context, item),
              ],
            ]),
          ),
          const Divider(),
          ListTile(
            leading: CircleAvatar(radius: 16, child: Text(profile?.initials ?? 'U', style: const TextStyle(fontSize: 12))),
            title: Text(profile?.bestName ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(ctx.isSuperAdmin ? 'Admin' : 'User'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.pop(context);
              context.push('/profile');
            },
          ),
        ]),
      ),
    );
  }

  Widget _tile(BuildContext context, NavItem item) => ListTile(
        dense: true,
        leading: Icon(navIcon(item.icon), size: 22),
        title: Text(item.label, style: const TextStyle(fontSize: 14.5)),
        onTap: () {
          Navigator.pop(context);
          if (item.key == 'dashboard') {
            context.go('/home');
          } else {
            context.push('/m/${item.key}');
          }
        },
      );
}
