import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/ops_forms.dart';
import 'technical_tasks_screen.dart';

List<Map<String, dynamic>> _rows(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
  return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

/// Granular permissions for Technician Operations (`technician_operations/routes.py` + `TechnicianOperationsPage.tsx`).
class TechOpsAccess {
  TechOpsAccess(this.ctx);
  final ErpContext ctx;

  bool get manage => ctx.isSuperAdmin || ctx.can('technician_operations.manage');
  bool get legacyUpdate => manage || ctx.can('technician_operations.update');

  bool get canViewOverview => manage || ctx.can('technician_operations.view');
  bool get canViewWallets => manage || ctx.can('technician_operations.wallets.view');
  bool get canViewBalances => manage || ctx.can('technician_operations.wallet.balances.view');
  bool get canWalletCollect => manage || ctx.canAny(['technician_operations.wallet.create', 'technician_operations.wallet.collect']);
  bool get canWalletHandover => manage || ctx.canAny(['technician_operations.wallet.create', 'technician_operations.wallet.handover']);
  bool get canWalletExpense => manage || ctx.canAny(['technician_operations.wallet.create', 'technician_operations.wallet.expense']);

  List<String> get allowedWalletTypes => [
        if (canWalletCollect) 'COLLECTION',
        if (canWalletHandover) 'HANDOVER_DEPOSIT',
        if (canWalletExpense) 'FIELD_EXPENSE',
      ];

  bool get canViewGatepasses => manage || ctx.can('technician_operations.gatepasses.view');
  bool get canCreateGatepass => manage || ctx.can('technician_operations.gatepass.create');
  bool get canReturnParts => manage || legacyUpdate || ctx.can('technician_operations.gatepass.return');
  bool get canViewDraftSO => manage || ctx.can('technician_operations.gatepass.draft_so');
  bool get canCreateSO => manage || ctx.can('technician_operations.gatepass.create_so');
  bool get canLinkSO => manage || legacyUpdate || ctx.can('technician_operations.gatepass.link_so');
  bool get canPrintSlip => manage || ctx.can('technician_operations.gatepass.print');
  bool get canViewGpDetails =>
      manage ||
      ctx.canAny([
        'technician_operations.gatepass.details',
        'technician_operations.gatepass.draft_so',
        'saleorder.view',
        'saleorder.create',
        'saleorder.update',
      ]);

  bool get canOpenTechTask => ctx.isSuperAdmin || ctx.canAny(['technicaltask.call_logs.view', 'technicaltask.manage']);

  bool get canViewWarranty => manage || ctx.can('technician_operations.warranty.view');
  bool get canCreateWarranty => manage || ctx.can('technician_operations.warranty.create');
  bool get canValidateWarranty =>
      manage ||
      ctx.canAny([
        'technician_operations.warranty.validate',
        'technician_operations.gatepass.create',
        'saleorder.view',
        'saleorder.create',
        'saleorder.update',
      ]);
}

/// Inhyma › Task › Technician Ops & Wallet — KPIs, technician wallets (cash in hand,
/// quick Collect/Handover/Expense, receipts, type & date filters), spare-parts gatepasses
/// (issue outward gatepass, return reconciliation, Draft SO, Create SO, Link SO, voucher slip),
/// and warranty registry + live serial validator + warranty registration.
class TechnicianOpsScreen extends StatelessWidget {
  const TechnicianOpsScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) {
    final access = TechOpsAccess(ctx);
    final tabs = <(String, Widget)>[
      if (access.canViewOverview || access.canViewGatepasses || access.canViewWallets || access.canViewWarranty)
        ('Overview', _Overview(ctx: ctx)),
      if (access.canViewWallets) ('Wallets', _Wallets(ctx: ctx, access: access)),
      if (access.canViewGatepasses) ('Gatepasses', _Gatepasses(ctx: ctx, access: access)),
      if (access.canViewWarranty || access.canValidateWarranty) ('Warranty', _Warranty(ctx: ctx, access: access)),
    ];

    if (tabs.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Technician Ops & Wallet')),
        body: const EmptyState(
          icon: Icons.lock_outline,
          title: 'No sections enabled',
          message: 'Contact an administrator to grant Technician Operations permissions.',
        ),
      );
    }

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
          childAspectRatio: 1.55,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _kpi('Active gatepasses', Fmt.qty(m['active_gatepasses']), Icons.inventory_outlined, AppColors.primary),
            _kpi('Pending reconciliations', Fmt.qty(m['pending_reconciliations']), Icons.rule, AppColors.warning),
            _kpi('Pending sales orders', Fmt.qty(m['pending_sales_orders']), Icons.shopping_cart_outlined, AppColors.danger),
            _kpi('Cash held by technicians', Fmt.money(m['total_wallet_cash_held'], whole: true), Icons.account_balance_wallet_outlined, AppColors.success),
            _kpi('Active warranties', Fmt.qty(m['total_warranties_active']), Icons.verified_outlined, AppColors.info),
          ],
        ),
      );
}

