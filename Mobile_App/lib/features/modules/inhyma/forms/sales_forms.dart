import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../auth/state/session_state.dart';
import 'technical_task_form.dart';

const _warehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

/// One editable line on a PI / SO.  Prices are re-calculated by the server (taxable, GST, totals,
/// below-minimum-price flag); the app shows a preview with the same arithmetic.
class SaleLine {
  SaleLine({required this.name, this.code, this.hsn, this.uom, this.qty = 1, this.rate = 0, this.gst = 18, this.minPrice, this.productId});
  String name;
  String? code;
  String? hsn;
  String? uom;
  double qty;
  double rate;
  double gst;
  double? minPrice;
  String? productId;

  double get taxable => qty * rate;
  double get total => taxable * (1 + gst / 100);
  bool get belowMin => minPrice != null && minPrice! > 0 && rate < minPrice!;

  factory SaleLine.fromStock(Map<String, dynamic> p) => SaleLine(
        name: '${p['product_name'] ?? ''}',
        code: p['product_code']?.toString(),
        hsn: p['hsn_code']?.toString(),
        uom: p['uom']?.toString(),
        gst: Fmt.num_('${p['gst_rate'] ?? ''}'.replaceAll('%', '')) ?? 18,
        rate: Fmt.num_(p['minimum_price']) ?? 0,
        minPrice: Fmt.num_(p['minimum_price']),
        productId: p['product_id']?.toString() ?? p['id']?.toString(),
      );

  factory SaleLine.fromPiItem(Map<String, dynamic> i) => SaleLine(
        name: '${i['product_name'] ?? ''}',
        code: i['product_code']?.toString(),
        hsn: (i['hsn_code'] ?? i['hsn'])?.toString(),
        uom: i['uom']?.toString(),
        qty: Fmt.num_(i['quantity']) ?? 1,
        rate: Fmt.num_(i['rate'] ?? i['unit_price']) ?? 0,
        gst: Fmt.num_(i['gst_percent'] ?? '${i['gst_rate'] ?? ''}'.replaceAll('%', '')) ?? 0,
      );

  Map<String, dynamic> toPi() => {
        'product_name': name,
        if (code != null) 'product_code': code,
        if (hsn != null) 'hsn_code': hsn,
        if (uom != null) 'uom': uom,
        'quantity': qty,
        'rate': rate,
        'unit_price': rate,
        'gst_percent': gst,
        'gst_rate': '${gst % 1 == 0 ? gst.toInt() : gst}%',
        'amount': taxable,
        'taxable_amount': taxable,
      };

  Map<String, dynamic> toSo() => {
        'product_name': name,
        if (productId != null && RegExp(r'^[0-9a-f-]{36}$').hasMatch(productId!)) 'product_id': productId,
        if (code != null) 'product_code': code,
        if (hsn != null) 'hsn_code': hsn,
        if (uom != null) 'uom': uom,
        'quantity': qty,
        'unit_rate': rate,
        'unit_price': rate,
        'tax_percent': gst,
        'gst_percent': gst,
        'tax_amount': taxable * gst / 100,
        'item_total': total,
      };
}

