import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../auth/state/session_state.dart';
import '../tasks_helpers.dart';

/// Create (`POST /tasks`) or Edit (`PATCH /tasks/{id}`) Enterprise Task form:
/// supports Templates, Priority/IssueType quick chips, Dates, Sprint, Parent Task,
/// Labels (+ create label), Assignees & Watchers, Approver, File Attachments, Subtasks,
/// and optional Initial Escalation.
class TaskFormScreen extends StatefulWidget {
  const TaskFormScreen({super.key, required this.ctx, this.existing, this.initialStart, this.initialDue});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  final DateTime? initialStart;
  final DateTime? initialDue;

  @override
  State<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends State<TaskFormScreen> {
  late final TextEditingController _title = TextEditingController(text: '${widget.existing?['title'] ?? ''}');
  late final TextEditingController _description = TextEditingController(text: '${widget.existing?['description'] ?? ''}');
  final TextEditingController _subtasks = TextEditingController();
  final TextEditingController _escReason = TextEditingController();

  late String _priority = '${widget.existing?['priority'] ?? 'MEDIUM'}';
  late String _issueType = '${widget.existing?['issue_type'] ?? 'TASK'}';
  late DateTime? _start = Fmt.parseDate(widget.existing?['start_date']) ?? widget.initialStart;
  late DateTime? _due = Fmt.parseDate(widget.existing?['due_date']) ?? widget.initialDue;

  String? _sprintId;
  String? _parentTaskId;
  String? _parentTaskTitle;
  String? _approverId;
  final Set<String> _assignees = {};
  final Set<String> _watchers = {};
  final Set<String> _labelIds = {};
  final List<Map<String, dynamic>> _attachments = [];

  bool _escalateNow = false;
  String _escType = 'ORGANIZATION_USER';
  String? _escToUserId;
  DateTime? _escDue;
  bool _uploading = false;

  List<Map<String, dynamic>> _people = const [];
  List<Map<String, dynamic>> _labels = const [];
  List<Map<String, dynamic>> _sprints = const [];
  List<Map<String, dynamic>> _templates = const [];
  List<Map<String, dynamic>> _escalateCandidates = const [];

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _sprintId = e['sprint_id']?.toString();
      _parentTaskId = e['parent_task_id']?.toString();
      _parentTaskTitle = e['parent_task_title']?.toString();
      _approverId = e['approver_id']?.toString();
      for (final a in (e['assignees'] as List? ?? const []).whereType<Map>()) {
        final uid = '${a['user_id'] ?? ''}';
        if (uid.isEmpty) continue;
        if ('${a['assignment_role']}'.toUpperCase() == 'WATCHER') {
          _watchers.add(uid);
        } else {
          _assignees.add(uid);
        }
      }
      for (final l in (e['labels'] as List? ?? const []).whereType<Map>()) {
        if (l['id'] != null) _labelIds.add('${l['id']}');
      }
    } else {
      final me = widget.ctx.profile?.id;
      if (me != null && me.isNotEmpty) _assignees.add(me);
    }
    _loadMetadata();
  }

  Future<void> _loadMetadata() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/tasks/assignees'),
      fetchLookup(widget.ctx, '/tasks/labels'),
      fetchLookup(widget.ctx, '/tasks/sprints'),
      if (!_isEdit) fetchLookup(widget.ctx, '/tasks/templates') else Future.value(const <Map<String, dynamic>>[]),
      if (!_isEdit) widget.ctx.api.get('/tasks/escalate-options').catchError((_) => null) else Future.value(null),
    ]);
    if (!mounted) return;
    final esc = <Map<String, dynamic>>[];
    final escRaw = res[4];
    if (escRaw is Map) {
      for (final k in const ['reporting_managers', 'department_managers', 'organization_users']) {
        for (final row in (escRaw[k] as List? ?? const []).whereType<Map>()) {
          esc.add({
            'id': '${row['user_id']}',
            'name': '${row['name'] ?? row['email'] ?? ''}${row['detail'] != null ? ' · ${row['detail']}' : ''}',
            'category': '${row['category'] ?? k.toUpperCase()}',
          });
        }
      }
    }
    setState(() {
      _people = res[0] as List<Map<String, dynamic>>;
      _labels = res[1] as List<Map<String, dynamic>>;
      _sprints = res[2] as List<Map<String, dynamic>>;
      _templates = res[3] as List<Map<String, dynamic>>;
      _escalateCandidates = esc;
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _subtasks.dispose();
    _escReason.dispose();
    super.dispose();
  }

  Future<void> _applyTemplate() async {
    final tpl = await showSearchPicker(context, title: 'Use template', rows: _templates);
    if (tpl == null || !mounted) return;
    final data = tpl['template_data'] is Map ? Map<String, dynamic>.from(tpl['template_data'] as Map) : const <String, dynamic>{};
    setState(() {
      if (_title.text.trim().isEmpty) _title.text = '${tpl['name'] ?? ''}';
      if ((data['description'] ?? tpl['description'] ?? '').toString().isNotEmpty && _description.text.trim().isEmpty) {
        _description.text = '${data['description'] ?? tpl['description']}';
      }
      if (data['default_priority'] != null) _priority = '${data['default_priority']}';
      if (data['issue_type'] != null) _issueType = '${data['issue_type']}';
      final subLines = [
        for (final s in (data['subtask_templates'] as List? ?? data['subtasks'] as List? ?? const []))
          s is Map ? '${s['title'] ?? ''}' : '$s',
      ].where((s) => s.trim().isNotEmpty).join('\n');
      if (subLines.isNotEmpty) _subtasks.text = subLines;
    });
    showSnack(context, 'Applied template "${tpl['name']}".');
  }

  Future<void> _pickParentTask() async {
    final page = await widget.ctx.api.get('/tasks', query: const {'view': 'all', 'page': 1, 'page_size': 50}).catchError((_) => null);
    final rows = page is Map ? (page['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
    if (!mounted) return;
    final picked = await showSearchPicker(
      context,
      title: 'Parent task',
      rows: rows.where((r) => !_isEdit || '${r['id']}' != '${widget.existing?['id']}').toList(),
      labelOf: (r) => '${r['title'] ?? ''} (${Fmt.label('${r['issue_type'] ?? 'TASK'}')})',
    );
    if (picked != null && mounted) {
      setState(() {
        _parentTaskId = '${picked['id']}';
        _parentTaskTitle = '${picked['title'] ?? ''}';
      });
    }
  }

  Future<void> _createLabel() async {
    final name = TextEditingController();
    var color = '#6366f1';
    const colors = ['#6366f1', '#2563eb', '#16a34a', '#d97706', '#dc2626', '#9333ea'];
    final created = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('New label'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Label name *')),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final hex in colors)
                  ChoiceChip(
                    label: CircleAvatar(radius: 7, backgroundColor: parseHexColor(hex)),
                    selected: color == hex,
                    onSelected: (_) => setD(() => color = hex),
                  ),
              ],
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, name.text.trim().isNotEmpty), child: const Text('Create')),
          ],
        ),
      ),
    );
    final labelName = name.text.trim();
    name.dispose();
    if (created != true) return;
    try {
      final d = await widget.ctx.api.post('/tasks/labels', body: {'name': labelName, 'color': color});
      if (d is Map && mounted) {
        final next = Map<String, dynamic>.from(d);
        setState(() {
          _labels = [..._labels, next];
          if (next['id'] != null) _labelIds.add('${next['id']}');
        });
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _attach() async {
    setState(() => _uploading = true);
    final up = await pickAndUploadTaskFile(context, widget.ctx);
    if (mounted) {
      setState(() {
        _uploading = false;
        if (up != null) _attachments.add(up);
      });
    }
  }

  Future<void> _save() async {
    if (_due != null && _start != null && _due!.isBefore(_start!)) {
      throw ApiException(message: 'Due date cannot be before the start date.');
    }
    if (_escalateNow && (_escToUserId == null || _escReason.text.trim().isEmpty)) {
      throw ApiException(message: 'Select who to escalate to and provide an escalation reason.');
    }

    if (_isEdit) {
      await widget.ctx.api.patch('/tasks/${widget.existing!['id']}', body: {
        'title': _title.text.trim(),
        'description': FormKit.v(_description),
        'priority': _priority,
        'issue_type': _issueType,
        'sprint_id': _sprintId,
        'parent_task_id': _parentTaskId,
        'start_date': _start == null ? null : Fmt.apiDate(_start!),
        'due_date': _due == null ? null : Fmt.apiDate(_due!),
        if (widget.existing!['version'] is int) 'version': widget.existing!['version'],
      });
      return;
    }

    await widget.ctx.api.post('/tasks', body: {
      'title': _title.text.trim(),
      if (FormKit.v(_description) != null) 'description': FormKit.v(_description),
      'priority': _priority,
      'issue_type': _issueType,
      if (_sprintId != null) 'sprint_id': _sprintId,
      if (_parentTaskId != null) 'parent_task_id': _parentTaskId,
      if (_approverId != null) 'approver_id': _approverId,
      if (_start != null) 'start_date': Fmt.apiDate(_start!),
      if (_due != null) 'due_date': Fmt.apiDate(_due!),
      'assignee_ids': _assignees.toList(),
      'watcher_ids': _watchers.toList(),
      if (_labelIds.isNotEmpty) 'label_ids': _labelIds.toList(),
      if (_attachments.isNotEmpty) 'attachments': _attachments,
      'subtasks': _subtasks.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      if (_escalateNow)
        'initial_escalation': {
          'escalation_type': _escType,
          'escalated_to_id': _escToUserId,
          'reason': _escReason.text.trim(),
          if (_escDue != null) 'due_date': Fmt.apiDate(_escDue!),
        },
    });
  }

  @override
  Widget build(BuildContext context) {
    final userOpts = {for (final p in _people) '${p['id'] ?? p['user_id']}': taskUserName(p)};
    return FormPage(
      title: _isEdit ? 'Edit task' : 'New task',
      saveLabel: _isEdit ? 'Save changes' : 'Create task',
      onSave: _save,
      children: [
        if (!_isEdit && _templates.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.auto_awesome_outlined),
              label: const Text('Start from template'),
              onPressed: _applyTemplate,
            ),
          ),
        FormKit.text(_title, 'Title', required: true),
        FormKit.text(_description, 'Description', lines: 3),
        FormKit.section('Priority & Type'),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final p in taskPriorities)
              ChoiceChip(
                label: Text(p.$2),
                selected: _priority == p.$1,
                onSelected: (_) => setState(() => _priority = p.$1),
              ),
          ],
        ),
        const SizedBox(height: 10),
        FormKit.dropdown<String>(
          'Issue type',
          _issueType,
          {for (final t in taskIssueTypes) t.$1: t.$2},
          (v) => setState(() => _issueType = v ?? 'TASK'),
        ),
        FormKit.section('Schedule'),
        Row(children: [
          Expanded(child: FormKit.date(context, 'Start date', _start, (d) => setState(() => _start = d))),
          const SizedBox(width: 10),
          Expanded(child: FormKit.date(context, 'Due date', _due, (d) => setState(() => _due = d))),
        ]),
        if (!_isEdit) ...[
          FormKit.section('Assignees (${_assignees.length})'),
          OutlinedButton.icon(
            icon: const Icon(Icons.people_outline),
            label: Text(
              _assignees.isEmpty
                  ? 'Select assignees'
                  : _assignees.map((id) => userOpts[id] ?? id).take(3).join(', ') + (_assignees.length > 3 ? ' +${_assignees.length - 3}' : ''),
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () async {
              final next = await showMultiPicker(context, title: 'Assignees', rows: _people, selectedIds: _assignees, labelOf: taskUserName);
              if (next != null) setState(() => _assignees..clear()..addAll(next));
            },
          ),
          const SizedBox(height: 12),
          FormKit.text(_subtasks, 'Subtasks (one per line)', lines: 3),
        ],
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('More options (Sprint, Parent, Labels, Files, Escalate)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          children: [
            const SizedBox(height: 8),
            FormKit.dropdown<String>(
              'Sprint (optional)',
              _sprintId,
              {for (final s in _sprints) '${s['id']}': '${s['name']}'},
              (v) => setState(() => _sprintId = v),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(_parentTaskTitle ?? 'Parent / Epic task (optional)'),
              trailing: _parentTaskId != null
                  ? IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() { _parentTaskId = null; _parentTaskTitle = null; }))
                  : const Icon(Icons.chevron_right),
              onTap: _pickParentTask,
            ),
            if (!_isEdit) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.visibility_outlined),
                title: Text(_watchers.isEmpty ? 'Watchers (optional)' : '${_watchers.length} watcher(s) selected'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final next = await showMultiPicker(context, title: 'Watchers', rows: _people, selectedIds: _watchers, labelOf: taskUserName);
                  if (next != null) setState(() => _watchers..clear()..addAll(next));
                },
              ),
              FormKit.dropdown<String>('Approver (optional)', _approverId, userOpts, (v) => setState(() => _approverId = v)),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Labels', style: TextStyle(fontWeight: FontWeight.w600)),
                TextButton.icon(icon: const Icon(Icons.add, size: 16), label: const Text('New label'), onPressed: _createLabel),
              ]),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final l in _labels)
                    FilterChip(
                      avatar: CircleAvatar(radius: 6, backgroundColor: parseHexColor('${l['color']}')),
                      label: Text('${l['name']}'),
                      selected: _labelIds.contains('${l['id']}'),
                      onSelected: (sel) => setState(() {
                        final id = '${l['id']}';
                        if (sel) {
                          _labelIds.add(id);
                        } else {
                          _labelIds.remove(id);
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_attachments.isNotEmpty)
                Wrap(
                  spacing: 6,
                  children: [
                    for (final a in _attachments)
                      InputChip(
                        label: Text('${a['file_name']}'),
                        onDeleted: () => setState(() => _attachments.remove(a)),
                      ),
                  ],
                ),
              OutlinedButton.icon(
                icon: _uploading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.attach_file),
                label: const Text('Attach file or photo'),
                onPressed: _uploading ? null : _attach,
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Escalate immediately'),
                value: _escalateNow,
                onChanged: (v) => setState(() => _escalateNow = v),
              ),
              if (_escalateNow) ...[
                FormKit.dropdown<String>(
                  'Escalate to *',
                  _escToUserId,
                  {for (final c in _escalateCandidates) '${c['id']}': '${c['name']}'},
                  (v) {
                    final match = _escalateCandidates.where((c) => '${c['id']}' == v).firstOrNull;
                    setState(() {
                      _escToUserId = v;
                      if (match != null) _escType = '${match['category']}';
                    });
                  },
                ),
                FormKit.text(_escReason, 'Escalation reason *', lines: 2),
                FormKit.date(context, 'Escalation target date', _escDue, (d) => setState(() => _escDue = d)),
              ],
            ],
            const SizedBox(height: 12),
          ],
        ),
      ],
    );
  }
}
