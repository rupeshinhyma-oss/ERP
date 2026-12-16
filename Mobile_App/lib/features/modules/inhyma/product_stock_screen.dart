import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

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

class ProductStockDetailScreen extends StatelessWidget {
  const ProductStockDetailScreen({super.key, required this.ctx, required this.item});
  final ErpContext ctx;
  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final p = item;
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
              StatusChip(p['status']),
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
      ]),
    );
  }
}
