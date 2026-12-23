import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/ops_forms.dart';

const _warehouses = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

Widget _itemsCard(String title, List<Map> items, {bool money = true}) => Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$title (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final i in items) ...[
            const Divider(height: 18),
            Text(Fmt.text(i['product_name']), style: const TextStyle(fontWeight: FontWeight.w600)),
            if (i['product_code'] != null) Text('${i['product_code']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            Row(children: [
              Expanded(child: Text('${Fmt.qty(i['quantity'] ?? i['qty'])} ${i['uom'] ?? ''}${money && (i['rate'] ?? i['unit_rate']) != null ? ' × ${Fmt.money(i['rate'] ?? i['unit_rate'])}' : ''}')),
              if (money && (i['amount'] ?? i['total']) != null) Text(Fmt.money(i['amount'] ?? i['total']), style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ],
        ]),
      ),
    );

// =============================================================================== Stock Transfer
/// Inhyma › Inventory › Stock Transfer — tabs with counts, search, from / to warehouse filters, detail with items,
/// status moves gated by `stock_transfer.<stage>` (or stock_transfer.manage), same as inventory/routes.py.
class StockTransferScreen extends StatefulWidget {
  const StockTransferScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StockTransferScreen> createState() => _StockTransferScreenState();
}

class _StockTransferScreenState extends State<StockTransferScreen> {
  static const _tabs = <(String, String)>[('All', 'All'), ('Pending', 'Pending'), ('Confirmed', 'Confirmed'), ('Received', 'Received'), ('Cancel', 'Cancelled')];
  String _tab = 'All';
  Map<String, String> _filters = {};
  Map<String, dynamic> _counts = const {};
  int _tick = 0;

