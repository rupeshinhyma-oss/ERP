import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// ERP_Main › Users & Access › Global Users — search, status / "no ERP access" filters; per user:
/// profile, status change (ACTIVE / SUSPENDED / DISABLED, needs platform.user.disable) and the user's
/// ERP access (suspend / restore / revoke a membership, needs platform.user.update).
/// Endpoints: GET /global/users, GET /global/users/{id}, PATCH /global/users/{id}/status,
/// GET /global/users/{id}/memberships, POST /global/memberships/{id}/suspend|restore|revoke.
class GlobalUsersScreen extends StatefulWidget {
  const GlobalUsersScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<GlobalUsersScreen> createState() => _GlobalUsersScreenState();
}

class _GlobalUsersScreenState extends State<GlobalUsersScreen> {
  Map<String, String> _filters = {};
  int _tick = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Global Users'),
          actions: [
            FilterButton(
              count: _filters.length,
              onPressed: () async {
                final next = await showFilterSheet(context, current: _filters, fields: const [
                  FilterField(key: 'status', label: 'Status', options: {'ACTIVE': 'Active', 'SUSPENDED': 'Suspended', 'DISABLED': 'Disabled'}),
                  FilterField(key: 'no_erp', label: 'ERP access', options: {'true': 'No ERP access yet'}),
                ]);
                if (next != null) setState(() => _filters = next);
              },
            ),
          ],
        ),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_filters|$_tick',
          searchHint: 'Search name or email…',
          emptyTitle: 'No users',
          loader: (page, search, cancel) async {
            const size = 50;
            final d = await widget.ctx.api.get('/global/users', query: {'limit': size, 'offset': (page - 1) * size, 'search': search, ..._filters}, cancel: cancel);
            final list = d is List ? d : const [];
            return pageOf(list, page: page, pageSize: size, total: (page - 1) * size + list.length + (list.length == size ? 1 : 0));
          },
          itemBuilder: (context, u) => RecordCard(
            leading: CircleAvatar(child: Text(_initials('${u['display_name'] ?? u['primary_email'] ?? ''}'))),
            title: Fmt.text(u['display_name']),
            trailing: StatusChip('${u['status']}'.toLowerCase() == 'active' ? 'active' : 'inactive', label: Fmt.label('${u['status'] ?? ''}'.toLowerCase())),
            lines: [MetaLine(Icons.email_outlined, Fmt.text(u['primary_email'])), MetaLine(Icons.event_outlined, 'Created ${Fmt.date(u['created_at'])}')],
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _UserDetail(ctx: widget.ctx, id: '${u['id']}')));
              if (changed == true && mounted) setState(() => _tick++);
            },
          ),
        ),
      );
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'[\s@.]+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.length > 1 ? parts[0][0] + parts[1][0] : parts[0][0]).toUpperCase();
}

class _UserBundle {
  const _UserBundle(this.user, this.memberships);
  final Map<String, dynamic> user;
  final List<Map<String, dynamic>> memberships;
}

