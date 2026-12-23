import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'forms/task_form.dart';
import 'tasks_helpers.dart';

/// Full mobile Task detail screen matching Web `TaskDrawer`:
/// Tabs: Details | Subtasks | Activity (Comments + Timeline + History) | Links & Escalate.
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

  void _refresh() => setState(() {
        _changed = true;
        _key = UniqueKey();
      });

  bool get _canDelete => widget.ctx.isSuperAdmin || widget.ctx.canAny(['task.delete', 'task.manage']);
  bool get _canManage => widget.ctx.isSuperAdmin || widget.ctx.can('task.manage');

  Future<void> _duplicate(Map<String, dynamic> t) async {
    final title = TextEditingController(text: '${t['title'] ?? ''} (Copy)');
    bool incSub = true, incLbl = true, incWatch = true, incAtt = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Duplicate task'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, decoration: const InputDecoration(labelText: 'New title')),
              CheckboxListTile(dense: true, title: const Text('Include subtasks'), value: incSub, onChanged: (v) => setD(() => incSub = v == true)),
              CheckboxListTile(dense: true, title: const Text('Include labels'), value: incLbl, onChanged: (v) => setD(() => incLbl = v == true)),
              CheckboxListTile(dense: true, title: const Text('Include watchers'), value: incWatch, onChanged: (v) => setD(() => incWatch = v == true)),
              CheckboxListTile(dense: true, title: const Text('Include attachments'), value: incAtt, onChanged: (v) => setD(() => incAtt = v == true)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Duplicate')),
          ],
        ),
      ),
    );
    final newTitle = title.text.trim();
    title.dispose();
    if (ok != true) return;
    try {
      final d = await widget.ctx.api.post('/tasks/${widget.id}/duplicate', body: {
        if (newTitle.isNotEmpty) 'new_title': newTitle,
        'include_subtasks': incSub,
        'include_labels': incLbl,
        'include_watchers': incWatch,
        'include_attachments': incAtt,
      });
      if (!mounted) return;
      _changed = true;
      showSnack(context, 'Task duplicated.');
      if (d is Map && d['id'] != null) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskDetailScreen(ctx: widget.ctx, id: '${d['id']}')));
        _refresh();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _deleteTask() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete task?'),
        content: const Text('This task will be moved to Trash.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.delete('/tasks/${widget.id}');
      if (mounted) {
        showSnack(context, 'Task deleted.');
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _submitApproval() async {
    final people = await fetchLookup(widget.ctx, '/tasks/assignees');
    if (!mounted) return;
    String? approverId;
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Submit for approval'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              value: approverId,
              decoration: const InputDecoration(labelText: 'Approver *'),
              items: [for (final p in people) DropdownMenuItem(value: taskUserId(p), child: Text(taskUserName(p)))],
              onChanged: (v) => setD(() => approverId = v),
            ),
            const SizedBox(height: 10),
            TextField(controller: notes, minLines: 2, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, approverId != null), child: const Text('Submit')),
        ],
        ),
      ),
    );
    final n = notes.text.trim();
    notes.dispose();
    if (ok != true || approverId == null) return;
    try {
      await widget.ctx.api.post('/tasks/${widget.id}/submit-approval', body: {'approver_id': approverId, if (n.isNotEmpty) 'notes': n});
      if (mounted) {
        showSnack(context, 'Submitted for approval.');
        _refresh();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _decideApproval(bool approve) async {
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(approve ? 'Approve task' : 'Reject approval'),
        content: TextField(controller: notes, minLines: 2, maxLines: 3, decoration: InputDecoration(labelText: approve ? 'Notes (optional)' : 'Reason *')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, approve || notes.text.trim().isNotEmpty), child: Text(approve ? 'Approve' : 'Reject')),
        ],
      ),
    );
    final n = notes.text.trim();
    notes.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/tasks/${widget.id}/action-approval', body: {'approved': approve, if (n.isNotEmpty) 'notes': n});
      if (mounted) {
        showSnack(context, approve ? 'Task approved.' : 'Task approval rejected.');
        _refresh();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _escalate() async {
    final raw = await widget.ctx.api.get('/tasks/escalate-options').catchError((_) => null);
    if (!mounted) return;
    final candidates = <Map<String, dynamic>>[];
    if (raw is Map) {
      for (final k in const ['reporting_managers', 'department_managers', 'organization_users']) {
        for (final r in (raw[k] as List? ?? const []).whereType<Map>()) {
          candidates.add({
            'id': '${r['user_id']}',
            'name': '${r['name'] ?? r['email'] ?? ''}${r['detail'] != null ? ' · ${r['detail']}' : ''}',
            'category': '${r['category'] ?? k.toUpperCase()}',
          });
        }
      }
    }
    String? toUserId;
    String escType = 'ORGANIZATION_USER';
    DateTime? due;
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Escalate task'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                value: toUserId,
                decoration: const InputDecoration(labelText: 'Escalate to *'),
                items: [for (final c in candidates) DropdownMenuItem(value: '${c['id']}', child: Text('${c['name']}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) {
                  final match = candidates.where((c) => '${c['id']}' == v).firstOrNull;
                  setD(() {
                    toUserId = v;
                    if (match != null) escType = '${match['category']}';
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(controller: reason, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason *')),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.event),
                label: Text(due == null ? 'Target date (optional)' : 'Due: ${Fmt.date(due!.toIso8601String())}'),
                onPressed: () async {
                  final picked = await showDatePicker(context: d, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)), initialDate: DateTime.now().add(const Duration(days: 1)));
                  if (picked != null) setD(() => due = picked);
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, toUserId != null && reason.text.trim().isNotEmpty), child: const Text('Escalate')),
          ],
        ),
      ),
    );
    final rText = reason.text.trim();
    reason.dispose();
    if (ok != true || toUserId == null) return;
    try {
      await widget.ctx.api.post('/tasks/${widget.id}/escalate', body: {
        'to_user': toUserId,
        'reason': rText,
        'escalation_type': escType,
        if (due != null) 'due_date': Fmt.apiDate(due!),
      });
      if (mounted) {
        showSnack(context, 'Task escalated.');
        _refresh();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: DetailLoader<Map<String, dynamic>>(
        key: _key,
        load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/tasks/${widget.id}') as Map),
        builder: (context, t, _) {
          final subtasks = (t['subtasks'] as List? ?? const []).whereType<Map>().toList();
          final comments = (t['comments'] as List? ?? const []).whereType<Map>().toList();
          final escalations = (t['escalations'] as List? ?? const []).whereType<Map>().toList();
          final deps = (t['dependencies'] as List? ?? const []).whereType<Map>().toList();
          final approval = '${t['approval_status'] ?? ''}';
          final meId = widget.ctx.profile?.id;
          final isPendingApproval = approval == 'PENDING' || approval == 'PENDING_APPROVAL';
          final canDecideApproval = isPendingApproval && (_canManage || (meId != null && '${t['approver_id'] ?? ''}' == meId));

          return DefaultTabController(
            length: 4,
            child: Scaffold(
              appBar: AppBar(
                title: Text(Fmt.text(t['title']), overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    tooltip: 'Edit task',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () async {
                      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TaskFormScreen(ctx: widget.ctx, existing: t)));
                      if (ok == true) _refresh();
                    },
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'escalate') _escalate();
                      if (v == 'submit_approval') _submitApproval();
                      if (v == 'approve') _decideApproval(true);
                      if (v == 'reject') _decideApproval(false);
                      if (v == 'duplicate') _duplicate(t);
                      if (v == 'delete') _deleteTask();
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'escalate', child: Text('Escalate task')),
                      if (!isPendingApproval) const PopupMenuItem(value: 'submit_approval', child: Text('Submit for approval')),
                      if (canDecideApproval) const PopupMenuItem(value: 'approve', child: Text('Approve task')),
                      if (canDecideApproval) const PopupMenuItem(value: 'reject', child: Text('Reject approval')),
                      const PopupMenuItem(value: 'duplicate', child: Text('Duplicate task')),
                      if (_canDelete) const PopupMenuItem(value: 'delete', child: Text('Delete task', style: TextStyle(color: AppColors.danger))),
                    ],
                  ),
                ],
                bottom: TabBar(
                  isScrollable: true,
                  tabs: [
                    const Tab(text: 'Details'),
                    Tab(text: 'Subtasks (${subtasks.length})'),
                    Tab(text: 'Activity (${comments.length})'),
                    Tab(text: 'Links (${escalations.length + deps.length})'),
                  ],
                ),
              ),
              body: TabBarView(children: [
                _TaskDetailsTab(ctx: widget.ctx, task: t, onRefresh: _refresh, onEscalate: _escalate),
                _TaskSubtasksTab(ctx: widget.ctx, task: t, onRefresh: _refresh),
                _TaskActivityTab(ctx: widget.ctx, task: t, onRefresh: _refresh),
                _TaskLinksTab(ctx: widget.ctx, task: t, onRefresh: _refresh, onEscalate: _escalate),
              ]),
            ),
          );
        },
      ),
    );
  }
}