Widget _kpi(String label, String value, IconData icon, Color color) => Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Icon(icon, color: color),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
        ]),
      ),
    );

// ============================================================================
// TAB 2: TECHNICIAN WALLETS & FIELD COLLECTIONS
// ============================================================================

class _Wallets extends StatefulWidget {
  const _Wallets({required this.ctx, required this.access});
  final ErpContext ctx;
  final TechOpsAccess access;
  @override
  State<_Wallets> createState() => _WalletsState();
}

class _WalletsState extends State<_Wallets> {
  final _scroll = ScrollController();

  List<Map<String, dynamic>> _summaries = const [];
  final List<Map<String, dynamic>> _txns = [];
  bool _loadingInitial = true;
  bool _loadingMore = false;
  bool _hasNext = true;
  int _page = 0;
  int _total = 0;
  String? _error;

  String _techFilter = '';
  String _typeFilter = '';
  DateFilter _dates = DateFilter.empty;
  int _txTick = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 350 && !_loadingMore && _hasNext) {
        _loadMoreTxns();
      }
    });
    if (widget.access.canViewBalances) {
      _reloadAll();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reloadAll() async {
    setState(() {
      _loadingInitial = true;
      _error = null;
      _page = 0;
      _hasNext = true;
      _txns.clear();
    });
    try {
      final sumFuture = widget.ctx.api.get('/technician-operations/wallet/summaries').then(_rows);
      final txnFuture = widget.ctx.api.getPage<Map<String, dynamic>>(
        '/technician-operations/wallet/transactions',
        parse: (m) => m,
        page: 1,
        pageSize: 25,
        query: {
          if (_techFilter.isNotEmpty) 'technician_name': _techFilter,
          if (_typeFilter.isNotEmpty) 'transaction_type': _typeFilter,
          ..._dates.toQuery(),
        },
      );
      final sumList = await sumFuture;
      final txnPage = await txnFuture;
      if (!mounted) return;
      setState(() {
        _summaries = sumList;
        _txns
          ..clear()
          ..addAll(txnPage.items);
        _page = txnPage.page;
        _total = txnPage.totalRecords;
        _hasNext = txnPage.hasNext && txnPage.items.isNotEmpty;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingInitial = false);
    }
  }

  Future<void> _reloadLedgerOnly() async {
    setState(() {
      _loadingMore = true;
      _page = 0;
      _hasNext = true;
      _txns.clear();
    });
    await _loadMoreTxns();
  }

  Future<void> _loadMoreTxns() async {
    if (_loadingMore && _page > 0) return;
    setState(() => _loadingMore = true);
    try {
      final txnPage = await widget.ctx.api.getPage<Map<String, dynamic>>(
        '/technician-operations/wallet/transactions',
        parse: (m) => m,
        page: _page + 1,
        pageSize: 25,
        query: {
          if (_techFilter.isNotEmpty) 'technician_name': _techFilter,
          if (_typeFilter.isNotEmpty) 'transaction_type': _typeFilter,
          ..._dates.toQuery(),
        },
      );
      if (!mounted) return;
      setState(() {
        _txns.addAll(txnPage.items);
        _page = txnPage.page;
        _total = txnPage.totalRecords;
        _hasNext = txnPage.hasNext && txnPage.items.isNotEmpty;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _recordGlobal([Map<String, dynamic>? wallet, String? type]) async {
    final ok = await showRecordWalletTxnSheet(
      context,
      ctx: widget.ctx,
      allowedTypes: widget.access.allowedWalletTypes,
      initialTechnicianName: wallet?['technician_name']?.toString(),
      initialTechnicianId: wallet?['technician_id']?.toString(),
      initialType: type,
    );
    if (ok && mounted) {
      if (widget.access.canViewBalances) {
        _reloadAll();
      } else {
        setState(() => _txTick++);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final allowed = widget.access.allowedWalletTypes;
    if (!widget.access.canViewBalances) {
      // wallets.view without wallet.balances.view: transactions ledger + global record button (if permitted).
      return Scaffold(
        floatingActionButton: allowed.isNotEmpty
            ? FloatingActionButton.extended(
                onPressed: () => _recordGlobal(),
                icon: const Icon(Icons.add),
                label: const Text('Record'),
              )
            : null,
        body: _WalletTransactions(
          ctx: widget.ctx,
          access: widget.access,
          wallet: const {},
          embedded: true,
          externalTick: _txTick,
        ),
      );
    }

    final techNames = {
      for (final s in _summaries)
        if ('${s['technician_name'] ?? ''}'.trim().isNotEmpty) '${s['technician_name']}'.trim(),
      if (_techFilter.isNotEmpty) _techFilter,
    }.toList()
      ..sort();

    return Scaffold(
      floatingActionButton: allowed.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: () => _recordGlobal(),
              icon: const Icon(Icons.add),
              label: const Text('Record txn'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _reloadAll,
        child: _loadingInitial && _summaries.isEmpty && _txns.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _summaries.isEmpty && _txns.isEmpty
                ? ListView(children: [
                    const SizedBox(height: 80),
                    EmptyState(
                      icon: Icons.error_outline,
                      title: 'Could not load wallets',
                      message: _error,
                      action: OutlinedButton(onPressed: _reloadAll, child: const Text('Try again')),
                    ),
                  ])
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const Text(
                        'Technician Live Wallet Balances (Cash in Hand)',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.slate800),
                      ),
                      const SizedBox(height: 8),
                      if (_summaries.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(noDataText, style: TextStyle(color: AppColors.slate500)),
                          ),
                        )
                      else
                        for (final w in _summaries) _buildWalletCard(w, allowed),
                      const SizedBox(height: 16),
                      Row(children: [
                        const Expanded(
                          child: Text(
                            'Wallet Transaction History Ledger',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.slate800),
                          ),
                        ),
                        if (_total > 0)
                          Text('$_total records', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                      ]),
                      const SizedBox(height: 8),
                      if (techNames.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: DropdownButtonFormField<String>(
                            value: _techFilter,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Filter by technician', isDense: true),
                            items: [
                              const DropdownMenuItem(value: '', child: Text('All technicians')),
                              for (final name in techNames) DropdownMenuItem(value: name, child: Text(name, overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (v) {
                              setState(() => _techFilter = v ?? '');
                              _reloadLedgerOnly();
                            },
                          ),
                        ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final item in const [
                            ('', 'All types'),
                            ('COLLECTION', 'Collections'),
                            ('HANDOVER_DEPOSIT', 'Handovers'),
                            ('FIELD_EXPENSE', 'Expenses'),
                          ]) ...[
                            ChoiceChip(
                              label: Text(item.$2),
                              selected: _typeFilter == item.$1,
                              onSelected: (_) {
                                setState(() => _typeFilter = item.$1);
                                _reloadLedgerOnly();
                              },
                              visualDensity: VisualDensity.compact,
                            ),
                            const SizedBox(width: 8),
                          ],
                          DateRangeFilterChip(
                            value: _dates,
                            onChanged: (d) {
                              setState(() => _dates = d);
                              _reloadLedgerOnly();
                            },
                          ),
                        ]),
                      ),
                      const SizedBox(height: 10),
                      if (_txns.isEmpty && !_loadingMore)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: EmptyState(icon: Icons.inbox_outlined, title: noDataText),
                        )
                      else ...[
                        for (final t in _txns)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _WalletTxnCard(ctx: widget.ctx, t: t, showTechnician: true),
                          ),
                        if (_loadingMore)
                          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
                      ],
                    ],
                  ),
      ),
    );
  }

  Widget _buildWalletCard(Map<String, dynamic> w, List<String> allowed) {
    final net = Fmt.num_(w['net_wallet_balance']) ?? 0;
    final balanceColor = net > 0
        ? AppColors.warning
        : net < 0
            ? AppColors.danger
            : AppColors.success;
    final chipKey = net > 0
        ? 'pending'
        : net < 0
            ? 'cancel'
            : 'complete';
    final chipLabel = net > 0 ? 'Cash in Hand' : '${w['status'] ?? (net < 0 ? 'REIMBURSEMENT_DUE' : 'CLEAR')}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: RecordCard(
        title: Fmt.text(w['technician_name']),
        trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          Text(Fmt.money(net), style: TextStyle(fontWeight: FontWeight.w700, color: balanceColor)),
          const SizedBox(height: 3),
          StatusChip(chipKey, label: chipLabel),
        ]),
        lines: [
          if (w['technician_mobile'] != null && '${w['technician_mobile']}'.trim().isNotEmpty)
            MetaLine(Icons.call_outlined, '${w['technician_mobile']}'),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Expanded(child: _miniStat('Collections', Fmt.money(w['total_collected']), AppColors.success)),
              Expanded(child: _miniStat('Handover Dep.', Fmt.money(w['total_deposited']), AppColors.primary)),
              Expanded(child: _miniStat('Expenses', Fmt.money(w['total_expenses']), AppColors.info)),
            ]),
          ),
        ],
        footer: allowed.isNotEmpty
            ? Wrap(spacing: 8, runSpacing: 6, children: [
                if (widget.access.canWalletCollect)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(),
                    icon: const Icon(Icons.south_west, size: 16),
                    label: const Text('Collect'),
                    onPressed: () => _recordGlobal(w, 'COLLECTION'),
                  ),
                if (widget.access.canWalletHandover)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(),
                    icon: const Icon(Icons.north_east, size: 16),
                    label: const Text('Handover'),
                    onPressed: () => _recordGlobal(w, 'HANDOVER_DEPOSIT'),
                  ),
                if (widget.access.canWalletExpense)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(),
                    icon: const Icon(Icons.receipt_long_outlined, size: 16),
                    label: const Text('Expense'),
                    onPressed: () => _recordGlobal(w, 'FIELD_EXPENSE'),
                  ),
              ])
            : null,
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => _WalletTransactions(ctx: widget.ctx, access: widget.access, wallet: w)),
          );
          if (mounted) _reloadAll();
        },
      ),
    );
  }

  Widget _miniStat(String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.slate500)),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      ]);
}

