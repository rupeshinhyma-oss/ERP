import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/pdf_download.dart';
import '../../../core/widgets/workflow.dart';
import '../../auth/state/session_state.dart';
import 'forms/sales_forms.dart';
import 'workflow_actions.dart';

/// The ten stages, in the web's tab order (pages/sales/SaleProcessList.tsx).
const saleStages = <(String, String)>[
  ('all', 'All'),
  ('pending', 'Pending'),
  ('sales_confirmed', 'Sales Confirmed'),
  ('admin_approved', 'Admin Approved'),
  ('acc_confirmed', 'Acc. Confirmed'),
  ('gatepass_created', 'Gatepass Created'),
  ('dispatched', 'Dispatched'),
  ('gatepass_cancelled', 'Gatepass Cancelled'),
  ('lr', 'LR'),
  ('cancelled', 'Cancelled'),
];

/// Stage visibility, ported from SaleProcessList.tsx `canViewStage` (incl. the legacy
/// approve / accounts / warehouse queues for users without saleorder.view).
class SaleStageAccess {
  SaleStageAccess(this.ctx);
  final ErpContext ctx;

  bool get canManage => ctx.isSuperAdmin || ctx.profile?.username == 'admin' || ctx.can('saleorder.manage');
  bool get canViewAll => canManage || ctx.can('saleorder.view');
  bool get _explicitStage => saleStages.skip(1).any((s) => ctx.can('saleorder.${s.$1}.view'));
  bool get _approve => canManage || ctx.can('saleorder.approve');
  bool get _accounts => canManage || ctx.can('saleorder.accounts');
  bool get _warehouse => canManage || ctx.can('saleorder.warehouse');
  bool get _legacyApprove => !ctx.can('saleorder.view') && !_explicitStage && _approve;
  bool get _legacyAccounts => !ctx.can('saleorder.view') && !_explicitStage && !_approve && _accounts;
  bool get _legacyWarehouse => !ctx.can('saleorder.view') && !_explicitStage && !_approve && !_accounts && _warehouse;

  bool canViewStage(String key) {
    final k = key.toLowerCase().trim();
    if (canManage) return true;
    if (k == 'all' || k == 'admin_confirmed_to_lr') return canViewAll || _legacyApprove;
    if (ctx.can('saleorder.$k.view')) return true;
    if (_legacyApprove) return true;
    if (_legacyAccounts) return const ['sales_confirmed', 'admin_approved', 'acc_confirmed', 'gatepass_created', 'dispatched', 'lr'].contains(k);
    if (_legacyWarehouse) {
      return const ['sales_confirmed', 'admin_approved', 'acc_confirmed', 'gatepass_created', 'dispatched', 'gatepass_cancelled', 'lr'].contains(k);
    }
    return false;
  }
}

/// Inhyma › Sales › Sales Process — stage tabs with live counts, search, order-date range.
/// Endpoints: GET /sales/orders (page, page_size, search, status, date_from, date_to), GET /sales/orders/{id}.
class SalesProcessScreen extends StatefulWidget {
  const SalesProcessScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<SalesProcessScreen> createState() => _SalesProcessScreenState();
}

