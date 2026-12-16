import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/ops_forms.dart';
import 'technical_tasks_screen.dart';

List<Map<String, dynamic>> _rows(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
  return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

/// Inhyma › Technician Ops & Wallet — KPIs, technician wallets (cash in hand) with their transactions and
/// "record collection / deposit / expense", spare-parts gatepasses, and warranty lookup by serial number.
/// Endpoints: /technician-operations/metrics, /wallet/summaries, /wallet/transactions (GET, POST),
/// /gatepasses, /gatepasses/{id}, /warranty, /warranty/validate.
class TechnicianOpsScreen extends StatelessWidget {
  const TechnicianOpsScreen({super.key, required this.ctx});
  final ErpContext ctx;

  // Same tab gating as the web TechnicianOperationsPage (granular gatepass & wallet RBAC).
  bool get _manage => ctx.isSuperAdmin || ctx.can('technician_operations.manage');

  @override
  Widget build(BuildContext context) {
    final tabs = <(String, Widget)>[
      ('Overview', _Overview(ctx: ctx)),
      if (_manage || ctx.can('technician_operations.wallets.view')) ('Wallets', _Wallets(ctx: ctx)),
      if (_manage || ctx.can('technician_operations.gatepasses.view')) ('Gatepasses', _Gatepasses(ctx: ctx)),
      if (_manage || ctx.canAny(['technician_operations.warranty.view', 'technician_operations.warranty.validate'])) ('Warranty', _Warranty(ctx: ctx)),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Technician Ops & Wallet'),
          bottom: TabBar(isScrollable: true, tabs: [for (final t in tabs) Tab(text: t.$1)]),
        ),
        body: TabBarView(children: [for (final t in tabs) t.$2]),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => DetailLoader<Map<String, dynamic>>(
        load: () async => Map<String, dynamic>.from(await ctx.api.get('/technician-operations/metrics') as Map),
        builder: (context, m, _) => GridView.count(
          padding: const EdgeInsets.all(12),
          crossAxisCount: 2,
          childAspectRatio: 1.6,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _kpi('Active gatepasses', Fmt.qty(m['active_gatepasses']), Icons.inventory_outlined),
            _kpi('Pending reconciliations', Fmt.qty(m['pending_reconciliations']), Icons.rule),
            _kpi('Pending sales orders', Fmt.qty(m['pending_sales_orders']), Icons.shopping_cart_outlined),
            _kpi('Cash held by technicians', Fmt.money(m['total_wallet_cash_held'], whole: true), Icons.account_balance_wallet_outlined),
            _kpi('Active warranties', Fmt.qty(m['total_warranties_active']), Icons.verified_outlined),
          ],
        ),
      );
}

Widget _kpi(String label, String value, IconData icon) => Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Icon(icon, color: AppColors.primary),
          Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
        ]),
      ),
    );

class _Wallets extends StatefulWidget {
  const _Wallets({required this.ctx});
  final ErpContext ctx;
  @override
  State<_Wallets> createState() => _WalletsState();
}

class _WalletsState extends State<_Wallets> {
  Key _key = UniqueKey();

  bool get _canSeeBalances =>
      widget.ctx.isSuperAdmin || widget.ctx.canAny(['technician_operations.wallet.balances.view', 'technician_operations.manage']);

  @override
  Widget build(BuildContext context) => !_canSeeBalances
      // wallets.view without wallet.balances.view: transactions only, no balance cards (as on the web).
      ? _WalletTransactions(ctx: widget.ctx, wallet: const {}, embedded: true)
      : DetailLoader<List<Map<String, dynamic>>>(
        key: _key,
        load: () async => _rows(await widget.ctx.api.get('/technician-operations/wallet/summaries')),
        builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No technician wallets yet'))),
          for (final w in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RecordCard(
                title: Fmt.text(w['technician_name']),
                trailing: Text(Fmt.money(w['net_wallet_balance'], whole: true),
                    style: TextStyle(fontWeight: FontWeight.w700, color: (Fmt.num_(w['net_wallet_balance']) ?? 0) > 0 ? AppColors.warning : AppColors.success)),
                lines: [
                  if (w['technician_mobile'] != null) MetaLine(Icons.call_outlined, '${w['technician_mobile']}'),
                  MetaLine(Icons.swap_vert, 'Collected ${Fmt.money(w['total_collected'], whole: true)} · Deposited ${Fmt.money(w['total_deposited'], whole: true)} · Expenses ${Fmt.money(w['total_expenses'], whole: true)}'),
                ],
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _WalletTransactions(ctx: widget.ctx, wallet: w)));
                  if (mounted) setState(() => _key = UniqueKey());
                },
              ),
            ),
        ]),
      );
}

