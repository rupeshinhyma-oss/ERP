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
import 'technical_tasks_helpers.dart';

export 'technical_tasks_helpers.dart' show TechTaskAccess, normalizeTaskStatus;

const _tabs = <(String, String)>[
  ('all', 'All'),
  ('pending', 'Pending'),
  ('approved', 'Approved'),
  ('completed', 'Completed'),
  ('cancel', 'Cancelled'),
];

const _sortFields = <(String, String)>[
  ('created_at', 'Created date'),
  ('company_name', 'Company'),
  ('city', 'City'),
  ('priority', 'Priority'),
  ('status', 'Status'),
];

/// Inhyma › Task › Technical Tasks — stage tabs with counts, search, date range,
/// full web-parity filters (city, third-party city, technician, serial, status, type, priority, payment),
/// server-side sorting, multi-select bulk actions (approve, complete, delete), and rich detail view
/// with single delete, receipt upload/preview, call-log search/filtering, and payment recording.
class TechnicalTasksScreen extends StatefulWidget {
  const TechnicalTasksScreen({super.key, required this.ctx, this.initialTaskId});
  final ErpContext ctx;
  final String? initialTaskId;

  @override
  State<TechnicalTasksScreen> createState() => _TechnicalTasksScreenState();
}

class _TechnicalTasksScreenState extends State<TechnicalTasksScreen> {
  late final TechTaskAccess _access = TechTaskAccess(widget.ctx);
  late final List<(String, String)> _visible = _tabs.where((t) => _access.canViewTab(t.$1)).toList();
  late String _tab = _visible.isEmpty ? 'all' : _visible.first.$1;

  DateFilter _dates = DateFilter.empty;
  Map<String, String> _filters = {};
  String _sortBy = 'created_at';
  bool _sortDesc = true;

  List<String> _taskTypes = const ['Telecall', 'Onsite Visit - Client Location', 'Onsite Visit - Third-Party Location', 'In-House'];
  List<String> _callTypes = const ['Demo'];
  List<String> _cities = const [];
  List<String> _technicians = const [];
  Map<String, dynamic> _counts = const {};

  bool _bulkMode = false;
  bool _bulkBusy = false;
  final Set<String> _selectedIds = {};
  final List<Map<String, dynamic>> _loadedTasks = [];
  int _reloadTick = 0;
  bool _openedInitial = false;

