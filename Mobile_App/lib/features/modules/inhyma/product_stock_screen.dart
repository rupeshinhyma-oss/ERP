import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import '../common/master_kit.dart';
import '../common/product_master.dart';

const _warehouses = ['mumbai', 'ahmedabad', 'indore'];

/// Inhyma › Inventory › Product Stock — search, category / sub-category / brand / negative-stock
/// filters (options served by the endpoint), per-warehouse quantities incl. transit & ordered.
/// Endpoint: GET /inventory/product-stock (search, category, sub_category, brand, negative_stock, status, skip, limit).
class ProductStockScreen extends StatefulWidget {
  const ProductStockScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ProductStockScreen> createState() => _ProductStockScreenState();
}

class _ProductStockScreenState extends State<ProductStockScreen> {
  Map<String, String> _filters = {};
  List<String> _categories = const [];
  List<Map<String, dynamic>> _subCategories = const [];
  List<String> _brands = const [];

  Map<String, String> _opts(Iterable<String> v) => {for (final s in v.where((e) => e.isNotEmpty && e != '-')) s: s};

  @override
  Widget build(BuildContext context) {
    final cat = _filters['category'];
    final subs = _subCategories.where((s) => cat == null || s['category'] == cat).map((s) => '${s['name']}');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Product Stock'),
        actions: [
          IconButton(
            tooltip: 'Goods expected report',
            icon: const Icon(Icons.local_shipping_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => SimpleListScreen(
                ctx: widget.ctx,
                title: 'Goods Expected Report',
                path: '/inventory/goods-expected-report',
                titleOf: (r) => pick(r, ['product_name', 'machine', 'consignment_no']),
                subtitleOf: (r) => [
                  pick(r, ['consignment_no', 'invoice_no'], ''),
                  pick(r, ['warehouse'], ''),
                  if (r['expected_arrival_date'] != null) 'ETA ${Fmt.date(r['expected_arrival_date'])}',
                ].where((e) => e.isNotEmpty && e != '-').join('  ·  '),
                trailingOf: (r) => r['quantity'] == null ? null : Text(Fmt.qty(r['quantity']), style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            )),
          ),
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                FilterField(key: 'category', label: 'Category', options: _opts(_categories)),
                FilterField(key: 'sub_category', label: 'Sub-category', options: _opts(subs)),
                FilterField(key: 'brand', label: 'Brand', options: _opts(_brands)),
                const FilterField(key: 'negative_stock', label: 'Negative stock', options: {'Yes': 'Yes', 'No': 'No'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters',
        searchHint: 'Search product, code, HSN…',
        liveEntities: const {'product', 'inventory', 'stock', 'stock_movement'},
        emptyTitle: 'No products found',
        loader: (page, search, cancel) async {
          const size = 30;
          final d = await widget.ctx.api.get('/inventory/product-stock', query: {
            'search': search,
            ..._filters,
            'skip': (page - 1) * size,
            'limit': size,
          }, cancel: cancel) as Map;
          final fo = d['filter_options'];
          if (fo is Map && mounted && _categories.isEmpty) {
            setState(() {
              _categories = (fo['categories'] as List? ?? const []).map((e) => '$e').toList();
              _subCategories = (fo['sub_categories'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
              _brands = (fo['brands'] as List? ?? const []).map((e) => '$e').toList();
            });
          }
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, p) {
          final total = Fmt.num_(p['total_qty']) ?? 0;
          return RecordCard(
            title: Fmt.text(p['product_name']),
            trailing: Text('${Fmt.qty(total)} ${p['uom'] ?? ''}',
                style: TextStyle(fontWeight: FontWeight.w700, color: total < 0 ? AppColors.danger : (total == 0 ? AppColors.slate500 : AppColors.success))),
            lines: [
              MetaLine(Icons.qr_code_2, [p['product_code'], p['brand'], p['category'], p['sub_category']].where((e) => e != null && e != '-').join('  ·  ')),
            ],
            footer: Wrap(spacing: 6, runSpacing: 4, children: [
              for (final w in _warehouses) _whChip(w, p),
            ]),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductStockDetailScreen(ctx: widget.ctx, item: p))),
          );
        },
      ),
    );
  }

  Widget _whChip(String w, Map<String, dynamic> p) {
    final q = Fmt.num_(p[w]) ?? 0;
    final t = Fmt.num_(p['${w}_transit']) ?? 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: AppColors.slate100, borderRadius: BorderRadius.circular(6)),
      child: Text('${Fmt.label(w)} ${Fmt.qty(q)}${t != 0 ? ' (+${Fmt.qty(t)} transit)' : ''}',
          style: TextStyle(fontSize: 11.5, color: q < 0 ? AppColors.danger : AppColors.slate700)),
    );
  }
}

class ProductStockDetailScreen extends StatefulWidget {
  const ProductStockDetailScreen({super.key, required this.ctx, required this.item});
  final ErpContext ctx;
  final Map<String, dynamic> item;

  @override
  State<ProductStockDetailScreen> createState() => _ProductStockDetailScreenState();
}

class _ProductStockDetailScreenState extends State<ProductStockDetailScreen> {
  String _breakupType = 'physical';

