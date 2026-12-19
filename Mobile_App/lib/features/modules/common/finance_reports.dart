import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import '../inhyma/technical_tasks_screen.dart';

List<Map<String, dynamic>> _list(dynamic v) => (v is List ? v : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

/// Horizontal KPI tiles from any summary map (numbers only; keys turned into labels).
Widget kpiStrip(Map? kpis, {String? currency, Set<String> counts = const {}}) {
  final entries = (kpis ?? const {}).entries.where((e) => e.value is num).toList();
  if (entries.isEmpty) return const SizedBox.shrink();
  return SizedBox(
    height: 76,
    child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), children: [
      for (final e in entries)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(
                  '${e.key}'.contains('count') || '${e.key}'.contains('records') || counts.contains(e.key) ? Fmt.qty(e.value) : Fmt.money(e.value, currency: currency, whole: true),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                Text(Fmt.label('${e.key}'), style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
              ]),
            ),
          ),
        ),
    ]),
  );
}

/// Loads a report once per filter and renders KPIs + rows; rows open a generic detail with every field.
class _ReportBody extends StatelessWidget {
  const _ReportBody({super.key, required this.ctx, required this.load, required this.row, this.kpiCurrency});
  final ErpContext ctx;
  final Future<(Map?, List<Map<String, dynamic>>)> Function() load;
  final Widget Function(BuildContext, Map<String, dynamic>) row;
  final String? kpiCurrency;

  @override
  Widget build(BuildContext context) => DetailLoader<(Map?, List<Map<String, dynamic>>)>(
        load: load,
        builder: (context, data, _) {
          final (kpis, rows) = data;
          return ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
            kpiStrip(kpis, currency: kpiCurrency),
            if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText)),
            for (final r in rows) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: row(context, r)),
          ]);
        },
      );
}

void _openDetail(BuildContext context, ErpContext ctx, String title, Map<String, dynamic> r) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => GenericDetailScreen(ctx: ctx, title: title, row: r)));

// ============================================================================ Inhyma
/// Financial Planning Report (GET /financial-planning): every payable / receivable across confirmed modules,
/// with KPIs, search and status filter; detail shows the payment history.
class FinancialPlanningScreen extends StatefulWidget {
  const FinancialPlanningScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<FinancialPlanningScreen> createState() => _FinancialPlanningScreenState();
}

class _FinancialPlanningScreenState extends State<FinancialPlanningScreen> {
  String _q = '';
  String _status = 'all';

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Financial Planning')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: TextField(decoration: const InputDecoration(hintText: 'Search party, invoice, source…', prefixIcon: Icon(Icons.search), isDense: true), onChanged: (v) => setState(() => _q = v.toLowerCase())),
          ),
          StageTabs(
            tabs: const [StageTab(key: 'all', label: 'All'), StageTab(key: 'due', label: 'Balance due'), StageTab(key: 'paid', label: 'Paid')],
            selected: _status,
            onSelect: (k) => setState(() => _status = k),
          ),
          Expanded(
            child: _ReportBody(
              key: ValueKey('$_q|$_status'),
              ctx: widget.ctx,
              load: () async {
                final d = await widget.ctx.api.get('/financial-planning');
                final m = d is Map ? d : const {};
                final rows = _list(m['items']).where((r) {
                  final bal = Fmt.num_(r['balance_amount']) ?? 0;
                  if (_status == 'due' && bal <= 0) return false;
                  if (_status == 'paid' && bal > 0) return false;
                  return _q.isEmpty || '${r['party_name']} ${r['invoice_no']} ${r['source_label']} ${r['source_module']}'.toLowerCase().contains(_q);
                }).toList();
                return (m['kpis'] as Map?, rows);
              },
              row: (context, r) => RecordCard(
                title: Fmt.text(r['party_name']),
                trailing: StatusChip('${r['status'] ?? ''}'.toLowerCase()),
                lines: [
                  MetaLine(Icons.source_outlined, [r['source_label'] ?? Fmt.label(r['source_module']), r['invoice_no']].where((e) => e != null).join('  ·  ')),
                  MetaLine(Icons.event_outlined, 'Due ${Fmt.date(r['due_date'])}${r['payment_terms'] != null ? '  ·  ${r['payment_terms']}' : ''}'),
                ],
                footer: Row(children: [
                  Text('Total ${Fmt.money(r['total_amount'], currency: r['currency'], whole: true)}', style: const TextStyle(fontSize: 12.5)),
                  const Spacer(),
                  Text('Balance ${Fmt.money(r['balance_amount'], currency: r['currency'], whole: true)}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: (Fmt.num_(r['balance_amount']) ?? 0) > 0 ? AppColors.danger : AppColors.success)),
                ]),
                onTap: () => _openDetail(context, widget.ctx, Fmt.text(r['party_name']), r),
              ),
            ),
          ),
        ]),
      );
}

