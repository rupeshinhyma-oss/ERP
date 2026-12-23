import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../auth/state/session_controller.dart';
import '../auth/state/session_state.dart';
import '../modules/inhyma/companies_screen.dart';
import '../modules/inhyma/crm_leads_screen.dart';
import '../modules/inhyma/proforma_screen.dart';
import '../modules/inhyma/sales_process_screen.dart';
import '../modules/inhyma/tasks_screen.dart';
import '../modules/inhyma/technical_tasks_screen.dart';
import '../shell/nav_icons.dart';
import '../shell/nav_models.dart';

/// One searchable module: which menu entry it belongs to, how to query it and how to show / open a hit.
class _Source {
  const _Source(this.navKey, this.label, this.query, this.title, this.subtitle, {this.open});
  final String navKey;
  final String label;
  final Future<List<Map<String, dynamic>>> Function(ErpContext ctx, String q) query;
  final String Function(Map<String, dynamic>) title;
  final String Function(Map<String, dynamic>) subtitle;
  final Widget Function(ErpContext ctx, Map<String, dynamic> row)? open;
}

List<Map<String, dynamic>> _items(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
  return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

Future<List<Map<String, dynamic>>> _page(ErpContext ctx, String path, String q, {Map<String, dynamic> extra = const {}}) async =>
    (await ctx.api.getPage<Map<String, dynamic>>(path, parse: (m) => m, pageSize: 5, query: {'search': q, ...extra})).items;

Future<List<Map<String, dynamic>>> _get(ErpContext ctx, String path, String q, Map<String, dynamic> query) async =>
    _items(await ctx.api.get(path, query: {'search': q, ...query})).take(5).toList();

/// Searches only the modules the user can open, through each module's own list endpoint, so the server's
/// visibility rules (own leads, warehouse scope, stage permissions…) apply exactly as on those screens.
final Map<String, List<_Source>> _sources = {
  'inhyma': [
    _Source('companies', 'Companies', (c, q) => _page(c, '/companies', q), (r) => '${r['company_name'] ?? ''}',
        (r) => [r['contact_full_name'], r['contact_calling_number'], r['district']].where((e) => e != null && '$e'.isNotEmpty).join(' · '),
        open: (c, r) => CompanyDetailScreen(ctx: c, id: '${r['id']}', name: '${r['company_name']}')),
    _Source('crm-leads', 'Leads', (c, q) => _get(c, '/crm/leads', q, {'page_size': 5}), (r) => '${r['name'] ?? ''}',
        (r) => [r['company_name'], r['original_phone'], r['stage_name']].where((e) => e != null).join(' · '),
        open: (c, r) => CrmLeadDetailScreen(ctx: c, id: '${r['id']}', name: '${r['name']}')),
    _Source('sales-process', 'Sale orders', (c, q) => _get(c, '/sales/orders', q, {'page_size': 5}), (r) => '${r['order_no']} · ${r['company_name'] ?? r['buyer_name'] ?? ''}',
        (r) => '${Fmt.label(r['status'])} · ${Fmt.money(r['total_amount'], whole: true)}',
        open: (c, r) => SaleOrderDetailScreen(ctx: c, id: '${r['id']}', title: '${r['order_no']}')),
    _Source('proforma', 'Proforma invoices', (c, q) async {
      final body = await c.api.getEnvelope('/proforma-invoice/list', query: {'status': 'all', 'search': q, 'limit': 5});
      return _items(body['data']);
    }, (r) => '${r['proforma_no']} · ${r['company_name'] ?? ''}', (r) => '${Fmt.label(r['status'])} · ${Fmt.money(r['amount_inc_gst'], whole: true)}',
        open: (c, r) => ProformaDetailScreen(ctx: c, id: '${r['id']}', title: '${r['proforma_no']}')),
    _Source('technical-tasks', 'Technical tasks', (c, q) => _page(c, '/technical-tasks', q), (r) => '${r['task_number']} · ${r['company_name'] ?? ''}',
        (r) => [r['machine_model'], r['serial_number'], r['status']].where((e) => e != null).join(' · '),
        open: (c, r) => TechnicalTaskDetailScreen(ctx: c, id: '${r['id']}', title: '${r['task_number']}')),
    _Source('tasks', 'Tasks', (c, q) => _get(c, '/tasks', q, {'view': 'all', 'page_size': 5}), (r) => '${r['title'] ?? ''}', (r) => taskStatusLabel(r['status']?.toString()),
        open: (c, r) => TaskDetailScreen(ctx: c, id: '${r['id']}')),
    _Source('product-stock', 'Products', (c, q) => _get(c, '/inventory/product-stock', q, {'limit': 5}), (r) => '${r['product_name'] ?? ''}',
        (r) => '${r['product_code'] ?? ''} · stock ${Fmt.qty(r['total_qty'])} ${r['uom'] ?? ''}'),
    _Source('purchase-suppliers', 'Suppliers', (c, q) => _page(c, '/suppliers', q), (r) => '${r['company_name'] ?? ''}', (r) => '${r['brand_description'] ?? ''}'),
  ],
  'yinglima': [
    _Source('buyers', 'Buyers', (c, q) => _page(c, '/buyers', q), (r) => '${r['company_name'] ?? ''}', (r) => '${r['contact_full_name'] ?? ''}'),
    _Source('suppliers', 'Suppliers', (c, q) => _page(c, '/suppliers', q), (r) => '${r['company_name'] ?? ''}', (r) => '${r['brand_description'] ?? ''}'),
    _Source('sale-process', 'Sale orders', (c, q) => _get(c, '/sales/orders', q, {'page_size': 5}), (r) => '${r['order_no']} · ${r['buyer_name'] ?? ''}',
        (r) => '${Fmt.label(r['status'])} · ${Fmt.money(r['total_amount'], currency: r['currency'])}'),
    _Source('product-prices', 'Products', (c, q) async {
      final body = await c.api.getEnvelope('/inventory/product-prices', query: {'search': q, 'page_size': 5});
      return _items(body['data']);
    }, (r) => '${r['product_name_tally'] ?? r['product_name'] ?? ''}', (r) => '${r['product_code'] ?? ''}'),
  ],
  'control-plane': [
    _Source('users', 'Global users', (c, q) => _get(c, '/global/users', q, {'limit': 5}), (r) => '${r['display_name'] ?? ''}', (r) => '${r['primary_email'] ?? ''}'),
  ],
};

class GlobalSearchScreen extends ConsumerStatefulWidget {
  const GlobalSearchScreen({super.key});
  @override
  ConsumerState<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends ConsumerState<GlobalSearchScreen> {
  final _q = TextEditingController();
  Timer? _debounce;
  int _run = 0;
  final Map<String, List<Map<String, dynamic>>> _results = {};
  final Set<String> _loading = {};
  final Map<String, String> _errors = {};

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  List<_Source> _visible(ErpContext ctx) => (_sources[ctx.target.key] ?? const []).where((s) {
        final item = findNavItem(ctx.target.key, s.navKey);
        return item != null && isNavItemVisible(item, ctx);
      }).toList();

  void _search(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      final ctx = ref.read(sessionProvider).active;
      final q = text.trim();
      if (ctx == null) return;
      final run = ++_run;
      setState(() {
        _results.clear();
        _errors.clear();
        _loading.clear();
      });
      if (q.length < 2) return;
      for (final s in _visible(ctx)) {
        setState(() => _loading.add(s.navKey));
        s.query(ctx, q).then((rows) {
          if (mounted && run == _run) setState(() => _results[s.navKey] = rows);
        }).catchError((Object e) {
          if (mounted && run == _run) setState(() => _errors[s.navKey] = e is ApiException ? e.message : '$e');
        }).whenComplete(() {
          if (mounted && run == _run) setState(() => _loading.remove(s.navKey));
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctx = ref.watch(sessionProvider.select((s) => s.active));
    if (ctx == null) return const Scaffold(body: SizedBox.shrink());
    final sources = _visible(ctx);
    final anyHits = _results.values.any((r) => r.isNotEmpty);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: 'Search ${ctx.target.name}…', border: InputBorder.none, filled: false),
          onChanged: _search,
        ),
      ),
      body: ListView(children: [
        if (_q.text.trim().length < 2)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Searches ${sources.map((s) => s.label).join(', ')} — only records you are allowed to see.', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.slate500)),
          ),
        if (_loading.isNotEmpty) const LinearProgressIndicator(minHeight: 2),
        for (final s in sources)
          if ((_results[s.navKey] ?? const []).isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(children: [
                Icon(navIcon(findNavItem(ctx.target.key, s.navKey)?.icon ?? ''), size: 18, color: AppColors.primary),
                const SizedBox(width: 6),
                Text(s.label, style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(onPressed: () => context.push('/m/${s.navKey}'), child: const Text('Open module')),
              ]),
            ),
            for (final r in _results[s.navKey]!)
              ListTile(
                dense: true,
                title: Text(s.title(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(s.subtitle(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () {
                  if (s.open != null) {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => s.open!(ctx, r)));
                  } else {
                    context.push('/m/${s.navKey}');
                  }
                },
              ),
          ],
        if (_q.text.trim().length >= 2 && _loading.isEmpty && !anyHits)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No matches'))),
      ]),
    );
  }
}
