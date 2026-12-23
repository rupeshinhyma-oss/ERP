import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'forms/task_form.dart';
import 'tasks_helpers.dart';

const _kanbanCols = <(String, String)>[
  ('TODO', 'To Do'),
  ('IN_PROGRESS', 'In Progress'),
  ('REVIEW', 'In Review'),
  ('ON_HOLD', 'On Hold'),
  ('DONE', 'Done'),
];

// ============================================================================ Kanban Board View

class TasksKanbanView extends StatelessWidget {
  const TasksKanbanView({
    super.key,
    required this.ctx,
    required this.tasks,
    required this.loading,
    required this.error,
    required this.onReload,
    required this.onOpenTask,
  });

  final ErpContext ctx;
  final List<Map<String, dynamic>> tasks;
  final bool loading;
  final String? error;
  final Future<void> Function() onReload;
  final ValueChanged<String> onOpenTask;

  @override
  Widget build(BuildContext context) {
    if (loading && tasks.isEmpty) return const Center(child: CircularProgressIndicator());
    if (error != null && tasks.isEmpty) {
      return EmptyState(icon: Icons.error_outline, title: 'Unable to load board', message: error, action: FilledButton(onPressed: onReload, child: const Text('Retry')));
    }
    return RefreshIndicator(
      onRefresh: onReload,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
        children: [
          for (final col in _kanbanCols)
            Builder(builder: (context) {
              final items = tasks.where((t) => '${t['status']}' == col.$1).toList();
              final colColor = statusColor(taskStatusChipKind(col.$1));
              return Container(
                width: 285,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Row(children: [
                      Container(width: 9, height: 9, decoration: BoxDecoration(color: colColor, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(col.$2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                      CircleAvatar(radius: 11, backgroundColor: colColor.withValues(alpha: 0.16), child: Text('${items.length}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: colColor))),
                    ]),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: items.isEmpty
                        ? const Center(child: Text('No tasks', style: TextStyle(color: AppColors.slate500, fontSize: 12)))
                        : ListView.separated(
                            padding: const EdgeInsets.all(8),
                            itemCount: items.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, i) {
                              final t = items[i];
                              final overdue = isTaskOverdue(t);
                              final assignees = (t['assignees'] as List? ?? const []).map(taskUserName).where((s) => s.isNotEmpty).take(2).join(', ');
                              return Card(
                                margin: EdgeInsets.zero,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => onOpenTask('${t['id']}'),
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Row(children: [
                                        Expanded(child: Text(Fmt.text(t['title']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
                                        PopupMenuButton<String>(
                                          tooltip: 'Move stage',
                                          icon: const Icon(Icons.swap_horiz, size: 18),
                                          onSelected: (next) async {
                                            if (await changeTaskStatusInteractive(context, ctx, t, next)) await onReload();
                                          },
                                          itemBuilder: (_) => [
                                            for (final dest in _kanbanCols)
                                              if (dest.$1 != col.$1) PopupMenuItem(value: dest.$1, child: Text('Move to ${dest.$2}')),
                                          ],
                                        ),
                                      ]),
                                      const SizedBox(height: 4),
                                      Wrap(spacing: 4, runSpacing: 4, children: [
                                        if (t['priority'] != null)
                                          StatusChip(t['priority'] == 'CRITICAL' || t['priority'] == 'HIGH' ? 'cancel' : 'neutral', label: Fmt.label('${t['priority']}'.toLowerCase())),
                                        if (t['due_date'] != null)
                                          StatusChip(overdue ? 'cancel' : 'neutral', label: Fmt.date(t['due_date'])),
                                      ]),
                                      if (assignees.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(assignees, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppColors.slate500)),
                                      ],
                                    ]),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ]),
              );
            }),
        ],
      ),
    );
  }
}

// ============================================================================ Calendar View

class TasksCalendarView extends StatefulWidget {
  const TasksCalendarView({
    super.key,
    required this.ctx,
    required this.tasks,
    required this.canCreate,
    required this.onReload,
    required this.onOpenTask,
  });

  final ErpContext ctx;
  final List<Map<String, dynamic>> tasks;
  final bool canCreate;
  final Future<void> Function() onReload;
  final ValueChanged<String> onOpenTask;

  @override
  State<TasksCalendarView> createState() => _TasksCalendarViewState();
}

class _TasksCalendarViewState extends State<TasksCalendarView> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selectedDay = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  @override
  Widget build(BuildContext context) {
    final first = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leadingBlanks = (first.weekday - 1) % 7;

    final byDay = <int, List<Map<String, dynamic>>>{};
    for (final t in widget.tasks) {
      final d = Fmt.parseDate(t['due_date']);
      if (d != null && d.year == _month.year && d.month == _month.month) {
        (byDay[d.day] ??= []).add(t);
      }
    }

    final selectedTasks = widget.tasks.where((t) {
      final d = Fmt.parseDate(t['due_date']);
      return d != null && d.year == _selectedDay.year && d.month == _selectedDay.month && d.day == _selectedDay.day;
    }).toList();

    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    const weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 96),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(children: [
              Row(children: [
                IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
                Expanded(child: Center(child: Text('${months[_month.month - 1]} ${_month.year}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)))),
                IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month + 1))),
              ]),
              Row(children: [
                for (final w in weekdays)
                  Expanded(child: Center(child: Text(w, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.slate500)))),
              ]),
              const SizedBox(height: 6),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: leadingBlanks + daysInMonth,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 7, childAspectRatio: 1.05),
                itemBuilder: (_, idx) {
                  if (idx < leadingBlanks) return const SizedBox.shrink();
                  final day = idx - leadingBlanks + 1;
                  final cellDate = DateTime(_month.year, _month.month, day);
                  final isSel = cellDate == _selectedDay;
                  final dayTasks = byDay[day] ?? const [];
                  final hasOverdue = dayTasks.any(isTaskOverdue);
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _selectedDay = cellDate),
                    child: Container(
                      margin: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: isSel ? AppColors.primary : (dayTasks.isNotEmpty ? AppColors.primary.withValues(alpha: 0.08) : null),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('$day', style: TextStyle(fontSize: 13, fontWeight: isSel ? FontWeight.w700 : FontWeight.w500, color: isSel ? Colors.white : null)),
                        if (dayTasks.isNotEmpty)
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isSel ? Colors.white : (hasOverdue ? AppColors.danger : AppColors.primary),
                              shape: BoxShape.circle,
                            ),
                          ),
                      ]),
                    ),
                  );
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text('Due on ${Fmt.date(_selectedDay.toIso8601String())} (${selectedTasks.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
          if (widget.canCreate)
            TextButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add on date'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                  builder: (_) => TaskFormScreen(ctx: widget.ctx, initialStart: _selectedDay, initialDue: _selectedDay),
                ));
                if (ok == true) await widget.onReload();
              },
            ),
        ]),
        if (selectedTasks.isEmpty)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No tasks due on this date', style: TextStyle(color: AppColors.slate500))))
        else
          for (final t in selectedTasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RecordCard(
                title: Fmt.text(t['title']),
                trailing: StatusChip(taskStatusChipKind('${t['status']}'), label: taskStatusLabel('${t['status']}')),
                lines: [
                  if (t['priority'] != null) MetaLine(Icons.flag_outlined, Fmt.label('${t['priority']}'.toLowerCase())),
                ],
                onTap: () => widget.onOpenTask('${t['id']}'),
              ),
            ),
      ],
    );
  }
}

