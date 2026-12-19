import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';

/// Permission rules of the technical-task workflow (`technical_tasks/routes.py` + `TechnicalTasksPage.tsx`).
class TechTaskAccess {
  TechTaskAccess(this.ctx);
  final ErpContext ctx;

  bool get privileged => ctx.isSuperAdmin || ctx.can('technicaltask.manage');
  bool get canCreate => privileged || ctx.can('technicaltask.create');
  bool get canUpdate => privileged || ctx.can('technicaltask.update');
  bool get canApprove => privileged || ctx.can('technicaltask.approve');
  bool get canComplete => privileged || ctx.can('technicaltask.complete');
  bool get canCancel => privileged || ctx.can('technicaltask.cancel');
  bool get canReopen => privileged || ctx.can('technicaltask.reopen');
  bool get canDeletePerm => privileged || ctx.can('technicaltask.delete');
  bool get canBulkAction => privileged || ctx.can('technicaltask.bulk_action');
  bool get canAddCallLog => privileged || ctx.canAny(['technicaltask.update', 'technicaltask.create']);
  bool get canViewLogs => privileged || ctx.can('technicaltask.call_logs.view');
  bool get canRecordPayment => privileged || ctx.canAny(['payment.update', 'payment.manage']);

  bool canViewTab(String k) {
    if (privileged) return true;
    if (k == 'all') return ctx.can('technicaltask.view');
    return ctx.can('technicaltask.$k.view');
  }

  Set<String> get myActorLabels {
    final p = ctx.profile;
    if (p == null) return const {};
    return {
      if (p.displayName.trim().isNotEmpty) p.displayName.trim(),
      if (p.fullName.trim().isNotEmpty) p.fullName.trim(),
      if (p.username.trim().isNotEmpty) p.username.trim(),
    };
  }

  bool canEditTask(Map<String, dynamic> t) {
    if (!canUpdate) return false;
    final st = normalizeTaskStatus(t['status']);
    if (st == 'Pending') return true;
    if (st == 'Approved') {
      final approvedBy = '${t['task_approved_by'] ?? ''}'.trim();
      return privileged || (approvedBy.isNotEmpty && myActorLabels.contains(approvedBy));
    }
    return false;
  }

  bool canDeleteTask(Map<String, dynamic> t) {
    if (!canDeletePerm) return false;
    return normalizeTaskStatus(t['status']) == 'Pending' || privileged;
  }

  bool canReopenTask(Map<String, dynamic> t) {
    if (!canReopen) return false;
    final approvedBy = '${t['task_approved_by'] ?? ''}'.trim();
    return privileged || approvedBy.isEmpty || myActorLabels.contains(approvedBy);
  }

  bool canMoveTo(String target, {String? current, Map<String, dynamic>? task}) {
    if (current == 'Cancel') {
      return task == null ? canReopen : canReopenTask(task);
    }
    if (privileged) return true;
    switch (target) {
      case 'Approved':
        return canApprove;
      case 'Completed':
        return canComplete;
      case 'Cancel':
        return canCancel;
      default:
        return canUpdate;
    }
  }

  /// Allowed next statuses (`service.py` `_TRANSITIONS`), filtered by permission.
  List<String> nextStatuses(String current, {Map<String, dynamic>? task}) {
    const transitions = {
      'Pending': ['Approved', 'Cancel'],
      'Approved': ['Approved', 'Pending', 'Completed', 'Cancel'],
      'Completed': <String>[],
      'Cancel': ['Approved', 'Pending'],
    };
    return (transitions[current] ?? const <String>[])
        .where((target) => canMoveTo(target, current: current, task: task))
        .toList();
  }
}

String normalizeTaskStatus(dynamic raw) {
  final k = '${raw ?? ''}'.trim().toLowerCase().replaceAll('_', ' ');
  return switch (k) {
    'pending' => 'Pending',
    'approved' => 'Approved',
    'completed' || 'payment pending' => 'Completed',
    'cancel' || 'cancelled' => 'Cancel',
    _ => '${raw ?? ''}',
  };
}

/// Internal workflow-audit call_types excluded from manual Call Log Summary unless toggled.
const systemWorkflowCallTypes = {
  'reopen / reassign',
  'approver override',
  'reopen',
  'cancellation',
  'completion',
  'payment pending',
  'payment collected',
};

bool isSystemWorkflowCallType(dynamic raw) =>
    systemWorkflowCallTypes.contains('${raw ?? ''}'.trim().toLowerCase());

