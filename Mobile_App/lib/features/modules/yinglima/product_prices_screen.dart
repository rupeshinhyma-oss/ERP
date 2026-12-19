import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// Yinglima › Inventory › Product Prices — product catalogue with the best supplier price,
/// "priced / not priced" filter, and per product every supplier quote (price, MOQ) with one-tap
/// call / WhatsApp and the supplier's WeChat id.
/// Endpoints: GET /inventory/product-prices, GET /inventory/product-prices/{product_id}/suppliers.
class YlProductPricesScreen extends StatefulWidget {
  const YlProductPricesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<YlProductPricesScreen> createState() => _YlProductPricesScreenState();
}

class _YlProductPricesScreenState extends State<YlProductPricesScreen> {
  Map<String, String> _filters = {};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Product Prices'),
          actions: [
            FilterButton(
              count: _filters.length,
              onPressed: () async {
                final next = await showFilterSheet(context, current: _filters, fields: const [
                  FilterField(key: 'has_price', label: 'Price', options: {'true': 'Has a supplier price', 'false': 'No price yet'}),
                ]);
                if (next != null) setState(() => _filters = next);
              },
            ),
          ],
        ),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_filters',
          searchHint: 'Search product, code, barcode…',
          emptyTitle: 'No products',
          loader: (page, search, cancel) async {
            const size = 30;
            final body = await widget.ctx.api.getEnvelope('/inventory/product-prices', query: {'page': page, 'page_size': size, 'search': search, ..._filters}, cancel: cancel);
            final meta = Map<String, dynamic>.from((body['meta'] ?? const {}) as Map);
            return pageOf(body['data'] as List? ?? const [], page: page, pageSize: size, total: toInt(meta['total_items'] ?? meta['total']));
          },
          itemBuilder: (context, p) => RecordCard(
            title: Fmt.text(p['product_name_tally'] ?? p['product_name']),
            trailing: p['best_price'] == null
                ? const StatusChip('pending', label: 'No price')
                : Text(Fmt.money(p['best_price'], currency: p['best_currency']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.success)),
            lines: [
              MetaLine(Icons.qr_code_2, [p['product_code'], p['brand_name'], p['category_name'], p['sub_category_name']].where((e) => e != null && '$e'.isNotEmpty).join('  ·  ')),
              if (p['uom_code'] != null) MetaLine(Icons.straighten, 'UOM ${p['uom_code']}'),
            ],
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Quotes(ctx: widget.ctx, product: p))),
          ),
        ),
      );
}

class _Quotes extends StatelessWidget {
  const _Quotes({required this.ctx, required this.product});
  final ErpContext ctx;
  final Map<String, dynamic> product;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(Fmt.text(product['product_name_tally'] ?? product['product_name']), overflow: TextOverflow.ellipsis)),
        body: DetailLoader<List<Map<String, dynamic>>>(
          load: () async {
            final d = await ctx.api.get('/inventory/product-prices/${product['product_id']}/suppliers');
            final list = d is List ? d : (d is Map ? (d['items'] ?? d['suppliers'] ?? const []) : const []);
            return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (context, quotes, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            DetailSection(title: 'Product', rows: [
              ('Code', Fmt.text(product['product_code'])),
              ('Barcode', Fmt.text(product['barcode'])),
              ('Brand', Fmt.text(product['brand_name'])),
              ('Category', [product['category_name'], product['sub_category_name']].where((e) => e != null).join(' › ')),
              ('Best price', product['best_price'] == null ? null : Fmt.money(product['best_price'], currency: product['best_currency'])),
            ]),
            Text('Supplier quotes (${quotes.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (quotes.isEmpty) const Text(noDataText, style: TextStyle(color: AppColors.slate500)),
            for (final q in quotes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(Fmt.text(q['supplier_name']), style: const TextStyle(fontWeight: FontWeight.w600))),
                        Text(Fmt.money(q['unit_price'], currency: q['currency']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
                      ]),
                      Text([q['city_name'], q['state_name'], q['country_name']].where((e) => e != null).join(', '), style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                      if (q['moq'] != null) Text('MOQ ${Fmt.qty(q['moq'])}'),
                      if (q['notes'] != null) Text('${q['notes']}'),
                      PhoneActions(phone: q['contact_calling_number']),
                      if (q['contact_wechat_number'] != null) Text('WeChat: ${q['contact_wechat_number']}', style: const TextStyle(color: AppColors.slate600)),
                      Text('Updated ${Fmt.date(q['updated_at'])}', style: const TextStyle(fontSize: 12, color: AppColors.slate400)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      );
}
