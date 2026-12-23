import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'yl_order_form.dart';

const _ylStages = <(String, String)>[
  ('all', 'All'),
  ('pending', 'Pending'),
  ('confirmed', 'Confirmed'),
  ('dispatched', 'Dispatched'),
  ('lr', 'LR'),
  ('cancelled', 'Cancelled'),
];

String _norm(dynamic s) {
  final v = '${s ?? 'pending'}'.trim().toLowerCase();
  return v == 'sales_confirmed' ? 'confirmed' : v;
}

/// Yinglima › Sale › Sale Process — stage tabs with counts (GET /sales/metrics), search, date presets,
/// detail with items & shipment data; with `sale_process.approve`: confirm, back to pending, cancel,
/// dispatch (outward stock movement) and LR — the transitions sales/service.py allows.
class YlSaleProcessScreen extends StatefulWidget {
  const YlSaleProcessScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<YlSaleProcessScreen> createState() => _YlSaleProcessScreenState();
}

class _YlSaleProcessScreenState extends State<YlSaleProcessScreen> {
  String _stage = 'all';
  DateFilter _dates = DateFilter.empty;
  Map<String, dynamic> _metrics = const {};
  int _tick = 0;

  Future<void> _loadMetrics() async {
    try {
      final d = await widget.ctx.api.get('/sales/metrics', query: _dates.toQuery());
      if (d is Map && mounted) setState(() => _metrics = Map<String, dynamic>.from(d));
    } on ApiException {
      // counts are decoration only
    }
  }

  @override
  void initState() {
    super.initState();
    _loadMetrics();
  }

  int? _count(String k) {
    final m = _metrics[k] ?? (k == 'confirmed' ? _metrics['sales_confirmed'] : null);
    return m is Map ? toInt(m['count']) : null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sale Process')),
      floatingActionButton: widget.ctx.isSuperAdmin || widget.ctx.canAny(['sale_process.create', 'sale_process.manage'])
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_shopping_cart),
              label: const Text('New order'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => YlOrderFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) {
                  setState(() => _tick++);
                  _loadMetrics();
                }
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_stage|${_dates.toQuery()}|$_tick',
        searchHint: 'Search order no, buyer, consignment…',
        emptyTitle: 'No sale orders here',
        header: Column(children: [
          StageTabs(tabs: [for (final s in _ylStages) StageTab(key: s.$1, label: s.$2, count: _count(s.$1))], selected: _stage, onSelect: (k) => setState(() => _stage = k)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: DateRangeFilterChip(value: _dates, onChanged: (d) {
                setState(() => _dates = d);
                _loadMetrics();
              }),
            ),
          ),
        ]),
        loader: (page, search, cancel) async {
          const size = 25;
          final d = await widget.ctx.api.get('/sales/orders', query: {
            'page': page,
            'page_size': size,
            'search': search,
            if (_stage != 'all') 'status': _stage,
            ..._dates.toQuery(),
          }, cancel: cancel) as Map;
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, o) => RecordCard(
          title: '${Fmt.text(o['order_no'])} · ${Fmt.text(o['buyer_name'])}',
          trailing: StatusChip(_norm(o['status']), label: Fmt.label(_norm(o['status']))),
          lines: [
            MetaLine(Icons.event_outlined, 'Order ${Fmt.date(o['order_date'])}  ·  Delivery ${Fmt.date(o['delivery_date'])}'),
            if (o['consignment_code'] != null) MetaLine(Icons.inventory_2_outlined, 'Consignment ${o['consignment_code']}${o['container_no'] != null ? '  ·  ${o['container_no']}' : ''}'),
            if (o['buyer_branch_name'] != null || o['organization_name'] != null) MetaLine(Icons.apartment_outlined, [o['organization_name'], o['buyer_branch_name']].where((e) => e != null).join('  ·  ')),
          ],
          footer: Row(children: [
            Text(Fmt.money(o['total_amount'], currency: o['currency']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
            const Spacer(),
            Text('${Fmt.qty(o['total_quantity'])} qty · ${o['item_count'] ?? 0} items', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _YlOrderDetail(ctx: widget.ctx, id: '${o['id']}', title: '${o['order_no']}')));
            if (changed == true && mounted) {
              setState(() => _tick++);
              _loadMetrics();
            }
          },
        ),
      ),
    );
  }
}

