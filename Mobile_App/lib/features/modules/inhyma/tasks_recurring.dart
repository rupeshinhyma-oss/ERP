import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'tasks_helpers.dart';

// ============================================================================ Recurring Tasks Tab

class TasksRecurringTab extends StatefulWidget {
  const TasksRecurringTab({
    super.key,
    required this.ctx,
    required this.canCreateSchedule,
    required this.canDelete,
    required this.onOpenTask,
  });

  final ErpContext ctx;
  final bool canCreateSchedule;
  final bool canDelete;
  final ValueChanged<String> onOpenTask;

  @override
  State<TasksRecurringTab> createState() => TasksRecurringTabState();
}

class TasksRecurringTabState extends State<TasksRecurringTab> {
  String _sub = 'schedules';
  String _status = 'ALL';
  Key _key = UniqueKey();

  void reload() => setState(() => _key = UniqueKey());

  Future<void> openNewSchedule() => _openForm();

  Future<void> _openForm([Map<String, dynamic>? existing]) async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => RecurringScheduleFormScreen(ctx: widget.ctx, existing: existing),
    ));
    if (ok == true && mounted) reload();
  }

  Future<void> _action(String path, String okMsg) async {
    try {
      await widget.ctx.api.post(path, body: const {});
      if (mounted) {
        showSnack(context, okMsg);
        reload();
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _showHistory(Map<String, dynamic> s) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.65,
          child: DetailLoader<List<Map<String, dynamic>>>(
            load: () async {
              final d = await widget.ctx.api.get('/tasks/recurring/schedules/${s['id']}/history');
              return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            },
            builder: (_, rows, __) => Column(children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Assignment History · ${s['title']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
              Expanded(
                child: rows.isEmpty
                    ? const EmptyState(icon: Icons.history, title: noDataText, message: 'No assignment changes')
                    : ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final h = rows[i];
                          return ListTile(
                            leading: const Icon(Icons.person_outline),
                            title: Text(taskUserName(h['user'])),
                            subtitle: Text('${Fmt.label('${h['assignment_role']}'.toLowerCase())} · Assigned ${Fmt.dateTime(h['assigned_at'])}'),
                          );
                        },
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Row(children: [
          Expanded(
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'schedules', label: Text('Schedules')),
                ButtonSegment(value: 'upcoming', label: Text('Upcoming')),
                ButtonSegment(value: 'history', label: Text('History')),
              ],
              selected: {_sub},
              onSelectionChanged: (s) => setState(() {
                _sub = s.first;
                _key = UniqueKey();
              }),
            ),
          ),
        ]),
      ),
      if (_sub == 'schedules')
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final st in const [('ALL', 'All'), ('ACTIVE', 'Active'), ('PAUSED', 'Paused'), ('ARCHIVED', 'Archived')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(st.$2, style: const TextStyle(fontSize: 12)),
                        selected: _status == st.$1,
                        onSelected: (_) => setState(() {
                          _status = st.$1;
                          _key = UniqueKey();
                        }),
                      ),
                    ),
                ]),
              ),
            ),
            if (widget.canCreateSchedule)
              PopupMenuButton<String>(
                tooltip: 'Recurring actions',
                onSelected: (v) async {
                  if (v == 'generate') {
                    final d = await widget.ctx.api.post('/tasks/recurring/generate', body: const {});
                    if (context.mounted) {
                      showSnack(context, 'Generated ${d is Map ? toInt(d['generated_count']) : 0} task(s).');
                      reload();
                    }
                  }
                  if (v == 'reminders') {
                    final d = await widget.ctx.api.post('/tasks/recurring/check-reminders', body: const {});
                    if (context.mounted) {
                      showSnack(context, 'Reminders checked (${d is Map ? toInt(d['reminders_checked']) : 0}).');
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'generate', child: Text('Generate due tasks now')),
                  PopupMenuItem(value: 'reminders', child: Text('Check reminders & escalations')),
                ],
              ),
          ]),
        ),
      Expanded(
        child: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async {
            if (_sub == 'schedules') {
              final d = await widget.ctx.api.get('/tasks/recurring/schedules', query: {if (_status != 'ALL') 'status': _status});
              return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
            }
            final d = await widget.ctx.api.get('/tasks/recurring/instances', query: {'history_only': _sub == 'history'});
            return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (_, rows, __) {
            if (rows.isEmpty) {
              return EmptyState(
                icon: Icons.repeat,
                title: noDataText,
                message: _sub == 'schedules' ? 'No recurring schedules' : 'No recurring task instances',
                action: _sub == 'schedules' && widget.canCreateSchedule
                    ? FilledButton.icon(onPressed: openNewSchedule, icon: const Icon(Icons.add), label: const Text('New schedule'))
                    : null,
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: rows.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final r = rows[i];
                if (_sub != 'schedules') {
                  return RecordCard(
                    title: Fmt.text(r['title']),
                    trailing: StatusChip(taskStatusChipKind('${r['status']}'), label: taskStatusLabel('${r['status']}')),
                    lines: [
                      if (r['recurrence_period'] != null) MetaLine(Icons.repeat, 'Period: ${r['recurrence_period']}'),
                      if (r['due_date'] != null) MetaLine(Icons.event_outlined, 'Due ${Fmt.date(r['due_date'])}'),
                    ],
                    onTap: () => widget.onOpenTask('${r['id']}'),
                  );
                }
                final st = '${r['status'] ?? 'ACTIVE'}'.toUpperCase();
                final canEdit = r['can_manage_schedule'] == true || widget.canCreateSchedule;
                return RecordCard(
                  title: Fmt.text(r['title']),
                  trailing: StatusChip(st == 'ACTIVE' ? 'completed' : (st == 'PAUSED' ? 'pending' : 'neutral'), label: Fmt.label(st.toLowerCase())),
                  lines: [
                    MetaLine(Icons.repeat, '${Fmt.label('${r['frequency']}'.toLowerCase())}${r['next_run_date'] != null ? ' · Next ${Fmt.date(r['next_run_date'])}' : ''}'),
                    if (r['assignee'] != null || r['manager'] != null)
                      MetaLine(Icons.people_outline, 'Assignee: ${taskUserName(r['assignee'])} · Reviewer: ${taskUserName(r['manager'])}'),
                  ],
                  onTap: canEdit ? () => _openForm(r) : null,
                  footer: Wrap(spacing: 4, alignment: WrapAlignment.end, children: [
                    TextButton(onPressed: () => _showHistory(r), child: const Text('History')),
                    if (canEdit && st == 'ACTIVE')
                      TextButton(onPressed: () => _action('/tasks/recurring/schedules/${r['id']}/pause', 'Schedule paused.'), child: const Text('Pause')),
                    if (canEdit && st == 'PAUSED')
                      TextButton(onPressed: () => _action('/tasks/recurring/schedules/${r['id']}/resume', 'Schedule resumed.'), child: const Text('Resume')),
                    if (canEdit && st != 'ARCHIVED')
                      TextButton(onPressed: () => _action('/tasks/recurring/schedules/${r['id']}/archive', 'Schedule archived.'), child: const Text('Archive')),
                    if (canEdit && st == 'ARCHIVED')
                      TextButton(onPressed: () => _action('/tasks/recurring/schedules/${r['id']}/unarchive', 'Schedule restored.'), child: const Text('Restore')),
                    if (widget.canDelete)
                      TextButton(
                        onPressed: () async {
                          await widget.ctx.api.delete('/tasks/recurring/schedules/${r['id']}');
                          if (mounted) reload();
                        },
                        child: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                      ),
                  ]),
                );
              },
            );
          },
        ),
      ),
    ]);
  }
}