class _WalletTxnCard extends StatelessWidget {
  const _WalletTxnCard({required this.ctx, required this.t, required this.showTechnician});
  final ErpContext ctx;
  final Map<String, dynamic> t;
  final bool showTechnician;

  @override
  Widget build(BuildContext context) {
    final type = '${t['transaction_type'] ?? ''}';
    final inflow = type == 'COLLECTION';
    final receipt = '${t['receipt_url'] ?? ''}'.trim();
    final typeLabel = switch (type) {
      'COLLECTION' => 'COLLECTION',
      'HANDOVER_DEPOSIT' => 'HANDOVER',
      'FIELD_EXPENSE' => 'EXPENSE',
      _ => Fmt.label(type.toLowerCase()),
    };
    final amountPrefix = inflow ? '+ ' : '- ';
    return RecordCard(
      title: '${t['transaction_number'] ?? typeLabel} · $amountPrefix${Fmt.money(t['amount'])}',
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        StatusChip(inflow ? 'complete' : (type == 'HANDOVER_DEPOSIT' ? 'approved' : 'neutral'), label: typeLabel),
        if (t['status'] != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('${t['status']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.slate500)),
          ),
      ]),
      lines: [
        if (showTechnician && '${t['technician_name'] ?? ''}'.isNotEmpty)
          MetaLine(Icons.engineering_outlined, '${t['technician_name']}'),
        MetaLine(Icons.event_outlined, '${Fmt.date(t['transaction_date'])} · ${t['payment_mode'] ?? ''}'),
        if ('${t['customer_name'] ?? ''}'.trim().isNotEmpty) MetaLine(Icons.apartment_outlined, '${t['customer_name']}'),
        if ('${t['reference_no'] ?? ''}'.trim().isNotEmpty) MetaLine(Icons.tag, 'Ref ${t['reference_no']}'),
        if ('${t['notes'] ?? ''}'.trim().isNotEmpty) MetaLine(Icons.notes, '${t['notes']}'),
      ],
      footer: (t['technical_task_id'] != null || receipt.isNotEmpty)
          ? Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (t['technical_task_id'] != null) const StatusChip('approved', label: 'Task Sync'),
              if (receipt.isNotEmpty)
                ActionChip(
                  avatar: const Icon(Icons.attach_file, size: 16),
                  label: const Text('View receipt'),
                  onPressed: () => openFileUrl(ctx.target.apiBase, receipt),
                ),
            ])
          : null,
    );
  }
}

