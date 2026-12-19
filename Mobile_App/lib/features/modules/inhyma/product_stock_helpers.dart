import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';

const kStockWarehouses = ['mumbai', 'ahmedabad', 'indore'];

const kProductStockSortOptions = <String, String>{
  'default': 'Default order',
  'sr_no': 'Sr. No.',
  'name': 'Product Name',
  'code': 'Product Code',
  'brand': 'Brand',
  'sub_category': 'Sub Category',
  'total_qty': 'Total Qty',
  'mumbai': 'Mumbai (In Stock)',
  'mumbai_transit': 'Mumbai (Transit)',
  'mumbai_ordered': 'Mumbai (Ordered)',
  'ahmedabad': 'Ahmedabad (In Stock)',
  'ahmedabad_transit': 'Ahmedabad (Transit)',
  'ahmedabad_ordered': 'Ahmedabad (Ordered)',
  'indore': 'Indore (In Stock)',
  'indore_transit': 'Indore (Transit)',
  'indore_ordered': 'Indore (Ordered)',
};

/// Permission checks matching `Inhyma_ERP/backend/app/inventory/routes.py` & `ProductStockPage.tsx`.
class ProductStockAccess {
  const ProductStockAccess({
    required this.canView,
    required this.canExport,
    required this.canViewTransactions,
  });

  final bool canView;
  final bool canExport;
  final bool canViewTransactions;

  factory ProductStockAccess.of(ErpContext ctx) {
    final admin = ctx.isSuperAdmin;
    final view = admin || ctx.canAny(const ['product_stock.view', 'product_stock.manage', 'stock_transactions.view', 'stock_transactions.manage']);
    final export = admin || ctx.canAny(const ['product_stock.export', 'product_stock.manage']);
    final tx = admin || ctx.canAny(const ['stock_transactions.view', 'stock_transactions.manage', 'product_stock.view', 'product_stock.manage']);
    return ProductStockAccess(canView: view, canExport: export, canViewTransactions: tx);
  }
}

class ProductStockSummary {
  const ProductStockSummary({
    required this.totalPhysical,
    required this.totalTransit,
    required this.totalOrdered,
  });

  final double totalPhysical;
  final double totalTransit;
  final double totalOrdered;
}

class GoodsExpectedSummary {
  const GoodsExpectedSummary({
    required this.totalUnits,
    required this.uniqueContainers,
    required this.totalShipments,
  });

  final double totalUnits;
  final int uniqueContainers;
  final int totalShipments;
}

double _d(dynamic v) => Fmt.num_(v) ?? 0;

bool hasNegativeStockInAnyBucket(Map<String, dynamic> item) {
  for (final w in kStockWarehouses) {
    if (_d(item[w]) < 0 || _d(item['${w}_transit']) < 0 || _d(item['${w}_ordered']) < 0) return true;
  }
  return _d(item['total_qty']) < 0;
}

String stockStatusLabel(Map<String, dynamic> item) {
  final total = _d(item['total_qty']);
  if (total < 0) return 'Negative Stock';
  if (total > 0) return 'Available';
  return 'Zero Stock';
}

bool hasCellBreakup(Map<String, dynamic> item, String colKey, num qty) {
  final flags = item['breakup_flags'];
  if (flags is List) return flags.map((e) => '$e').contains(colKey);
  return qty != 0;
}

String productDisplayName(Map<String, dynamic> item) {
  final a = '${item['product_name_tally'] ?? ''}'.trim();
  if (a.isNotEmpty && a != '-') return a;
  final b = '${item['product_name'] ?? ''}'.trim();
  if (b.isNotEmpty && b != '-') return b;
  return '-';
}

ProductStockSummary computeStockSummary(List<Map<String, dynamic>> items) {
  var phys = 0.0;
  var transit = 0.0;
  var ordered = 0.0;
  for (final item in items) {
    for (final w in kStockWarehouses) {
      phys += _d(item[w]);
      transit += _d(item['${w}_transit']);
      ordered += _d(item['${w}_ordered']);
    }
  }
  return ProductStockSummary(totalPhysical: phys, totalTransit: transit, totalOrdered: ordered);
}