  bool _canViewTab(String t) {
    final c = widget.ctx;
    if (c.isSuperAdmin || c.can('stock_transfer.manage') || c.can('stock_transfer.view')) return true;
    return t != 'All' && c.can('stock_transfer.${t.toLowerCase()}.view');
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs.where((t) => _canViewTab(t.$1)).toList();
    final tab = tabs.any((t) => t.$1 == _tab) ? _tab : (tabs.isEmpty ? 'All' : tabs.first.$1);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock Transfer'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: const [
                FilterField(key: 'from_warehouse', label: 'From', options: _warehouses),
                FilterField(key: 'to_warehouse', label: 'To', options: _warehouses),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: widget.ctx.isSuperAdmin || widget.ctx.canAny(['stock_transfer.create', 'stock_transfer.manage'])
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('New transfer'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StockTransferFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$tab|$_filters|$_tick',
        searchHint: 'Search transfer no, warehouse, added by…',
        emptyTitle: 'No transfers',
        header: StageTabs(
          tabs: [for (final t in tabs) StageTab(key: t.$1, label: t.$2, count: _counts[t.$1.toLowerCase()] == null ? null : toInt(_counts[t.$1.toLowerCase()]))],
          selected: tab,
          onSelect: (t) => setState(() => _tab = t),
        ),
        loader: (page, search, cancel) async {
          const size = 30;
          final body = await widget.ctx.api.getEnvelope('/inventory/stock-transfer', query: {'status': tab, 'search': search, ..._filters, 'skip': (page - 1) * size, 'limit': size}, cancel: cancel);
          final data = Map<String, dynamic>.from((body['data'] ?? const {}) as Map);
          final meta = Map<String, dynamic>.from((body['meta'] ?? const {}) as Map);
          if (data['tab_counts'] is Map && mounted) setState(() => _counts = Map<String, dynamic>.from(data['tab_counts'] as Map));
          return pageOf(data['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(meta['total']));
        },
        itemBuilder: (context, t) => RecordCard(
          title: '${Fmt.text(t['transfer_no'])} · ${Fmt.text(t['from_warehouse'])} → ${Fmt.text(t['to_warehouse'])}',
          trailing: StatusChip('${t['status']}'),
          lines: [
            MetaLine(Icons.event_outlined, Fmt.date(t['transfer_date'])),
            if (t['added_by'] != null) MetaLine(Icons.person_outline, '${t['added_by']}'),
            if (t['remarks'] != null) MetaLine(Icons.notes, '${t['remarks']}'),
          ],
          footer: t['total_amount'] == null ? null : Text(Fmt.money(t['total_amount']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _TransferDetail(ctx: widget.ctx, id: '${t['id']}')));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class _TransferDetail extends StatefulWidget {
  const _TransferDetail({required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;
  @override
  State<_TransferDetail> createState() => _TransferDetailState();
}

class _TransferDetailState extends State<_TransferDetail> {
  bool _changed = false;
  Key _key = UniqueKey();

  bool _may(String target) => widget.ctx.isSuperAdmin || widget.ctx.can('stock_transfer.manage') || widget.ctx.can('stock_transfer.${target.toLowerCase()}');

  List<String> _next(String current) => switch (current) {
        'Pending' => ['Confirmed', 'Cancel'],
        'Confirmed' => ['Received', 'Pending', 'Cancel'],
        'Received' => ['Cancel'],
        _ => const [],
      };

  Future<void> _move(String target) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Mark as ${target == 'Cancel' ? 'Cancelled' : target}?'),
        content: Text(target == 'Received'
            ? 'Stock will be added to the destination warehouse.'
            : target == 'Cancel'
                ? 'Any stock already moved for this transfer is reversed.'
                : 'The transfer moves to $target.'),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirm'))],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/inventory/stock-transfer/${widget.id}/status', body: {'status': target});
      if (mounted) showSnack(context, 'Transfer updated.');
      setState(() {
        _changed = true;
        _key = UniqueKey();
      });
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_changed);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('Stock Transfer')),
          body: DetailLoader<Map<String, dynamic>>(
            key: _key,
            load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/inventory/stock-transfer/${widget.id}') as Map),
            builder: (context, t, _) {
              final status = '${t['status']}';
              final items = (t['items'] is List ? t['items'] as List : const []).whereType<Map>().toList();
              final next = _next(status).where(_may).toList();
              return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                DetailSection(title: '${t['transfer_no'] ?? 'Transfer'}', trailing: StatusChip(status), rows: [
                  ('From', Fmt.text(t['from_warehouse'])),
                  ('To', Fmt.text(t['to_warehouse'])),
                  ('Date', Fmt.date(t['transfer_date'])),
                  ('Added by', Fmt.text(t['added_by'])),
                  ('Total', t['total_amount'] == null ? null : Fmt.money(t['total_amount'])),
                  ('Remarks', Fmt.text(t['remarks'])),
                ]),
                if (next.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final n in next)
                        FilledButton.tonal(
                          style: n == 'Cancel' ? FilledButton.styleFrom(foregroundColor: AppColors.danger) : null,
                          onPressed: () => _move(n),
                          child: Text(n == 'Cancel' ? 'Cancel transfer' : 'Mark $n'),
                        ),
                    ]),
                  ),
                if (status == 'Confirmed' && _may('Received'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.move_to_inbox_outlined),
                      label: const Text('Receive into main warehouse'),
                      onPressed: () async {
                        try {
                          await widget.ctx.api.post('/inventory/stock-transfer/${widget.id}/receive-to-main', body: const {});
                          if (context.mounted) showSnack(context, 'Received into the main warehouse.');
                          setState(() {
                            _changed = true;
                            _key = UniqueKey();
                          });
                        } on ApiException catch (e) {
                          if (context.mounted) showSnack(context, e.message, error: true);
                        }
                      },
                    ),
                  ),
                if (items.isNotEmpty) _itemsCard('Items', items),
                const SizedBox(height: 12),
                OtherFields(data: t, exclude: const {'transfer_no', 'from_warehouse', 'to_warehouse', 'transfer_date', 'added_by', 'total_amount', 'remarks', 'status', 'sr_no'}),
              ]);
            },
          ),
        ),
      );
}

