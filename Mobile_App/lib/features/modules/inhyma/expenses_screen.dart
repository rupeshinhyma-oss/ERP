import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/pdf_download.dart';
import '../../auth/state/session_state.dart';

/// Inhyma › HRMS › Expense Management — my claims and (for approvers) the approvals queue;
/// new claim with bill photo, save as draft or submit; submit / delete drafts; approve / reject / reimburse.
/// Endpoints: /hrms/expenses (list, create, submit, approve, reject, reimburse, delete), /hrms/expenses/upload-receipt,
/// /hrms/setup/expense-categories.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  String _view = 'my';
  String _status = '';
  int _tick = 0;

  static const _statuses = <(String, String)>[('', 'All'), ('draft', 'Draft'), ('pending', 'Pending'), ('approved', 'Approved'), ('rejected', 'Rejected'), ('reimbursed', 'Reimbursed')];

  Future<void> _new() async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ExpenseForm(ctx: widget.ctx));
    if (ok == true) setState(() => _tick++);
  }

  Future<void> _act(Map<String, dynamic> e, String action) async {
    Map<String, dynamic>? body;
    if (action == 'reject' || action == 'reimburse') {
      final c = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(action == 'reject' ? 'Reject claim' : 'Mark reimbursed'),
          content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: action == 'reject' ? 'Rejection reason *' : 'Notes (optional)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
            FilledButton(onPressed: () => Navigator.pop(d, action != 'reject' || c.text.trim().isNotEmpty), child: const Text('Confirm')),
          ],
        ),
      );
      if (ok != true) return;
      body = action == 'reject' ? {'rejection_reason': c.text.trim()} : {if (c.text.trim().isNotEmpty) 'notes': c.text.trim()};
      c.dispose();
    }
    try {
      if (action == 'delete') {
        await widget.ctx.api.delete('/hrms/expenses/${e['id']}');
      } else {
        await widget.ctx.api.post('/hrms/expenses/${e['id']}/$action', body: body ?? const {});
      }
      if (mounted) {
        showSnack(context, 'Done.');
        setState(() => _tick++);
      }
    } on ApiException catch (err) {
      if (mounted) showSnack(context, err.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Expenses')),
      floatingActionButton: _view == 'my' ? FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.add), label: const Text('New claim')) : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_view|$_status|$_tick',
        searchHint: 'Search claims…',
        emptyTitle: 'No expense claims',
        header: Column(children: [
          if (widget.ctx.isHrmsApprover('expenses'))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'my', label: Text('My claims')), ButtonSegment(value: 'approvals', label: Text('Approvals'))],
                selected: {_view},
                onSelectionChanged: (s) => setState(() => _view = s.first),
              ),
            ),
          StageTabs(tabs: [for (final s in _statuses) StageTab(key: s.$1, label: s.$2)], selected: _status, onSelect: (k) => setState(() => _status = k)),
        ]),
        loader: (page, search, cancel) async {
          const size = 30;
          final d = await widget.ctx.api.get('/hrms/expenses', query: {'view_mode': _view, 'search': search, 'status': _status, 'skip': (page - 1) * size, 'limit': size}, cancel: cancel);
          final list = d is List ? d : const [];
          return pageOf(list, page: page, pageSize: size, total: (page - 1) * size + list.length + (list.length == size ? 1 : 0));
        },
        itemBuilder: (context, e) {
          final st = '${e['status'] ?? ''}'.toLowerCase();
          return RecordCard(
            title: '${Fmt.text(e['category'])} · ${Fmt.money(e['amount'], currency: e['currency'])}',
            trailing: StatusChip(st == 'reimbursed' ? 'completed' : st),
            lines: [
              MetaLine(Icons.event_outlined, '${Fmt.date(e['expense_date'])}${e['expense_code'] != null ? '  ·  ${e['expense_code']}' : ''}'),
              if (_view == 'approvals' && e['employee_name'] != null) MetaLine(Icons.person_outline, '${e['employee_name']}'),
              MetaLine(Icons.notes, Fmt.text(e['description'])),
              if (e['rejection_reason'] != null) MetaLine(Icons.block, '${e['rejection_reason']}', color: AppColors.danger),
            ],
            footer: Wrap(spacing: 4, children: [
              if (e['receipt_url'] != null)
                TextButton.icon(icon: const Icon(Icons.receipt_long, size: 18), label: const Text('Bill'), onPressed: () => openServerFile(context, widget.ctx.api, '/hrms/expenses/${e['id']}/receipt', 'receipt_${e['id']}')),
              if (_view == 'my' && st == 'draft') ...[
                TextButton(onPressed: () => _act(e, 'submit'), child: const Text('Submit')),
                TextButton(onPressed: () => _act(e, 'delete'), child: const Text('Delete')),
              ],
              if (_view == 'approvals' && st == 'pending') ...[
                TextButton(onPressed: () => _act(e, 'approve'), child: const Text('Approve')),
                TextButton(onPressed: () => _act(e, 'reject'), child: const Text('Reject')),
              ],
              if (_view == 'approvals' && st == 'approved') TextButton(onPressed: () => _act(e, 'reimburse'), child: const Text('Reimburse')),
            ]),
          );
        },
      ),
    );
  }
}

