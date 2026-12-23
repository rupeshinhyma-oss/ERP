import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../auth/state/session_state.dart';
import 'company_form.dart';
import 'technical_task_form.dart';

const _warehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

/// One editable line on a PI / SO (product or additional charge).
class SaleLine {
  SaleLine({
    required this.name,
    this.code,
    this.hsn,
    this.uom,
    this.qty = 1,
    this.rate = 0,
    this.unitDiscount = 0,
    this.gst = 18,
    this.minPrice,
    this.productId,
    this.isAdditionalCharge = false,
    this.chargeType,
  });

  String name;
  String? code;
  String? hsn;
  String? uom;
  double qty;
  double rate;
  double unitDiscount;
  double gst;
  double? minPrice;
  String? productId;
  bool isAdditionalCharge;
  String? chargeType;

  double get netRate => (rate - unitDiscount).clamp(0, 1e12).toDouble();
  double get taxable => qty * netRate;
  double get gstAmount => taxable * gst / 100;
  double get total => taxable + gstAmount;
  bool get belowMin => !isAdditionalCharge && minPrice != null && minPrice! > 0 && netRate < minPrice!;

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

  factory SaleLine.fromItem(Map<String, dynamic> i) => SaleLine(
        name: '${i['product_name'] ?? i['charge_type'] ?? ''}',
        code: i['product_code']?.toString(),
        hsn: (i['hsn_code'] ?? i['hsn'])?.toString(),
        uom: i['uom']?.toString(),
        qty: Fmt.num_(i['quantity']) ?? 1,
        rate: Fmt.num_(i['rate'] ?? i['unit_price'] ?? i['unit_rate']) ?? 0,
        unitDiscount: Fmt.num_(i['unit_discount']) ?? 0,
        gst: Fmt.num_(i['tax_percent'] ?? i['gst_percent'] ?? '${i['gst_rate'] ?? ''}'.replaceAll('%', '')) ?? 0,
        productId: i['product_id']?.toString(),
        isAdditionalCharge: i['is_additional_charge'] == true,
        chargeType: i['charge_type']?.toString(),
      );

  Map<String, dynamic> toPi() => {
        'product_name': name,
        if (code != null) 'product_code': code,
        if (hsn != null) 'hsn_code': hsn,
        if (uom != null) 'uom': uom,
        'quantity': qty,
        'rate': rate,
        'unit_price': rate,
        'unit_discount': unitDiscount,
        'gst_percent': gst,
        'gst_rate': '${gst % 1 == 0 ? gst.toInt() : gst}%',
        'amount': taxable,
        'taxable_amount': taxable,
        'gst_amount': gstAmount,
        'total': total,
        'is_additional_charge': isAdditionalCharge,
        if (chargeType != null) 'charge_type': chargeType,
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
        'unit_discount': unitDiscount,
        'tax_percent': gst,
        'gst_percent': gst,
        'tax_amount': gstAmount,
        'item_total': total,
        'is_additional_charge': isAdditionalCharge,
        if (chargeType != null) 'charge_type': chargeType,
      };
}

