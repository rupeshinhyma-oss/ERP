import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/technical_task_form.dart';
import 'technical_tasks_helpers.dart';
import 'technical_tasks_screen.dart';

/// Inhyma › Payments (`PaymentsPage.tsx` parity) — service-charge collections from technical tasks:
/// Total / Paid / Due KPIs (`GET /technical-tasks/payment-summary`), `All` / `Pending` / `Completed` tabs,
/// City / Task Type / Priority / Technician / Date Range filters,
/// Payment Details sheet (works with `payment.details.view` without requiring `technicaltask.call_logs.view`),
/// Record Payment (`POST /technical-tasks/{id}/record-payment` with receipt upload),
/// Add New Payment (`POST /technical-tasks` + optional immediate collection), and Bulk Delete.
class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  bool get _canManageAll => widget.ctx.isSuperAdmin || widget.ctx.can('payment.manage');
  bool get _canViewPending => _canManageAll || widget.ctx.can('payment.pending.view');
  bool get _canViewCompleted => _canManageAll || widget.ctx.can('payment.completed.view');
  bool get _canCreate => _canManageAll || widget.ctx.can('payment.create');
  bool get _canUpdate => _canManageAll || widget.ctx.can('payment.update');
  bool get _canDelete => _canManageAll || widget.ctx.can('payment.delete');
  bool get _canViewDetails => _canManageAll || widget.ctx.can('payment.details.view');
  bool get _canViewActionColumn => _canManageAll || widget.ctx.can('payment.action.view');
  bool get _canOpenFullTask => widget.ctx.isSuperAdmin || widget.ctx.canAny(['technicaltask.call_logs.view', 'technicaltask.manage']);

  late final List<(String, String)> _visibleTabs = [
    ('all', 'All'),
    if (_canViewPending) ('pending', 'Pending'),
    if (_canViewCompleted) ('completed', 'Completed'),
  ];

  late String _tab = _canViewPending
      ? 'pending'
      : _canViewCompleted
          ? 'completed'
          : 'all';

  Map<String, dynamic> _summary = const {};
  DateFilter _dates = DateFilter.empty;
  Map<String, String> _filters = {};
  List<String> _cities = const [];
  List<String> _technicians = const [];
  int _tick = 0;

  bool _bulkMode = false;
  bool _bulkBusy = false;
  final Set<String> _selectedIds = {};
  final List<Map<String, dynamic>> _loaded = [];

  @override
  void initState() {
    super.initState();
    _loadSummary();
    fetchCityOptions(widget.ctx).then((v) {
      if (mounted) setState(() => _cities = v);
    });
    fetchTechnicianNames(widget.ctx).then((v) {
      if (mounted) setState(() => _technicians = v);
    });
  }

  Future<void> _loadSummary() async {
    try {
      final d = await widget.ctx.api.get('/technical-tasks/payment-summary');
      if (d is Map && mounted) setState(() => _summary = Map<String, dynamic>.from(d));
    } on ApiException {
      // optional
    }
  }

  void _reloadAll() {
    setState(() => _tick++);
    _loadSummary();
  }

  Future<void> _openFilters() async {
    final next = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PaymentsFilterSheet(current: _filters, cities: _cities, technicians: _technicians),
    );
    if (next != null && mounted) {
      setState(() {
        _filters = next;
        _selectedIds.clear();
      });
    }
  }

  Future<void> _openPaymentDetails(Map<String, dynamic> task) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PaymentDetailsSheet(
        ctx: widget.ctx,
        task: task,
        canUpdate: _canUpdate,
        canOpenFullTask: _canOpenFullTask,
      ),
    );
    if (!mounted) return;
    if (action == 'record') {
      final ok = await showRecordPaymentSheet(context, ctx: widget.ctx, task: task);
      if (ok && mounted) _reloadAll();
    } else if (action == 'full_task') {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => TechnicalTaskDetailScreen(ctx: widget.ctx, id: '${task['id']}', title: '${task['task_number'] ?? task['id']}'),
        ),
      );
      if (changed == true && mounted) _reloadAll();
    }
  }

  Future<void> _openAddNewPayment() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddPaymentSheet(ctx: widget.ctx, cities: _cities),
    );
    if (created == true && mounted) _reloadAll();
  }

  Future<void> _bulkDelete() async {
    if (_selectedIds.isEmpty || _bulkBusy) return;
    final ids = _selectedIds.toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Confirm Delete'),
        content: Text('Delete the ${ids.length} selected payment record(s)? This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Yes, Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _bulkBusy = true);
    try {
      await widget.ctx.api.post('/technical-tasks/bulk-delete', body: {'task_ids': ids});
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _bulkMode = false;
        _tick++;
      });
      _loadSummary();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalPayment = Fmt.num_(_summary['total_payment']);
    final paidTotal = Fmt.num_(_summary['paid']);
    final dueTotal = Fmt.num_(_summary['due']);
    final hasSummary = totalPayment != null || paidTotal != null || dueTotal != null;

    final tabCounts = <String, int?>{
      'pending': _summary['pending_count'] == null ? null : toInt(_summary['pending_count']),
      'completed': _summary['completed_count'] == null ? null : toInt(_summary['completed_count']),
      'all': _summary['all_count'] != null
          ? toInt(_summary['all_count'])
          : (_summary['pending_count'] != null && _summary['completed_count'] != null
              ? toInt(_summary['pending_count']) + toInt(_summary['completed_count'])
              : null),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(_bulkMode ? '${_selectedIds.length} selected' : 'Payments'),
        actions: [
          if (_canDelete)
            IconButton(
              tooltip: _bulkMode ? 'Cancel selection' : 'Bulk delete',
              icon: Icon(_bulkMode ? Icons.close : Icons.delete_sweep_outlined),
              onPressed: () => setState(() {
                _bulkMode = !_bulkMode;
                if (!_bulkMode) _selectedIds.clear();
              }),
            ),
          FilterButton(count: _filters.length, onPressed: _openFilters),
        ],
      ),
      floatingActionButton: !_bulkMode && _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('New payment'),
              onPressed: _openAddNewPayment,
            )
          : null,
      bottomNavigationBar: _bulkMode
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: const Border(top: BorderSide(color: AppColors.slate200)),
                ),
                child: Row(children: [
                  TextButton(
                    onPressed: _bulkBusy
                        ? null
                        : () => setState(() {
                              final allLoaded = _loaded.map((t) => '${t['id']}').toSet();
                              if (_selectedIds.length >= allLoaded.length && allLoaded.isNotEmpty) {
                                _selectedIds.clear();
                              } else {
                                _selectedIds.addAll(allLoaded);
                              }
                            }),
                    child: Text(_selectedIds.isEmpty ? 'Select all' : 'Clear (${_selectedIds.length})'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                    icon: const Icon(Icons.delete_outline),
                    label: Text('Delete (${_selectedIds.length})'),
                    onPressed: _selectedIds.isEmpty || _bulkBusy ? null : _bulkDelete,
                  ),
                ]),
              ),
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tab|${_dates.toQuery()}|$_filters|$_tick',
        searchHint: 'Search company, city, technician…',
        liveEntities: const {'technical_task', 'technical_tasks'},
        emptyTitle: 'No payment records found',
        header: Column(children: [
          if (hasSummary)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(children: [
                Expanded(child: _kpiTile('Total payment', Fmt.money(totalPayment ?? 0), AppColors.slate800)),
                const SizedBox(width: 8),
                Expanded(child: _kpiTile('Paid', Fmt.money(paidTotal ?? 0), AppColors.success)),
                const SizedBox(width: 8),
                Expanded(child: _kpiTile('Due', Fmt.money(dueTotal ?? 0), AppColors.danger)),
              ]),
            ),
          StageTabs(
            tabs: [for (final t in _visibleTabs) StageTab(key: t.$1, label: t.$2, count: tabCounts[t.$1])],
            selected: _tab,
            onSelect: (k) => setState(() {
              _tab = k;
              _selectedIds.clear();
            }),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d)),
                for (final e in _filters.entries) ...[
                  const SizedBox(width: 8),
                  InputChip(
                    label: Text('${Fmt.label(e.key)}: ${e.value}'),
                    onDeleted: () => setState(() {
                      _filters = Map.of(_filters)..remove(e.key);
                    }),
                  ),
                ],
              ]),
            ),
          ),
        ]),
        loader: (page, search, cancel) async {
          final res = await widget.ctx.api.getPage<Map<String, dynamic>>(
            '/technical-tasks',
            parse: (m) => m,
            page: page,
            pageSize: 25,
            query: {
              'service_type': 'Chargeable',
              'payment_collected': _tab,
              'search': search,
              ..._dates.toQuery(),
              ..._filters,
            },
            cancel: cancel,
          );
          if (page == 1) {
            _loaded
              ..clear()
              ..addAll(res.items);
          } else {
            _loaded.addAll(res.items);
          }
          return res;
        },
        itemBuilder: (context, t) {
          final id = '${t['id']}';
          final selected = _selectedIds.contains(id);
          final total = Fmt.num_(t['service_charge']) ?? 0;
          final paid = Fmt.num_(t['collected_amount']) ?? 0;
          final due = (total - paid) > 0 ? (total - paid) : 0;
          final taskStatus = normalizeTaskStatus(t['status']);

          return RecordCard(
            leading: _bulkMode
                ? Checkbox(
                    value: selected,
                    onChanged: (_) => setState(() {
                      if (selected) {
                        _selectedIds.remove(id);
                      } else {
                        _selectedIds.add(id);
                      }
                    }),
                  )
                : null,
            title: '${t['task_number'] != null ? '${t['task_number']} · ' : ''}${Fmt.text(t['company_name'])}',
            trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              Text(Fmt.money(total, whole: true), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 3),
              StatusChip(taskStatus, label: taskStatus),
            ]),
            lines: [
              if ('${t['machine_model'] ?? ''}'.trim().isNotEmpty)
                MetaLine(Icons.precision_manufacturing_outlined, Fmt.text(t['machine_model'])),
              MetaLine(
                Icons.location_on_outlined,
                [t['city'], t['task_type'], if (t['priority'] != null) 'Priority ${t['priority']}']
                    .where((e) => e != null && '$e'.trim().isNotEmpty)
                    .join(' · '),
              ),
              if ('${t['contact_person_name'] ?? ''}'.trim().isNotEmpty || '${t['contact_phone'] ?? ''}'.trim().isNotEmpty)
                MetaLine(
                  Icons.person_outline,
                  [t['contact_person_name'], t['contact_phone']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' / '),
                ),
              if ('${t['task_allotted_to'] ?? ''}'.trim().isNotEmpty || '${t['task_approved_by'] ?? ''}'.trim().isNotEmpty)
                MetaLine(
                  Icons.engineering_outlined,
                  [
                    if ('${t['task_allotted_to'] ?? ''}'.trim().isNotEmpty) 'Allotted: ${t['task_allotted_to']}',
                    if ('${t['task_approved_by'] ?? ''}'.trim().isNotEmpty) 'Approved: ${t['task_approved_by']}',
                  ].join(' · '),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (paid > 0)
                    Text('Paid: ${Fmt.money(paid, whole: true)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.success)),
                  if (due > 0)
                    Text('Due: ${Fmt.money(due, whole: true)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.danger)),
                  if (t['payment_mode'] != null && '${t['payment_mode']}'.trim().isNotEmpty)
                    Text('${t['payment_mode']}', style: const TextStyle(fontSize: 12, color: AppColors.slate600)),
                ]),
              ),
            ],
            footer: !_bulkMode && (_canViewActionColumn || _canViewDetails)
                ? Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (_canViewActionColumn && _canUpdate)
                      FilledButton.tonalIcon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.payments_outlined, size: 17),
                        label: const Text('Record payment'),
                        onPressed: () async {
                          final ok = await showRecordPaymentSheet(context, ctx: widget.ctx, task: t);
                          if (ok && mounted) _reloadAll();
                        },
                      ),
                    if (_canViewActionColumn && _canViewDetails)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(),
                        icon: const Icon(Icons.visibility_outlined, size: 17),
                        label: const Text('Details'),
                        onPressed: () => _openPaymentDetails(t),
                      ),
                  ])
                : null,
            onTap: _bulkMode
                ? () => setState(() {
                      if (selected) {
                        _selectedIds.remove(id);
                      } else {
                        _selectedIds.add(id);
                      }
                    })
                : _canViewDetails
                    ? () => _openPaymentDetails(t)
                    : _canOpenFullTask
                        ? () async {
                            final changed = await Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => TechnicalTaskDetailScreen(ctx: widget.ctx, id: id, title: '${t['task_number'] ?? id}'),
                              ),
                            );
                            if (changed == true && mounted) _reloadAll();
                          }
                        : null,
          );
        },
      ),
    );
  }

  Widget _kpiTile(String label, String value, Color color) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.slate500)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color)),
            ),
          ]),
        ),
      );
}