class _SalesProcessScreenState extends State<SalesProcessScreen> {
  late final SaleStageAccess _access = SaleStageAccess(widget.ctx);
  late final List<(String, String)> _stages = saleStages.where((s) => _access.canViewStage(s.$1)).toList();
  late String _stage = _stages.isEmpty ? 'all' : _stages.first.$1;
  DateFilter _dates = DateFilter.empty;
  Map<String, String> _filters = {};
  Map<String, String> _states = const {};
  Map<String, dynamic> _metrics = const {};
  WorkflowRules? _rules;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    fetchLookup(widget.ctx, '/masters/states/lookup').then((rows) {
      if (!mounted) return;
      setState(() => _states = {for (final r in rows) if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r)});
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_stages.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('Sales Process')), body: const Center(child: Text('You do not have access to any sales stage.')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Sales Process'), actions: [
        FilterButton(
          count: _filters.length,
          onPressed: () async {
            final next = await showFilterSheet(context, current: _filters, fields: [
              if (_states.isNotEmpty) FilterField(key: 'state', label: 'State', options: _states),
              const FilterField(key: 'dispatch', label: 'Dispatched', options: {'yes': 'Yes', 'no': 'No'}),
            ]);
            if (next != null) setState(() => _filters = next);
          },
        ),
        if (_access.canManage || widget.ctx.canAny(['report.view', 'saleorder.delete']))
          IconButton(tooltip: 'Deleted orders', icon: const Icon(Icons.restore_from_trash_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DeletedOrdersScreen(ctx: widget.ctx)))),
      ]),
      floatingActionButton: _access.canManage || widget.ctx.can('saleorder.create')
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_shopping_cart),
              label: const Text('New order'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SaleOrderFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_stage|${_dates.toQuery()}|$_filters|$_tick',
        searchHint: 'Search order no, company, PI, invoice…',
        emptyTitle: 'No sale orders in this stage',
        header: Column(children: [
          StageTabs(
            tabs: [for (final s in _stages) StageTab(key: s.$1, label: s.$2, count: _metrics[s.$1] is Map ? toInt((_metrics[s.$1] as Map)['count']) : null)],
            selected: _stage,
            onSelect: (k) => setState(() => _stage = k),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
          ),
        ]),
        loader: (page, search, cancel) async {
          const size = 25;
          final d = await widget.ctx.api.get('/sales/orders', query: {
            'page': page,
            'page_size': size,
            'search': search,
            if (_stage != 'all') 'status': _stage,
            ..._filters,
            ..._dates.toQuery(),
          }, cancel: cancel) as Map;
          if (d['metrics'] is Map && mounted) setState(() => _metrics = Map<String, dynamic>.from(d['metrics'] as Map));
          _rules ??= WorkflowRules.from(d['status_rules']);
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, o) => RecordCard(
          title: '${Fmt.text(o['order_no'])} · ${Fmt.text(o['company_name'] ?? o['buyer_name'])}',
          trailing: StatusChip(o['status']),
          lines: [
            MetaLine(Icons.event_outlined, 'Order ${Fmt.date(o['order_date'])}  ·  Delivery ${Fmt.date(o['delivery_date'])}'),
            if (o['sales_person'] != null) MetaLine(Icons.person_outline, '${o['sales_person']}'),
            if (o['city'] != null || o['state'] != null) MetaLine(Icons.location_on_outlined, [o['city'], o['state']].where((e) => e != null).join(', ')),
            if (o['proforma_no'] != null) MetaLine(Icons.description_outlined, 'PI ${o['proforma_no']}${o['invoice_no'] != null ? '  ·  Inv ${o['invoice_no']}' : ''}'),
          ],
          footer: Row(children: [
            Text(Fmt.money(o['total_amount'] ?? o['amount_inc_gst'], currency: o['currency']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
            const Spacer(),
            Text('${Fmt.qty(o['total_quantity'])} qty · ${o['item_count'] ?? 0} items', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SaleOrderDetailScreen(ctx: widget.ctx, id: '${o['id']}', title: '${o['order_no']}', rules: _rules)));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class SaleOrderDetailScreen extends StatelessWidget {
  const SaleOrderDetailScreen({super.key, required this.ctx, required this.id, required this.title, this.rules});
  final ErpContext ctx;
  final String id;
  final String title;
  final WorkflowRules? rules;

  static bool _changed = false;

  @override
  Widget build(BuildContext context) {
    _changed = false;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
      appBar: AppBar(title: Text('Order $title')),
      body: DetailLoader<Map<String, dynamic>>(
        load: () async => Map<String, dynamic>.from(await ctx.api.get('/sales/orders/$id') as Map),
        builder: (context, o, reload) {
          final cur = o['currency']?.toString();
          final items = (o['items'] is List ? o['items'] as List : const []).whereType<Map>().toList();
          final goods = items.where((i) => i['is_additional_charge'] != true).toList();
          final charges = items.where((i) => i['is_additional_charge'] == true).toList();
          final docs = <(String, String?)>[
            ('Purchase Order', o['po_file_url']?.toString()),
            ('Tally Bill', o['tally_bill_url']?.toString()),
            ('E-Way Bill', o['eway_bill_url']?.toString()),
            ('Lorry Receipt', o['lr_file_url']?.toString()),
          ].where((d) => d.$2 != null && d.$2!.isNotEmpty).toList();
          final timeline = (o['timeline'] is List ? o['timeline'] as List : const []).whereType<Map>().toList();
          return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(Fmt.text(o['company_name'] ?? o['buyer_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                    StatusChip(o['status']),
                  ]),
                  const SizedBox(height: 8),
                  Text(Fmt.money(o['total_amount'] ?? o['amount_inc_gst'], currency: cur), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.primary)),
                  Text('Basic ${Fmt.money(o['total_basic'], currency: cur)}  ·  Tax ${Fmt.money(o['total_tax'], currency: cur)}', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                  if (o['cancel_reason'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Cancel reason: ${o['cancel_reason']}', style: const TextStyle(color: AppColors.danger))),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            _PdfButtons(ctx: ctx, order: o),
            _OrderManageButtons(
              ctx: ctx,
              order: o,
              onReload: () async {
                _changed = true;
                await reload();
              },
              onDeleted: () => Navigator.of(context).pop(true),
            ),
            WorkflowActions(
              ctx: ctx,
              rules: rules,
              current: '${o['status']}',
              adminPermission: 'saleorder.manage',
              onMove: (target) async {
                if (await moveSaleOrder(context, ctx, o, rules!, target)) {
                  _changed = true;
                  await reload();
                }
              },
            ),
            DetailSection(title: 'Order', rows: [
              ('Order no', Fmt.text(o['order_no'])),
              ('Order date', Fmt.date(o['order_date'])),
              ('Delivery date', Fmt.date(o['delivery_date'])),
              ('Proforma no', Fmt.text(o['proforma_no'])),
              ('Sales person', Fmt.text(o['sales_person'])),
              ('Warehouse', Fmt.text(o['warehouse'])),
              ('Payment terms', Fmt.text(o['payment_terms'])),
              ('Delivery type', Fmt.text(o['delivery_type'])),
              ('Delivery charge', o['delivery_charge'] == null ? null : Fmt.money(o['delivery_charge'], currency: cur)),
              ('Transport / destination', Fmt.text(o['transport_destination'])),
              ('Discount', o['discount'] == null ? null : Fmt.money(o['discount'], currency: cur)),
              ('Booking remarks', Fmt.text(o['booking_remarks'])),
            ]),
            DetailSection(title: 'Addresses', rows: [
              ('City / State', [o['city'], o['state']].where((e) => e != null).join(', ')),
              ('Billing', Fmt.text(o['billing_address'])),
              ('Shipping', Fmt.text(o['shipping_address'])),
            ]),
            DetailSection(title: 'Billing & dispatch', rows: [
              ('Invoice no', Fmt.text(o['invoice_no'])),
              ('Invoice date', Fmt.date(o['invoice_date'])),
              ('E-way bill', Fmt.text(o['eway_bill'])),
              ('Gatepass', [o['gatepass_no'], o['gatepass_date'] == null ? null : Fmt.date(o['gatepass_date'])].where((e) => e != null).join(' · ')),
              ('Gatepass handled by', Fmt.text(o['gatepass_handled_by'])),
              ('LR no / date', [o['lr_no'], o['lr_date'] == null ? null : Fmt.date(o['lr_date'])].where((e) => e != null).join(' · ')),
              ('Container / BL', [o['container_no'], o['bl_no']].where((e) => e != null).join(' · ')),
              ('Consignment', Fmt.text(o['allocated_consignment'] ?? o['consignment_code'])),
            ]),
            if (goods.isNotEmpty) _items(context, 'Items (${goods.length})', goods, cur),
            if (charges.isNotEmpty) _items(context, 'Additional charges', charges, cur),
            if (docs.isNotEmpty)
              Card(
                child: Column(children: [
                  const ListTile(title: Text('Documents', style: TextStyle(fontWeight: FontWeight.w700))),
                  for (final d in docs)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.attach_file),
                      title: Text(d.$1),
                      trailing: const Icon(Icons.open_in_new, size: 18),
                      onTap: () => openFileUrl(ctx.target.apiBase, d.$2),
                    ),
                ]),
              ),
            if (timeline.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Timeline', style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final t in timeline)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.circle, size: 10, color: statusColor('${t['status'] ?? t['to_status'] ?? ''}')),
                        title: Text(Fmt.label('${t['status'] ?? t['to_status'] ?? t['action'] ?? t['title'] ?? ''}')),
                        subtitle: Text([t['by'] ?? t['user'] ?? t['updated_by'], Fmt.dateTime(t['at'] ?? t['timestamp'] ?? t['created_at'])].where((e) => e != null && e != '-').join(' · ')),
                      ),
                  ]),
                ),
              ),
            ],
          ]);
        },
      ),
    ),
    );
  }

  Widget _items(BuildContext context, String title, List<Map> items, String? cur) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final i in items) ...[
                const Divider(height: 18),
                Text(Fmt.text(i['product_name'] ?? i['charge_type']), style: const TextStyle(fontWeight: FontWeight.w600)),
                if (i['product_code'] != null) Text('${i['product_code']}${i['hsn_code'] != null ? '  ·  HSN ${i['hsn_code']}' : ''}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(child: Text('${Fmt.qty(i['quantity'])} ${i['uom'] ?? ''} × ${Fmt.money(i['unit_price'] ?? i['unit_rate'], currency: cur)}${i['tax_percent'] != null ? '  +${Fmt.qty(i['tax_percent'])}% GST' : ''}', style: const TextStyle(fontSize: 13))),
                  Text(Fmt.money(i['item_total'], currency: cur), style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
                if (i['serial_numbers'] is List && (i['serial_numbers'] as List).isNotEmpty)
                  Text('S/N: ${(i['serial_numbers'] as List).join(', ')}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
              ],
            ]),
          ),
        ),
      );
}

