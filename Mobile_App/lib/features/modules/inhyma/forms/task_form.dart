import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../auth/state/session_state.dart';

/// New task (POST /tasks): title, description, priority, type, start / due date, assignees from the users
/// the caller may assign (GET /tasks/assignees, same department rules as the web) and quick subtasks.
class TaskFormScreen extends StatefulWidget {
  const TaskFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends State<TaskFormScreen> {
  final title = TextEditingController();
  final description = TextEditingController();
  final subtasks = TextEditingController();
  String priority = 'MEDIUM';
  String issueType = 'TASK';
  DateTime? start;
  DateTime? due;
  List<Map<String, dynamic>> people = const [];
  final Set<String> assignees = {};

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/tasks/assignees').then((d) {
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      if (mounted) setState(() => people = (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    }).catchError((_) {});
    final me = widget.ctx.profile?.id;
    if (me != null && me.isNotEmpty) assignees.add(me);
  }

  @override
  void dispose() {
    title.dispose();
    description.dispose();
    subtasks.dispose();
    super.dispose();
  }

  String _name(Map p) => '${p['name'] ?? p['display_name'] ?? p['full_name'] ?? p['username'] ?? p['email'] ?? ''}';
  String _id(Map p) => '${p['id'] ?? p['user_id']}';

  Future<void> _save() async {
    if (due != null && start != null && due!.isBefore(start!)) throw ApiException(message: 'Due date cannot be before the start date.');
    await widget.ctx.api.post('/tasks', body: {
      'title': title.text.trim(),
      if (FormKit.v(description) != null) 'description': FormKit.v(description),
      'priority': priority,
      'issue_type': issueType,
      if (start != null) 'start_date': Fmt.apiDate(start!),
      if (due != null) 'due_date': Fmt.apiDate(due!),
      'assignee_ids': assignees.toList(),
      'subtasks': subtasks.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
    });
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New task',
        saveLabel: 'Create task',
        onSave: _save,
        children: [
          FormKit.text(title, 'Title', required: true),
          FormKit.text(description, 'Description', lines: 3),
          FormKit.dropdown<String>('Priority', priority, const {'CRITICAL': 'Critical', 'HIGH': 'High', 'MEDIUM': 'Medium', 'LOW': 'Low'}, (v) => setState(() => priority = v ?? 'MEDIUM')),
          FormKit.dropdown<String>('Type', issueType, const {'TASK': 'Task', 'BUG': 'Bug', 'IMPROVEMENT': 'Improvement', 'STORY': 'Story', 'EPIC': 'Epic', 'APPROVAL': 'Approval'}, (v) => setState(() => issueType = v ?? 'TASK')),
          FormKit.date(context, 'Start date', start, (d) => setState(() => start = d)),
          FormKit.date(context, 'Due date', due, (d) => setState(() => due = d)),
          FormKit.section('Assignees'),
          if (people.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Loading people you can assign…')),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in people)
              FilterChip(
                label: Text(_name(p)),
                selected: assignees.contains(_id(p)),
                onSelected: (sel) => setState(() => sel ? assignees.add(_id(p)) : assignees.remove(_id(p))),
              ),
          ]),
          const SizedBox(height: 12),
          FormKit.text(subtasks, 'Subtasks (one per line)', lines: 3),
        ],
      );
}
