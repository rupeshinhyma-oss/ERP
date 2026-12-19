import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import '../common/master_kit.dart';

/// Inhyma › Masters › Price List: every product with its standard / minimum price and cost (ex and inc
/// GST, margin), filters (priced / unpriced), editing prices and supplier quotes.
/// Endpoints: GET /masters/price-list, /metrics, PATCH /masters/price-list/{id},
/// GET|POST /masters/price-list/{id}/suppliers, DELETE /masters/price-list/suppliers/{link}.
class PriceListScreen extends StatefulWidget {
  const PriceListScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<PriceListScreen> createState() => _PriceListScreenState();
}

class _PriceListScreenState extends State<PriceListScreen> {
  int _tick = 0;
  String _priced = '';
  Map<String, dynamic>? _metrics;

  bool get _canEdit => widget.ctx.isSuperAdmin || widget.ctx.canAny(const ['product.update', 'product.manage']);

  @override
  void initState() {
    super.initState();
    _loadMetrics();
  }

  Future<void> _loadMetrics() async {
    try {
      final d = await widget.ctx.api.get('/masters/price-list/metrics');
      if (mounted && d is Map) setState(() => _metrics = Map<String, dynamic>.from(d));
    } on ApiException {
      // metrics are optional
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Price List'), actions: [
          PopupMenuButton<String>(
            icon: Icon(Icons.filter_list, color: _priced.isEmpty ? null : AppColors.primary),
            onSelected: (v) => setState(() {
              _priced = v;
              _tick++;
            }),
            itemBuilder: (_) => const [
              PopupMenuItem(value: '', child: Text('All products')),
              PopupMenuItem(value: 'true', child: Text('Priced')),
              PopupMenuItem(value: 'false', child: Text('Not priced')),
            ],
          ),
        ]),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_tick|$_priced',
          searchHint: 'Search product, code, HSN…',
          emptyTitle: 'No products',
          header: _metrics == null
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: Text(
                    '${_metrics!['priced_products'] ?? 0} priced · ${_metrics!['unpriced_products'] ?? 0} not priced · ${_metrics!['total_products'] ?? 0} products',
                    style: const TextStyle(color: AppColors.slate500, fontSize: 12.5),
                  ),
                ),
          loader: (page, search, cancel) async {
            const size = 30;
            final body = await widget.ctx.api.getEnvelope('/masters/price-list', query: {
              'page': page,
              'page_size': size,
              if (search.isNotEmpty) 'search': search,
              if (_priced.isNotEmpty) 'has_price': _priced,
            }, cancel: cancel);
            return pageFromEnvelope(body, page: page, size: size);
          },
          itemBuilder: (context, p) => RecordCard(
            title: pick(p, const ['product_name_tally', 'product_name']),
            trailing: p['has_price'] == true
                ? Text(Fmt.money(p['standard_price']), style: const TextStyle(fontWeight: FontWeight.w700))
                : const StatusChip('pending', label: 'No price'),
            lines: [
              MetaLine(Icons.qr_code_2, [p['product_code'], p['category_name'], 'HSN ${p['hsn_number'] ?? '-'} · GST ${Fmt.qty(p['gst_percent'])}%'].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
              if (p['has_price'] == true)
                MetaLine(Icons.sell_outlined,
                    'Min ${Fmt.money(p['minimum_price'])} · Cost ${Fmt.money(p['standard_cost'])}${p['margin_percent'] == null ? '' : ' · Margin ${Fmt.qty(p['margin_percent'])}%'}'),
              if ((p['supplier_count'] ?? 0) is num && (p['supplier_count'] ?? 0) > 0) MetaLine(Icons.factory_outlined, '${p['supplier_count']} supplier quote(s)'),
            ],
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PriceDetail(ctx: widget.ctx, item: p, canEdit: _canEdit)));
              if (mounted) {
                setState(() => _tick++);
                _loadMetrics();
              }
            },
          ),
        ),
      );
}

class _PriceDetail extends StatefulWidget {
  const _PriceDetail({required this.ctx, required this.item, required this.canEdit});
  final ErpContext ctx;
  final Map<String, dynamic> item;
  final bool canEdit;
  @override
  State<_PriceDetail> createState() => _PriceDetailState();
}

class _PriceDetailState extends State<_PriceDetail> {
  late Map<String, dynamic> p = widget.item;
  Key _suppliersKey = UniqueKey();
  String get _id => '${p['product_id'] ?? p['id']}';