/// Product picker over GET /inventory/product-stock: shows stock in the selected warehouse and min price.
class ProductPickerSheet extends StatefulWidget {
  const ProductPickerSheet({super.key, required this.ctx, this.warehouse});
  final ErpContext ctx;
  final String? warehouse;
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
  Widget build(BuildContext context) {
    final whKey = (widget.warehouse ?? '').toLowerCase();
    return SafeArea(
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
                  subtitle: Text([
                    if (p['product_code'] != null) '${p['product_code']}',
                    if (whKey.isNotEmpty && p[whKey] != null) '${widget.warehouse}: ${Fmt.qty(p[whKey])} ${p['uom'] ?? ''}' else 'Stock ${Fmt.qty(p['total_qty'])} ${p['uom'] ?? ''}',
                    if (p['minimum_price'] != null) 'Min ${Fmt.money(p['minimum_price'], whole: true)}',
                  ].join(' · ')),
                  onTap: () => Navigator.pop(context, p),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Editable list of lines (products + additional charges) with unit discount, GST, and total preview.
class SaleLinesEditor extends StatefulWidget {
  const SaleLinesEditor({super.key, required this.ctx, required this.lines, required this.onChanged, this.warehouse});
  final ErpContext ctx;
  final List<SaleLine> lines;
  final VoidCallback onChanged;
  final String? warehouse;
  @override
  State<SaleLinesEditor> createState() => _SaleLinesEditorState();
}

class _SaleLinesEditorState extends State<SaleLinesEditor> {
  Future<void> _edit(SaleLine line) async {
    final qty = TextEditingController(text: Fmt.qty(line.qty).replaceAll(',', ''));
    final rate = TextEditingController(text: line.rate.toStringAsFixed(2));
    final disc = TextEditingController(text: line.unitDiscount.toStringAsFixed(2));
    final gst = TextEditingController(text: Fmt.qty(line.gst));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(line.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Quantity ${line.uom ?? ''}')),
            TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Rate (ex GST)', helperText: line.minPrice != null ? 'Minimum ${Fmt.money(line.minPrice)}' : null)),
            if (!line.isAdditionalCharge)
              TextField(controller: disc, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit discount (₹)')),
            TextField(controller: gst, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'GST %')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK'))],
      ),
    );
    if (ok == true) {
      setState(() {
        line.qty = (double.tryParse(qty.text.trim()) ?? line.qty).clamp(0.001, 1e9).toDouble();
        line.rate = (double.tryParse(rate.text.trim()) ?? line.rate).clamp(0, 1e12).toDouble();
        if (!line.isAdditionalCharge) {
          line.unitDiscount = (double.tryParse(disc.text.trim()) ?? line.unitDiscount).clamp(0, line.rate).toDouble();
        }
        line.gst = (double.tryParse(gst.text.trim()) ?? line.gst).clamp(0, 100).toDouble();
      });
      widget.onChanged();
    }
    for (final c in [qty, rate, disc, gst]) {
      c.dispose();
    }
  }

  Future<void> _addAdditionalCharge() async {
    final masters = await fetchLookup(widget.ctx, '/masters/additional-charges/lookup');
    final options = <Map<String, dynamic>>[
      if (masters.isEmpty) ...[
        {'name': 'Transport Charges', 'hsn_number': '996511', 'gst_percent': 18},
        {'name': 'Packing & Forwarding Charges', 'hsn_number': '996713', 'gst_percent': 18},
      ] else
        ...masters,
    ];
    if (!mounted) return;
    final picked = await showSearchPicker(context, title: 'Additional charge', rows: options);
    if (picked == null || !mounted) return;
    final line = SaleLine(
      name: '${picked['name'] ?? 'Charge'}',
      chargeType: '${picked['name'] ?? 'Charge'}',
      hsn: (picked['hsn_number'] ?? picked['hsn'])?.toString(),
      gst: Fmt.num_(picked['gst_percent']) ?? 18,
      qty: 1,
      rate: 0,
      isAdditionalCharge: true,
    );
    setState(() => widget.lines.add(line));
    widget.onChanged();
    await _edit(line);
  }

  @override
  Widget build(BuildContext context) {
    final totalQty = widget.lines.where((l) => !l.isAdditionalCharge).fold<double>(0, (s, l) => s + l.qty);
    final taxable = widget.lines.fold<double>(0, (s, l) => s + l.taxable);
    final gstTotal = widget.lines.fold<double>(0, (s, l) => s + l.gstAmount);
    final total = taxable + gstTotal;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final l in widget.lines)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: Text(l.isAdditionalCharge ? '${l.name} (Charge)' : l.name),
            subtitle: Text(
              '${Fmt.qty(l.qty)} ${l.uom ?? ''} × ${Fmt.money(l.rate)}'
              '${l.unitDiscount > 0 ? ' (-${Fmt.money(l.unitDiscount)})' : ''}'
              ' + ${Fmt.qty(l.gst)}% = ${Fmt.money(l.total)}'
              '${l.belowMin ? '\nBelow minimum price ${Fmt.money(l.minPrice)}' : ''}',
              style: TextStyle(color: l.belowMin ? AppColors.warning : null),
            ),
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
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add product'),
            onPressed: () async {
              final p = await showModalBottomSheet<Map<String, dynamic>>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => ProductPickerSheet(ctx: widget.ctx, warehouse: widget.warehouse),
              );
              if (p == null) return;
              final line = SaleLine.fromStock(p);
              setState(() => widget.lines.add(line));
              widget.onChanged();
              if (mounted) await _edit(line);
            },
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.local_shipping_outlined),
          label: const Text('Add charge'),
          onPressed: _addAdditionalCharge,
        ),
      ]),
      if (widget.lines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: Text(
            'Qty ${Fmt.qty(totalQty)}  ·  Taxable ${Fmt.money(taxable)}  ·  GST ${Fmt.money(gstTotal)}\nTotal ${Fmt.money(total)} (final totals calculated by server)',
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
    ]);
  }
}

