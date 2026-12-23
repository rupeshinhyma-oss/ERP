import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';

const _wh = {'Mumbai': 'Mumbai', 'Ahmedabad': 'Ahmedabad', 'Indore': 'Indore'};

String _abs(ErpContext ctx, String url) => url.startsWith('http') ? url : '${ctx.target.apiBase}${url.startsWith('/') ? '' : '/'}$url';

// ============================================================================ Product Gallery
/// Product Gallery (Inhyma & Yinglima): photo grid from the product master (GET /masters/products) with search,
/// full-screen photos, specifications and the specification document — handy for showing customers.
class ProductGalleryScreen extends StatefulWidget {
  const ProductGalleryScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<ProductGalleryScreen> createState() => _ProductGalleryScreenState();
}

class _ProductGalleryScreenState extends State<ProductGalleryScreen> {
  bool _withPhotos = true;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Product Gallery'), actions: [
          IconButton(
            tooltip: _withPhotos ? 'Show all products' : 'Only products with photos',
            icon: Icon(_withPhotos ? Icons.photo_library : Icons.photo_library_outlined),
            onPressed: () => setState(() => _withPhotos = !_withPhotos),
          ),
        ]),
        body: PagedList<Map<String, dynamic>>(
          filterKey: _withPhotos,
          searchHint: 'Search product, code, brand…',
          emptyTitle: 'No products',
          liveEntities: const {'product', 'products'},
          loader: (page, search, cancel) async {
            final p = await widget.ctx.api.getPage<Map<String, dynamic>>('/masters/products', parse: (m) => m, page: page, pageSize: 30, query: {'search': search}, cancel: cancel);
            final rows = _withPhotos ? p.items.where((r) => r['images'] is List && (r['images'] as List).isNotEmpty).toList() : p.items;
            return PageResult(items: rows, page: p.page, pageSize: p.pageSize, totalRecords: p.totalRecords, totalPages: p.totalPages, hasNext: p.hasNext);
          },
          itemBuilder: (context, r) {
            final imgs = (r['images'] is List ? r['images'] as List : const []).map((e) => '$e').toList();
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ProductDetail(ctx: widget.ctx, product: r))),
                child: Row(children: [
                  SizedBox(
                    width: 96,
                    height: 96,
                    child: imgs.isEmpty
                        ? Container(color: AppColors.slate100, child: const Icon(Icons.image_not_supported_outlined, color: AppColors.slate400))
                        : Image.network(_abs(widget.ctx, imgs.first), fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(pick(r, ['product_name', 'product_name_tally']), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(pick(r, ['product_code'], ''), style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                      if (imgs.length > 1) Text('${imgs.length} photos', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                    ]),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _ProductDetail extends StatelessWidget {
  const _ProductDetail({required this.ctx, required this.product});
  final ErpContext ctx;
  final Map<String, dynamic> product;

  @override
  Widget build(BuildContext context) {
    final imgs = (product['images'] is List ? product['images'] as List : const []).map((e) => _abs(ctx, '$e')).toList();
    return Scaffold(
      appBar: AppBar(title: Text(pick(product, ['product_name', 'product_name_tally']), overflow: TextOverflow.ellipsis)),
      body: ListView(children: [
        if (imgs.isNotEmpty)
          SizedBox(
            height: 300,
            child: PageView(children: [
              for (final u in imgs)
                GestureDetector(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => Scaffold(
                      backgroundColor: Colors.black,
                      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
                      body: Center(child: InteractiveViewer(maxScale: 5, child: Image.network(u))),
                    ),
                  )),
                  child: Image.network(u, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined))),
                ),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            if (product['specification_doc_url'] != null || product['specification_doc_id'] != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.description_outlined),
                  label: Text(pick(product, ['specification_doc_name'], 'Specification document')),
                  onPressed: () => launchUrl(
                    Uri.parse(_abs(ctx, '${product['specification_doc_url'] ?? '/api/v1/masters/products/specification-documents/${product['specification_doc_id']}'}')),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ),
            DetailSection(title: 'Product', rows: [
              ('Code', Fmt.text(product['product_code'])),
              ('Tally name', Fmt.text(product['product_name_tally'])),
              ('Invoice name', Fmt.text(product['product_name_invoice'])),
              ('Barcode', Fmt.text(product['barcode'])),
              ('Type', Fmt.label(product['product_type'])),
              ('Minimum price', product['minimum_price'] == null ? null : Fmt.money(product['minimum_price'])),
              ('Specification', Fmt.text(product['specification'])),
              ('Description', Fmt.text(product['description'])),
            ]),
          ]),
        ),
      ]),
    );
  }
}

// ============================================================================ Inventory reports (Inhyma)
Widget reorderReport(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Re-Order',
      path: '/inventory/product-reorder',
      searchHint: 'Search product, code…',
      filters: const [
        FilterField(key: 'warehouse', label: 'Warehouse', options: {'All': 'All', ..._wh}),
        FilterField(key: 'shortfall', label: 'Short fall', options: {'Greater Than 0': 'Short fall > 0', '0': 'No short fall'}),
        FilterField(key: 'reorder', label: 'Re-order', options: {'Greater Than 0': 'Re-order > 0', '0': 'Re-order = 0'}),
      ],
      titleOf: (r) => pick(r, ['product_name', 'name']),
      subtitleOf: (r) => [
        pick(r, ['product_code'], ''),
        if (r['current_stock'] != null || r['total_qty'] != null || r['stock'] != null) 'Stock ${Fmt.qty(r['current_stock'] ?? r['total_qty'] ?? r['stock'])}',
        if (r['reorder_level'] != null) 'Re-order level ${Fmt.qty(r['reorder_level'])}',
        if (r['moq'] != null) 'MOQ ${Fmt.qty(r['moq'])}',
      ].where((e) => e.isNotEmpty).join('  ·  '),
      trailingOf: (r) {
        final s = Fmt.num_(r['shortfall'] ?? r['short_fall'] ?? r['reorder_qty']);
        return s == null ? null : Text(s > 0 ? 'Short ${Fmt.qty(s)}' : 'OK', style: TextStyle(fontWeight: FontWeight.w700, color: s > 0 ? AppColors.danger : AppColors.success));
      },
    );

/// Per-product stock ledger: pick a product, then GET /inventory/stock-transactions/{product}.
class StockTransactionsScreen extends StatefulWidget {
  const StockTransactionsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StockTransactionsScreen> createState() => _StockTransactionsScreenState();
}

class _StockTransactionsScreenState extends State<StockTransactionsScreen> {
  @override
  Widget build(BuildContext context) => SimpleListScreen(
        ctx: widget.ctx,
        title: 'Stock Transactions',
        path: '/inventory/product-stock',
        searchHint: 'Find the product…',
        titleOf: (r) => pick(r, ['product_name']),
        subtitleOf: (r) => '${pick(r, ['product_code'], '')} · stock ${Fmt.qty(r['total_qty'])} ${r['uom'] ?? ''}',
        onTap: (context, r) => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SimpleListScreen(
            ctx: widget.ctx,
            title: pick(r, ['product_code', 'product_name']),
            path: '/inventory/stock-transactions/${Uri.encodeComponent(pick(r, ['product_code', 'product_id', 'id']))}',
            searchHint: 'Search reference, party…',
            filters: const [FilterField(key: 'warehouse', label: 'Warehouse', options: {'All': 'All', ..._wh, 'Mumbai Transit': 'Mumbai Transit'})],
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
              return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: label.startsWith('-') ? AppColors.danger : AppColors.success)),
                if (bal != null) Text('Bal ${Fmt.qty(bal)}', style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
              ]);
            },
          ),
        )),
      );
}

