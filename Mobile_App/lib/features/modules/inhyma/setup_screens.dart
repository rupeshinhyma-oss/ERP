import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import '../common/master_kit.dart';

/// Inhyma setup screen: HRMS Setup.
/// (CRM Pipeline Setup lives in `crm_pipelines_screen.dart`; Salesperson Configuration lives in `salesperson_config_screen.dart`.)

// ===================================================================== HRMS Setup
/// HRMS › Setup hub with the same tabs and permission rules as the web SetupPage.
class HrmsSetupScreen extends StatelessWidget {
  const HrmsSetupScreen({super.key, required this.ctx});
  final ErpContext ctx;

  bool _denied(String code) {
    final raw = ctx.profile?.permissions ?? const <String>[];
    return raw.contains('deny:$code');
  }

  bool get _isAdmin => ctx.isSuperAdmin || ctx.profile?.username == 'admin' || ctx.can('hrms:admin');
  bool get _canModify =>
      _isAdmin || (!_denied('hrms.setup.manage') && !_denied('hrms.setup') && ctx.canAny(const ['hrms.setup.manage', 'hrms.setup', 'hrms.manage']));
  bool get _canView => _canModify || (!_denied('hrms.setup.view') && !_denied('hrms.setup') && ctx.can('hrms.setup.view'));
  bool get _canAssignLocations => ctx.isSuperAdmin || ctx.profile?.username == 'admin' || ctx.can('hrms.location_assignments.manage');
  bool get _leave => _canModify || ctx.can('hrms.leave.configure');
  bool get _expenses => _canModify || ctx.can('hrms.expenses.configure');
  bool get _attendance => _canModify || ctx.can('hrms.attendance.configure');

  @override
  Widget build(BuildContext context) => HubScreen(title: 'HRMS Setup', tiles: [
        if (_canView || _leave) ('Leave types', 'Categories, balances, accrual and rules', Icons.event_available_outlined, () => MasterListScreen(ctx: ctx, config: _leaveTypes(_leave))),
        if (_canView || _expenses) ('Expense categories', null, Icons.category_outlined, () => MasterListScreen(ctx: ctx, config: _expenseCategories(_expenses))),
        if (_canView || _expenses)
          (
            'Expense settings',
            'Approval chain, limits and receipts',
            Icons.rule_outlined,
            () => SettingsFormScreen(ctx: ctx, title: 'Expense settings', path: '/hrms/setup/expense-settings', fields: _expenseSettings, canEdit: _expenses),
          ),
        if (_canView || _attendance) ('Office locations (geo-fencing)', 'Where attendance can be marked', Icons.location_on_outlined, () => MasterListScreen(ctx: ctx, config: _locations(_attendance))),
        if (_canView || _canAssignLocations) ('Employee locations', 'Primary and additional offices per employee', Icons.person_pin_circle_outlined, () => _EmployeeLocations(ctx: ctx, canEdit: _canAssignLocations)),
        if (_canView || _attendance)
          (
            'Tracking defaults',
            'Organisation-wide GPS tracking and return timer',
            Icons.gps_fixed,
            () => SettingsFormScreen(
                  ctx: ctx,
                  title: 'Tracking defaults',
                  path: '/hrms/setup/tracking-settings',
                  savePath: '/hrms/setup/tracking-settings/org-default',
                  fields: _trackingFields,
                  canEdit: _attendance,
                  unwrap: (d) => d is Map && d['org_default'] is Map ? Map<String, dynamic>.from(d['org_default'] as Map) : <String, dynamic>{},
                ),
          ),
        if (_canView || _attendance) ('Detailed tracking', 'Per-employee interval and stop detection', Icons.timeline_outlined, () => MasterListScreen(ctx: ctx, config: _detailedTracking(_attendance))),
        if (_canView || _attendance) ('Return timer', 'Per-employee return timer overrides', Icons.timer_outlined, () => MasterListScreen(ctx: ctx, config: _returnTimer(_attendance))),
      ]);
}

