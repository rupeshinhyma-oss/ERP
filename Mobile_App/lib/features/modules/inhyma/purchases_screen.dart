import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/file_upload.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/pdf_download.dart';
import '../../../core/widgets/workflow.dart';
import '../../auth/state/session_state.dart';
import 'forms/purchase_forms.dart';
import 'workflow_actions.dart';

enum PurchaseKind { local, importOrder }

extension on PurchaseKind {
  String get path => this == PurchaseKind.local ? '/purchase/local-orders' : '/purchase/import-orders';
  String get title => this == PurchaseKind.local ? 'Local Purchase' : 'Import Purchase';
  String get manage => this == PurchaseKind.local ? 'localpurchase.manage' : 'importpurchase.manage';
}

/// Inhyma › Purchase › Local / Import Purchase — workflow tabs with counts (status_rules + tab_counts from the
/// list endpoint), search, detail with items and landing values, attached bill / invoice, and the stage moves
/// the configured workflow allows (purchase.manage or the step's permission).
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.ctx, required this.kind});
  final ErpContext ctx;
  final PurchaseKind kind;
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  String _tab = 'all';
  Map<String, String> _filters = {};
  DateFilter _dates = DateFilter.empty;
  WorkflowRules? _rules;
  Map<String, dynamic> _counts = const {};
  int _tick = 0;

  String get _permPrefix => widget.kind == PurchaseKind.local ? 'localpurchase' : 'importpurchase';
  bool get _canCreate => widget.ctx.isSuperAdmin || widget.ctx.canAny(['$_permPrefix.create', '$_permPrefix.manage']);

  Map<String, dynamic> get _dateQuery {
    final r = _dates.resolve(DateTime.now());
    if (r == null) return const {};
    String dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
    return widget.kind == PurchaseKind.local
        ? {'date_from': dmy(r.start), 'date_to': dmy(r.end)}
        : {'arrival_from': dmy(r.start), 'arrival_to': dmy(r.end)};
  }

  /// Import Purchase has per-stage tab permissions (web ImportPurchasePage.isStageTabPermitted):
  /// "All" needs importpurchase.view; each stage tab needs `importpurchase.<stage>.view`; manage sees all.
  bool _tabAllowed(String key) {
    final c = widget.ctx;
    if (widget.kind == PurchaseKind.local) return true;
    if (c.isSuperAdmin || c.profile?.username == 'admin' || c.can('importpurchase.manage')) return true;
    final k = key.toLowerCase();
    if (const {'pending', 'confirmed', 'received', 'closed'}.contains(k)) return c.can('importpurchase.$k.view');
    return c.can('importpurchase.view');
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final tabs = <StageTab>[
      if (_tabAllowed('all')) StageTab(key: 'all', label: 'All', count: _counts['all'] == null ? null : toInt(_counts['all'])),
      for (final s in _rules?.rules.keys ?? const <String>[])
        if (_tabAllowed(s)) StageTab(key: s, label: _rules!.label(s), count: _counts[s] == null ? null : toInt(_counts[s])),
    ];
    if (tabs.isNotEmpty && !tabs.any((t) => t.key == _tab)) {
      final first = tabs.first.key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tab != first) setState(() => _tab = first);
      });
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(k.title),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                FilterField(
                  key: 'warehouse',
                  label: 'Warehouse',
                  options: k == PurchaseKind.local
                      ? const {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'}
                      : const {
                          'Mumbai Ordered': 'Mumbai Ordered',
                          'Ahmedabad Ordered': 'Ahmedabad Ordered',
                          'Indore Ordered': 'Indore Ordered',
                          'Mumbai Transit': 'Mumbai Transit',
                          'Ahmedabad Transit': 'Ahmedabad Transit',
                          'Indore Transit': 'Indore Transit',
                          'Mumbai': 'Mumbai',
                          'Ahmedabad': 'Ahmedabad',
                          'Indore': 'Indore',
                        },
                ),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: Text(k == PurchaseKind.local ? 'New local' : 'New import'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                  builder: (_) => k == PurchaseKind.local ? LocalPurchaseFormScreen(ctx: widget.ctx) : ImportPurchaseFormScreen(ctx: widget.ctx),
                ));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tab|$_filters|${_dates.toQuery()}|$_tick',
        searchHint: 'Search supplier, invoice, consignment…',
        emptyTitle: 'No purchases here',
        header: Column(children: [
          StageTabs(tabs: tabs, selected: _tab, onSelect: (t) => setState(() => _tab = t)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
          ),
        ]),
        loader: (page, search, cancel) async {
          const size = 30;
          final body = await widget.ctx.api.getEnvelope(k.path, query: {
            'status': _tab == 'all' ? null : _tab,
            'search': search,
            ..._filters,
            ..._dateQuery,
            'skip': (page - 1) * size,
            'limit': size,
          }, cancel: cancel);
          final data = Map<String, dynamic>.from((body['data'] ?? const {}) as Map);
          final meta = Map<String, dynamic>.from((body['meta'] ?? const {}) as Map);
          if (mounted) {
            setState(() {
              _rules = WorkflowRules.from(data['status_rules']) ?? _rules;
              if (data['tab_counts'] is Map) _counts = Map<String, dynamic>.from(data['tab_counts'] as Map);
            });
          }
          return pageOf(data['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(meta['total']));
        },
        itemBuilder: (context, p) => RecordCard(
          title: '${Fmt.text(p['supplier_name'])}${p['invoice_no'] != null ? ' · ${p['invoice_no']}' : ''}${p['consignment_code'] != null ? ' · ${p['consignment_code']}' : ''}',
          trailing: StatusChip('${p['status']}', label: _rules?.label('${p['status']}') ?? Fmt.label('${p['status']}')),
          lines: [
            MetaLine(Icons.event_outlined, k == PurchaseKind.local ? 'Invoice ${Fmt.date(p['invoice_date'])}' : 'Created ${Fmt.date(p['created_date'])}'),
            if (p['warehouse'] != null) MetaLine(Icons.warehouse_outlined, '${p['warehouse']}'),
          ],
          footer: Text(
            Fmt.money(k == PurchaseKind.local ? (p['grand_total'] ?? p['invoice_value_inc_gst']) : (p['gross_total_landing'] ?? p['invoice_total_inr'])),
            style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary),
          ),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _PurchaseDetail(ctx: widget.ctx, kind: k, id: '${p['id']}', rules: _rules)));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class _PurchaseDetail extends StatefulWidget {
  const _PurchaseDetail({required this.ctx, required this.kind, required this.id, this.rules});
  final ErpContext ctx;
  final PurchaseKind kind;
  final String id;
  final WorkflowRules? rules;
  @override
  State<_PurchaseDetail> createState() => _PurchaseDetailState();
}