class _WalletTransactions extends StatefulWidget {
  const _WalletTransactions({
    required this.ctx,
    required this.access,
    required this.wallet,
    this.embedded = false,
    this.externalTick = 0,
  });
  final ErpContext ctx;
  final TechOpsAccess access;
  final Map<String, dynamic> wallet;
  final bool embedded;
  final int externalTick;

  @override
  State<_WalletTransactions> createState() => _WalletTransactionsState();
}

class _WalletTransactionsState extends State<_WalletTransactions> {
  int _tick = 0;
  String _typeFilter = '';
  DateFilter _dates = DateFilter.empty;

  bool get _canRecord => !widget.embedded && widget.wallet['technician_name'] != null && widget.access.allowedWalletTypes.isNotEmpty;

  Future<void> _record() async {
    final ok = await showRecordWalletTxnSheet(
      context,
      ctx: widget.ctx,
      allowedTypes: widget.access.allowedWalletTypes,
      initialTechnicianName: widget.wallet['technician_name']?.toString(),
      initialTechnicianId: widget.wallet['technician_id']?.toString(),
    );
    if (ok && mounted) {
      showSnack(context, 'Wallet transaction saved.');
      setState(() => _tick++);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: Text('${widget.wallet['technician_name'] ?? 'Wallet'}')),
        floatingActionButton: _canRecord ? FloatingActionButton.extended(onPressed: _record, icon: const Icon(Icons.add), label: const Text('Record')) : null,
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_tick|${widget.externalTick}|$_typeFilter|${_dates.toQuery()}',
          searchHint: widget.embedded ? 'Filter by technician name…' : 'Search notes, customer, ref…',
          emptyTitle: 'No wallet transactions found',
          header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(children: [
                for (final item in const [
                  ('', 'All types'),
                  ('COLLECTION', 'Collections'),
                  ('HANDOVER_DEPOSIT', 'Handovers'),
                  ('FIELD_EXPENSE', 'Expenses'),
                ]) ...[
                  ChoiceChip(
                    label: Text(item.$2),
                    selected: _typeFilter == item.$1,
                    onSelected: (_) => setState(() => _typeFilter = item.$1),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                ],
                DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d)),
              ]),
            ),
          ]),
          loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
            '/technician-operations/wallet/transactions',
            parse: (m) => m,
            page: page,
            pageSize: 50,
            query: {
              'technician_name': widget.wallet['technician_name'] ?? (search.isNotEmpty ? search : null),
              if (_typeFilter.isNotEmpty) 'transaction_type': _typeFilter,
              ..._dates.toQuery(),
            },
            cancel: cancel,
          ),
          itemBuilder: (context, t) => _WalletTxnCard(ctx: widget.ctx, t: t, showTechnician: widget.embedded),
        ),
      );
}