// ============================================================================ Timeline / Gantt View

class TasksTimelineView extends StatelessWidget {
  const TasksTimelineView({super.key, required this.tasks, required this.onOpenTask});
  final List<Map<String, dynamic>> tasks;
  final ValueChanged<String> onOpenTask;

  @override
  Widget build(BuildContext context) {
    final scheduled = [...tasks]..sort((a, b) {
        final da = Fmt.parseDate(a['start_date'] ?? a['due_date'] ?? a['created_at']) ?? DateTime(2099);
        final db = Fmt.parseDate(b['start_date'] ?? b['due_date'] ?? b['created_at']) ?? DateTime(2099);
        return da.compareTo(db);
      });
    if (scheduled.isEmpty) return const EmptyState(icon: Icons.timeline, title: noDataText, message: 'No scheduled tasks');
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
      itemCount: scheduled.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final t = scheduled[i];
        final overdue = isTaskOverdue(t);
        final pct = ((t['progress_percent'] as num?)?.toDouble() ?? (t['status'] == 'DONE' ? 100 : 0)).clamp(0, 100) / 100;
        final c = overdue ? AppColors.danger : statusColor(taskStatusChipKind('${t['status']}'));
        return Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onOpenTask('${t['id']}'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(Fmt.text(t['title']), style: const TextStyle(fontWeight: FontWeight.w600))),
                  const SizedBox(width: 8),
                  StatusChip(taskStatusChipKind('${t['status']}'), label: taskStatusLabel('${t['status']}')),
                ]),
                const SizedBox(height: 6),
                Row(children: [
                  Icon(Icons.date_range_outlined, size: 14, color: overdue ? AppColors.danger : AppColors.slate500),
                  const SizedBox(width: 6),
                  Text(
                    '${t['start_date'] != null ? Fmt.date(t['start_date']) : 'Open'} → ${t['due_date'] != null ? Fmt.date(t['due_date']) : 'No due'}',
                    style: TextStyle(fontSize: 12, color: overdue ? AppColors.danger : AppColors.slate500),
                  ),
                  const Spacer(),
                  Text('${(pct * 100).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
                ]),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: pct, minHeight: 6, color: c, backgroundColor: c.withValues(alpha: 0.14)),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

