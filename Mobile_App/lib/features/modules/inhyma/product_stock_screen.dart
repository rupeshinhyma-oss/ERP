import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/live_events.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';
import '../common/master_kit.dart';
import '../common/product_master.dart';
import 'product_stock_helpers.dart';

/// Inhyma › Inventory › Product Stock — full web parity: summary totals, dependent
/// category/sub-category/brand/negative-stock filters, sorting across all 15 columns,
/// cell-level `(i)` breakup + FIFO booked orders, Goods Expected Report, Stock Ledger link,
/// and permission-gated CSV export.
class ProductStockScreen extends StatefulWidget {
  const ProductStockScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<ProductStockScreen> createState() => _ProductStockScreenState();
}

class _ProductStockScreenState extends State<ProductStockScreen> {
  static const _pageSize = 50;
  static const _liveEntities = {'product', 'inventory', 'stock', 'stock_movement'};

  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  Timer? _debounce;
  Timer? _liveDebounce;
  StreamSubscription<LiveEvent>? _liveSub;
  CancelToken? _cancel;

  final List<Map<String, dynamic>> _items = [];
  int _total = 0;
  int _skip = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _exporting = false;
  String? _error;

  Map<String, String> _filters = {};
  String _sortKey = 'default';
  bool _sortAsc = true;