/// Server-generated documents (GET /sales/orders/{id}/pdf, /gatepass/pdf) — same rules as the web download buttons.
class _PdfButtons extends StatelessWidget {
  const _PdfButtons({required this.ctx, required this.order});
  final ErpContext ctx;
  final Map<String, dynamic> order;

  @override
  Widget build(BuildContext context) {
    final admin = ctx.isSuperAdmin || ctx.can('saleorder.manage');
    final customer = admin || ctx.can('saleorder.download');
    final warehouse = customer || ctx.can('saleorder.warehouse');
    final hasGatepass = (order['gatepass_no'] ?? '').toString().isNotEmpty;
    if (!warehouse) return const SizedBox.shrink();
    final id = order['id'];
    final no = order['order_no'] ?? id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        if (customer)
          OutlinedButton.icon(icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Sales Order PDF'), onPressed: () => openServerPdf(context, ctx.api, '/sales/orders/$id/pdf', 'Sale_No_$no.pdf')),
        OutlinedButton.icon(
          icon: const Icon(Icons.inventory_outlined),
          label: const Text('Warehouse copy'),
          onPressed: () => openServerPdf(context, ctx.api, '/sales/orders/$id/pdf', 'Warehouse_Sale_No_$no.pdf', query: {'copy': 'warehouse'}),
        ),
        if (hasGatepass)
          OutlinedButton.icon(icon: const Icon(Icons.local_shipping_outlined), label: const Text('Gate pass'), onPressed: () => openServerPdf(context, ctx.api, '/sales/orders/$id/gatepass/pdf', 'Gatepass_${order['gatepass_no']}.pdf')),
      ]),
    );
  }
}