/// Product picker over GET /inventory/product-stock: shows stock per warehouse and the minimum price.
class ProductPickerSheet extends StatefulWidget {
  const ProductPickerSheet({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<ProductPickerSheet> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = false;

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final d = await widget.ctx.api.get('/inventory/product-stock', query: {'search': q, 'limit': 30}) as Map;
      if (mounted) setState(() => _rows = (d['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    } on ApiException {
      // keep
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search product / code', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(children: [
                for (final p in _rows)
                  ListTile(
                    title: Text('${p['product_name'] ?? ''}'),
                    subtitle: Text('${p['product_code'] ?? ''} · Stock ${Fmt.qty(p['total_qty'])} ${p['uom'] ?? ''}'
                        '${p['minimum_price'] != null ? ' · Min ${Fmt.money(p['minimum_price'], whole: true)}' : ''}'),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

/// Editable list of lines with add (product picker), quantity / rate / GST editing, preview totals.
class SaleLinesEditor extends StatefulWidget {
  const SaleLinesEditor({super.key, required this.ctx, required this.lines, required this.onChanged});
  final ErpContext ctx;
  final List<SaleLine> lines;
  final VoidCallback onChanged;
  @override
  State<SaleLinesEditor> createState() => _SaleLinesEditorState();
}

class _SaleLinesEditorState extends State<SaleLinesEditor> {
  Future<void> _edit(SaleLine line) async {
    final qty = TextEditingController(text: Fmt.qty(line.qty).replaceAll(',', ''));
    final rate = TextEditingController(text: line.rate.toStringAsFixed(2));
    final gst = TextEditingController(text: Fmt.qty(line.gst));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(line.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Quantity ${line.uom ?? ''}')),
          TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Rate (ex GST)', helperText: line.minPrice != null ? 'Minimum ${Fmt.money(line.minPrice)}' : null)),
          TextField(controller: gst, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'GST %')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK'))],
      ),
    );
    if (ok == true) {
      setState(() {
        line.qty = (double.tryParse(qty.text.trim()) ?? line.qty).clamp(0.001, 1e9).toDouble();
        line.rate = (double.tryParse(rate.text.trim()) ?? line.rate).clamp(0, 1e12).toDouble();
        line.gst = (double.tryParse(gst.text.trim()) ?? line.gst).clamp(0, 100).toDouble();
      });
      widget.onChanged();
    }
    for (final c in [qty, rate, gst]) {
      c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final taxable = widget.lines.fold<double>(0, (s, l) => s + l.taxable);
    final total = widget.lines.fold<double>(0, (s, l) => s + l.total);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final l in widget.lines)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(l.name),
            subtitle: Text('${Fmt.qty(l.qty)} ${l.uom ?? ''} × ${Fmt.money(l.rate)} + ${Fmt.qty(l.gst)}% = ${Fmt.money(l.total)}'
                '${l.belowMin ? '\nBelow minimum price ${Fmt.money(l.minPrice)}' : ''}', style: TextStyle(color: l.belowMin ? AppColors.warning : null)),
            isThreeLine: l.belowMin,
            onTap: () => _edit(l),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () {
                setState(() => widget.lines.remove(l));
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
          final line = SaleLine.fromStock(p);
          setState(() => widget.lines.add(line));
          widget.onChanged();
          if (mounted) await _edit(line);
        },
      ),
      if (widget.lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: Text('Taxable ${Fmt.money(taxable)}  ·  Total ${Fmt.money(total)} (final figures are calculated by the server)',
              textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
    ]);
  }
}

String _dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

/// New proforma invoice (POST /proforma-invoice): company, warehouse, dates, delivery & payment, addresses, products.
class ProformaFormScreen extends StatefulWidget {
  const ProformaFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ProformaFormScreen> createState() => _ProformaFormScreenState();
}

class _ProformaFormScreenState extends State<ProformaFormScreen> {
  final company = TextEditingController();
  final city = TextEditingController();
  final state = TextEditingController();
  late final salesPerson = TextEditingController(text: widget.ctx.profile?.bestName);
  final leadSource = TextEditingController();
  final paymentTerms = TextEditingController(text: '100% Before Dispatch');
  final transport = TextEditingController();
  final destination = TextEditingController();
  final deliveryCharge = TextEditingController();
  final billing = TextEditingController();
  final shipping = TextEditingController();
  final remark = TextEditingController();
  String warehouse = 'Mumbai';
  String deliveryType = 'To Pay';
  DateTime date = DateTime.now();
  DateTime? expected;
  final lines = <SaleLine>[];

  @override
  void dispose() {
    for (final c in [company, city, state, salesPerson, leadSource, paymentTerms, transport, destination, deliveryCharge, billing, shipping, remark]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    await widget.ctx.api.post('/proforma-invoice', body: {
      'proforma_date': _dmy(date),
      if (expected != null) 'expected_delivery_date': _dmy(expected!),
      'warehouse': warehouse,
      'company_name': company.text.trim(),
      'city': FormKit.v(city),
      'state': FormKit.v(state),
      'sales_person': FormKit.v(salesPerson),
      'lead_source': FormKit.v(leadSource),
      'payment_terms': FormKit.v(paymentTerms),
      'transport_name': FormKit.v(transport),
      'transport_destination': FormKit.v(destination),
      'delivery_type': deliveryType,
      'delivery_charge': FormKit.v(deliveryCharge),
      'billing_address': FormKit.v(billing),
      'shipping_address': FormKit.v(shipping) ?? FormKit.v(billing),
      'remark': FormKit.v(remark),
      'items': lines.map((l) => l.toPi()).toList(),
    }..removeWhere((_, v) => v == null));
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New proforma invoice',
        saveLabel: 'Create PI',
        onSave: _save,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(company, 'Company', required: true)),
            IconButton(
              tooltip: 'Pick from Companies',
              icon: const Icon(Icons.search),
              onPressed: () async {
                final c = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => CompanyPickerSheet(ctx: widget.ctx));
                if (c == null) return;
                setState(() {
                  company.text = '${c['company_name'] ?? ''}';
                  if (billing.text.isEmpty) billing.text = [c['address'], c['area'], c['town'], c['district'], c['pincode']].where((e) => e != null && '$e'.isNotEmpty).join(', ');
                  if (city.text.isEmpty) city.text = '${c['town'] ?? c['district'] ?? ''}';
                });
              },
            ),
          ]),
          FormKit.text(city, 'City'),
          FormKit.text(state, 'State'),
          FormKit.dropdown<String>('Warehouse', warehouse, _warehouses, (v) => setState(() => warehouse = v ?? warehouse), required: true),
          FormKit.date(context, 'PI date', date, (d) => setState(() => date = d ?? date)),
          FormKit.date(context, 'Expected dispatch', expected, (d) => setState(() => expected = d)),
          FormKit.text(salesPerson, 'Sales person'),
          FormKit.text(leadSource, 'Lead source'),
          FormKit.section('Products'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, onChanged: () => setState(() {})),
          FormKit.section('Delivery & payment'),
          FormKit.text(paymentTerms, 'Payment terms'),
          FormKit.dropdown<String>('Delivery type', deliveryType, const {'To Pay': 'To Pay', 'Paid': 'Paid', 'Door Delivery': 'Door Delivery', 'Self Pickup': 'Self Pickup'}, (v) => setState(() => deliveryType = v ?? deliveryType)),
          FormKit.text(deliveryCharge, 'Delivery charge', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          FormKit.text(transport, 'Transport name'),
          FormKit.text(destination, 'Transport destination'),
          FormKit.text(billing, 'Billing address', lines: 2),
          FormKit.text(shipping, 'Shipping address (blank = billing)', lines: 2),
          FormKit.text(remark, 'Remark', lines: 2),
        ],
      );
}

/// New sale order (POST /sales/orders), normally from a confirmed PI (everything pre-filled, quantities
/// editable), or blank when the order has no PI.
class SaleOrderFormScreen extends StatefulWidget {
  const SaleOrderFormScreen({super.key, required this.ctx, this.fromPi});
  final ErpContext ctx;
  final Map<String, dynamic>? fromPi;
  @override
  State<SaleOrderFormScreen> createState() => _SaleOrderFormScreenState();
}

class _SaleOrderFormScreenState extends State<SaleOrderFormScreen> {
  Map<String, dynamic>? pi;
  final buyer = TextEditingController();
  final city = TextEditingController();
  final state = TextEditingController();
  final salesPerson = TextEditingController();
  final paymentTerms = TextEditingController();
  final destination = TextEditingController();
  final deliveryCharge = TextEditingController();
  final billing = TextEditingController();
  final shipping = TextEditingController();
  final remarks = TextEditingController();
  String warehouse = 'Mumbai';
  String? deliveryType;
  DateTime date = DateTime.now();
  DateTime? delivery;
  final lines = <SaleLine>[];

  @override
  void initState() {
    super.initState();
    salesPerson.text = widget.ctx.profile?.bestName ?? '';
    if (widget.fromPi != null) _applyPi(widget.fromPi!);
  }

  void _applyPi(Map<String, dynamic> p) {
    pi = p;
    buyer.text = '${p['company_name'] ?? ''}';
    city.text = '${p['city'] ?? ''}';
    state.text = '${p['state'] ?? ''}';
    salesPerson.text = '${p['sales_person'] ?? salesPerson.text}';
    paymentTerms.text = '${p['payment_terms'] ?? ''}';
    destination.text = '${p['transport_destination'] ?? p['transport_name'] ?? ''}';
    deliveryCharge.text = '${p['delivery_charge'] ?? ''}';
    billing.text = '${p['billing_address'] ?? ''}';
    shipping.text = '${p['shipping_address'] ?? ''}';
    warehouse = _warehouses.containsKey(p['warehouse']) ? '${p['warehouse']}' : warehouse;
    deliveryType = p['delivery_type']?.toString();
    delivery = Fmt.parseDate(p['expected_delivery_date']);
    lines
      ..clear()
      ..addAll((p['items'] as List? ?? const []).whereType<Map>().where((i) => i['is_additional_charge'] != true).map((i) => SaleLine.fromPiItem(Map<String, dynamic>.from(i))));
  }

  Future<void> _pickPi() async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _PiPicker(ctx: widget.ctx));
    if (picked == null) return;
    try {
      final full = Map<String, dynamic>.from(await widget.ctx.api.get('/proforma-invoice/${picked['id']}') as Map);
      setState(() => _applyPi(full));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  void dispose() {
    for (final c in [buyer, city, state, salesPerson, paymentTerms, destination, deliveryCharge, billing, shipping, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    await widget.ctx.api.post('/sales/orders', body: {
      'buyer_name': buyer.text.trim(),
      'company_name': buyer.text.trim(),
      'warehouse': warehouse,
      if (pi != null) 'proforma_no': pi!['proforma_no'],
      if (pi != null && pi!['id'] != null) 'proforma_id': '${pi!['id']}',
      'city': FormKit.v(city),
      'state': FormKit.v(state),
      'sales_person': FormKit.v(salesPerson),
      'billing_address': FormKit.v(billing),
      'shipping_address': FormKit.v(shipping) ?? FormKit.v(billing),
      'payment_terms': FormKit.v(paymentTerms),
      'transport_destination': FormKit.v(destination),
      'delivery_type': deliveryType,
      'delivery_charge': FormKit.v(deliveryCharge),
      'booking_remarks': FormKit.v(remarks),
      if (pi?['terms_and_conditions'] != null) 'terms_and_conditions': pi!['terms_and_conditions'],
      'order_date': Fmt.apiDate(date),
      if (delivery != null) 'delivery_date': Fmt.apiDate(delivery!),
      'currency': 'INR',
      'items': lines.map((l) => l.toSo()).toList(),
    }..removeWhere((_, v) => v == null));
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New sale order',
        saveLabel: 'Create sale order',
        onSave: _save,
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(pi == null ? 'Create from a proforma invoice' : 'From PI ${pi!['proforma_no'] ?? ''}'),
              subtitle: Text(pi == null ? 'Copies company, addresses, terms and products' : 'Tap to choose another PI'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickPi,
            ),
          ),
          const SizedBox(height: 12),
          FormKit.text(buyer, 'Buyer / company', required: true),
          FormKit.dropdown<String>('Warehouse', warehouse, _warehouses, (v) => setState(() => warehouse = v ?? warehouse), required: true),
          FormKit.date(context, 'Order date', date, (d) => setState(() => date = d ?? date)),
          FormKit.date(context, 'Delivery date', delivery, (d) => setState(() => delivery = d)),
          FormKit.text(city, 'City'),
          FormKit.text(state, 'State'),
          FormKit.text(salesPerson, 'Sales person'),
          FormKit.section('Products'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, onChanged: () => setState(() {})),
          FormKit.section('Delivery & payment'),
          FormKit.text(paymentTerms, 'Payment terms'),
          FormKit.dropdown<String>('Delivery type', deliveryType, {for (final t in {'To Pay', 'Paid', 'Door Delivery', 'Self Pickup', if (deliveryType != null) deliveryType!}) t: t}, (v) => setState(() => deliveryType = v)),
          FormKit.text(deliveryCharge, 'Delivery charge', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          FormKit.text(destination, 'Transport / destination'),
          FormKit.text(billing, 'Billing address', lines: 2),
          FormKit.text(shipping, 'Shipping address (blank = billing)', lines: 2),
          FormKit.text(remarks, 'Booking remarks', lines: 2),
        ],
      );
}

class _PiPicker extends StatefulWidget {
  const _PiPicker({required this.ctx});
  final ErpContext ctx;
  @override
  State<_PiPicker> createState() => _PiPickerState();
}

class _PiPickerState extends State<_PiPicker> {
  List<Map<String, dynamic>> _rows = const [];

  Future<void> _search(String q) async {
    try {
      final body = await widget.ctx.api.getEnvelope('/proforma-invoice/list', query: {'status': 'confirmed', 'search': q, 'limit': 30});
      final data = body['data'] is Map ? body['data'] as Map : const {};
      if (mounted) setState(() => _rows = (data['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
    } on ApiException {
      // keep
    }
  }

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text('Confirmed proforma invoices', style: TextStyle(fontWeight: FontWeight.w700))),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(decoration: const InputDecoration(hintText: 'Search PI no / company', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search),
            ),
            Expanded(
              child: ListView(children: [
                for (final p in _rows)
                  ListTile(
                    title: Text('${p['proforma_no']} · ${p['company_name'] ?? ''}'),
                    subtitle: Text('${Fmt.date(p['proforma_date'])} · ${Fmt.money(p['amount_inc_gst'], whole: true)} · ${p['warehouse'] ?? ''}'),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

/// Deleted / cancelled orders report with restore (GET /sales/deleted-orders, POST …/{id}/restore).
class DeletedOrdersScreen extends StatefulWidget {
  const DeletedOrdersScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<DeletedOrdersScreen> createState() => _DeletedOrdersScreenState();
}

class _DeletedOrdersScreenState extends State<DeletedOrdersScreen> {
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Deleted orders')),
        body: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async {
            final d = await widget.ctx.api.get('/sales/deleted-orders', query: {'limit': 200});
            final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
            return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No deleted orders'))),
            for (final o in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RecordCard(
                  title: '${Fmt.text(o['order_no'] ?? o['proforma_no'])} · ${Fmt.text(o['company_name'] ?? o['buyer_name'])}',
                  trailing: Text(Fmt.money(o['total_amount'] ?? o['amount_inc_gst'], whole: true), style: const TextStyle(fontWeight: FontWeight.w700)),
                  lines: [
                    MetaLine(Icons.delete_outline, 'Deleted ${Fmt.dateTime(o['deleted_at'] ?? o['updated_at'])}${o['deleted_by'] != null ? ' by ${o['deleted_by']}' : ''}'),
                    if (o['cancel_reason'] != null || o['delete_reason'] != null) MetaLine(Icons.notes, '${o['cancel_reason'] ?? o['delete_reason']}'),
                    if (o['sales_person'] != null) MetaLine(Icons.person_outline, '${o['sales_person']}'),
                  ],
                  footer: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore'),
                      onPressed: () async {
                        try {
                          await widget.ctx.api.post('/sales/deleted-orders/${o['id']}/restore', body: const {});
                          if (mounted) setState(() => _key = UniqueKey());
                        } on ApiException catch (e) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                        }
                      },
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}
