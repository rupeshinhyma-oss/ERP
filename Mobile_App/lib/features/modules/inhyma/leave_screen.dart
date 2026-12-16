import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'forms/hrms_forms.dart';

/// Inhyma › HRMS › Leave — balances, own requests (cancel while pending), apply for leave
/// with the day count calculated by the server (holidays / weekly offs excluded like the web).
/// Endpoints: GET /hrms/leave/balances, GET /hrms/leave/requests, GET /hrms/leave/applicable-types,
/// GET /hrms/leave/calculate-days, POST /hrms/leave/requests, PATCH /hrms/leave/requests/{id}/cancel.
class LeaveScreen extends StatefulWidget {
  const LeaveScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<LeaveScreen> createState() => _LeaveScreenState();
}

class _LeaveScreenState extends State<LeaveScreen> {
  Key _key = UniqueKey();

  Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _load() async {
    final api = widget.ctx.api;
    final r = await Future.wait([api.get('/hrms/leave/balances', query: {'year': DateTime.now().year}), api.get('/hrms/leave/requests')]);
    List<Map<String, dynamic>> rows(dynamic d) => (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final requests = rows(r[1])..sort((a, b) => '${b['from_date']}'.compareTo('${a['from_date']}'));
    return (rows(r[0]), requests);
  }

  void _refresh() => setState(() => _key = UniqueKey());

  Future<void> _apply() async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ApplySheet(ctx: widget.ctx));
    if (ok == true) _refresh();
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel this leave request?'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cancel request'))],
      ),
    );
    if (yes != true) return;
    try {
      await widget.ctx.api.patch('/hrms/leave/requests/${r['id']}/cancel', body: const {});
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Leave'), actions: [
        if (widget.ctx.isHrmsApprover())
          IconButton(tooltip: 'Approvals', icon: const Icon(Icons.fact_check_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HrmsApprovalsScreen(ctx: widget.ctx)))),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _apply, icon: const Icon(Icons.add), label: const Text('Apply leave')),
      body: DetailLoader<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)>(
        key: _key,
        load: _load,
        builder: (context, data, _) {
          final (balances, requests) = data;
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), physics: const AlwaysScrollableScrollPhysics(), children: [
            const Text('Balances', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (balances.isEmpty) const Text('No leave plan assigned yet.', style: TextStyle(color: AppColors.slate500)),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final b in balances)
                SizedBox(
                  width: (MediaQuery.of(context).size.width - 32) / 2,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(Fmt.text(b['leave_type_name'] ?? b['leave_type'] ?? b['name']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text('${Fmt.qty(b['available'])} left', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primary)),
                        Text('Used ${Fmt.qty(b['consumed'])} of ${Fmt.qty(b['total_leave'] ?? b['allocated'])}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                      ]),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            const Text('My requests', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (requests.isEmpty) const Text('No leave requests yet.', style: TextStyle(color: AppColors.slate500)),
            for (final r in requests)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RecordCard(
                  title: '${Fmt.text(r['leave_type_name'])} · ${Fmt.qty(r['number_of_days'])} day(s)',
                  trailing: StatusChip('${r['status'] ?? r['approval_status']}'.toLowerCase()),
                  lines: [
                    MetaLine(Icons.event_outlined, '${Fmt.date(r['from_date'])} → ${Fmt.date(r['to_date'])}'),
                    if (r['reason'] != null) MetaLine(Icons.notes, '${r['reason']}'),
                    if (r['approved_by_name'] != null) MetaLine(Icons.verified_user_outlined, '${r['approved_by_name']}${r['approval_remarks'] != null ? ': ${r['approval_remarks']}' : ''}'),
                  ],
                  footer: '${r['status'] ?? r['approval_status']}'.toLowerCase().contains('pending')
                      ? Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => _cancel(r), child: const Text('Cancel request')))
                      : null,
                ),
              ),
          ]);
        },
      ),
    );
  }
}

class _ApplySheet extends StatefulWidget {
  const _ApplySheet({required this.ctx});
  final ErpContext ctx;
  @override
  State<_ApplySheet> createState() => _ApplySheetState();
}

class _ApplySheetState extends State<_ApplySheet> {
  List<Map<String, dynamic>> _types = const [];
  String? _typeId;
  DateTimeRange? _range;
  num? _days;
  final _reason = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/hrms/leave/applicable-types').then((d) {
      if (!mounted) return;
      setState(() => _types = (d is List ? d : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    }).catchError((e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    });
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _calc() async {
    final r = _range;
    if (r == null) return;
    try {
      final d = await widget.ctx.api.get('/hrms/leave/calculate-days', query: {
        'from_date': Fmt.apiDate(r.start),
        'to_date': Fmt.apiDate(r.end),
        if (_typeId != null) 'leave_type_id': _typeId,
      });
      if (mounted && d is Map) setState(() => _days = Fmt.num_(d['number_of_days']));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _submit() async {
    if (_typeId == null || _range == null || _reason.text.trim().isEmpty) {
      setState(() => _error = 'Choose the leave type and dates, and enter a reason.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ctx.api.post('/hrms/leave/requests', body: {
        'leave_type_id': _typeId,
        'from_date': Fmt.apiDate(_range!.start),
        'to_date': Fmt.apiDate(_range!.end),
        'reason': _reason.text.trim(),
      });
      if (mounted) {
        showSnack(context, 'Leave request submitted.');
        Navigator.pop(context, true);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Apply for leave', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            DropdownButtonFormField<String>(
              value: _typeId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Leave type *'),
              items: [for (final t in _types) DropdownMenuItem(value: '${t['id']}', child: Text('${t['name'] ?? t['code'] ?? ''}'))],
              onChanged: (v) {
                setState(() => _typeId = v);
                _calc();
              },
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.date_range),
              label: Text(_range == null ? 'Choose dates *' : '${Fmt.date(_range!.start.toIso8601String())} → ${Fmt.date(_range!.end.toIso8601String())}${_days != null ? '  ·  ${Fmt.qty(_days)} day(s)' : ''}'),
              onPressed: () async {
                final now = DateTime.now();
                final r = await showDateRangePicker(context: context, firstDate: now.subtract(const Duration(days: 60)), lastDate: now.add(const Duration(days: 365)), initialDateRange: _range);
                if (r != null) {
                  setState(() => _range = r);
                  _calc();
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(controller: _reason, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason *')),
            const SizedBox(height: 16),
            FilledButton(onPressed: _saving ? null : _submit, child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Submit request')),
          ]),
        ),
      );
}