  @override
  void initState() {
    super.initState();
    _loadCounts();
    FormKit.options(widget.ctx.api, 'technical_task.task_type', _taskTypes).then((v) {
      if (mounted) setState(() => _taskTypes = v);
    });
    fetchLookup(widget.ctx, '/masters/call-types/lookup').then((rows) {
      final names = rows.map(lookupLabel).where((s) => s.isNotEmpty).toList();
      if (mounted && names.isNotEmpty) setState(() => _callTypes = names);
    });
    fetchCityOptions(widget.ctx).then((v) {
      if (mounted) setState(() => _cities = v);
    });
    fetchTechnicianNames(widget.ctx).then((v) {
      if (mounted) setState(() => _technicians = v);
    });

    if (widget.initialTaskId != null && widget.initialTaskId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_openedInitial && mounted) {
          _openedInitial = true;
          _openTask(widget.initialTaskId!, '#${widget.initialTaskId!}');
        }
      });
    }
  }

  Future<void> _loadCounts() async {
    try {
      final d = await widget.ctx.api.get('/technical-tasks/counts');
      if (d is Map && mounted) setState(() => _counts = Map<String, dynamic>.from(d));
    } on ApiException {
      // counts are optional decoration
    }
  }

  Future<void> _openTask(String id, String title) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => TechnicalTaskDetailScreen(ctx: widget.ctx, id: id, title: title)),
    );
    if (changed == true && mounted) {
      setState(() => _reloadTick++);
      _loadCounts();
    }
  }

  Future<void> _openFilters() async {
    final next = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TechnicalFilterSheet(
        current: _filters,
        showStatusFilter: _tab == 'all',
        taskTypes: _taskTypes,
        callTypes: _callTypes,
        cities: _cities,
        technicians: _technicians,
      ),
    );
    if (next != null && mounted) {
      setState(() {
        _filters = next;
        _selectedIds.clear();
      });
    }
  }

  Future<void> _openSortMenu() async {
    final picked = await showModalBottomSheet<(String, bool)>(
      context: context,
      showDragHandle: true,
      builder: (c) {
        var field = _sortBy;
        var desc = _sortDesc;
        return StatefulBuilder(
          builder: (c, setS) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const Expanded(child: Text('Sort technical tasks', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, icon: Icon(Icons.arrow_upward, size: 16), label: Text('Asc')),
                      ButtonSegment(value: true, icon: Icon(Icons.arrow_downward, size: 16), label: Text('Desc')),
                    ],
                    selected: {desc},
                    onSelectionChanged: (s) => setS(() => desc = s.first),
                  ),
                ]),
                const SizedBox(height: 8),
                for (final f in _sortFields)
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: f.$1,
                    groupValue: field,
                    title: Text(f.$2),
                    onChanged: (v) {
                      if (v != null) setS(() => field = v);
                    },
                  ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(c, (field, desc)),
                  child: const Text('Apply sorting'),
                ),
              ]),
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      setState(() {
        _sortBy = picked.$1;
        _sortDesc = picked.$2;
      });
    }
  }

  Future<void> _runBulkAction(String action) async {
    if (_selectedIds.isEmpty || _bulkBusy) return;
    final ids = _selectedIds.toList();
    final isDelete = action == 'delete';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(isDelete ? 'Bulk delete tasks' : 'Bulk mark $action'),
        content: Text(
          isDelete
              ? 'Delete ${ids.length} selected technical task(s)? This cannot be undone.'
              : 'Update status to $action for ${ids.length} selected technical task(s)?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: isDelete ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(isDelete ? 'Delete' : 'Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _bulkBusy = true);
    try {
      if (isDelete) {
        await widget.ctx.api.post('/technical-tasks/bulk-delete', body: {'task_ids': ids});
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Deleted ${ids.length} task(s)')));
      } else {
        var ok = 0;
        var failed = 0;
        for (final id in ids) {
          try {
            await widget.ctx.api.patch('/technical-tasks/$id/status', body: {'status': action, 'remarks': 'Bulk update to $action'});
            ok++;
          } on ApiException {
            failed++;
          }
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(failed == 0 ? 'Updated $ok task(s) to $action' : 'Updated $ok task(s); $failed failed')),
        );
      }
      setState(() {
        _selectedIds.clear();
        _bulkMode = false;
        _reloadTick++;
      });
      _loadCounts();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_visible.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Technical Tasks')),
        body: const Center(child: Text('You do not have access to any task tab.')),
      );
    }

    final filterQuery = <String, dynamic>{
      if (_tab != 'all') 'status': _tab,
      ..._dates.toQuery(),
      ..._filters,
      'sort_by': _sortBy,
      'sort_desc': _sortDesc,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(_bulkMode ? '${_selectedIds.length} selected' : 'Technical Tasks'),
        actions: [
          if (_access.canBulkAction)
            IconButton(
              tooltip: _bulkMode ? 'Exit selection' : 'Bulk select',
              icon: Icon(_bulkMode ? Icons.close : Icons.checklist_outlined),
              onPressed: () => setState(() {
                _bulkMode = !_bulkMode;
                if (!_bulkMode) _selectedIds.clear();
              }),
            ),
          IconButton(
            tooltip: 'Sort',
            icon: Badge(isLabelVisible: _sortBy != 'created_at' || !_sortDesc, child: const Icon(Icons.sort)),
            onPressed: _openSortMenu,
          ),
          FilterButton(count: _filters.length, onPressed: _openFilters),
        ],
      ),
      floatingActionButton: !_bulkMode && _access.canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('New task'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => TechnicalTaskFormScreen(ctx: widget.ctx)),
                );
                if (ok == true && mounted) {
                  setState(() => _reloadTick++);
                  _loadCounts();
                }
              },
            )
          : null,
      bottomNavigationBar: _bulkMode
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: const Border(top: BorderSide(color: AppColors.slate200)),
                ),
                child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.spaceBetween, children: [
                  TextButton(
                    onPressed: _bulkBusy
                        ? null
                        : () => setState(() {
                              final allLoaded = _loadedTasks.map((t) => '${t['id']}').toSet();
                              if (_selectedIds.length >= allLoaded.length && allLoaded.isNotEmpty) {
                                _selectedIds.clear();
                              } else {
                                _selectedIds.addAll(allLoaded);
                              }
                            }),
                    child: Text(_selectedIds.isEmpty ? 'Select all' : 'Clear (${_selectedIds.length})'),
                  ),
                  Wrap(spacing: 8, children: [
                    if (_access.canApprove)
                      FilledButton.tonal(
                        style: inlineFilledStyle(),
                        onPressed: _selectedIds.isEmpty || _bulkBusy ? null : () => _runBulkAction('Approved'),
                        child: const Text('Approve'),
                      ),
                    if (_access.canComplete)
                      FilledButton.tonal(
                        style: inlineFilledStyle(),
                        onPressed: _selectedIds.isEmpty || _bulkBusy ? null : () => _runBulkAction('Completed'),
                        child: const Text('Complete'),
                      ),
                    if (_access.canDeletePerm)
                      FilledButton(
                        style: inlineFilledStyle(backgroundColor: AppColors.danger),
                        onPressed: _selectedIds.isEmpty || _bulkBusy ? null : () => _runBulkAction('delete'),
                        child: const Text('Delete'),
                      ),
                  ]),
                ]),
              ),
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tab|${_dates.toQuery()}|$_filters|$_sortBy|$_sortDesc|$_reloadTick',
        searchHint: 'Search task no, company, serial, machine…',
        liveEntities: const {'technical_task', 'technical_tasks'},
        emptyTitle: 'No tasks here',
        header: Column(children: [
          StageTabs(
            tabs: [
              for (final t in _visible)
                StageTab(key: t.$1, label: t.$2, count: _counts[t.$1] == null ? null : toInt(_counts[t.$1])),
            ],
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
                if (_sortBy != 'created_at' || !_sortDesc) ...[
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: Icon(_sortDesc ? Icons.arrow_downward : Icons.arrow_upward, size: 15),
                    label: Text(_sortFields.firstWhere((e) => e.$1 == _sortBy, orElse: () => _sortFields.first).$2),
                    onPressed: _openSortMenu,
                  ),
                ],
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
            query: {'search': search, ...filterQuery},
            cancel: cancel,
          );
          if (page == 1) {
            _loadedTasks
              ..clear()
              ..addAll(res.items);
          } else {
            _loadedTasks.addAll(res.items);
          }
          return res;
        },
        itemBuilder: (context, t) {
          final id = '${t['id']}';
          final status = normalizeTaskStatus(t['status']);
          final selected = _selectedIds.contains(id);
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
            title: '${Fmt.text(t['task_number'])} · ${Fmt.text(t['company_name'])}',
            trailing: StatusChip(status, label: status == 'Cancel' ? 'Cancelled' : status),
            lines: [
              MetaLine(
                Icons.precision_manufacturing_outlined,
                [t['machine_model'], if (t['serial_number'] != null) 'S/N ${t['serial_number']}'].where((e) => e != null && '$e'.isNotEmpty).join('  ·  '),
              ),
              MetaLine(
                Icons.location_on_outlined,
                [t['city'], t['task_type'], t['call_type']].where((e) => e != null && '$e'.isNotEmpty).join('  ·  '),
              ),
              if (t['task_allotted_to'] != null)
                MetaLine(
                  Icons.engineering_outlined,
                  '${t['task_allotted_to']}${t['scheduled_visit_date'] != null ? '  ·  visit ${Fmt.date(t['scheduled_visit_date'])}' : ''}',
                ),
            ],
            footer: Wrap(spacing: 6, runSpacing: 4, children: [
              if (t['priority'] != null) StatusChip(t['priority'] == 'A' ? 'pending' : 'neutral', label: 'Priority ${t['priority']}'),
              if (t['service_type'] != null)
                StatusChip(
                  'neutral',
                  label: '${t['service_type']}${Fmt.num_(t['service_charge']) != null && Fmt.num_(t['service_charge'])! > 0 ? ' ${Fmt.money(t['service_charge'], whole: true)}' : ''}',
                ),
              if (t['payment_status'] != null) StatusChip(t['payment_status'], label: 'Payment ${t['payment_status']}'),
              Text(Fmt.date(t['task_created_date'] ?? t['created_at']), style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            ]),
            onTap: _bulkMode
                ? () => setState(() {
                      if (selected) {
                        _selectedIds.remove(id);
                      } else {
                        _selectedIds.add(id);
                      }
                    })
                : () => _openTask(id, '${t['task_number'] ?? id}'),
          );
        },
      ),
    );
  }
}

