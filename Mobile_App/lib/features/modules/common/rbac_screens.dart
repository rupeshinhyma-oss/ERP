import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'master_kit.dart';

/// Departments & Permissions (Inhyma / Yinglima `/rbac/roles`) and ERP_Main platform Roles
/// (`/global/authz/roles`): the department list, its details, and the permission switches.

MasterConfig departmentsConfig(ErpContext ctx) {
  final inhyma = ctx.target.key == 'inhyma';
  return MasterConfig(
    title: 'Departments & Permissions',
    singular: 'Department',
    path: '/rbac/roles',
    paged: false,
    perms: inhyma
        ? const MasterPerms(
            create: ['roles_permissions.create', 'roles_permissions.manage'],
            update: ['roles_permissions.action', 'roles_permissions.manage'],
            delete: ['roles_permissions.delete', 'roles_permissions.manage'],
          )
        : const MasterPerms(create: ['roles_permissions.create'], update: ['roles_permissions.action'], delete: ['roles_permissions.action']),
    status: StatusStyle.none,
    canDeleteRow: (r) => r['is_system'] != true,
    // Built-in departments keep their name (the web edits only description and code for them).
    prepare: (b, existing) => existing?['is_system'] == true ? (Map<String, dynamic>.from(b)..remove('name')) : b,
    actions: [
      MasterAction('Permissions', Icons.verified_user_outlined, (context, ctx, row) async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RolePermissionsScreen(ctx: ctx, role: row)));
      }),
    ],
    fields: const [
      MasterField('name', 'Department name', required: true, max: 100),
      MasterField('code', 'Code', max: 50, inList: true),
      MasterField('description', 'Description', type: MF.multiline, inList: true),
      MasterField('parent_department_id', 'Parent department', type: MF.lookup, lookup: LookupSource('/rbac/roles')),
    ],
  );
}

/// Every permission, grouped by module, switched on/off for one department.
class RolePermissionsScreen extends StatefulWidget {
  const RolePermissionsScreen({super.key, required this.ctx, required this.role});
  final ErpContext ctx;
  final Map<String, dynamic> role;
  @override
  State<RolePermissionsScreen> createState() => _RolePermissionsScreenState();
}

class _RolePermissionsScreenState extends State<RolePermissionsScreen> {
  List<Map<String, dynamic>> _all = const [];
  Set<String> _original = {};
  Set<String> _granted = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _search = '';

  ErpContext get ctx => widget.ctx;
  bool get _inhyma => ctx.target.key == 'inhyma';
  bool get _canEdit =>
      ctx.isSuperAdmin || ctx.canAny(_inhyma ? const ['roles_permissions.action', 'roles_permissions.manage'] : const ['roles_permissions.action']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final perms = rowsOf(await ctx.api.get('/rbac/permissions'));
      final role = await ctx.api.get('/rbac/roles/${widget.role['id']}');
      final codes = role is Map ? (role['permissions'] as List? ?? const []).map((e) => e is Map ? '${e['code']}' : '$e').toSet() : <String>{};
      final ids = {for (final p in perms) if (codes.contains('${p['code']}')) '${p['id']}'};
      setState(() {
        _all = perms..sort((a, b) => '${a['module']}${a['code']}'.compareTo('${b['module']}${b['code']}'));
        _original = ids;
        _granted = {...ids};
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final roleId = widget.role['id'];
    try {
      if (_inhyma) {
        await ctx.api.put('/rbac/roles/$roleId/permissions/bulk', body: {'permission_ids': _granted.toList()});
      } else {
        for (final id in _granted.difference(_original)) {
          await ctx.api.post('/rbac/roles/$roleId/permissions', body: {'permission_id': id});
        }
        for (final id in _original.difference(_granted)) {
          await ctx.api.delete('/rbac/roles/$roleId/permissions/$id');
        }
      }
      if (mounted) {
        showSnack(context, 'Permissions saved.');
        setState(() => _original = {..._granted});
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
      await _load();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _granted.length != _original.length || !_granted.containsAll(_original);
    final q = _search.toLowerCase();
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final p in _all) {
      final text = '${p['code']} ${p['description'] ?? ''} ${p['page'] ?? ''}'.toLowerCase();
      if (q.isNotEmpty && !text.contains(q)) continue;
      groups.putIfAbsent('${p['module'] ?? '${p['code']}'.split('.').first}', () => []).add(p);
    }
    return Scaffold(
      appBar: AppBar(title: Text('Permissions · ${widget.role['name'] ?? ''}'), actions: [
        if (_canEdit && dirty)
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
          ),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? EmptyState(icon: Icons.error_outline, title: 'Could not load', message: _error, action: OutlinedButton(onPressed: _load, child: const Text('Try again')))
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                    child: TextField(
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search permissions…', isDense: true),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Row(children: [
                      Text('${_granted.length} of ${_all.length} granted', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                      if (!_canEdit) ...[const Spacer(), const Text('View only', style: TextStyle(color: AppColors.slate500, fontSize: 12.5))],
                    ]),
                  ),
                  Expanded(
                    child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
                      for (final g in groups.entries)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ExpansionTile(
                            title: Text(Fmt.label(g.key), style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text('${g.value.where((p) => _granted.contains('${p['id']}')).length} / ${g.value.length}'),
                            initiallyExpanded: q.isNotEmpty,
                            children: [
                              if (_canEdit)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: () => setState(() {
                                      final ids = g.value.map((p) => '${p['id']}');
                                      final all = ids.every(_granted.contains);
                                      if (all) {
                                        _granted.removeAll(ids);
                                      } else {
                                        _granted.addAll(ids);
                                      }
                                    }),
                                    child: Text(g.value.every((p) => _granted.contains('${p['id']}')) ? 'Clear all' : 'Grant all'),
                                  ),
                                ),
                              for (final p in g.value)
                                SwitchListTile(
                                  dense: true,
                                  title: Text('${p['code']}', style: const TextStyle(fontSize: 13)),
                                  subtitle: (p['description'] ?? '').toString().isEmpty ? null : Text('${p['description']}', style: const TextStyle(fontSize: 12)),
                                  value: _granted.contains('${p['id']}'),
                                  onChanged: _canEdit
                                      ? (v) => setState(() => v ? _granted.add('${p['id']}') : _granted.remove('${p['id']}'))
                                      : null,
                                ),
                            ],
                          ),
                        ),
                    ]),
                  ),
                ]),
    );
  }
}

