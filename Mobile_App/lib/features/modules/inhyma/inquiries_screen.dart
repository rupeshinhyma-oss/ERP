import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

List<Map<String, dynamic>> _rows(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
  return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

/// Inhyma › Inquiries — the web's layers, read-only on the phone:
/// companies (GET /inquiries/companies) → their consignments (GET /inquiries/companies/{buyer_id})
/// → items of a consignment (GET /inquiries/{id}).
class InquiriesScreen extends StatelessWidget {
  const InquiriesScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Inquiries')),
      body: PagedList<Map<String, dynamic>>(
        searchHint: 'Search company / consignment…',
        liveEntities: const {'inquiry', 'inquiries'},
        emptyTitle: 'No inquiries',
        loader: (page, search, cancel) async {
          final all = _rows(await ctx.api.get('/inquiries/companies', cancel: cancel));
          final q = search.toLowerCase();
          final rows = q.isEmpty
              ? all
              : all.where((c) => '${c['company_name']} ${(c['consignment_codes'] is List ? (c['consignment_codes'] as List).join(' ') : '')}'.toLowerCase().contains(q)).toList();
          return pageOf(page == 1 ? rows : const [], page: 1, pageSize: 100000, total: rows.length);
        },
        itemBuilder: (context, c) => RecordCard(
          title: Fmt.text(c['company_name']),
          trailing: c['consignment_status'] == null ? null : StatusChip('${c['consignment_status']}'),
          lines: [
            MetaLine(Icons.inventory_2_outlined, '${c['consignment_count'] ?? 0} consignments  ·  ${c['proposed_count'] ?? 0} proposed  ·  ${c['approved_count'] ?? 0} approved'),
            if (c['consignment_codes'] is List && (c['consignment_codes'] as List).isNotEmpty) MetaLine(Icons.tag, (c['consignment_codes'] as List).join(', ')),
          ],
          footer: Row(children: [
            Text(Fmt.money(c['total_amount']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
            const Spacer(),
            Text('${Fmt.qty(c['total_cbm'])} CBM · ${Fmt.qty(c['total_weight'])} kg', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _BuyerConsignments(ctx: ctx, buyerId: '${c['buyer_id']}', name: '${c['company_name']}'))),
        ),
      ),
    );
  }
}

class _BuyerConsignments extends StatelessWidget {
  const _BuyerConsignments({required this.ctx, required this.buyerId, required this.name});
  final ErpContext ctx;
  final String buyerId;
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<List<Map<String, dynamic>>>(
          load: () async => _rows(await ctx.api.get('/inquiries/companies/$buyerId')),
          builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'No consignments')),
            for (final i in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RecordCard(
                  title: Fmt.text(i['consignment_code'] ?? 'Unassigned'),
                  trailing: i['consignment_status'] == null ? null : StatusChip('${i['consignment_status']}'),
                  lines: [
                    MetaLine(Icons.event_outlined, 'Created ${Fmt.date(i['created_at'])}'),
                    MetaLine(Icons.scale_outlined, '${Fmt.qty(i['total_cbm'])} CBM · ${Fmt.qty(i['total_weight'])} kg · ${Fmt.money(i['total_amount'])}'),
                  ],
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _InquiryItems(ctx: ctx, id: '${i['id']}', title: '${i['consignment_code'] ?? name}'))),
                ),
              ),
          ]),
        ),
      );
}

class _InquiryItems extends StatefulWidget {
  const _InquiryItems({required this.ctx, required this.id, required this.title});
  final ErpContext ctx;
  final String id;
  final String title;
  @override
  State<_InquiryItems> createState() => _InquiryItemsState();
}

/// Consignment items with the procurement workflow: add item, edit quantity / brand / specs, approve or
/// revert, shift to another consignment code, procurement remarks, supplier quotations (add, approve, reject).
class _InquiryItemsState extends State<_InquiryItems> {
  Key _key = UniqueKey();
  ErpContext get ctx => widget.ctx;
  bool get _canUpdate => ctx.isSuperAdmin || ctx.can('inquiry.update');
  bool get _canApprove => ctx.isSuperAdmin || ctx.canAny(['inquiry.approve', 'inquiry.update']);
  bool get _canCreate => ctx.isSuperAdmin || ctx.can('inquiry.create');

  void _reload() => setState(() => _key = UniqueKey());

