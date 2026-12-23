import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/file_upload.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../auth/state/session_state.dart';
import 'sales_forms.dart';

String _dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

const _localWarehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};
const _importWarehouses = {
  'Mumbai Ordered': 'Mumbai Ordered',
  'Ahmedabad Ordered': 'Ahmedabad Ordered',
  'Indore Ordered': 'Indore Ordered',
  'Mumbai Transit': 'Mumbai Transit',
  'Ahmedabad Transit': 'Ahmedabad Transit',
  'Indore Transit': 'Indore Transit',
  'Mumbai': 'Mumbai',
  'Ahmedabad': 'Ahmedabad',
  'Indore': 'Indore',
};

Future<Map<String, dynamic>?> _pickSupplier(BuildContext context, ErpContext ctx) async {
  final rows = await fetchLookup(ctx, '/suppliers', query: {'page_size': 200});
  if (!context.mounted) return null;
  return showSearchPicker(context, title: 'Supplier', rows: rows);
}

class _PurchaseItem {
  _PurchaseItem({required this.name, this.code, this.uom, this.qty = 1, this.rate = 0});
  String name;
  String? code;
  String? uom;
  double qty;
  double rate;
}

class _PurchaseItemsEditor extends StatefulWidget {
  const _PurchaseItemsEditor({required this.ctx, required this.items, required this.rateLabel, required this.onChanged});
  final ErpContext ctx;
  final List<_PurchaseItem> items;
  final String rateLabel;
  final VoidCallback onChanged;
  @override
  State<_PurchaseItemsEditor> createState() => _PurchaseItemsEditorState();
}

class _PurchaseItemsEditorState extends State<_PurchaseItemsEditor> {
  Future<void> _edit(_PurchaseItem it) async {
    final qty = TextEditingController(text: Fmt.qty(it.qty).replaceAll(',', ''));
    final rate = TextEditingController(text: it.rate.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(it.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Quantity ${it.uom ?? ''}')),
          TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: widget.rateLabel)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK'))],
      ),
    );
    if (ok == true) {
      setState(() {
        it.qty = (double.tryParse(qty.text.trim()) ?? it.qty).clamp(0.001, 1e9).toDouble();
        it.rate = (double.tryParse(rate.text.trim()) ?? it.rate).clamp(0, 1e12).toDouble();
      });
      widget.onChanged();
    }
    qty.dispose();
    rate.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final it in widget.items)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(it.name),
              subtitle: Text('${Fmt.qty(it.qty)} ${it.uom ?? ''} × ${it.rate.toStringAsFixed(2)} = ${(it.qty * it.rate).toStringAsFixed(2)}'),
              onTap: () => _edit(it),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () {
                  setState(() => widget.items.remove(it));
                  widget.onChanged();
                },
              ),
            ),
          ),
        OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('Add product'),
          onPressed: () async {
            final p = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => ProductPickerSheet(ctx: widget.ctx));
            if (p == null) return;
            final it = _PurchaseItem(name: '${p['product_name'] ?? ''}', code: p['product_code']?.toString(), uom: p['uom']?.toString(), qty: 1, rate: 0);
            setState(() => widget.items.add(it));
            widget.onChanged();
            if (mounted) await _edit(it);
          },
        ),
      ]);
}

// ============================================================================ Local Purchase Form

class LocalPurchaseFormScreen extends StatefulWidget {
  const LocalPurchaseFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<LocalPurchaseFormScreen> createState() => _LocalPurchaseFormScreenState();
}