class _PaymentsFilterSheet extends StatefulWidget {
  const _PaymentsFilterSheet({required this.current, required this.cities, required this.technicians});
  final Map<String, String> current;
  final List<String> cities;
  final List<String> technicians;

  @override
  State<_PaymentsFilterSheet> createState() => _PaymentsFilterSheetState();
}

class _PaymentsFilterSheetState extends State<_PaymentsFilterSheet> {
  static const _taskTypes = [
    'Telecall',
    'Onsite Visit - Client Location',
    'Onsite Visit - Third-Party Location',
    'In-House',
  ];

  late final TextEditingController _cityCtrl = TextEditingController(text: widget.current['city'] ?? '');
  late final TextEditingController _techCtrl = TextEditingController(text: widget.current['task_allotted_to'] ?? '');
  late String _taskType = widget.current['task_type'] ?? '';
  late String _priority = widget.current['priority'] ?? '';

  @override
  void dispose() {
    _cityCtrl.dispose();
    _techCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Filter payments', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _cityCtrl, decoration: const InputDecoration(labelText: 'City', isDense: true))),
              if (widget.cities.isNotEmpty)
                IconButton(
                  tooltip: 'Pick city',
                  icon: const Icon(Icons.location_city_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(
                      context,
                      title: 'City',
                      rows: [for (final c in widget.cities) {'name': c}],
                    );
                    if (picked != null && mounted) _cityCtrl.text = '${picked['name'] ?? ''}';
                  },
                ),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _taskType.isEmpty || _taskTypes.contains(_taskType) ? _taskType : '',
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Task type', isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('All')),
                for (final t in _taskTypes) DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _taskType = v ?? ''),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _priority,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Priority', isDense: true),
              items: const [
                DropdownMenuItem(value: '', child: Text('All')),
                DropdownMenuItem(value: 'A', child: Text('Priority A')),
                DropdownMenuItem(value: 'B', child: Text('Priority B')),
              ],
              onChanged: (v) => setState(() => _priority = v ?? ''),
            ),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _techCtrl, decoration: const InputDecoration(labelText: 'Task allotted to', isDense: true))),
              if (widget.technicians.isNotEmpty)
                IconButton(
                  tooltip: 'Pick technician',
                  icon: const Icon(Icons.engineering_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(
                      context,
                      title: 'Technician',
                      rows: [for (final t in widget.technicians) {'name': t}],
                    );
                    if (picked != null && mounted) _techCtrl.text = '${picked['name'] ?? ''}';
                  },
                ),
            ]),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context, <String, String>{}), child: const Text('Reset'))),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    final out = <String, String>{
                      if (_cityCtrl.text.trim().isNotEmpty) 'city': _cityCtrl.text.trim(),
                      if (_taskType.isNotEmpty) 'task_type': _taskType,
                      if (_priority.isNotEmpty) 'priority': _priority,
                      if (_techCtrl.text.trim().isNotEmpty) 'task_allotted_to': _techCtrl.text.trim(),
                    };
                    Navigator.pop(context, out);
                  },
                  child: const Text('Apply'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _PaymentDetailsSheet extends StatelessWidget {
  const _PaymentDetailsSheet({
    required this.ctx,
    required this.task,
    required this.canUpdate,
    required this.canOpenFullTask,
  });

  final ErpContext ctx;
  final Map<String, dynamic> task;
  final bool canUpdate;
  final bool canOpenFullTask;

  @override
  Widget build(BuildContext context) {
    final total = Fmt.num_(task['service_charge']) ?? 0;
    final paid = Fmt.num_(task['collected_amount']) ?? 0;
    final due = (total - paid) > 0 ? (total - paid) : 0;
    final screenshot = '${task['payment_screenshot'] ?? ''}'.trim();
    final isPdf = RegExp(r'\.pdf($|\?)', caseSensitive: false).hasMatch(screenshot);

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        expand: false,
        builder: (_, scrollCtrl) => Column(children: [
          Expanded(
            child: ListView(controller: scrollCtrl, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
              Text('Payment details · ${Fmt.text(task['company_name'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Expanded(child: _stat('Total amount', Fmt.money(total), AppColors.slate800)),
                  Expanded(child: _stat('Collected', Fmt.money(paid), AppColors.success)),
                  Expanded(child: _stat('Balance due', Fmt.money(due), AppColors.danger)),
                ]),
              ),
              const SizedBox(height: 12),
              DetailSection(title: 'Payment & task info', rows: [
                ('Task number', Fmt.text(task['task_number'])),
                ('Company', Fmt.text(task['company_name'])),
                ('City', Fmt.text(task['city'])),
                ('Machine & model', Fmt.text(task['machine_model'])),
                ('Task type', Fmt.text(task['task_type'])),
                ('Priority', Fmt.text(task['priority'])),
                ('Contact person', Fmt.text(task['contact_person_name'])),
                ('Task date', Fmt.date(task['task_created_date'] ?? task['created_at'])),
                ('Approved by', Fmt.text(task['task_approved_by'])),
                ('Allotted to', Fmt.text(task['task_allotted_to'])),
                ('Payment status', Fmt.text(task['payment_status'] ?? 'Pending')),
                ('Payment mode', Fmt.text(task['payment_mode'])),
                ('Task status', normalizeTaskStatus(task['status'])),
              ]),
              if ('${task['contact_phone'] ?? ''}'.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: PhoneActions(phone: task['contact_phone'], label: 'Contact'),
                    ),
                  ),
                ),
              if (screenshot.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => openFileUrl(ctx.target.apiBase, screenshot),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('Payment screenshot / receipt', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                          const SizedBox(height: 8),
                          if (isPdf)
                            const Row(children: [
                              Icon(Icons.picture_as_pdf_outlined, color: AppColors.primary),
                              SizedBox(width: 8),
                              Expanded(child: Text('Payment receipt (PDF)')),
                              Icon(Icons.open_in_new, size: 18, color: AppColors.slate500),
                            ])
                          else
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                screenshot.startsWith('http') ? screenshot : '${ctx.target.apiBase}${screenshot.startsWith('/') ? '' : '/'}$screenshot',
                                height: 160,
                                width: double.infinity,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Row(children: [
                                  Icon(Icons.receipt_long_outlined, color: AppColors.primary),
                                  SizedBox(width: 8),
                                  Expanded(child: Text('Open receipt in browser')),
                                  Icon(Icons.open_in_new, size: 18, color: AppColors.slate500),
                                ]),
                              ),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          if (canOpenFullTask || canUpdate)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.slate200))),
              child: Row(children: [
                if (canOpenFullTask)
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Full task'),
                      onPressed: () => Navigator.pop(context, 'full_task'),
                    ),
                  ),
                if (canOpenFullTask && canUpdate) const SizedBox(width: 10),
                if (canUpdate)
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.payments_outlined, size: 18),
                      label: const Text('Record payment'),
                      onPressed: () => Navigator.pop(context, 'record'),
                    ),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _stat(String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color)),
      ]);
}