bool isTaskOnsiteType(String? taskType) {
  final lower = (taskType ?? '').toLowerCase();
  return lower.contains('onsite') || lower.contains('client location') || lower.contains('third-party') || lower.contains('third party');
}

bool hasThirdPartyDetails(Map<String, dynamic> t) {
  final tp = '${t['third_party'] ?? ''}'.trim();
  final tpLower = tp.toLowerCase();
  final hasNamedSite = tp.isNotEmpty && tpLower != 'no' && tpLower != 'false' && tpLower != 'null';
  final hasCity = '${t['third_party_city'] ?? ''}'.trim().isNotEmpty;
  final hasContact = '${t['third_party_contact_name'] ?? ''}'.trim().isNotEmpty;
  final hasPhone = '${t['third_party_contact_phone'] ?? ''}'.trim().isNotEmpty;
  final typeThird = '${t['task_type'] ?? ''}'.toLowerCase().contains('third');
  return hasNamedSite || hasCity || hasContact || hasPhone || (typeThird && (tp.isNotEmpty || hasCity));
}

bool isChargeableTask(Map<String, dynamic> t) =>
    '${t['service_type'] ?? ''}'.trim() == 'Chargeable' || (Fmt.num_(t['service_charge']) ?? 0) > 0;

Future<List<String>> fetchCityOptions(ErpContext ctx) async {
  try {
    final rows = await fetchLookup(ctx, '/masters/cities/lookup');
    if (rows.isNotEmpty) {
      return rows.map(lookupLabel).where((s) => s.isNotEmpty).toSet().toList()..sort();
    }
  } catch (_) {}
  try {
    final rows = await fetchLookup(ctx, '/masters/cities', query: {'page': 1, 'page_size': 200, 'status': 'active'});
    return rows.map(lookupLabel).where((s) => s.isNotEmpty).toSet().toList()..sort();
  } catch (_) {
    return const [];
  }
}

Future<List<String>> fetchTechnicianNames(ErpContext ctx) async {
  final rows = await fetchLookup(ctx, '/rbac/technicians/lookup');
  return rows
      .map((r) => '${r['name'] ?? r['technician_name'] ?? r['full_name'] ?? r['display_name'] ?? ''}'.trim())
      .where((s) => s.isNotEmpty)
      .toSet()
      .toList()
    ..sort();
}

/// Reusable payment screenshot upload tile backed by `POST /technical-tasks/upload-screenshot`.
class PaymentScreenshotField extends StatefulWidget {
  const PaymentScreenshotField({
    super.key,
    required this.ctx,
    required this.initialUrl,
    required this.onChanged,
  });

  final ErpContext ctx;
  final String? initialUrl;
  final ValueChanged<String?> onChanged;

  @override
  State<PaymentScreenshotField> createState() => _PaymentScreenshotFieldState();
}

class _PaymentScreenshotFieldState extends State<PaymentScreenshotField> {
  late String? _url = (widget.initialUrl ?? '').trim().isEmpty ? null : widget.initialUrl!.trim();
  String? _fileName;
  bool _uploading = false;
  String? _error;

  Future<void> _pickAndUpload() async {
    final picked = await pickFile(context);
    if (picked == null || !mounted) return;
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final up = await uploadFile(widget.ctx.api, '/technical-tasks/upload-screenshot', picked);
      if (!mounted) return;
      setState(() {
        _url = up.url;
        _fileName = up.name;
      });
      widget.onChanged(_url);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (url != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.slate100,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.slate200),
          ),
          child: Row(children: [
            Icon(
              RegExp(r'\.pdf($|\?)', caseSensitive: false).hasMatch(url) ? Icons.picture_as_pdf_outlined : Icons.receipt_long_outlined,
              color: AppColors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _fileName ?? url.split('/').last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
            IconButton(
              tooltip: 'View',
              icon: const Icon(Icons.open_in_new, size: 18),
              onPressed: () => openFileUrl(widget.ctx.target.apiBase, url),
            ),
            IconButton(
              tooltip: 'Change',
              icon: const Icon(Icons.swap_horiz, size: 18),
              onPressed: _uploading ? null : _pickAndUpload,
            ),
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close, size: 18, color: AppColors.danger),
              onPressed: _uploading
                  ? null
                  : () {
                      setState(() {
                        _url = null;
                        _fileName = null;
                      });
                      widget.onChanged(null);
                    },
            ),
          ]),
        )
      else
        OutlinedButton.icon(
          icon: _uploading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.upload_file_outlined),
          label: Text(_uploading ? 'Uploading screenshot…' : 'Upload payment receipt (Image / PDF)'),
          onPressed: _uploading ? null : _pickAndUpload,
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
        ),
    ]);
  }
}