// ============================================================================ HRMS
Widget assetsScreen(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Assets',
      path: '/hrms/assets',
      searchHint: 'Search asset code, name, serial…',
      filters: const [
        FilterField(key: 'assigned_status', label: 'Assignment', options: {'assigned': 'Assigned', 'unassigned': 'Unassigned'}),
        FilterField(key: 'status', label: 'Status', options: {'ACTIVE': 'Active', 'IN_REPAIR': 'In repair', 'RETIRED': 'Retired', 'LOST': 'Lost'}),
      ],
      titleOf: (r) => '${pick(r, ['asset_code'], '')} · ${pick(r, ['asset_name', 'name', 'category'])}',
      subtitleOf: (r) => [pick(r, ['assigned_to_name'], 'Not assigned'), pick(r, ['location_name', 'branch_name'], ''), if (r['expected_return_date'] != null) 'return ${Fmt.date(r['expected_return_date'])}']
          .where((e) => e.isNotEmpty)
          .join('  ·  '),
      trailingOf: (r) => StatusChip('${r['status'] ?? ''}'.toLowerCase()),
      detailPath: (r) => '/hrms/assets/${r['id']}',
    );

/// Payslips for a month (GET /hrms/payroll/payslips?payroll_month=YYYY-MM). Employees see their own.
class PayslipsScreen extends StatefulWidget {
  const PayslipsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<PayslipsScreen> createState() => _PayslipsScreenState();
}