// ============================================================================
// TAB 1: SPARE PARTS GATEPASS & RETURNS
// ============================================================================

class _Gatepasses extends StatefulWidget {
  const _Gatepasses({required this.ctx, required this.access});
  final ErpContext ctx;
  final TechOpsAccess access;

  @override
  State<_Gatepasses> createState() => _GatepassesState();
}

class _GatepassesState extends State<_Gatepasses> {
  String _status = '';
  int _tick = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: widget.access.canCreateGatepass
            ? FloatingActionButton.extended(
                icon: const Icon(Icons.add),
                label: const Text('Issue gatepass'),
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => CreateGatepassScreen(ctx: widget.ctx)),
                  );
                  if (ok == true && mounted) setState(() => _tick++);
                },
              )
            : null,
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_status|$_tick',
          searchHint: 'Search gatepass, technician, customer, serial…',
          emptyTitle: 'No gatepasses',
          header: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(children: [
              for (final s in const [
                ('', 'All'),
                ('ISSUED', 'Issued'),
                ('PARTIALLY_RETURNED', 'Partial return'),
                ('RECONCILED', 'Reconciled'),
                ('CLOSED', 'Closed'),
              ]) ...[
                ChoiceChip(
                  label: Text(s.$2),
                  selected: _status == s.$1,
                  onSelected: (_) => setState(() => _status = s.$1),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 8),
              ],
            ]),
          ),
          loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
            '/technician-operations/gatepasses',
            parse: (m) => m,
            page: page,
            pageSize: 50,
            query: {'search': search, if (_status.isNotEmpty) 'status': _status},
            cancel: cancel,
          ),
          itemBuilder: (context, g) {
            final totalConsumed = Fmt.num_(g['total_consumed']) ?? 0;
            final warranty = g['is_warranty_service'] == true;
            final soCreated = g['so_created'] == true;
            final isPendingSO = totalConsumed > 0 && !warranty && !soCreated;
            final status = '${g['status'] ?? ''}';

            final String badgeLabel = isPendingSO
                ? 'SO Required'
                : soCreated
                    ? 'SO: ${g['so_number'] ?? ''}'
                    : (warranty && totalConsumed > 0)
                        ? 'Warranty FOC'
                        : status;
            final String badgeKey = isPendingSO
                ? 'pending'
                : (soCreated || status == 'CLOSED')
                    ? 'complete'
                    : (warranty && totalConsumed > 0)
                        ? 'approved'
                        : status.toLowerCase();

            return RecordCard(
              title: '${Fmt.text(g['gatepass_number'])} · ${Fmt.text(g['technician_name'])}',
              trailing: StatusChip(badgeKey, label: badgeLabel),
              lines: [
                MetaLine(Icons.apartment_outlined, Fmt.text(g['customer_name'])),
                MetaLine(
                  Icons.precision_manufacturing_outlined,
                  [g['machine_model'], g['machine_serial_number']].where((e) => e != null && '$e'.isNotEmpty).join(' · '),
                ),
                MetaLine(
                  Icons.event_outlined,
                  '${Fmt.date(g['issue_date'])} · ${g['warehouse_name'] ?? ''}${warranty ? ' · Warranty' : ''}',
                ),
                MetaLine(
                  Icons.inventory_2_outlined,
                  'Issued ${Fmt.qty(g['total_issued'] ?? 0)} · Returned ${Fmt.qty(g['total_returned'] ?? 0)} · Consumed ${Fmt.qty(totalConsumed)}',
                ),
              ],
              footer: Wrap(spacing: 6, runSpacing: 6, children: [
                if (widget.access.canReturnParts && status != 'CLOSED')
                  FilledButton.tonalIcon(
                    style: inlineFilledStyle(),
                    icon: const Icon(Icons.assignment_return_outlined, size: 17),
                    label: const Text('Return'),
                    onPressed: () async {
                      if (await recordGatepassReturn(context, widget.ctx, g) && mounted) setState(() => _tick++);
                    },
                  ),
                if (widget.access.canViewDraftSO && totalConsumed > 0 && !warranty)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(),
                    icon: const Icon(Icons.description_outlined, size: 17),
                    label: const Text('Draft SO'),
                    onPressed: () async {
                      if (await showDraftSOSheet(
                            context,
                            widget.ctx,
                            g,
                            canCreateSO: widget.access.canCreateSO,
                            canLinkSO: widget.access.canLinkSO,
                          ) &&
                          mounted) {
                        setState(() => _tick++);
                      }
                    },
                  ),
                if (isPendingSO && widget.access.canCreateSO)
                  FilledButton.tonalIcon(
                    style: inlineFilledStyle(),
                    icon: const Icon(Icons.shopping_cart_outlined, size: 17),
                    label: const Text('Create SO'),
                    onPressed: () async {
                      if (await createSaleOrderFromGatepass(context, widget.ctx, g) && mounted) setState(() => _tick++);
                    },
                  ),
                if (isPendingSO && widget.access.canLinkSO)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(),
                    icon: const Icon(Icons.link, size: 17),
                    label: const Text('Link SO'),
                    onPressed: () async {
                      if (await linkGatepassSaleOrder(context, widget.ctx, g) && mounted) setState(() => _tick++);
                    },
                  ),
                if (widget.access.canPrintSlip)
                  IconButton(
                    tooltip: 'Gatepass slip',
                    icon: const Icon(Icons.receipt_long_outlined),
                    onPressed: () => showGatepassSlipSheet(context, g),
                  ),
              ]),
              onTap: widget.access.canViewGpDetails
                  ? () async {
                      final changed = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => _GatepassDetail(ctx: widget.ctx, access: widget.access, id: '${g['id']}')),
                      );
                      if (changed == true && mounted) setState(() => _tick++);
                    }
                  : () => showSnack(context, 'Viewing full gatepass details requires gatepass.details permission.'),
            );
          },
        ),
      );
}

