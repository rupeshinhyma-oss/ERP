import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/technical_task_form.dart';

const _tabs = <(String, String)>[
  ('all', 'All'),
  ('pending', 'Pending'),
  ('approved', 'Approved'),
  ('completed', 'Completed'),
  ('cancel', 'Cancelled'),
];

/// Permission rules of the technical-task workflow (technical_tasks/routes.py + TechnicalTasksPage.tsx).
class TechTaskAccess {
  TechTaskAccess(this.ctx);
  final ErpContext ctx;

  bool get privileged => ctx.isSuperAdmin || ctx.can('technicaltask.manage');
  bool canViewTab(String k) {
    if (privileged) return true;
    if (k == 'all') return ctx.can('technicaltask.view');
    return ctx.can('technicaltask.$k.view');
  }

  bool get canAddCallLog => privileged || ctx.can('technicaltask.update') || ctx.can('technicaltask.create');
  bool get canViewLogs => privileged || ctx.can('technicaltask.call_logs.view');

  bool canMoveTo(String target) {
    if (privileged) return true;
    switch (target) {
      case 'Approved':
        return ctx.can('technicaltask.approve');
      case 'Completed':
        return ctx.can('technicaltask.complete');
      case 'Cancel':
        return ctx.can('technicaltask.cancel');
      default:
        return ctx.can('technicaltask.update');
    }
  }

  /// Allowed next statuses (service.py `_TRANSITIONS`), filtered by permission.
  List<String> nextStatuses(String current) {
    const transitions = {
      'Pending': ['Approved', 'Cancel'],
      'Approved': ['Approved', 'Pending', 'Completed', 'Cancel'],
      'Completed': <String>[],
      'Cancel': ['Approved', 'Pending'],
    };
    return (transitions[current] ?? const <String>[]).where(canMoveTo).toList();
  }
}

String normalizeTaskStatus(dynamic raw) {
  final k = '${raw ?? ''}'.trim().toLowerCase().replaceAll('_', ' ');
  return switch (k) {
    'pending' => 'Pending',
    'approved' => 'Approved',
    'completed' || 'payment pending' => 'Completed',
    'cancel' || 'cancelled' => 'Cancel',
    _ => '${raw ?? ''}',
  };
}

/// Inhyma › Task › Technical Tasks — tabs with counts, search, date range, priority / service filters;
/// detail with call logs, task log and status updates (approve & allot, complete with payment, cancel, reopen).
class TechnicalTasksScreen extends StatefulWidget {
  const TechnicalTasksScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<TechnicalTasksScreen> createState() => _TechnicalTasksScreenState();
}

class _TechnicalTasksScreenState extends State<TechnicalTasksScreen> {
  late final TechTaskAccess _access = TechTaskAccess(widget.ctx);
  late final List<(String, String)> _visible = _tabs.where((t) => _access.canViewTab(t.$1)).toList();
  late String _tab = _visible.isEmpty ? 'all' : _visible.first.$1;
  DateFilter _dates = DateFilter.empty;
  Map<String, String> _filters = {};
  Map<String, String> _taskTypes = const {};
  Map<String, String> _callTypes = const {};
  Map<String, dynamic> _counts = const {};
  int _reloadTick = 0;