// ============================================================================ Recurring Schedule Form

class RecurringScheduleFormScreen extends StatefulWidget {
  const RecurringScheduleFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<RecurringScheduleFormScreen> createState() => _RecurringScheduleFormScreenState();
}

class _RecurringScheduleFormScreenState extends State<RecurringScheduleFormScreen> {
  late final TextEditingController _title = TextEditingController(text: '${widget.existing?['title'] ?? ''}');
  late final TextEditingController _desc = TextEditingController(text: '${widget.existing?['description'] ?? ''}');
  late final TextEditingController _dept = TextEditingController(text: '${widget.existing?['department'] ?? ''}');

  late String _priority = '${widget.existing?['priority'] ?? 'MEDIUM'}';
  late String _frequency = '${widget.existing?['frequency'] ?? 'MONTHLY'}';
  String? _assigneeId;
  String? _managerId;

  // Monthly config
  String _monthlyMode = 'EVERY_MONTH';
  final Set<int> _monthlyMonths = {for (var i = 1; i <= 12; i++) i};
  String _monthlyDayType = 'SPECIFIC_DAY';
  int _monthlyDay = 28;

  // Quarterly config
  final Set<String> _quarters = {'Q1', 'Q2', 'Q3', 'Q4'};

  // Yearly config
  String _yearType = 'CALENDAR';
  int _yearlyDueMonth = 12;
  String _yearlyDayType = 'SPECIFIC_DAY';
  int _yearlyDay = 31;