// ============================================================================ Workload & Capacity Dashboard

class TaskWorkloadScreen extends StatefulWidget {
  const TaskWorkloadScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<TaskWorkloadScreen> createState() => _TaskWorkloadScreenState();
}

class _TaskWorkloadScreenState extends State<TaskWorkloadScreen> {
  int _days = 14;
  Key _key = UniqueKey();

  Future<({Map<String, dynamic> workload, Map<String, dynamic> capacity})> _load() async {
    final now = DateTime.now();
    final end = now.add(Duration(days: _days));
    final res = await Future.wait([
      widget.ctx.api.get('/tasks/workload'),
      widget.ctx.api.get('/tasks/capacity', query: {'start_date': Fmt.apiDate(now), 'end_date': Fmt.apiDate(end)}),
    ]);
    return (
      workload: res[0] is Map ? Map<String, dynamic>.from(res[0] as Map) : const <String, dynamic>{},
      capacity: res[1] is Map ? Map<String, dynamic>.from(res[1] as Map) : const <String, dynamic>{},
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Team Workload & Capacity'),
          bottom: const TabBar(tabs: [Tab(text: 'Workload'), Tab(text: 'Capacity')]),
        ),
        body: DetailLoader<({Map<String, dynamic> workload, Map<String, dynamic> capacity})>(
          key: _key,
          load: _load,
          builder: (context, data, _) {
            final users = (data.workload['users'] as List? ?? const []).whereType<Map>().toList();
            final capUsers = (data.capacity['users'] as List? ?? const []).whereType<Map>().toList();
            return TabBarView(children: [
              users.isEmpty
                  ? const EmptyState(icon: Icons.bar_chart_outlined, title: noDataText, message: 'No workload data')
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: users.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final u = users[i];
                        final overdue = toInt(u['overdue_tasks_count']);
                        return RecordCard(
                          title: '${u['user_name'] ?? 'Member'}',
                          trailing: overdue > 0 ? StatusChip('cancel', label: '$overdue overdue') : const StatusChip('completed', label: 'On track'),
                          lines: [
                            if (u['department_name'] != null) MetaLine(Icons.business_outlined, '${u['department_name']}'),
                            MetaLine(
                              Icons.assignment_outlined,
                              'Open ${toInt(u['open_tasks_count'])} · In Progress ${toInt(u['in_progress_tasks_count'])} · High ${toInt(u['high_priority_count'])} · Done ${toInt(u['completed_tasks_count'])}',
                            ),
                          ],
                        );
                      },
                    ),
              Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  child: SegmentedButton<int>(
                    segments: const [ButtonSegment(value: 7, label: Text('7 days')), ButtonSegment(value: 14, label: Text('14 days')), ButtonSegment(value: 30, label: Text('30 days'))],
                    selected: {_days},
                    onSelectionChanged: (s) => setState(() {
                      _days = s.first;
                      _key = UniqueKey();
                    }),
                  ),
                ),
                Expanded(
                  child: capUsers.isEmpty
                      ? const EmptyState(icon: Icons.calendar_view_week_outlined, title: noDataText, message: 'No capacity allocations')
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: capUsers.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final u = capUsers[i];
                            final allocs = (u['allocations'] as List? ?? const []).whereType<Map>().where((a) => toInt(a['task_count']) > 0).toList();
                            return Card(
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${u['user_name'] ?? 'Member'}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 6),
                                  if (allocs.isEmpty)
                                    const Text('No tasks scheduled in this window.', style: TextStyle(fontSize: 12, color: AppColors.slate500))
                                  else
                                    Wrap(spacing: 6, runSpacing: 4, children: [
                                      for (final a in allocs)
                                        StatusChip(toInt(a['task_count']) >= 4 ? 'cancel' : 'approved', label: '${Fmt.date(a['date'])}: ${toInt(a['task_count'])}'),
                                    ]),
                                ]),
                              ),
                            );
                          },
                        ),
                ),
              ]),
            ]);
          },
        ),
      ),
    );
  }
}