  Future<void> _call(Future<dynamic> Function() f, String ok) async {
    try {
      await f();
      if (mounted) showSnack(context, ok);
      _reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<Map<String, String>?> _fields(String title, Map<String, String> initial, {Set<String> numeric = const {}}) async {
    final ctrls = {for (final e in initial.entries) e.key: TextEditingController(text: e.value)};
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in ctrls.entries)
              TextField(controller: e.value, keyboardType: numeric.contains(e.key) ? const TextInputType.numberWithOptions(decimal: true) : null, decoration: InputDecoration(labelText: e.key)),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save'))],
      ),
    );
    final out = {for (final e in ctrls.entries) e.key: e.value.text.trim()};
    for (final c in ctrls.values) {
      c.dispose();
    }
    return ok == true ? out : null;
  }

  Future<void> _edit(Map<String, dynamic> it) async {
    final v = await _fields('Edit item', {
      'Quantity': Fmt.qty(it['quantity']).replaceAll(',', ''),
      'Brand preference': '${it['brand_preference'] ?? ''}',
      'Specs / remarks': '${it['product_specs_remarks'] ?? ''}',
    }, numeric: {'Quantity'});
    if (v == null) return;
    await _call(
        () => ctx.api.patch('/inquiries/${widget.id}/items/${it['id']}', body: {
              if (double.tryParse(v['Quantity']!) != null) 'quantity': double.parse(v['Quantity']!),
              'brand_preference': v['Brand preference']!.isEmpty ? null : v['Brand preference'],
              'product_specs_remarks': v['Specs / remarks']!.isEmpty ? null : v['Specs / remarks'],
            }),
        'Item updated.');
  }

  Future<void> _remarks(Map<String, dynamic> it) async {
    final v = await _fields('Procurement remarks', {'Remarks': '${it['procurement_remarks'] ?? ''}'});
    if (v == null) return;
    await _call(() => ctx.api.patch('/inquiries/${widget.id}/items/${it['id']}/procurement-remarks', body: {'remarks': v['Remarks']!.isEmpty ? null : v['Remarks']}), 'Remarks saved.');
  }

  Future<void> _shift(Map<String, dynamic> it, Map<String, dynamic> inq) async {
    List<Map<String, dynamic>> codes = const [];
    try {
      codes = _rows(await ctx.api.get('/inquiries/consignment-codes')).where((c) => '${c['id']}' != '${inq['consignment_code_id']}' && '${c['status'] ?? 'active'}'.toLowerCase() != 'inactive').toList();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
      return;
    }
    if (!mounted) return;
    final to = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Shift to consignment', style: TextStyle(fontWeight: FontWeight.w700))),
          for (final code in codes) ListTile(title: Text('${code['code'] ?? code['label']}'), subtitle: code['label'] != null ? Text('${code['label']}') : null, onTap: () => Navigator.pop(c, code)),
        ]),
      ),
    );
    if (to == null) return;
    await _call(() => ctx.api.post('/inquiries/${widget.id}/items/${it['id']}/shift', body: {'to_consignment_code_id': '${to['id']}'}), 'Item shifted to ${to['code']}.');
  }

  Future<void> _addItem(Map<String, dynamic> inq) async {
    final product = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ProductMasterPicker(ctx: ctx));
    if (product == null || !mounted) return;
    final v = await _fields('Add ${product['product_name'] ?? product['product_name_tally'] ?? 'item'}', {'Quantity': '1', 'Brand preference': '', 'Specs / remarks': ''}, numeric: {'Quantity'});
    if (v == null) return;
    await _call(
        () => ctx.api.post('/inquiries/items', body: {
              'buyer_id': '${inq['buyer_id']}',
              if (inq['branch_id'] != null) 'branch_id': '${inq['branch_id']}',
              'consignment_code_id': '${inq['consignment_code_id']}',
              'product_id': '${product['id']}',
              'quantity': double.tryParse(v['Quantity']!) ?? 1,
              if (v['Brand preference']!.isNotEmpty) 'brand_preference': v['Brand preference'],
              if (v['Specs / remarks']!.isNotEmpty) 'product_specs_remarks': v['Specs / remarks'],
            }),
        'Item added.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: DetailLoader<Map<String, dynamic>>(
          key: _key,
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/inquiries/${widget.id}') as Map),
          builder: (context, inq, _) {
            final items = _rows(inq['items']);
            return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), physics: const AlwaysScrollableScrollPhysics(), children: [
              DetailSection(title: 'Consignment', rows: [
                ('Buyer', Fmt.text(inq['buyer_name'])),
                ('Code', Fmt.text(inq['consignment_code'])),
                ('Status', Fmt.label(inq['consignment_status'])),
                ('Totals', '${Fmt.qty(inq['total_cbm'])} CBM · ${Fmt.qty(inq['total_weight'])} kg · ${Fmt.money(inq['total_amount'])}'),
              ]),
              if (_canCreate)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OutlinedButton.icon(icon: const Icon(Icons.add), label: const Text('Add item'), onPressed: () => _addItem(inq)),
                ),
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RecordCard(
                    title: Fmt.text(it['product_name'] ?? it['product_name_tally'] ?? it['product_code']),
                    trailing: StatusChip('${it['status'] ?? ''}' == 'approved' ? 'approved' : 'pending', label: Fmt.label('${it['status'] ?? ''}')),
                    lines: [
                      MetaLine(Icons.numbers, 'Qty ${Fmt.qty(it['quantity'])} ${it['uom_name'] ?? it['uom_code'] ?? ''}${it['product_code'] != null ? '  ·  ${it['product_code']}' : ''}'),
                      if (it['brand_preference'] != null) MetaLine(Icons.sell_outlined, '${it['brand_preference']}'),
                      if (it['product_specs_remarks'] != null) MetaLine(Icons.notes, '${it['product_specs_remarks']}'),
                      if (it['procurement_remarks'] != null) MetaLine(Icons.support_agent, 'Procurement: ${it['procurement_remarks']}'),
                      if (it['requires_license'] == true) const MetaLine(Icons.verified_user_outlined, 'Licence / certificate required', color: AppColors.warning),
                    ],
                    footer: Wrap(spacing: 4, children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Quotations(ctx: ctx, item: it))),
                        child: Text('Quotations (${it['quotation_count'] ?? 0})'),
                      ),
                      if (_canApprove && '${it['status']}' != 'approved') TextButton(onPressed: () => _call(() => ctx.api.post('/inquiries/${widget.id}/items/${it['id']}/approve', body: const {}), 'Item approved.'), child: const Text('Approve')),
                      if (_canApprove && '${it['status']}' == 'approved') TextButton(onPressed: () => _call(() => ctx.api.post('/inquiries/${widget.id}/items/${it['id']}/revert', body: const {}), 'Item reverted to proposed.'), child: const Text('Revert')),
                      if (_canUpdate) ...[
                        TextButton(onPressed: () => _edit(it), child: const Text('Edit')),
                        TextButton(onPressed: () => _shift(it, inq), child: const Text('Shift')),
                        TextButton(onPressed: () => _remarks(it), child: const Text('Remarks')),
                      ],
                    ]),
                  ),
                ),
            ]);
          },
        ),
      );
}