MasterConfig _leaveTypes(bool canEdit) => MasterConfig(
      title: 'Leave Types',
      singular: 'Leave type',
      path: '/hrms/setup/leave-types',
      paged: false,
      updateMethod: 'PUT',
      status: StatusStyle.statusPatch,
      perms: MasterPerms.fixed(canEdit),
      fields: const [
        MasterField('name', 'Leave type name', required: true, max: 100),
        MasterField('code', 'Leave code', max: 20, inList: true),
        MasterField('leave_type', 'Category', type: MF.select, options: {'REGULAR': 'Regular', 'MEDICAL': 'Medical / Sick', 'EARNED': 'Earned / Privilege', 'SPECIAL': 'Special / Maternity'}, defaultValue: 'REGULAR', inList: true),
        MasterField('is_paid', 'Paid leave', type: MF.boolean, defaultValue: true, inList: true),
        MasterField('description', 'Description', type: MF.multiline),
        MasterField('annual_balance', 'Annual balance (days)', type: MF.number, inList: true),
        MasterField('monthly_accrual', 'Accrues monthly', type: MF.boolean),
        MasterField('accrual_amount', 'Monthly accrual amount (days / month)', type: MF.number),
        MasterField('max_consecutive_days', 'Maximum consecutive days', type: MF.integer),
        MasterField('min_notice_days', 'Minimum notice days', type: MF.integer),
        MasterField('allow_half_day', 'Allow half day', type: MF.boolean),
        MasterField('allow_backdated', 'Allow back-dated requests', type: MF.boolean),
        MasterField('require_attachment', 'Attachment required', type: MF.boolean),
        MasterField('carry_forward_allowed', 'Carry forward allowed', type: MF.boolean),
        MasterField('carry_forward_days', 'Maximum carry-forward days', type: MF.number),
        MasterField('attendance_based_accrual', 'Attendance-based accrual', type: MF.boolean),
        MasterField('attendance_based_condition', 'Attendance condition'),
        MasterField('attendance_based_reward', 'Attendance reward (days)', type: MF.number),
        MasterField('min_attendance_percentage', 'Minimum attendance %', type: MF.number),
        MasterField('min_working_days', 'Minimum working days', type: MF.integer),
        MasterField('count_weekends_as_leave', 'Count weekends as leave', type: MF.boolean),
        MasterField('count_holidays_as_leave', 'Count holidays as leave', type: MF.boolean),
        MasterField('allow_negative_balance', 'Allow negative balance', type: MF.boolean),
        MasterField('applicable_departments', 'Applicable departments', help: 'Comma-separated; empty = all'),
        MasterField('applicable_branches', 'Applicable branches', help: 'Comma-separated; empty = all'),
        MasterField('is_active', 'Active', type: MF.boolean, defaultValue: true, createOnly: true),
      ],
    );

MasterConfig _expenseCategories(bool canEdit) => MasterConfig(
      title: 'Expense Categories',
      singular: 'Expense category',
      path: '/hrms/setup/expense-categories',
      paged: false,
      updateMethod: 'PUT',
      status: StatusStyle.statusPatch,
      perms: MasterPerms.fixed(canEdit),
      fields: const [
        MasterField('name', 'Name', required: true, max: 100),
        MasterField('code', 'Code', max: 50, inList: true),
        MasterField('description', 'Description', type: MF.multiline),
        MasterField('is_active', 'Active', type: MF.boolean, defaultValue: true, createOnly: true),
      ],
    );

const _expenseSettings = [
  MasterField('approval_team_lead', 'Team lead approval', type: MF.boolean),
  MasterField('approval_manager', 'Manager approval', type: MF.boolean),
  MasterField('approval_accounts', 'Accounts approval', type: MF.boolean),
  MasterField('max_claim_amount', 'Maximum claim amount', type: MF.number),
  MasterField('auto_approval_limit', 'Auto-approve up to', type: MF.number),
  MasterField('receipt_required', 'Receipt required', type: MF.boolean),
  MasterField('submission_window_days', 'Submission window (days)', type: MF.integer),
];