class _WalletTransactions extends StatefulWidget {
  const _WalletTransactions({required this.ctx, required this.wallet, this.embedded = false});
  final ErpContext ctx;
  final Map<String, dynamic> wallet;

  /// Shown inside the Wallets tab (all technicians, no app bar, no "Record").
  final bool embedded;
  @override
  State<_WalletTransactions> createState() => _WalletTransactionsState();
}

class _WalletTransactionsState extends State<_WalletTransactions> {
  int _tick = 0;

  static const _typePermission = {
    'COLLECTION': 'technician_operations.wallet.collect',
    'HANDOVER_DEPOSIT': 'technician_operations.wallet.handover',
    'FIELD_EXPENSE': 'technician_operations.wallet.expense',
  };

  /// POST /wallet/transactions: wallet.create or manage records any type; otherwise the
  /// type's own permission (collect / handover / expense).
  bool _canType(String type) {
    final c = widget.ctx;
    if (c.isSuperAdmin || c.canAny(['technician_operations.manage', 'technician_operations.wallet.create'])) return true;
    return c.can(_typePermission[type]);
  }

  List<String> get _allowedTypes => _typePermission.keys.where(_canType).toList();

  bool get _canRecord => !widget.embedded && widget.wallet['technician_name'] != null && _allowedTypes.isNotEmpty;

  Future<void> _record() async {
    final amount = TextEditingController();
    final reference = TextEditingController();
    final customer = TextEditingController();
    final notes = TextEditingController();
    final allowed = _allowedTypes;
    String type = allowed.first;
    String mode = 'Cash';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Record for ${widget.wallet['technician_name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: [
                    if (allowed.contains('COLLECTION')) const ButtonSegment(value: 'COLLECTION', label: Text('Collection')),
                    if (allowed.contains('HANDOVER_DEPOSIT')) const ButtonSegment(value: 'HANDOVER_DEPOSIT', label: Text('Deposit')),
                    if (allowed.contains('FIELD_EXPENSE')) const ButtonSegment(value: 'FIELD_EXPENSE', label: Text('Expense')),
                  ],
                  selected: {type},
                  onSelectionChanged: (s) => setSheet(() => type = s.first),
                ),
                const SizedBox(height: 12),
                TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount *', prefixText: '₹ ')),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: mode,
                  decoration: const InputDecoration(labelText: 'Payment mode', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(value: 'UPI', child: Text('UPI')),
                    DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer')),
                    DropdownMenuItem(value: 'Cheque', child: Text('Cheque')),
                  ],
                  onChanged: (v) => setSheet(() => mode = v ?? 'Cash'),
                ),
                const SizedBox(height: 12),
                if (type == 'COLLECTION') ...[TextField(controller: customer, decoration: const InputDecoration(labelText: 'Customer')), const SizedBox(height: 12)],
                TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference / UTR no')),
                const SizedBox(height: 12),
                TextField(controller: notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes')),
                const SizedBox(height: 16),
                FilledButton(onPressed: () => Navigator.pop(c, (double.tryParse(amount.text.trim()) ?? 0) > 0), child: const Text('Save')),
              ]),
            ),
          ),
        ),
      ),
    );
    final body = {
      'technician_id': widget.wallet['technician_id'],
      'technician_name': widget.wallet['technician_name'],
      'transaction_type': type,
      'amount': double.tryParse(amount.text.trim()),
      'payment_mode': mode,
      'transaction_date': Fmt.apiDate(DateTime.now()),
      if (reference.text.trim().isNotEmpty) 'reference_no': reference.text.trim(),
      if (customer.text.trim().isNotEmpty) 'customer_name': customer.text.trim(),
      if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
    };
    for (final c in [amount, reference, customer, notes]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/technician-operations/wallet/transactions', body: body);
      if (mounted) {
        showSnack(context, 'Saved.');
        setState(() => _tick++);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: Text('${widget.wallet['technician_name'] ?? 'Wallet'}')),
        floatingActionButton: _canRecord ? FloatingActionButton.extended(onPressed: _record, icon: const Icon(Icons.add), label: const Text('Record')) : null,
        body: PagedList<Map<String, dynamic>>(
          filterKey: _tick,
          searchHint: 'Search…',
          emptyTitle: 'No transactions',
          loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>('/technician-operations/wallet/transactions',
              parse: (m) => m,
              page: page,
              pageSize: 50,
              query: {
                // A wallet's own transactions, or (embedded, all technicians) the search box filters by name.
                'technician_name': widget.wallet['technician_name'] ?? (search.isNotEmpty ? search : null),
              },
              cancel: cancel),
          itemBuilder: (context, t) {
            final type = '${t['transaction_type']}';
            final inflow = type == 'COLLECTION';
            return RecordCard(
              title: '${Fmt.label(type.toLowerCase())} · ${Fmt.money(t['amount'])}',
              trailing: Icon(inflow ? Icons.south_west : Icons.north_east, color: inflow ? AppColors.warning : AppColors.success),
              lines: [
                MetaLine(Icons.event_outlined, '${Fmt.date(t['transaction_date'])}  ·  ${t['payment_mode'] ?? ''}${t['transaction_number'] != null ? '  ·  ${t['transaction_number']}' : ''}'),
                if (t['customer_name'] != null) MetaLine(Icons.apartment_outlined, '${t['customer_name']}'),
                if (t['reference_no'] != null) MetaLine(Icons.tag, 'Ref ${t['reference_no']}'),
              ],
            );
          },
        ),
      );
}