/// Dedicated Add New Payment sheet (`PaymentsPage.tsx` parity):
/// creates the chargeable technical task (`POST /technical-tasks`) and optionally chains
/// immediate upfront payment collection (`POST /technical-tasks/{id}/record-payment`).
class _AddPaymentSheet extends StatefulWidget {
  const _AddPaymentSheet({required this.ctx, required this.cities});
  final ErpContext ctx;
  final List<String> cities;

  @override
  State<_AddPaymentSheet> createState() => _AddPaymentSheetState();
}

class _AddPaymentSheetState extends State<_AddPaymentSheet> {
  static const _taskTypes = [
    'In-House',
    'Telecall',
    'Onsite Visit - Client Location',
    'Onsite Visit - Third-Party Location',
  ];
  static const _modes = [
    'Company Acc',
    'Self collect',
    'UPI / QR',
    'Cheque',
    'Cash',
    'Bank Transfer',
  ];

  final _company = TextEditingController();
  final _city = TextEditingController();
  final _machine = TextEditingController();
  final _contactPerson = TextEditingController();
  final _contactPhone = TextEditingController();
  final _charge = TextEditingController();
  final _collected = TextEditingController();
  final _refNo = TextEditingController();
  final _remarks = TextEditingController();

  String? _companyId;
  String _taskType = 'In-House';
  String _paymentMode = 'Company Acc';
  DateTime _paymentDate = DateTime.now();
  String? _screenshotUrl;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_company, _city, _machine, _contactPerson, _contactPhone, _charge, _collected, _refNo, _remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickCompany() async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CompanyPickerSheet(ctx: widget.ctx),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _companyId = picked['id']?.toString();
      _company.text = '${picked['company_name'] ?? ''}';
      if ('${picked['town'] ?? picked['district'] ?? ''}'.trim().isNotEmpty && _city.text.trim().isEmpty) {
        _city.text = '${picked['town'] ?? picked['district']}';
      }
      if ('${picked['contact_full_name'] ?? ''}'.trim().isNotEmpty && _contactPerson.text.trim().isEmpty) {
        _contactPerson.text = '${picked['contact_full_name']}';
      }
      if ('${picked['contact_calling_number'] ?? ''}'.trim().isNotEmpty && _contactPhone.text.trim().isEmpty) {
        _contactPhone.text = '${picked['contact_calling_number']}';
      }
    });
  }

  Future<void> _save() async {
    if (_company.text.trim().isEmpty) {
      setState(() => _error = 'Company Name is required.');
      return;
    }
    if (_city.text.trim().isEmpty) {
      setState(() => _error = 'City is required.');
      return;
    }
    if (_contactPhone.text.trim().isEmpty) {
      setState(() => _error = 'Contact Phone is required.');
      return;
    }
    if (_machine.text.trim().isEmpty) {
      setState(() => _error = 'Machine & Model is required.');
      return;
    }
    final total = double.tryParse(_charge.text.trim());
    if (total == null || total <= 0) {
      setState(() => _error = 'Enter a valid Total Chargeable Amount greater than 0.');
      return;
    }
    final collectedAmt = double.tryParse(_collected.text.trim()) ?? 0;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final createdRaw = await widget.ctx.api.post('/technical-tasks', body: {
        'company_name': _company.text.trim(),
        if (_companyId != null) 'company_id': _companyId,
        'city': _city.text.trim(),
        if (_taskType == 'Onsite Visit - Third-Party Location') 'third_party_city': _city.text.trim(),
        'task_type': _taskType,
        'machine_model': _machine.text.trim(),
        'task_description': _remarks.text.trim().isNotEmpty ? _remarks.text.trim() : 'Chargeable service task',
        if (_contactPerson.text.trim().isNotEmpty) 'contact_person_name': _contactPerson.text.trim(),
        'contact_phone': _contactPhone.text.trim(),
        'service_type': 'Chargeable',
        'service_charge': total,
        'payment_terms': '100% Against Completion',
        'call_type': 'Repair',
        'priority': 'A',
        'status': 'Pending',
        'created_by_name': widget.ctx.profile?.bestName,
        'task_created_date': Fmt.apiDate(DateTime.now()),
      });

      final created = createdRaw is Map ? Map<String, dynamic>.from(createdRaw) : const <String, dynamic>{};
      final createdId = '${created['id'] ?? ''}';
      if (collectedAmt > 0 && createdId.isNotEmpty) {
        await widget.ctx.api.post('/technical-tasks/$createdId/record-payment', body: {
          'amount': collectedAmt,
          'payment_mode': _paymentMode,
          'payment_date': Fmt.apiDate(_paymentDate),
          if (_refNo.text.trim().isNotEmpty) 'reference_no': _refNo.text.trim(),
          if (_screenshotUrl != null && _screenshotUrl!.isNotEmpty) 'payment_screenshot': _screenshotUrl,
          if (_remarks.text.trim().isNotEmpty) 'remarks': _remarks.text.trim(),
        });
      }

      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Add new payment', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: TextField(
                  controller: _company,
                  decoration: const InputDecoration(labelText: 'Company name *', isDense: true),
                  onChanged: (_) => _companyId = null,
                ),
              ),
              IconButton(tooltip: 'Pick company', icon: const Icon(Icons.business_outlined), onPressed: _pickCompany),
            ]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _city, decoration: const InputDecoration(labelText: 'City *', isDense: true))),
              if (widget.cities.isNotEmpty)
                IconButton(
                  tooltip: 'Pick city',
                  icon: const Icon(Icons.location_city_outlined),
                  onPressed: () async {
                    final picked = await showSearchPicker(context, title: 'City', rows: [for (final c in widget.cities) {'name': c}]);
                    if (picked != null && mounted) _city.text = '${picked['name'] ?? ''}';
                  },
                ),
            ]),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _taskType,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Task type', isDense: true),
              items: [for (final t in _taskTypes) DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => _taskType = v ?? _taskType),
            ),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: TextField(controller: _machine, decoration: const InputDecoration(labelText: 'Machine & model *', isDense: true))),
              IconButton(
                tooltip: 'Search products',
                icon: const Icon(Icons.search),
                onPressed: () async {
                  final picked = await showModalBottomSheet<String>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => ProductPickerSheet(ctx: widget.ctx, initial: _machine.text.trim()),
                  );
                  if (picked != null && picked.trim().isNotEmpty && mounted) _machine.text = picked.trim();
                },
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: TextField(controller: _contactPerson, decoration: const InputDecoration(labelText: 'Contact person', isDense: true))),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _contactPhone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Contact phone *', isDense: true),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _charge,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Total amount *', prefixText: '₹ ', isDense: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _collected,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Collected now', prefixText: '₹ ', isDense: true),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _paymentMode,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Payment mode', isDense: true),
                  items: [for (final m in _modes) DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _paymentMode = v ?? _paymentMode),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.event, size: 18),
                  label: Text(Fmt.date(_paymentDate.toIso8601String())),
                  onPressed: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(
                      context: context,
                      firstDate: now.subtract(const Duration(days: 365)),
                      lastDate: now.add(const Duration(days: 30)),
                      initialDate: _paymentDate,
                    );
                    if (d != null) setState(() => _paymentDate = d);
                  },
                ),
              ),
            ]),
            const SizedBox(height: 10),
            TextField(controller: _refNo, decoration: const InputDecoration(labelText: 'Reference no (UTR / Cheque)', isDense: true)),
            const SizedBox(height: 10),
            PaymentScreenshotField(
              ctx: widget.ctx,
              initialUrl: _screenshotUrl,
              onChanged: (u) => _screenshotUrl = u,
            ),
            const SizedBox(height: 10),
            TextField(controller: _remarks, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Remarks', isDense: true)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Creating…' : 'Save payment'),
            ),
          ]),
        ),
      ),
    );
  }
}
