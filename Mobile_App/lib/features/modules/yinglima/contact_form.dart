import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../auth/state/session_state.dart';

/// id/name lookup lists (`GET /masters/<x>/lookup`): countries, states, cities.
Future<List<Map<String, dynamic>>> idNameLookup(ErpContext ctx, String path) => fetchLookup(ctx, path);

Future<Map<String, dynamic>?> pickFromList(BuildContext context, String title, List<Map<String, dynamic>> rows) =>
    showSearchPicker(context, title: title, rows: rows);

/// Create or edit a buyer / supplier (POST or PATCH /buyers | /suppliers) — shared by Yinglima
/// buyers & suppliers and Inhyma purchase suppliers (which adds mandatory GST, calling no,
/// dependent state/city, supplier type, and product categories/sub-categories).
class ContactFormScreen extends StatefulWidget {
  const ContactFormScreen({super.key, required this.ctx, required this.path, required this.supplier, this.existing});
  final ErpContext ctx;
  final String path;
  final bool supplier;
  final Map<String, dynamic>? existing;
  @override
  State<ContactFormScreen> createState() => _ContactFormScreenState();
}

class _ContactFormScreenState extends State<ContactFormScreen> {
  bool get _inhymaSupplier => widget.ctx.target.key == 'inhyma' && widget.supplier;
  late final Map<String, dynamic> e = widget.existing ?? const {};
  late final name = TextEditingController(text: e['company_name']?.toString());
  late final salutation = TextEditingController(text: e['contact_salutation']?.toString());
  late final contact = TextEditingController(text: e['contact_full_name']?.toString());
  late final designation = TextEditingController(text: e['contact_designation']?.toString());
  late final calling = TextEditingController(text: e['contact_calling_number']?.toString());
  late final whatsapp = TextEditingController(text: e['contact_whatsapp_number']?.toString());
  late final wechat = TextEditingController(text: e['contact_wechat_number']?.toString());
  late final emails = TextEditingController(text: e['emails'] is List ? (e['emails'] as List).join(', ') : '');
  late final address = TextEditingController(text: e['address']?.toString());
  late final website = TextEditingController(text: (e['website'] ?? e['primary_website'])?.toString());
  late final taxId = TextEditingController(text: (e['tax_id_number'] ?? '').toString().toUpperCase());
  late final brands = TextEditingController(text: e['brand_description']?.toString());
  late final potentialReason = TextEditingController(text: e['potential_reason']?.toString());
  late final remarks = TextEditingController(text: e['overall_remarks']?.toString());
  late String? supplierType = e['supplier_type']?.toString();
  late String? grade = (widget.supplier ? e['supplier_grade'] : e['buyer_grade'])?.toString();
  late String? status = e['current_status']?.toString();
  late String? potential = e['potential']?.toString();
  late Map<String, dynamic>? country = e['country_id'] == null ? null : {'id': e['country_id'], 'name': 'Saved country'};
  late Map<String, dynamic>? state = e['state_id'] == null ? null : {'id': e['state_id'], 'name': 'Saved state'};
  late Map<String, dynamic>? city = e['city_id'] == null ? null : {'id': e['city_id'], 'name': 'Saved city'};
  late Set<String> categoryIds = {for (final id in (e['category_ids'] as List? ?? const [])) '$id'};
  late Set<String> subCategoryIds = {for (final id in (e['sub_category_ids'] as List? ?? const [])) '$id'};

  List<Map<String, dynamic>> _states = const [];
  List<Map<String, dynamic>> _cities = const [];
  List<Map<String, dynamic>> _categories = const [];
  List<Map<String, dynamic>> _subCategories = const [];
  List<String> _supplierTypes = const ['Manufacturer', 'Trader', 'Importer'];

  @override
  void initState() {
    super.initState();
    _initLookups();
  }