class _YlOrderDetail extends StatefulWidget {
  const _YlOrderDetail({required this.ctx, required this.id, required this.title});
  final ErpContext ctx;
  final String id;
  final String title;
  @override
  State<_YlOrderDetail> createState() => _YlOrderDetailState();
}

class _YlOrderDetailState extends State<_YlOrderDetail> {
  bool _changed = false;
  Key _key = UniqueKey();

  bool get _canApprove => widget.ctx.isSuperAdmin || widget.ctx.can('sale_process.approve');

  void _refresh() => setState(() {
        _changed = true;
        _key = UniqueKey();
      });

  Future<void> _status(String target, {bool needRemarks = false}) async {
    final remarks = TextEditingController();
    final lr = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(target == 'lr' ? 'Mark LR' : 'Move to ${Fmt.label(target)}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (target == 'lr') TextField(controller: lr, decoration: const InputDecoration(labelText: 'LR no')),
          if (target == 'lr') const SizedBox(height: 12),
          TextField(controller: remarks, minLines: 2, maxLines: 4, decoration: InputDecoration(labelText: needRemarks ? 'Reason *' : 'Remarks')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          FilledButton(onPressed: () => Navigator.pop(d, !needRemarks || remarks.text.trim().isNotEmpty), child: const Text('Confirm')),
        ],
      ),
    );
    final body = {'status': target, if (remarks.text.trim().isNotEmpty) 'remarks': remarks.text.trim(), if (lr.text.trim().isNotEmpty) 'lr_no': lr.text.trim()};
    remarks.dispose();
    lr.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/sales/orders/${widget.id}/status', body: body);
      if (mounted) showSnack(context, 'Updated.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _dispatch(Map<String, dynamic> o) async {
    final transporter = TextEditingController(text: '${o['transporter_name'] ?? ''}');
    final vehicle = TextEditingController();
    final container = TextEditingController(text: '${o['container_no'] ?? ''}');
    final location = TextEditingController(text: 'Main Godown');
    final remarks = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Dispatch (outward stock)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const Text('Creates the warehouse outward stock movement for all items, as on the web.', style: TextStyle(color: AppColors.slate500)),
              const SizedBox(height: 12),
              TextField(controller: location, decoration: const InputDecoration(labelText: 'Warehouse location')),
              const SizedBox(height: 12),
              TextField(controller: transporter, decoration: const InputDecoration(labelText: 'Transporter')),
              const SizedBox(height: 12),
              TextField(controller: vehicle, decoration: const InputDecoration(labelText: 'Vehicle no')),
              const SizedBox(height: 12),
              TextField(controller: container, decoration: const InputDecoration(labelText: 'Container no')),
              const SizedBox(height: 12),
              TextField(controller: remarks, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Remarks')),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Dispatch')),
            ]),
          ),
        ),
      ),
    );
    String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final body = {
      'movement_date': Fmt.apiDate(DateTime.now()),
      if (v(location) != null) 'warehouse_location': v(location),
      if (v(transporter) != null) 'transporter_name': v(transporter),
      if (v(vehicle) != null) 'vehicle_no': v(vehicle),
      if (v(container) != null) 'container_no': v(container),
      if (v(remarks) != null) 'remarks': v(remarks),
    };
    for (final c in [transporter, vehicle, container, location, remarks]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/sales/orders/${widget.id}/dispatch', body: body);
      if (mounted) showSnack(context, 'Dispatched.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text('Order ${widget.title}')),
        body: DetailLoader<Map<String, dynamic>>(
          key: _key,
          load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/sales/orders/${widget.id}') as Map),
          builder: (context, o, _) {
            final cur = o['currency']?.toString();
            final st = _norm(o['status']);
            final items = (o['items'] is List ? o['items'] as List : const []).whereType<Map>().toList();
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(Fmt.text(o['buyer_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                      StatusChip(st, label: Fmt.label(st)),
                    ]),
                    const SizedBox(height: 8),
                    Text(Fmt.money(o['total_amount'], currency: cur), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.primary)),
                    Text('Basic ${Fmt.money(o['total_basic'], currency: cur)}  ·  Tax ${Fmt.money(o['total_tax'], currency: cur)}', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              if (_canApprove)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (st == 'pending') FilledButton.tonalIcon(icon: const Icon(Icons.check), label: const Text('Confirm'), onPressed: () => _status('confirmed')),
                    if (st == 'confirmed') FilledButton.tonalIcon(icon: const Icon(Icons.local_shipping_outlined), label: const Text('Dispatch'), onPressed: () => _dispatch(o)),
                    if (st == 'confirmed') FilledButton.tonalIcon(icon: const Icon(Icons.undo), label: const Text('Back to pending'), onPressed: () => _status('pending')),
                    if (st == 'dispatched') FilledButton.tonalIcon(icon: const Icon(Icons.receipt_long_outlined), label: const Text('Mark LR'), onPressed: () => _status('lr')),
                    if (st == 'pending' || st == 'confirmed')
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(foregroundColor: AppColors.danger),
                        icon: const Icon(Icons.cancel_outlined),
                        label: const Text('Cancel'),
                        onPressed: () => _status('cancelled', needRemarks: true),
                      ),
                  ]),
                ),
              DetailSection(title: 'Order', rows: [
                ('Order no', Fmt.text(o['order_no'])),
                ('Order date', Fmt.date(o['order_date'])),
                ('Delivery date', Fmt.date(o['delivery_date'])),
                ('Organization', Fmt.text(o['organization_name'])),
                ('Buyer branch', Fmt.text(o['buyer_branch_name'])),
                ('Consignment', Fmt.text(o['consignment_code'])),
                ('Remarks', Fmt.text(o['remarks'])),
                ('Created by', Fmt.text(o['created_by_name'])),
              ]),
              DetailSection(title: 'Shipment', rows: [
                ('Container / BL', [o['container_no'], o['bl_no']].where((e) => e != null).join(' · ')),
                ('LR no', Fmt.text(o['lr_no'])),
                ('Transporter', Fmt.text(o['transporter_name'])),
                ('Ports', [o['port_of_loading'], o['port_of_discharge']].where((e) => e != null).join(' → ')),
                ('ETD / ETA', '${Fmt.date(o['etd_origin_date'])} / ${Fmt.date(o['eta_port_date'])}'),
                ('Ocean freight', o['ocean_freight_usd'] == null ? null : 'USD ${Fmt.qty(o['ocean_freight_usd'])}'),
                ('Local charges', o['local_charges_coc_usd'] == null ? null : 'USD ${Fmt.qty(o['local_charges_coc_usd'])}'),
                ('USD rate', Fmt.text(o['usd_exchange_rate'])),
                ('Profit %', Fmt.text(o['profit_percent'])),
                ('Stock movement', Fmt.text(o['stock_movement_number'])),
              ]),
              if (items.isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Items (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                      for (final i in items) ...[
                        const Divider(height: 18),
                        Text(Fmt.text(i['product_name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                        if (i['product_code'] != null) Text('${i['product_code']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                        const SizedBox(height: 4),
                        Row(children: [
                          Expanded(child: Text('${Fmt.qty(i['quantity'])} ${i['uom'] ?? i['uom_code'] ?? ''} × ${Fmt.money(i['unit_price'] ?? i['rate'], currency: cur)}', style: const TextStyle(fontSize: 13))),
                          Text(Fmt.money(i['item_total'] ?? i['total'] ?? i['amount'], currency: cur), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ]),
                      ],
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}