  List<String> _categories = const [];
  List<Map<String, dynamic>> _subCategories = const [];
  List<String> _brands = const [];

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _liveSub = LiveEvents.instance.events.where((e) => _liveEntities.contains(e.entity)).listen((_) {
      _liveDebounce?.cancel();
      _liveDebounce = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !_loading) _reload();
      });
    });
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _liveDebounce?.cancel();
    _liveSub?.cancel();
    _cancel?.cancel();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollCtrl.position.pixels > _scrollCtrl.position.maxScrollExtent - 360) {
      _loadMore();
    }
  }

  Future<void> _reload() async {
    final access = ProductStockAccess.of(widget.ctx);
    if (!access.canView) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _cancel?.cancel();
    final cancel = _cancel = CancelToken();
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
      _skip = 0;
      _hasMore = true;
    });
    try {
      final d = await _fetchPage(skip: 0, limit: _pageSize, cancel: cancel);
      if (!mounted || cancel.isCancelled) return;
      final pageItems = _parseItems(d['items']);
      _absorbFilterOptions(d['filter_options']);
      setState(() {
        _items
          ..clear()
          ..addAll(pageItems);
        _total = toInt(d['total'], pageItems.length);
        _skip = pageItems.length;
        _hasMore = _skip < _total && pageItems.isNotEmpty;
      });
    } catch (e) {
      if (cancel.isCancelled || !mounted) return;
      setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (!cancel.isCancelled && mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final cancel = _cancel ?? CancelToken();
    setState(() => _loadingMore = true);
    try {
      final d = await _fetchPage(skip: _skip, limit: _pageSize, cancel: cancel);
      if (!mounted || cancel.isCancelled) return;
      final pageItems = _parseItems(d['items']);
      setState(() {
        _items.addAll(pageItems);
        _total = toInt(d['total'], _items.length);
        _skip += pageItems.length;
        _hasMore = _skip < _total && pageItems.isNotEmpty;
      });
    } catch (e) {
      if (!cancel.isCancelled && mounted) {
        showSnack(context, e is ApiException ? e.message : '$e', error: true);
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<Map<String, dynamic>> _fetchPage({required int skip, required int limit, CancelToken? cancel}) async {
    final q = <String, dynamic>{
      if (_searchCtrl.text.trim().isNotEmpty) 'search': _searchCtrl.text.trim(),
      ..._filters,
      'skip': skip,
      'limit': limit,
    };
    final raw = await widget.ctx.api.get('/inventory/product-stock', query: q, cancel: cancel);
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  List<Map<String, dynamic>> _parseItems(dynamic raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  void _absorbFilterOptions(dynamic fo) {
    if (fo is! Map) return;
    final cats = (fo['categories'] as List? ?? const []).map((e) => '$e').where((e) => e.isNotEmpty && e != '-').toList()..sort();
    final subs = (fo['sub_categories'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final brands = (fo['brands'] as List? ?? const []).map((e) => '$e').where((e) => e.isNotEmpty && e != '-').toList()..sort();
    if (cats.isNotEmpty || subs.isNotEmpty || brands.isNotEmpty) {
      _categories = cats;
      _subCategories = subs;
      _brands = brands;
    }
  }

  void _onSearchChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  Future<void> _openFilterSheet() async {
    final draft = Map<String, String>.from(_filters);
    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final selectedCat = draft['category'] ?? '';
          final subNames = <String>{
            for (final s in _subCategories)
              if ('${s['name'] ?? ''}'.trim().isNotEmpty &&
                  '${s['name']}' != '-' &&
                  (selectedCat.isEmpty || '${s['category'] ?? ''}' == selectedCat))
                '${s['name']}',
          }.toList()
            ..sort();
          final currentSub = draft['sub_category'] ?? '';
          if (currentSub.isNotEmpty && !subNames.contains(currentSub)) {
            draft.remove('sub_category');
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Filter Product Stock', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _categories.contains(draft['category']) ? draft['category'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All')),
                      for (final c in _categories) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setSheet(() {
                      if (v == null || v.isEmpty) {
                        draft.remove('category');
                      } else {
                        draft['category'] = v;
                      }
                      draft.remove('sub_category');
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: subNames.contains(draft['sub_category']) ? draft['sub_category'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Sub-category', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All')),
                      for (final s in subNames) DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setSheet(() {
                      if (v == null || v.isEmpty) {
                        draft.remove('sub_category');
                      } else {
                        draft['sub_category'] = v;
                      }
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _brands.contains(draft['brand']) ? draft['brand'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Brand', isDense: true),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('All')),
                      for (final b in _brands) DropdownMenuItem(value: b, child: Text(b, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setSheet(() {
                      if (v == null || v.isEmpty) {
                        draft.remove('brand');
                      } else {
                        draft['brand'] = v;
                      }
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: const {'Yes', 'No'}.contains(draft['negative_stock']) ? draft['negative_stock'] : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Is Negative Stock', isDense: true),
                    items: const [
                      DropdownMenuItem(value: '', child: Text('All')),
                      DropdownMenuItem(value: 'Yes', child: Text('Yes')),
                      DropdownMenuItem(value: 'No', child: Text('No')),
                    ],
                    onChanged: (v) => setSheet(() {
                      if (v == null || v.isEmpty) {
                        draft.remove('negative_stock');
                      } else {
                        draft['negative_stock'] = v;
                      }
                    }),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(sheetCtx).pop(<String, String>{}),
                          child: const Text('Reset'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(sheetCtx).pop(draft..removeWhere((_, v) => v.isEmpty)),
                          child: const Text('Search'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result != null && mounted) {
      setState(() => _filters = result);
      await _reload();
    }
  }

  void _selectSort(String key) {
    setState(() {
      if (key == 'default') {
        _sortKey = 'default';
        _sortAsc = true;
      } else if (_sortKey == key) {
        if (_sortAsc) {
          _sortAsc = false;
        } else {
          _sortKey = 'default';
          _sortAsc = true;
        }
      } else {
        _sortKey = key;
        _sortAsc = true;
      }
    });
  }

  Future<void> _exportStock() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final d = await _fetchPage(skip: 0, limit: 2500);
      final all = sortStockItems(_parseItems(d['items']), sortKey: _sortKey, ascending: _sortAsc);
      if (!mounted) return;
      if (all.isEmpty) {
        showSnack(context, noDataText, error: true);
        return;
      }
      await exportCsvFile(context, 'Product_Stock_List.csv', buildProductStockCsv(all));
    } catch (e) {
      if (mounted) showSnack(context, e is ApiException ? e.message : '$e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ProductStockAccess.of(widget.ctx);
    final displayed = sortStockItems(_items, sortKey: _sortKey, ascending: _sortAsc);
    final summary = computeStockSummary(displayed);
    final hasAnyChip = _filters.isNotEmpty || _sortKey != 'default';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Product Stock'),
        actions: [
          IconButton(
            tooltip: 'Goods Expected Report',
            icon: const Icon(Icons.local_shipping_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => GoodsExpectedReportScreen(ctx: widget.ctx)),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Sort',
            icon: Icon(Icons.sort, color: _sortKey == 'default' ? null : AppColors.primary),
            onSelected: _selectSort,
            itemBuilder: (_) => [
              for (final e in kProductStockSortOptions.entries)
                PopupMenuItem(
                  value: e.key,
                  child: Row(
                    children: [
                      Expanded(child: Text(e.value)),
                      if (_sortKey == e.key && e.key != 'default')
                        Icon(_sortAsc ? Icons.arrow_upward : Icons.arrow_downward, size: 16, color: AppColors.primary),
                    ],
                  ),
                ),
            ],
          ),
          if (access.canExport)
            IconButton(
              tooltip: 'Export CSV',
              icon: _exporting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download_outlined),
              onPressed: _exporting ? null : _exportStock,
            ),
          FilterButton(count: _filters.length, onPressed: _openFilterSheet),
        ],
      ),
      body: !access.canView
          ? const EmptyState(
              icon: Icons.lock_outline,
              title: 'Access restricted',
              message: 'You do not have permission to view product stock.',
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Search product, code, brand, sub-category...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                _reload();
                              },
                            ),
                      isDense: true,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(child: _SummaryPill('Available', Fmt.qty(summary.totalPhysical), AppColors.success)),
                      const SizedBox(width: 6),
                      Expanded(child: _SummaryPill('In Transit', Fmt.qty(summary.totalTransit), AppColors.info)),
                      const SizedBox(width: 6),
                      Expanded(child: _SummaryPill('Ordered', Fmt.qty(summary.totalOrdered), AppColors.warning)),
                    ],
                  ),
                ),
                if (hasAnyChip)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                    child: SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final e in _filters.entries)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: InputChip(
                                label: Text('${Fmt.label(e.key)}: ${e.value}', style: const TextStyle(fontSize: 12)),
                                onDeleted: () {
                                  setState(() {
                                    _filters = Map<String, String>.from(_filters)..remove(e.key);
                                    if (e.key == 'category') _filters.remove('sub_category');
                                  });
                                  _reload();
                                },
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          if (_sortKey != 'default')
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: InputChip(
                                label: Text(
                                  'Sort: ${kProductStockSortOptions[_sortKey] ?? _sortKey} ${_sortAsc ? '↑' : '↓'}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onDeleted: () => setState(() {
                                  _sortKey = 'default';
                                  _sortAsc = true;
                                }),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _filters = {};
                                _sortKey = 'default';
                                _sortAsc = true;
                              });
                              _reload();
                            },
                            child: const Text('Reset'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                    child: ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: _reload,
                          child: displayed.isEmpty
                              ? ListView(
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  children: [
                                    const SizedBox(height: 64),
                                    EmptyState(
                                      icon: Icons.inventory_2_outlined,
                                      title: noDataText,
                                      message: _filters.isNotEmpty || _searchCtrl.text.trim().isNotEmpty
                                          ? 'No products matched your search or filters.'
                                          : null,
                                    ),
                                  ],
                                )
                              : ListView.builder(
                                  controller: _scrollCtrl,
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                                  itemCount: displayed.length + (_loadingMore ? 1 : 0),
                                  itemBuilder: (_, i) {
                                    if (i >= displayed.length) {
                                      return const Padding(
                                        padding: EdgeInsets.symmetric(vertical: 16),
                                        child: Center(child: CircularProgressIndicator()),
                                      );
                                    }
                                    return _ProductStockCard(
                                      ctx: widget.ctx,
                                      item: displayed[i],
                                      onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => ProductStockDetailScreen(ctx: widget.ctx, item: displayed[i]),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                ),
                if (!_loading && _total > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                    child: Text(
                      'Showing ${displayed.length} of $_total products',
                      style: const TextStyle(fontSize: 11.5, color: AppColors.slate400),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ProductStockCard extends StatelessWidget {
  const _ProductStockCard({required this.ctx, required this.item, required this.onTap});
  final ErpContext ctx;
  final Map<String, dynamic> item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = item;
    final total = Fmt.num_(p['total_qty']) ?? 0;
    final hasNeg = hasNegativeStockInAnyBucket(p);
    final meta = [p['product_code'], p['brand'], p['category'], p['sub_category']]
        .where((e) => e != null && '$e'.trim().isNotEmpty && '$e' != '-')
        .join('  ·  ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: RecordCard(
        title: productDisplayName(p),
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${Fmt.qty(total)} ${p['uom'] ?? ''}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: total < 0 ? AppColors.danger : (total == 0 ? AppColors.slate400 : AppColors.success),
              ),
            ),
            if (hasNeg && total >= 0)
              const Text('Neg. bucket', style: TextStyle(fontSize: 10, color: AppColors.danger, fontWeight: FontWeight.w600)),
          ],
        ),
        lines: [
          if (meta.isNotEmpty) MetaLine(Icons.qr_code_2, meta),
        ],
        footer: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in kStockWarehouses) _whChip(context, w, p),
          ],
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _whChip(BuildContext context, String w, Map<String, dynamic> p) {
    final q = Fmt.num_(p[w]) ?? 0;
    final t = Fmt.num_(p['${w}_transit']) ?? 0;
    final o = Fmt.num_(p['${w}_ordered']) ?? 0;
    final anyBreakup = hasCellBreakup(p, w, q) ||
        hasCellBreakup(p, '${w}_transit', t) ||
        hasCellBreakup(p, '${w}_ordered', o);
    final isNeg = q < 0 || t < 0 || o < 0;
    final tint = isNeg ? AppColors.danger : (q > 0 ? AppColors.primary : AppColors.slate400);
    final labelParts = [
      '${Fmt.label(w)} ${Fmt.qty(q)}',
      if (t != 0) '+${Fmt.qty(t)}T',
      if (o != 0) '+${Fmt.qty(o)}O',
    ];

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        final targetType = hasCellBreakup(p, w, q)
            ? 'physical'
            : (hasCellBreakup(p, '${w}_transit', t) ? 'transit' : (hasCellBreakup(p, '${w}_ordered', o) ? 'ordered' : 'physical'));
        showStockBreakupSheet(context, ctx, item: p, warehouse: w, stockType: targetType);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: tint.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              labelParts.join(' '),
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: isNeg ? AppColors.danger : null),
            ),
            if (anyBreakup) ...[
              const SizedBox(width: 4),
              const Icon(Icons.info_outline, size: 12, color: AppColors.info),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryPill extends StatelessWidget {
  const _SummaryPill(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.slate400, fontWeight: FontWeight.w600)),
            Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      );
}

class ProductStockDetailScreen extends StatefulWidget {
  const ProductStockDetailScreen({super.key, required this.ctx, required this.item});
  final ErpContext ctx;
  final Map<String, dynamic> item;

  @override
  State<ProductStockDetailScreen> createState() => _ProductStockDetailScreenState();
}

class _ProductStockDetailScreenState extends State<ProductStockDetailScreen> {
  String _breakupWarehouse = 'all';
  String _breakupType = 'physical';

  Future<void> _openProductMaster() async {
    final code = '${widget.item['product_code'] ?? ''}'.trim();
    final name = productDisplayName(widget.item);
    try {
      final d = await widget.ctx.api.get('/masters/products', query: {'search': code.isNotEmpty && code != '-' ? code : name, 'limit': 10});
      final rows = rowsOf(d);
      final match = rows
              .where((r) => (code.isNotEmpty && code != '-') ? '${r['product_code']}' == code : '${r['product_name_tally'] ?? r['product_name']}' == name)
              .firstOrNull ??
          rows.firstOrNull;
      if (!mounted) return;
      if (match == null) {
        showSnack(context, 'Product Master record not found.', error: true);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MasterDetailScreen(ctx: widget.ctx, config: productMasterConfig(widget.ctx), row: match),
      ));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  void _openStockLedger() {
    final p = widget.item;
    final key = pick(p, const ['product_code', 'product_id', 'id']);
    if (key.isEmpty || key == '-') {
      showSnack(context, 'Product identifier missing.', error: true);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SimpleListScreen(
          ctx: widget.ctx,
          title: '${productDisplayName(p)} — Ledger',
          path: '/inventory/stock-transactions/${Uri.encodeComponent(key)}',
          searchHint: 'Search reference, party...',
          filters: const [
            FilterField(
              key: 'warehouse',
              label: 'Warehouse',
              options: {
                'All': 'All',
                'Mumbai': 'Mumbai',
                'Ahmedabad': 'Ahmedabad',
                'Indore': 'Indore',
                'Mumbai Transit': 'Mumbai Transit',
              },
            ),
          ],
          titleOf: (t) => '${pick(t, ['type', 'transaction_type', 'source'], 'Movement')} · ${pick(t, ['reference', 'reference_no', 'voucher_no', 'document_no'], '')}',
          subtitleOf: (t) => [
            Fmt.date(t['date'] ?? t['transaction_date'] ?? t['created_at']),
            pick(t, ['warehouse'], ''),
            pick(t, ['party', 'party_name', 'company_name', 'supplier_name'], ''),
          ].where((e) => e.isNotEmpty && e != '-').join('  ·  '),
          trailingOf: (t) {
            final inQ = Fmt.num_(t['in_qty'] ?? t['inward'] ?? t['qty_in']);
            final outQ = Fmt.num_(t['out_qty'] ?? t['outward'] ?? t['qty_out']);
            final q = Fmt.num_(t['quantity'] ?? t['qty']);
            final label = inQ != null && inQ != 0 ? '+${Fmt.qty(inQ)}' : (outQ != null && outQ != 0 ? '-${Fmt.qty(outQ)}' : (q == null ? '' : Fmt.qty(q)));
            final bal = t['balance'] ?? t['running_balance'] ?? t['closing'];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: label.startsWith('-') ? AppColors.danger : AppColors.success)),
                if (bal != null) Text('Bal ${Fmt.qty(bal)}', style: const TextStyle(fontSize: 11, color: AppColors.slate400)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _qtyCell(BuildContext context, String warehouse, String stockType, dynamic rawQty) {
    final q = Fmt.num_(rawQty) ?? 0;
    final colKey = stockType == 'physical' ? warehouse : '${warehouse}_$stockType';
    final info = hasCellBreakup(widget.item, colKey, q);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => showStockBreakupSheet(context, widget.ctx, item: widget.item, warehouse: warehouse, stockType: stockType),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                Fmt.qty(q),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: q != 0 ? FontWeight.w700 : FontWeight.w400, color: q < 0 ? AppColors.danger : null),
              ),
            ),
            if (info) ...[
              const SizedBox(width: 2),
              const Icon(Icons.info_outline, size: 12, color: AppColors.info),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.item;
    final access = ProductStockAccess.of(widget.ctx);
    final statusLbl = stockStatusLabel(p);
    final orders = (p['orders_info'] is List)
        ? (p['orders_info'] as List).where((e) => !(e is Map && e['_type'] == 'wh_reorder')).toList()
        : p['orders_info'];

    return Scaffold(
      appBar: AppBar(title: Text(productDisplayName(p), overflow: TextOverflow.ellipsis)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(productDisplayName(p), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('Total ${Fmt.qty(p['total_qty'])} ${p['uom'] ?? ''}',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.primary)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusChip(p['status'], label: statusLbl),
                      OutlinedButton.icon(
                        style: inlineOutlinedStyle(minimumSize: const Size(0, 36)),
                        icon: const Icon(Icons.inventory_2_outlined, size: 16),
                        label: const Text('Product Master'),
                        onPressed: _openProductMaster,
                      ),
                      if (access.canViewTransactions)
                        OutlinedButton.icon(
                          style: inlineOutlinedStyle(minimumSize: const Size(0, 36)),
                          icon: const Icon(Icons.receipt_long_outlined, size: 16),
                          label: const Text('Stock Ledger'),
                          onPressed: _openStockLedger,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Location Stock Breakdown (tap cell for breakup)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const SizedBox(height: 8),
                  Table(
                    columnWidths: const {0: FlexColumnWidth(1.3)},
                    children: [
                      const TableRow(
                        children: [
                          Text('Warehouse', style: TextStyle(fontWeight: FontWeight.w700)),
                          Text('In stock', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                          Text('Transit', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                          Text('Ordered', textAlign: TextAlign.right, style: TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                      for (final w in kStockWarehouses)
                        TableRow(
                          children: [
                            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(Fmt.label(w), style: const TextStyle(fontWeight: FontWeight.w600))),
                            _qtyCell(context, w, 'physical', p[w]),
                            _qtyCell(context, w, 'transit', p['${w}_transit']),
                            _qtyCell(context, w, 'ordered', p['${w}_ordered']),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          DetailSection(title: 'Identity & Classification', rows: [
            ('Sr. No.', p['sr_no'] == null ? null : '${p['sr_no']}'),
            ('Code', Fmt.text(p['product_code'])),
            ('Invoice name', Fmt.text(p['product_name_invoice'])),
            ('Brand', Fmt.text(p['brand'])),
            ('Category', Fmt.text(p['category'])),
            ('Sub-category', Fmt.text(p['sub_category'])),
            ('HSN', Fmt.text(p['hsn_code'])),
            ('GST', Fmt.text(p['gst_rate'])),
            ('UOM', Fmt.text(p['uom'])),
            ('Minimum price', p['minimum_price'] == null ? null : Fmt.money(p['minimum_price'])),
            ('Stock status', statusLbl),
            ('Specification', Fmt.text(p['specification'])),
            ('Description', Fmt.text(p['description'])),
          ]),
          DetailSection(title: 'Packaging & CBM', rows: [
            ('Pack quantity', p['packaging_quantity'] == null ? null : Fmt.qty(p['packaging_quantity'])),
            ('Net / gross weight', p['packaging_net_weight'] == null && p['packaging_gross_weight'] == null ? null : '${Fmt.qty(p['packaging_net_weight'])} / ${Fmt.qty(p['packaging_gross_weight'])} kg'),
            ('L × W × H', p['length_cm'] == null ? null : '${Fmt.qty(p['length_cm'])} × ${Fmt.qty(p['width_cm'])} × ${Fmt.qty(p['height_cm'])} cm'),
            ('CBM / unit', p['packaging_unit_cbm'] == null ? null : Fmt.qty(p['packaging_unit_cbm'])),
          ]),
          if (orders is List && orders.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Open orders', style: TextStyle(fontWeight: FontWeight.w700)),
                    for (final o in orders)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          o is Map ? o.entries.map((e) => '${Fmt.label('${e.key}')}: ${e.value}').join('  ·  ') : '$o',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else if (orders is String && orders.isNotEmpty)
            DetailSection(title: 'Open orders', rows: [('Orders', orders)]),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Container / Order Breakup', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final w in ['all', ...kStockWarehouses])
                        ChoiceChip(
                          label: Text(w == 'all' ? 'All Warehouses' : Fmt.label(w)),
                          selected: _breakupWarehouse == w,
                          onSelected: (_) => setState(() => _breakupWarehouse = w),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'physical', label: Text('SO Booked')),
                      ButtonSegment(value: 'transit', label: Text('In Transit')),
                      ButtonSegment(value: 'ordered', label: Text('Ordered')),
                    ],
                    selected: {_breakupType},
                    onSelectionChanged: (s) => setState(() => _breakupType = s.first),
                  ),
                  const SizedBox(height: 8),
                  StockBreakupView(
                    ctx: widget.ctx,
                    item: p,
                    warehouse: _breakupWarehouse,
                    stockType: _breakupType,
                    shrinkWrap: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