class _TechnicalFilterSheet extends StatefulWidget {
  const _TechnicalFilterSheet({
    required this.current,
    required this.showStatusFilter,
    required this.taskTypes,
    required this.callTypes,
    required this.cities,
    required this.technicians,
  });

  final Map<String, String> current;
  final bool showStatusFilter;
  final List<String> taskTypes;
  final List<String> callTypes;
  final List<String> cities;
  final List<String> technicians;

  @override
  State<_TechnicalFilterSheet> createState() => _TechnicalFilterSheetState();
}

class _TechnicalFilterSheetState extends State<_TechnicalFilterSheet> {
  late final Map<String, String> _values = Map<String, String>.from(widget.current);
  late final TextEditingController _serialCtrl = TextEditingController(text: _values['serial_number'] ?? '');

  @override
  void dispose() {
    _serialCtrl.dispose();
    super.dispose();
  }

  Widget _dd(String key, String label, Map<String, String> opts) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DropdownButtonFormField<String>(
        value: opts.containsKey(_values[key]) ? _values[key] : '',
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          const DropdownMenuItem(value: '', child: Text('All')),
          for (final e in opts.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => setState(() => _values[key] = v ?? ''),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final taskTypeOpts = {for (final x in widget.taskTypes) x: x};
    final callTypeOpts = {for (final x in widget.callTypes) x: x};
    final cityOpts = {
      for (final x in {...widget.cities, if ((_values['city'] ?? '').isNotEmpty) _values['city']!, if ((_values['third_party_city'] ?? '').isNotEmpty) _values['third_party_city']!})
        x: x,
    };
    final techOpts = {
      for (final x in {...widget.technicians, if ((_values['task_allotted_to'] ?? '').isNotEmpty) _values['task_allotted_to']!}) x: x,
    };

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Filters', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (widget.showStatusFilter)
              _dd('status', 'Status', const {'Pending': 'Pending', 'Approved': 'Approved', 'Completed': 'Completed', 'Cancel': 'Cancelled'}),
            if (taskTypeOpts.isNotEmpty) _dd('task_type', 'Task type', taskTypeOpts),
            if (callTypeOpts.isNotEmpty) _dd('call_type', 'Call type', callTypeOpts),
            _dd('priority', 'Priority', const {'A': 'A', 'B': 'B'}),
            _dd('service_type', 'Service type', const {'Chargeable': 'Chargeable', 'Free': 'Free'}),
            _dd('payment_collected', 'Payment collected', const {'yes': 'Yes (Collected)', 'pending': 'Pending'}),
            if (techOpts.isNotEmpty) _dd('task_allotted_to', 'Technician (Allotted to)', techOpts),
            if (cityOpts.isNotEmpty) _dd('city', 'City', cityOpts),
            if (cityOpts.isNotEmpty) _dd('third_party_city', 'Third-party city', cityOpts),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _serialCtrl,
                decoration: const InputDecoration(labelText: 'Serial number', isDense: true),
              ),
            ),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, <String, String>{}),
                  child: const Text('Clear all'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    final s = _serialCtrl.text.trim();
                    if (s.isNotEmpty) {
                      _values['serial_number'] = s;
                    } else {
                      _values.remove('serial_number');
                    }
                    Navigator.pop(context, Map<String, String>.from(_values)..removeWhere((_, v) => v.trim().isEmpty));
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

  String _callSearch = '';
  bool _showSystemCallLogs = false;
  int _logTab = 0; // 0 = Call Logs, 1 = Task Log

  Future<_TaskBundle> _load() async {
    final api = widget.ctx.api;
    final task = Map<String, dynamic>.from(await api.get('/technical-tasks/${widget.id}') as Map);
    List<Map<String, dynamic>> calls = const [], logs = const [];
    if (_access.canViewLogs) {
      final tid = '${task['id'] ?? widget.id}';
      try {
        calls = _rows(await api.get('/technical-tasks/$tid/call-logs'));
        logs = _rows(await api.get('/technical-tasks/$tid/task-logs'));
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

  Future<void> _deleteTask(Map<String, dynamic> task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete technical task'),
        content: Text('Delete task ${Fmt.text(task['task_number'])} for ${Fmt.text(task['company_name'])}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.ctx.api.delete('/technical-tasks/${task['id']}');
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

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
            final next = _access.nextStatuses(status, task: t);
            final canEdit = _access.canEditTask(t);
            final canDelete = _access.canDeleteTask(t);
            final canPay = _access.canRecordPayment &&
                isChargeableTask(t) &&
                '${t['payment_status'] ?? ''}'.toLowerCase() != 'paid';

            final q = _callSearch.trim().toLowerCase();
            final visibleCalls = b.calls.where((c) {
              if (!_showSystemCallLogs && isSystemWorkflowCallType(c['call_type'])) return false;
              if (q.isEmpty) return true;
              final hay = '${c['remarks'] ?? ''} ${c['call_type'] ?? ''} ${c['created_by'] ?? ''} ${c['call_date'] ?? ''}'.toLowerCase();
              return hay.contains(q);
            }).toList();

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
                    if ('${t['task_description'] ?? ''}'.trim().isNotEmpty)
                      Padding(padding: const EdgeInsets.only(top: 8), child: Text('${t['task_description']}')),
                    const Divider(height: 22),
                    if ([t['contact_person_name'], t['contact_designation']].any((e) => e != null && '$e'.trim().isNotEmpty))
                      Text([t['contact_person_name'], t['contact_designation']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' · '), style: const TextStyle(fontWeight: FontWeight.w600)),
                    PhoneActions(phone: t['contact_phone']),
                    if (hasThirdPartyDetails(t)) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Third-party site: ${[
                          if ('${t['third_party'] ?? ''}'.trim().isNotEmpty && '${t['third_party']}'.toLowerCase() != 'yes') t['third_party'],
                          t['third_party_city'],
                          t['third_party_contact_name'],
                        ].where((e) => e != null && '$e'.trim().isNotEmpty).join(' · ')}',
                        style: const TextStyle(fontSize: 13.5, color: AppColors.slate700),
                      ),
                      PhoneActions(phone: t['third_party_contact_phone']),
                    ],
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              if (next.isNotEmpty || _access.canAddCallLog || canEdit || canDelete || canPay)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (canEdit)
                      FilledButton.tonalIcon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed: () async {
                          final ok = await Navigator.of(context).push<bool>(
                            MaterialPageRoute(builder: (_) => TechnicalTaskFormScreen(ctx: widget.ctx, existing: t)),
                          );
                          if (ok == true) _refresh();
                        },
                      ),
                    for (final s in next)
                      FilledButton.tonalIcon(
                        style: inlineFilledStyle(),
                        icon: Icon(_statusIcon(s, status)),
                        label: Text(_statusLabel(s, status)),
                        onPressed: () => _changeStatus(t, status, s),
                      ),
                    if (canPay)
                      FilledButton.icon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('Record payment'),
                        onPressed: () async {
                          final ok = await showRecordPaymentSheet(context, ctx: widget.ctx, task: t);
                          if (ok) _refresh();
                        },
                      ),
                    if (_access.canAddCallLog)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(),
                        icon: const Icon(Icons.add_call),
                        label: const Text('Add call log'),
                        onPressed: () => _addCallLog('${t['id'] ?? widget.id}'),
                      ),
                    if (canDelete)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(foregroundColor: AppColors.danger),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                        onPressed: () => _deleteTask(t),
                      ),
                  ]),
                ),
              DetailSection(title: 'Task', rows: [
                ('Task no', Fmt.text(t['task_number'])),
                ('Created', '${Fmt.date(t['task_created_date'] ?? t['created_at'])}${t['created_by_name'] != null ? ' by ${t['created_by_name']}' : ''}'),
                ('Task type', Fmt.text(t['task_type'])),
                ('Call type', Fmt.text(t['call_type'])),
                ('Priority', Fmt.text(t['priority'])),
                ('City', Fmt.text(t['city'])),
                if (hasThirdPartyDetails(t)) ...[
                  ('Third-party site', Fmt.text(t['third_party'])),
                  ('Third-party city', Fmt.text(t['third_party_city'])),
                ],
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
              if (t['payment_screenshot'] != null && '${t['payment_screenshot']}'.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => openFileUrl(widget.ctx.target.apiBase, '${t['payment_screenshot']}'),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(children: [
                          Icon(
                            RegExp(r'\.pdf($|\?)', caseSensitive: false).hasMatch('${t['payment_screenshot']}')
                                ? Icons.picture_as_pdf_outlined
                                : Icons.receipt_long_outlined,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(child: Text('Payment receipt / screenshot', style: TextStyle(fontWeight: FontWeight.w600))),
                          const Icon(Icons.open_in_new, size: 18, color: AppColors.slate500),
                        ]),
                      ),
                    ),
                  ),
                ),
              if (_access.canViewLogs) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, label: Text('Call logs (${visibleCalls.length})')),
                      ButtonSegment(value: 1, label: Text('Task log (${b.logs.length})')),
                    ],
                    selected: {_logTab},
                    onSelectionChanged: (s) => setState(() => _logTab = s.first),
                  ),
                ),
                if (_logTab == 0)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Expanded(
                            child: TextField(
                              decoration: const InputDecoration(hintText: 'Search call logs…', prefixIcon: Icon(Icons.search), isDense: true),
                              onChanged: (v) => setState(() => _callSearch = v),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilterChip(
                            label: const Text('System'),
                            selected: _showSystemCallLogs,
                            onSelected: (v) => setState(() => _showSystemCallLogs = v),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        if (visibleCalls.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text('No matching call logs', style: TextStyle(color: AppColors.slate500)),
                          )
                        else
                          for (final c in visibleCalls)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.call_outlined),
                              title: Text('${c['remarks'] ?? ''}'),
                              subtitle: Text('${Fmt.dateTime(c['created_at'] ?? c['call_date'])} · ${c['call_type'] ?? ''} · ${c['created_by'] ?? ''}'),
                            ),
                      ]),
                    ),
                  )
                else
                  _logCard('Task log', [
                    for (final l in b.logs)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.circle, size: 10, color: statusColor(normalizeTaskStatus(l['status']))),
                        title: Text('${l['title'] ?? ''}'),
                        subtitle: Text('${Fmt.dateTime(l['created_at'])} · ${l['updated_by'] ?? ''}'),
                        trailing: StatusChip(normalizeTaskStatus(l['status'])),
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
              if (children.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text(noDataText, style: TextStyle(color: AppColors.slate500))),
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
    final payload = await showTechnicalStatusSheet(
      context,
      ctx: widget.ctx,
      task: task,
      target: target,
      title: _statusLabel(target, current),
    );
    if (payload == null || !mounted) return;
    try {
      final tid = '${task['id'] ?? widget.id}';
      final path = current == 'Cancel' ? '/technical-tasks/$tid/reopen' : '/technical-tasks/$tid/status';
      if (current == 'Cancel') {
        await widget.ctx.api.post(path, body: payload);
      } else {
        await widget.ctx.api.patch(path, body: payload);
      }
      _refresh();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _addCallLog(String tid) async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CallLogSheet(ctx: widget.ctx),
    );
    if (body == null || !mounted) return;
    try {
      await widget.ctx.api.post('/technical-tasks/$tid/call-logs', body: body);
      _refresh();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

class _TaskBundle {
  const _TaskBundle(this.task, this.calls, this.logs);
  final Map<String, dynamic> task;
  final List<Map<String, dynamic>> calls;
  final List<Map<String, dynamic>> logs;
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
  List<String> _types = const ['Telecall', 'Physical Visit'];
  String _type = 'Telecall';
  String? _error;

  @override
  void initState() {
    super.initState();
    fetchLookup(widget.ctx, '/masters/call-types/lookup').then((rows) {
      final v = rows.map(lookupLabel).where((s) => s.isNotEmpty).toList();
      if (mounted && v.isNotEmpty) {
        final merged = {'Telecall', 'Physical Visit', ...v}.toList();
        setState(() {
          _types = merged;
          if (!merged.contains(_type)) _type = merged.first;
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
                    final d = await showDatePicker(
                      context: context,
                      firstDate: now.subtract(const Duration(days: 365)),
                      lastDate: now,
                      initialDate: _date,
                    );
                    if (d != null) setState(() => _date = d);
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _types.contains(_type) ? _type : _types.first,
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
