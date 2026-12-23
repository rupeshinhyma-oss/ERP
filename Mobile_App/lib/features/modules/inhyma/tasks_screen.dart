import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/task_form.dart';
import 'task_detail_screen.dart';
import 'tasks_helpers.dart';
import 'tasks_recurring.dart';
import 'tasks_views.dart';

export 'task_detail_screen.dart' show TaskDetailScreen;
export 'tasks_helpers.dart' show taskStatusLabel, taskStatuses;

/// Inhyma › Task › Tasks — complete mobile-first parity with web TasksPage:
/// Views (My, Department, All visible, Backlog, Kanban, Calendar, Timeline/Gantt, Recurring),
/// Quick presets & Saved Filters, Multi-select Bulk Actions, Workload & Capacity, Sprints & Templates,
/// and deep-linked TaskDetailScreen.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, required this.ctx, this.initialTaskId});
  final ErpContext ctx;
  final String? initialTaskId;
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  String _mode = 'my'; // my | department | all | backlog | kanban | calendar | gantt | recurring
  String _status = '';
  String _quick = 'all'; // all | overdue | due_today | due_this_week | previously_assigned
  String? _departmentId;
  Map<String, String> _filters = {};
  int _tick = 0;

  // Bulk select state
  bool _bulkMode = false;
  final Set<String> _selectedIds = {};

  // Non-paged board/calendar/gantt dataset
  List<Map<String, dynamic>> _boardTasks = const [];
  bool _boardLoading = false;
  String? _boardError;

  // Filter metadata
  List<Map<String, dynamic>> _departments = const [];
  List<Map<String, dynamic>> _assignees = const [];
  List<Map<String, dynamic>> _labels = const [];
  List<Map<String, dynamic>> _sprints = const [];
  List<Map<String, dynamic>> _savedFilters = const [];

  final _recurringKey = GlobalKey<TasksRecurringTabState>();
  bool _openedInitial = false;

  bool get _canSeeAll => widget.ctx.isSuperAdmin || widget.ctx.canAny(['task.all_view', 'task.manage']);
  bool get _isDeptManager => widget.ctx.profile?.roles.any((r) => r.toLowerCase() == 'department_manager') ?? false;
  bool get _canSeeDept => _isDeptManager || _canSeeAll || widget.ctx.can('task.department_view');
  bool get _canDelete => widget.ctx.isSuperAdmin || widget.ctx.canAny(['task.delete', 'task.manage']);

  bool get _canCreate {
    final c = widget.ctx;
    final raw = c.profile?.permissions ?? const <String>[];
    if (c.isSuperAdmin || c.can('task.manage')) return true;
    if (raw.contains('deny:task.create') || raw.contains('block:task.create')) return false;
    final readOnly = !_isDeptManager && c.canAny(['task.all_view', 'task.department_view']) && !c.can('task.create');
    return c.profile != null && !readOnly;
  }

  @override
  void initState() {
    super.initState();
    _loadMetadata();
    if (widget.initialTaskId != null && widget.initialTaskId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_openedInitial && mounted) {
          _openedInitial = true;
          _openTask(widget.initialTaskId!);
        }
      });
    }
  }

  Future<void> _loadMetadata() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/tasks/departments'),
      fetchLookup(widget.ctx, '/tasks/assignees'),
      fetchLookup(widget.ctx, '/tasks/labels'),
      fetchLookup(widget.ctx, '/tasks/sprints'),
      fetchLookup(widget.ctx, '/tasks/saved-filters'),
    ]);
    if (!mounted) return;
    setState(() {
      _departments = res[0];
      _assignees = res[1];
      _labels = res[2];
      _sprints = res[3];
      _savedFilters = res[4];
      if (_departments.isNotEmpty && _departmentId == null) _departmentId = '${_departments.first['id']}';
    });
  }

  bool get _isBoardMode => _mode == 'kanban' || _mode == 'calendar' || _mode == 'gantt';

  Map<String, dynamic> _buildQuery() {
    final view = switch (_mode) {
      'all' => _canSeeAll ? 'all' : 'my',
      'department' => _canSeeDept ? 'department' : 'my',
      'kanban' => 'kanban',
      'calendar' => 'calendar',
      'gantt' => _canSeeAll ? 'all' : (_canSeeDept ? 'department' : 'my'),
      'backlog' => _canSeeAll ? 'all' : (_canSeeDept ? 'department' : 'my'),
      _ => 'my',
    };
    final q = <String, dynamic>{
      'view': view,
      if (_status.isNotEmpty && !_isBoardMode) 'status': _status,
      if (_mode == 'department' && _departmentId != null) 'department_id': _departmentId,
      if (_mode == 'backlog') 'is_backlog': true,
      ..._filters,
    };
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_quick == 'overdue') {
      q['due_date_to'] = Fmt.apiDate(today.subtract(const Duration(days: 1)));
    } else if (_quick == 'due_today') {
      q['due_date_from'] = Fmt.apiDate(today);
      q['due_date_to'] = Fmt.apiDate(today);
    } else if (_quick == 'due_this_week') {
      q['due_date_from'] = Fmt.apiDate(today);
      q['due_date_to'] = Fmt.apiDate(today.add(const Duration(days: 7)));
    }
    return q;
  }

  List<Map<String, dynamic>> _applyQuickClientFilter(List<Map<String, dynamic>> rows) {
    if (_quick == 'overdue') return rows.where(isTaskOverdue).toList();
    if (_quick == 'previously_assigned') return rows.where((r) => r['is_previously_assigned'] == true).toList();
    return rows;
  }

  Future<void> _loadBoard() async {
    setState(() {
      _boardLoading = true;
      _boardError = null;
    });
    try {
      final d = await widget.ctx.api.get('/tasks', query: {..._buildQuery(), 'page': 1, 'page_size': 200});
      if (!mounted) return;
      final raw = d is Map ? (d['items'] as List? ?? const []) : const [];
      setState(() {
        _boardTasks = _applyQuickClientFilter(raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
        _boardLoading = false;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() { _boardError = e.message; _boardLoading = false; });
    }
  }

  void _reloadActive() {
    setState(() => _tick++);
    if (_isBoardMode) _loadBoard();
    if (_mode == 'recurring') _recurringKey.currentState?.reload();
  }

  Future<void> _openTask(String id) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TaskDetailScreen(ctx: widget.ctx, id: id)));
    if (changed == true && mounted) _reloadActive();
  }

  Future<void> _openFilters() async {
    final fields = <FilterField>[
      const FilterField(key: 'priority', label: 'Priority', options: {'CRITICAL': 'Critical', 'HIGH': 'High', 'MEDIUM': 'Medium', 'LOW': 'Low'}),
      const FilterField(key: 'issue_type', label: 'Issue type', options: {'TASK': 'Task', 'BUG': 'Bug', 'IMPROVEMENT': 'Improvement', 'STORY': 'Story', 'EPIC': 'Epic', 'APPROVAL': 'Approval'}),
      if (_departments.isNotEmpty) FilterField(key: 'department_id', label: 'Department', options: {for (final d in _departments) '${d['id']}': '${d['name']}'}),
      if (_assignees.isNotEmpty) FilterField(key: 'assignee_id', label: 'Assignee', options: {for (final a in _assignees) '${a['id']}': taskUserName(a)}),
      if (_labels.isNotEmpty) FilterField(key: 'label_id', label: 'Label', options: {for (final l in _labels) '${l['id']}': '${l['name']}'}),
      if (_sprints.isNotEmpty) FilterField(key: 'sprint_id', label: 'Sprint', options: {for (final s in _sprints) '${s['id']}': '${s['name']}'}),
      const FilterField(key: 'approval_status', label: 'Approval status', options: {'PENDING': 'Pending', 'APPROVED': 'Approved', 'REJECTED': 'Rejected', 'NOT_REQUIRED': 'Not required'}),
    ];
    final next = await showFilterSheet(context, current: _filters, fields: fields);
    if (next != null && mounted) {
      setState(() => _filters = next);
      if (_isBoardMode) _loadBoard();
    }
  }

  Future<void> _openSavedFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: Text('Saved filters', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              TextButton.icon(
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('Save current'),
                onPressed: () async {
                  Navigator.pop(c);
                  await _saveCurrentFilter();
                },
              ),
            ]),
            if (_savedFilters.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Center(child: Text('No saved filters yet.', style: TextStyle(color: AppColors.slate500))))
            else
              for (final f in _savedFilters)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bookmark_outline),
                  title: Text('${f['name']}'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                    onPressed: () async {
                      await widget.ctx.api.delete('/tasks/saved-filters/${f['id']}');
                      await _loadMetadata();
                      if (c.mounted) Navigator.pop(c);
                    },
                  ),
                  onTap: () {
                    final cfg = f['filter_config'] is Map ? Map<String, dynamic>.from(f['filter_config'] as Map) : const <String, dynamic>{};
                    setState(() {
                      _status = '${cfg['status'] ?? ''}';
                      _quick = '${cfg['quick'] ?? 'all'}';
                      _filters = {
                        for (final k in const ['priority', 'issue_type', 'department_id', 'assignee_id', 'label_id', 'sprint_id', 'approval_status'])
                          if (cfg[k] != null && '${cfg[k]}'.isNotEmpty) k: '${cfg[k]}',
                      };
                    });
                    Navigator.pop(c);
                    if (_isBoardMode) _loadBoard();
                  },
                ),
          ]),
        ),
      ),
    );
  }

  Future<void> _saveCurrentFilter() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Save filter preset'),
        content: TextField(controller: ctrl, autofocus: true, decoration: const InputDecoration(labelText: 'Preset name *')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, ctrl.text.trim().isNotEmpty), child: const Text('Save')),
        ],
      ),
    );
    final name = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/tasks/saved-filters', body: {
        'name': name,
        'filter_config': {'status': _status, 'quick': _quick, ..._filters},
      });
      await _loadMetadata();
      if (mounted) showSnack(context, 'Filter preset saved.');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _runBulkAction(String action) async {
    dynamic value;
    if (action == 'STATUS') {
      value = await showDialog<String>(
        context: context,
        builder: (d) => SimpleDialog(
          title: const Text('Set status'),
          children: [for (final s in taskStatuses.skip(1)) SimpleDialogOption(onPressed: () => Navigator.pop(d, s.$1), child: Text(s.$2))],
        ),
      );
      if (value == null) return;
    } else if (action == 'PRIORITY') {
      value = await showDialog<String>(
        context: context,
        builder: (d) => SimpleDialog(
          title: const Text('Set priority'),
          children: [for (final p in taskPriorities) SimpleDialogOption(onPressed: () => Navigator.pop(d, p.$1), child: Text(p.$2))],
        ),
      );
      if (value == null) return;
    } else if (action == 'ASSIGN') {
      final u = await showSearchPicker(context, title: 'Assign user', rows: _assignees, labelOf: taskUserName);
      if (u == null) return;
      value = taskUserId(u);
    } else if (action == 'SET_SPRINT') {
      final sp = await showSearchPicker(context, title: 'Move to sprint', rows: _sprints);
      if (sp == null) return;
      value = '${sp['id']}';
    } else if (action == 'ADD_LABEL') {
      final lbl = await showSearchPicker(context, title: 'Add label', rows: _labels);
      if (lbl == null) return;
      value = '${lbl['id']}';
    } else if (action == 'DELETE') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Delete ${_selectedIds.length} task(s)?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      final res = await widget.ctx.api.post('/tasks/bulk-action', body: {
        'task_ids': _selectedIds.toList(),
        'action': action,
        if (value != null) 'value': value,
      });
      if (mounted) {
        showSnack(context, res is Map ? '${res['message'] ?? 'Updated.'}' : 'Bulk action applied.');
        setState(() {
          _bulkMode = false;
          _selectedIds.clear();
          _tick++;
        });
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scopeModes = <(String, String)>[
      ('my', 'My Tasks'),
      if (_canSeeDept) ('department', 'Department'),
      if (_canSeeAll) ('all', 'All Visible'),
      ('backlog', 'Backlog'),
      ('kanban', 'Board'),
      ('calendar', 'Calendar'),
      ('gantt', 'Timeline'),
      ('recurring', 'Recurring'),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(_bulkMode ? '${_selectedIds.length} selected' : 'Tasks'),
        actions: [
          if (_bulkMode)
            IconButton(
              tooltip: 'Cancel selection',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                _bulkMode = false;
                _selectedIds.clear();
              }),
            )
          else ...[
            if (_mode != 'recurring') FilterButton(count: _filters.length, onPressed: _openFilters),
            IconButton(tooltip: 'Saved filters', icon: const Icon(Icons.bookmark_outline), onPressed: _openSavedFilters),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'bulk') setState(() { _bulkMode = true; _selectedIds.clear(); });
                if (v == 'workload') Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskWorkloadScreen(ctx: widget.ctx)));
                if (v == 'sprints') {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskSprintsSheet(ctx: widget.ctx, canManage: _canCreate)));
                  _loadMetadata();
                }
                if (v == 'templates') {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskTemplatesSheet(ctx: widget.ctx, canManage: _canCreate)));
                  _loadMetadata();
                }
                if (v == 'deadlines') {
                  final d = await widget.ctx.api.post('/tasks/check-deadlines', body: const {});
                  if (context.mounted) showSnack(context, 'Checked deadlines (${d is Map ? toInt(d['notifications_sent']) : 0} notified).');
                }
                if (v == 'holds') {
                  final d = await widget.ctx.api.post('/tasks/check-holds', body: const {});
                  if (context.mounted) showSnack(context, 'Checked expired holds (${d is Map ? toInt(d['expired_holds_checked']) : 0}).');
                }
              },
              itemBuilder: (_) => [
                if (!_isBoardMode && _mode != 'recurring' && _canCreate) const PopupMenuItem(value: 'bulk', child: Text('Select multiple (Bulk actions)')),
                const PopupMenuItem(value: 'workload', child: Text('Team Workload & Capacity')),
                const PopupMenuItem(value: 'sprints', child: Text('Sprints')),
                const PopupMenuItem(value: 'templates', child: Text('Task Templates')),
                const PopupMenuItem(value: 'deadlines', child: Text('Check approaching deadlines')),
                const PopupMenuItem(value: 'holds', child: Text('Check expired holds')),
              ],
            ),
          ],
        ],
      ),
      bottomNavigationBar: _bulkMode && _selectedIds.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _runBulkAction('STATUS'), child: const Text('Status')),
                    const SizedBox(width: 6),
                    FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _runBulkAction('PRIORITY'), child: const Text('Priority')),
                    const SizedBox(width: 6),
                    FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _runBulkAction('ASSIGN'), child: const Text('Assign')),
                    const SizedBox(width: 6),
                    if (_sprints.isNotEmpty) ...[FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _runBulkAction('SET_SPRINT'), child: const Text('Sprint')), const SizedBox(width: 6)],
                    if (_labels.isNotEmpty) ...[FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _runBulkAction('ADD_LABEL'), child: const Text('Label')), const SizedBox(width: 6)],
                    if (_canDelete) FilledButton.tonal(style: inlineFilledStyle(foregroundColor: AppColors.danger), onPressed: () => _runBulkAction('DELETE'), child: const Text('Delete')),
                  ]),
                ),
              ),
            )
          : null,
      floatingActionButton: _bulkMode || !_canCreate
          ? null
          : (_mode == 'recurring'
              ? FloatingActionButton.extended(onPressed: () => _recurringKey.currentState?.openNewSchedule(), icon: const Icon(Icons.repeat), label: const Text('New schedule'))
              : FloatingActionButton.extended(
                  icon: const Icon(Icons.add_task),
                  label: const Text('New task'),
                  onPressed: () async {
                    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TaskFormScreen(ctx: widget.ctx)));
                    if (ok == true && mounted) _reloadActive();
                  },
                )),
      body: Column(children: [
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            children: [
              for (final m in scopeModes)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(m.$2, style: const TextStyle(fontSize: 12.5)),
                    selected: _mode == m.$1,
                    onSelected: (_) {
                      setState(() {
                        _mode = m.$1;
                        _bulkMode = false;
                        _selectedIds.clear();
                      });
                      if (_isBoardMode) _loadBoard();
                    },
                  ),
                ),
            ],
          ),
        ),
        if (_mode == 'department' && _departments.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: DropdownButtonFormField<String>(
              value: _departmentId,
              isDense: true,
              decoration: const InputDecoration(labelText: 'Department', isDense: true),
              items: [for (final d in _departments) DropdownMenuItem(value: '${d['id']}', child: Text('${d['name']}'))],
              onChanged: (v) => setState(() {
                _departmentId = v;
                _tick++;
              }),
            ),
          ),
        if (_mode != 'recurring')
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final q in const [
                  ('all', 'All dates'),
                  ('overdue', 'Overdue'),
                  ('due_today', 'Due today'),
                  ('due_this_week', 'Next 7 days'),
                  ('previously_assigned', 'Previously mine'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(q.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: _quick == q.$1,
                      onSelected: (_) {
                        setState(() => _quick = q.$1);
                        if (_isBoardMode) _loadBoard();
                      },
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: switch (_mode) {
            'recurring' => TasksRecurringTab(key: _recurringKey, ctx: widget.ctx, canCreateSchedule: _canCreate, canDelete: _canDelete, onOpenTask: _openTask),
            'kanban' => TasksKanbanView(ctx: widget.ctx, tasks: _boardTasks, loading: _boardLoading, error: _boardError, onReload: _loadBoard, onOpenTask: _openTask),
            'calendar' => TasksCalendarView(ctx: widget.ctx, tasks: _boardTasks, canCreate: _canCreate, onReload: _loadBoard, onOpenTask: _openTask),
            'gantt' => TasksTimelineView(tasks: _boardTasks, onOpenTask: _openTask),
            _ => PagedList<Map<String, dynamic>>(
                filterKey: '$_mode|$_status|$_quick|$_departmentId|$_filters|$_tick',
                searchHint: 'Search tasks…',
                liveEntities: const {'task', 'tasks'},
                emptyTitle: 'No tasks',
                header: StageTabs(tabs: [for (final s in taskStatuses) StageTab(key: s.$1, label: s.$2)], selected: _status, onSelect: (k) => setState(() => _status = k)),
                loader: (page, search, cancel) async {
                  const size = 25;
                  final d = await widget.ctx.api.get('/tasks', query: {..._buildQuery(), 'page': page, 'page_size': size, 'search': search}, cancel: cancel) as Map;
                  final raw = (d['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                  return pageOf(_applyQuickClientFilter(raw), page: page, pageSize: size, total: toInt(d['total']));
                },
                itemBuilder: (context, t) {
                  final id = '${t['id']}';
                  final selected = _selectedIds.contains(id);
                  final assignees = (t['assignees'] is List ? t['assignees'] as List : const []).map(taskUserName).where((e) => e.isNotEmpty).join(', ');
                  final due = Fmt.parseDate(t['due_date']);
                  final overdue = isTaskOverdue(t);
                  return RecordCard(
                    title: Fmt.text(t['title']),
                    trailing: _bulkMode
                        ? Checkbox(
                            value: selected,
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                _selectedIds.add(id);
                              } else {
                                _selectedIds.remove(id);
                              }
                            }),
                          )
                        : StatusChip(taskStatusChipKind('${t['status']}'), label: taskStatusLabel('${t['status']}')),
                    lines: [
                      if (t['department_name'] != null) MetaLine(Icons.business_outlined, '${t['department_name']}'),
                      if (assignees.isNotEmpty) MetaLine(Icons.people_outline, assignees),
                      if (due != null) MetaLine(Icons.event_outlined, 'Due ${Fmt.date(t['due_date'])}${overdue ? '  ·  overdue' : ''}', color: overdue ? AppColors.danger : null),
                      if (toInt(t['subtask_total']) > 0) MetaLine(Icons.checklist, '${toInt(t['subtask_completed'])}/${toInt(t['subtask_total'])} subtasks'),
                    ],
                    footer: Wrap(spacing: 6, runSpacing: 4, children: [
                      if (t['priority'] != null) StatusChip(t['priority'] == 'CRITICAL' || t['priority'] == 'HIGH' ? 'cancel' : 'neutral', label: Fmt.label('${t['priority']}'.toLowerCase())),
                      if (t['issue_type'] != null) StatusChip('neutral', label: Fmt.label('${t['issue_type']}')),
                      if (toInt(t['escalation_count']) > 0) StatusChip('pending', label: '${toInt(t['escalation_count'])} escalated'),
                    ]),
                    onTap: _bulkMode
                        ? () => setState(() => selected ? _selectedIds.remove(id) : _selectedIds.add(id))
                        : () => _openTask(id),
                  );
                },
              ),
          },
        ),
      ]),
    );
  }
}
