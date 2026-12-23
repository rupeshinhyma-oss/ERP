import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/common.dart';
import '../../auth/state/session_state.dart';
import 'contact_form.dart';

/// Buyers and Suppliers share the same list / detail shape in Yinglima (buyers/, suppliers/ modules).
enum YlContactKind { buyer, supplier }

extension on YlContactKind {
  String get path => this == YlContactKind.buyer ? '/buyers' : '/suppliers';
  String get title => this == YlContactKind.buyer ? 'Buyers' : 'Suppliers';
  String get gradeKey => this == YlContactKind.buyer ? 'buyer_grade' : 'supplier_grade';
  String get typeKey => this == YlContactKind.buyer ? 'buyer_type' : 'supplier_type';
}

/// Country names for the id-only list rows (GET /masters/countries/lookup, no extra permission needed).
class _Countries {
  static Map<String, String>? _cache;
  static Future<Map<String, String>> load(ErpContext ctx) async {
    if (_cache != null) return _cache!;
    try {
      final d = await ctx.api.get('/masters/countries/lookup');
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      _cache = {for (final c in (list as List).whereType<Map>()) '${c['id']}': '${c['name'] ?? c['country_name'] ?? ''}'};
    } on ApiException {
      _cache = {};
    }
    return _cache!;
  }
}

/// Yinglima › Contact › Buyers / Suppliers — search, grade / status / potential / record filters,
/// full detail with contacts (call, WhatsApp; WeChat id shown for suppliers).
class YlContactsScreen extends StatefulWidget {
  const YlContactsScreen({super.key, required this.ctx, required this.kind});
  final ErpContext ctx;
  final YlContactKind kind;
  @override
  State<YlContactsScreen> createState() => _YlContactsScreenState();
}

class _YlContactsScreenState extends State<YlContactsScreen> {
  Map<String, String> _filters = {};
  Map<String, String> _countries = const {};
  Map<String, String> _states = const {};
  Map<String, String> _cities = const {};
  Map<String, String> _categories = const {};
  Map<String, String> _subCategories = const {};
  Map<String, String> _supplierTypes = const {'Manufacturer': 'Manufacturer', 'Trader': 'Trader', 'Importer': 'Importer'};
  int _tick = 0;

  bool get _inhymaSupplier => widget.ctx.target.key == 'inhyma' && widget.kind == YlContactKind.supplier;

  @override
  void initState() {
    super.initState();
    _Countries.load(widget.ctx).then((c) => mounted ? setState(() => _countries = c) : null);
    if (_inhymaSupplier) _loadInhymaFilters();
  }