String _dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

String _formatCompanyAddress(Map<String, dynamic> c) {
  final parts = [
    c['address'],
    c['area'],
    c['town'] ?? c['city_name'],
    c['district'],
    c['state_name'],
    c['pincode'],
    if ((c['tax_id_number'] ?? '').toString().isNotEmpty) 'GST: ${c['tax_id_number']}',
    if ((c['contact_calling_number'] ?? '').toString().isNotEmpty) 'Ph: ${c['contact_calling_number']}',
  ].where((e) => e != null && '$e'.trim().isNotEmpty).map((e) => '$e'.trim()).toList();
  return parts.join(', ');
}

/// Create (`POST /proforma-invoice`) or edit (`PATCH /proforma-invoice/{id}`) a proforma invoice.
class ProformaFormScreen extends StatefulWidget {
  const ProformaFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<ProformaFormScreen> createState() => _ProformaFormScreenState();
}

class _ProformaFormScreenState extends State<ProformaFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  bool get _isEdit => widget.existing != null;

  late final company = TextEditingController(text: e['company_name']?.toString());
  late final city = TextEditingController(text: e['city']?.toString());
  late final state = TextEditingController(text: e['state']?.toString());
  late final salesPerson = TextEditingController(text: e['sales_person']?.toString() ?? widget.ctx.profile?.bestName);
  late final leadSource = TextEditingController(text: e['lead_source']?.toString());
  late final paymentTerms = TextEditingController(text: e['payment_terms']?.toString() ?? '100% Advance');
  late final transport = TextEditingController(text: e['transport_name']?.toString() ?? 'Not Sure');
  late final destination = TextEditingController(text: e['transport_destination']?.toString());
  late final deliveryCharge = TextEditingController(text: e['delivery_charge']?.toString());
  late final billing = TextEditingController(text: e['billing_address']?.toString());
  late final shipping = TextEditingController(text: e['shipping_address']?.toString());
  late final terms = TextEditingController(text: e['terms_and_conditions']?.toString());
  late final remark = TextEditingController(text: e['remark']?.toString());
  late String warehouse = _warehouses.containsKey(e['warehouse']) ? '${e['warehouse']}' : 'Mumbai';
  late String deliveryType = (e['delivery_type']?.toString().isNotEmpty == true) ? '${e['delivery_type']}' : 'Godown';
  late String thirdParty = (e['third_party_delivery']?.toString().isNotEmpty == true) ? '${e['third_party_delivery']}' : 'No';
  late DateTime date = Fmt.parseDate(e['proforma_date']) ?? DateTime.now();
  late DateTime? expected = Fmt.parseDate(e['expected_delivery_date']);
  late final List<SaleLine> lines = [
    for (final i in (e['items'] as List? ?? const []).whereType<Map>()) SaleLine.fromItem(Map<String, dynamic>.from(i)),
  ];

  bool get _selfPickup => transport.text.trim().toLowerCase() == 'self pick-up' || transport.text.trim().toLowerCase() == 'self pickup';

  @override
  void dispose() {
    for (final c in [company, city, state, salesPerson, leadSource, paymentTerms, transport, destination, deliveryCharge, billing, shipping, terms, remark]) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyCompany(Map<String, dynamic> c) {
    final addr = _formatCompanyAddress(c);
    setState(() {
      company.text = '${c['company_name'] ?? ''}';
      billing.text = addr;
      shipping.text = addr;
      city.text = '${c['town'] ?? c['city_name'] ?? c['district'] ?? ''}';
      state.text = '${c['state_name'] ?? ''}';
    });
  }

  Future<void> _save() async {
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    final body = {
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
      'third_party_delivery': thirdParty,
      if (!_selfPickup) 'transport_destination': FormKit.v(destination),
      if (!_selfPickup) 'delivery_type': deliveryType,
      if (!_selfPickup) 'delivery_charge': FormKit.v(deliveryCharge),
      'billing_address': FormKit.v(billing),
      'shipping_address': FormKit.v(shipping) ?? FormKit.v(billing),
      'terms_and_conditions': FormKit.v(terms),
      'remark': FormKit.v(remark),
      'items': lines.map((l) => l.toPi()).toList(),
    };
    if (_isEdit) {
      await widget.ctx.api.patch('/proforma-invoice/${e['id']}', body: body);
    } else {
      body.removeWhere((_, v) => v == null);
      await widget.ctx.api.post('/proforma-invoice', body: body);
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: _isEdit ? 'Edit proforma ${e['proforma_no'] ?? ''}' : 'New proforma invoice',
        saveLabel: _isEdit ? 'Save changes' : 'Create PI',
        onSave: _save,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(company, 'Company', required: true)),
            IconButton(
              tooltip: 'Pick from Companies',
              icon: const Icon(Icons.search),
              onPressed: () async {
                final c = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => CompanyPickerSheet(ctx: widget.ctx));
                if (c != null) _applyCompany(c);
              },
            ),
            IconButton(
              tooltip: 'Add new company',
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () async {
                final created = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (created is Map<String, dynamic>) _applyCompany(created);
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
          FormKit.section('Products & charges'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, warehouse: warehouse, onChanged: () => setState(() {})),
          FormKit.section('Delivery & payment'),
          FormKit.text(paymentTerms, 'Payment terms'),
          FormKit.text(transport, 'Transport name (or Self Pick-up)', onChanged: (_) => setState(() {})),
          if (!_selfPickup) ...[
            FormKit.text(destination, 'Transport destination'),
            FormKit.dropdown<String>(
              'Delivery type',
              deliveryType,
              {for (final t in {'Godown', 'Door', 'To Pay', 'Paid', 'Door Delivery', 'Self Pickup', deliveryType}) t: t},
              (v) => setState(() => deliveryType = v ?? deliveryType),
            ),
            FormKit.text(deliveryCharge, 'Delivery charge (To Pay / Paid / ₹)'),
          ],
          FormKit.dropdown<String>('Third party delivery', thirdParty, const {'No': 'No', 'Yes': 'Yes'}, (v) => setState(() => thirdParty = v ?? 'No')),
          FormKit.text(billing, 'Billing address', lines: 2),
          FormKit.text(shipping, 'Shipping address (blank = billing)', lines: 2),
          FormKit.text(terms, 'Terms & conditions', lines: 3),
          FormKit.text(remark, 'Remark', lines: 2),
        ],
      );
}