/// General Reports: technical call-log report, open/closed monthly summary, and sales metrics summary.
class GeneralReportsScreen extends StatelessWidget {
  const GeneralReportsScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('General Reports'),
            bottom: const TabBar(isScrollable: true, tabs: [Tab(text: 'Call log report'), Tab(text: 'Monthly summary'), Tab(text: 'Sales summary')]),
          ),
          body: TabBarView(children: [_CallLogReport(ctx: ctx), _MonthlySummary(ctx: ctx), _SalesMetricsSummary(ctx: ctx)]),
        ),
      );
}

class _SalesMetricsSummary extends StatefulWidget {
  const _SalesMetricsSummary({required this.ctx});
  final ErpContext ctx;
  @override
  State<_SalesMetricsSummary> createState() => _SalesMetricsSummaryState();
}

class _SalesMetricsSummaryState extends State<_SalesMetricsSummary> {
  DateFilter _dates = const DateFilter(preset: RangePreset.thisMonth);

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
        ),
        Expanded(
          child: DetailLoader<Map<String, dynamic>>(
            key: ValueKey(_dates.toQuery().toString()),
            load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/sales/metrics', query: _dates.toQuery()) as Map),
            builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              for (final e in d.entries)
                if (e.value is Map)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(Fmt.label(e.key), style: const TextStyle(fontWeight: FontWeight.w600)),
                      trailing: Text(
                        '${toInt((e.value as Map)['count'])} orders · ${Fmt.money((e.value as Map)['amount'], whole: true)}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary),
                      ),
                    ),
                  ),
            ]),
          ),
        ),
      ]);
}

class _CallLogReport extends StatefulWidget {
  const _CallLogReport({required this.ctx});
  final ErpContext ctx;
  @override
  State<_CallLogReport> createState() => _CallLogReportState();
}

class _CallLogReportState extends State<_CallLogReport> {
  static const _callTypes = [
    '',
    'Telecall',
    'Physical Visit',
    'Completion',
    'Cancellation',
    'Reopen / Reassign',
    'Approver Override',
    'Payment Collected',
  ];

  DateFilter _dates = const DateFilter(preset: RangePreset.thisMonth);
  String _q = '';
  String _callType = '';
  String _createdBy = '';

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(hintText: 'Search company, remarks…', prefixIcon: Icon(Icons.search), isDense: true),
                onSubmitted: (v) => setState(() => _q = v),
              ),
            ),
            const SizedBox(width: 8),
            DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                value: _callType,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Call type', isDense: true),
                items: [
                  for (final ct in _callTypes)
                    DropdownMenuItem(value: ct, child: Text(ct.isEmpty ? 'All types' : ct, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _callType = v ?? ''),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                decoration: const InputDecoration(labelText: 'Logged by', hintText: 'Name…', isDense: true),
                onSubmitted: (v) => setState(() => _createdBy = v.trim()),
              ),
            ),
          ]),
        ),
        Expanded(
          child: _ReportBody(
            key: ValueKey('$_q|$_callType|$_createdBy|${_dates.toQuery()}'),
            ctx: widget.ctx,
            load: () async {
              final d = await widget.ctx.api.get('/technical-tasks/call-log-report', query: {
                if (_q.isNotEmpty) 'search': _q,
                if (_callType.isNotEmpty) 'call_type': _callType,
                if (_createdBy.isNotEmpty) 'created_by': _createdBy,
                ..._dates.toQuery(),
                'page_size': 500,
              });
              return (null, _list(d is Map ? (d['items'] ?? d['data']) : d));
            },
            row: (context, r) => RecordCard(
              title: '${pick(r, ['task_number'], '')} · ${pick(r, ['company_name'])}',
              trailing: Text(Fmt.date(r['call_date']), style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
              lines: [
                MetaLine(Icons.call_outlined, '${pick(r, ['call_type'], '')} · ${pick(r, ['created_by', 'created_by_name'], '')}'),
                MetaLine(Icons.notes, pick(r, ['remarks'], '')),
              ],
              onTap: r['task_id'] == null && r['task_number'] == null
                  ? null
                  : () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => TechnicalTaskDetailScreen(
                            ctx: widget.ctx,
                            id: '${r['task_id'] ?? r['task_number']}',
                            title: '${r['task_number'] ?? r['task_id']}',
                          ),
                        ),
                      ),
            ),
          ),
        ),
      ]);
}

class _MonthlySummary extends StatefulWidget {
  const _MonthlySummary({required this.ctx});
  final ErpContext ctx;

  @override
  State<_MonthlySummary> createState() => _MonthlySummaryState();
}

class _MonthlySummaryState extends State<_MonthlySummary> {
  int _months = 12;