MasterConfig _locations(bool canEdit) => MasterConfig(
      title: 'Office Locations',
      singular: 'Office',
      path: '/hrms/setup/locations',
      paged: false,
      updateMethod: 'PUT',
      status: StatusStyle.statusPatch,
      perms: MasterPerms.fixed(canEdit),
      prepare: (b, _) {
        final mods = b['allowed_hrms_modules'];
        return {...b, 'allowed_hrms_modules': mods is List && mods.isNotEmpty ? mods : null};
      },
      fields: const [
        MasterField('name', 'Office name', required: true, max: 150),
        MasterField('location_type', 'Type', type: MF.select, options: {'OFFICE': 'Office', 'BRANCH': 'Branch', 'WAREHOUSE': 'Warehouse', 'SITE': 'Site'}, defaultValue: 'OFFICE', inList: true),
        MasterField('address', 'Address', type: MF.multiline, required: true),
        MasterField('_geo', 'Use my current location', type: MF.geo),
        MasterField('latitude', 'Latitude', type: MF.number, required: true),
        MasterField('longitude', 'Longitude', type: MF.number, required: true),
        MasterField('radius_meters', 'Radius (metres)', type: MF.number, defaultValue: 100, inList: true),
        MasterField('allowed_hrms_modules', 'Restrict to modules', type: MF.multiSelect, help: 'Leave empty for no restriction', options: {
          'attendance': 'Attendance',
          'leave': 'Leave',
          'expenses': 'Expenses',
          'payroll': 'Payroll',
          'site_visits': 'Site Visit',
          'assets': 'Assets',
          'setup': 'Setup',
        }),
        MasterField('is_active', 'Active', type: MF.boolean, defaultValue: true, createOnly: true),
      ],
    );

const _trackingFields = [
  MasterField('is_active', 'Tracking on', type: MF.boolean),
  MasterField('is_detailed_tracking_enabled', 'Detailed tracking', type: MF.boolean),
  MasterField('detailed_interval_minutes', 'Detailed interval', type: MF.select, options: {'5': '5 minutes', '10': '10 minutes', '15': '15 minutes', '30': '30 minutes'}),
  MasterField('detailed_stop_threshold_minutes', 'Stop threshold (minutes)', type: MF.number),
  MasterField('stop_detection_radius_meters', 'Stop detection radius (metres)', type: MF.number),
  MasterField('max_gps_accuracy_meters', 'Maximum GPS accuracy (metres)', type: MF.number),
  MasterField('return_timer_seconds', 'Return timer (seconds)', type: MF.integer),
  MasterField('is_unlimited_return', 'Unlimited return time', type: MF.boolean),
];

MasterConfig _detailedTracking(bool canEdit) => MasterConfig(
      title: 'Detailed Tracking',
      singular: 'Employee',
      path: '/hrms/setup/detailed-tracking/employees',
      itemPathOf: (r) => '/hrms/setup/detailed-tracking/employee/${r['employee_id']}',
      titleKeys: const ['employee_name'],
      paged: false,
      loadDetail: false,
      allowCreate: false,
      allowDelete: false,
      status: StatusStyle.none,
      updateMethod: 'PUT',
      perms: MasterPerms.fixed(canEdit),
      prepare: (b, _) => {...b, if (b['detailed_interval_minutes'] != null) 'detailed_interval_minutes': int.tryParse('${b['detailed_interval_minutes']}') ?? 5},
      fields: const [
        MasterField('department', 'Department', readOnly: true, inList: true),
        MasterField('is_detailed_tracking_enabled', 'Detailed tracking', type: MF.boolean, inList: true),
        MasterField('detailed_interval_minutes', 'Interval', type: MF.select, options: {'5': '5 minutes', '10': '10 minutes', '15': '15 minutes', '30': '30 minutes'}, defaultValue: '5'),
        MasterField('detailed_stop_threshold_minutes', 'Stop threshold (minutes)', type: MF.number, defaultValue: 5),
      ],
    );

MasterConfig _returnTimer(bool canEdit) => MasterConfig(
      title: 'Return Timer',
      singular: 'Employee',
      path: '/hrms/setup/return-timer/employees',
      itemPathOf: (r) => '/hrms/setup/return-timer/employee/${r['employee_id']}',
      titleKeys: const ['employee_name'],
      paged: false,
      loadDetail: false,
      allowCreate: false,
      allowDelete: false,
      status: StatusStyle.none,
      updateMethod: 'PUT',
      perms: MasterPerms.fixed(canEdit),
      fields: const [
        MasterField('department', 'Department', readOnly: true, inList: true),
        MasterField('use_org_default', 'Use organisation default', type: MF.boolean, inList: true),
        MasterField('return_timer_seconds', 'Return timer (seconds)', type: MF.integer, inList: true),
        MasterField('is_unlimited', 'Unlimited', type: MF.boolean),
      ],
    );