class _Gatepasses extends StatelessWidget {
  const _Gatepasses({required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) => PagedList<Map<String, dynamic>>(
        searchHint: 'Search gatepass, technician, customer, serial…',
        emptyTitle: 'No gatepasses',
        loader: (page, search, cancel) =>
            ctx.api.getPage<Map<String, dynamic>>('/technician-operations/gatepasses', parse: (m) => m, page: page, pageSize: 50, query: {'search': search}, cancel: cancel),
        itemBuilder: (context, g) => RecordCard(
          title: '${Fmt.text(g['gatepass_number'])} · ${Fmt.text(g['technician_name'])}',
          trailing: StatusChip('${g['status'] ?? ''}'.toLowerCase()),
          lines: [
            MetaLine(Icons.apartment_outlined, Fmt.text(g['customer_name'])),
            MetaLine(Icons.precision_manufacturing_outlined, [g['machine_model'], g['machine_serial_number']].where((e) => e != null).join('  ·  ')),
            MetaLine(Icons.event_outlined, '${Fmt.date(g['issue_date'])}  ·  ${g['warehouse_name'] ?? ''}${g['is_warranty_service'] == true ? '  ·  Warranty' : ''}'),
          ],
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _GatepassDetail(ctx: ctx, id: '${g['id']}'))),
        ),
      );
}