  @override
  Widget build(BuildContext context) => DetailLoader<Map<String, dynamic>>(
        key: ValueKey('monthly_$_months'),
        load: () async => Map<String, dynamic>.from(
          await widget.ctx.api.get('/technical-tasks/monthly-summary', query: {'months': _months}) as Map,
        ),
        builder: (context, d, _) {
          final months = _list(d['months']);
          final max = months.fold<double>(1, (m, r) => [m, Fmt.num_(r['created']) ?? 0, Fmt.num_(r['completed']) ?? 0].reduce((a, b) => a > b ? a : b));
          return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            Row(children: [
              Expanded(child: _tile('Open now', Fmt.qty(d['open_now']), AppColors.warning)),
              const SizedBox(width: 8),
              Expanded(child: _tile('Closed', Fmt.qty(d['closed_now']), AppColors.success)),
            ]),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 6, label: Text('6M')),
                  ButtonSegment(value: 12, label: Text('12M')),
                  ButtonSegment(value: 24, label: Text('24M')),
                ],
                selected: {_months},
                onSelectionChanged: (s) => setState(() => _months = s.first),
              ),
            ),
            const SizedBox(height: 12),
            if (months.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText))
            else
              for (final m in months)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${m['month']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  _bar('Created', Fmt.num_(m['created']) ?? 0, max, AppColors.info),
                  _bar('Completed', Fmt.num_(m['completed']) ?? 0, max, AppColors.success),
                ]),
              ),
          ]);
        },
      );

  Widget _tile(String label, String value, Color c) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: c)),
            Text(label, style: const TextStyle(color: AppColors.slate500)),
          ]),
        ),
      );

  Widget _bar(String label, double v, double max, Color c) => Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(children: [
          SizedBox(width: 78, child: Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate500))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: v / max, minHeight: 10, color: c, backgroundColor: AppColors.slate100),
            ),
          ),
          SizedBox(width: 36, child: Text(Fmt.qty(v), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
        ]),
      );
}

// ============================================================================ Yinglima
/// Financial Report (GET /finance/report): local purchases and sale orders with payment status, per-section KPIs.
class YlFinanceReportScreen extends StatefulWidget {
  const YlFinanceReportScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<YlFinanceReportScreen> createState() => _YlFinanceReportScreenState();
}

class _YlFinanceReportScreenState extends State<YlFinanceReportScreen> {
  String _stage = 'pending';
  String _q = '';

  Widget _rowCard(BuildContext context, Map<String, dynamic> r, bool purchase) => RecordCard(
        title: '${pick(r, purchase ? ['purchase_number', 'invoice_no'] : ['order_no'], '')} · ${pick(r, purchase ? ['supplier_name', 'party_name'] : ['buyer_name', 'party_name'])}',
        trailing: StatusChip('${r['stage'] ?? r['status'] ?? ''}'.toLowerCase(), label: Fmt.label('${r['stage'] ?? r['status'] ?? ''}')),
        lines: [
          MetaLine(purchase ? Icons.shopping_bag_outlined : Icons.sell_outlined, [purchase ? 'Local purchase' : 'Sale order', pick(r, ['consignment_code'], '')].where((e) => e.isNotEmpty && e != '-').join('  ·  ')),
          MetaLine(Icons.event_outlined, Fmt.date(r['date'] ?? r['purchase_date'] ?? r['order_date'] ?? r['invoice_date'])),
        ],
        footer: Row(children: [
          Text('Total ${Fmt.money(r['total_amount'] ?? r['grand_total'] ?? r['total'], currency: r['currency'])}', style: const TextStyle(fontSize: 12.5)),
          const Spacer(),
          Text('Balance ${Fmt.money(r['balance_amount'] ?? r['balance'] ?? r['outstanding'], currency: r['currency'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        onTap: () => _openDetail(context, widget.ctx, 'Finance record', r),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Financial Report')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: TextField(decoration: const InputDecoration(hintText: 'Search party, consignment…', prefixIcon: Icon(Icons.search), isDense: true), onSubmitted: (v) => setState(() => _q = v)),
          ),
          StageTabs(
            tabs: const [StageTab(key: 'pending', label: 'Pending'), StageTab(key: 'cleared', label: 'Cleared'), StageTab(key: 'all', label: 'All')],
            selected: _stage,
            onSelect: (k) => setState(() => _stage = k),
          ),
          Expanded(
            child: DetailLoader<Map<String, dynamic>>(
              key: ValueKey('$_stage|$_q'),
              load: () async => Map<String, dynamic>.from(await widget.ctx.api.get('/finance/report', query: {'stage': _stage, 'search': _q}) as Map),
              builder: (context, d, _) => ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text('Local purchases', style: TextStyle(fontWeight: FontWeight.w700))),
                kpiStrip(d['local_purchase_kpi'] as Map?),
                for (final r in _list(d['local_purchases'])) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: _rowCard(context, r, true)),
                const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 0), child: Text('Sale orders', style: TextStyle(fontWeight: FontWeight.w700))),
                kpiStrip(d['sale_order_kpi'] as Map?),
                for (final r in _list(d['sale_orders'])) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: _rowCard(context, r, false)),
              ]),
            ),
          ),
        ]),
      );
}

