import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../auth/state/session_state.dart';

/// Attendance regularization request for one day (POST /hrms/attendance/regularizations).
Future<bool> requestRegularization(BuildContext context, ErpContext ctx, Map<String, dynamic> day) async {
  final reason = TextEditingController();
  final inTime = TextEditingController(text: _hhmm(day['punch_in']));
  final outTime = TextEditingController(text: _hhmm(day['punch_out']));
  String type = '${day['status']}'.toUpperCase().contains('ABSENT') ? 'MISSING_PUNCH' : (toInt(day['late_minutes']) > 0 ? 'LATE_PUNCH' : 'MISSING_PUNCH');
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Regularize ${Fmt.date(day['date'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: type,
              decoration: const InputDecoration(labelText: 'Request type'),
              items: const [
                DropdownMenuItem(value: 'MISSING_PUNCH', child: Text('Missing punch')),
                DropdownMenuItem(value: 'LATE_PUNCH', child: Text('Late punch')),
                DropdownMenuItem(value: 'ON_DUTY', child: Text('On duty (field work)')),
                DropdownMenuItem(value: 'WORK_FROM_HOME', child: Text('Work from home')),
              ],
              onChanged: (v) => setS(() => type = v ?? type),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: TextField(controller: inTime, decoration: const InputDecoration(labelText: 'Punch in (HH:MM)'), keyboardType: TextInputType.datetime)),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: outTime, decoration: const InputDecoration(labelText: 'Punch out (HH:MM)'), keyboardType: TextInputType.datetime)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: reason, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason *')),
            const SizedBox(height: 16),
            FilledButton(onPressed: () => Navigator.pop(c, reason.text.trim().length >= 2), child: const Text('Send request')),
          ]),
        ),
      ),
    ),
  );
  final body = {
    'date': '${day['date']}',
    'request_type': type,
    'reason': reason.text.trim(),
    if (inTime.text.trim().isNotEmpty) 'punch_in': inTime.text.trim(),
    if (outTime.text.trim().isNotEmpty) 'punch_out': outTime.text.trim(),
  };
  for (final c in [reason, inTime, outTime]) {
    c.dispose();
  }
  if (ok != true) return false;
  try {
    await ctx.api.post('/hrms/attendance/regularizations', body: body);
    if (context.mounted) showSnack(context, 'Regularization request sent.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

String _hhmm(dynamic v) {
  final d = Fmt.parseDate(v);
  return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Manager approvals: leave requests (GET /hrms/leave/approvals, PATCH …/approve|reject) and attendance
/// regularizations (GET /hrms/attendance/regularizations, PATCH …/approve|reject). The server decides who may
/// approve whom; users without approval rights see an empty list or the server's message.
class HrmsApprovalsScreen extends StatelessWidget {
  const HrmsApprovalsScreen({super.key, required this.ctx, this.initialTab = 0});
  final ErpContext ctx;
  final int initialTab;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: initialTab,
        child: Scaffold(
          appBar: AppBar(title: const Text('Approvals'), bottom: const TabBar(tabs: [Tab(text: 'Leave'), Tab(text: 'Regularization')])),
          body: TabBarView(children: [_LeaveApprovals(ctx: ctx), _RegularizationApprovals(ctx: ctx)]),
        ),
      );
}

Future<String?> _remarks(BuildContext context, String title, {bool required = false}) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: required ? 'Remarks *' : 'Remarks (optional)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
        FilledButton(onPressed: () => Navigator.pop(d, !required || c.text.trim().isNotEmpty), child: const Text('Confirm')),
      ],
    ),
  );
  final t = c.text.trim();
  c.dispose();
  return ok == true ? t : null;
}

class _LeaveApprovals extends StatefulWidget {
  const _LeaveApprovals({required this.ctx});
  final ErpContext ctx;
  @override
  State<_LeaveApprovals> createState() => _LeaveApprovalsState();
}

