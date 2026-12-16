import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'forms/company_form.dart';

/// Inhyma › Contact › Companies — search, full demographic/business filters, date range,
/// GST number on cards, two-step create/edit, sub-contacts CRUD, activate/deactivate & delete.
class CompaniesScreen extends StatefulWidget {
  const CompaniesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CompaniesScreen> createState() => _CompaniesScreenState();
}

class _CompaniesScreenState extends State<CompaniesScreen> {
  Map<String, String> _filters = {};
  DateFilter _dates = DateFilter.empty;
  int _tick = 0;

  Map<String, String> _states = const {};
  Map<String, String> _districts = const {};
  Map<String, String> _cities = const {};
  Map<String, String> _salesPersons = const {};
  Map<String, String> _categories = const {'Traditional': 'Traditional', 'Non Traditional': 'Non Traditional', 'Corporate': 'Corporate', 'SME': 'SME'};
  Map<String, String> _sectors = const {'Dairy': 'Dairy', 'Beverage': 'Beverage', 'Confectionery': 'Confectionery', 'Pharma': 'Pharma', 'Cosmetics': 'Cosmetics'};

  bool get _canCreate => widget.ctx.isSuperAdmin || widget.ctx.canAny(['company.create', 'company.manage']);

  @override
  void initState() {
    super.initState();
    _loadFilterLookups();
  }