/// China export VAT return (GET /finance/vat-returns): stage tabs, financial year, KPIs, per-EXP rows with receipts.
class YlVatReturnScreen extends StatefulWidget {
  const YlVatReturnScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<YlVatReturnScreen> createState() => _YlVatReturnScreenState();
}

class _YlVatReturnScreenState extends State<YlVatReturnScreen> {
  String _stage = 'all';
  String? _fy;
  List<String> _years = const [];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('VAT Return'), actions: [
          if (_years.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'Financial year',
              icon: const Icon(Icons.calendar_month_outlined),
              onSelected: (v) => setState(() => _fy = v == '' ? null : v),
              itemBuilder: (_) => [const PopupMenuItem(value: '', child: Text('All years')), for (final y in _years) PopupMenuItem(value: y, child: Text(y))],
            ),
        ]),
        body: Column(children: [
          StageTabs(
            tabs: const [
              StageTab(key: 'all', label: 'All'),
              StageTab(key: 'pending', label: 'Pending'),
              StageTab(key: 'partial', label: 'Partial'),
              StageTab(key: 'received', label: 'Received'),
              StageTab(key: 'no_vat', label: 'No VAT'),
            ],
            selected: _stage,
            onSelect: (k) => setState(() => _stage = k),
          ),
          Expanded(
            child: _ReportBody(
              key: ValueKey('$_stage|$_fy'),
              ctx: widget.ctx,
              kpiCurrency: 'RMB',
              load: () async {
                final d = await widget.ctx.api.get('/finance/vat-returns', query: {'stage': _stage, 'financial_year': _fy});
                final m = d is Map ? d : const {};
                final years = (m['available_financial_years'] as List? ?? const []).map((e) => '$e').toList();
                if (mounted && years.join() != _years.join()) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) setState(() => _years = years);
                  });
                }
                return (m['kpi'] as Map?, _list(m['items']));
              },
              row: (context, r) => RecordCard(
                title: '${pick(r, ['exp_no'], '')} · ${pick(r, ['buyer_name'])}',
                trailing: StatusChip('${r['stage_key'] ?? r['status'] ?? ''}'.toLowerCase(), label: Fmt.label('${r['status'] ?? r['stage_key'] ?? ''}')),
                lines: [
                  MetaLine(Icons.event_outlined, '${Fmt.date(r['invoice_date'])}  ·  FY ${r['financial_year'] ?? '-'}  ·  ${r['consignment_code'] ?? ''}'),
                  MetaLine(Icons.receipt_long_outlined, 'VAT ${Fmt.money(r['total_vat_return_rmb'], currency: 'RMB')} · received ${Fmt.money(r['received_vat_rmb'], currency: 'RMB')}'),
                ],
                footer: Text('Balance ${Fmt.money(r['balance_vat_rmb'], currency: 'RMB')}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: (Fmt.num_(r['balance_vat_rmb']) ?? 0) > 0 ? AppColors.danger : AppColors.success)),
                onTap: () => _openDetail(context, widget.ctx, '${r['exp_no'] ?? 'VAT return'}', r),
              ),
            ),
          ),
        ]),
      );
}

// ============================================================================ Inhyma contacts
Widget agentsScreen(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Agents',
      path: '/agents',
      searchHint: 'Search agent, phone, city…',
      titleOf: (r) => pick(r, ['agent_name', 'name', 'full_name']),
      subtitleOf: (r) => [pick(r, ['agent_type_name', 'agent_type'], ''), pick(r, ['calling_number', 'phone'], ''), pick(r, ['city_name', 'district_name', 'state_name'], '')].where((e) => e.isNotEmpty && e != '-').join('  ·  '),
      detailPath: (r) => '/agents/${r['id']}',
    );

Widget industrialZonesScreen(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Industrial Zones',
      path: '/industrial-zones',
      searchHint: 'Search zone, city…',
      titleOf: (r) => pick(r, ['zone_name', 'name']),
      subtitleOf: (r) => [pick(r, ['city_name', 'district_name'], ''), pick(r, ['state_name'], ''), if (r['companies_count'] != null) '${r['companies_count']} companies'].where((e) => e.isNotEmpty && e != '-').join('  ·  '),
      detailPath: (r) => '/industrial-zones/${r['id']}',
    );