class _PayslipsScreenState extends State<PayslipsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month - 1);

  String get _key => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => SimpleListScreen(
        key: ValueKey(_key),
        ctx: widget.ctx,
        title: 'Payslips $_key',
        path: '/hrms/payroll/payslips',
        query: {'payroll_month': _key},
        actions: [
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            onPressed: DateTime(_month.year, _month.month + 1).isAfter(DateTime.now()) ? null : () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
          ),
        ],
        titleOf: (r) => pick(r, ['employee_name', 'name', 'employee_code']),
        subtitleOf: (r) => [pick(r, ['employee_code'], ''), pick(r, ['department', 'designation'], ''), if (r['working_days'] != null) '${r['working_days']} working days'].where((e) => e.isNotEmpty).join('  ·  '),
        trailingOf: (r) => Text(Fmt.money(r['net_pay'] ?? r['net_salary'] ?? r['net_amount'], whole: true), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
        detailPath: (r) => '/hrms/payroll/payslips/${r['id'] ?? r['item_id']}',
      );
}

// ============================================================================ Admin
Widget usersAdmin(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Users',
      path: '/users',
      searchHint: 'Search name, username, email, phone…',
      filters: const [FilterField(key: 'status', label: 'Status', options: {'ACTIVE': 'Active', 'INACTIVE': 'Inactive', 'SUSPENDED': 'Suspended', 'LOCKED': 'Locked'})],
      titleOf: (r) => pick(r, ['display_name', 'full_name', 'username']),
      subtitleOf: (r) => [pick(r, ['username'], ''), pick(r, ['email'], ''), pick(r, ['phone'], '')].where((e) => e.isNotEmpty && e != '-').join('  ·  '),
      trailingOf: (r) => StatusChip('${r['status'] ?? ''}'.toLowerCase()),
      onTap: (context, r) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _UserAdmin(ctx: ctx, id: '${r['id']}'))),
    );

class _UserAdmin extends StatefulWidget {
  const _UserAdmin({required this.ctx, required this.id});
  final ErpContext ctx;
  final String id;
  @override
  State<_UserAdmin> createState() => _UserAdminState();
}

class _UserAdminState extends State<_UserAdmin> {
  Key _key = UniqueKey();
  ErpContext get ctx => widget.ctx;

  Future<void> _post(String action, {Object? body, String? ok}) async {
    try {
      final d = await ctx.api.post('/users/${widget.id}/$action', body: body ?? const {});
      if (!mounted) return;
      final temp = d is Map ? (d['temporary_password'] ?? d['new_password'] ?? d['password']) : null;
      if (temp != null) {
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('New password'),
            content: SelectableText('$temp\n\nShare it with the user; they can change it from Profile whenever they want.'),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
          ),
        );
      } else {
        showSnack(context, ok ?? 'Done.');
      }
      setState(() => _key = UniqueKey());
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _resetPassword() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reset password'),
        content: TextField(controller: c, decoration: const InputDecoration(labelText: 'New password (blank = generate one)')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reset'))],
      ),
    );
    final pwd = c.text.trim();
    c.dispose();
    if (ok != true) return;
    await _post('reset-password', body: {if (pwd.isNotEmpty) 'new_password': pwd, 'must_change_password': false}, ok: 'Password reset.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('User')),
        body: DetailLoader<Map<String, dynamic>>(
          key: _key,
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/users/${widget.id}') as Map),
          builder: (context, u, _) {
            final status = '${u['status'] ?? ''}'.toUpperCase();
            final canManage = ctx.isSuperAdmin || ctx.canAny(['user.update', 'user.manage']);
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              DetailSection(title: pick(u, ['display_name', 'full_name', 'username']), trailing: StatusChip(status.toLowerCase()), rows: [
                ('Username', Fmt.text(u['username'])),
                ('Email', Fmt.text(u['email'])),
                ('Phone', Fmt.text(u['phone'])),
                ('Employee code', Fmt.text(u['employee_code'])),
                ('Roles', u['roles'] is List ? (u['roles'] as List).map((r) => r is Map ? r['name'] : r).join(', ') : null),
                ('Last login', Fmt.dateTime(u['last_login_at'])),
                ('Failed logins', Fmt.text(u['failed_login_count'])),
              ]),
              if (canManage)
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(icon: const Icon(Icons.password), label: const Text('Reset password'), onPressed: _resetPassword),
                  if (status == 'LOCKED' || (u['locked_until'] != null)) OutlinedButton(onPressed: () => _post('unlock', ok: 'Unlocked.'), child: const Text('Unlock')),
                  if (status == 'SUSPENDED') OutlinedButton(onPressed: () => _post('unsuspend', ok: 'Unsuspended.'), child: const Text('Unsuspend')) else OutlinedButton(onPressed: () => _post('suspend', ok: 'Suspended.'), child: const Text('Suspend')),
                  if (status == 'INACTIVE') FilledButton.tonal(onPressed: () => _post('activate', ok: 'Activated.'), child: const Text('Activate')) else OutlinedButton(onPressed: () => _post('deactivate', ok: 'Deactivated.'), child: const Text('Deactivate')),
                  OutlinedButton(onPressed: () => _post('force-logout', ok: 'Signed out of all sessions.'), child: const Text('Sign out everywhere')),
                ]),
            ]);
          },
        ),
      );
}

