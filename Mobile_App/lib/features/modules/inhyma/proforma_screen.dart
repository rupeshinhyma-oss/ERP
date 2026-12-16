import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/pdf_download.dart';
import '../../../core/widgets/workflow.dart';
import '../../auth/state/session_state.dart';
import 'forms/sales_forms.dart';
import 'workflow_actions.dart';

/// Inhyma › Sales › Proforma Invoice — stage tabs come from the configured workflow
/// (`status_rules`, same as the web), with per-stage counts/amounts, search and warehouse filter.
/// Endpoints: GET /proforma-invoice/list (status, search, warehouse, skip, limit), GET /proforma-invoice/{id}.
class ProformaScreen extends StatefulWidget {
  const ProformaScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ProformaScreen> createState() => _ProformaScreenState();
}

class _ProformaScreenState extends State<ProformaScreen> {
  // Until the server sends the configured workflow, use the stages the web route guards know.
  List<(String, String)> _statuses = const [
    ('pending', 'Pending'),
    ('admin_approved', 'Admin Approved'),
    ('confirmed', 'Confirmed'),
    ('cancelled', 'Cancelled'),
  ];
  Map<String, dynamic> _counts = const {};
  Map<String, String> _filters = {};
  Map<String, String> _leadSources = const {};
  Map<String, String> _salesPersons = const {};
  String? _tab;
  WorkflowRules? _rules;
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    Future.wait([
      fetchLookup(widget.ctx, '/masters/lead-sources/lookup'),
      fetchLookup(widget.ctx, '/companies/sales-persons'),
    ]).then((res) {
      if (!mounted) return;
      setState(() {
        _leadSources = {for (final r in res[0]) if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r)};
        _salesPersons = {for (final r in res[1]) if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r)};
      });
    });
  }

  bool get _canViewAll => widget.ctx.isSuperAdmin || widget.ctx.can('proforma.view') || widget.ctx.can('proforma.manage');
  bool _canView(String k) => k == 'all' ? _canViewAll : (_canViewAll || widget.ctx.can('proforma.$k.view'));

  List<(String, String)> get _tabs => [('all', 'All'), ..._statuses].where((t) => _canView(t.$1)).toList();

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    if (tabs.isEmpty) {
      return Scaffold(appBar: AppBar(title: const Text('Proforma Invoices')), body: const Center(child: Text('You do not have access to any proforma stage.')));
    }
    final tab = tabs.any((t) => t.$1 == _tab) ? _tab! : tabs.first.$1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Proforma Invoices'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                const FilterField(key: 'warehouse', label: 'Warehouse', options: {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'}),
                if (_salesPersons.isNotEmpty) FilterField(key: 'sales_person', label: 'Sales person', options: _salesPersons),
                if (_leadSources.isNotEmpty) FilterField(key: 'lead_source', label: 'Lead source', options: _leadSources),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: widget.ctx.isSuperAdmin || widget.ctx.canAny(['proforma.create', 'proforma.manage'])
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.note_add_outlined),
              label: const Text('New PI'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ProformaFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$tab|$_filters|$_tick',
        searchHint: 'Search PI no, company, sales person…',
        emptyTitle: 'No proforma invoices here',
        header: StageTabs(
          tabs: [
            for (final t in tabs)
              StageTab(key: t.$1, label: t.$2, count: _counts[t.$1] is Map ? toInt((_counts[t.$1] as Map)['count']) : null),
          ],
          selected: tab,
          onSelect: (k) => setState(() => _tab = k),
        ),
        loader: (page, search, cancel) async {
          const size = 25;
          final body = await widget.ctx.api.getEnvelope('/proforma-invoice/list', query: {
            'status': tab,
            'search': search,
            ..._filters,
            'skip': (page - 1) * size,
            'limit': size,
          }, cancel: cancel);
          final data = Map<String, dynamic>.from((body['data'] ?? const {}) as Map);
          final meta = Map<String, dynamic>.from((body['meta'] ?? const {}) as Map);
          final rules = data['status_rules'];
          if (mounted) {
            setState(() {
              if (data['tab_counts'] is Map) _counts = Map<String, dynamic>.from(data['tab_counts'] as Map);
              if (rules is Map && rules.isNotEmpty) {
                _rules = WorkflowRules.from(rules);
                _statuses = [for (final e in rules.entries) ('${e.key}', '${(e.value is Map ? (e.value as Map)['label'] : null) ?? Fmt.label('${e.key}')}')];
              }
            });
          }
          return pageOf(data['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(meta['total']));
        },
        itemBuilder: (context, p) => RecordCard(
          title: '${Fmt.text(p['proforma_no'])} · ${Fmt.text(p['company_name'])}',
          trailing: StatusChip(p['status']),
          lines: [
            MetaLine(Icons.event_outlined, 'PI ${Fmt.date(p['proforma_date'])}  ·  Exp. delivery ${Fmt.date(p['expected_delivery_date'])}'),
            if (p['sales_person'] != null) MetaLine(Icons.person_outline, '${p['sales_person']}'),
            if (p['city'] != null || p['state'] != null) MetaLine(Icons.location_on_outlined, [p['city'], p['state']].where((e) => e != null).join(', ')),
            if (p['below_min_price'] == true) const MetaLine(Icons.warning_amber, 'Below minimum price', color: AppColors.warning),
          ],
          footer: Row(children: [
            Text(Fmt.money(p['amount_inc_gst']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
            const Spacer(),
            if (p['warehouse'] != null) Text('${p['warehouse']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ProformaDetailScreen(ctx: widget.ctx, id: '${p['id']}', title: '${p['proforma_no']}', rules: _rules)));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class ProformaDetailScreen extends StatelessWidget {
  const ProformaDetailScreen({super.key, required this.ctx, required this.id, required this.title, this.rules});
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
      appBar: AppBar(title: Text('PI $title')),
      body: DetailLoader<Map<String, dynamic>>(
        load: () async => Map<String, dynamic>.from(await ctx.api.get('/proforma-invoice/$id') as Map),
        builder: (context, p, reload) {
          final items = (p['items'] is List ? p['items'] as List : const []).whereType<Map>().toList();
          return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(Fmt.text(p['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                    StatusChip(p['status']),
                  ]),
                  const SizedBox(height: 8),
                  Text(Fmt.money(p['amount_inc_gst']), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.primary)),
                  Text('Taxable ${Fmt.money(p['taxable_amount'])}  ·  GST ${Fmt.money(p['gst_amount'])}', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                  if (p['below_min_price'] == true)
                    const Padding(padding: EdgeInsets.only(top: 8), child: Text('Contains items below minimum price', style: TextStyle(color: AppColors.warning))),
                  if (p['cancel_reason'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Cancel reason: ${p['cancel_reason']}', style: const TextStyle(color: AppColors.danger))),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            if (ctx.isSuperAdmin || ctx.can('proforma.manage') || ctx.can('proforma.download') || ctx.can('proforma.update') || ctx.can('proforma.delete'))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  if (ctx.isSuperAdmin || ctx.can('proforma.manage') || ctx.can('proforma.download'))
                    OutlinedButton.icon(
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Proforma PDF'),
                      onPressed: () => openServerPdf(context, ctx.api, '/proforma-invoice/${p['id']}/pdf', 'PI_${p['proforma_no'] ?? p['id']}.pdf'),
                    ),
                  if ((ctx.isSuperAdmin || ctx.canAny(['proforma.update', 'proforma.manage'])) && '${p['status']}'.toLowerCase() != 'cancelled')
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                      onPressed: () async {
                        final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ProformaFormScreen(ctx: ctx, existing: p)));
                        if (ok == true) {
                          _changed = true;
                          await reload();
                        }
                      },
                    ),
                  if (ctx.isSuperAdmin || ctx.canAny(['proforma.delete', 'proforma.manage']))
                    OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                      label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                      onPressed: () async {
                        try {
                          await ctx.api.delete('/proforma-invoice/${p['id']}');
                          if (context.mounted) Navigator.of(context).pop(true);
                        } on ApiException catch (e) {
                          if (context.mounted) showSnack(context, e.message, error: true);
                        }
                      },
                    ),
                ]),
              ),
            if ('${p['status']}'.toLowerCase() == 'confirmed' && (ctx.isSuperAdmin || ctx.canAny(['saleorder.create', 'saleorder.manage'])))
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.shopping_cart_checkout),
                  label: const Text('Create sale order from this PI'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SaleOrderFormScreen(ctx: ctx, fromPi: p))),
                ),
              ),
            WorkflowActions(
              ctx: ctx,
              rules: rules,
              current: '${p['status']}',
              adminPermission: 'proforma.manage',
              onMove: (target) async {
                if (await moveProforma(context, ctx, p, rules!, target)) {
                  _changed = true;
                  await reload();
                }
              },
            ),
            DetailSection(title: 'Proforma', rows: [
              ('PI no', Fmt.text(p['proforma_no'])),
              ('PI date', Fmt.date(p['proforma_date'])),
              ('Exp. delivery', Fmt.date(p['expected_delivery_date'])),
              ('Warehouse', Fmt.text(p['warehouse'])),
              ('Lead source', Fmt.text(p['lead_source'])),
              ('Sales person', Fmt.text(p['sales_person'])),
              ('Payment terms', Fmt.text(p['payment_terms'])),
              ('Delivery type', Fmt.text(p['delivery_type'])),
              ('Delivery charge', p['delivery_charge'] == null ? null : Fmt.money(p['delivery_charge'])),
              ('Transport', [p['transport_name'], p['transport_destination']].where((e) => e != null && '$e'.isNotEmpty).join(' → ')),
              ('Discount', p['discount'] == null ? null : Fmt.money(p['discount'])),
              ('Remark', Fmt.text(p['remark'])),
            ]),
            DetailSection(title: 'Addresses', rows: [
              ('City / State', [p['city'], p['state']].where((e) => e != null).join(', ')),
              ('Billing', Fmt.text(p['billing_address'])),
              ('Shipping', Fmt.text(p['shipping_address'])),
            ]),
            DetailSection(title: 'Approvals', rows: [
              ('Created by', Fmt.text(p['created_by'])),
              ('Approved by', [p['approved_by'], p['approved_at'] == null ? null : Fmt.dateTime(p['approved_at'])].where((e) => e != null).join(' · ')),
              ('Confirmed by', [p['confirmed_by'], p['confirmed_at'] == null ? null : Fmt.dateTime(p['confirmed_at'])].where((e) => e != null).join(' · ')),
              ('Cancelled by', [p['cancelled_by'], p['cancelled_at'] == null ? null : Fmt.dateTime(p['cancelled_at'])].where((e) => e != null).join(' · ')),
            ]),
            if (items.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Items (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    for (final i in items) ...[
                      const Divider(height: 18),
                      Text(Fmt.text(i['product_name'] ?? i['charge_type']), style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (i['product_code'] != null) Text('${i['product_code']}${(i['hsn_code'] ?? i['hsn']) != null ? '  ·  HSN ${i['hsn_code'] ?? i['hsn']}' : ''}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                      const SizedBox(height: 4),
                      Row(children: [
                        Expanded(child: Text('${Fmt.qty(i['quantity'])} ${i['uom'] ?? ''} × ${Fmt.money(i['rate'] ?? i['unit_price'])}${(i['gst_rate'] ?? i['gst_percent']) != null ? '  +${i['gst_rate'] ?? i['gst_percent']}% GST' : ''}', style: const TextStyle(fontSize: 13))),
                        Text(Fmt.money(i['total'] ?? i['amount']), style: const TextStyle(fontWeight: FontWeight.w600)),
                      ]),
                    ],
                  ]),
                ),
              ),
            if ((p['terms_and_conditions'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 12),
              DetailSection(title: 'Terms & conditions', rows: [('Terms', '${p['terms_and_conditions']}')]),
            ],
          ]);
        },
      ),
    ),
    );
  }
}