// ========================================================= employee office locations
class _EmployeeLocations extends StatefulWidget {
  const _EmployeeLocations({required this.ctx, required this.canEdit});
  final ErpContext ctx;
  final bool canEdit;
  @override
  State<_EmployeeLocations> createState() => _EmployeeLocationsState();
}

class _EmployeeLocationsState extends State<_EmployeeLocations> {
  int _tick = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Employee Locations')),
        body: PagedList<Map<String, dynamic>>(
          filterKey: _tick,
          searchHint: 'Search employees…',
          emptyTitle: 'No employees',
          loader: (page, search, cancel) async {
            final rows = rowsOf(await widget.ctx.api.get('/hrms/setup/employee-locations', query: {if (search.isNotEmpty) 'search': search}, cancel: cancel));
            return pageOf(rows, page: 1, pageSize: rows.length + 1, total: rows.length);
          },
          itemBuilder: (context, r) {
            final locs = [
              if (r['primary_location'] is Map) {...(r['primary_location'] as Map), 'is_primary': true},
              ...(r['additional_locations'] as List? ?? const []).whereType<Map>(),
            ];
            final primary = locs.where((l) => l['is_primary'] == true).map((l) => '${l['location_name']}').join(', ');
            final others = locs.where((l) => l['is_primary'] != true).map((l) => '${l['location_name']}').join(', ');
            return RecordCard(
              title: pick(r, const ['employee_name', 'display_name', 'username']),
              trailing: locs.isEmpty ? const StatusChip('pending', label: 'Unassigned') : null,
              lines: [
                MetaLine(Icons.badge_outlined, [r['department'], r['designation'], r['employee_code']].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
                if (primary.isNotEmpty) MetaLine(Icons.location_on, 'Primary: $primary'),
                if (others.isNotEmpty) MetaLine(Icons.location_on_outlined, 'Also: $others'),
              ],
              onTap: widget.canEdit
                  ? () async {
                      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _AssignLocations(ctx: widget.ctx, employee: r, current: locs)));
                      if (ok == true && mounted) setState(() => _tick++);
                    }
                  : null,
            );
          },
        ),
      );
}

class _AssignLocations extends StatefulWidget {
  const _AssignLocations({required this.ctx, required this.employee, required this.current});
  final ErpContext ctx;
  final Map<String, dynamic> employee;
  final List<Map> current;
  @override
  State<_AssignLocations> createState() => _AssignLocationsState();
}

class _AssignLocationsState extends State<_AssignLocations> {
  late String? primary = widget.current.where((l) => l['is_primary'] == true).map((l) => '${l['location_id']}').firstOrNull;
  late final Set<String> additional = {for (final l in widget.current.where((l) => l['is_primary'] != true)) '${l['location_id']}'};
  final notes = TextEditingController();
  late final Future<List<Map<String, dynamic>>> _offices = widget.ctx.api.get('/hrms/setup/locations', query: {'active_only': true}).then(rowsOf);

  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }

  String get _employeeId => '${widget.employee['employee_id'] ?? widget.employee['id']}';

  @override
  Widget build(BuildContext context) => FormPage(
        title: pick(widget.employee, const ['employee_name', 'display_name', 'username']),
        onSave: () async {
          if (primary == null) throw ApiException(message: 'Choose the primary office.');
          await widget.ctx.api.put('/hrms/setup/employee-locations/$_employeeId', body: {
            'primary_location_id': primary,
            'additional_location_ids': additional.where((id) => id != primary).toList(),
            if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
          });
        },
        children: [
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _offices,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
              final offices = snap.data ?? const <Map<String, dynamic>>[];
              final names = {for (final o in offices) '${o['id']}': '${o['name']} (${Fmt.label('${o['location_type'] ?? 'office'}')})'};
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                FormKit.dropdown<String>('Primary office', primary, names, (v) => setState(() => primary = v), required: true),
                FormKit.section('Additional offices'),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final e in names.entries)
                    if (e.key != primary)
                      FilterChip(
                        label: Text(e.value),
                        selected: additional.contains(e.key),
                        onSelected: (on) => setState(() {
                          if (on) {
                            additional.add(e.key);
                          } else {
                            additional.remove(e.key);
                          }
                        }),
                      ),
                ]),
                const SizedBox(height: 12),
              ]);
            },
          ),
          FormKit.text(notes, 'Notes', lines: 2),
        ],
      );
}