// ============================================================================= Stock Adjustment
/// Inhyma › Inventory › Stock Adjustment — Stock IN / OUT, purpose and warehouse filters, search, detail (read-only).
class StockAdjustmentScreen extends StatefulWidget {
  const StockAdjustmentScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StockAdjustmentScreen> createState() => _StockAdjustmentScreenState();
}

class _StockAdjustmentScreenState extends State<StockAdjustmentScreen> {
  Map<String, String> _filters = {};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Stock Adjustment'),
          actions: [
            FilterButton(
              count: _filters.length,
              onPressed: () async {
                final next = await showFilterSheet(context, current: _filters, fields: const [
                  FilterField(key: 'type', label: 'Type', options: {'Stock IN': 'Stock IN', 'Stock OUT': 'Stock OUT'}),
                  FilterField(key: 'purpose', label: 'Purpose', options: {'Return From Client': 'Return From Client', 'Split': 'Split', 'Damage': 'Damage'}),
                  FilterField(key: 'warehouse', label: 'Warehouse', options: _warehouses),
                ]);
                if (next != null) setState(() => _filters = next);
              },
            ),
          ],
        ),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_filters',
          searchHint: 'Search adjustment no, client, invoice…',
          emptyTitle: 'No adjustments',
          loader: (page, search, cancel) async {
            const size = 30;
            final d = await widget.ctx.api.get('/inventory/stock-adjustment', query: {'search': search, ..._filters, 'skip': (page - 1) * size, 'limit': size}, cancel: cancel) as Map;
            return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
          },
          itemBuilder: (context, a) => RecordCard(
            title: '${Fmt.text(a['adjustment_no'])}${a['client_name'] != null ? ' · ${a['client_name']}' : ''}',
            trailing: StatusChip('${a['type']}'.contains('IN') ? 'completed' : 'pending', label: Fmt.text(a['type'])),
            lines: [
              MetaLine(Icons.event_outlined, '${Fmt.date(a['adjustment_date'])}  ·  ${a['warehouse'] ?? ''}'),
              MetaLine(Icons.label_outline, Fmt.text(a['purpose'])),
              if (a['invoice_no'] != null) MetaLine(Icons.receipt_outlined, 'Invoice ${a['invoice_no']}'),
            ],
            footer: a['total_amount'] == null ? null : Text(Fmt.money(a['total_amount']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _AdjustmentDetail(ctx: widget.ctx, id: '${a['id']}'))),
          ),
        ),
      );
}

class _AdjustmentDetail extends StatelessWidget {
  const _AdjustmentDetail({required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Stock Adjustment')),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/inventory/stock-adjustment/$id') as Map),
          builder: (context, a, _) {
            final items = (a['items'] is List ? a['items'] as List : const []).whereType<Map>().toList();
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              DetailSection(title: '${a['adjustment_no'] ?? 'Adjustment'}', rows: [
                ('Date', Fmt.date(a['adjustment_date'])),
                ('Type', Fmt.text(a['type'])),
                ('Purpose', Fmt.text(a['purpose'])),
                ('Warehouse', Fmt.text(a['warehouse'])),
                ('Client', Fmt.text(a['client_name'])),
                ('Invoice no', Fmt.text(a['invoice_no'])),
                ('Total', a['total_amount'] == null ? null : Fmt.money(a['total_amount'])),
                ('Created by', Fmt.text(a['created_by'])),
                ('Remarks', Fmt.text(a['remarks'])),
              ]),
              if (items.isNotEmpty) _itemsCard('Items', items),
            ]);
          },
        ),
      );
}

// ============================================================================ Discount Payments
/// Inhyma › Sales › Discount Payments — pending / completed with counts, warehouse filter, search;
/// record a settlement amount (PATCH /sales/discount-payments/{id} {amount}) like the web.
class DiscountPaymentsScreen extends StatefulWidget {
  const DiscountPaymentsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<DiscountPaymentsScreen> createState() => _DiscountPaymentsScreenState();
}