  Future<void> _openProductMaster() async {
    final code = '${widget.item['product_code'] ?? ''}'.trim();
    final name = '${widget.item['product_name'] ?? ''}'.trim();
    try {
      final d = await widget.ctx.api.get('/masters/products', query: {'search': code.isNotEmpty ? code : name, 'limit': 10});
      final rows = rowsOf(d);
      final match = rows.where((r) => code.isNotEmpty ? '${r['product_code']}' == code : '${r['product_name_tally'] ?? r['product_name']}' == name).firstOrNull ?? rows.firstOrNull;
      if (!mounted) return;
      if (match == null) {
        showSnack(context, 'Product Master record not found.', error: true);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MasterDetailScreen(ctx: widget.ctx, config: productMasterConfig(widget.ctx), row: match),
      ));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.item;
    final orders = p['orders_info'];
    return Scaffold(
      appBar: AppBar(title: Text(Fmt.text(p['product_name']), overflow: TextOverflow.ellipsis)),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(Fmt.text(p['product_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Total ${Fmt.qty(p['total_qty'])} ${p['uom'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.primary)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                StatusChip(p['status']),
                OutlinedButton.icon(icon: const Icon(Icons.inventory_2_outlined, size: 18), label: const Text('Product Master'), onPressed: _openProductMaster),
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Table(
              columnWidths: const {0: FlexColumnWidth(1.4)},
              children: [
                const TableRow(children: [
                  Text('Warehouse', style: TextStyle(fontWeight: FontWeight.w700)),
                  Text('In stock', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                  Text('Transit', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                  Text('Ordered', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                ]),
                for (final w in _warehouses)
                  TableRow(children: [
                    Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(Fmt.label(w))),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(Fmt.qty(p[w]), textAlign: TextAlign.right)),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(Fmt.qty(p['${w}_transit']), textAlign: TextAlign.right)),
                    Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(Fmt.qty(p['${w}_ordered']), textAlign: TextAlign.right)),
                  ]),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        DetailSection(title: 'Product', rows: [
          ('Code', Fmt.text(p['product_code'])),
          ('Invoice name', Fmt.text(p['product_name_invoice'])),
          ('Brand', Fmt.text(p['brand'])),
          ('Category', Fmt.text(p['category'])),
          ('Sub-category', Fmt.text(p['sub_category'])),
          ('HSN', Fmt.text(p['hsn_code'])),
          ('GST', Fmt.text(p['gst_rate'])),
          ('Minimum price', p['minimum_price'] == null ? null : Fmt.money(p['minimum_price'])),
          ('Specification', Fmt.text(p['specification'])),
          ('Description', Fmt.text(p['description'])),
        ]),
        DetailSection(title: 'Packaging', rows: [
          ('Pack quantity', p['packaging_quantity'] == null ? null : Fmt.qty(p['packaging_quantity'])),
          ('Net / gross weight', p['packaging_net_weight'] == null && p['packaging_gross_weight'] == null ? null : '${Fmt.qty(p['packaging_net_weight'])} / ${Fmt.qty(p['packaging_gross_weight'])} kg'),
          ('L × W × H', p['length_cm'] == null ? null : '${Fmt.qty(p['length_cm'])} × ${Fmt.qty(p['width_cm'])} × ${Fmt.qty(p['height_cm'])} cm'),
          ('CBM / unit', p['packaging_unit_cbm'] == null ? null : Fmt.qty(p['packaging_unit_cbm'])),
        ]),
        if (orders is List && orders.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Open orders', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final o in orders)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(o is Map ? o.entries.map((e) => '${Fmt.label('${e.key}')}: ${e.value}').join('  ·  ') : '$o', style: const TextStyle(fontSize: 13))),
              ]),
            ),
          )
        else if (orders is String && orders.isNotEmpty)
          DetailSection(title: 'Open orders', rows: [('Orders', orders)]),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Container / Order breakup', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'physical', label: Text('SO Booked')),
                  ButtonSegment(value: 'transit', label: Text('In Transit')),
                  ButtonSegment(value: 'ordered', label: Text('Ordered')),
                ],
                selected: {_breakupType},
                onSelectionChanged: (s) => setState(() => _breakupType = s.first),
              ),
              const SizedBox(height: 10),
              FutureBuilder<dynamic>(
                key: ValueKey(_breakupType),
                future: widget.ctx.api.get('/inventory/product-stock/breakup', query: {
                  'product_name': '${p['product_name'] ?? ''}',
                  'warehouse': 'all',
                  'type': _breakupType,
                }),
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                  if (snap.hasError || snap.data is! Map) return const Text('No breakup details available.', style: TextStyle(color: AppColors.slate500));
                  final d = snap.data as Map;
                  final items = (d['items'] as List? ?? const []).whereType<Map>().toList();
                  if (items.isEmpty) return const Text('No entries.', style: TextStyle(color: AppColors.slate500));
                  return Column(children: [
                    for (final r in items) ...[
                      const Divider(height: 14),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _breakupType == 'physical'
                              ? '${r['order_no'] ?? ''} · ${r['company_name'] ?? ''}'
                              : '${r['consignment_no'] ?? r['invoice_no'] ?? ''} · ${r['supplier_name'] ?? ''}',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                        subtitle: Text(
                          _breakupType == 'physical'
                              ? [r['city_state'], Fmt.date(r['delivery_date']), r['status']].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')
                              : [
                                  r['warehouse'],
                                  if (r['etd_origin_date'] != null) 'ETD ${Fmt.date(r['etd_origin_date'])}',
                                  if (r['eta_port_date'] != null) 'ETA ${Fmt.date(r['eta_port_date'])}',
                                  if (r['expected_arrival_date'] != null) 'Arr ${Fmt.date(r['expected_arrival_date'])}',
                                ].where((e) => e != null && '$e'.isNotEmpty).join(' · '),
                        ),
                        trailing: Text(Fmt.qty(r['quantity']), style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ]);
                },
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