  Future<void> _editPrices() async {
    final std = TextEditingController(text: p['standard_price'] == null ? '' : '${p['standard_price']}');
    final min = TextEditingController(text: p['minimum_price'] == null ? '' : '${p['minimum_price']}');
    final cost = TextEditingController(text: p['standard_cost'] == null ? '' : '${p['standard_cost']}');
    var inclusive = false;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, set) => FormPage(
          title: 'Prices',
          onSave: () async {
            double? n(TextEditingController t) => t.text.trim().isEmpty ? null : double.tryParse(t.text.trim().replaceAll(',', ''));
            for (final t in [std, min, cost]) {
              if (t.text.trim().isNotEmpty && (n(t) == null || n(t)! < 0)) throw ApiException(message: 'Prices must be numbers of 0 or more.');
            }
            final d = await widget.ctx.api.patch('/masters/price-list/$_id', body: {
              'standard_price': n(std),
              'minimum_price': n(min),
              'standard_cost': n(cost),
              'is_inclusive': inclusive,
            });
            if (d is Map) p = {...p, ...Map<String, dynamic>.from(d)};
          },
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Prices include GST'),
              subtitle: Text('GST ${Fmt.qty(p['gst_percent'])}% is taken out before saving'),
              value: inclusive,
              onChanged: (v) => set(() => inclusive = v),
            ),
            FormKit.text(std, 'Standard (selling) price', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(min, 'Minimum price', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(cost, 'Standard cost', keyboard: const TextInputType.numberWithOptions(decimal: true)),
          ],
        ),
      ),
    ));
    for (final t in [std, min, cost]) {
      t.dispose();
    }
    if (ok == true && mounted) setState(() {});
  }

  Future<void> _addSupplier() async {
    String? supplier;
    final price = TextEditingController();
    final moq = TextEditingController();
    final notes = TextEditingController();
    String currency = 'INR';
    final suppliers = widget.ctx.api.get('/suppliers', query: {'page_size': 500}).then(rowsOf);
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, set) => FormPage(
          title: 'Supplier quote',
          onSave: () async {
            if (supplier == null) throw ApiException(message: 'Choose the supplier.');
            final unit = double.tryParse(price.text.trim().replaceAll(',', ''));
            if (unit == null || unit < 0) throw ApiException(message: 'Enter the unit price.');
            await widget.ctx.api.post('/masters/price-list/$_id/suppliers', body: {
              'supplier_id': supplier,
              'unit_price': unit,
              'currency': currency,
              if (moq.text.trim().isNotEmpty) 'moq': double.tryParse(moq.text.trim()),
              if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
            });
          },
          children: [
            FutureBuilder<List<Map<String, dynamic>>>(
              future: suppliers,
              builder: (context, snap) => snap.connectionState != ConnectionState.done
                  ? const LinearProgressIndicator()
                  : FormKit.dropdown<String>('Supplier', supplier, {for (final s in snap.data ?? const <Map<String, dynamic>>[]) '${s['id']}': pick(s, const ['company_name', 'name'])},
                      (v) => set(() => supplier = v),
                      required: true),
            ),
            FormKit.text(price, 'Unit price', required: true, keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.dropdown<String>('Currency', currency, const {'INR': 'INR', 'USD': 'USD', 'EUR': 'EUR', 'CNY': 'CNY', 'UGX': 'UGX'}, (v) => set(() => currency = v ?? 'INR')),
            FormKit.text(moq, 'Minimum order quantity', keyboard: const TextInputType.numberWithOptions(decimal: true)),
            FormKit.text(notes, 'Notes', lines: 2),
          ],
        ),
      ),
    ));
    for (final t in [price, moq, notes]) {
      t.dispose();
    }
    if (ok == true && mounted) setState(() => _suppliersKey = UniqueKey());
  }

  Future<void> _removeSupplier(Map<String, dynamic> s) async {
    try {
      await widget.ctx.api.delete('/masters/price-list/suppliers/${s['link_id']}');
      if (mounted) setState(() => _suppliersKey = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(pick(p, const ['product_name_tally', 'product_name']), overflow: TextOverflow.ellipsis)),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          DetailSection(title: 'Product', rows: [
            ('Code', Fmt.text(p['product_code'])),
            ('Category', [p['category_name'], p['sub_category_name']].where((e) => e != null).join(' › ')),
            ('Brand', Fmt.text(p['brand_name'])),
            ('UOM', Fmt.text(p['uom_code'])),
            ('HSN', '${p['hsn_number'] ?? '-'}  ·  GST ${Fmt.qty(p['gst_percent'])}%'),
            ('In stock', Fmt.qty(p['current_stock'])),
          ]),
          DetailSection(title: 'Prices (ex GST / inc GST)', rows: [
            ('Standard price', '${Fmt.money(p['standard_price'])}  /  ${Fmt.money(p['standard_price_inc_gst'])}'),
            ('Minimum price', '${Fmt.money(p['minimum_price'])}  /  ${Fmt.money(p['minimum_price_inc_gst'])}'),
            ('Standard cost', '${Fmt.money(p['standard_cost'])}  /  ${Fmt.money(p['standard_cost_inc_gst'])}'),
            ('Margin', p['margin_amount'] == null ? '' : '${Fmt.money(p['margin_amount'])}  (${Fmt.qty(p['margin_percent'])}%)'),
          ]),
          if (widget.canEdit)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FilledButton.icon(icon: const Icon(Icons.edit_outlined), label: const Text('Edit prices'), onPressed: _editPrices),
            ),
          Row(children: [
            const Expanded(child: Text('Supplier quotes', style: TextStyle(fontWeight: FontWeight.w700))),
            if (widget.canEdit) TextButton.icon(icon: const Icon(Icons.add), label: const Text('Add'), onPressed: _addSupplier),
          ]),
          DetailLoader<List<Map<String, dynamic>>>(
            key: _suppliersKey,
            load: () async => rowsOf(await widget.ctx.api.get('/masters/price-list/$_id/suppliers')),
            builder: (context, list, _) => Column(children: [
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text(noDataText, style: TextStyle(color: AppColors.slate500))),
              for (final s in list)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text('${s['supplier_name'] ?? ''}'),
                    subtitle: Text([
                      '${s['currency'] ?? 'INR'} ${Fmt.qty(s['unit_price'])}',
                      if (s['moq'] != null) 'MOQ ${Fmt.qty(s['moq'])}',
                      if ((s['notes'] ?? '').toString().isNotEmpty) '${s['notes']}',
                    ].join('  ·  ')),
                    trailing: widget.canEdit ? IconButton(icon: const Icon(Icons.delete_outline, color: AppColors.danger), onPressed: () => _removeSupplier(s)) : null,
                  ),
                ),
            ]),
          ),
        ]),
      );
}