/// Bottom sheet for workflow status transitions (`Approve`, `Complete`, `Cancel`, `Reopen`).
/// Supports approver overrides (`task_type`, `service_type`, `service_charge`, `payment_terms`)
/// and chargeable completion payment + receipt upload (`POST /technical-tasks/upload-screenshot`).
Future<Map<String, dynamic>?> showTechnicalStatusSheet(
  BuildContext context, {
  required ErpContext ctx,
  required Map<String, dynamic> task,
  required String target,
  required String title,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _TechnicalStatusSheet(ctx: ctx, task: task, target: target, title: title),
  );
}

class _TechnicalStatusSheet extends StatefulWidget {
  const _TechnicalStatusSheet({
    required this.ctx,
    required this.task,
    required this.target,
    required this.title,
  });

  final ErpContext ctx;
  final Map<String, dynamic> task;
  final String target;
  final String title;

  @override
  State<_TechnicalStatusSheet> createState() => _TechnicalStatusSheetState();
}

class _TechnicalStatusSheetState extends State<_TechnicalStatusSheet> {
  final _remarks = TextEditingController();
  late final TextEditingController _amount = TextEditingController(
    text: '${widget.task['collected_amount'] ?? widget.task['service_charge'] ?? ''}',
  );
  late final TextEditingController _approveAmount = TextEditingController(
    text: '${widget.task['service_charge'] ?? ''}',
  );
  late final TextEditingController _approveTerms = TextEditingController(
    text: '${widget.task['payment_terms'] ?? ''}',
  );

  List<String> _technicians = const [];
  List<String> _taskTypes = const ['Telecall', 'Onsite Visit - Client Location', 'Onsite Visit - Third-Party Location', 'In-House'];
  List<String> _serviceTypes = const ['Free', 'Chargeable'];

  late String? _technician = widget.task['task_allotted_to']?.toString();
  late DateTime? _visitDate = Fmt.parseDate(widget.task['scheduled_visit_date'] ?? widget.task['task_approved_date']);
  late String _approveTaskType = '${widget.task['task_type'] ?? 'In-House'}';
  late String _approveServiceType = '${widget.task['service_type'] ?? 'Free'}';

  late bool _collected = '${widget.task['payment_status'] ?? ''}'.toLowerCase() == 'paid';
  late String _mode = '${widget.task['payment_mode'] ?? 'Company Acc'}';
  late String? _screenshotUrl = widget.task['payment_screenshot']?.toString();
  String? _error;

  bool get _isReopen => normalizeTaskStatus(widget.task['status']) == 'Cancel';
  bool get _chargeable => isChargeableTask(widget.task);

  @override
  void initState() {
    super.initState();
    fetchTechnicianNames(widget.ctx).then((v) {
      if (mounted) setState(() => _technicians = v);
    });
    FormKit.options(widget.ctx.api, 'technical_task.task_type', _taskTypes).then((v) {
      if (!mounted) return;
      final merged = {...v, if (_approveTaskType.isNotEmpty) _approveTaskType}.toList();
      setState(() => _taskTypes = merged);
    });
    FormKit.options(widget.ctx.api, 'technical_task.service_type', _serviceTypes).then((v) {
      if (!mounted) return;
      final merged = {...v, if (_approveServiceType.isNotEmpty) _approveServiceType}.toList();
      setState(() => _serviceTypes = merged);
    });
  }

  @override
  void dispose() {
    _remarks.dispose();
    _amount.dispose();
    _approveAmount.dispose();
    _approveTerms.dispose();
    super.dispose();
  }