/// Create (`POST /sales/orders`), edit (`PATCH /sales/orders/{id}`), or duplicate a sale order.
class SaleOrderFormScreen extends StatefulWidget {
  const SaleOrderFormScreen({super.key, required this.ctx, this.fromPi, this.existing, this.duplicateFrom, this.gatepassId});
  final ErpContext ctx;
  final Map<String, dynamic>? fromPi;
  final Map<String, dynamic>? existing;
  final Map<String, dynamic>? duplicateFrom;
  final String? gatepassId;
  @override
  State<SaleOrderFormScreen> createState() => _SaleOrderFormScreenState();
}

class _SaleOrderFormScreenState extends State<SaleOrderFormScreen> {
  Map<String, dynamic>? pi;
  String? buyerId;
  bool get _isEdit => widget.existing != null;
  Map<String, dynamic> get _seed => widget.existing ?? widget.duplicateFrom ?? const {};

  late final buyer = TextEditingController(text: (_seed['company_name'] ?? _seed['buyer_name'])?.toString());
  late final city = TextEditingController(text: _seed['city']?.toString());
  late final state = TextEditingController(text: _seed['state']?.toString());
  late final salesPerson = TextEditingController(text: _seed['sales_person']?.toString() ?? widget.ctx.profile?.bestName);
  late final paymentTerms = TextEditingController(text: _seed['payment_terms']?.toString() ?? '100% Advance');
  late final transport = TextEditingController(text: _seed['transporter_name']?.toString() ?? '');
  late final destination = TextEditingController(text: _seed['transport_destination']?.toString());
  late final deliveryCharge = TextEditingController(text: _seed['delivery_charge']?.toString());
  late final thirdPartyInvoice = TextEditingController(text: _seed['third_party_invoice']?.toString());
  late final billing = TextEditingController(text: _seed['billing_address']?.toString());
  late final shipping = TextEditingController(text: _seed['shipping_address']?.toString());
  late final terms = TextEditingController(text: _seed['terms_and_conditions']?.toString());
  late final remarks = TextEditingController(text: _seed['booking_remarks']?.toString());
  late String warehouse = _warehouses.containsKey(_seed['warehouse']) ? '${_seed['warehouse']}' : 'Mumbai';
  late String? deliveryType = _seed['delivery_type']?.toString();
  late String thirdParty = (_seed['third_party_delivery']?.toString().isNotEmpty == true) ? '${_seed['third_party_delivery']}' : 'No';
  late DateTime date = widget.existing != null ? (Fmt.parseDate(_seed['order_date']) ?? DateTime.now()) : DateTime.now();
  late DateTime? delivery = Fmt.parseDate(_seed['delivery_date']);
  late final List<SaleLine> lines = [
    for (final i in (_seed['items'] as List? ?? const []).whereType<Map>()) SaleLine.fromItem(Map<String, dynamic>.from(i)),
  ];