/// Product master search (GET /masters/products?search=) for adding inquiry items.
class _ProductMasterPicker extends StatefulWidget {
  const _ProductMasterPicker({required this.ctx});
  final ErpContext ctx;
  @override
  State<_ProductMasterPicker> createState() => _ProductMasterPickerState();
}

class _ProductMasterPickerState extends State<_ProductMasterPicker> {
  List<Map<String, dynamic>> _rows = const [];
  String? _error;

  Future<void> _search(String q) async {
    try {
      final p = await widget.ctx.api.getPage<Map<String, dynamic>>('/masters/products', parse: (m) => m, pageSize: 25, query: {'search': q});
      if (mounted) {
        setState(() {
          _rows = p.items;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search product', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search)),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
            Expanded(
              child: ListView(children: [
                for (final p in _rows)
                  ListTile(
                    title: Text('${p['product_name'] ?? p['product_name_tally'] ?? ''}'),
                    subtitle: Text('${p['product_code'] ?? ''}'),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

/// Supplier quotations for one inquiry item: list, add (POST /inquiries/items/{id}/quotations),
/// approve / reject (PATCH /inquiries/quotations/{id}/status).
class _Quotations extends StatefulWidget {
  const _Quotations({required this.ctx, required this.item});
  final ErpContext ctx;
  final Map<String, dynamic> item;
  @override
  State<_Quotations> createState() => _QuotationsState();
}

class _QuotationsState extends State<_Quotations> {
  Key _key = UniqueKey();

  Future<void> _add() async {
    final supplier = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _SupplierPicker(ctx: widget.ctx));
    if (supplier == null || !mounted) return;
    final qty = TextEditingController(text: Fmt.qty(widget.item['quantity']).replaceAll(',', ''));
    final price = TextEditingController();
    final remarks = TextEditingController();
    String currency = 'CNY';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: Text('Quote from ${supplier['company_name'] ?? supplier['name'] ?? ''}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: qty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
              TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit price')),
              DropdownButtonFormField<String>(
                value: currency,
                decoration: const InputDecoration(labelText: 'Currency'),
                items: const [DropdownMenuItem(value: 'CNY', child: Text('CNY')), DropdownMenuItem(value: 'USD', child: Text('USD')), DropdownMenuItem(value: 'INR', child: Text('INR'))],
                onChanged: (v) => setD(() => currency = v ?? 'CNY'),
              ),
              TextField(controller: remarks, decoration: const InputDecoration(labelText: 'Remarks')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, double.tryParse(price.text.trim()) != null && (double.tryParse(qty.text.trim()) ?? 0) > 0), child: const Text('Save')),
          ],
        ),
      ),
    );
    final q = double.tryParse(qty.text.trim()) ?? 0;
    final p = double.tryParse(price.text.trim()) ?? 0;
    final r = remarks.text.trim();
    for (final c in [qty, price, remarks]) {
      c.dispose();
    }
    if (ok != true) return;
    try {
      await widget.ctx.api.post('/inquiries/items/${widget.item['id']}/quotations', body: {
        'supplier_id': '${supplier['id']}',
        'quantity': q,
        'unit_price': p,
        'total_cost': q * p,
        'currency': currency,
        if (r.isNotEmpty) 'remarks': r,
      });
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _status(Map<String, dynamic> q, String status) async {
    try {
      await widget.ctx.api.patch('/inquiries/quotations/${q['id']}/status', body: {'status': status});
      if (mounted) setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final canAdd = ctx.isSuperAdmin || ctx.canAny(['quotation.create', 'inquiry.create', 'inquiry.update']);
    final canDecide = ctx.isSuperAdmin || ctx.canAny(['quotation.approve', 'inquiry.approve', 'inquiry.update']);
    return Scaffold(
      appBar: AppBar(title: Text('Quotes · ${widget.item['product_name'] ?? ''}', overflow: TextOverflow.ellipsis)),
      floatingActionButton: canAdd ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add quote')) : null,
      body: DetailLoader<List<Map<String, dynamic>>>(
        key: _key,
        load: () async => _rows(await ctx.api.get('/inquiries/items/${widget.item['id']}/quotations')),
        builder: (context, list, _) => ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), physics: const AlwaysScrollableScrollPhysics(), children: [
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'No quotations yet')),
          for (final q in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: RecordCard(
                title: '${Fmt.text(q['supplier_name'])} · ${Fmt.money(q['unit_price'], currency: q['currency'])}',
                trailing: StatusChip('${q['status'] ?? ''}'),
                lines: [
                  MetaLine(Icons.numbers, 'Qty ${Fmt.qty(q['quantity'])} · Total ${Fmt.money(q['total_cost'], currency: q['currency'])}'),
                  if (q['expected_receiving_date'] != null) MetaLine(Icons.event_outlined, 'Expected ${Fmt.date(q['expected_receiving_date'])}'),
                  if (q['remarks'] != null) MetaLine(Icons.notes, '${q['remarks']}'),
                  MetaLine(Icons.tag, '${q['quote_number'] ?? ''} · ${Fmt.date(q['created_at'])}'),
                ],
                footer: canDecide && '${q['status']}' == 'pending'
                    ? Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        TextButton(onPressed: () => _status(q, 'rejected'), child: const Text('Reject')),
                        FilledButton.tonal(style: inlineFilledStyle(), onPressed: () => _status(q, 'approved'), child: const Text('Approve')),
                      ])
                    : null,
              ),
            ),
        ]),
      ),
    );
  }
}

class _SupplierPicker extends StatefulWidget {
  const _SupplierPicker({required this.ctx});
  final ErpContext ctx;
  @override
  State<_SupplierPicker> createState() => _SupplierPickerState();
}

class _SupplierPickerState extends State<_SupplierPicker> {
  List<Map<String, dynamic>> _rows = const [];

  Future<void> _search(String q) async {
    try {
      final p = await widget.ctx.api.getPage<Map<String, dynamic>>('/suppliers', parse: (m) => m, pageSize: 25, query: {'search': q, 'is_active': 'true'});
      if (mounted) setState(() => _rows = p.items);
    } on ApiException {
      // keep
    }
  }

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(12), child: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search supplier', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search)),
            Expanded(child: ListView(children: [for (final s in _rows) ListTile(title: Text('${s['company_name'] ?? ''}'), subtitle: Text('${s['brand_description'] ?? ''}'), onTap: () => Navigator.pop(context, s))])),
          ]),
        ),
      );
}