GoodsExpectedSummary computeGoodsExpectedSummary(List<Map<String, dynamic>> items) {
  var units = 0.0;
  final containers = <String>{};
  for (final item in items) {
    units += _d(item['quantity']);
    final c = '${item['container_no'] ?? item['consignment_no'] ?? ''}'.trim();
    if (c.isNotEmpty && c != '-') containers.add(c);
  }
  return GoodsExpectedSummary(totalUnits: units, uniqueContainers: containers.length, totalShipments: items.length);
}

List<Map<String, dynamic>> sortStockItems(
  List<Map<String, dynamic>> items, {
  required String sortKey,
  required bool ascending,
}) {
  if (sortKey == 'default' || sortKey.isEmpty) return items;
  final list = List<Map<String, dynamic>>.from(items);
  list.sort((a, b) {
    int cmp;
    switch (sortKey) {
      case 'sr_no':
        cmp = _d(a['sr_no']).compareTo(_d(b['sr_no']));
        break;
      case 'name':
        cmp = productDisplayName(a).toLowerCase().compareTo(productDisplayName(b).toLowerCase());
        break;
      case 'code':
        cmp = '${a['product_code'] ?? ''}'.toLowerCase().compareTo('${b['product_code'] ?? ''}'.toLowerCase());
        break;
      case 'brand':
        cmp = '${a['brand'] ?? ''}'.toLowerCase().compareTo('${b['brand'] ?? ''}'.toLowerCase());
        break;
      case 'sub_category':
        cmp = '${a['sub_category'] ?? ''}'.toLowerCase().compareTo('${b['sub_category'] ?? ''}'.toLowerCase());
        break;
      default:
        cmp = _d(a[sortKey]).compareTo(_d(b[sortKey]));
        break;
    }
    return ascending ? cmp : -cmp;
  });
  return list;
}

String _csvCell(dynamic v) {
  final s = v == null ? '' : '$v';
  if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

String buildProductStockCsv(List<Map<String, dynamic>> items) {
  final buf = StringBuffer();
  buf.writeln([
    'Sr. No.',
    'Product Name (As Per Tally)',
    'Product Code',
    'Brand',
    'Category',
    'Sub Category',
    'HSN',
    'GST',
    'Mumbai',
    'Mumbai Transit',
    'Mumbai Ordered',
    'Ahmedabad',
    'Ahmedabad Transit',
    'Ahmedabad Ordered',
    'Indore',
    'Indore Transit',
    'Indore Ordered',
    'Total Net stock',
  ].map(_csvCell).join(','));
  for (final item in items) {
    buf.writeln([
      item['sr_no'] ?? '',
      productDisplayName(item),
      item['product_code'] ?? '-',
      item['brand'] ?? '-',
      item['category'] ?? '-',
      item['sub_category'] ?? '-',
      item['hsn_code'] ?? '-',
      item['gst_rate'] ?? '18%',
      _d(item['mumbai']),
      _d(item['mumbai_transit']),
      _d(item['mumbai_ordered']),
      _d(item['ahmedabad']),
      _d(item['ahmedabad_transit']),
      _d(item['ahmedabad_ordered']),
      _d(item['indore']),
      _d(item['indore_transit']),
      _d(item['indore_ordered']),
      _d(item['total_qty']),
    ].map(_csvCell).join(','));
  }
  return buf.toString();
}

String buildGoodsExpectedCsv(List<Map<String, dynamic>> items) {
  final buf = StringBuffer();
  buf.writeln([
    'Sr. No.',
    'Machine / Product Name',
    'Product Code',
    'Container / Consignment No',
    'Supplier',
    'Warehouse',
    'Quantity',
    'UOM',
    'ETD (Origin Date)',
    'ETA Port Date',
    'Expected Arrival Date',
    'Status',
  ].map(_csvCell).join(','));
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    buf.writeln([
      item['sr_no'] ?? (i + 1),
      item['product_name'] ?? '',
      item['product_code'] ?? '-',
      item['container_no'] ?? item['consignment_no'] ?? '-',
      item['supplier_name'] ?? '-',
      item['warehouse'] ?? '-',
      _d(item['quantity']),
      item['uom'] ?? 'NOS',
      item['etd_origin_date'] ?? '-',
      item['eta_port_date'] ?? '-',
      item['expected_arrival_date'] ?? '-',
      item['status'] ?? '-',
    ].map(_csvCell).join(','));
  }
  return buf.toString();
}