class _GatepassDetail extends StatefulWidget {
  const _GatepassDetail({required this.ctx, required this.access, required this.id});
  final ErpContext ctx;
  final TechOpsAccess access;
  final String id;

  @override
  State<_GatepassDetail> createState() => _GatepassDetailState();
}

class _GatepassDetailState extends State<_GatepassDetail> {
  Key _key = UniqueKey();
  bool _changed = false;
  ErpContext get ctx => widget.ctx;
  String get id => widget.id;

  void _reload() => setState(() {
        _changed = true;
        _key = UniqueKey();
      });

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.pop(context, _changed);
        },
        child: Scaffold(
          appBar: AppBar(title: const Text('Spare-parts gatepass')),
          body: DetailLoader<Map<String, dynamic>>(
            key: _key,
            load: () async => Map<String, dynamic>.from(await ctx.api.get('/technician-operations/gatepasses/$id') as Map),
            builder: (context, g, _) {
              final items = _rows(g['items']);
              final totalConsumed = Fmt.num_(g['total_consumed']) ?? 0;
              final warranty = g['is_warranty_service'] == true;
              final soCreated = g['so_created'] == true;
              final isPendingSO = totalConsumed > 0 && !warranty && !soCreated;

              return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                DetailSection(
                  title: '${g['gatepass_number'] ?? 'Gatepass'}',
                  trailing: StatusChip('${g['status'] ?? ''}'.toLowerCase()),
                  rows: [
                    ('Technician', [g['technician_name'], g['technician_mobile']].where((e) => e != null).join(' · ')),
                    ('Customer', Fmt.text(g['customer_name'])),
                    ('Machine', [g['machine_model'], g['machine_serial_number']].where((e) => e != null).join(' · ')),
                    ('Warehouse', Fmt.text(g['warehouse_name'])),
                    ('Issued', Fmt.date(g['issue_date'])),
                    ('Return GP #', Fmt.text(g['return_gatepass_number'])),
                    ('Linked SO', Fmt.text(g['so_number'])),
                    ('Warranty service', warranty ? 'Yes (FOC)' : 'No (Chargeable)'),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (widget.access.canReturnParts && g['status'] != 'CLOSED')
                      FilledButton.tonalIcon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.assignment_return_outlined),
                        label: const Text('Record return'),
                        onPressed: () async {
                          if (await recordGatepassReturn(context, ctx, g)) _reload();
                        },
                      ),
                    if (widget.access.canViewDraftSO && totalConsumed > 0 && !warranty)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(),
                        icon: const Icon(Icons.description_outlined),
                        label: const Text('Draft SO'),
                        onPressed: () async {
                          if (await showDraftSOSheet(
                            context,
                            ctx,
                            g,
                            canCreateSO: widget.access.canCreateSO,
                            canLinkSO: widget.access.canLinkSO,
                          )) {
                            _reload();
                          }
                        },
                      ),
                    if (isPendingSO && widget.access.canCreateSO)
                      FilledButton.tonalIcon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.shopping_cart_outlined),
                        label: const Text('Create SO'),
                        onPressed: () async {
                          if (await createSaleOrderFromGatepass(context, ctx, g)) _reload();
                        },
                      ),
                    if (widget.access.canLinkSO && !soCreated && totalConsumed > 0 && !warranty)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(),
                        icon: const Icon(Icons.link),
                        label: Text(g['so_number'] != null ? 'SO ${g['so_number']} · change' : 'Link sale order'),
                        onPressed: () async {
                          if (await linkGatepassSaleOrder(context, ctx, g)) _reload();
                        },
                      ),
                    if (widget.access.canPrintSlip)
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(),
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: const Text('Voucher slip'),
                        onPressed: () => showGatepassSlipSheet(context, g),
                      ),
                  ]),
                ),
                if (g['technical_task_id'] != null && widget.access.canOpenTechTask)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.build_outlined),
                      label: const Text('Open technical task'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => TechnicalTaskDetailScreen(ctx: ctx, id: '${g['technical_task_id']}', title: '')),
                      ),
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
                        Text(
                          'Issued ${Fmt.qty(i['quantity_issued'])} · Consumed ${Fmt.qty(i['quantity_consumed'])} · Returned ${Fmt.qty(i['quantity_returned'])} ${i['uom'] ?? ''}'
                          '${i['item_status'] != null ? ' · ${Fmt.label('${i['item_status']}'.toLowerCase())}' : ''}',
                        ),
                      ],
                    ]),
                  ),
                ),
                const SizedBox(height: 12),
                OtherFields(
                  data: g,
                  exclude: const {
                    'gatepass_number',
                    'technician_name',
                    'technician_mobile',
                    'customer_name',
                    'machine_model',
                    'machine_serial_number',
                    'warehouse_name',
                    'issue_date',
                    'return_gatepass_number',
                    'so_number',
                    'is_warranty_service',
                    'status',
                  },
                ),
              ]);
            },
          ),
        ),
      );
}

