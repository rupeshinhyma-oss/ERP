import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'technical_tasks_screen.dart';

/// Inhyma › Payments — service-charge collections from technical tasks: summary KPIs
/// (GET /technical-tasks/payment-summary) and chargeable tasks with pending / collected payment.
/// Opening a task uses the Technical Task screen, where completion records the payment.
class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  String _tab = 'pending';
  Map<String, dynamic> _summary = const {};
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    try {
      final d = await widget.ctx.api.get('/technical-tasks/payment-summary');
      if (d is Map && mounted) setState(() => _summary = Map<String, dynamic>.from(d));
    } on ApiException {
      // optional
    }
  }

  @override
  Widget build(BuildContext context) {
    final kpis = _summary.entries.where((e) => e.value is num).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Payments')),
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tab|$_tick',
        searchHint: 'Search task, company…',
        emptyTitle: 'Nothing here',
        header: Column(children: [
          if (kpis.isNotEmpty)
            SizedBox(
              height: 78,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final e in kpis)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                          Text(e.key.contains('count') ? Fmt.qty(e.value) : Fmt.money(e.value, whole: true), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                          Text(Fmt.label(e.key), style: const TextStyle(fontSize: 11.5, color: AppColors.slate500)),
                        ]),
                      ),
                    ),
                  ),
              ]),
            ),
          StageTabs(
            tabs: const [StageTab(key: 'pending', label: 'Payment pending'), StageTab(key: 'yes', label: 'Collected')],
            selected: _tab,
            onSelect: (k) => setState(() => _tab = k),
          ),
        ]),
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>('/technical-tasks', parse: (m) => m, page: page, pageSize: 25,
            query: {'service_type': 'Chargeable', 'payment_collected': _tab, 'search': search}, cancel: cancel),
        itemBuilder: (context, t) => RecordCard(
          title: '${Fmt.text(t['task_number'])} · ${Fmt.text(t['company_name'])}',
          trailing: Text(Fmt.money(t['collected_amount'] ?? t['service_charge'], whole: true), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
          lines: [
            MetaLine(Icons.engineering_outlined, Fmt.text(t['task_allotted_to'])),
            MetaLine(Icons.payments_outlined, '${t['payment_status'] ?? 'Pending'}${t['payment_mode'] != null ? ' · ${t['payment_mode']}' : ''}'),
            MetaLine(Icons.event_outlined, 'Completed ${Fmt.date(t['completed_date'])}'),
          ],
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => TechnicalTaskDetailScreen(ctx: widget.ctx, id: '${t['id']}', title: '${t['task_number']}')));
            if (changed == true && mounted) {
              setState(() => _tick++);
              _loadSummary();
            }
          },
        ),
      ),
    );
  }
}