  void _submit() {
    final remarks = _remarks.text.trim();
    final t = widget.target;

    if (t == 'Approved' && (_technician == null || _technician!.trim().isEmpty)) {
      setState(() => _error = 'Select the technician (Task Allotted To) before approving.');
      return;
    }
    if (t == 'Approved' && _approveServiceType == 'Chargeable') {
      final ch = double.tryParse(_approveAmount.text.trim());
      if (ch == null || ch <= 0) {
        setState(() => _error = 'Amount is required for chargeable tasks.');
        return;
      }
      if (_approveTerms.text.trim().isEmpty) {
        setState(() => _error = 'Payment terms are required for chargeable tasks.');
        return;
      }
    }
    if (t == 'Cancel' && remarks.isEmpty) {
      setState(() => _error = 'Cancellation remarks are mandatory.');
      return;
    }

    final body = <String, dynamic>{
      'status': t,
      if (remarks.isNotEmpty) 'remarks': remarks,
    };

    if (t == 'Approved') {
      body['task_allotted_to'] = _technician;
      if (!_isReopen) {
        body['task_type'] = _approveTaskType;
        body['service_type'] = _approveServiceType;
        if (_approveServiceType == 'Chargeable') {
          body['service_charge'] = double.parse(_approveAmount.text.trim());
          body['payment_terms'] = _approveTerms.text.trim();
        }
      }
      if (_visitDate != null) {
        body['scheduled_visit_date'] = Fmt.apiDate(_visitDate!);
        if (!_isReopen) body['task_approved_date'] = Fmt.apiDate(_visitDate!);
      }
    } else if (t == 'Cancel') {
      body['cancel_remarks'] = remarks;
    } else if (t == 'Completed' && _chargeable) {
      if (_collected) {
        final amount = double.tryParse(_amount.text.trim());
        if (amount == null || amount <= 0) {
          setState(() => _error = 'Enter the collected amount.');
          return;
        }
        body.addAll({
          'payment_status': 'Paid',
          'payment_collected': true,
          'collected_amount': amount,
          'payment_mode': _mode,
          if (_screenshotUrl != null && _screenshotUrl!.isNotEmpty) 'payment_screenshot': _screenshotUrl,
        });
      } else {
        body.addAll({'payment_status': 'Pending', 'payment_collected': false});
      }
    }

    Navigator.pop(context, body);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    final techChoices = {..._technicians, if ((_technician ?? '').isNotEmpty) _technician!}.toList()..sort();
    final showVisitDate = isTaskOnsiteType(_approveTaskType) || _visitDate != null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            if (t == 'Approved') ...[
              DropdownButtonFormField<String>(
                value: techChoices.contains(_technician) ? _technician : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Task allotted to *',
                  helperText: _technicians.isEmpty ? 'Loading technicians…' : null,
                ),
                items: [for (final n in techChoices) DropdownMenuItem(value: n, child: Text(n, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _technician = v),
              ),
              if (!_isReopen) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _taskTypes.contains(_approveTaskType) ? _approveTaskType : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Task type (Approver override)'),
                  items: [for (final x in _taskTypes) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _approveTaskType = v ?? _approveTaskType),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _serviceTypes.contains(_approveServiceType) ? _approveServiceType : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Service type (Approver override)'),
                  items: [for (final x in _serviceTypes) DropdownMenuItem(value: x, child: Text(x))],
                  onChanged: (v) => setState(() => _approveServiceType = v ?? _approveServiceType),
                ),
                if (_approveServiceType == 'Chargeable') ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _approveAmount,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'Amount *', prefixText: '₹ '),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _approveTerms,
                        decoration: const InputDecoration(labelText: 'Payment terms *'),
                      ),
                    ),
                  ]),
                ],
              ],
              if (showVisitDate) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(_visitDate == null ? 'Scheduled visit date' : 'Visit: ${Fmt.date(_visitDate!.toIso8601String())}'),
                  onPressed: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(
                      context: context,
                      firstDate: now.subtract(const Duration(days: 30)),
                      lastDate: now.add(const Duration(days: 365)),
                      initialDate: _visitDate ?? now,
                    );
                    if (d != null) setState(() => _visitDate = d);
                  },
                ),
              ],
              const SizedBox(height: 12),
            ],
            if (t == 'Completed' && _chargeable) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Payment collected'),
                subtitle: Text('Service charge ${Fmt.money(widget.task['service_charge'])}'),
                value: _collected,
                onChanged: (v) => setState(() => _collected = v),
              ),
              if (_collected) ...[
                TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Collected amount *', prefixText: '₹ '),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'Company Acc', label: Text('Company Acc')),
                    ButtonSegment(value: 'Self collect', label: Text('Self collect')),
                  ],
                  selected: {_mode == 'Self collect' ? 'Self collect' : 'Company Acc'},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                const SizedBox(height: 12),
                PaymentScreenshotField(
                  ctx: widget.ctx,
                  initialUrl: _screenshotUrl,
                  onChanged: (u) => _screenshotUrl = u,
                ),
                const SizedBox(height: 12),
              ],
            ],
            TextField(
              controller: _remarks,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: t == 'Cancel'
                    ? 'Cancellation remarks *'
                    : _isReopen
                        ? 'Reopen / reassign notes'
                        : 'Remarks',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: t == 'Cancel' ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: _submit,
              child: Text(widget.title),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bottom sheet for `POST /technical-tasks/{task_id}/record-payment` (`PaymentsPage.tsx` parity).
Future<bool> showRecordPaymentSheet(
  BuildContext context, {
  required ErpContext ctx,
  required Map<String, dynamic> task,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RecordPaymentSheet(ctx: ctx, task: task),
  );
  return ok == true;
}

class _RecordPaymentSheet extends StatefulWidget {
  const _RecordPaymentSheet({required this.ctx, required this.task});
  final ErpContext ctx;
  final Map<String, dynamic> task;

  @override
  State<_RecordPaymentSheet> createState() => _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends State<_RecordPaymentSheet> {
  static const _modes = [
    'Company Acc',
    'Self collect',
    'UPI / QR',
    'Cheque',
    'Cash',
    'Bank Transfer (NEFT/RTGS)',
  ];

  late final double _total = Fmt.num_(widget.task['service_charge']) ?? 0;
  late final double _paid = Fmt.num_(widget.task['collected_amount']) ?? 0;
  late final double _balance = (_total - _paid) > 0 ? (_total - _paid) : 0;

  late final TextEditingController _amount = TextEditingController(
    text: _balance > 0 ? _balance.toStringAsFixed(_balance == _balance.roundToDouble() ? 0 : 2) : '${_total > 0 ? _total : ''}',
  );
  final TextEditingController _refNo = TextEditingController();
  final TextEditingController _remarks = TextEditingController();

  late String _mode = _modes.contains(widget.task['payment_mode']) ? '${widget.task['payment_mode']}' : _modes.first;
  DateTime _paymentDate = DateTime.now();
  late String? _screenshotUrl = widget.task['payment_screenshot']?.toString();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _refNo.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amt = double.tryParse(_amount.text.trim());
    if (amt == null || amt <= 0) {
      setState(() => _error = 'Enter a valid amount greater than zero.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ctx.api.post('/technical-tasks/${widget.task['id']}/record-payment', body: {
        'amount': amt,
        'payment_mode': _mode,
        'payment_date': Fmt.apiDate(_paymentDate),
        if (_refNo.text.trim().isNotEmpty) 'reference_no': _refNo.text.trim(),
        if (_screenshotUrl != null && _screenshotUrl!.isNotEmpty) 'payment_screenshot': _screenshotUrl,
        if (_remarks.text.trim().isNotEmpty) 'remarks': _remarks.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Record payment · ${Fmt.text(widget.task['company_name'])}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                Expanded(child: _stat('Total', Fmt.money(_total, whole: true), AppColors.slate800)),
                Expanded(child: _stat('Paid', Fmt.money(_paid, whole: true), AppColors.success)),
                Expanded(child: _stat('Due', Fmt.money(_balance, whole: true), AppColors.danger)),
              ]),
            ),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount to collect *', prefixText: '₹ '),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _mode,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Payment mode *'),
              items: [for (final m in _modes) DropdownMenuItem(value: m, child: Text(m))],
              onChanged: (v) => setState(() => _mode = v ?? _mode),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(Fmt.date(_paymentDate.toIso8601String())),
                  onPressed: () async {
                    final now = DateTime.now();
                    final d = await showDatePicker(
                      context: context,
                      firstDate: now.subtract(const Duration(days: 365)),
                      lastDate: now.add(const Duration(days: 30)),
                      initialDate: _paymentDate,
                    );
                    if (d != null) setState(() => _paymentDate = d);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _refNo,
                  decoration: const InputDecoration(labelText: 'UTR / Cheque / Ref no', isDense: true),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            PaymentScreenshotField(
              ctx: widget.ctx,
              initialUrl: _screenshotUrl,
              onChanged: (u) => _screenshotUrl = u,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _remarks,
              minLines: 2,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Payment notes / remarks'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving payment…' : 'Save payment'),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _stat(String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.slate500)),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
      ]);
}