  Future<void> _loadFilterLookups() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/districts/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
      fetchLookup(widget.ctx, '/companies/sales-persons'),
      fetchLookup(widget.ctx, '/masters/company-categories/lookup'),
      fetchLookup(widget.ctx, '/masters/company-sectors/lookup'),
    ]);
    if (!mounted) return;
    Map<String, String> byId(List<Map<String, dynamic>> rows) => {
          for (final r in rows)
            if (r['id'] != null) '${r['id']}': '${r['name'] ?? r['display_name'] ?? r['full_name'] ?? r['username'] ?? ''}',
        };
    Map<String, String> byName(List<Map<String, dynamic>> rows) => {
          for (final r in rows)
            if ((r['name'] ?? '').toString().isNotEmpty) '${r['name']}': '${r['name']}',
        };
    setState(() {
      _states = byId(res[0]);
      _districts = byId(res[1]);
      _cities = byId(res[2]);
      _salesPersons = byId(res[3]);
      final cats = byName(res[4]);
      if (cats.isNotEmpty) _categories = cats;
      final secs = byName(res[5]);
      if (secs.isNotEmpty) _sectors = secs;
    });
  }

  List<FilterField> get _filterFields => [
        const FilterField(key: 'company_type', label: 'Business type', options: {'B2B': 'B2B', 'B2C': 'B2C'}),
        if (_states.isNotEmpty) FilterField(key: 'state_id', label: 'State', options: _states),
        if (_districts.isNotEmpty) FilterField(key: 'district_id', label: 'District', options: _districts),
        if (_cities.isNotEmpty) FilterField(key: 'city_id', label: 'City', options: _cities),
        const FilterField(key: 'current_status', label: 'Current status', options: {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'}),
        FilterField(key: 'company_category', label: 'Category', options: _categories),
        const FilterField(key: 'company_grade', label: 'Grade', options: {'A': 'A', 'B': 'B', 'C': 'C'}),
        const FilterField(key: 'potential', label: 'Potential', options: {'yes': 'Yes', 'no': 'No'}),
        const FilterField(
          key: 'potential_business_per_month',
          label: 'Potential business / mo',
          options: {'0-2 L': '0-2 L', '2-5 L': '2-5 L', '5-10 L': '5-10 L', '10-20 L': '10-20 L', 'Above 20 lakhs': 'Above 20 lakhs'},
        ),
        const FilterField(
          key: 'monthly_turnover',
          label: 'Monthly turnover',
          options: {'0-25 L': '0-25 L', '25-50 L': '25-50 L', '50-100 L': '50-100 L', '100-200 L': '100-200 L', 'Above 200 lakhs': 'Above 200 lakhs'},
        ),
        FilterField(key: 'sector', label: 'Sector (B2C)', options: _sectors),
        const FilterField(key: 'business_category', label: 'Business category', options: {'Manufacturer': 'Manufacturer', 'Trader': 'Trader'}),
        const FilterField(key: 'direct_import_from_china', label: 'Direct import (China)', options: {'Yes': 'Yes', 'No': 'No'}),
        const FilterField(key: 'monthly_import_volume', label: 'Import volume', options: {'10-25L': '10-25L', '25-50L': '25-50L', 'Above 50L': 'Above 50L'}),
        if (_salesPersons.isNotEmpty) FilterField(key: 'sales_person_id', label: 'Sales person', options: _salesPersons),
        const FilterField(key: 'is_active', label: 'Record', options: {'true': 'Active', 'false': 'Deactivated'}),
      ];

  Map<String, dynamic> get _dateQuery {
    final range = _dates.resolve(DateTime.now());
    if (range == null) return const {};
    return {
      'created_after': '${Fmt.apiDate(range.start)}T00:00:00',
      'created_before': '${Fmt.apiDate(range.end)}T23:59:59',
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Companies'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, fields: _filterFields, current: _filters);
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
                final saved = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (saved != null && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '${Object.hashAll(_filters.entries.map((e) => '${e.key}=${e.value}'))}|${_dates.toQuery()}|$_tick',
        searchHint: 'Search company, GST, contact, phone…',
        liveEntities: const {'company', 'companies'},
        emptyTitle: 'No companies found',
        header: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
        ),
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/companies',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {'search': search, ..._filters, ..._dateQuery},
          cancel: cancel,
        ),
        itemBuilder: (context, c) => RecordCard(
          title: Fmt.text(c['company_name']),
          trailing: c['company_grade'] == null ? null : StatusChip('grade', label: 'Grade ${c['company_grade']}'),
          lines: [
            if ((c['tax_id_number'] ?? '').toString().isNotEmpty) MetaLine(Icons.receipt_long_outlined, 'GST ${c['tax_id_number']}'),
            if ((c['contact_full_name'] ?? '').toString().isNotEmpty)
              MetaLine(Icons.person_outline, [c['contact_salutation'], c['contact_full_name'], if (c['contact_designation'] != null) '(${c['contact_designation']})'].where((e) => e != null && '$e'.isNotEmpty).join(' ')),
            if ((c['contact_calling_number'] ?? '').toString().isNotEmpty) MetaLine(Icons.call_outlined, '${c['contact_calling_number']}'),
            if ([c['area'], c['town'], c['district'], c['pincode']].any((e) => e != null && '$e'.isNotEmpty))
              MetaLine(Icons.location_on_outlined, [c['area'], c['town'], c['district'], c['pincode']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
          ],
          footer: Wrap(spacing: 6, runSpacing: 4, children: [
            if (c['company_type'] != null) StatusChip('neutral', label: '${c['company_type']}'),
            if (c['current_status'] != null) StatusChip(c['current_status']),
            if (c['potential'] != null) StatusChip(c['potential'] == 'yes' ? 'active' : 'inactive', label: 'Potential: ${Fmt.label(c['potential'])}'),
            if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
          ]),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CompanyDetailScreen(ctx: widget.ctx, id: '${c['id']}', name: '${c['company_name']}')));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class CompanyDetailScreen extends StatefulWidget {
  const CompanyDetailScreen({super.key, required this.ctx, required this.id, required this.name});
  final ErpContext ctx;
  final String id;
  final String name;
  @override
  State<CompanyDetailScreen> createState() => _CompanyDetailScreenState();
}

class _CompanyDetailScreenState extends State<CompanyDetailScreen> {
  bool _changed = false;

  String _list(dynamic v) => v is List ? v.where((e) => e != null && '$e'.isNotEmpty).join(', ') : Fmt.text(v);

  Future<void> _openContactForm(BuildContext context, Future<void> Function() reload, {Map<String, dynamic>? existing}) async {
    final sal = TextEditingController(text: existing?['salutation']?.toString());
    final name = TextEditingController(text: existing?['person_name']?.toString());
    final desig = TextEditingController(text: existing?['designation']?.toString());
    final calling = TextEditingController(text: existing?['calling_number']?.toString());
    final whatsapp = TextEditingController(text: existing?['whatsapp_number']?.toString());
    final email = TextEditingController(text: existing?['email']?.toString());
    var birth = Fmt.parseDate(existing?['birth_date']);
    var anniv = Fmt.parseDate(existing?['anniversary_date']);
    var isPrimary = existing?['is_primary'] == true;

    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, setS) => FormPage(
          title: existing == null ? 'Add contact' : 'Edit contact',
          onSave: () async {
            final body = {
              'salutation': FormKit.v(sal),
              'person_name': name.text.trim(),
              'designation': FormKit.v(desig),
              'calling_number': FormKit.v(calling),
              'whatsapp_number': FormKit.v(whatsapp),
              'email': FormKit.v(email),
              if (birth != null) 'birth_date': '${birth!.day.toString().padLeft(2, '0')}-${birth!.month.toString().padLeft(2, '0')}-${birth!.year}',
              if (anniv != null) 'anniversary_date': '${anniv!.day.toString().padLeft(2, '0')}-${anniv!.month.toString().padLeft(2, '0')}-${anniv!.year}',
              'is_primary': isPrimary,
            }..removeWhere((_, v) => v == null);
            if (existing == null) {
              await widget.ctx.api.post('/companies/${widget.id}/contacts', body: body);
            } else {
              await widget.ctx.api.patch('/companies/${widget.id}/contacts/${existing['id']}', body: body);
            }
          },
          children: [
            FormKit.text(sal, 'Salutation (Mr. / Ms.)'),
            FormKit.text(name, 'Person name', required: true),
            FormKit.text(desig, 'Designation'),
            FormKit.text(calling, 'Calling number', keyboard: TextInputType.phone),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone)),
              TextButton(onPressed: () => setS(() => whatsapp.text = calling.text), child: const Text('Same')),
            ]),
            FormKit.text(email, 'Email', keyboard: TextInputType.emailAddress),
            FormKit.date(c, 'Birth date', birth, (d) => setS(() => birth = d), first: DateTime(1940), last: DateTime.now()),
            FormKit.date(c, 'Anniversary date', anniv, (d) => setS(() => anniv = d), first: DateTime(1950), last: DateTime.now()),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Primary contact'), value: isPrimary, onChanged: (v) => setS(() => isPrimary = v)),
          ],
        ),
      ),
    ));
    for (final ctrl in [sal, name, desig, calling, whatsapp, email]) {
      ctrl.dispose();
    }
    if (ok == true) {
      _changed = true;
      await reload();
    }
  }

  Future<void> _deleteContact(BuildContext context, Map p, Future<void> Function() reload) async {
    try {
      await widget.ctx.api.delete('/companies/${widget.id}/contacts/${p['id']}');
      _changed = true;
      await reload();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _deleteCompany(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete company?'),
        content: const Text('Only new/non-potential companies can be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.delete('/companies/${widget.id}');
      _changed = true;
      if (context.mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final canEdit = ctx.isSuperAdmin || ctx.canAny(['company.update', 'company.manage']);
    final canDelete = ctx.isSuperAdmin || ctx.canAny(['company.delete', 'company.manage']);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.name, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/companies/${widget.id}') as Map),
          builder: (context, c, reload) {
            final contacts = (c['contacts'] is List ? c['contacts'] as List : const []).whereType<Map>().toList();
            final social = (c['social_media'] is List ? c['social_media'] as List : const []).whereType<Map>().toList();
            return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(Fmt.text(c['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      if (c['company_type'] != null) StatusChip('neutral', label: '${c['company_type']}'),
                      if (c['company_grade'] != null) StatusChip('grade', label: 'Grade ${c['company_grade']}'),
                      if (c['current_status'] != null) StatusChip(c['current_status']),
                      if (c['potential'] != null) StatusChip(c['potential'] == 'yes' ? 'active' : 'inactive', label: 'Potential: ${Fmt.label(c['potential'])}'),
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
              if (canEdit || canDelete)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (canEdit)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed: () async {
                          final res = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: ctx, existing: c)));
                          if (res != null) {
                            _changed = true;
                            await reload();
                          }
                        },
                      ),
                    if (canEdit)
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            await ctx.api.post('/companies/${widget.id}/${c['is_active'] == false ? 'activate' : 'deactivate'}', body: const {});
                            _changed = true;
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
                        onPressed: () => _deleteCompany(context),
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
                ('Secondary web', Fmt.text(c['secondary_website'])),
              ]),
              DetailSection(title: 'Address', rows: [
                ('Address', Fmt.text(c['address'])),
                ('Area', Fmt.text(c['area'])),
                ('Town / City', Fmt.text(c['town'])),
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
              if (social.isNotEmpty)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Column(children: [
                    const ListTile(title: Text('Social & web links', style: TextStyle(fontWeight: FontWeight.w700))),
                    for (final s in social)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.open_in_new, size: 18),
                        title: Text('${s['platform'] ?? s['name'] ?? 'Link'}'),
                        subtitle: Text('${s['url'] ?? s['link'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () {
                          final uri = Uri.tryParse(normalizeWebsite('${s['url'] ?? s['link'] ?? ''}') ?? '');
                          if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
                        },
                      ),
                  ]),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Expanded(child: Text('Contacts', style: TextStyle(fontWeight: FontWeight.w700))),
                      if (canEdit)
                        TextButton.icon(icon: const Icon(Icons.person_add_alt, size: 18), label: const Text('Add'), onPressed: () => _openContactForm(context, reload)),
                    ]),
                    if (contacts.isEmpty) const Text('No additional contacts yet.', style: TextStyle(color: AppColors.slate500)),
                    for (final p in contacts) ...[
                      const Divider(height: 18),
                      Row(children: [
                        Expanded(
                          child: Text(
                            [p['salutation'], p['person_name'], if (p['is_primary'] == true) '(Primary)'].where((e) => e != null && '$e'.isNotEmpty).join(' '),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (canEdit)
                          IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openContactForm(context, reload, existing: Map<String, dynamic>.from(p))),
                        if (canEdit)
                          IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger), onPressed: () => _deleteContact(context, p, reload)),
                      ]),
                      if (p['designation'] != null) Text('${p['designation']}'),
                      if (p['email'] != null) Text('${p['email']}', style: const TextStyle(color: AppColors.slate500)),
                      if (p['age'] != null) Text('Age ${p['age']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                      PhoneActions(phone: p['calling_number']),
                      if (p['whatsapp_number'] != null && p['whatsapp_number'] != p['calling_number']) PhoneActions(phone: p['whatsapp_number'], label: 'WhatsApp'),
                    ],
                  ]),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
