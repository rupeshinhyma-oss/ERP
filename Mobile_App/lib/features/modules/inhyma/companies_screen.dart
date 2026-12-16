import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/widgets/common.dart';
import '../../auth/state/session_state.dart';
import 'forms/company_form.dart';

/// Inhyma › Contact › Companies — list with search & filters, read-only detail with tap-to-call.
/// Endpoints: GET /companies (standard list: page, page_size, search, exact filters), GET /companies/{id}.
class CompaniesScreen extends StatefulWidget {
  const CompaniesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CompaniesScreen> createState() => _CompaniesScreenState();
}

class _CompaniesScreenState extends State<CompaniesScreen> {
  Map<String, String> _filters = {};
  int _tick = 0;

  bool get _canCreate => widget.ctx.isSuperAdmin || widget.ctx.canAny(['company.create', 'company.manage']);

  static const _fields = [
    FilterField(key: 'company_grade', label: 'Grade', options: {'A': 'A', 'B': 'B', 'C': 'C'}),
    FilterField(key: 'current_status', label: 'Current status', options: {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'}),
    FilterField(key: 'potential', label: 'Potential', options: {'yes': 'Yes', 'no': 'No'}),
    FilterField(key: 'is_active', label: 'Record', options: {'true': 'Active', 'false': 'Deactivated'}),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Companies'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, fields: _fields, current: _filters);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('New company'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '${Object.hashAll(_filters.entries.map((e) => '${e.key}=${e.value}'))}|$_tick',
        searchHint: 'Search company, contact, phone…',
        liveEntities: const {'company', 'companies'},
        emptyTitle: 'No companies found',
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/companies',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {'search': search, ..._filters},
          cancel: cancel,
        ),
        itemBuilder: (context, c) => RecordCard(
          title: Fmt.text(c['company_name']),
          trailing: c['company_grade'] == null ? null : StatusChip('grade', label: 'Grade ${c['company_grade']}'),
          lines: [
            if ((c['contact_full_name'] ?? '').toString().isNotEmpty)
              MetaLine(Icons.person_outline, [c['contact_salutation'], c['contact_full_name'], if (c['contact_designation'] != null) '(${c['contact_designation']})'].where((e) => e != null && '$e'.isNotEmpty).join(' ')),
            if ((c['contact_calling_number'] ?? '').toString().isNotEmpty) MetaLine(Icons.call_outlined, '${c['contact_calling_number']}'),
            if ([c['area'], c['district'], c['pincode']].any((e) => e != null && '$e'.isNotEmpty))
              MetaLine(Icons.location_on_outlined, [c['area'], c['district'], c['pincode']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
          ],
          footer: Wrap(spacing: 6, runSpacing: 4, children: [
            if (c['current_status'] != null) StatusChip(c['current_status']),
            if (c['potential'] != null) StatusChip(c['potential'] == 'yes' ? 'active' : 'inactive', label: 'Potential: ${Fmt.label(c['potential'])}'),
            if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
          ]),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompanyDetailScreen(ctx: widget.ctx, id: '${c['id']}', name: '${c['company_name']}'))),
        ),
      ),
    );
  }
}

class CompanyDetailScreen extends StatelessWidget {
  const CompanyDetailScreen({super.key, required this.ctx, required this.id, required this.name});
  final ErpContext ctx;
  final String id;
  final String name;

