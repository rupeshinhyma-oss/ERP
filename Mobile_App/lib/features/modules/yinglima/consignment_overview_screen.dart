import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

/// Yinglima › Finance › Consignment Overview — pending / cleared consignments with counts, search,
/// and the detail (shipment dates, container / BL, forwarder, cargo remarks, document count). Read-only.
/// Endpoints: GET /finance/consignment-overview (stage, search), GET /finance/consignment-overview/detail?key=.
class YlConsignmentOverviewScreen extends StatefulWidget {
  const YlConsignmentOverviewScreen({super.key, required this.ctx, this.basePath = '/finance/consignment-overview', this.title = 'Consignment Overview'});
  final ErpContext ctx;

  /// Yinglima: /finance/consignment-overview · Inhyma Cargo Overview: /cargo-overview (same row shape).
  final String basePath;
  final String title;
  @override
  State<YlConsignmentOverviewScreen> createState() => _YlConsignmentOverviewScreenState();
}

class _YlConsignmentOverviewScreenState extends State<YlConsignmentOverviewScreen> {
  String _stage = 'pending';
  Map<String, int> _counts = const {};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: PagedList<Map<String, dynamic>>(
          filterKey: _stage,
          searchHint: 'Search consignment, buyer, container…',
          emptyTitle: 'No consignments',
          header: StageTabs(
            tabs: [
              StageTab(key: 'pending', label: 'Pending', count: _counts['pending']),
              StageTab(key: 'cleared', label: 'Cleared', count: _counts['cleared']),
              StageTab(key: 'all', label: 'All', count: _counts['all']),
            ],
            selected: _stage,
            onSelect: (k) => setState(() => _stage = k),
          ),
          loader: (page, search, cancel) async {
            final d = await widget.ctx.api.get(widget.basePath, query: {'stage': _stage, 'search': search}, cancel: cancel) as Map;
            if (mounted) {
              setState(() => _counts = {'pending': toInt(d['pending_consignments']), 'cleared': toInt(d['cleared_consignments']), 'all': toInt(d['total_consignments'])});
            }
            final items = d['items'] as List? ?? const [];
            return pageOf(page == 1 ? items : const [], page: 1, pageSize: 100000, total: items.length);
          },
          itemBuilder: (context, c) => RecordCard(
            title: Fmt.text(c['display_title'] ?? c['consignment_key']),
            trailing: StatusChip('${c['overall_stage'] ?? ''}' == 'cleared' ? 'completed' : 'pending', label: Fmt.label(c['overall_stage'])),
            lines: [
              if (c['warehouse'] != null) MetaLine(Icons.warehouse_outlined, '${c['warehouse']}'),
              if (c['buyer_name'] != null) MetaLine(Icons.apartment_outlined, '${c['buyer_name']}${c['branch_name'] != null ? '  ·  ${c['branch_name']}' : ''}'),
              if (c['supplier_summary'] != null) MetaLine(Icons.factory_outlined, '${c['supplier_summary']}'),
              MetaLine(Icons.directions_boat_outlined, 'ETD ${Fmt.date(c['etd_origin_date'])}  ·  ETA ${Fmt.date(c['eta_port_date'])}'),
              if (c['container_no'] != null || c['bl_no'] != null) MetaLine(Icons.inventory_2_outlined, [c['container_no'], c['bl_no']].where((e) => e != null).join('  ·  ')),
            ],
            footer: Text('${c['docs_uploaded_count'] ?? 0} documents uploaded', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Detail(ctx: widget.ctx, keyValue: '${c['consignment_key']}', basePath: widget.basePath))),
          ),
        ),
      );
}

class _Detail extends StatelessWidget {
  const _Detail({required this.ctx, required this.keyValue, required this.basePath});
  final ErpContext ctx;
  final String keyValue;
  final String basePath;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(keyValue)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('$basePath/detail', query: {'key': keyValue, 'consignment_key': keyValue}) as Map),
          builder: (context, c, _) {
            final checklist = c['checklist'];
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              DetailSection(title: 'Consignment', rows: [
                ('Code', Fmt.text(c['consignment_code'])),
                ('Stage', Fmt.label(c['overall_stage'])),
                ('Orders / invoices', Fmt.text(c['invoice_or_order_summary'])),
                ('Order date', Fmt.date(c['order_date'])),
                ('Buyer', Fmt.text(c['buyer_name'])),
                ('Branch', Fmt.text(c['branch_name'])),
                ('Organization', Fmt.text(c['organization_name'])),
                ('Suppliers', Fmt.text(c['supplier_summary'])),
                ('Warehouse', Fmt.text(c['warehouse'])),
                ('Batch', Fmt.text(c['batch_no'])),
                ('Clearing agent', Fmt.text(c['clearing_agent_name'])),
                ('Expected arrival', Fmt.date(c['expected_arrival_date'])),
              ]),
              DetailSection(title: 'Shipment', rows: [
                ('Stuffing date', Fmt.date(c['stuffing_date'])),
                ('ETD origin', Fmt.date(c['etd_origin_date'])),
                ('ETA port', Fmt.date(c['eta_port_date'])),
                ('Container', Fmt.text(c['container_no'])),
                ('BL no', Fmt.text(c['bl_no'])),
                ('Forwarder', Fmt.text(c['forwarder_name'])),
                ('Cargo remarks', Fmt.text(c['cargo_remarks'])),
                ('Documents', '${c['docs_uploaded_count'] ?? 0}'),
              ]),
              if (checklist is Map && checklist.isNotEmpty)
                Card(
                  child: Column(children: [
                    const ListTile(title: Text('Checklist', style: TextStyle(fontWeight: FontWeight.w700))),
                    for (final e in checklist.entries)
                      ListTile(
                        dense: true,
                        leading: Icon(e.value == true || (e.value is Map && (e.value as Map)['done'] == true) ? Icons.check_circle : Icons.radio_button_unchecked,
                            color: e.value == true || (e.value is Map && (e.value as Map)['done'] == true) ? AppColors.success : AppColors.slate400),
                        title: Text(Fmt.label('${e.key}')),
                      ),
                  ]),
                ),
            ]);
          },
        ),
      );
}
