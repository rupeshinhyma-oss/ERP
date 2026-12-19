import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import 'master_kit.dart';

/// ERP Settings (organization profile + logo), Yinglima Notification Rules, ERP_Main System Settings.

const _orgFields = [
  MasterField('company_name', 'Company name', required: true, max: 200),
  MasterField('legal_name', 'Legal name'),
  MasterField('gst_number', 'GST / tax number'),
  MasterField('pan_number', 'PAN'),
  MasterField('email', 'Email', type: MF.email),
  MasterField('phone', 'Phone', type: MF.phone),
  MasterField('website', 'Website'),
  MasterField('address', 'Address', type: MF.multiline),
  MasterField('city', 'City'),
  MasterField('state', 'State / province'),
  MasterField('country', 'Country'),
  MasterField('postal_code', 'Postal code'),
  MasterField('timezone', 'Time zone', max: 50, help: 'e.g. Asia/Kolkata or Africa/Kampala'),
  MasterField('currency', 'Currency', max: 10),
  MasterField('business_hours', 'Business hours'),
];

/// GET /organizations, PATCH /organizations (POST when no profile exists yet), POST /organizations/logo.
class OrganizationSettingsScreen extends StatefulWidget {
  const OrganizationSettingsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<OrganizationSettingsScreen> createState() => _OrganizationSettingsScreenState();
}

class _OrganizationSettingsScreenState extends State<OrganizationSettingsScreen> {
  Key _key = UniqueKey();
  bool _uploading = false;

  bool get _canEdit => widget.ctx.isSuperAdmin || widget.ctx.can('organization.manage');

  Future<Map<String, dynamic>?> _load() async {
    try {
      final d = await widget.ctx.api.get('/organizations');
      return d is Map ? Map<String, dynamic>.from(d) : null;
    } on ApiException catch (e) {
      if (e.isNotFound) return null; // no profile yet
      rethrow;
    }
  }

  Future<void> _uploadLogo() async {
    final file = await pickFile(context, allowDocuments: false);
    if (file == null) return;
    setState(() => _uploading = true);
    try {
      final form = FormData.fromMap({'file': await MultipartFile.fromFile(file.path, filename: file.name)});
      await widget.ctx.api.dio.post('/organizations/logo', data: form);
      if (mounted) {
        showSnack(context, 'Logo updated.');
        setState(() => _key = UniqueKey());
      }
    } on DioException catch (e) {
      if (mounted) showSnack(context, ApiException.fromDio(e).message, error: true);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _removeLogo() async {
    try {
      await widget.ctx.api.delete('/organizations/logo');
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ERP Settings')),
        body: DetailLoader<Map<String, dynamic>?>(
          key: _key,
          load: _load,
          builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (d == null) const InfoBanner(icon: Icons.info_outline, text: 'No company profile yet. Create it to brand documents and the apps.'),
            if (d != null)
              DetailSection(
                title: '${d['company_name'] ?? 'Company profile'}',
                trailing: d['status'] == null ? null : StatusChip('${d['status']}'.toLowerCase()),
                rows: [for (final f in _orgFields) (f.label, displayValue(d, f))],
              ),
            if (d != null && (d['logo_url'] ?? '').toString().isNotEmpty)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.image_outlined),
                  title: const Text('Logo'),
                  subtitle: Text('${d['logo_url']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: _canEdit ? IconButton(icon: const Icon(Icons.delete_outline, color: AppColors.danger), onPressed: _removeLogo) : null,
                ),
              ),
            if (_canEdit)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    icon: Icon(d == null ? Icons.add : Icons.edit_outlined),
                    label: Text(d == null ? 'Create profile' : 'Edit'),
                    onPressed: () async {
                      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _OrgForm(ctx: widget.ctx, existing: d)));
                      if (ok == true && mounted) setState(() => _key = UniqueKey());
                    },
                  ),
                  if (d != null)
                    OutlinedButton.icon(
                      icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload_outlined),
                      label: const Text('Upload logo'),
                      onPressed: _uploading ? null : _uploadLogo,
                    ),
                ]),
              ),
          ]),
        ),
      );
}