  bool get _selfPickup => transport.text.trim().toLowerCase() == 'self pick-up' || transport.text.trim().toLowerCase() == 'self pickup';

  @override
  void initState() {
    super.initState();
    buyerId = _seed['buyer_id']?.toString();
    if (widget.fromPi != null) _applyPi(widget.fromPi!);
  }

  void _applyCompany(Map<String, dynamic> c) {
    final addr = _formatCompanyAddress(c);
    setState(() {
      buyerId = c['id']?.toString();
      buyer.text = '${c['company_name'] ?? ''}';
      billing.text = addr;
      shipping.text = addr;
      city.text = '${c['town'] ?? c['city_name'] ?? c['district'] ?? ''}';
      state.text = '${c['state_name'] ?? ''}';
    });
  }

  void _applyPi(Map<String, dynamic> p) {
    pi = p;
    buyer.text = '${p['company_name'] ?? ''}';
    city.text = '${p['city'] ?? ''}';
    state.text = '${p['state'] ?? ''}';
    salesPerson.text = '${p['sales_person'] ?? salesPerson.text}';
    paymentTerms.text = '${p['payment_terms'] ?? ''}';
    transport.text = '${p['transport_name'] ?? ''}';
    destination.text = '${p['transport_destination'] ?? ''}';
    deliveryCharge.text = '${p['delivery_charge'] ?? ''}';
    billing.text = '${p['billing_address'] ?? ''}';
    shipping.text = '${p['shipping_address'] ?? ''}';
    terms.text = '${p['terms_and_conditions'] ?? ''}';
    warehouse = _warehouses.containsKey(p['warehouse']) ? '${p['warehouse']}' : warehouse;
    deliveryType = p['delivery_type']?.toString();
    thirdParty = (p['third_party_delivery']?.toString().isNotEmpty == true) ? '${p['third_party_delivery']}' : thirdParty;
    delivery = Fmt.parseDate(p['expected_delivery_date']);
    lines
      ..clear()
      ..addAll((p['items'] as List? ?? const []).whereType<Map>().map((i) => SaleLine.fromItem(Map<String, dynamic>.from(i))));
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
    for (final c in [buyer, city, state, salesPerson, paymentTerms, transport, destination, deliveryCharge, thirdPartyInvoice, billing, shipping, terms, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    final body = {
      'buyer_name': buyer.text.trim(),
      'company_name': buyer.text.trim(),
      if (buyerId != null && buyerId!.isNotEmpty) 'buyer_id': buyerId,
      'warehouse': warehouse,
      if (pi != null) 'proforma_no': pi!['proforma_no'],
      if (pi != null && pi!['id'] != null) 'proforma_id': '${pi!['id']}',
      'city': FormKit.v(city),
      'state': FormKit.v(state),
      'sales_person': FormKit.v(salesPerson),
      'billing_address': FormKit.v(billing),
      'shipping_address': FormKit.v(shipping) ?? FormKit.v(billing),
      'payment_terms': FormKit.v(paymentTerms),
      'transporter_name': FormKit.v(transport),
      if (!_selfPickup) 'transport_destination': FormKit.v(destination),
      if (!_selfPickup) 'delivery_type': deliveryType,
      if (!_selfPickup) 'delivery_charge': FormKit.v(deliveryCharge),
      'third_party_delivery': thirdParty,
      if (thirdParty == 'Yes') 'third_party_invoice': FormKit.v(thirdPartyInvoice),
      'terms_and_conditions': FormKit.v(terms),
      'booking_remarks': FormKit.v(remarks),
      'order_date': Fmt.apiDate(date),
      if (delivery != null) 'delivery_date': Fmt.apiDate(delivery!),
      'currency': 'INR',
      'items': lines.map((l) => l.toSo()).toList(),
    };
    if (_isEdit) {
      await widget.ctx.api.patch('/sales/orders/${widget.existing!['id']}', body: body);
    } else {
      body.removeWhere((_, v) => v == null);
      final createdRaw = await widget.ctx.api.post('/sales/orders', body: body);
      final created = createdRaw is Map ? createdRaw : const {};
      final gpId = widget.gatepassId;
      final soNo = '${created['order_no'] ?? ''}'.trim();
      if (gpId != null && gpId.isNotEmpty && soNo.isNotEmpty) {
        try {
          await widget.ctx.api.post('/technician-operations/gatepasses/$gpId/link-so', body: {
            if (created['id'] != null) 'sale_order_id': '${created['id']}',
            'sales_order_number': soNo,
          });
        } on ApiException {
          // Linking may be done manually if user only had SO create permission
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: _isEdit ? 'Edit order ${_seed['order_no'] ?? ''}' : (widget.duplicateFrom != null ? 'Duplicate sale order' : 'New sale order'),
        saveLabel: _isEdit ? 'Save changes' : 'Create sale order',
        onSave: _save,
        children: [
          if (!_isEdit && widget.duplicateFrom == null) ...[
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
          ],
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(buyer, 'Buyer / company', required: true)),
            IconButton(
              tooltip: 'Pick from Companies',
              icon: const Icon(Icons.search),
              onPressed: () async {
                final c = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => CompanyPickerSheet(ctx: widget.ctx));
                if (c != null) _applyCompany(c);
              },
            ),
            IconButton(
              tooltip: 'Add new company',
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () async {
                final created = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (created is Map<String, dynamic>) _applyCompany(created);
              },
            ),
          ]),
          FormKit.dropdown<String>('Warehouse', warehouse, _warehouses, (v) => setState(() => warehouse = v ?? warehouse), required: true),
          FormKit.date(context, 'Order date', date, (d) => setState(() => date = d ?? date)),
          FormKit.date(context, 'Delivery date', delivery, (d) => setState(() => delivery = d)),
          FormKit.text(city, 'City'),
          FormKit.text(state, 'State'),
          FormKit.text(salesPerson, 'Sales person'),
          FormKit.section('Products & charges'),
          SaleLinesEditor(ctx: widget.ctx, lines: lines, warehouse: warehouse, onChanged: () => setState(() {})),
          FormKit.section('Delivery & payment'),
          FormKit.text(paymentTerms, 'Payment terms'),
          FormKit.text(transport, 'Transport name (or Self Pick-up)', onChanged: (_) => setState(() {})),
          if (!_selfPickup) ...[
            FormKit.text(destination, 'Transport / destination'),
            FormKit.dropdown<String>(
              'Delivery type',
              deliveryType,
              {for (final t in {'Godown', 'Door', 'To Pay', 'Paid', 'Door Delivery', 'Self Pickup', if (deliveryType != null) deliveryType!}) t: t},
              (v) => setState(() => deliveryType = v),
            ),
            FormKit.text(deliveryCharge, 'Delivery charge', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          ],
          FormKit.dropdown<String>('Third party delivery', thirdParty, const {'No': 'No', 'Yes': 'Yes'}, (v) => setState(() => thirdParty = v ?? 'No')),
          if (thirdParty == 'Yes') FormKit.text(thirdPartyInvoice, 'Third party invoice'),
          FormKit.text(billing, 'Billing address', lines: 2),
          FormKit.text(shipping, 'Shipping address (blank = billing)', lines: 2),
          FormKit.text(terms, 'Terms & conditions', lines: 3),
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
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'No deleted orders')),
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
