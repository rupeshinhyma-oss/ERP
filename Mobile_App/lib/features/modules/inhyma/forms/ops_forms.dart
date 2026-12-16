import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../auth/state/session_state.dart';
import 'sales_forms.dart';

const _warehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

/// New stock transfer (POST /inventory/stock-transfer): from / to warehouse, date-time, status, products.
class StockTransferFormScreen extends StatefulWidget {
  const StockTransferFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StockTransferFormScreen> createState() => _StockTransferFormScreenState();
}

class _StockTransferFormScreenState extends State<StockTransferFormScreen> {
  String from = 'Mumbai';
  String to = 'Ahmedabad';
  String status = 'Pending';
  final remarks = TextEditingController();
  final lines = <SaleLine>[];
  final Map<SaleLine, String> categories = {};

  @override
  void dispose() {
    remarks.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (from == to) throw ApiException(message: 'From and To warehouse must be different.');
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    final items = [
      for (final l in lines)
        {
          'product_name': l.name,
          'product_code': l.code ?? '-',
          'category': categories[l] ?? 'Machines',
          'quantity': l.qty,
          'uom': l.uom ?? 'NOS',
          'rate': l.rate,
          'amount': l.qty * l.rate,
        }
    ];
    await widget.ctx.api.post('/inventory/stock-transfer', body: {
      'transfer_date': DateFormat('dd-MM-yyyy hh:mm a').format(DateTime.now()),
      'from_warehouse': from,
      'to_warehouse': to,
      'status': status,
      'added_by': widget.ctx.profile?.bestName,
      'total_amount': items.fold<double>(0, (s, i) => s + (i['amount'] as double)),
      if (FormKit.v(remarks) != null) 'remarks': FormKit.v(remarks),
      'items': items,
    });
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New stock transfer',
        saveLabel: 'Create transfer',
        onSave: _save,
        children: [
          FormKit.dropdown<String>('From warehouse', from, _warehouses, (v) => setState(() => from = v ?? from), required: true),
          FormKit.dropdown<String>('To warehouse', to, _warehouses, (v) => setState(() => to = v ?? to), required: true),
          FormKit.dropdown<String>('Status', status, const {'Pending': 'Pending (move stock later)', 'Received': 'Received (move stock now)'}, (v) => setState(() => status = v ?? status)),
          FormKit.section('Products'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, onChanged: () => setState(() {})),
          FormKit.text(remarks, 'Remarks', lines: 2),
        ],
      );
}

/// Record what came back on a technician gatepass (POST /technician-operations/gatepasses/{id}/return):
/// per part — returned good / defective, consumed (billed or warranty) — like the web reconciliation.
Future<bool> recordGatepassReturn(BuildContext context, ErpContext ctx, Map<String, dynamic> gatepass) async {
  final items = (gatepass['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  final returned = {for (final i in items) '${i['id']}': TextEditingController(text: '')};
  final consumed = {for (final i in items) '${i['id']}': TextEditingController(text: '')};
  final status = {for (final i in items) '${i['id']}': 'RETURNED_GOOD'};
  final notes = TextEditingController();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Return for ${gatepass['gatepass_number'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 8),
              for (final i in items) ...[
                const Divider(),
                Text('${i['product_name']}  (issued ${Fmt.qty(i['quantity_issued'])} ${i['uom'] ?? ''})', style: const TextStyle(fontWeight: FontWeight.w600)),
                Row(children: [
                  Expanded(child: TextField(controller: returned['${i['id']}'], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Returned', isDense: true))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: consumed['${i['id']}'], keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Consumed', isDense: true))),
                ]),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: status['${i['id']}'],
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Result', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'RETURNED_GOOD', child: Text('Returned – good')),
                    DropdownMenuItem(value: 'RETURNED_DEFECTIVE', child: Text('Returned – defective')),
                    DropdownMenuItem(value: 'CONSUMED_BILLED', child: Text('Consumed – to bill')),
                    DropdownMenuItem(value: 'CONSUMED_WARRANTY', child: Text('Consumed – warranty')),
                  ],
                  onChanged: (v) => setS(() => status['${i['id']}'] = v ?? 'RETURNED_GOOD'),
                ),
              ],
              const SizedBox(height: 12),
              TextField(controller: notes, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes')),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save return')),
            ]),
          ),
        ),
      ),
    ),
  );
  final body = {
    if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
    'items': [
      for (final i in items)
        {
          'item_id': '${i['id']}',
          'quantity_returned': double.tryParse(returned['${i['id']}']!.text.trim()) ?? 0,
          'quantity_consumed': double.tryParse(consumed['${i['id']}']!.text.trim()) ?? 0,
          'item_status': status['${i['id']}'],
          'is_warranty_covered': status['${i['id']}'] == 'CONSUMED_WARRANTY',
        }
    ],
  };
  for (final c in [...returned.values, ...consumed.values, notes]) {
    c.dispose();
  }
  if (ok != true) return false;
  try {
    await ctx.api.post('/technician-operations/gatepasses/${gatepass['id']}/return', body: body);
    if (context.mounted) showSnack(context, 'Return recorded.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Link the sale order raised for consumed parts (POST /technician-operations/gatepasses/{id}/link-so).
Future<bool> linkGatepassSaleOrder(BuildContext context, ErpContext ctx, Map<String, dynamic> gatepass) async {
  final picked = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _OrderPicker(ctx: ctx, hint: '${gatepass['customer_name'] ?? ''}'),
  );
  if (picked == null) return false;
  try {
    await ctx.api.post('/technician-operations/gatepasses/${gatepass['id']}/link-so', body: {'sale_order_id': '${picked['id']}', 'sales_order_number': '${picked['order_no']}'});
    if (context.mounted) showSnack(context, 'Sale order ${picked['order_no']} linked.');
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

class _OrderPicker extends StatefulWidget {
  const _OrderPicker({required this.ctx, required this.hint});
  final ErpContext ctx;
  final String hint;
  @override
  State<_OrderPicker> createState() => _OrderPickerState();
}

class _OrderPickerState extends State<_OrderPicker> {
  List<Map<String, dynamic>> _rows = const [];
  late final _q = TextEditingController(text: widget.hint);

  Future<void> _search(String q) async {
    try {
      final d = await widget.ctx.api.get('/sales/orders', query: {'search': q, 'page_size': 25}) as Map;
      if (mounted) setState(() => _rows = (d['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    } on ApiException {
      // keep
    }
  }

  @override
  void initState() {
    super.initState();
    _search(widget.hint);
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(controller: _q, decoration: const InputDecoration(hintText: 'Search order no / company', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search),
            ),
            Expanded(
              child: ListView(children: [
                for (final o in _rows)
                  ListTile(
                    title: Text('${o['order_no']} · ${o['company_name'] ?? o['buyer_name'] ?? ''}'),
                    subtitle: Text('${Fmt.date(o['order_date'])} · ${Fmt.label(o['status'])} · ${Fmt.money(o['total_amount'], whole: true)}'),
                    onTap: () => Navigator.pop(context, o),
                  ),
              ]),
            ),
          ]),
        ),
      );
}