class _ExpenseForm extends StatefulWidget {
  const _ExpenseForm({required this.ctx});
  final ErpContext ctx;
  @override
  State<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<_ExpenseForm> {
  final _amount = TextEditingController();
  final _desc = TextEditingController();
  List<String> _categories = const [];
  String? _category;
  DateTime _date = DateTime.now();
  UploadedFile? _receipt;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/hrms/setup/expense-categories').then((d) {
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      final names = (list as List).whereType<Map>().where((c) => c['is_active'] != false).map((c) => '${c['name']}').toList();
      if (mounted) setState(() => _categories = names);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _amount.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _save(bool submit) async {
    final amount = double.tryParse(_amount.text.trim());
    if (_category == null || amount == null || amount <= 0 || _desc.text.trim().isEmpty) {
      setState(() => _error = 'Category, an amount above 0 and a description are required.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.ctx.api.post('/hrms/expenses', body: {
        'expense_date': Fmt.apiDate(_date),
        'category': _category,
        'amount': amount,
        'description': _desc.text.trim(),
        if (_receipt != null) ...{'receipt_url': _receipt!.url, 'receipt_filename': _receipt!.name},
        'is_submit': submit,
      });
      if (mounted) Navigator.pop(context, true);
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
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('New expense claim', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 12),
              if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
              DropdownButtonFormField<String>(
                value: _category,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'Category *', helperText: _categories.isEmpty ? 'Loading categories…' : null),
                items: [for (final c in _categories) DropdownMenuItem(value: c, child: Text(c))],
                onChanged: (v) => setState(() => _category = v),
              ),
              const SizedBox(height: 12),
              TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount *', prefixText: '₹ ')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.event),
                label: Text('Date: ${Fmt.date(_date.toIso8601String())}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(context: context, firstDate: now.subtract(const Duration(days: 120)), lastDate: now, initialDate: _date);
                  if (d != null) setState(() => _date = d);
                },
              ),
              const SizedBox(height: 12),
              TextField(controller: _desc, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Description *')),
              const SizedBox(height: 12),
              UploadField(label: 'Attach bill / receipt', api: widget.ctx.api, endpoint: '/hrms/expenses/upload-receipt', onChanged: (f) => _receipt = f),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _saving ? null : () => _save(false), child: const Text('Save draft'))),
                const SizedBox(width: 12),
                Expanded(child: FilledButton(onPressed: _saving ? null : () => _save(true), child: const Text('Submit'))),
              ]),
            ]),
          ),
        ),
      );
}
