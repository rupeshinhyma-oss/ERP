import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/task_form.dart';

const taskStatuses = <(String, String)>[
  ('', 'All'),
  ('TODO', 'To do'),
  ('IN_PROGRESS', 'In progress'),
  ('REVIEW', 'Review'),
  ('ON_HOLD', 'On hold'),
  ('PENDING_APPROVAL', 'Pending approval'),
  ('DONE', 'Done'),
];

String taskStatusLabel(String? s) => taskStatuses.firstWhere((t) => t.$1 == s, orElse: () => (s ?? '', Fmt.label(s))).$2;

/// Inhyma › Task › Tasks — "My / All" views (server-side visibility rules), status tabs, priority filter,
/// detail with assignees, subtasks (tick off), comments (add) and status changes.
/// Endpoints: GET /tasks, GET /tasks/{id}, PATCH /tasks/{id}, POST /tasks/{id}/comment, PATCH /tasks/subtasks/{id}.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  String _view = 'my';
  String _status = '';
  Map<String, String> _filters = {};
  int _tick = 0;

  bool get _canSeeAll => widget.ctx.isSuperAdmin || widget.ctx.canAny(['task.all_view', 'task.department_view', 'task.manage']);

  /// Web TasksPage.canCreateTasks / backend require_task_action('task.create'): every employee may create
  /// tasks unless explicitly denied, except read-only viewers (task.all_view / task.department_view without
  /// task.create) who are not department managers. The server re-checks department leadership.
  bool get _canCreate {
    final c = widget.ctx;
    final raw = c.profile?.permissions ?? const <String>[];
    if (c.isSuperAdmin || c.can('task.manage')) return true;
    if (raw.contains('deny:task.create') || raw.contains('block:task.create')) return false;
    final deptManager = c.profile?.roles.any((r) => r.toLowerCase() == 'department_manager') ?? false;
    final readOnly = !deptManager && c.canAny(['task.all_view', 'task.department_view']) && !c.can('task.create');
    return c.profile != null && !readOnly;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tasks'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: const [
                FilterField(key: 'priority', label: 'Priority', options: {'CRITICAL': 'Critical', 'HIGH': 'High', 'MEDIUM': 'Medium', 'LOW': 'Low'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_task),
              label: const Text('New task'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TaskFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_view|$_status|$_filters|$_tick',
        searchHint: 'Search tasks…',
        liveEntities: const {'task', 'tasks'},
        emptyTitle: 'No tasks',
        header: Column(children: [
          if (_canSeeAll)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'my', label: Text('My tasks')), ButtonSegment(value: 'all', label: Text('All visible'))],
                selected: {_view},
                onSelectionChanged: (s) => setState(() => _view = s.first),
              ),
            ),
          StageTabs(tabs: [for (final s in taskStatuses) StageTab(key: s.$1, label: s.$2)], selected: _status, onSelect: (k) => setState(() => _status = k)),
        ]),
        loader: (page, search, cancel) async {
          const size = 25;
          final d = await widget.ctx.api.get('/tasks', query: {
            'view': _canSeeAll ? _view : 'my',
            'page': page,
            'page_size': size,
            'search': search,
            'status': _status,
            ..._filters,
          }, cancel: cancel) as Map;
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, t) {
          final assignees = (t['assignees'] is List ? t['assignees'] as List : const []).whereType<Map>().map((a) => a['name'] ?? a['display_name'] ?? a['full_name'] ?? a['username']).where((e) => e != null).join(', ');
          final due = Fmt.parseDate(t['due_date']);
          final overdue = due != null && t['status'] != 'DONE' && due.isBefore(DateTime.now().subtract(const Duration(days: 1)));
          return RecordCard(
            title: Fmt.text(t['title']),
            trailing: StatusChip(t['status'] == 'DONE' ? 'completed' : (t['status'] == 'ON_HOLD' ? 'pending' : 'approved'), label: taskStatusLabel(t['status'])),
            lines: [
              if (assignees.isNotEmpty) MetaLine(Icons.people_outline, assignees),
              if (due != null) MetaLine(Icons.event_outlined, 'Due ${Fmt.date(t['due_date'])}${overdue ? '  ·  overdue' : ''}', color: overdue ? AppColors.danger : null),
              if (toInt(t['subtask_total']) > 0) MetaLine(Icons.checklist, '${toInt(t['subtask_completed'])}/${toInt(t['subtask_total'])} subtasks'),
            ],
            footer: Wrap(spacing: 6, children: [
              if (t['priority'] != null) StatusChip(t['priority'] == 'CRITICAL' || t['priority'] == 'HIGH' ? 'cancel' : 'neutral', label: Fmt.label('${t['priority']}'.toLowerCase())),
              if (t['issue_type'] != null) StatusChip('neutral', label: Fmt.label('${t['issue_type']}')),
            ]),
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TaskDetailScreen(ctx: widget.ctx, id: '${t['id']}')));
              if (changed == true && mounted) setState(() => _tick++);
            },
          );
        },
      ),
    );
  }
}