Future<void> exportCsvFile(BuildContext context, String fileName, String csvContent) async {
  try {
    final dir = await getTemporaryDirectory();
    final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final file = File('${dir.path}/$safe');
    await file.writeAsString(csvContent);
    if (!context.mounted) return;
    final res = await OpenFilex.open(file.path, type: 'text/csv');
    if (res.type != ResultType.done && context.mounted) {
      showSnack(context, 'Saved $safe (no spreadsheet app found to open it).');
    }
  } catch (e) {
    if (context.mounted) showSnack(context, 'Export failed: $e', error: true);
  }
}

/// Modal dialog showing complete Consignment / Stock Transfer details.
Future<void> showConsignmentDetailDialog(
  BuildContext context, {
  required Map<String, dynamic> row,
  required String productName,
  String? fallbackWarehouse,
}) {
  final conNo = '${row['consignment_no'] ?? row['invoice_no'] ?? row['container_no'] ?? '-'}';
  final isTransfer = '${row['source_type'] ?? ''}'.toLowerCase() == 'stock_transfer';
  final gross = row['gross_quantity'];
  final booked = row['booked_quantity'];

  return showDialog<void>(
    context: context,
    builder: (dCtx) => AlertDialog(
      title: Text(isTransfer ? 'Transfer Details: $conNo' : 'Consignment Details: $conNo', style: const TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _kv('Product', productName),
            _kv('Supplier / Source', '${row['supplier_name'] ?? '-'}'),
            _kv('Warehouse', '${row['warehouse'] ?? fallbackWarehouse ?? '-'}'),
            _kv('Net Quantity', '${Fmt.qty(row['quantity'])} ${row['uom'] ?? 'Units'}'),
            if (gross != null && _d(gross) != _d(row['quantity'])) _kv('Gross Quantity', Fmt.qty(gross)),
            if (booked != null && _d(booked) > 0) _kv('Booked (FIFO)', '-${Fmt.qty(booked)}'),
            _kv('Inv. / Cons No', conNo),
            _kv('Inv. / PO Date', _dateOrRaw(row['invoice_date'] ?? row['date'] ?? row['ordered_date'])),
            _kv('ETD Origin Date', _dateOrRaw(row['etd_origin_date'])),
            _kv('ETA Port Date', _dateOrRaw(row['eta_port_date'])),
            _kv('Exp. Arrival Date', _dateOrRaw(row['expected_arrival_date'] ?? row['arrival_date'])),
            _kv('Status', '${row['status'] ?? '-'}'),
            if ('${row['remarks'] ?? ''}'.trim().isNotEmpty) _kv('Remarks', '${row['remarks']}'.trim()),
          ],
        ),
      ),
      actions: [
        FilledButton(
          style: inlineFilledStyle(),
          onPressed: () => Navigator.of(dCtx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

String _dateOrRaw(dynamic v) {
  if (v == null) return '-';
  final s = '$v'.trim();
  if (s.isEmpty || s == '-') return '-';
  final formatted = Fmt.date(s);
  return formatted == '-' ? s : formatted;
}

Widget _kv(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.slate400))),
          Expanded(child: SelectableText(value.isEmpty ? '-' : value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
        ],
      ),
    );

/// Bottom sheet displaying `(i)` breakup rows + FIFO-deducted `booked_orders` for a warehouse × type cell.
Future<void> showStockBreakupSheet(
  BuildContext context,
  ErpContext ctx, {
  required Map<String, dynamic> item,
  required String warehouse,
  required String stockType,
}) {
  final pName = productDisplayName(item);
  final whLabel = warehouse.toLowerCase() == 'all' ? 'All Warehouses' : Fmt.label(warehouse);
  final title = switch (stockType) {
    'physical' => '$whLabel · Sale Order Info',
    'transit' => '$whLabel Transit · Breakup',
    _ => '$whLabel Ordered · Breakup',
  };
  final netQty = warehouse.toLowerCase() == 'all'
      ? (stockType == 'physical'
          ? kStockWarehouses.fold<double>(0, (s, w) => s + _d(item[w]))
          : kStockWarehouses.fold<double>(0, (s, w) => s + _d(item['${w}_$stockType'])))
      : _d(stockType == 'physical' ? item[warehouse.toLowerCase()] : item['${warehouse.toLowerCase()}_$stockType']);

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetCtx) => DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                Text('$pName  •  Net Qty: ${Fmt.qty(netQty)} ${item['uom'] ?? ''}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.slate400)),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: StockBreakupView(
              ctx: ctx,
              item: item,
              warehouse: warehouse,
              stockType: stockType,
              scrollController: scrollCtrl,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Reusable breakup list supporting `items` + `booked_orders` (FIFO deducted) and `orders_info` fallback.
class StockBreakupView extends StatefulWidget {
  const StockBreakupView({
    super.key,
    required this.ctx,
    required this.item,
    required this.warehouse,
    required this.stockType,
    this.scrollController,
    this.shrinkWrap = false,
  });

  final ErpContext ctx;
  final Map<String, dynamic> item;
  final String warehouse;
  final String stockType;
  final ScrollController? scrollController;
  final bool shrinkWrap;

  @override
  State<StockBreakupView> createState() => _StockBreakupViewState();
}

class _StockBreakupViewState extends State<StockBreakupView> {
  late Future<Map<String, dynamic>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant StockBreakupView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.warehouse != widget.warehouse ||
        oldWidget.stockType != widget.stockType ||
        productDisplayName(oldWidget.item) != productDisplayName(widget.item)) {
      _future = _load();
    }
  }

  Future<Map<String, dynamic>> _load() async {
    try {
      final raw = await widget.ctx.api.get('/inventory/product-stock/breakup', query: {
        'product_name': productDisplayName(widget.item),
        'warehouse': widget.warehouse,
        'type': widget.stockType,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (_) {
      final fallbackOrders = widget.item['orders_info'];
      if (widget.stockType != 'physical' && fallbackOrders is List && fallbackOrders.isNotEmpty) {
        return {
          'items': [
            for (final o in fallbackOrders.whereType<Map>())
              if (o['_type'] != 'wh_reorder')
                {
                  'consignment_no': o['po_number'] ?? o['consignment_no'],
                  'supplier_name': o['supplier'] ?? o['supplier_name'] ?? '-',
                  'quantity': o['ordered_qty'] ?? o['quantity'] ?? 0,
                  'expected_arrival_date': o['expected_date'] ?? '-',
                  'status': 'Ordered',
                },
          ],
          'booked_orders': const [],
        };
      }
      rethrow;
    }
    return const {'items': [], 'booked_orders': []};
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LinearProgressIndicator(),
          );
        }
        if (snap.hasError) {
          final msg = snap.error is ApiException ? (snap.error as ApiException).message : '${snap.error}';
          return Padding(
            padding: const EdgeInsets.all(14),
            child: ErrorBanner(msg),
          );
        }
        final data = snap.data ?? const {};
        final items = (data['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        final bookedOrders =
            (data['booked_orders'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        if (items.isEmpty && bookedOrders.isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: EmptyState(icon: Icons.inbox_outlined, title: noDataText),
          );
        }

        final isPhysical = widget.stockType == 'physical';
        final pName = productDisplayName(widget.item);

        return ListView(
          controller: widget.scrollController,
          shrinkWrap: widget.shrinkWrap,
          physics: widget.shrinkWrap ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
          children: [
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(noDataText, style: TextStyle(color: AppColors.slate400)),
              )
            else
              for (final r in items)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    onTap: isPhysical
                        ? null
                        : () => showConsignmentDetailDialog(
                              context,
                              row: r,
                              productName: pName,
                              fallbackWarehouse: widget.warehouse,
                            ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            isPhysical
                                ? '${r['order_no'] ?? 'SO'} · ${r['company_name'] ?? '-'}'
                                : '${r['consignment_no'] ?? r['invoice_no'] ?? '-'} · ${r['supplier_name'] ?? '-'}',
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                        ),
                        if (!isPhysical && '${r['source_type'] ?? ''}' == 'stock_transfer')
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.info.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text('Transfer', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppColors.info)),
                          ),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        isPhysical
                            ? [
                                if ('${r['gst_no'] ?? ''}'.trim().isNotEmpty) 'GST ${r['gst_no']}',
                                if ('${r['order_date'] ?? ''}'.trim().isNotEmpty && '${r['order_date']}' != '-')
                                  'Ord ${_dateOrRaw(r['order_date'])}',
                                if ('${r['city_state'] ?? ''}'.trim().isNotEmpty && '${r['city_state']}' != '-') '${r['city_state']}',
                                if ('${r['sales_person'] ?? ''}'.trim().isNotEmpty && '${r['sales_person']}' != '-') '${r['sales_person']}',
                                if ('${r['delivery_date'] ?? ''}'.trim().isNotEmpty && '${r['delivery_date']}' != '-')
                                  'Del ${_dateOrRaw(r['delivery_date'])}',
                                if ('${r['status'] ?? ''}'.trim().isNotEmpty) '${r['status']}',
                              ].join(' · ')
                            : [
                                if ('${r['warehouse'] ?? ''}'.trim().isNotEmpty) '${r['warehouse']}',
                                if ('${r['date'] ?? ''}'.trim().isNotEmpty && '${r['date']}' != '-') _dateOrRaw(r['date']),
                                if ('${r['etd_origin_date'] ?? ''}'.trim().isNotEmpty && '${r['etd_origin_date']}' != '-')
                                  'ETD ${_dateOrRaw(r['etd_origin_date'])}',
                                if ('${r['eta_port_date'] ?? ''}'.trim().isNotEmpty && '${r['eta_port_date']}' != '-')
                                  'ETA ${_dateOrRaw(r['eta_port_date'])}',
                                if ('${r['expected_arrival_date'] ?? ''}'.trim().isNotEmpty && '${r['expected_arrival_date']}' != '-')
                                  'Arr ${_dateOrRaw(r['expected_arrival_date'])}',
                                if ('${r['status'] ?? ''}'.trim().isNotEmpty) '${r['status']}',
                              ].join(' · '),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(Fmt.qty(r['quantity']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        if (!isPhysical && _d(r['booked_quantity']) > 0)
                          Text('Gross ${Fmt.qty(r['gross_quantity'])} · -${Fmt.qty(r['booked_quantity'])}',
                              style: const TextStyle(fontSize: 10.5, color: AppColors.danger)),
                      ],
                    ),
                  ),
                ),
            if (bookedOrders.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Booked Sale Orders (FIFO Deducted)',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.warning),
              ),
              const SizedBox(height: 6),
              for (final bo in bookedOrders)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    title: Text('${bo['order_no'] ?? '-'} · ${bo['company_name'] ?? '-'}',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                    subtitle: Text(
                      [
                        if ('${bo['order_date'] ?? ''}'.trim().isNotEmpty && '${bo['order_date']}' != '-') _dateOrRaw(bo['order_date']),
                        if ('${bo['sales_person'] ?? ''}'.trim().isNotEmpty && '${bo['sales_person']}' != '-') '${bo['sales_person']}',
                        if ('${bo['status'] ?? ''}'.trim().isNotEmpty) '${bo['status']}',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Text('-${Fmt.qty(bo['quantity'])}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.danger)),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// Full Goods Expected Date Report (Marketing) matching `ProductStockPage.tsx`.
class GoodsExpectedReportScreen extends StatefulWidget {
  const GoodsExpectedReportScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<GoodsExpectedReportScreen> createState() => _GoodsExpectedReportScreenState();
}

class _GoodsExpectedReportScreenState extends State<GoodsExpectedReportScreen> {
  final _machineCtrl = TextEditingController();
  String _warehouse = 'All';
  String _status = 'All';
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _machineCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final q = <String, dynamic>{
        'limit': 300,
        if (_machineCtrl.text.trim().isNotEmpty) 'machine': _machineCtrl.text.trim(),
        if (_warehouse != 'All') 'warehouse': _warehouse,
        if (_status != 'All') 'status': _status,
      };
      final raw = await widget.ctx.api.get('/inventory/goods-expected-report', query: q);
      final list = raw is Map
          ? (raw['items'] as List? ?? const [])
          : (raw is List ? raw : const []);
      if (mounted) {
        setState(() => _items = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _reset() {
    setState(() {
      _machineCtrl.clear();
      _warehouse = 'All';
      _status = 'All';
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final access = ProductStockAccess.of(widget.ctx);
    final summary = computeGoodsExpectedSummary(_items);
    final hasFilters = _machineCtrl.text.trim().isNotEmpty || _warehouse != 'All' || _status != 'All';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Goods Expected Report'),
        actions: [
          if (access.canExport && _items.isNotEmpty)
            IconButton(
              tooltip: 'Export CSV',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => exportCsvFile(context, 'Goods_Expected_Date_Report.csv', buildGoodsExpectedCsv(_items)),
            ),
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 32),
          children: [
            TextField(
              controller: _machineCtrl,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'Machine name, code, container, supplier...',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_machineCtrl.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _machineCtrl.clear();
                          _load();
                        },
                      ),
                    IconButton(tooltip: 'Search', icon: const Icon(Icons.arrow_forward, size: 18), onPressed: _load),
                  ],
                ),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _warehouse,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Destination', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All Warehouses')),
                      DropdownMenuItem(value: 'Mumbai', child: Text('Mumbai')),
                      DropdownMenuItem(value: 'Ahmedabad', child: Text('Ahmedabad')),
                      DropdownMenuItem(value: 'Indore', child: Text('Indore')),
                    ],
                    onChanged: (v) {
                      setState(() => _warehouse = v ?? 'All');
                      _load();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _status,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Status', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text('All Statuses')),
                      DropdownMenuItem(value: 'In Transit', child: Text('In Transit')),
                      DropdownMenuItem(value: 'Ordered', child: Text('Ordered')),
                      DropdownMenuItem(value: 'Customs Cleared', child: Text('Customs Cleared')),
                    ],
                    onChanged: (v) {
                      setState(() => _status = v ?? 'All');
                      _load();
                    },
                  ),
                ),
              ],
            ),
            if (hasFilters) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                  icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                  label: const Text('Reset'),
                  onPressed: _reset,
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _StockKpi('Expected Units', Fmt.qty(summary.totalUnits), AppColors.info)),
                const SizedBox(width: 8),
                Expanded(child: _StockKpi('Containers', '${summary.uniqueContainers}', AppColors.primary)),
                const SizedBox(width: 8),
                Expanded(child: _StockKpi('Shipments', '${summary.totalShipments}', AppColors.success)),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
            ],
            const SizedBox(height: 10),
            if (_loading)
              const Padding(padding: EdgeInsets.symmetric(vertical: 40), child: Center(child: CircularProgressIndicator()))
            else if (_items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: EmptyState(
                  icon: Icons.local_shipping_outlined,
                  title: noDataText,
                  message: 'No incoming machine shipments matched your filters.',
                ),
              )
            else
              for (final r in _items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RecordCard(
                    title: '${r['product_name'] ?? '-'}',
                    trailing: Text('${Fmt.qty(r['quantity'])} ${r['uom'] ?? 'NOS'}',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.primary)),
                    onTap: () => showConsignmentDetailDialog(
                      context,
                      row: r,
                      productName: '${r['product_name'] ?? '-'}',
                    ),
                    lines: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if ('${r['product_code'] ?? ''}'.trim().isNotEmpty && '${r['product_code']}' != '-')
                            _TinyPill('${r['product_code']}', AppColors.slate400),
                          _TinyPill('${r['warehouse'] ?? '-'}', AppColors.success),
                          StatusChip('${r['status'] ?? 'In Transit'}'),
                        ],
                      ),
                      MetaLine(Icons.inventory_2_outlined,
                          '${r['container_no'] ?? r['consignment_no'] ?? '-'}  •  ${r['supplier_name'] ?? '-'}'),
                      MetaLine(Icons.event_outlined,
                          'ETD ${_dateOrRaw(r['etd_origin_date'])}  •  ETA ${_dateOrRaw(r['eta_port_date'])}  •  Arr ${_dateOrRaw(r['expected_arrival_date'])}'),
                      if ('${r['ordered_date'] ?? ''}'.trim().isNotEmpty && '${r['ordered_date']}' != '-')
                        MetaLine(Icons.receipt_long_outlined, 'PO Date ${_dateOrRaw(r['ordered_date'])}'),
                    ],
                    footer: Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                          icon: const Icon(Icons.visibility_outlined, size: 16),
                          label: const Text('View Details'),
                          onPressed: () => showConsignmentDetailDialog(
                            context,
                            row: r,
                            productName: '${r['product_name'] ?? '-'}',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _StockKpi extends StatelessWidget {
  const _StockKpi(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11, color: AppColors.slate400, fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color)),
            ],
          ),
        ),
      );
}

class _TinyPill extends StatelessWidget {
  const _TinyPill(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}