class _OrderManageButtons extends StatelessWidget {
  const _OrderManageButtons({required this.ctx, required this.order, required this.onReload, required this.onDeleted});
  final ErpContext ctx;
  final Map<String, dynamic> order;
  final Future<void> Function() onReload;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    final status = '${order['status'] ?? ''}'.toLowerCase();
    final manage = ctx.isSuperAdmin || ctx.can('saleorder.manage');
    final canEdit = (manage || ctx.can('saleorder.update')) && const {'pending', 'sales_confirmed'}.contains(status);
    final canDuplicate = manage || ctx.canAny(['saleorder.create', 'saleorder.duplicate']);
    final canDelete = manage || ctx.can('saleorder.delete');
    if (!canEdit && !canDuplicate && !canDelete) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        if (canEdit)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit'),
            onPressed: () async {
              final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SaleOrderFormScreen(ctx: ctx, existing: order)));
              if (ok == true) await onReload();
            },
          ),
        if (canDuplicate)
          OutlinedButton.icon(
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Duplicate'),
            onPressed: () async {
              final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SaleOrderFormScreen(ctx: ctx, duplicateFrom: order)));
              if (ok == true) await onReload();
            },
          ),
        if (canDelete)
          OutlinedButton.icon(
            icon: const Icon(Icons.delete_outline, color: AppColors.danger),
            label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
            onPressed: () async {
              try {
                await ctx.api.delete('/sales/orders/${order['id']}');
                onDeleted();
              } on ApiException catch (e) {
                if (context.mounted) showSnack(context, e.message, error: true);
              }
            },
          ),
      ]),
    );
  }
}