// ===================================================================== ERP_Main
MasterConfig platformRolesConfig() => MasterConfig(
      title: 'Roles',
      path: '/global/authz/roles',
      paged: false,
      titleKeys: const ['display_name', 'role_key'],
      perms: MasterPerms.single('platform.system.manage'),
      status: StatusStyle.statusField,
      prepare: (b, existing) => existing == null ? b : (Map<String, dynamic>.from(b)..remove('role_key')),
      actions: [
        MasterAction('Permissions', Icons.verified_user_outlined, (context, ctx, row) async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PlatformRolePermissions(ctx: ctx, role: row)));
        }),
      ],
      fields: const [
        MasterField('role_key', 'Role key', required: true, max: 50, createOnly: true, inList: true),
        MasterField('display_name', 'Display name', required: true, max: 200),
        MasterField('description', 'Description', type: MF.multiline),
      ],
    );

/// PATCH {is_active} is how a platform role is switched on and off.
class _PlatformRolePermissions extends StatefulWidget {
  const _PlatformRolePermissions({required this.ctx, required this.role});
  final ErpContext ctx;
  final Map<String, dynamic> role;
  @override
  State<_PlatformRolePermissions> createState() => _PlatformRolePermissionsState();
}

class _PlatformRolePermissionsState extends State<_PlatformRolePermissions> {
  Key _key = UniqueKey();
  final Set<String> _busy = {};

  bool get _canEdit => widget.ctx.isSuperAdmin || widget.ctx.can('platform.system.manage');

  Future<void> _set(String key, bool on) async {
    setState(() => _busy.add(key));
    try {
      final base = '/global/authz/roles/${widget.role['id']}/permissions';
      if (on) {
        await widget.ctx.api.post(base, body: {'permission_key': key});
      } else {
        await widget.ctx.api.delete('$base/${Uri.encodeComponent(key)}');
      }
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Permissions · ${widget.role['display_name'] ?? widget.role['role_key'] ?? ''}')),
        body: DetailLoader<(List<Map<String, dynamic>>, Set<String>)>(
          key: _key,
          load: () async {
            final perms = rowsOf(await widget.ctx.api.get('/global/authz/permissions'));
            final role = await widget.ctx.api.get('/global/authz/roles/${widget.role['id']}');
            final keys = role is Map ? (role['permission_keys'] as List? ?? const []).map((e) => '$e').toSet() : <String>{};
            return (perms, keys);
          },
          builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            for (final p in d.$1)
              Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: SwitchListTile(
                  title: Text('${p['permission_key']}', style: const TextStyle(fontSize: 13.5)),
                  subtitle: (p['description'] ?? '').toString().isEmpty ? null : Text('${p['description']}'),
                  value: d.$2.contains('${p['permission_key']}'),
                  onChanged: !_canEdit || _busy.contains('${p['permission_key']}') ? null : (v) => _set('${p['permission_key']}', v),
                ),
              ),
            if (d.$1.isEmpty) const EmptyState(icon: Icons.verified_user_outlined, title: noDataText, message: 'No platform permissions defined'),
          ]),
        ),
      );
}