class _LocalPurchaseFormScreenState extends State<LocalPurchaseFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  bool get _isEdit => widget.existing != null;

  late final supplier = TextEditingController(text: e['supplier_name']?.toString());
  late String? supplierId = e['supplier_id']?.toString();
  late String warehouse = _localWarehouses.containsKey(e['warehouse']) ? '${e['warehouse']}' : 'Mumbai';
  late final invoiceNo = TextEditingController(text: e['invoice_no']?.toString());
  late DateTime invoiceDate = Fmt.parseDate(e['invoice_date']) ?? DateTime.now();
  late final valEx = TextEditingController(text: e['invoice_value_ex_gst']?.toString() ?? '0');
  late final valInc = TextEditingController(text: e['invoice_value_inc_gst']?.toString() ?? '0');
  late final packFwd = TextEditingController(text: e['packing_forwarding']?.toString() ?? '0');
  late final transport = TextEditingController(text: e['transport']?.toString() ?? '0');
  late final offloading = TextEditingController(text: e['offloading']?.toString() ?? '0');
  late final remarks = TextEditingController(text: e['remarks']?.toString());
  PickedFile? _billFile;
  late final List<_PurchaseItem> items = [
    for (final i in (e['items'] as List? ?? const []).whereType<Map>())
      _PurchaseItem(
        name: '${i['product_name'] ?? ''}',
        code: i['product_code']?.toString(),
        uom: i['uom']?.toString(),
        qty: Fmt.num_(i['quantity']) ?? 1,
        rate: Fmt.num_(i['unit_rate']) ?? 0,
      ),
  ];

  double _d(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  @override
  void dispose() {
    for (final c in [supplier, invoiceNo, valEx, valInc, packFwd, transport, offloading, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (items.isEmpty) throw ApiException(message: 'Add at least one product.');
    final body = {
      'supplier_name': supplier.text.trim(),
      if (supplierId != null && supplierId!.isNotEmpty) 'supplier_id': supplierId,
      'warehouse': warehouse,
      'invoice_no': invoiceNo.text.trim(),
      'invoice_date': _dmy(invoiceDate),
      'invoice_value_ex_gst': _d(valEx),
      'invoice_value_inc_gst': _d(valInc),
      'packing_forwarding': _d(packFwd),
      'transport': _d(transport),
      'offloading': _d(offloading),
      'remarks': FormKit.v(remarks),
      'items': [
        for (final i in items) {'product_name': i.name, if (i.code != null) 'product_code': i.code, if (i.uom != null) 'uom': i.uom, 'quantity': i.qty, 'unit_rate': i.rate},
      ],
    };
    final res = _isEdit
        ? await widget.ctx.api.put('/purchase/local-orders/${e['id']}', body: body)
        : await widget.ctx.api.post('/purchase/local-orders', body: body);
    final id = (res is Map ? res['id'] : null) ?? e['id'];
    if (_billFile != null && id != null) {
      await uploadFile(widget.ctx.api, '/purchase/local-orders/$id/bill', _billFile!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalExp = _d(packFwd) + _d(transport) + _d(offloading);
    final basic = _d(valEx);
    final loadingPct = basic > 0 ? totalExp * 100 / basic : 0.0;
    return FormPage(
      title: _isEdit ? 'Edit local purchase' : 'New local purchase',
      onSave: _save,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(supplier, 'Supplier name', required: true)),
          IconButton(
            tooltip: 'Pick supplier',
            icon: const Icon(Icons.search),
            onPressed: () async {
              final s = await _pickSupplier(context, widget.ctx);
              if (s != null) {
                setState(() {
                  supplierId = s['id']?.toString();
                  supplier.text = '${s['company_name'] ?? ''}';
                });
              }
            },
          ),
        ]),
        FormKit.dropdown<String>('Warehouse', warehouse, _localWarehouses, (v) => setState(() => warehouse = v ?? warehouse), required: true),
        FormKit.text(invoiceNo, 'Invoice no', required: true),
        FormKit.date(context, 'Invoice date', invoiceDate, (d) => setState(() => invoiceDate = d ?? invoiceDate), last: DateTime.now()),
        FormKit.text(valEx, 'Invoice total value (ex GST)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(valInc, 'Invoice total value (inc GST)', keyboard: const TextInputType.numberWithOptions(decimal: true)),
        FormKit.section('Expenses (INR)'),
        FormKit.text(packFwd, 'Packing & forwarding', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(transport, 'Transport', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(offloading, 'Offloading', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('Total expenses: ${Fmt.money(totalExp)}  ·  Loading: ${loadingPct.toStringAsFixed(2)}%', style: const TextStyle(color: AppColors.slate600, fontWeight: FontWeight.w600)),
        ),
        FormKit.section('Items'),
        _PurchaseItemsEditor(ctx: widget.ctx, items: items, rateLabel: 'Unit rate (basic INR)', onChanged: () => setState(() {})),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: Icon(_billFile == null ? Icons.attach_file : Icons.check_circle, color: _billFile == null ? null : Colors.green),
          label: Text(_billFile == null ? 'Attach supplier bill (optional)' : _billFile!.name, overflow: TextOverflow.ellipsis),
          onPressed: () async {
            final f = await pickFile(context);
            if (f != null && mounted) setState(() => _billFile = f);
          },
        ),
        const SizedBox(height: 12),
        FormKit.text(remarks, 'Remarks', lines: 2),
      ],
    );
  }
}

// ============================================================================ Import Purchase Form

class ImportPurchaseFormScreen extends StatefulWidget {
  const ImportPurchaseFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<ImportPurchaseFormScreen> createState() => _ImportPurchaseFormScreenState();
}

class _ImportPurchaseFormScreenState extends State<ImportPurchaseFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  bool get _isEdit => widget.existing != null;

  late final supplier = TextEditingController(text: e['supplier_name']?.toString() ?? 'Yinglima');
  late String? supplierId = e['supplier_id']?.toString();
  late String warehouse = _importWarehouses.containsKey(e['warehouse']) ? '${e['warehouse']}' : 'Mumbai Ordered';
  late final consignmentNo = TextEditingController(text: e['consignment_no']?.toString());
  late DateTime orderedDate = Fmt.parseDate(e['ordered_date']) ?? DateTime.now();
  late DateTime? etdOrigin = Fmt.parseDate(e['etd_origin_date']);
  late DateTime? etaPort = Fmt.parseDate(e['eta_port_date']);
  late DateTime? expArrival = Fmt.parseDate(e['expected_arrival_date']);
  late DateTime? invoiceDate = Fmt.parseDate(e['invoice_date']);
  late final convRate = TextEditingController(text: e['conversion_rate']?.toString() ?? '85');
  late final customsRate = TextEditingController(text: e['customs_conversion_rate']?.toString() ?? '85');
  late final invTotalUsd = TextEditingController(text: e['invoice_total_usd']?.toString() ?? '0');
  late final totalCbm = TextEditingController(text: e['total_cbm']?.toString() ?? '0');
  late final totalDuty = TextEditingController(text: e['total_import_duty']?.toString() ?? '0');
  late final freight = TextEditingController(text: e['freight']?.toString() ?? '0');
  late final insurance = TextEditingController(text: e['insurance']?.toString() ?? '0');
  late final stampDuty = TextEditingController(text: e['stamp_duty']?.toString() ?? '0');
  late final shippingLine = TextEditingController(text: e['shipping_line_charges']?.toString() ?? '0');
  late final cfs = TextEditingController(text: e['cfs_charges']?.toString() ?? '0');
  late final clearing = TextEditingController(text: e['clearing_transport']?.toString() ?? '0');
  late final offloading = TextEditingController(text: e['offloading']?.toString() ?? '0');
  late final misc = TextEditingController(text: e['misc_charges']?.toString() ?? '0');
  late final miscRemarks = TextEditingController(text: e['misc_remarks']?.toString());
  late final remarks = TextEditingController(text: e['remarks']?.toString());
  PickedFile? _billFile;
  late final List<_PurchaseItem> items = [
    for (final i in (e['items'] as List? ?? const []).whereType<Map>())
      _PurchaseItem(
        name: '${i['product_name'] ?? ''}',
        code: i['product_code']?.toString(),
        uom: i['uom']?.toString(),
        qty: Fmt.num_(i['quantity']) ?? 1,
        rate: Fmt.num_(i['unit_rate_usd']) ?? 0,
      ),
  ];

  double _d(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  @override
  void dispose() {
    for (final c in [
      supplier, consignmentNo, convRate, customsRate, invTotalUsd, totalCbm, totalDuty,
      freight, insurance, stampDuty, shippingLine, cfs, clearing, offloading, misc, miscRemarks, remarks,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (items.isEmpty) throw ApiException(message: 'Add at least one product.');
    if (_d(convRate) <= 0 || _d(customsRate) <= 0) throw ApiException(message: 'Conversion rates must be greater than 0.');
    final body = {
      'consignment_no': consignmentNo.text.trim(),
      'supplier_name': supplier.text.trim(),
      if (supplierId != null && supplierId!.isNotEmpty) 'supplier_id': supplierId,
      'warehouse': warehouse,
      'ordered_date': _dmy(orderedDate),
      if (etdOrigin != null) 'etd_origin_date': _dmy(etdOrigin!),
      if (etaPort != null) 'eta_port_date': _dmy(etaPort!),
      if (expArrival != null) 'expected_arrival_date': _dmy(expArrival!),
      if (invoiceDate != null) 'invoice_date': _dmy(invoiceDate!),
      'conversion_rate': _d(convRate),
      'customs_conversion_rate': _d(customsRate),
      'invoice_total_usd': _d(invTotalUsd),
      'total_cbm': _d(totalCbm),
      'total_import_duty': _d(totalDuty),
      'freight': _d(freight),
      'insurance': _d(insurance),
      'stamp_duty': _d(stampDuty),
      'shipping_line_charges': _d(shippingLine),
      'cfs_charges': _d(cfs),
      'clearing_transport': _d(clearing),
      'offloading': _d(offloading),
      'misc_charges': _d(misc),
      'misc_remarks': FormKit.v(miscRemarks),
      'remarks': FormKit.v(remarks),
      'items': [
        for (final i in items) {'product_name': i.name, if (i.code != null) 'product_code': i.code, if (i.uom != null) 'uom': i.uom, 'quantity': i.qty, 'unit_rate_usd': i.rate},
      ],
    };
    final res = _isEdit
        ? await widget.ctx.api.put('/purchase/import-orders/${e['id']}', body: body)
        : await widget.ctx.api.post('/purchase/import-orders', body: body);
    final id = (res is Map ? res['id'] : null) ?? e['id'];
    if (_billFile != null && id != null) {
      await uploadFile(widget.ctx.api, '/purchase/import-orders/$id/bill', _billFile!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalExp = _d(freight) + _d(insurance) + _d(stampDuty) + _d(shippingLine) + _d(cfs) + _d(clearing) + _d(offloading) + _d(misc);
    final invInr = _d(invTotalUsd) * _d(convRate);
    final grossLanding = invInr + totalExp + _d(totalDuty);
    return FormPage(
      title: _isEdit ? 'Edit import purchase' : 'New import purchase',
      onSave: _save,
      children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(supplier, 'Supplier name', required: true)),
          IconButton(
            tooltip: 'Pick supplier',
            icon: const Icon(Icons.search),
            onPressed: () async {
              final s = await _pickSupplier(context, widget.ctx);
              if (s != null) {
                setState(() {
                  supplierId = s['id']?.toString();
                  supplier.text = '${s['company_name'] ?? ''}';
                });
              }
            },
          ),
        ]),
        FormKit.dropdown<String>('Warehouse', warehouse, _importWarehouses, (v) => setState(() => warehouse = v ?? warehouse), required: true),
        FormKit.text(consignmentNo, 'Invoice / consignment no', required: true),
        FormKit.date(context, 'Ordered date', orderedDate, (d) => setState(() => orderedDate = d ?? orderedDate), last: DateTime.now()),
        FormKit.date(context, 'ETD origin date', etdOrigin, (d) => setState(() => etdOrigin = d)),
        FormKit.date(context, 'ETA port date', etaPort, (d) => setState(() => etaPort = d)),
        FormKit.date(context, 'Expected arrival date', expArrival, (d) => setState(() => expArrival = d)),
        FormKit.date(context, 'Invoice date', invoiceDate, (d) => setState(() => invoiceDate = d)),
        FormKit.section('Rates & invoice totals'),
        FormKit.text(convRate, 'Conversion rate (USD → INR)', required: true, keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(customsRate, 'Customs conversion rate', required: true, keyboard: const TextInputType.numberWithOptions(decimal: true)),
        FormKit.text(invTotalUsd, 'Invoice total (USD)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(totalCbm, 'Total CBM', keyboard: const TextInputType.numberWithOptions(decimal: true)),
        FormKit.text(totalDuty, 'Total import duty (INR)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.section('Expenses (INR)'),
        FormKit.text(freight, 'Freight', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(insurance, 'Insurance', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(stampDuty, 'Stamp duty', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(shippingLine, 'Shipping line charges', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(cfs, 'CFS charges', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(clearing, 'Clearing & transport', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(offloading, 'Offloading', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(misc, 'Misc charges', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {})),
        FormKit.text(miscRemarks, 'Misc remarks'),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('Expenses ${Fmt.money(totalExp)}  ·  Gross landing ${Fmt.money(grossLanding)}', style: const TextStyle(color: AppColors.slate600, fontWeight: FontWeight.w600)),
        ),
        FormKit.section('Items'),
        _PurchaseItemsEditor(ctx: widget.ctx, items: items, rateLabel: 'Unit rate (USD)', onChanged: () => setState(() {})),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: Icon(_billFile == null ? Icons.attach_file : Icons.check_circle, color: _billFile == null ? null : Colors.green),
          label: Text(_billFile == null ? 'Attach invoice (optional)' : _billFile!.name, overflow: TextOverflow.ellipsis),
          onPressed: () async {
            final f = await pickFile(context);
            if (f != null && mounted) setState(() => _billFile = f);
          },
        ),
        const SizedBox(height: 12),
        FormKit.text(remarks, 'Remarks', lines: 2),
      ],
    );
  }
}