// ============================================================================ Tab 1: Details

class _TaskDetailsTab extends StatelessWidget {
  const _TaskDetailsTab({required this.ctx, required this.task, required this.onRefresh, required this.onEscalate});
  final ErpContext ctx;
  final Map<String, dynamic> task;
  final VoidCallback onRefresh;
  final VoidCallback onEscalate;

  Future<void> _manageUsers(BuildContext context, String role) async {
    final all = await fetchLookup(ctx, '/tasks/assignees');
    if (!context.mounted) return;
    final currentIds = (task['assignees'] as List? ?? const [])
        .whereType<Map>()
        .where((a) => role == 'WATCHER' ? '${a['assignment_role']}' == 'WATCHER' : '${a['assignment_role']}' != 'WATCHER')
        .map((a) => '${a['user_id']}')
        .toSet();
    final next = await showMultiPicker(context, title: role == 'WATCHER' ? 'Watchers' : 'Assignees', rows: all, selectedIds: currentIds, labelOf: taskUserName);
    if (next == null) return;
    try {
      await ctx.api.post('/tasks/${task['id']}/assign', body: {'user_ids': next.toList(), 'assignment_role': role});
      onRefresh();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _addAttachment(BuildContext context) async {
    final up = await pickAndUploadTaskFile(context, ctx);
    if (up == null) return;
    try {
      await ctx.api.post('/tasks/${task['id']}/attachments', body: up);
      onRefresh();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = task;
    final status = '${t['status'] ?? 'TODO'}';
    final assignees = (t['assignees'] as List? ?? const []).whereType<Map>().where((a) => '${a['assignment_role']}' != 'WATCHER').toList();
    final watchers = (t['assignees'] as List? ?? const []).whereType<Map>().where((a) => '${a['assignment_role']}' == 'WATCHER').toList();
    final labels = (t['labels'] as List? ?? const []).whereType<Map>().toList();
    final attachments = (t['attachments'] as List? ?? const []).whereType<Map>().toList();
    final voices = (t['voice_notes'] as List? ?? const []).whereType<Map>().toList();
    final children = (t['child_tasks'] as List? ?? const []).whereType<Map>().toList();
    final reactions = (t['reactions'] as List? ?? const []);
    final canAssign = t['can_change_assignee'] == true || ctx.isSuperAdmin || ctx.canAny(['task.assign', 'task.manage']);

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
              onChanged: (v) async {
                if (v != null && v != status && await changeTaskStatusInteractive(context, ctx, t, v)) onRefresh();
              },
            ),
            if ((t['description'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 12),
              SelectableText('${t['description']}', style: const TextStyle(height: 1.4)),
            ],
            if (labels.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final l in labels)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: CircleAvatar(radius: 6, backgroundColor: parseHexColor('${l['color']}')),
                    label: Text('${l['name']}', style: const TextStyle(fontSize: 12)),
                  ),
              ]),
            ],
            const SizedBox(height: 10),
            TaskReactionsRow(
              reactions: reactions,
              onToggle: (emoji) async {
                try {
                  await ctx.api.post('/tasks/${t['id']}/reactions', body: {'emoji': emoji});
                  onRefresh();
                } on ApiException catch (e) {
                  if (context.mounted) showSnack(context, e.message, error: true);
                }
              },
            ),
          ]),
        ),
      ),
      const SizedBox(height: 10),
      DetailSection(title: 'Schedule & Properties', rows: [
        ('Priority', Fmt.label('${t['priority'] ?? ''}'.toLowerCase())),
        ('Type', Fmt.label(t['issue_type'])),
        ('Department', Fmt.text(t['department_name'])),
        ('Sprint', Fmt.text(t['sprint'] is Map ? t['sprint']['name'] : null)),
        ('Parent task', Fmt.text(t['parent_task_title'])),
        ('Start', Fmt.date(t['start_date'])),
        ('Due', Fmt.date(t['due_date'])),
        ('Hold reason', Fmt.text(t['hold_reason'])),
        ('Hold until', Fmt.date(t['hold_until'])),
        ('Approval', Fmt.label('${t['approval_status'] ?? ''}'.toLowerCase())),
        ('Approver', t['approver'] == null ? null : taskUserName(t['approver'])),
        ('Approval notes', Fmt.text(t['approval_notes'])),
        ('Progress', t['progress_percent'] == null ? null : '${t['progress_percent']}%'),
        ('Created by', taskUserName(t['creator'], fallback: '')),
        ('Created', Fmt.dateTime(t['created_at'])),
      ]),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: Text('Assignees & Watchers', style: TextStyle(fontWeight: FontWeight.w700))),
              if (canAssign) TextButton(onPressed: () => _manageUsers(context, 'ASSIGNEE'), child: const Text('Assign')),
              if (canAssign) TextButton(onPressed: () => _manageUsers(context, 'WATCHER'), child: const Text('Watchers')),
            ]),
            const SizedBox(height: 4),
            Text('Assignees: ${assignees.isEmpty ? 'None' : assignees.map(taskUserName).join(', ')}'),
            if (watchers.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('Watchers: ${watchers.map(taskUserName).join(', ')}', style: const TextStyle(color: AppColors.slate500)),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('Attachments & Voice Notes (${attachments.length + voices.length})', style: const TextStyle(fontWeight: FontWeight.w700))),
              TextButton.icon(icon: const Icon(Icons.attach_file, size: 18), label: const Text('Add'), onPressed: () => _addAttachment(context)),
            ]),
            if (attachments.isEmpty && voices.isEmpty)
              const Text('No files attached yet.', style: TextStyle(fontSize: 12.5, color: AppColors.slate500))
            else ...[
              for (final a in attachments)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.insert_drive_file_outlined),
                  title: Text('${a['file_name'] ?? 'File'}', overflow: TextOverflow.ellipsis),
                  subtitle: Text(Fmt.dateTime(a['created_at'])),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () async {
                      await ctx.api.delete('/tasks/attachments/${a['id']}');
                      onRefresh();
                    },
                  ),
                  onTap: () => openTaskUrlFile(context, ctx, '${a['file_url']}', '${a['file_name']}', mimeType: a['file_type']?.toString()),
                ),
              for (final v in voices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.mic_none),
                  title: Text('${v['file_name'] ?? 'Voice Note'} (${toInt(v['duration_seconds'])}s)'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () async {
                      await ctx.api.delete('/tasks/voice-notes/${v['id']}');
                      onRefresh();
                    },
                  ),
                  onTap: () => openTaskUrlFile(context, ctx, '${v['audio_url']}', '${v['file_name'] ?? 'voice_note'}', mimeType: 'audio/webm'),
                ),
            ],
          ]),
        ),
      ),
      if (children.isNotEmpty) ...[
        const SizedBox(height: 10),
        Card(
          child: Column(children: [
            ListTile(title: Text('Child tasks (${children.length})', style: const TextStyle(fontWeight: FontWeight.w700))),
            for (final ch in children)
              ListTile(
                title: Text(Fmt.text(ch['title'])),
                trailing: StatusChip(taskStatusChipKind('${ch['status']}'), label: taskStatusLabel('${ch['status']}')),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskDetailScreen(ctx: ctx, id: '${ch['id']}'))),
              ),
          ]),
        ),
      ],
    ]);
  }
}