  @override
  void initState() {
    super.initState();
    _loadCounts();
    FormKit.options(widget.ctx.api, 'technical_task.task_type', const ['Telecall', 'Onsite Visit - Client Location', 'Onsite Visit - Third-Party Location', 'In-House']).then((v) {
      if (mounted) setState(() => _taskTypes = {for (final x in v) x: x});
    });
    fetchLookup(widget.ctx, '/masters/call-types/lookup').then((rows) {
      if (mounted) setState(() => _callTypes = {for (final r in rows) if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r)});
    });
  }

  Future<void> _loadCounts() async {
    try {
      final d = await widget.ctx.api.get('/technical-tasks/counts');
      if (d is Map && mounted) setState(() => _counts = Map<String, dynamic>.from(d));
    } on ApiException {
      // counts are optional decoration
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_visible.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('Technical Tasks')), body: const Center(child: Text('You do not have access to any task tab.')));
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Technical Tasks'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                if (_taskTypes.isNotEmpty) FilterField(key: 'task_type', label: 'Task type', options: _taskTypes),
                if (_callTypes.isNotEmpty) FilterField(key: 'call_type', label: 'Call type', options: _callTypes),
                const FilterField(key: 'priority', label: 'Priority', options: {'A': 'A', 'B': 'B'}),
                const FilterField(key: 'service_type', label: 'Service type', options: {'Chargeable': 'Chargeable', 'Free': 'Free'}),
                const FilterField(key: 'payment_collected', label: 'Payment', options: {'yes': 'Collected', 'pending': 'Pending'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _access.privileged || widget.ctx.can('technicaltask.create')
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('New task'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TechnicalTaskFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) {
                  setState(() => _reloadTick++);
                  _loadCounts();
                }
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tab|${_dates.toQuery()}|$_filters|$_reloadTick',
        searchHint: 'Search task no, company, serial, machine…',
        liveEntities: const {'technical_task', 'technical_tasks'},
        emptyTitle: 'No tasks here',
        header: Column(children: [
          StageTabs(
            tabs: [for (final t in _visible) StageTab(key: t.$1, label: t.$2, count: _counts[t.$1] == null ? null : toInt(_counts[t.$1]))],
            selected: _tab,
            onSelect: (k) => setState(() => _tab = k),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
          ),
        ]),
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/technical-tasks',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {
            if (_tab != 'all') 'status': _tab,
            'search': search,
            ..._dates.toQuery(),
            ..._filters,
          },
          cancel: cancel,
        ),
        itemBuilder: (context, t) {
          final status = normalizeTaskStatus(t['status']);
          return RecordCard(
            title: '${Fmt.text(t['task_number'])} · ${Fmt.text(t['company_name'])}',
            trailing: StatusChip(status, label: status == 'Cancel' ? 'Cancelled' : status),
            lines: [
              MetaLine(Icons.precision_manufacturing_outlined, [t['machine_model'], if (t['serial_number'] != null) 'S/N ${t['serial_number']}'].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
              MetaLine(Icons.location_on_outlined, [t['city'], t['task_type'], t['call_type']].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
              if (t['task_allotted_to'] != null)
                MetaLine(Icons.engineering_outlined, '${t['task_allotted_to']}${t['scheduled_visit_date'] != null ? '  ·  visit ${Fmt.date(t['scheduled_visit_date'])}' : ''}'),
            ],
            footer: Wrap(spacing: 6, runSpacing: 4, children: [
              if (t['priority'] != null) StatusChip(t['priority'] == 'A' ? 'pending' : 'neutral', label: 'Priority ${t['priority']}'),
              if (t['service_type'] != null) StatusChip('neutral', label: '${t['service_type']}${Fmt.num_(t['service_charge']) != null && Fmt.num_(t['service_charge'])! > 0 ? ' ${Fmt.money(t['service_charge'], whole: true)}' : ''}'),
              if (t['payment_status'] != null) StatusChip(t['payment_status'], label: 'Payment ${t['payment_status']}'),
              Text(Fmt.date(t['task_created_date'] ?? t['created_at']), style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            ]),
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TechnicalTaskDetailScreen(ctx: widget.ctx, id: '${t['id']}', title: '${t['task_number']}')));
              if (changed == true && mounted) {
                setState(() => _reloadTick++);
                _loadCounts();
              }
            },
          );
        },
      ),
    );
  }
}

class TechnicalTaskDetailScreen extends StatefulWidget {
  const TechnicalTaskDetailScreen({super.key, required this.ctx, required this.id, required this.title});
  final ErpContext ctx;
  final String id;
  final String title;
  @override
  State<TechnicalTaskDetailScreen> createState() => _TechnicalTaskDetailScreenState();
}

class _TechnicalTaskDetailScreenState extends State<TechnicalTaskDetailScreen> {
  late final TechTaskAccess _access = TechTaskAccess(widget.ctx);
  bool _changed = false;
  Key _loaderKey = UniqueKey();

  Future<_TaskBundle> _load() async {
    final api = widget.ctx.api;
    final task = Map<String, dynamic>.from(await api.get('/technical-tasks/${widget.id}') as Map);
    List<Map<String, dynamic>> calls = const [], logs = const [];
    if (_access.canViewLogs) {
      try {
        calls = _rows(await api.get('/technical-tasks/${widget.id}/call-logs'));
        logs = _rows(await api.get('/technical-tasks/${widget.id}/task-logs'));
      } on ApiException catch (e) {
        if (!e.isForbidden) rethrow;
      }
    }
    return _TaskBundle(task, calls, logs);
  }

