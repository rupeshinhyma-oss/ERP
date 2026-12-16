import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/widgets/module_widgets.dart';
import '../auth/state/session_state.dart';
import '../shell/nav_icons.dart';
import '../shell/nav_models.dart';

/// One KPI tile on the home screen.  [load] returns (value, caption); tiles whose module the user cannot
/// open (same visibility rule as the menu) are never shown, and a tile whose call fails simply hides.
class _Kpi {
  const _Kpi(this.navKey, this.title, this.load);
  final String navKey;
  final String title;
  final Future<(String, String)> Function(ApiClient api) load;
}

int _countOf(dynamic m, String key) {
  final v = m is Map ? m[key] : null;
  return v is Map ? toInt(v['count']) : toInt(v);
}

final Map<String, List<_Kpi>> _kpis = {
  'inhyma': [
    _Kpi('hrms-attendance', 'Attendance today', (api) async {
      final d = await api.get('/hrms/attendance/today') as Map;
      if (d['punched_out'] == true) return ('Done', 'Worked ${d['total_hours'] ?? ''}');
      if (d['punched_in'] == true) return ('In', 'Since ${Fmt.dateTime(d['punch_in']).split(' ').skip(1).join(' ')}');
      return ('Not in', 'Tap to punch in');
    }),
    _Kpi('tasks', 'My tasks to do', (api) async {
      final d = await api.get('/tasks', query: {'view': 'my', 'status': 'TODO', 'page_size': 1}) as Map;
      return (Fmt.qty(d['total']), 'open');
    }),
    _Kpi('technical-tasks', 'Technical tasks', (api) async {
      final d = await api.get('/technical-tasks/counts') as Map;
      return ('${toInt(d['pending'])} / ${toInt(d['approved'])}', 'pending / approved');
    }),
    _Kpi('sales-process', 'Sale orders pending', (api) async {
      final d = await api.get('/sales/orders', query: {'page_size': 1}) as Map;
      final m = d['metrics'];
      final p = m is Map ? m['pending'] : null;
      return (Fmt.qty(_countOf(m, 'pending')), p is Map ? Fmt.money(p['amount'], whole: true) : 'awaiting confirmation');
    }),
    _Kpi('proforma', 'Proformas pending', (api) async {
      final body = await api.getEnvelope('/proforma-invoice/list', query: {'status': 'all', 'limit': 1});
      final data = body['data'] is Map ? body['data'] as Map : const {};
      return (Fmt.qty(_countOf(data['tab_counts'], 'pending')), 'awaiting approval');
    }),
    _Kpi('crm-leads', 'Leads I can see', (api) async {
      final d = await api.get('/crm/leads', query: {'page_size': 1}) as Map;
      return (Fmt.qty(d['total']), 'in the lead database');
    }),
    _Kpi('hrms-leave', 'Leave balance', (api) async {
      final d = await api.get('/hrms/leave/balances', query: {'year': DateTime.now().year});
      final total = (d is List ? d : const []).whereType<Map>().fold<double>(0, (s, b) => s + (Fmt.num_(b['available']) ?? 0));
      return (Fmt.qty(total), 'days available');
    }),
  ],
  'yinglima': [
    _Kpi('sale-process', 'Sale orders', (api) async {
      final m = await api.get('/sales/metrics');
      return ('${_countOf(m, 'pending')} / ${_countOf(m, 'confirmed') + _countOf(m, 'sales_confirmed')}', 'pending / confirmed');
    }),
    _Kpi('consignment-overview', 'Consignments pending', (api) async {
      final d = await api.get('/finance/consignment-overview', query: {'stage': 'pending'}) as Map;
      return (Fmt.qty(d['pending_consignments']), 'of ${toInt(d['total_consignments'])} total');
    }),
    _Kpi('inquiries', 'Inquiry buyers', (api) async {
      final d = await api.get('/inquiries/companies');
      return (Fmt.qty((d is List ? d : const []).length), 'companies with inquiries');
    }),
    _Kpi('buyers', 'Buyers', (api) async {
      final p = await api.getPage<Map<String, dynamic>>('/buyers', parse: (m) => m, pageSize: 1);
      return (Fmt.qty(p.totalRecords), 'in the buyer list');
    }),
  ],
  'control-plane': [
    _Kpi('users', 'Global users', (api) async {
      final d = await api.get('/global/users', query: {'limit': 1000});
      final list = (d is List ? d : const []).whereType<Map>().toList();
      final active = list.where((u) => '${u['status']}'.toUpperCase() == 'ACTIVE').length;
      return ('${list.length}', '$active active');
    }),
    _Kpi('audit', 'Latest audit event', (api) async {
      final d = await api.get('/global/audit', query: {'limit': 1});
      final e = (d is List && d.isNotEmpty && d.first is Map) ? d.first as Map : const {};
      return (Fmt.date(e['created_at']), Fmt.label('${e['event_type'] ?? ''}'.toLowerCase().replaceAll('.', ' ')));
    }),
  ],
};

/// Horizontal row of KPI tiles for the active ERP (built from the endpoints the modules already use).
class DashboardCards extends StatefulWidget {
  const DashboardCards({super.key, required this.ctx, required this.refreshTick});
  final ErpContext ctx;
  final int refreshTick;
  @override
  State<DashboardCards> createState() => _DashboardCardsState();
}

class _DashboardCardsState extends State<DashboardCards> {
  final Map<String, (String, String)> _values = {};
  final Set<String> _failed = {};

  List<_Kpi> get _visible {
    final list = _kpis[widget.ctx.target.key] ?? const [];
    return list.where((k) {
      final item = findNavItem(widget.ctx.target.key, k.navKey);
      return item != null && isNavItemVisible(item, widget.ctx);
    }).toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DashboardCards old) {
    super.didUpdateWidget(old);
    if (old.refreshTick != widget.refreshTick || old.ctx.target.key != widget.ctx.target.key) _load();
  }

  void _load() {
    for (final k in _visible) {
      k.load(widget.ctx.api).then((v) {
        if (mounted) setState(() => _values[k.navKey] = v);
      }).catchError((_) {
        if (mounted) setState(() => _failed.add(k.navKey));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tiles = _visible.where((k) => !_failed.contains(k.navKey)).toList();
    if (tiles.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: tiles.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final k = tiles[i];
          final v = _values[k.navKey];
          final item = findNavItem(widget.ctx.target.key, k.navKey);
          return SizedBox(
            width: 168,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.push('/m/${k.navKey}'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Row(children: [
                      Icon(navIcon(item?.icon ?? ''), size: 18, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(k.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: AppColors.slate600))),
                    ]),
                    v == null
                        ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(v.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    Text(v?.$2 ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: AppColors.slate500)),
                  ]),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