  int _reminderLeadDays = 3;
  String _escalationTimingType = 'ON_DUE_DATE';
  int _escalationOffsetDays = 0;
  int _escalationRepeatIntervalDays = 7;
  DateTime _startDate = DateTime.now();
  DateTime? _endDate;
  bool _updatePending = false;

  List<Map<String, dynamic>> _people = const [];
  Map<String, dynamic>? _preview;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _assigneeId = e['assignee_id']?.toString();
      _managerId = e['manager_id']?.toString();
      _reminderLeadDays = toInt(e['reminder_lead_days']);
      _escalationTimingType = '${e['escalation_timing_type'] ?? 'ON_DUE_DATE'}';
      _escalationOffsetDays = toInt(e['escalation_offset_days']);
      _escalationRepeatIntervalDays = toInt(e['escalation_repeat_interval_days']) == 0 ? 7 : toInt(e['escalation_repeat_interval_days']);
      _startDate = Fmt.parseDate(e['effective_start_date']) ?? _startDate;
      _endDate = Fmt.parseDate(e['effective_end_date']);
      final cfg = e['recurrence_config'];
      if (cfg is Map) {
        if (_frequency == 'MONTHLY') {
          _monthlyMode = '${cfg['mode'] ?? 'EVERY_MONTH'}';
          _monthlyDayType = '${cfg['day_type'] ?? 'SPECIFIC_DAY'}';
          _monthlyDay = toInt(cfg['day_of_month']) == 0 ? 28 : toInt(cfg['day_of_month']);
          if (cfg['months'] is List) {
            _monthlyMonths
              ..clear()
              ..addAll((cfg['months'] as List).map((m) => toInt(m)).where((m) => m >= 1 && m <= 12));
          }
        } else if (_frequency == 'QUARTERLY' && cfg['quarters'] is List) {
          _quarters
            ..clear()
            ..addAll((cfg['quarters'] as List).map((q) => '$q'));
        } else if (_frequency == 'YEARLY') {
          _yearType = '${cfg['year_type'] ?? 'CALENDAR'}';
          _yearlyDueMonth = toInt(cfg['due_month']) == 0 ? 12 : toInt(cfg['due_month']);
          _yearlyDayType = '${cfg['day_type'] ?? 'SPECIFIC_DAY'}';
          _yearlyDay = toInt(cfg['due_day']) == 0 ? 31 : toInt(cfg['due_day']);
        }
      }
    }
    fetchLookup(widget.ctx, '/tasks/assignees').then((rows) {
      if (mounted) setState(() => _people = rows);
    });
    _refreshPreview();
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    _dept.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildConfig() {
    if (_frequency == 'MONTHLY') {
      return {
        'mode': _monthlyMode,
        if (_monthlyMode == 'SPECIFIC_MONTHS') 'months': _monthlyMonths.toList()..sort(),
        'day_type': _monthlyDayType,
        if (_monthlyDayType == 'SPECIFIC_DAY') 'day_of_month': _monthlyDay,
      };
    }
    if (_frequency == 'QUARTERLY') {
      const defaultMonths = {'Q1': 3, 'Q2': 6, 'Q3': 9, 'Q4': 12};
      return {
        'quarters': _quarters.toList()..sort(),
        'quarter_dates': {
          for (final q in _quarters) q: {'month': defaultMonths[q] ?? 3, 'day_type': 'LAST_DAY'},
        },
      };
    }
    return {
      'year_type': _yearType,
      if (_yearType == 'FINANCIAL') 'financial_year_start_month': 4,
      'due_month': _yearlyDueMonth,
      'day_type': _yearlyDayType,
      if (_yearlyDayType == 'SPECIFIC_DAY') 'due_day': _yearlyDay,
    };
  }

  Future<void> _refreshPreview() async {
    try {
      final d = await widget.ctx.api.post('/tasks/recurring/preview', body: {
        'frequency': _frequency,
        'recurrence_config': _buildConfig(),
        'start_date': Fmt.apiDate(_startDate),
        if (_endDate != null) 'effective_end_date': Fmt.apiDate(_endDate!),
        'reminder_lead_days': _reminderLeadDays,
        'escalation_timing_type': _escalationTimingType,
        'escalation_offset_days': _escalationOffsetDays,
        'escalation_repeat_interval_days': _escalationRepeatIntervalDays,
      });
      if (d is Map && mounted) setState(() => _preview = Map<String, dynamic>.from(d));
    } on ApiException {
      // Optional preview.
    }
  }

  Future<void> _save() async {
    if (_assigneeId == null || _managerId == null) {
      throw ApiException(message: 'Select both assignee and manager/reviewer.');
    }
    if (_endDate != null && _endDate!.isBefore(_startDate)) {
      throw ApiException(message: 'Effective end date cannot precede start date.');
    }
    final body = {
      'title': _title.text.trim(),
      if (FormKit.v(_desc) != null) 'description': FormKit.v(_desc),
      if (FormKit.v(_dept) != null) 'department': FormKit.v(_dept),
      'assignee_id': _assigneeId,
      'manager_id': _managerId,
      'priority': _priority,
      'frequency': _frequency,
      'recurrence_config': _buildConfig(),
      'reminder_lead_days': _reminderLeadDays,
      'escalation_timing_type': _escalationTimingType,
      'escalation_offset_days': _escalationOffsetDays,
      'escalation_repeat_interval_days': _escalationRepeatIntervalDays,
      'effective_start_date': Fmt.apiDate(_startDate),
      if (_endDate != null) 'effective_end_date': Fmt.apiDate(_endDate!),
      if (_isEdit) 'update_pending_instances': _updatePending,
    };
    if (_isEdit) {
      await widget.ctx.api.patch('/tasks/recurring/schedules/${widget.existing!['id']}', body: body);
    } else {
      await widget.ctx.api.post('/tasks/recurring/schedules', body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final userOpts = {for (final p in _people) '${p['id'] ?? p['user_id']}': taskUserName(p)};
    return FormPage(
      title: _isEdit ? 'Edit recurring schedule' : 'New recurring schedule',
      onSave: _save,
      children: [
        FormKit.text(_title, 'Schedule title', required: true),
        FormKit.text(_desc, 'Description', lines: 2),
        FormKit.text(_dept, 'Department (optional)'),
        FormKit.dropdown<String>('Assignee *', _assigneeId, userOpts, (v) => setState(() => _assigneeId = v), required: true),
        FormKit.dropdown<String>('Reviewer / Manager *', _managerId, userOpts, (v) => setState(() => _managerId = v), required: true),
        FormKit.dropdown<String>('Priority', _priority, {for (final p in taskPriorities) p.$1: p.$2}, (v) => setState(() => _priority = v ?? 'MEDIUM')),
        FormKit.section('Recurrence Frequency'),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'MONTHLY', label: Text('Monthly')),
            ButtonSegment(value: 'QUARTERLY', label: Text('Quarterly')),
            ButtonSegment(value: 'YEARLY', label: Text('Yearly')),
          ],
          selected: {_frequency},
          onSelectionChanged: (s) {
            setState(() => _frequency = s.first);
            _refreshPreview();
          },
        ),
        const SizedBox(height: 12),
        if (_frequency == 'MONTHLY') ...[
          FormKit.dropdown<String>(
            'Monthly day rule',
            _monthlyDayType,
            const {'SPECIFIC_DAY': 'Specific day of month', 'LAST_DAY': 'Last day of month', 'LAST_WORKING_DAY': 'Last working day'},
            (v) {
              setState(() => _monthlyDayType = v ?? 'SPECIFIC_DAY');
              _refreshPreview();
            },
          ),
          if (_monthlyDayType == 'SPECIFIC_DAY')
            FormKit.dropdown<int>(
              'Day of month',
              _monthlyDay,
              {for (var d = 1; d <= 31; d++) d: '$d'},
              (v) {
                setState(() => _monthlyDay = v ?? 28);
                _refreshPreview();
              },
            ),
        ],
        if (_frequency == 'QUARTERLY')
          Wrap(
            spacing: 6,
            children: [
              for (final q in const ['Q1', 'Q2', 'Q3', 'Q4'])
                FilterChip(
                  label: Text(q),
                  selected: _quarters.contains(q),
                  onSelected: (sel) {
                    setState(() {
                      if (sel) {
                        _quarters.add(q);
                      } else if (_quarters.length > 1) {
                        _quarters.remove(q);
                      }
                    });
                    _refreshPreview();
                  },
                ),
            ],
          ),
        if (_frequency == 'YEARLY') ...[
          FormKit.dropdown<String>(
            'Year type',
            _yearType,
            const {'CALENDAR': 'Calendar year', 'FINANCIAL': 'Financial year'},
            (v) {
              setState(() => _yearType = v ?? 'CALENDAR');
              _refreshPreview();
            },
          ),
          FormKit.dropdown<int>(
            'Due month',
            _yearlyDueMonth,
            {for (var m = 1; m <= 12; m++) m: 'Month $m'},
            (v) {
              setState(() => _yearlyDueMonth = v ?? 12);
              _refreshPreview();
            },
          ),
        ],
        FormKit.section('Effective Period & Reminders'),
        FormKit.date(context, 'Effective start *', _startDate, (d) {
          if (d != null) setState(() => _startDate = d);
          _refreshPreview();
        }),
        FormKit.date(context, 'Effective end (optional)', _endDate, (d) {
          setState(() => _endDate = d);
          _refreshPreview();
        }),
        FormKit.dropdown<int>(
          'Reminder lead days',
          _reminderLeadDays,
          {for (final d in const [0, 1, 2, 3, 5, 7, 14]) d: '$d day(s) before due'},
          (v) {
            setState(() => _reminderLeadDays = v ?? 3);
            _refreshPreview();
          },
        ),
        if (_isEdit)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Apply changes to pending tasks'),
            value: _updatePending,
            onChanged: (v) => setState(() => _updatePending = v),
          ),
        if (_preview != null) ...[
          Card(
            color: AppColors.primary.withValues(alpha: 0.06),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Next occurrences preview', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                if (_preview!['explanation'] != null) Text('${_preview!['explanation']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                const SizedBox(height: 4),
                for (final occ in (_preview!['occurrences'] as List? ?? const []).whereType<Map>().take(4))
                  Text('• ${occ['period']} — ${occ['formatted_due_date'] ?? occ['due_date']}', style: const TextStyle(fontSize: 12.5)),
              ]),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