  String _list(dynamic v) => v is List ? v.where((e) => e != null && '$e'.isNotEmpty).join(', ') : Fmt.text(v);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
      body: DetailLoader<Map<String, dynamic>>(
        load: () async => Map<String, dynamic>.from(await ctx.api.get('/companies/$id') as Map),
        builder: (context, c, reload) {
          final canEdit = ctx.isSuperAdmin || ctx.canAny(['company.update', 'company.manage']);
          final contacts = (c['contacts'] is List ? c['contacts'] as List : const []).whereType<Map>().toList();
          return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Fmt.text(c['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if (c['company_grade'] != null) StatusChip('grade', label: 'Grade ${c['company_grade']}'),
                    if (c['current_status'] != null) StatusChip(c['current_status']),
                    if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
                  ]),
                  const Divider(height: 24),
                  Text(
                    [c['contact_salutation'], c['contact_full_name']].where((e) => e != null && '$e'.isNotEmpty).join(' '),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (c['contact_designation'] != null) Text('${c['contact_designation']}'),
                  PhoneActions(phone: c['contact_calling_number'], label: 'Calling'),
                  if (c['contact_whatsapp_number'] != null && c['contact_whatsapp_number'] != c['contact_calling_number'])
                    PhoneActions(phone: c['contact_whatsapp_number'], label: 'WhatsApp'),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            if (canEdit)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                    onPressed: () async {
                      final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: ctx, existing: c)));
                      if (ok == true) await reload();
                    },
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      try {
                        await ctx.api.post('/companies/$id/${c['is_active'] == false ? 'activate' : 'deactivate'}', body: const {});
                        await reload();
                      } on ApiException catch (e) {
                        if (context.mounted) showSnack(context, e.message, error: true);
                      }
                    },
                    child: Text(c['is_active'] == false ? 'Activate' : 'Deactivate'),
                  ),
                ]),
              ),
            DetailSection(title: 'Company', rows: [
              ('Type', Fmt.label(c['company_type'])),
              ('Category', Fmt.text(c['company_category'])),
              ('Business category', Fmt.text(c['business_category'])),
              ('Sector', Fmt.text(c['sector'])),
              ('Brand', Fmt.text(c['brand_description'])),
              ('GST / Tax ID', Fmt.text(c['tax_id_number'])),
              ('GST registered', Fmt.date(c['gst_registration_date'])),
              ('Age of company', Fmt.text(c['age_of_company'])),
              ('Monthly turnover', Fmt.text(c['monthly_turnover'])),
              ('Emails', _list(c['emails'])),
              ('Website', Fmt.text(c['primary_website'])),
            ]),
            DetailSection(title: 'Address', rows: [
              ('Address', Fmt.text(c['address'])),
              ('Area', Fmt.text(c['area'])),
              ('Town', Fmt.text(c['town'])),
              ('District', Fmt.text(c['district'])),
              ('Pincode', Fmt.text(c['pincode'])),
            ]),
            DetailSection(title: 'Business', rows: [
              ('Manufactures / supplies', Fmt.text(c['product_manufacture_or_supply'])),
              ('Machines bought from', Fmt.text(c['machines_buying_from'])),
              ('Spares bought from', Fmt.text(c['spares_buying_from'])),
              ('Products interested', _list(c['products_interested'])),
            ]),
            DetailSection(title: 'Potential', rows: [
              ('Potential', Fmt.label(c['potential'])),
              ('Reason', Fmt.text(c['potential_reason'])),
              ('Business / month', Fmt.text(c['potential_business_per_month'])),
              ('Direct import (China)', Fmt.label('${c['direct_import_from_china'] ?? ''}')),
              ('Import volume / month', Fmt.text(c['monthly_import_volume'])),
              ('Products for import', Fmt.text(c['products_needed_for_imports'])),
            ]),
            DetailSection(title: 'Visit & remarks', rows: [
              ('Visited factory/office', Fmt.label('${c['visited_factory_office'] ?? ''}')),
              ('Visit remarks', Fmt.text(c['visit_remarks'])),
              ('Overall remarks', Fmt.text(c['overall_remarks'])),
              ('Created', Fmt.dateTime(c['created_at'])),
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
                      Text([p['salutation'], p['person_name']].where((e) => e != null && '$e'.isNotEmpty).join(' '), style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (p['designation'] != null) Text('${p['designation']}'),
                      if (p['email'] != null) Text('${p['email']}', style: const TextStyle(color: AppColors.slate500)),
                      PhoneActions(phone: p['calling_number']),
                      if (p['whatsapp_number'] != null && p['whatsapp_number'] != p['calling_number']) PhoneActions(phone: p['whatsapp_number'], label: 'WhatsApp'),
                    ],
                  ]),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
