import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/form_kit.dart';
import '../../auth/state/session_state.dart';
import 'contact_form.dart';

class _Line {
  _Line({required this.name, this.productId, this.code, this.rate = 0});
  final String name;
  final String? productId;
  final String? code;
  double qty = 1;
  double rate;
}

/// New Yinglima sale order (POST /sales/orders): organization, buyer, dates, currency, products from the
/// price catalogue (best supplier price shown), remarks.  Freight / exchange / profit stay at the backend
/// defaults and can be adjusted on the web Shipment Planning sheet.
class YlOrderFormScreen extends StatefulWidget {
  const YlOrderFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<YlOrderFormScreen> createState() => _YlOrderFormScreenState();
}

class _YlOrderFormScreenState extends State<YlOrderFormScreen> {
  Map<String, dynamic>? org;
  Map<String, dynamic>? buyer;
  DateTime date = DateTime.now();
  DateTime? delivery;
  String currency = 'RMB';
  final consignment = TextEditingController();
  final remarks = TextEditingController();
  final lines = <_Line>[];

  @override
  void initState() {
    super.initState();
    idNameLookup(widget.ctx, '/masters/company-list/dropdown').then((rows) {
      if (mounted && rows.length == 1) setState(() => org = rows.first);
    });
  }

  @override
  void dispose() {
    consignment.dispose();
    remarks.dispose();
    super.dispose();
  }

  String _n(Map<String, dynamic>? m) => '${m?['name'] ?? m?['company_name'] ?? m?['label'] ?? ''}';

  Future<void> _addProduct() async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _CatalogPicker(ctx: widget.ctx));
    if (picked == null) return;
    final line = _Line(
      name: '${picked['product_name_tally'] ?? picked['product_name'] ?? ''}',
      productId: picked['product_id']?.toString(),
      code: picked['product_code']?.toString(),
      rate: Fmt.num_(picked['best_price']) ?? 0,
    );
    setState(() => lines.add(line));
    await _editLine(line);
  }

  Future<void> _editLine(_Line l) async {
    final qty = TextEditingController(text: Fmt.qty(l.qty).replaceAll(',', ''));
    final rate = TextEditingController(text: l.rate.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Quantity')),
          TextField(controller: rate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Unit rate ($currency)')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK'))],
      ),
    );
    if (ok == true) {
      setState(() {
        l.qty = (double.tryParse(qty.text.trim()) ?? l.qty).clamp(0.001, 1e9).toDouble();
        l.rate = (double.tryParse(rate.text.trim()) ?? l.rate).clamp(0, 1e12).toDouble();
      });
    }
    qty.dispose();
    rate.dispose();
  }

  Future<void> _save() async {
    if (org == null) throw ApiException(message: 'Choose the organization.');
    if (buyer == null) throw ApiException(message: 'Choose the buyer.');
    if (lines.isEmpty) throw ApiException(message: 'Add at least one product.');
    await widget.ctx.api.post('/sales/orders', body: {
      'organization_id': '${org!['id']}',
      'organization_name': _n(org),
      'buyer_id': '${buyer!['id']}',
      'buyer_name': '${buyer!['company_name']}',
      'order_date': Fmt.apiDate(date),
      if (delivery != null) 'delivery_date': Fmt.apiDate(delivery!),
      'currency': currency,
      if (FormKit.v(consignment) != null) 'consignment_code': FormKit.v(consignment),
      if (FormKit.v(remarks) != null) 'remarks': FormKit.v(remarks),
      'items': [
        for (final l in lines)
          {
            'product_name': l.name,
            if (l.productId != null) 'product_id': l.productId,
            if (l.code != null) 'product_code': l.code,
            'quantity': l.qty,
            'unit_rate': l.rate,
            'item_total': l.qty * l.rate,
          }
      ],
    });
  }

  @override
  Widget build(BuildContext context) {
    final total = lines.fold<double>(0, (s, l) => s + l.qty * l.rate);
    return FormPage(
      title: 'New sale order',
      saveLabel: 'Create order',
      onSave: _save,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.apartment_outlined),
          label: Text(org == null ? 'Organization *' : 'Organization: ${_n(org)}'),
          onPressed: () async {
            final rows = await idNameLookup(widget.ctx, '/masters/company-list/dropdown');
            if (!context.mounted) return;
            final r = await pickFromList(context, 'organization', rows);
            if (r != null) setState(() => org = r);
          },
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.storefront_outlined),
          label: Text(buyer == null ? 'Buyer *' : 'Buyer: ${buyer!['company_name']}'),
          onPressed: () async {
            final p = await widget.ctx.api.getPage<Map<String, dynamic>>('/buyers', parse: (m) => m, pageSize: 200, query: {'is_active': 'true'});
            if (!context.mounted) return;
            final r = await pickFromList(context, 'buyer', p.items.map((b) => {...b, 'name': b['company_name']}).toList());
            if (r != null) setState(() => buyer = r);
          },
        ),
        const SizedBox(height: 12),
        FormKit.date(context, 'Order date', date, (d) => setState(() => date = d ?? date)),
        FormKit.date(context, 'Delivery date', delivery, (d) => setState(() => delivery = d)),
        FormKit.dropdown<String>('Currency', currency, const {'RMB': 'RMB', 'USD': 'USD', 'UGX': 'UGX'}, (v) => setState(() => currency = v ?? 'RMB')),
        FormKit.text(consignment, 'Consignment code'),
        FormKit.section('Products'),
        for (final l in lines)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(l.name),
              subtitle: Text('${Fmt.qty(l.qty)} × ${l.rate.toStringAsFixed(2)} $currency = ${(l.qty * l.rate).toStringAsFixed(2)}'),
              onTap: () => _editLine(l),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => lines.remove(l))),
            ),
          ),
        OutlinedButton.icon(icon: const Icon(Icons.add), label: const Text('Add product'), onPressed: _addProduct),
        if (lines.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Total ${total.toStringAsFixed(2)} $currency', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
        const SizedBox(height: 12),
        FormKit.text(remarks, 'Remarks', lines: 2),
      ],
    );
  }
}

class _CatalogPicker extends StatefulWidget {
  const _CatalogPicker({required this.ctx});
  final ErpContext ctx;
  @override
  State<_CatalogPicker> createState() => _CatalogPickerState();
}

class _CatalogPickerState extends State<_CatalogPicker> {
  List<Map<String, dynamic>> _rows = const [];

  Future<void> _search(String q) async {
    try {
      final body = await widget.ctx.api.getEnvelope('/inventory/product-prices', query: {'search': q, 'page_size': 30});
      if (mounted) setState(() => _rows = (body['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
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
            Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search product', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search)),
            Expanded(
              child: ListView(children: [
                for (final p in _rows)
                  ListTile(
                    title: Text('${p['product_name_tally'] ?? p['product_name'] ?? ''}'),
                    subtitle: Text('${p['product_code'] ?? ''}${p['best_price'] != null ? ' · best ${p['best_price']} ${p['best_currency'] ?? ''}' : ''}'),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ]),
            ),
          ]),
        ),
      );
}