// ============================================================================ Tab 2: Subtasks & Subtask Collaboration

class _TaskSubtasksTab extends StatelessWidget {
  const _TaskSubtasksTab({required this.ctx, required this.task, required this.onRefresh});
  final ErpContext ctx;
  final Map<String, dynamic> task;
  final VoidCallback onRefresh;

  Future<void> _addSubtask(BuildContext context) async {
    final title = TextEditingController();
    String prio = 'MEDIUM';
    DateTime? due;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Add subtask'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, autofocus: true, decoration: const InputDecoration(labelText: 'Title *')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: prio,
              decoration: const InputDecoration(labelText: 'Priority'),
              items: [for (final p in taskPriorities) DropdownMenuItem(value: p.$1, child: Text(p.$2))],
              onChanged: (v) => setD(() => prio = v ?? 'MEDIUM'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.event),
              label: Text(due == null ? 'Due date (optional)' : Fmt.date(due!.toIso8601String())),
              onPressed: () async {
                final picked = await showDatePicker(context: d, firstDate: DateTime(2020), lastDate: DateTime(2035), initialDate: due ?? DateTime.now());
                if (picked != null) setD(() => due = picked);
              },
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, title.text.trim().isNotEmpty), child: const Text('Add')),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    title.dispose();
    if (ok != true) return;
    try {
      await ctx.api.post('/tasks/${task['id']}/subtasks', body: {
        'title': t,
        'priority': prio,
        if (due != null) 'due_date': Fmt.apiDate(due!),
      });
      onRefresh();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _openSubtaskCollaboration(BuildContext context, Map sub) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SubtaskCollabSheet(ctx: ctx, subtask: Map<String, dynamic>.from(sub)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final subtasks = (task['subtasks'] as List? ?? const []).whereType<Map>().toList();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _addSubtask(context), icon: const Icon(Icons.add_task), label: const Text('Subtask')),
      body: subtasks.isEmpty
          ? EmptyState(icon: Icons.checklist, title: noDataText, message: 'No subtasks yet', action: FilledButton.icon(onPressed: () => _addSubtask(context), icon: const Icon(Icons.add), label: const Text('Add subtask')))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              itemCount: subtasks.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, i) {
                final s = subtasks[i];
                final done = s['completed'] == true;
                return Card(
                  child: Column(children: [
                    CheckboxListTile(
                      value: done,
                      title: Text(Fmt.text(s['title']), style: TextStyle(decoration: done ? TextDecoration.lineThrough : null, fontWeight: FontWeight.w600)),
                      subtitle: Text([if (s['priority'] != null) Fmt.label('${s['priority']}'.toLowerCase()), if (s['due_date'] != null) 'Due ${Fmt.date(s['due_date'])}'].join(' · ')),
                      onChanged: (v) async {
                        await ctx.api.patch('/tasks/subtasks/${s['id']}', body: {'completed': v == true});
                        onRefresh();
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 8, 6),
                      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        TextButton.icon(
                          icon: const Icon(Icons.chat_bubble_outline, size: 16),
                          label: const Text('Comments & Files'),
                          onPressed: () => _openSubtaskCollaboration(context, s),
                        ),
                        IconButton(
                          tooltip: 'Delete subtask',
                          icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                          onPressed: () async {
                            await ctx.api.delete('/tasks/subtasks/${s['id']}');
                            onRefresh();
                          },
                        ),
                      ]),
                    ),
                  ]),
                );
              },
            ),
    );
  }
}