class _GatepassDetail extends StatefulWidget {
  const _GatepassDetail({required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;
  @override
  State<_GatepassDetail> createState() => _GatepassDetailState();
}

class _GatepassDetailState extends State<_GatepassDetail> {
  Key _key = UniqueKey();
  ErpContext get ctx => widget.ctx;
  String get id => widget.id;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Spare-parts gatepass')),
        body: DetailLoader<Map<String, dynamic>>(
          key: _key,
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/technician-operations/gatepasses/$id') as Map),
          builder: (context, g, _) {
            final items = _rows(g['items']);
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              DetailSection(title: '${g['gatepass_number'] ?? 'Gatepass'}', trailing: StatusChip('${g['status'] ?? ''}'.toLowerCase()), rows: [
                ('Technician', [g['technician_name'], g['technician_mobile']].where((e) => e != null).join(' · ')),
                ('Customer', Fmt.text(g['customer_name'])),
                ('Machine', [g['machine_model'], g['machine_serial_number']].where((e) => e != null).join(' · ')),
                ('Warehouse', Fmt.text(g['warehouse_name'])),
                ('Issued', Fmt.date(g['issue_date'])),
                ('Warranty service', g['is_warranty_service'] == true ? 'Yes' : 'No'),
              ]),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  if (ctx.isSuperAdmin || ctx.canAny(['technician_operations.gatepass.return', 'technician_operations.update', 'technician_operations.manage']))
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.assignment_return_outlined),
                      label: const Text('Record return'),
                      onPressed: () async {
                        if (await recordGatepassReturn(context, ctx, g)) setState(() => _key = UniqueKey());
                      },
                    ),
                  if (ctx.isSuperAdmin || ctx.canAny(['technician_operations.gatepass.link_so', 'technician_operations.update', 'technician_operations.manage']))
                    OutlinedButton.icon(
                      icon: const Icon(Icons.link),
                      label: Text(g['sales_order_number'] != null ? 'SO ${g['sales_order_number']} · change' : 'Link sale order'),
                      onPressed: () async {
                        if (await linkGatepassSaleOrder(context, ctx, g)) setState(() => _key = UniqueKey());
                      },
                    ),
                ]),
              ),
              if (g['technical_task_id'] != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.build_outlined),
                    label: const Text('Open technical task'),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TechnicalTaskDetailScreen(ctx: ctx, id: '${g['technical_task_id']}', title: ''))),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Parts (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                    for (final i in items) ...[
                      const Divider(height: 18),
                      Text(Fmt.text(i['product_name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('Issued ${Fmt.qty(i['quantity_issued'])} · Consumed ${Fmt.qty(i['quantity_consumed'])} · Returned ${Fmt.qty(i['quantity_returned'])} ${i['uom'] ?? ''}'),
                    ],
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              OtherFields(data: g, exclude: const {'gatepass_number', 'technician_name', 'technician_mobile', 'customer_name', 'machine_model', 'machine_serial_number', 'warehouse_name', 'issue_date', 'is_warranty_service', 'status'}),
            ]);
          },
        ),
      );
}

class _Warranty extends StatefulWidget {
  const _Warranty({required this.ctx});
  final ErpContext ctx;
  @override
  State<_Warranty> createState() => _WarrantyState();
}

class _WarrantyState extends State<_Warranty> {
  final _serial = TextEditingController();
  Map<String, dynamic>? _result;
  String? _error;

  @override
  void dispose() {
    _serial.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final s = _serial.text.trim();
    if (s.isEmpty) return;
    setState(() {
      _error = null;
      _result = null;
    });
    try {
      final d = await widget.ctx.api.get('/technician-operations/warranty/validate', query: {'serial_number': s});
      if (mounted) setState(() => _result = d is Map ? Map<String, dynamic>.from(d) : {'result': '$d'});
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(children: [
            Expanded(child: TextField(controller: _serial, decoration: const InputDecoration(labelText: 'Check serial number', isDense: true), onSubmitted: (_) => _check())),
            const SizedBox(width: 8),
            FilledButton(onPressed: _check, child: const Text('Check')),
          ]),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.all(12), child: ErrorBanner(_error!)),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: OtherFields(data: _result!, exclude: const {}, title: 'Warranty result'),
          ),
        Expanded(
          child: PagedList<Map<String, dynamic>>(
            searchHint: 'Search warranties…',
            emptyTitle: 'No warranties registered',
            loader: (page, search, cancel) =>
                widget.ctx.api.getPage<Map<String, dynamic>>('/technician-operations/warranty', parse: (m) => m, page: page, pageSize: 50, query: {'search': search}, cancel: cancel),
            itemBuilder: (context, w) => RecordCard(
              title: '${Fmt.text(w['serial_number'])} · ${Fmt.text(w['machine_model'])}',
              trailing: StatusChip('${w['status'] ?? ''}'.toLowerCase()),
              lines: [
                MetaLine(Icons.apartment_outlined, Fmt.text(w['company_name'])),
                MetaLine(Icons.event_outlined, 'Invoice ${Fmt.date(w['invoice_date'])} · ${w['warranty_months'] ?? '-'} months · ends ${Fmt.date(w['warranty_end_date'])}'),
              ],
            ),
          ),
        ),
      ]);
}