Widget auditLog(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Audit Log',
      path: '/audit',
      searchHint: 'Search action, user, module…',
      titleOf: (r) => '${pick(r, ['action', 'event_type'], '')} · ${pick(r, ['resource_type', 'module', 'entity_type'], '')}',
      subtitleOf: (r) => '${pick(r, ['user_name', 'username', 'actor'], 'system')} · ${Fmt.dateTime(r['created_at'] ?? r['timestamp'])}',
      detailPath: (r) => '/audit/${r['id']}',
    );

/// Trash: soft-deleted records across modules with restore (POST /trash/restore). Permanent delete stays on the web.
class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Trash')),
        body: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async {
            final d = await widget.ctx.api.get('/trash');
            final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? []) : []);
            return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          },
          builder: (context, list, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: 'Trash is empty')),
            for (final t in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: RecordCard(
                  title: pick(t, ['name', 'title', 'display_name', 'label']),
                  trailing: StatusChip('neutral', label: pick(t, ['entity_type', 'module', 'type'], '')),
                  lines: [
                    if (t['details'] != null) MetaLine(Icons.info_outline, '${t['details']}'),
                    MetaLine(Icons.delete_outline, 'Deleted ${Fmt.dateTime(t['deleted_at'])}'),
                    if (t['purge_at'] != null) MetaLine(Icons.timer_outlined, 'Removed permanently on ${Fmt.date(t['purge_at'])}', color: AppColors.warning),
                  ],
                  footer: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore'),
                      onPressed: () async {
                        try {
                          await widget.ctx.api.post('/trash/restore', body: {
                            'items': [
                              {'entity_type': pick(t, ['entity_type', 'module', 'type'], ''), 'id': '${t['id']}'}
                            ]
                          });
                          if (mounted) setState(() => _key = UniqueKey());
                        } on ApiException catch (e) {
                          if (context.mounted) showSnack(context, e.message, error: true);
                        }
                      },
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

// ============================================================================ Yinglima operations
Widget ylLocalPurchases(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Local Purchase',
      path: '/purchases/local',
      searchHint: 'Search supplier, invoice, consignment…',
      titleOf: (r) => '${pick(r, ['purchase_number', 'purchase_no', 'invoice_no'], '')} · ${pick(r, ['supplier_name'])}',
      subtitleOf: (r) => [Fmt.date(r['purchase_date'] ?? r['invoice_date'] ?? r['created_at']), pick(r, ['organization_name', 'branch_name'], ''), pick(r, ['consignment_code'], '')]
          .where((e) => e.isNotEmpty && e != '-')
          .join('  ·  '),
      trailingOf: (r) => Text(Fmt.money(r['grand_total'] ?? r['total_amount'] ?? r['invoice_total'], currency: r['currency']), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.primary)),
      detailPath: (r) => '/purchases/local/${r['id']}',
    );

Widget ylStockMovements(ErpContext ctx) => SimpleListScreen(
      ctx: ctx,
      title: 'Stock Movement',
      path: '/stock/movements',
      searchHint: 'Search movement no, product, party…',
      filters: const [
        FilterField(key: 'movement_type', label: 'Type', options: {'inward': 'Inward', 'outward': 'Outward'}),
        FilterField(key: 'source_type', label: 'Source', options: {'local_purchase': 'Local purchase', 'sale_process': 'Sale process', 'direct': 'Direct'}),
      ],
      titleOf: (r) => '${pick(r, ['movement_number', 'movement_no'], '')} · ${Fmt.label(r['movement_type'])}',
      subtitleOf: (r) => [Fmt.date(r['movement_date'] ?? r['created_at']), pick(r, ['party_name', 'supplier_name', 'buyer_name'], ''), pick(r, ['warehouse_location'], '')]
          .where((e) => e.isNotEmpty && e != '-')
          .join('  ·  '),
      trailingOf: (r) => StatusChip('${r['status'] ?? ''}'.toLowerCase()),
      detailPath: (r) => '/stock/movements/${r['id']}',
    );