  Future<void> _initLookups() async {
    Future<void> resolve(String path, String key, void Function(Map<String, dynamic>) set) async {
      if (e[key] == null) return;
      final rows = await idNameLookup(widget.ctx, path);
      final hit = rows.where((r) => '${r['id']}' == '${e[key]}').toList();
      if (hit.isNotEmpty && mounted) setState(() => set(hit.first));
    }

    await Future.wait([
      resolve('/masters/countries/lookup', 'country_id', (r) => country = r),
      resolve('/masters/states/lookup', 'state_id', (r) => state = r),
      resolve('/masters/cities/lookup', 'city_id', (r) => city = r),
    ]);
    if (_inhymaSupplier) {
      final res = await Future.wait([
        idNameLookup(widget.ctx, '/masters/states/lookup'),
        idNameLookup(widget.ctx, '/masters/cities/lookup'),
        idNameLookup(widget.ctx, '/masters/product-categories/lookup'),
        idNameLookup(widget.ctx, '/masters/product-sub-categories/lookup'),
        idNameLookup(widget.ctx, '/masters/supplier-types/lookup'),
      ]);
      if (!mounted) return;
      final types = res[4].map((t) => '${t['name'] ?? ''}').where((s) => s.isNotEmpty).toList();
      setState(() {
        _states = res[0];
        _cities = res[1];
        _categories = res[2];
        _subCategories = res[3];
        if (types.isNotEmpty) _supplierTypes = types;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [name, salutation, contact, designation, calling, whatsapp, wechat, emails, address, website, taxId, brands, potentialReason, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _picker(String label, Map<String, dynamic>? value, Future<List<Map<String, dynamic>>> Function() loadRows, ValueChanged<Map<String, dynamic>> onPick,
          {bool required = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.place_outlined),
          label: Text(value == null ? '$label${required ? ' *' : ''}' : '$label: ${value['name']}'),
          onPressed: () async {
            final rows = await loadRows();
            if (!mounted) return;
            final r = await pickFromList(context, label.toLowerCase(), rows);
            if (r != null) setState(() => onPick(r));
          },
        ),
      );

  Future<void> _save() async {
    final creating = widget.existing == null;
    if (creating && country == null) throw ApiException(message: 'Choose the country.');
    if (creating && widget.supplier && (state == null || city == null)) throw ApiException(message: 'Choose the state and city.');
    if (_inhymaSupplier && creating && taxId.text.trim().isEmpty) throw ApiException(message: 'GST number is required.');
    String? v(TextEditingController c) => FormKit.v(c);
    final gstVal = taxId.text.trim().toUpperCase();
    final body = <String, dynamic>{
      'company_name': name.text.trim(),
      'contact_salutation': v(salutation),
      'contact_full_name': v(contact),
      'contact_designation': v(designation),
      'contact_calling_number': v(calling),
      'contact_whatsapp_number': v(whatsapp),
      'contact_wechat_number': v(wechat),
      'emails': emails.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList(),
      'address': v(address),
      widget.supplier ? 'primary_website' : 'website': normalizeWebsite(website.text),
      'tax_id_number': gstVal.isEmpty ? null : gstVal,
      if (widget.supplier) 'brand_description': v(brands),
      if (_inhymaSupplier && supplierType != null) 'supplier_type': supplierType,
      if (_inhymaSupplier) 'category_ids': categoryIds.toList(),
      if (_inhymaSupplier) 'sub_category_ids': subCategoryIds.toList(),
      widget.supplier ? 'supplier_grade' : 'buyer_grade': grade,
      'current_status': status,
      'potential': potential,
      'potential_reason': v(potentialReason),
      'overall_remarks': v(remarks),
      if (country != null) 'country_id': '${country!['id']}',
      if (state != null) 'state_id': '${state!['id']}',
      if (city != null) 'city_id': '${city!['id']}',
    };
    if (creating) {
      body.removeWhere((_, value) => value == null);
      await widget.ctx.api.post(widget.path, body: body);
    } else {
      await widget.ctx.api.patch('${widget.path}/${e['id']}', body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.supplier ? 'supplier' : 'buyer';
    final lockedExisting = '${e['current_status'] ?? ''}'.toLowerCase() == 'existing';
    final subPool = _subCategories.where((s) => categoryIds.isEmpty || categoryIds.contains('${s['category_id']}')).toList();
    return FormPage(
      title: widget.existing == null ? 'New $what' : 'Edit $what',
      onSave: _save,
      children: [
        FormKit.text(name, 'Company name', required: true),
        _picker(
          'Country',
          country,
          () => idNameLookup(widget.ctx, '/masters/countries/lookup'),
          (r) {
            country = r;
            if (_inhymaSupplier) {
              state = null;
              city = null;
            }
          },
          required: widget.existing == null,
        ),
        _picker(
          'State / province',
          state,
          () async {
            final rows = _states.isNotEmpty ? _states : await idNameLookup(widget.ctx, '/masters/states/lookup');
            return country == null ? rows : rows.where((s) => s['country_id'] == null || '${s['country_id']}' == '${country!['id']}').toList();
          },
          (r) {
            state = r;
            if (_inhymaSupplier) city = null;
          },
          required: widget.supplier && widget.existing == null,
        ),
        _picker(
          'City',
          city,
          () async {
            final rows = _cities.isNotEmpty ? _cities : await idNameLookup(widget.ctx, '/masters/cities/lookup');
            return state == null ? rows : rows.where((c) => c['state_id'] == null || '${c['state_id']}' == '${state!['id']}').toList();
          },
          (r) => city = r,
          required: widget.supplier && widget.existing == null,
        ),
        FormKit.text(address, 'Address', lines: 2),
        FormKit.section('Main contact'),
        FormKit.text(salutation, 'Salutation'),
        FormKit.text(contact, 'Contact name'),
        FormKit.text(designation, 'Designation'),
        FormKit.text(calling, 'Calling number', required: _inhymaSupplier && widget.existing == null, keyboard: TextInputType.phone),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone)),
          TextButton(onPressed: () => setState(() => whatsapp.text = calling.text), child: const Text('Same')),
        ]),
        if (widget.supplier && !_inhymaSupplier) FormKit.text(wechat, 'WeChat'),
        FormKit.text(emails, 'Emails (comma separated)', keyboard: TextInputType.emailAddress),
        FormKit.section('Business'),
        FormKit.text(website, 'Website', keyboard: TextInputType.url),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            controller: taxId,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: _inhymaSupplier && widget.existing == null ? 'GST number *' : 'GST / Tax ID'),
            validator: _inhymaSupplier && widget.existing == null ? (v) => (v ?? '').trim().isEmpty ? 'GST number is required' : null : null,
            onChanged: (v) {
              final up = v.toUpperCase();
              if (up != v) taxId.value = taxId.value.copyWith(text: up, selection: TextSelection.collapsed(offset: up.length));
            },
          ),
        ),
        if (_inhymaSupplier) ...[
          FormKit.dropdown<String>(
            'Supplier type',
            supplierType,
            {for (final t in {..._supplierTypes, if (supplierType != null) supplierType!}) t: t},
            (x) => setState(() => supplierType = x),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.category_outlined),
              label: Text(categoryIds.isEmpty ? 'Product categories' : 'Categories (${categoryIds.length} selected)'),
              onPressed: () async {
                final picked = await showMultiPicker(context, title: 'Product categories', rows: _categories, selectedIds: categoryIds);
                if (picked != null) {
                  setState(() {
                    categoryIds = picked;
                    final allowedSub = _subCategories.where((s) => categoryIds.isEmpty || categoryIds.contains('${s['category_id']}')).map((s) => '${s['id']}').toSet();
                    subCategoryIds = subCategoryIds.where(allowedSub.contains).toSet();
                  });
                }
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.account_tree_outlined),
              label: Text(subCategoryIds.isEmpty ? 'Product sub-categories' : 'Sub-categories (${subCategoryIds.length} selected)'),
              onPressed: () async {
                final picked = await showMultiPicker(context, title: 'Sub-categories', rows: subPool, selectedIds: subCategoryIds);
                if (picked != null) setState(() => subCategoryIds = picked);
              },
            ),
          ),
        ],
        if (widget.supplier) FormKit.text(brands, 'Brands'),
        FormKit.dropdown<String>('Grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (x) => setState(() => grade = x)),
        FormKit.dropdown<String>(
          'Current status',
          status,
          lockedExisting ? const {'existing': 'Existing'} : const {'new': 'New', 'existing': 'Existing'},
          (x) => setState(() => status = x),
        ),
        FormKit.dropdown<String>('Potential', potential, const {'yes': 'Yes', 'no': 'No'}, (x) => setState(() => potential = x)),
        if (potential == 'no') FormKit.text(potentialReason, 'Reason (no potential)', required: true),
        FormKit.text(remarks, 'Overall remarks', lines: 2),
      ],
    );
  }
}
