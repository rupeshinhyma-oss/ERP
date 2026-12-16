import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/workflow.dart';
import '../../auth/state/session_state.dart';

/// "Move to …" buttons for a document driven by [WorkflowRules].
class WorkflowActions extends StatelessWidget {
  const WorkflowActions({super.key, required this.ctx, required this.rules, required this.current, required this.adminPermission, required this.onMove});
  final ErpContext ctx;
  final WorkflowRules? rules;
  final String current;
  final String adminPermission;
  final void Function(String target) onMove;

  @override
  Widget build(BuildContext context) {
    final r = rules;
    if (r == null) return const SizedBox.shrink();
    final targets = r.next(current).where((t) => r.allowed(ctx, current, t, adminPermission: adminPermission)).toList();
    if (targets.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final t in targets)
          FilledButton.tonalIcon(
            style: t.contains('cancel') ? FilledButton.styleFrom(foregroundColor: AppColors.danger) : null,
            icon: Icon(t.contains('cancel') ? Icons.cancel_outlined : Icons.arrow_forward),
            label: Text(r.label(t)),
            onPressed: () => onMove(t),
          ),
      ]),
    );
  }
}

/// Sale-order stage change with the documents each stage needs (service.update_status rules):
/// PO at Sales Confirmed, invoice no + Tally bill + E-way bill at Acc. Confirmed,
/// gatepass details at Gatepass Created, LR no / file at LR, reason for cancellations.
Future<bool> moveSaleOrder(BuildContext context, ErpContext ctx, Map<String, dynamic> order, WorkflowRules rules, String target) async {
  final current = '${order['status']}';
  final body = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _SaleOrderMoveSheet(ctx: ctx, order: order, target: target, title: rules.label(target), reasonRequired: rules.reasonRequired(current, target)),
  );
  if (body == null || !context.mounted) return false;
  try {
    await ctx.api.patch('/sales/orders/${order['id']}/status', body: body);
    if (context.mounted) showSnack(context, 'Moved to ${rules.label(target)}.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

class _SaleOrderMoveSheet extends StatefulWidget {
  const _SaleOrderMoveSheet({required this.ctx, required this.order, required this.target, required this.title, required this.reasonRequired});
  final ErpContext ctx;
  final Map<String, dynamic> order;
  final String target;
  final String title;
  final bool reasonRequired;
  @override
  State<_SaleOrderMoveSheet> createState() => _SaleOrderMoveSheetState();
}

class _SaleOrderMoveSheetState extends State<_SaleOrderMoveSheet> {
  final _remarks = TextEditingController();
  final _invoiceNo = TextEditingController();
  final _gatepassNo = TextEditingController();
  final _handledBy = TextEditingController();
  final _lrNo = TextEditingController();
  DateTime _date = DateTime.now();
  bool _eway = false;
  UploadedFile? _po, _tally, _ewayFile, _lr;
  final List<Map<String, dynamic>> _media = [];
  bool _uploadingMedia = false;
  String? _error;

  String get t => widget.target;

  @override
  void initState() {
    super.initState();
    _invoiceNo.text = '${widget.order['invoice_no'] ?? ''}';
    _handledBy.text = widget.ctx.profile?.bestName ?? '';
    if (t == 'gatepass_created') {
      widget.ctx.api.get('/sales/next-gatepass-no').then((d) {
        if (mounted && d is Map && _gatepassNo.text.isEmpty) setState(() => _gatepassNo.text = '${d['gatepass_no'] ?? ''}');
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    for (final c in [_remarks, _invoiceNo, _gatepassNo, _handledBy, _lrNo]) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final remarks = _remarks.text.trim();
    if (widget.reasonRequired && remarks.isEmpty) return setState(() => _error = 'A reason is required.');
    final body = <String, dynamic>{'status': t, if (remarks.isNotEmpty) 'remarks': remarks};
    switch (t) {
      case 'sales_confirmed':
        if (_po != null) body.addAll({'po_file_url': _po!.url, 'po_file_name': _po!.name});
      case 'acc_confirmed':
        if (_invoiceNo.text.trim().isEmpty) return setState(() => _error = 'Invoice number is required to confirm an order at the accounts stage.');
        if (_eway && _ewayFile == null) return setState(() => _error = 'E-Way Bill file is required when E-Way Bill is set to Yes.');
        body.addAll({
          'invoice_no': _invoiceNo.text.trim(),
          'invoice_date': Fmt.apiDate(_date),
          'eway_bill': _eway ? 'Yes' : 'No',
          if (_tally != null) ...{'tally_bill_url': _tally!.url, 'tally_bill_name': _tally!.name},
          if (_ewayFile != null) ...{'eway_bill_url': _ewayFile!.url, 'eway_bill_name': _ewayFile!.name},
        });
      case 'gatepass_created':
        body.addAll({
          'gatepass': 'Yes',
          if (_gatepassNo.text.trim().isNotEmpty) 'gatepass_no': _gatepassNo.text.trim(),
          'gatepass_date': Fmt.apiDate(_date),
          if (_handledBy.text.trim().isNotEmpty) 'gatepass_handled_by': _handledBy.text.trim(),
        });
      case 'dispatched':
        if (_media.isNotEmpty) body['dispatch_media'] = _media;
      case 'lr':
        if (_lrNo.text.trim().isEmpty && _lr == null) return setState(() => _error = 'The LR file or LR number is required to complete the order.');
        body.addAll({
          if (_lrNo.text.trim().isNotEmpty) 'lr_no': _lrNo.text.trim(),
          'lr_date': Fmt.apiDate(_date),
          if (_lr != null) ...{'lr_file_url': _lr!.url, 'lr_file_name': _lr!.name},
        });
    }
    Navigator.pop(context, body);
  }

  Widget _dateButton(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.event),
          label: Text('$label: ${Fmt.date(_date.toIso8601String())}'),
          onPressed: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, firstDate: DateTime(now.year - 1), lastDate: now.add(const Duration(days: 60)), initialDate: _date);
            if (d != null) setState(() => _date = d);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final api = widget.ctx.api;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Move to ${widget.title}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            Text('Order ${widget.order['order_no'] ?? ''} · ${widget.order['company_name'] ?? ''}', style: const TextStyle(color: AppColors.slate500)),
            const SizedBox(height: 12),
            if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
            if (t == 'sales_confirmed') UploadField(label: 'Attach PO (optional)', api: api, endpoint: '/sales/upload-po', onChanged: (f) => _po = f),
            if (t == 'acc_confirmed') ...[
              TextField(controller: _invoiceNo, decoration: const InputDecoration(labelText: 'Invoice no *')),
              const SizedBox(height: 12),
              _dateButton('Invoice date'),
              UploadField(label: 'Attach Tally bill', api: api, endpoint: '/sales/upload-tally-bill', onChanged: (f) => _tally = f),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('E-Way Bill'), value: _eway, onChanged: (v) => setState(() => _eway = v)),
              if (_eway) UploadField(label: 'Attach E-Way Bill', required: true, api: api, endpoint: '/sales/upload-eway-bill', onChanged: (f) => _ewayFile = f),
            ],
            if (t == 'gatepass_created') ...[
              TextField(controller: _gatepassNo, decoration: const InputDecoration(labelText: 'Gatepass no')),
              const SizedBox(height: 12),
              _dateButton('Gatepass date'),
              TextField(controller: _handledBy, decoration: const InputDecoration(labelText: 'Handled by')),
              const SizedBox(height: 12),
            ],
            if (t == 'dispatched') ...[
              OutlinedButton.icon(
                icon: _uploadingMedia ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_a_photo_outlined),
                label: Text(_media.isEmpty ? 'Add dispatch photos / video' : '${_media.length} file(s) attached · add more'),
                onPressed: _uploadingMedia
                    ? null
                    : () async {
                        setState(() => _uploadingMedia = true);
                        try {
                          final up = await pickAndUploadMedia(context, api, '/sales/upload-dispatch-media');
                          setState(() => _media.addAll(up));
                        } on ApiException catch (e) {
                          setState(() => _error = e.message);
                        } finally {
                          if (mounted) setState(() => _uploadingMedia = false);
                        }
                      },
              ),
              const SizedBox(height: 12),
            ],
            if (t == 'lr') ...[
              TextField(controller: _lrNo, decoration: const InputDecoration(labelText: 'LR no')),
              const SizedBox(height: 12),
              _dateButton('LR date'),
              UploadField(label: 'Attach LR', api: api, endpoint: '/sales/upload-lr', onChanged: (f) => _lr = f),
            ],
            TextField(
              controller: _remarks,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: widget.reasonRequired ? 'Reason *' : 'Remarks'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: t.contains('cancel') ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: _submit,
              child: Text('Move to ${widget.title}'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Proforma stage change: PATCH /proforma-invoice/{id}/status {status, reason}.
Future<bool> moveProforma(BuildContext context, ErpContext ctx, Map<String, dynamic> pi, WorkflowRules rules, String target) async {
  final current = '${pi['status']}';
  final needReason = rules.reasonRequired(current, target);
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Move to ${rules.label(target)}?'),
      content: TextField(controller: reason, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: needReason ? 'Reason *' : 'Reason (optional)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Back')),
        FilledButton(
          onPressed: () {
            if (needReason && reason.text.trim().isEmpty) return;
            Navigator.pop(c, true);
          },
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  final text = reason.text.trim();
  reason.dispose();
  if (ok != true || !context.mounted) return false;
  try {
    await ctx.api.patch('/proforma-invoice/${pi['id']}/status', body: {'status': target, if (text.isNotEmpty) 'reason': text});
    if (context.mounted) showSnack(context, 'Moved to ${rules.label(target)}.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Generic rules-driven move: PATCH {path}/status {status, reason}. Used by purchases.
Future<bool> moveByRules(BuildContext context, ErpContext ctx, String path, Map<String, dynamic> doc, WorkflowRules rules, String target) async {
  final current = '${doc['status']}'.toLowerCase();
  final needReason = rules.reasonRequired(current, target);
  final reason = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Move to ${rules.label(target)}?'),
      content: TextField(controller: reason, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: needReason ? 'Reason *' : 'Reason (optional)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Back')),
        FilledButton(onPressed: () => Navigator.pop(c, !needReason || reason.text.trim().isNotEmpty), child: const Text('Confirm')),
      ],
    ),
  );
  final text = reason.text.trim();
  reason.dispose();
  if (ok != true || !context.mounted) return false;
  try {
    await ctx.api.patch('$path/status', body: {'status': target, if (text.isNotEmpty) 'reason': text});
    if (context.mounted) showSnack(context, 'Moved to ${rules.label(target)}.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}