  Future<void> _loadInhymaFilters() async {
    final res = await Future.wait([
      idNameLookup(widget.ctx, '/masters/states/lookup'),
      idNameLookup(widget.ctx, '/masters/cities/lookup'),
      idNameLookup(widget.ctx, '/masters/product-categories/lookup'),
      idNameLookup(widget.ctx, '/masters/product-sub-categories/lookup'),
      idNameLookup(widget.ctx, '/masters/supplier-types/lookup'),
    ]);
    if (!mounted) return;
    Map<String, String> byId(List<Map<String, dynamic>> rows) => {for (final r in rows) '${r['id']}': '${r['name'] ?? ''}'};
    final types = {for (final r in res[4]) if ('${r['name'] ?? ''}'.isNotEmpty) '${r['name']}': '${r['name']}'};
    setState(() {
      _states = byId(res[0]);
      _cities = byId(res[1]);
      _categories = byId(res[2]);
      _subCategories = byId(res[3]);
      if (types.isNotEmpty) _supplierTypes = types;
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    return Scaffold(
      appBar: AppBar(
        title: Text(k.title),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                if (_inhymaSupplier && _categories.isNotEmpty) FilterField(key: 'category_id', label: 'Product category', options: _categories),
                if (_inhymaSupplier && _subCategories.isNotEmpty) FilterField(key: 'sub_category_id', label: 'Product sub-category', options: _subCategories),
                if (_inhymaSupplier) FilterField(key: 'supplier_type', label: 'Supplier type', options: _supplierTypes),
                FilterField(key: k.gradeKey, label: 'Grade', options: const {'A': 'A', 'B': 'B', 'C': 'C'}),
                if (_inhymaSupplier && _states.isNotEmpty) FilterField(key: 'state_id', label: 'State', options: _states),
                if (_inhymaSupplier && _cities.isNotEmpty) FilterField(key: 'city_id', label: 'City', options: _cities),
                const FilterField(key: 'current_status', label: 'Current status', options: {'new': 'New', 'existing': 'Existing'}),
                const FilterField(key: 'potential', label: 'Potential', options: {'yes': 'Yes', 'no': 'No'}),
                const FilterField(key: 'is_active', label: 'Record', options: {'true': 'Active', 'false': 'Deactivated'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: widget.ctx.isSuperAdmin || widget.ctx.canAny(['${k == YlContactKind.buyer ? 'buyer' : 'supplier'}.create', '${k == YlContactKind.buyer ? 'buyer' : 'supplier'}.manage'])
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: Text(k == YlContactKind.buyer ? 'New buyer' : 'New supplier'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ContactFormScreen(ctx: widget.ctx, path: k.path, supplier: k == YlContactKind.supplier)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters|$_tick',
        searchHint: 'Search ${k.title.toLowerCase()}…',
        liveEntities: {k == YlContactKind.buyer ? 'buyer' : 'supplier'},
        emptyTitle: 'No ${k.title.toLowerCase()} found',
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(k.path, parse: (m) => m, page: page, pageSize: 25, query: {'search': search, ..._filters}, cancel: cancel),
        itemBuilder: (context, c) => RecordCard(
          title: Fmt.text(c['company_name']),
          trailing: c[k.gradeKey] == null ? null : StatusChip('grade', label: 'Grade ${c[k.gradeKey]}'),
          lines: [
            MetaLine(Icons.public, [_countries['${c['country_id']}'], Fmt.label(c[k.typeKey])].where((e) => e != null && e.isNotEmpty && e != '-').join('  ·  ')),
            if (k == YlContactKind.supplier && (c['brand_description'] ?? '').toString().isNotEmpty) MetaLine(Icons.sell_outlined, '${c['brand_description']}'),
            if (c['created_by_name'] != null) MetaLine(Icons.person_outline, 'Added by ${c['created_by_name']}'),
          ],
          footer: Wrap(spacing: 6, children: [
            if (c['current_status'] != null) StatusChip(c['current_status']),
            if (c['potential'] != null) StatusChip(c['potential'] == 'yes' ? 'active' : 'inactive', label: 'Potential: ${Fmt.label(c['potential'])}'),
            if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
          ]),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _YlContactDetail(ctx: widget.ctx, kind: k, id: '${c['id']}', name: '${c['company_name']}', countries: _countries))),
        ),
      ),
    );
  }
}

class _YlContactDetail extends StatelessWidget {
  const _YlContactDetail({required this.ctx, required this.kind, required this.id, required this.name, required this.countries});
  final ErpContext ctx;
  final YlContactKind kind;
  final String id;
  final String name;
  final Map<String, String> countries;

  String _list(dynamic v) => v is List ? v.where((e) => e != null && '$e'.isNotEmpty).join(', ') : Fmt.text(v);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('${kind.path}/$id') as Map),
          builder: (context, c, reload) {
            final what = kind == YlContactKind.buyer ? 'buyer' : 'supplier';
            final canEdit = ctx.isSuperAdmin || ctx.canAny(['$what.update', '$what.manage']);
            final canDelete = ctx.isSuperAdmin || ctx.canAny(['$what.delete', '$what.manage']);
            final contacts = (c['contacts'] is List ? c['contacts'] as List : const []).whereType<Map>().toList();
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(Fmt.text(c['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, children: [
                      if (c[kind.gradeKey] != null) StatusChip('grade', label: 'Grade ${c[kind.gradeKey]}'),
                      if (c['current_status'] != null) StatusChip(c['current_status']),
                      if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
                    ]),
                    const Divider(height: 22),
                    Text([c['contact_salutation'], c['contact_full_name']].where((e) => e != null && '$e'.isNotEmpty).join(' '), style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (c['contact_designation'] != null) Text('${c['contact_designation']}'),
                    PhoneActions(phone: c['contact_calling_number'], label: 'Calling'),
                    if (c['contact_whatsapp_number'] != null && c['contact_whatsapp_number'] != c['contact_calling_number']) PhoneActions(phone: c['contact_whatsapp_number'], label: 'WhatsApp'),
                    if (c['contact_wechat_number'] != null) Text('WeChat: ${c['contact_wechat_number']}', style: const TextStyle(color: AppColors.slate600)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              if (canEdit || canDelete)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (canEdit)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed: () async {
                          final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ContactFormScreen(ctx: ctx, path: kind.path, supplier: kind == YlContactKind.supplier, existing: c)));
                          if (ok == true) await reload();
                        },
                      ),
                    if (canEdit)
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            await ctx.api.post('${kind.path}/$id/${c['is_active'] == false ? 'activate' : 'deactivate'}', body: const {});
                            await reload();
                          } on ApiException catch (e) {
                            if (context.mounted) showSnack(context, e.message, error: true);
                          }
                        },
                        child: Text(c['is_active'] == false ? 'Activate' : 'Deactivate'),
                      ),
                    if (canDelete)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                        label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                        onPressed: () async {
                          try {
                            await ctx.api.delete('${kind.path}/$id');
                            if (context.mounted) Navigator.of(context).pop();
                          } on ApiException catch (e) {
                            if (context.mounted) showSnack(context, e.message, error: true);
                          }
                        },
                      ),
                  ]),
                ),
              DetailSection(title: 'Company', rows: [
                ('Type', Fmt.label(c[kind.typeKey])),
                ('Country', countries['${c['country_id']}']),
                ('City', Fmt.text(c['city'])),
                ('Address', Fmt.text(c['address'])),
                ('Tax ID', Fmt.text(c['tax_id_number'])),
                ('Website', Fmt.text(c['website'] ?? c['primary_website'])),
                ('Emails', _list(c['emails'])),
                ('Brands', Fmt.text(c['brand_description'])),
              ]),
              DetailSection(title: 'Business', rows: [
                ('Product range', Fmt.text(c['product_range'] ?? c['secondary_products_description'])),
                ('Currently buying from', Fmt.text(c['currently_buying_from'])),
                ('Potential', Fmt.label(c['potential'])),
                ('Reason', Fmt.text(c['potential_reason'])),
                ('Visited factory/office', Fmt.label('${c['visited_factory_office'] ?? ''}')),
                ('Visit remarks', Fmt.text(c['visit_remarks'])),
                ('Remarks', Fmt.text(c['overall_remarks'])),
                ('Updated', Fmt.dateTime(c['updated_at'])),
              ]),
              if (contacts.isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Other contacts', style: TextStyle(fontWeight: FontWeight.w700)),
                      for (final p in contacts) ...[
                        const Divider(height: 18),
                        Text([p['salutation'], p['person_name'] ?? p['full_name']].where((e) => e != null && '$e'.isNotEmpty).join(' '), style: const TextStyle(fontWeight: FontWeight.w600)),
                        if (p['designation'] != null) Text('${p['designation']}'),
                        PhoneActions(phone: p['calling_number']),
                        if (p['wechat_number'] != null) Text('WeChat: ${p['wechat_number']}', style: const TextStyle(color: AppColors.slate600)),
                      ],
                    ]),
                  ),
                ),
            ]);
          },
        ),
      );
}
