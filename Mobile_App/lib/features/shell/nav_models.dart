import '../../core/session/models.dart';
import '../auth/state/session_state.dart';
import 'nav_registry.g.dart';

/// Same shape as the web's NavItem / NavSection (src/lib/nav.ts).
class NavItem {
  const NavItem({
    required this.key,
    required this.label,
    this.path = '',
    this.icon = '',
    this.permission,
    this.anyPermissions,
    this.superAdminOnly = false,
    this.allowActiveSalesperson,
    this.children,
  });

  final String key;
  final String label;
  final String path;
  final String icon;
  final String? permission;
  final List<String>? anyPermissions;
  final bool superAdminOnly;

  /// Inhyma: 'leads' / 'pipelines' — the item also shows for an active configured CRM
  /// salesperson (Auth.isActiveSalesperson) without an explicit permission grant.
  final String? allowActiveSalesperson;
  final List<NavItem>? children;

  bool get isGroup => children != null && children!.isNotEmpty;
}

class NavSection {
  const NavSection({required this.label, required this.items});
  final String label;
  final List<NavItem> items;
}

List<NavSection> navFor(String erpKey) => switch (erpKey) {
      'inhyma' => inhymaNav,
      'yinglima' => yinglimaNav,
      ErpTarget.controlPlaneKey => controlPlaneNav,
      _ => const [],
    };

/// Web AppShell rule: an item shows when its permission (or any of its
/// anyPermissions) is granted; a group shows when at least one child shows;
/// a section disappears when it has no visible items.
bool isNavItemVisible(NavItem item, ErpContext ctx) {
  if (item.isGroup) return item.children!.any((c) => isNavItemVisible(c, ctx));
  if (item.superAdminOnly && !ctx.isSuperAdmin) return false;
  if (item.allowActiveSalesperson != null && ctx.isActiveSalesperson(item.allowActiveSalesperson)) return true;
  if (item.anyPermissions != null && item.anyPermissions!.isNotEmpty && !ctx.canAny(item.anyPermissions!)) return false;
  return ctx.can(item.permission);
}

List<NavSection> visibleNav(ErpContext ctx) {
  final out = <NavSection>[];
  for (final section in navFor(ctx.target.key)) {
    final items = <NavItem>[];
    for (final item in section.items) {
      if (!isNavItemVisible(item, ctx)) continue;
      if (item.isGroup) {
        items.add(NavItem(
          key: item.key,
          label: item.label,
          icon: item.icon,
          children: item.children!.where((c) => isNavItemVisible(c, ctx)).toList(),
        ));
      } else {
        items.add(item);
      }
    }
    if (items.isNotEmpty) out.add(NavSection(label: section.label, items: items));
  }
  return out;
}

/// Flat list of visible leaf items (for search / lookups by key).
List<NavItem> visibleLeaves(ErpContext ctx) => [
      for (final s in visibleNav(ctx))
        for (final i in s.items) ...(i.isGroup ? i.children! : [i]),
    ];

NavItem? findNavItem(String erpKey, String key) {
  for (final s in navFor(erpKey)) {
    for (final i in s.items) {
      if (i.key == key) return i;
      for (final c in i.children ?? const <NavItem>[]) {
        if (c.key == key) return c;
      }
    }
  }
  return null;
}