  static List<Map<String, dynamic>> _rows(dynamic d) {
    final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
    return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  void _refresh() => setState(() {
        _changed = true;
        _loaderKey = UniqueKey();
      });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Task ${widget.title}')),
        body: DetailLoader<_TaskBundle>(
          key: _loaderKey,
          load: _load,
          builder: (context, b, _) {
            final t = b.task;
            final status = normalizeTaskStatus(t['status']);
            final next = _access.nextStatuses(status);
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), physics: const AlwaysScrollableScrollPhysics(), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(Fmt.text(t['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                      StatusChip(status, label: status == 'Cancel' ? 'Cancelled' : status),
                    ]),
                    const SizedBox(height: 6),
                    Text([t['machine_model'], if (t['serial_number'] != null) 'S/N ${t['serial_number']}'].where((e) => e != null).join('  ·  ')),
                    if (t['task_description'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${t['task_description']}')),
                    const Divider(height: 22),
                    Text([t['contact_person_name'], t['contact_designation']].where((e) => e != null && '$e'.isNotEmpty).join(' · '), style: const TextStyle(fontWeight: FontWeight.w600)),
                    PhoneActions(phone: t['contact_phone']),
                    if (t['third_party'] == true || t['third_party_contact_phone'] != null) ...[
                      Text('Third party: ${[t['third_party_contact_name'], t['third_party_city']].where((e) => e != null).join(' · ')}'),
                      PhoneActions(phone: t['third_party_contact_phone']),
                    ],
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              if (next.isNotEmpty || _access.canAddCallLog || ((status == 'Pending' || status == 'Approved') && (_access.privileged || widget.ctx.can('technicaltask.update'))))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if ((status == 'Pending' || status == 'Approved') && (_access.privileged || widget.ctx.can('technicaltask.update')))
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed: () async {
                          final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TechnicalTaskFormScreen(ctx: widget.ctx, existing: t)));
                          if (ok == true) _refresh();
                        },
                      ),
                    for (final s in next)
                      FilledButton.tonalIcon(
                        icon: Icon(_statusIcon(s, status)),
                        label: Text(_statusLabel(s, status)),
                        onPressed: () => _changeStatus(t, status, s),
                      ),
                    if (_access.canAddCallLog)
                      OutlinedButton.icon(icon: const Icon(Icons.add_call), label: const Text('Add call log'), onPressed: () => _addCallLog()),
                  ]),
                ),
              DetailSection(title: 'Task', rows: [
                ('Task no', Fmt.text(t['task_number'])),
                ('Created', '${Fmt.date(t['task_created_date'] ?? t['created_at'])}${t['created_by_name'] != null ? ' by ${t['created_by_name']}' : ''}'),
                ('Task type', Fmt.text(t['task_type'])),
                ('Call type', Fmt.text(t['call_type'])),
                ('Priority', Fmt.text(t['priority'])),
                ('City', Fmt.text(t['city'])),
                ('Creator remarks', Fmt.text(t['creator_remarks'])),
              ]),
              DetailSection(title: 'Assignment', rows: [
                ('Approved by', [t['task_approved_by'], t['task_approved_date'] == null ? null : Fmt.date(t['task_approved_date'])].where((e) => e != null).join(' · ')),
                ('Allotted to', Fmt.text(t['task_allotted_to'])),
                ('Visit date', Fmt.date(t['scheduled_visit_date'])),
                ('Approver remarks', Fmt.text(t['approver_remarks'])),
                ('Technician remarks', Fmt.text(t['technician_remarks'])),
                ('Completed', Fmt.date(t['completed_date'])),
                ('Cancel remarks', Fmt.text(t['cancel_remarks'])),
              ]),
              DetailSection(title: 'Service & payment', rows: [
                ('Service type', Fmt.text(t['service_type'])),
                ('Service charge', t['service_charge'] == null ? null : Fmt.money(t['service_charge'])),
                ('Payment terms', Fmt.text(t['payment_terms'])),
                ('Payment status', Fmt.text(t['payment_status'])),
                ('Collected', t['collected_amount'] == null ? null : '${Fmt.money(t['collected_amount'])}${t['payment_mode'] != null ? ' (${t['payment_mode']})' : ''}'),
              ]),
              if (t['payment_screenshot'] != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Payment screenshot'),
                    onPressed: () => openFileUrl(widget.ctx.target.apiBase, '${t['payment_screenshot']}'),
                  ),
                ),
              if (_access.canViewLogs) ...[
                _logCard('Call logs (${b.calls.length})', [
                  for (final c in b.calls)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.call_outlined),
                      title: Text('${c['remarks'] ?? ''}'),
                      subtitle: Text('${Fmt.date(c['call_date'])} · ${c['call_type'] ?? ''} · ${c['created_by'] ?? ''}'),
                    ),
                ]),
                _logCard('Task log', [
                  for (final l in b.logs)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.circle, size: 10, color: statusColor(normalizeTaskStatus(l['status']))),
                      title: Text('${l['title'] ?? ''}'),
                      subtitle: Text('${Fmt.dateTime(l['created_at'])} · ${l['updated_by'] ?? ''}'),
                    ),
                ]),
              ],
            ]);
          },
        ),
      ),
    );
  }

  Widget _logCard(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (children.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Nothing yet', style: TextStyle(color: AppColors.slate500))),
              ...children,
            ]),
          ),
        ),
      );

  String _statusLabel(String target, String current) {
    if (current == 'Cancel') return target == 'Approved' ? 'Reopen & assign' : 'Reopen to pending';
    if (target == current) return 'Reassign / reschedule';
    return switch (target) {
      'Approved' => 'Approve & assign',
      'Completed' => 'Mark completed',
      'Cancel' => 'Cancel task',
      'Pending' => 'Move to pending',
      _ => target,
    };
  }

  IconData _statusIcon(String target, String current) => switch (target) {
        'Approved' => current == 'Cancel' ? Icons.replay : Icons.assignment_ind_outlined,
        'Completed' => Icons.task_alt,
        'Cancel' => Icons.cancel_outlined,
        _ => Icons.undo,
      };

  Future<void> _changeStatus(Map<String, dynamic> task, String current, String target) async {
    final payload = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _StatusSheet(ctx: widget.ctx, task: task, target: target, title: _statusLabel(target, current)),
    );
    if (payload == null || !mounted) return;
    try {
      final path = current == 'Cancel' ? '/technical-tasks/${widget.id}/reopen' : '/technical-tasks/${widget.id}/status';
      if (current == 'Cancel') {
        await widget.ctx.api.post(path, body: payload);
      } else {
        await widget.ctx.api.patch(path, body: payload);
      }
      if (mounted) showSnack(context, 'Task updated.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _addCallLog() async {
    final payload = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CallLogSheet(ctx: widget.ctx),
    );
    if (payload == null || !mounted) return;
    try {
      await widget.ctx.api.post('/technical-tasks/${widget.id}/call-logs', body: payload);
      if (mounted) showSnack(context, 'Call log added.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }
}

class _TaskBundle {
  const _TaskBundle(this.task, this.calls, this.logs);
  final Map<String, dynamic> task;
  final List<Map<String, dynamic>> calls;
  final List<Map<String, dynamic>> logs;
}

Future<List<String>> _lookupNames(ErpContext ctx, String path, List<String> keys) async {
  try {
    final d = await ctx.api.get(path);
    final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
    return (list as List)
        .map((e) => e is Map ? keys.map((k) => e[k]).firstWhere((v) => v != null && '$v'.isNotEmpty, orElse: () => null) : e)
        .where((v) => v != null)
        .map((v) => '$v')
        .toSet()
        .toList();
  } on ApiException {
    return const [];
  }
}

/// Status form: same fields and rules as the web status modal.
class _StatusSheet extends StatefulWidget {
  const _StatusSheet({required this.ctx, required this.task, required this.target, required this.title});
  final ErpContext ctx;
  final Map<String, dynamic> task;
  final String target;
  final String title;
  @override
  State<_StatusSheet> createState() => _StatusSheetState();
}

class _StatusSheetState extends State<_StatusSheet> {
  final _remarks = TextEditingController();
  final _amount = TextEditingController();
  List<String> _technicians = const [];
  String? _technician;
  DateTime? _visitDate;
  bool _collected = false;
  String _mode = 'Company Acc';
  String? _error;

  bool get _chargeable =>
      widget.task['service_type'] == 'Chargeable' || (Fmt.num_(widget.task['service_charge']) ?? 0) > 0;

  @override
  void initState() {
    super.initState();
    _technician = widget.task['task_allotted_to']?.toString();
    _visitDate = Fmt.parseDate(widget.task['scheduled_visit_date']);
    _amount.text = Fmt.num_(widget.task['service_charge'])?.toStringAsFixed(0) ?? '';
    if (widget.target == 'Approved') {
      _lookupNames(widget.ctx, '/rbac/technicians/lookup', ['name', 'technician_name']).then((v) {
        if (mounted) setState(() => _technicians = v);
      });
    }
  }

  @override
  void dispose() {
    _remarks.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final remarks = _remarks.text.trim();
    final t = widget.target;
    if (t == 'Approved' && (_technician == null || _technician!.isEmpty)) {
      setState(() => _error = 'Select the technician (Task Allotted To) before approving a task.');
      return;
    }
    if (t == 'Cancel' && remarks.isEmpty) {
      setState(() => _error = 'Cancellation remarks are mandatory.');
      return;
    }
    final body = <String, dynamic>{'status': t, if (remarks.isNotEmpty) 'remarks': remarks};
    if (t == 'Approved') {
      body['task_allotted_to'] = _technician;
      if (_visitDate != null) {
        body['scheduled_visit_date'] = Fmt.apiDate(_visitDate!);
        body['task_approved_date'] = Fmt.apiDate(_visitDate!);
      }
    } else if (t == 'Cancel') {
      body['cancel_remarks'] = remarks;
    } else if (t == 'Completed' && _chargeable) {
      if (_collected) {
        final amount = double.tryParse(_amount.text.trim());
        if (amount == null || amount <= 0) {
          setState(() => _error = 'Enter the collected amount.');
          return;
        }
        body.addAll({'payment_status': 'Paid', 'payment_collected': true, 'collected_amount': amount, 'payment_mode': _mode});
      } else {
        body.addAll({'payment_status': 'Pending', 'payment_collected': false});
      }
    }
    Navigator.pop(context, body);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            if (t == 'Approved') ...[
              DropdownButtonFormField<String>(
                value: _technicians.contains(_technician) ? _technician : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'Task allotted to *', helperText: _technicians.isEmpty ? 'Loading technicians…' : null),
                items: [for (final n in _technicians) DropdownMenuItem(value: n, child: Text(n))],
                onChanged: (v) => setState(() => _technician = v),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event),
                label: Text(_visitDate == null ? 'Scheduled visit date' : 'Visit: ${Fmt.date(_visitDate!.toIso8601String())}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(context: context, firstDate: now.subtract(const Duration(days: 30)), lastDate: now.add(const Duration(days: 365)), initialDate: _visitDate ?? now);
                  if (d != null) setState(() => _visitDate = d);
                },
              ),
              const SizedBox(height: 12),
            ],
            if (t == 'Completed' && _chargeable) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Payment collected'),
                subtitle: Text('Service charge ${Fmt.money(widget.task['service_charge'])}'),
                value: _collected,
                onChanged: (v) => setState(() => _collected = v),
              ),
              if (_collected) ...[
                TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Collected amount *', prefixText: '₹ ')),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'Company Acc', label: Text('Company Acc')),
                    ButtonSegment(value: 'Self collect', label: Text('Self collect')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                const SizedBox(height: 12),
              ],
            ],
            TextField(
              controller: _remarks,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: t == 'Cancel' ? 'Cancellation remarks *' : 'Remarks'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: t == 'Cancel' ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: _submit,
              child: Text(widget.title),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CallLogSheet extends StatefulWidget {
  const _CallLogSheet({required this.ctx});
  final ErpContext ctx;
  @override
  State<_CallLogSheet> createState() => _CallLogSheetState();
}

class _CallLogSheetState extends State<_CallLogSheet> {
  final _remarks = TextEditingController();
  DateTime _date = DateTime.now();
  List<String> _types = const ['Telecall'];
  String _type = 'Telecall';
  String? _error;

  @override
  void initState() {
    super.initState();
    _lookupNames(widget.ctx, '/masters/call-types/lookup', ['name', 'label']).then((v) {
      if (mounted && v.isNotEmpty) {
        setState(() {
          _types = v;
          if (!v.contains(_type)) _type = v.first;
        });
      }
    });
  }

  @override
  void dispose() {
    _remarks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Add call log', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(Fmt.date(_date.toIso8601String())),
                  onPressed: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(context: context, firstDate: now.subtract(const Duration(days: 365)), lastDate: now, initialDate: _date);
                    if (d != null) setState(() => _date = d);
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _type,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Call type', isDense: true),
                  items: [for (final t in _types) DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _type = v ?? _type),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _remarks, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Remarks *')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                final r = _remarks.text.trim();
                if (r.isEmpty) {
                  setState(() => _error = 'Remarks are required.');
                  return;
                }
                Navigator.pop(context, {'call_date': Fmt.apiDate(_date), 'call_type': _type, 'remarks': r});
              },
              child: const Text('Save call log'),
            ),
          ]),
        ),
      );
}