class _SubtaskCollabSheet extends StatefulWidget {
  const _SubtaskCollabSheet({required this.ctx, required this.subtask});
  final ErpContext ctx;
  final Map<String, dynamic> subtask;
  @override
  State<_SubtaskCollabSheet> createState() => _SubtaskCollabSheetState();
}

class _SubtaskCollabSheetState extends State<_SubtaskCollabSheet> {
  final _msg = TextEditingController();
  Key _key = UniqueKey();

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _msg.text.trim();
    if (text.isEmpty) return;
    await widget.ctx.api.post('/tasks/subtasks/${widget.subtask['id']}/comments', body: {'message': text});
    _msg.clear();
    if (mounted) setState(() => _key = UniqueKey());
  }

  Future<void> _attach() async {
    final up = await pickAndUploadTaskFile(context, widget.ctx);
    if (up == null) return;
    await widget.ctx.api.post('/tasks/subtasks/${widget.subtask['id']}/attachments', body: up);
    if (mounted) setState(() => _key = UniqueKey());
  }

  @override
  Widget build(BuildContext context) {
    final sid = '${widget.subtask['id']}';
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(children: [
              Expanded(child: Text('${widget.subtask['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15), overflow: TextOverflow.ellipsis)),
              TextButton.icon(icon: const Icon(Icons.attach_file, size: 18), label: const Text('Attach'), onPressed: _attach),
            ]),
          ),
          Expanded(
            child: DetailLoader<List<dynamic>>(
              key: _key,
              load: () => Future.wait([
                widget.ctx.api.get('/tasks/subtasks/$sid/comments'),
                widget.ctx.api.get('/tasks/subtasks/$sid/attachments'),
              ]),
              builder: (_, res, __) {
                final comments = (res[0] is List ? res[0] as List : const []).whereType<Map>().toList();
                final atts = (res[1] is List ? res[1] as List : const []).whereType<Map>().toList();
                return ListView(padding: const EdgeInsets.all(14), children: [
                  if (atts.isNotEmpty) ...[
                    const Text('Attachments', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    for (final a in atts)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.attach_file, size: 18),
                        title: Text('${a['file_name'] ?? 'File'}'),
                        onTap: () => openTaskUrlFile(context, widget.ctx, '${a['file_url']}', '${a['file_name']}'),
                      ),
                    const Divider(),
                  ],
                  Text('Comments (${comments.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  for (final c in comments)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${c['message'] ?? ''}'),
                      subtitle: Text('${taskUserName(c['user'])} · ${Fmt.dateTime(c['created_at'])}'),
                    ),
                ]);
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12, 4, 6, 8 + MediaQuery.of(context).viewInsets.bottom),
            child: Row(children: [
              Expanded(child: TextField(controller: _msg, decoration: const InputDecoration(hintText: 'Comment on subtask…', isDense: true))),
              IconButton(icon: const Icon(Icons.send), onPressed: _send),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ============================================================================ Tab 3: Activity (Comments + Timeline + History)

class _TaskActivityTab extends StatefulWidget {
  const _TaskActivityTab({required this.ctx, required this.task, required this.onRefresh});
  final ErpContext ctx;
  final Map<String, dynamic> task;
  final VoidCallback onRefresh;
  @override
  State<_TaskActivityTab> createState() => _TaskActivityTabState();
}

class _TaskActivityTabState extends State<_TaskActivityTab> {
  String _mode = 'comments';
  final _comment = TextEditingController();
  final List<Map<String, dynamic>> _pendingAtts = [];
  bool _sending = false;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final msg = _comment.text.trim();
    if (msg.isEmpty && _pendingAtts.isEmpty) return;
    setState(() => _sending = true);
    try {
      await widget.ctx.api.post('/tasks/${widget.task['id']}/comment', body: {
        'message': msg.isEmpty ? 'Attachment(s)' : msg,
        if (_pendingAtts.isNotEmpty) 'attachments': _pendingAtts,
      });
      _comment.clear();
      _pendingAtts.clear();
      widget.onRefresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final comments = (widget.task['comments'] as List? ?? const []).whereType<Map>().toList();
    final history = (widget.task['assignment_history'] as List? ?? const []).whereType<Map>().toList();

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'comments', label: Text('Comments')), ButtonSegment(value: 'timeline', label: Text('Timeline'))],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
      ),
      Expanded(
        child: _mode == 'comments'
            ? (comments.isEmpty
                ? const EmptyState(icon: Icons.chat_bubble_outline, title: noDataText, message: 'No comments yet')
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: comments.length,
                    separatorBuilder: (_, __) => const Divider(height: 12),
                    itemBuilder: (_, i) {
                      final c = comments[i];
                      final atts = (c['attachments'] as List? ?? const []).whereType<Map>().toList();
                      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          const CircleAvatar(radius: 13, child: Icon(Icons.person, size: 15)),
                          const SizedBox(width: 8),
                          Expanded(child: Text(taskUserName(c['user'], fallback: '${c['author_name'] ?? 'User'}'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                          Text(Fmt.dateTime(c['created_at']), style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
                        ]),
                        const SizedBox(height: 4),
                        SelectableText('${c['message'] ?? ''}'),
                        for (final a in atts)
                          ActionChip(
                            avatar: const Icon(Icons.attach_file, size: 15),
                            label: Text('${a['file_name'] ?? 'Attachment'}', style: const TextStyle(fontSize: 12)),
                            onPressed: () => openTaskUrlFile(context, widget.ctx, '${a['file_url']}', '${a['file_name']}'),
                          ),
                        const SizedBox(height: 4),
                        TaskReactionsRow(
                          reactions: (c['reactions'] as List? ?? const []),
                          onToggle: (emoji) async {
                            await widget.ctx.api.post('/tasks/comments/${c['id']}/reactions', body: {'emoji': emoji});
                            widget.onRefresh();
                          },
                        ),
                      ]);
                    },
                  ))
            : DetailLoader<List<Map<String, dynamic>>>(
                load: () async {
                  final d = await widget.ctx.api.get('/tasks/${widget.task['id']}/timeline');
                  return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                },
                builder: (_, events, __) => ListView(padding: const EdgeInsets.all(12), children: [
                  if (history.isNotEmpty) ...[
                    const Text('Assignment history', style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final h in history)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.swap_horiz, size: 18),
                        title: Text('${taskUserName(h['user'])} (${Fmt.label('${h['assignment_role']}'.toLowerCase())})'),
                        subtitle: Text('Assigned ${Fmt.dateTime(h['assigned_at'])}'),
                      ),
                    const Divider(),
                  ],
                  const Text('Audit timeline', style: TextStyle(fontWeight: FontWeight.w700)),
                  for (final ev in events)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history, size: 18),
                      title: Text('${ev['description'] ?? ev['event_type'] ?? ''}'),
                      subtitle: Text('${ev['actor_name'] ?? 'System'} · ${Fmt.dateTime(ev['timestamp'])}'),
                    ),
                ]),
              ),
      ),
      if (_mode == 'comments')
        SafeArea(
          top: false,
          child: Material(
            elevation: 2,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_pendingAtts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Wrap(spacing: 6, children: [
                    for (final a in _pendingAtts)
                      InputChip(label: Text('${a['file_name']}', style: const TextStyle(fontSize: 12)), onDeleted: () => setState(() => _pendingAtts.remove(a))),
                  ]),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 6, 8),
                child: Row(children: [
                  IconButton(
                    icon: const Icon(Icons.attach_file),
                    onPressed: () async {
                      final up = await pickAndUploadTaskFile(context, widget.ctx);
                      if (up != null && mounted) setState(() => _pendingAtts.add(up));
                    },
                  ),
                  Expanded(child: TextField(controller: _comment, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Write a comment…', isDense: true))),
                  IconButton(icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send), onPressed: _sending ? null : _send),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}

// ============================================================================ Tab 4: Escalations & Dependencies

class _TaskLinksTab extends StatelessWidget {
  const _TaskLinksTab({required this.ctx, required this.task, required this.onRefresh, required this.onEscalate});
  final ErpContext ctx;
  final Map<String, dynamic> task;
  final VoidCallback onRefresh;
  final VoidCallback onEscalate;

  Future<void> _addDependency(BuildContext context) async {
    final page = await ctx.api.get('/tasks', query: const {'view': 'all', 'page': 1, 'page_size': 50}).catchError((_) => null);
    final rows = page is Map ? (page['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
    if (!context.mounted) return;
    final picked = await showSearchPicker(
      context,
      title: 'Related / blocking task',
      rows: rows.where((r) => '${r['id']}' != '${task['id']}').toList(),
      labelOf: (r) => '${r['title'] ?? ''}',
    );
    if (picked == null || !context.mounted) return;
    String depType = 'BLOCKS';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Dependency type'),
          content: DropdownButtonFormField<String>(
            value: depType,
            items: [for (final dt in taskDependencyTypes) DropdownMenuItem(value: dt.$1, child: Text(dt.$2))],
            onChanged: (v) => setD(() => depType = v ?? 'BLOCKS'),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Link'))],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ctx.api.post('/tasks/${task['id']}/dependencies', body: {'depends_on_task_id': '${picked['id']}', 'dependency_type': depType});
      onRefresh();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final escalations = (task['escalations'] as List? ?? const []).whereType<Map>().toList();
    final deps = (task['dependencies'] as List? ?? const []).whereType<Map>().toList();

    return ListView(padding: const EdgeInsets.all(12), children: [
      Row(children: [
        Expanded(child: Text('Escalations (${escalations.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
        FilledButton.tonalIcon(icon: const Icon(Icons.trending_up, size: 18), label: const Text('Escalate'), onPressed: onEscalate),
      ]),
      const SizedBox(height: 6),
      if (escalations.isEmpty)
        const Padding(padding: EdgeInsets.only(bottom: 16), child: Text('No escalations recorded.', style: TextStyle(color: AppColors.slate500)))
      else
        for (final e in escalations) _EscalationCard(ctx: ctx, escalation: e),
      const Divider(height: 24),
      Row(children: [
        Expanded(child: Text('Dependencies (${deps.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
        FilledButton.tonalIcon(icon: const Icon(Icons.link, size: 18), label: const Text('Link task'), onPressed: () => _addDependency(context)),
      ]),
      const SizedBox(height: 6),
      if (deps.isEmpty)
        const Text('No task dependencies linked.', style: TextStyle(color: AppColors.slate500))
      else
        for (final d in deps)
          Card(
            child: ListTile(
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(Fmt.text(d['depends_on_task_title'])),
              subtitle: Text('${Fmt.label('${d['dependency_type']}'.toLowerCase())}${d['depends_on_task_status'] != null ? ' · ${taskStatusLabel('${d['depends_on_task_status']}')}' : ''}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                onPressed: () async {
                  await ctx.api.delete('/tasks/dependencies/${d['id']}');
                  onRefresh();
                },
              ),
              onTap: d['depends_on_task_id'] == null
                  ? null
                  : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskDetailScreen(ctx: ctx, id: '${d['depends_on_task_id']}'))),
            ),
          ),
    ]);
  }
}

class _EscalationCard extends StatefulWidget {
  const _EscalationCard({required this.ctx, required this.escalation});
  final ErpContext ctx;
  final Map escalation;
  @override
  State<_EscalationCard> createState() => _EscalationCardState();
}

class _EscalationCardState extends State<_EscalationCard> {
  final _msg = TextEditingController();
  Key _key = UniqueKey();

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _msg.text.trim();
    if (text.isEmpty) return;
    await widget.ctx.api.post('/tasks/escalations/${widget.escalation['id']}/comments', body: {'message': text});
    _msg.clear();
    if (mounted) setState(() => _key = UniqueKey());
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.escalation;
    final eid = '${e['id']}';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        title: Text('${taskUserName(e['from_user_rel'])} → ${taskUserName(e['to_user_rel'])}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
        subtitle: Text('${e['reason'] ?? ''}${e['due_date'] != null ? ' · Due ${Fmt.date(e['due_date'])}' : ''}'),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        children: [
          DetailLoader<List<Map<String, dynamic>>>(
            key: _key,
            load: () async {
              final d = await widget.ctx.api.get('/tasks/escalations/$eid/comments');
              return (d is List ? d : const []).whereType<Map>().map((x) => Map<String, dynamic>.from(x)).toList();
            },
            builder: (_, comments, __) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final c in comments)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('${taskUserName(c['user'])}: ${c['message'] ?? ''}', style: const TextStyle(fontSize: 13)),
                ),
              Row(children: [
                Expanded(child: TextField(controller: _msg, decoration: const InputDecoration(hintText: 'Discuss escalation…', isDense: true))),
                IconButton(icon: const Icon(Icons.send), onPressed: _send),
              ]),
            ]),
          ),
        ],
      ),
    );
  }
}