// ============================================================================ Sprints & Templates Managers

class TaskSprintsSheet extends StatefulWidget {
  const TaskSprintsSheet({super.key, required this.ctx, required this.canManage});
  final ErpContext ctx;
  final bool canManage;
  @override
  State<TaskSprintsSheet> createState() => _TaskSprintsSheetState();
}

class _TaskSprintsSheetState extends State<TaskSprintsSheet> {
  Key _key = UniqueKey();

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final name = TextEditingController(text: '${existing?['name'] ?? ''}');
    final goal = TextEditingController(text: '${existing?['goal'] ?? ''}');
    String status = '${existing?['status'] ?? 'PLANNED'}';
    DateTime? start = Fmt.parseDate(existing?['start_date']);
    DateTime? end = Fmt.parseDate(existing?['end_date']);
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, setS) => FormPage(
          title: existing == null ? 'New sprint' : 'Edit sprint',
          onSave: () async {
            final body = {
              'name': name.text.trim(),
              if (FormKit.v(goal) != null) 'goal': FormKit.v(goal),
              'status': status,
              if (start != null) 'start_date': Fmt.apiDate(start!),
              if (end != null) 'end_date': Fmt.apiDate(end!),
            };
            if (existing == null) {
              await widget.ctx.api.post('/tasks/sprints', body: body);
            } else {
              await widget.ctx.api.patch('/tasks/sprints/${existing['id']}', body: body);
            }
          },
          children: [
            FormKit.text(name, 'Sprint name', required: true),
            FormKit.text(goal, 'Goal', lines: 2),
            FormKit.dropdown<String>('Status', status, const {'PLANNED': 'Planned', 'ACTIVE': 'Active', 'COMPLETED': 'Completed', 'FUTURE': 'Future'}, (v) => setS(() => status = v ?? 'PLANNED')),
            FormKit.date(c, 'Start date', start, (d) => setS(() => start = d)),
            FormKit.date(c, 'End date', end, (d) => setS(() => end = d)),
          ],
        ),
      ),
    ));
    name.dispose();
    goal.dispose();
    if (ok == true && mounted) setState(() => _key = UniqueKey());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sprints')),
        floatingActionButton: widget.canManage ? FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('New sprint')) : null,
        body: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async {
            final d = await widget.ctx.api.get('/tasks/sprints');
            return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (_, rows, __) => rows.isEmpty
              ? const EmptyState(icon: Icons.directions_run_outlined, title: noDataText, message: 'No sprints yet')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final s = rows[i];
                    return RecordCard(
                      title: Fmt.text(s['name']),
                      trailing: StatusChip('${s['status'] ?? ''}'.toLowerCase(), label: Fmt.label('${s['status']}'.toLowerCase())),
                      lines: [
                        if (s['goal'] != null) MetaLine(Icons.flag_outlined, '${s['goal']}'),
                        MetaLine(Icons.date_range_outlined, '${Fmt.date(s['start_date'])} → ${Fmt.date(s['end_date'])}'),
                        MetaLine(Icons.check_circle_outline, '${toInt(s['completed_task_count'])}/${toInt(s['task_count'])} tasks completed'),
                      ],
                      onTap: widget.canManage ? () => _edit(s) : null,
                      footer: widget.canManage
                          ? Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 18),
                                label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                                onPressed: () async {
                                  await widget.ctx.api.delete('/tasks/sprints/${s['id']}');
                                  if (mounted) setState(() => _key = UniqueKey());
                                },
                              ),
                            )
                          : null,
                    );
                  },
                ),
        ),
      );
}