// ============================================================================
// TAB 3: MACHINE WARRANTY REGISTRY & VALIDATOR
// ============================================================================

class _Warranty extends StatefulWidget {
  const _Warranty({required this.ctx, required this.access});
  final ErpContext ctx;
  final TechOpsAccess access;
  @override
  State<_Warranty> createState() => _WarrantyState();
}

class _WarrantyState extends State<_Warranty> {
  final _serial = TextEditingController();
  Map<String, dynamic>? _result;
  String? _error;
  bool _checking = false;
  String _statusFilter = '';
  int _tick = 0;
  List<Map<String, dynamic>> _serialRegistry = const [];

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/technician-operations/lookups').then((d) {
      if (!mounted || d is! Map) return;
      setState(() => _serialRegistry = _rows(d['serial_registry']));
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _serial.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final s = _serial.text.trim();
    if (s.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
      _result = null;
    });
    try {
      // Matches routes.py `validate_serial(serial: str = Query(...))`
      final d = await widget.ctx.api.get('/technician-operations/warranty/validate', query: {'serial': s});
      if (mounted) setState(() => _result = d is Map ? Map<String, dynamic>.from(d) : {'message': '$d'});
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: widget.access.canCreateWarranty
            ? FloatingActionButton.extended(
                icon: const Icon(Icons.verified_outlined),
                label: const Text('Register warranty'),
                onPressed: () async {
                  if (await showRegisterWarrantySheet(context, widget.ctx) && mounted) setState(() => _tick++);
                },
              )
            : null,
        body: Column(children: [
          if (widget.access.canCreateWarranty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Row(children: [
                const Expanded(
                  child: Text(
                    'Machine Warranty Registry',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                  ),
                ),
                FilledButton.icon(
                  style: inlineFilledStyle(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Register warranty'),
                  onPressed: () async {
                    if (await showRegisterWarrantySheet(context, widget.ctx) && mounted) setState(() => _tick++);
                  },
                ),
              ]),
            ),
          if (widget.access.canValidateWarranty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _serial,
                    decoration: InputDecoration(
                      labelText: 'Verify machine serial number',
                      isDense: true,
                      suffixIcon: _serialRegistry.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Pick serial',
                              icon: const Icon(Icons.qr_code_scanner),
                              onPressed: () async {
                                final picked = await showSearchPicker(
                                  context,
                                  title: 'Serial registry',
                                  rows: _serialRegistry,
                                  labelOf: (s) => '${s['serial_number'] ?? ''} · ${s['machine_model'] ?? ''} · ${s['company_name'] ?? ''}',
                                );
                                if (picked != null && mounted) {
                                  _serial.text = '${picked['serial_number'] ?? ''}';
                                  _check();
                                }
                              },
                            ),
                    ),
                    onSubmitted: (_) => _check(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: inlineFilledStyle(minimumSize: const Size(84, 46)),
                  onPressed: _checking ? null : _check,
                  child: _checking ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Verify'),
                ),
              ]),
            ),
          if (_error != null) Padding(padding: const EdgeInsets.all(12), child: ErrorBanner(_error!)),
          if (_result != null) _buildValidationBanner(_result!),
          if (widget.access.canViewWarranty) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(children: [
                for (final s in const [
                  ('', 'All'),
                  ('UNDER_WARRANTY', 'Under warranty'),
                  ('OUT_OF_WARRANTY', 'Expired'),
                  ('EXTENDED_AMC', 'Extended AMC'),
                ]) ...[
                  ChoiceChip(
                    label: Text(s.$2),
                    selected: _statusFilter == s.$1,
                    onSelected: (_) => setState(() => _statusFilter = s.$1),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                ],
              ]),
            ),
            Expanded(
              child: PagedList<Map<String, dynamic>>(
                filterKey: '$_statusFilter|$_tick',
                searchHint: 'Search serial, model, company…',
                emptyTitle: 'No warranties registered',
                loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
                  '/technician-operations/warranty',
                  parse: (m) => m,
                  page: page,
                  pageSize: 50,
                  query: {'search': search, if (_statusFilter.isNotEmpty) 'status': _statusFilter},
                  cancel: cancel,
                ),
                itemBuilder: (context, w) {
                  final covered = w['is_currently_covered'] == true;
                  final days = w['days_remaining'];
                  return RecordCard(
                    title: '${Fmt.text(w['serial_number'])} · ${Fmt.text(w['machine_model'])}',
                    trailing: StatusChip(
                      covered ? 'complete' : 'cancel',
                      label: covered ? 'Under warranty${days != null ? ' (${days}d)' : ''}' : 'Expired',
                    ),
                    lines: [
                      MetaLine(
                        Icons.apartment_outlined,
                        '${Fmt.text(w['company_name'])}${w['installation_city'] != null ? ' (${w['installation_city']})' : ''}',
                      ),
                      MetaLine(
                        Icons.event_outlined,
                        'Invoice ${Fmt.date(w['invoice_date'])}${w['invoice_number'] != null ? ' (${w['invoice_number']})' : ''} · ${w['warranty_months'] ?? '-'} mo · ends ${Fmt.date(w['warranty_end_date'])}',
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ]),
      );

  Widget _buildValidationBanner(Map<String, dynamic> r) {
    final covered = r['is_covered'] == true;
    final registered = r['is_registered'] == true;
    final color = covered ? AppColors.success : (registered ? AppColors.danger : AppColors.slate600);
    final headline = covered
        ? 'MACHINE IS UNDER ACTIVE WARRANTY'
        : (registered ? 'WARRANTY EXPIRED — CHARGEABLE PARTS' : 'SERIAL NOT REGISTERED');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(covered ? Icons.check_circle_outline : (registered ? Icons.cancel_outlined : Icons.info_outline), size: 18, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(headline, style: TextStyle(fontWeight: FontWeight.w700, color: color, fontSize: 13))),
          ]),
          if ('${r['message'] ?? ''}'.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text('${r['message']}', style: const TextStyle(fontSize: 12.5))),
          if (registered)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 12, runSpacing: 2, children: [
                if (r['machine_model'] != null) Text('Model: ${r['machine_model']}', style: const TextStyle(fontSize: 12)),
                if (r['company_name'] != null) Text('Customer: ${r['company_name']}', style: const TextStyle(fontSize: 12)),
                if (r['warranty_end_date'] != null) Text('Expires: ${Fmt.date(r['warranty_end_date'])}', style: const TextStyle(fontSize: 12)),
              ]),
            ),
        ]),
      ),
    );
  }
}