class _OrgForm extends StatefulWidget {
  const _OrgForm({required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<_OrgForm> createState() => _OrgFormState();
}

class _OrgFormState extends State<_OrgForm> {
  late final _values = FieldValues(_orgFields, widget.existing ?? const {'timezone': 'Asia/Kolkata', 'currency': 'INR'});
  late final _lookups = LookupCache(widget.ctx);

  @override
  void dispose() {
    _values.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: widget.existing == null ? 'Create company profile' : 'Edit company profile',
        onSave: () async {
          final body = _values.body(_orgFields, editing: widget.existing != null);
          if (widget.existing == null) {
            await widget.ctx.api.post('/organizations', body: {...body, 'status': 'ACTIVE'});
          } else {
            await widget.ctx.api.patch('/organizations', body: body);
          }
        },
        children: [for (final f in _orgFields) FieldEditor(field: f, values: _values, lookups: _lookups, onChanged: () => setState(() {}))],
      );
}

// ================================================================ Notification rules
/// Yinglima › Notification Rules: who (departments / users) gets each event, and whether it is on.
class NotificationRulesScreen extends StatefulWidget {
  const NotificationRulesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<NotificationRulesScreen> createState() => _NotificationRulesScreenState();
}

class _NotificationRulesScreenState extends State<NotificationRulesScreen> {
  Key _key = UniqueKey();
  bool get _canManage => widget.ctx.isSuperAdmin || widget.ctx.can('notification_settings.manage');

  Future<(List<Map<String, dynamic>>, Map<String, String>, Map<String, String>)> _load() async {
    final rules = rowsOf(await widget.ctx.api.get('/notifications/rules'));
    Map<String, String> names(dynamic d) => {for (final r in rowsOf(d)) '${r['id']}': pick(r, const ['name', 'display_name', 'full_name', 'username', 'email'])};
    Map<String, String> roles = {};
    Map<String, String> users = {};
    try {
      roles = names(await widget.ctx.api.get('/notifications/roles'));
    } on ApiException {
      roles = names(await widget.ctx.api.get('/rbac/roles'));
    }
    try {
      users = names(await widget.ctx.api.get('/notifications/users'));
    } on ApiException {
      users = names(await widget.ctx.api.get('/users/all'));
    }
    return (rules, roles, users);
  }

  Future<void> _put(Map<String, dynamic> rule, Map<String, dynamic> body) async {
    try {
      await widget.ctx.api.put('/notifications/rules/${Uri.encodeComponent('${rule['event_key']}')}', body: body);
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _edit(Map<String, dynamic> rule, Map<String, String> roles, Map<String, String> users) async {
    final selRoles = {...(rule['role_ids'] as List? ?? const []).map((e) => '$e')};
    final selUsers = {...(rule['user_ids'] as List? ?? const []).map((e) => '$e')};
    String q = '';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(c).size.height * 0.85,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('${rule['title'] ?? rule['event_key']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search departments or users', isDense: true), onChanged: (v) => set(() => q = v.toLowerCase())),
              ),
              Expanded(
                child: ListView(padding: const EdgeInsets.all(8), children: [
                  const ListTile(dense: true, title: Text('Departments', style: TextStyle(fontWeight: FontWeight.w700))),
                  for (final e in roles.entries)
                    if (q.isEmpty || e.value.toLowerCase().contains(q))
                      CheckboxListTile(dense: true, title: Text(e.value), value: selRoles.contains(e.key), onChanged: (v) => set(() => v == true ? selRoles.add(e.key) : selRoles.remove(e.key))),
                  const ListTile(dense: true, title: Text('Users', style: TextStyle(fontWeight: FontWeight.w700))),
                  for (final e in users.entries)
                    if (q.isEmpty || e.value.toLowerCase().contains(q))
                      CheckboxListTile(dense: true, title: Text(e.value), value: selUsers.contains(e.key), onChanged: (v) => set(() => v == true ? selUsers.add(e.key) : selUsers.remove(e.key))),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SizedBox(width: double.infinity, child: FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save recipients'))),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok == true) await _put(rule, {'role_ids': selRoles.toList(), 'user_ids': selUsers.toList()});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Notification Rules')),
        body: DetailLoader<(List<Map<String, dynamic>>, Map<String, String>, Map<String, String>)>(
          key: _key,
          load: _load,
          builder: (context, d, _) {
            final byModule = <String, List<Map<String, dynamic>>>{};
            for (final r in d.$1) {
              byModule.putIfAbsent('${r['module'] ?? 'General'}', () => []).add(r);
            }
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              if (d.$1.isEmpty) const EmptyState(icon: Icons.notifications_none, title: noDataText, message: 'No notification rules'),
              for (final g in byModule.entries) ...[
                Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 6), child: Text(Fmt.label(g.key), style: const TextStyle(fontWeight: FontWeight.w700))),
                for (final r in g.value)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Column(children: [
                      SwitchListTile(
                        title: Text('${r['title'] ?? r['event_key']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: (r['description'] ?? '').toString().isEmpty ? null : Text('${r['description']}'),
                        value: r['is_active'] == true,
                        onChanged: _canManage ? (v) => _put(r, {'is_active': v}) : null,
                      ),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.group_outlined, size: 20),
                        title: Text(
                          [
                            ...(r['role_ids'] as List? ?? const []).map((id) => d.$2['$id'] ?? '$id'),
                            ...(r['user_ids'] as List? ?? const []).map((id) => d.$3['$id'] ?? '$id'),
                          ].join(', ').ifEmpty('No recipients'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        trailing: _canManage ? const Icon(Icons.edit_outlined, size: 20) : null,
                        onTap: _canManage ? () => _edit(r, d.$2, d.$3) : null,
                      ),
                    ]),
                  ),
              ],
            ]);
          },
        ),
      );
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

// =================================================================== ERP_Main settings
/// ERP_Main › System Settings: the running configuration (read only; changed through the server's environment).
class PlatformSettingsScreen extends StatelessWidget {
  const PlatformSettingsScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('System Settings')),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async {
            final d = await ctx.api.get('/global/settings');
            return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
          },
          builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (d['read_only'] == true)
              InfoBanner(icon: Icons.lock_outline, text: 'Read only. Managed by ${d['managed_by'] ?? 'the server environment'}.', color: AppColors.info),
            const SizedBox(height: 8),
            DetailSection(title: 'Application', rows: [
              ('Name', '${d['app_name'] ?? ''}'),
              ('Version', '${d['app_version'] ?? ''}'),
              ('Environment', '${d['environment'] ?? ''}'),
              ('API prefix', '${d['api_v1_prefix'] ?? ''}'),
              ('Federation issuer', '${d['federation_issuer'] ?? ''}'),
            ]),
            DetailSection(title: 'Sessions', rows: [
              ('Admin token lifetime', d['platform_access_token_expire_minutes'] == null ? '' : '${d['platform_access_token_expire_minutes']} minutes'),
              ('User token lifetime', d['global_access_token_expire_minutes'] == null ? '' : '${d['global_access_token_expire_minutes']} minutes'),
              ('Refresh token lifetime', d['global_refresh_token_expire_days'] == null ? '' : '${d['global_refresh_token_expire_days']} days'),
              ('Session re-check', d['ecosystem_session_revalidate_ttl_seconds'] == null ? '' : '${d['ecosystem_session_revalidate_ttl_seconds']} seconds'),
              ('Self-registration', d['global_self_registration_enabled'] == true ? 'On' : 'Off'),
            ]),
            if (d['cors_allowed_origins'] is List)
              DetailSection(title: 'Allowed web origins', rows: [for (final o in d['cors_allowed_origins'] as List) ('', '$o')]),
            OtherFields(data: d, exclude: const {
              'read_only', 'managed_by', 'app_name', 'app_version', 'environment', 'api_v1_prefix', 'federation_issuer',
              'platform_access_token_expire_minutes', 'global_access_token_expire_minutes', 'global_refresh_token_expire_days',
              'ecosystem_session_revalidate_ttl_seconds', 'global_self_registration_enabled', 'cors_allowed_origins',
            }),
          ]),
        ),
      );
}