class TaskTemplatesSheet extends StatefulWidget {
  const TaskTemplatesSheet({super.key, required this.ctx, required this.canManage});
  final ErpContext ctx;
  final bool canManage;
  @override
  State<TaskTemplatesSheet> createState() => _TaskTemplatesSheetState();
}

class _TaskTemplatesSheetState extends State<TaskTemplatesSheet> {
  Key _key = UniqueKey();

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final data = existing?['template_data'] is Map ? Map<String, dynamic>.from(existing!['template_data'] as Map) : const <String, dynamic>{};
    final name = TextEditingController(text: '${existing?['name'] ?? ''}');
    final category = TextEditingController(text: '${existing?['category'] ?? ''}');
    final desc = TextEditingController(text: '${data['description'] ?? existing?['description'] ?? ''}');
    final subtasks = TextEditingController(
      text: [for (final s in (data['subtask_templates'] as List? ?? const [])) s is Map ? '${s['title'] ?? ''}' : '$s'].join('\n'),
    );
    String prio = '${data['default_priority'] ?? 'MEDIUM'}';
    String issueType = '${data['issue_type'] ?? 'TASK'}';
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, setS) => FormPage(
          title: existing == null ? 'New template' : 'Edit template',
          onSave: () async {
            final body = {
              'name': name.text.trim(),
              if (FormKit.v(category) != null) 'category': FormKit.v(category),
              if (FormKit.v(desc) != null) 'description': FormKit.v(desc),
              'template_data': {
                'description': FormKit.v(desc) ?? '',
                'default_priority': prio,
                'issue_type': issueType,
                'subtask_templates': [
                  for (final line in subtasks.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty)) {'title': line, 'priority': prio}
                ],
              },
            };
            if (existing == null) {
              await widget.ctx.api.post('/tasks/templates', body: body);
            } else {
              await widget.ctx.api.patch('/tasks/templates/${existing['id']}', body: body);
            }
          },
          children: [
            FormKit.text(name, 'Template name', required: true),
            FormKit.text(category, 'Category'),
            FormKit.text(desc, 'Default description', lines: 3),
            FormKit.dropdown<String>('Default priority', prio, {for (final p in taskPriorities) p.$1: p.$2}, (v) => setS(() => prio = v ?? 'MEDIUM')),
            FormKit.dropdown<String>('Issue type', issueType, {for (final t in taskIssueTypes) t.$1: t.$2}, (v) => setS(() => issueType = v ?? 'TASK')),
            FormKit.text(subtasks, 'Default subtasks (one per line)', lines: 3),
          ],
        ),
      ),
    ));
    for (final c in [name, category, desc, subtasks]) {
      c.dispose();
    }
    if (ok == true && mounted) setState(() => _key = UniqueKey());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Task Templates')),
        floatingActionButton: widget.canManage ? FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('New template')) : null,
        body: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async {
            final d = await widget.ctx.api.get('/tasks/templates');
            return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (_, rows, __) => rows.isEmpty
              ? const EmptyState(icon: Icons.auto_awesome_outlined, title: noDataText, message: 'No task templates')
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final t = rows[i];
                    return RecordCard(
                      title: Fmt.text(t['name']),
                      trailing: t['category'] == null ? null : StatusChip('neutral', label: '${t['category']}'),
                      lines: [if (t['description'] != null) MetaLine(Icons.notes, '${t['description']}')],
                      onTap: widget.canManage ? () => _edit(t) : null,
                    );
                  },
                ),
        ),
      );
}