class _DiscountPaymentsScreenState extends State<DiscountPaymentsScreen> {
  String _tab = 'all';
  Map<String, String> _filters = {};
  Map<String, dynamic> _counts = const {};
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    if (!_canTab('all')) _tab = _canTab('pending') ? 'pending' : 'completed';
  }

  bool get _canWrite => widget.ctx.isSuperAdmin || widget.ctx.canAny(['discount_payment.adjust', 'discount_payment.manage']);

  bool _canTab(String t) {
    final c = widget.ctx;
    if (c.isSuperAdmin || c.canAny(['discount_payment.manage', 'discount_payment.view'])) return true;
    return t != 'all' && c.can('discount_payment.$t.view');
  }

  Future<void> _settle(Map<String, dynamic> p) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Record settlement'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Discount ${Fmt.money(p['discount_amount'])} · Net payable ${Fmt.money(p['net_payable'])}'),
          const SizedBox(height: 12),
          TextField(controller: c, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount paid now *', prefixText: '₹ ')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')),
          FilledButton(onPressed: () => Navigator.pop(d, (double.tryParse(c.text.trim()) ?? 0) > 0), child: const Text('Save')),
        ],
      ),
    );
    final amount = double.tryParse(c.text.trim());
    c.dispose();
    if (ok != true || amount == null) return;
    try {
      await widget.ctx.api.patch('/sales/discount-payments/${p['id']}', body: {'amount': amount});
      if (mounted) {
        showSnack(context, 'Settlement recorded.');
        setState(() => _tick++);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Discount Payments'), actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: const [
                FilterField(key: 'warehouse', label: 'Warehouse', options: {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ]),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_tab|$_filters|$_tick',
          searchHint: 'Search order, customer, sales person…',
          emptyTitle: 'No discount payments',
          header: StageTabs(
            tabs: [
              for (final t in const [('all', 'All'), ('pending', 'Pending'), ('completed', 'Completed')])
                if (_canTab(t.$1))
                StageTab(key: t.$1, label: t.$2, count: _counts[t.$1] == null ? null : toInt(_counts[t.$1])),
            ],
            selected: _tab,
            onSelect: (t) => setState(() => _tab = t),
          ),
          loader: (page, search, cancel) async {
            const size = 50;
            final body = await widget.ctx.api.getEnvelope('/sales/discount-payments', query: {'status': _tab == 'all' ? null : _tab, ..._filters, 'search': search, 'skip': (page - 1) * size, 'limit': size}, cancel: cancel);
            final data = body['data'];
            final meta = Map<String, dynamic>.from((body['meta'] ?? const {}) as Map);
            final items = data is Map ? (data['items'] as List? ?? const []) : (data is List ? data : const []);
            if (data is Map && mounted) {
              setState(() => _counts = {for (final k in ['all', 'pending', 'completed']) if (data[k] != null) k: data[k]});
            }
            return pageOf(items, page: page, pageSize: size, total: toInt(meta['total'] ?? (data is Map ? data['total'] : null), items.length));
          },
          itemBuilder: (context, p) => RecordCard(
            title: '${Fmt.text(p['payment_no'])} · ${Fmt.text(p['customer_name'])}',
            trailing: StatusChip('${p['status']}'.toLowerCase()),
            lines: [
              if (p['gst_no'] != null && '${p['gst_no']}'.isNotEmpty) MetaLine(Icons.badge_outlined, 'GST ${p['gst_no']}'),
              MetaLine(Icons.receipt_outlined, 'Order ${Fmt.text(p['order_ref'])}  ·  ${Fmt.date(p['payment_date'])}'),
              if (p['sales_person'] != null) MetaLine(Icons.person_outline, '${p['sales_person']}'),
              MetaLine(Icons.percent, '${Fmt.qty(p['discount_percent'])}% of ${Fmt.money(p['total_order_amount'])}'),
            ],
            footer: Row(children: [
              Text('Discount ${Fmt.money(p['discount_amount'])}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
              const Spacer(),
              if (_canWrite && '${p['status']}'.toLowerCase() != 'completed') TextButton(onPressed: () => _settle(p), child: const Text('Record payment')),
            ]),
          ),
        ),
      );
}