class _UserDetail extends StatefulWidget {
  const _UserDetail({required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;
  @override
  State<_UserDetail> createState() => _UserDetailState();
}

class _UserDetailState extends State<_UserDetail> {
  bool _changed = false;
  Key _key = UniqueKey();

  bool get _canDisable => widget.ctx.can('platform.user.disable');
  bool get _canUpdate => widget.ctx.can('platform.user.update');

  Future<_UserBundle> _load() async {
    final api = widget.ctx.api;
    final user = Map<String, dynamic>.from(await api.get('/global/users/${widget.id}') as Map);
    List<Map<String, dynamic>> ms = const [];
    try {
      final d = await api.get('/global/users/${widget.id}/memberships');
      ms = (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } on ApiException catch (e) {
      if (!e.isForbidden) rethrow;
    }
    return _UserBundle(user, ms);
  }

  void _refresh() => setState(() {
        _changed = true;
        _key = UniqueKey();
      });

  Future<String?> _reason(String title, {bool required = false}) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: required ? 'Reason *' : 'Reason (optional)')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          FilledButton(onPressed: () => Navigator.pop(d, !required || c.text.trim().isNotEmpty), child: const Text('Confirm')),
        ],
      ),
    );
    final text = c.text.trim();
    c.dispose();
    return ok == true ? text : null;
  }

  Future<void> _setStatus(String status) async {
    final confirm = await _reason('Set user to ${Fmt.label(status.toLowerCase())}?');
    if (confirm == null) return;
    try {
      await widget.ctx.api.patch('/global/users/${widget.id}/status', body: {'status': status});
      if (mounted) showSnack(context, 'Status updated.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _membership(Map<String, dynamic> m, String action) async {
    final reason = await _reason('${Fmt.label(action)} access to ${m['erp_display_name'] ?? m['erp_name'] ?? m['erp_key']}?', required: action == 'revoke');
    if (reason == null) return;
    try {
      await widget.ctx.api.post('/global/memberships/${m['id']}/$action', body: {if (reason.isNotEmpty) 'reason': reason});
      if (mounted) showSnack(context, 'Access updated.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_changed);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('User')),
          body: DetailLoader<_UserBundle>(
            key: _key,
            load: _load,
            builder: (context, b, _) {
              final u = b.user;
              final status = '${u['status'] ?? ''}'.toUpperCase();
              return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(14),
                    leading: CircleAvatar(radius: 24, child: Text(_initials('${u['display_name'] ?? u['primary_email'] ?? ''}'))),
                    title: Text(Fmt.text(u['display_name']), style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(Fmt.text(u['primary_email'])),
                    trailing: StatusChip(status == 'ACTIVE' ? 'active' : 'inactive', label: Fmt.label(status.toLowerCase())),
                  ),
                ),
                const SizedBox(height: 12),
                if (_canDisable)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      if (status != 'ACTIVE') FilledButton.tonalIcon(icon: const Icon(Icons.check_circle_outline), label: const Text('Activate'), onPressed: () => _setStatus('ACTIVE')),
                      if (status != 'SUSPENDED') FilledButton.tonalIcon(icon: const Icon(Icons.pause_circle_outline), label: const Text('Suspend'), onPressed: () => _setStatus('SUSPENDED')),
                      if (status != 'DISABLED')
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(foregroundColor: AppColors.danger),
                          icon: const Icon(Icons.block),
                          label: const Text('Disable'),
                          onPressed: () => _setStatus('DISABLED'),
                        ),
                    ]),
                  ),
                DetailSection(title: 'Account', rows: [
                  ('User id', Fmt.text(u['id'])),
                  ('External identity', Fmt.text(u['external_identity_id'])),
                  ('Created', Fmt.dateTime(u['created_at'])),
                  ('Updated', Fmt.dateTime(u['updated_at'])),
                ]),
                const Text('ERP access', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                if (b.memberships.isEmpty) const Text('No ERP access. Link an ERP account from the web dashboard.', style: TextStyle(color: AppColors.slate500)),
                for (final m in b.memberships)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: RecordCard(
                      title: Fmt.text(m['erp_display_name'] ?? m['erp_name'] ?? m['erp_key']),
                      trailing: StatusChip('${m['status']}'.toLowerCase() == 'active' ? 'active' : ('${m['status']}'.toLowerCase() == 'pending' ? 'pending' : 'inactive'), label: Fmt.label('${m['status'] ?? ''}'.toLowerCase())),
                      lines: [
                        MetaLine(Icons.link, 'Linked ${Fmt.date(m['linked_at'])}${m['verified_at'] != null ? '  ·  verified ${Fmt.date(m['verified_at'])}' : ''}'),
                        if (m['last_seen_at'] != null) MetaLine(Icons.visibility_outlined, 'Last seen ${Fmt.dateTime(m['last_seen_at'])}'),
                      ],
                      footer: !_canUpdate
                          ? null
                          : Wrap(spacing: 4, children: [
                              if ('${m['status']}'.toUpperCase() == 'ACTIVE') TextButton(onPressed: () => _membership(m, 'suspend'), child: const Text('Suspend')),
                              if ('${m['status']}'.toUpperCase() == 'SUSPENDED') TextButton(onPressed: () => _membership(m, 'restore'), child: const Text('Restore')),
                              if ('${m['status']}'.toUpperCase() != 'REVOKED')
                                TextButton(style: TextButton.styleFrom(foregroundColor: AppColors.danger), onPressed: () => _membership(m, 'revoke'), child: const Text('Revoke')),
                            ]),
                    ),
                  ),
              ]);
            },
          ),
        ),
      );
}