class _PurchaseDetailState extends State<_PurchaseDetail> {
  bool _changed = false;

  static const _shown = {
    'supplier_name', 'warehouse', 'status', 'items', 'bill_file_url', 'bill_file_name', 'invoice_no', 'invoice_date', 'grand_total',
    'invoice_value_ex_gst', 'invoice_value_inc_gst', 'total_expenses', 'gross_total_landing', 'invoice_total_inr', 'remarks',
  };

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final base = '${k.path}/${widget.id}';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(k.title)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await widget.ctx.api.get(base) as Map),
          builder: (context, p, reload) {
            final items = (p['items'] is List ? p['items'] as List : const []).whereType<Map>().toList();
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(Fmt.text(p['supplier_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                      StatusChip('${p['status']}', label: widget.rules?.label('${p['status']}') ?? Fmt.label('${p['status']}')),
                    ]),
                    const SizedBox(height: 8),
                    Text(Fmt.money(k == PurchaseKind.local ? p['grand_total'] : (p['gross_total_landing'] ?? p['invoice_total_inr'])),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.primary)),
                    Text(k == PurchaseKind.local
                        ? 'Invoice ${Fmt.money(p['invoice_value_inc_gst'])}  ·  Expenses ${Fmt.money(p['total_expenses'])}'
                        : 'Invoice ${Fmt.money(p['invoice_total_inr'])}  ·  Expenses ${Fmt.money(p['total_expenses'])}', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (p['bill_file_url'] != null || p['bill_file_name'] != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: Text(k == PurchaseKind.local ? 'Supplier bill' : 'Invoice'),
                    onPressed: () => openServerFile(context, widget.ctx.api, '$base/bill-file', 'bill_${widget.id}'),
                  ),
                if (widget.ctx.isSuperAdmin || widget.ctx.canAny(['${k == PurchaseKind.local ? 'localpurchase' : 'importpurchase'}.update', k.manage]))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.upload_file),
                    label: Text(p['bill_file_url'] != null ? 'Replace bill' : 'Upload bill'),
                    onPressed: () async {
                      final f = await pickFile(context);
                      if (f == null) return;
                      try {
                        await uploadFile(widget.ctx.api, '$base/bill', f);
                        _changed = true;
                        await reload();
                      } on ApiException catch (e) {
                        if (context.mounted) showSnack(context, e.message, error: true);
                      }
                    },
                  ),
                if ((p['bill_file_url'] != null || p['bill_file_name'] != null) &&
                    (widget.ctx.isSuperAdmin || widget.ctx.canAny(['${k == PurchaseKind.local ? 'localpurchase' : 'importpurchase'}.update', k.manage])))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.link_off),
                    label: const Text('Remove bill'),
                    onPressed: () async {
                      try {
                        await widget.ctx.api.delete('$base/bill');
                        _changed = true;
                        await reload();
                      } on ApiException catch (e) {
                        if (context.mounted) showSnack(context, e.message, error: true);
                      }
                    },
                  ),
                if ((widget.ctx.isSuperAdmin || widget.ctx.canAny(['${k == PurchaseKind.local ? 'localpurchase' : 'importpurchase'}.update', k.manage])) &&
                    ('${p['status']}'.toLowerCase() == 'pending' || (k == PurchaseKind.importOrder && '${p['status']}'.toLowerCase() == 'received')))
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                    onPressed: () async {
                      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                        builder: (_) => k == PurchaseKind.local ? LocalPurchaseFormScreen(ctx: widget.ctx, existing: p) : ImportPurchaseFormScreen(ctx: widget.ctx, existing: p),
                      ));
                      if (ok == true) {
                        _changed = true;
                        await reload();
                      }
                    },
                  ),
                if (widget.ctx.isSuperAdmin || widget.ctx.canAny(['${k == PurchaseKind.local ? 'localpurchase' : 'importpurchase'}.delete', k.manage]))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                    label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                    onPressed: () async {
                      try {
                        await widget.ctx.api.delete(base);
                        if (context.mounted) Navigator.of(context).pop(true);
                      } on ApiException catch (e) {
                        if (context.mounted) showSnack(context, e.message, error: true);
                      }
                    },
                  ),
              ]),
              const SizedBox(height: 8),
              WorkflowActions(
                ctx: widget.ctx,
                rules: widget.rules,
                current: '${p['status']}'.toLowerCase(),
                adminPermission: k.manage,
                onMove: (target) async {
                  if (await moveByRules(context, widget.ctx, base, p, widget.rules!, target)) {
                    _changed = true;
                    await reload();
                  }
                },
              ),
              DetailSection(title: 'Purchase', rows: [
                ('Invoice no', Fmt.text(p['invoice_no'])),
                ('Invoice date', Fmt.date(p['invoice_date'])),
                ('Warehouse', Fmt.text(p['warehouse'])),
                ('Remarks', Fmt.text(p['remarks'])),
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
                          Expanded(child: Text('${Fmt.qty(i['quantity'])} ${i['uom'] ?? ''} × ${Fmt.money(i['unit_rate'] ?? i['unit_price'] ?? i['rate'])}', style: const TextStyle(fontSize: 13))),
                          Text(Fmt.money(i['item_total'] ?? i['total']), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ]),
                        if (i['unit_landing_value'] != null || i['landing_rate'] != null)
                          Text('Landing / unit ${Fmt.money(i['unit_landing_value'] ?? i['landing_rate'])}', style: const TextStyle(fontSize: 12, color: AppColors.slate600)),
                      ],
                    ]),
                  ),
                ),
              const SizedBox(height: 12),
              OtherFields(data: p, exclude: _shown),
            ]);
          },
        ),
      ),
    );
  }
}