class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;
  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  bool _changed = false;
  Key _key = UniqueKey();
  final _comment = TextEditingController();
  bool _sending = false;

  void _refresh() => setState(() {
        _changed = true;
        _key = UniqueKey();
      });

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _setStatus(Map<String, dynamic> t, String status) async {
    String? holdReason;
    String? notes;
    if (status == 'ON_HOLD' || status == 'DONE') {
      final c = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(status == 'ON_HOLD' ? 'Reason for hold' : 'Completion notes'),
          content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: status == 'ON_HOLD' ? 'Hold reason *' : 'Notes (optional)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(d, status != 'ON_HOLD' || c.text.trim().isNotEmpty), child: const Text('Save')),
          ],
        ),
      );
      if (ok != true) return;
      if (status == 'ON_HOLD') holdReason = c.text.trim();
      if (status == 'DONE' && c.text.trim().isNotEmpty) notes = c.text.trim();
      c.dispose();
    }
    try {
      await widget.ctx.api.patch('/tasks/${widget.id}', body: {
        'status': status,
        if (holdReason != null) 'hold_reason': holdReason,
        if (notes != null) 'completion_notes': notes,
      });
      if (mounted) showSnack(context, 'Status updated to ${taskStatusLabel(status)}.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _sendComment() async {
    final msg = _comment.text.trim();
    if (msg.isEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.ctx.api.post('/tasks/${widget.id}/comment', body: {'message': msg});
      _comment.clear();
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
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
        appBar: AppBar(title: const Text('Task')),
        body: Column(children: [
          Expanded(
            child: DetailLoader<Map<String, dynamic>>(
              key: _key,
              load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/tasks/${widget.id}') as Map),
              builder: (context, t, _) {
                final assignees = (t['assignees'] is List ? t['assignees'] as List : const []).whereType<Map>().toList();
                final subtasks = (t['subtasks'] is List ? t['subtasks'] as List : const []).whereType<Map>().toList();
                final comments = (t['comments'] is List ? t['comments'] as List : const []).whereType<Map>().toList();
                final status = '${t['status']}';
                return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(Fmt.text(t['title']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: taskStatuses.any((s) => s.$1 == status) ? status : null,
                          decoration: const InputDecoration(labelText: 'Status', isDense: true),
                          items: [for (final s in taskStatuses.skip(1)) DropdownMenuItem(value: s.$1, child: Text(s.$2))],
                          onChanged: (v) {
                            if (v != null && v != status) _setStatus(t, v);
                          },
                        ),
                        if ((t['description'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text('${t['description']}')),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DetailSection(title: 'Details', rows: [
                    ('Priority', Fmt.label('${t['priority'] ?? ''}'.toLowerCase())),
                    ('Type', Fmt.label(t['issue_type'])),
                    ('Start', Fmt.date(t['start_date'])),
                    ('Due', Fmt.date(t['due_date'])),
                    ('Created by', Fmt.text(t['creator'] is Map ? (t['creator']['name'] ?? t['creator']['display_name']) : t['creator'])),
                    ('Created', Fmt.dateTime(t['created_at'])),
                    ('Hold reason', Fmt.text(t['hold_reason'])),
                    ('Approval', Fmt.label(t['approval_status'])),
                    ('Progress', t['progress_percent'] == null ? null : '${t['progress_percent']}%'),
                    ('Assignees', assignees.map((a) => a['name'] ?? a['display_name'] ?? a['full_name'] ?? a['username']).where((e) => e != null).join(', ')),
                  ]),
                  if (subtasks.isNotEmpty)
                    Card(
                      child: Column(children: [
                        ListTile(title: Text('Subtasks (${subtasks.where((s) => s['completed'] == true).length}/${subtasks.length})', style: const TextStyle(fontWeight: FontWeight.w700))),
                        for (final s in subtasks)
                          CheckboxListTile(
                            dense: true,
                            value: s['completed'] == true,
                            title: Text(Fmt.text(s['title'])),
                            onChanged: (v) async {
                              try {
                                await widget.ctx.api.patch('/tasks/subtasks/${s['id']}', body: {'completed': v == true});
                                _refresh();
                              } on ApiException catch (e) {
                                if (context.mounted) showSnack(context, e.message, error: true);
                              }
                            },
                          ),
                      ]),
                    ),
                  const SizedBox(height: 12),
                  Text('Comments (${comments.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                  for (final c in comments)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(radius: 14, child: Icon(Icons.person, size: 16)),
                      title: Text('${c['message'] ?? ''}'),
                      subtitle: Text('${c['author_name'] ?? (c['author'] is Map ? c['author']['name'] : null) ?? c['created_by_name'] ?? ''} · ${Fmt.dateTime(c['created_at'])}'),
                    ),
                ]);
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
              child: Row(children: [
                Expanded(child: TextField(controller: _comment, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Write a comment…', isDense: true))),
                IconButton(icon: _sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send), onPressed: _sending ? null : _sendComment),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