class _LeaveApprovalsState extends State<_LeaveApprovals> {
  Key _key = UniqueKey();

  Future<void> _act(Map<String, dynamic> r, bool approve) async {
    final remarks = await _remarks(context, approve ? 'Approve leave' : 'Reject leave', required: !approve);
    if (remarks == null) return;
    try {
      await widget.ctx.api.patch('/hrms/leave/approvals/${r['id']}/${approve ? 'approve' : 'reject'}', body: {if (remarks.isNotEmpty) 'approval_remarks': remarks});
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => DetailLoader<List<Map<String, dynamic>>>(
        key: _key,
        load: () async {
          final d = await widget.ctx.api.get('/hrms/leave/approvals', query: {'status': 'PENDING'});
          return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        },
        builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'No leave requests waiting for you')),
          for (final r in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RecordCard(
                title: '${Fmt.text(r['employee_name'])} · ${Fmt.text(r['leave_type_name'])}',
                trailing: Text('${Fmt.qty(r['number_of_days'])} d', style: const TextStyle(fontWeight: FontWeight.w700)),
                lines: [
                  MetaLine(Icons.event_outlined, '${Fmt.date(r['from_date'])} → ${Fmt.date(r['to_date'])}'),
                  if (r['reason'] != null) MetaLine(Icons.notes, '${r['reason']}'),
                  if (r['department'] != null || r['branch'] != null) MetaLine(Icons.apartment_outlined, [r['department'], r['branch']].where((e) => e != null).join(' · ')),
                ],
                footer: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(style: TextButton.styleFrom(foregroundColor: AppColors.danger), onPressed: () => _act(r, false), child: const Text('Reject')),
                  FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _act(r, true), child: const Text('Approve')),
                ]),
              ),
            ),
        ]),
      );
}

class _RegularizationApprovals extends StatefulWidget {
  const _RegularizationApprovals({required this.ctx});
  final ErpContext ctx;
  @override
  State<_RegularizationApprovals> createState() => _RegularizationApprovalsState();
}

class _RegularizationApprovalsState extends State<_RegularizationApprovals> {
  Key _key = UniqueKey();

  Future<void> _act(Map<String, dynamic> r, bool approve) async {
    final remarks = await _remarks(context, approve ? 'Approve regularization' : 'Reject (marked as loss of pay)', required: !approve);
    if (remarks == null) return;
    try {
      await widget.ctx.api.patch('/hrms/attendance/regularizations/${r['id']}/${approve ? 'approve' : 'reject'}', body: {
        'action': approve ? 'APPROVE' : 'REJECT_LOP',
        'manager_remarks': remarks.isEmpty ? (approve ? 'Approved' : 'Rejected') : remarks,
      });
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => DetailLoader<List<Map<String, dynamic>>>(
        key: _key,
        load: () async {
          final d = await widget.ctx.api.get('/hrms/attendance/regularizations', query: {'status': 'PENDING'});
          return (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        },
        builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'No regularization requests waiting for you')),
          for (final r in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RecordCard(
                title: '${Fmt.text(r['employee_name'])} · ${Fmt.date(r['attendance_date'])}',
                trailing: StatusChip('pending', label: Fmt.label('${r['request_type'] ?? ''}'.toLowerCase())),
                lines: [
                  MetaLine(Icons.schedule, '${r['punch_in'] ?? r['punch_in_time'] ?? '—'} → ${r['punch_out'] ?? r['punch_out_time'] ?? '—'}${r['total_hours'] != null ? '  ·  ${r['total_hours']}' : ''}'),
                  MetaLine(Icons.notes, Fmt.text(r['reason'] ?? r['regularization_reason'])),
                ],
                footer: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(style: TextButton.styleFrom(foregroundColor: AppColors.danger), onPressed: () => _act(r, false), child: const Text('Reject')),
                  FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _act(r, true), child: const Text('Approve')),
                ]),
              ),
            ),
        ]),
      );
}
