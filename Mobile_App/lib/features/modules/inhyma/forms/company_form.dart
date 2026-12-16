import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../auth/state/session_state.dart';

/// Create (`POST /companies`) or edit (`PATCH /companies/{id}`) a company matching
/// Inhyma_ERP's two-step web form (Step 1: Primary & Contact, Step 2: Business & Details).
/// On create, "Save & Continue" saves Step 1 and moves directly to Step 2 for editing.
class CompanyFormScreen extends StatefulWidget {
  const CompanyFormScreen({super.key, required this.ctx, this.existing, this.initialStep = 0});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  final int initialStep;

  @override
  State<CompanyFormScreen> createState() => _CompanyFormScreenState();
}

class _CompanyFormScreenState extends State<CompanyFormScreen> {
  late Map<String, dynamic> _data = Map<String, dynamic>.from(widget.existing ?? const {});
  String? get _companyId => _data['id']?.toString();
  bool get _isEdit => _companyId != null && _companyId!.isNotEmpty;
  bool get _lockedExisting => '${widget.existing?['current_status'] ?? ''}'.toLowerCase() == 'existing';

  final _form1 = GlobalKey<FormState>();
  final _form2 = GlobalKey<FormState>();
  late int _step = widget.initialStep;
  bool _busy = false;
  bool _savedAny = false;
  String? _error;

  // Step 1
  late final name = TextEditingController(text: _s(_data['company_name']));
  late String? companyType = _opt(_data['company_type'], const ['B2B', 'B2C']);
  late final gst = TextEditingController(text: _s(_data['tax_id_number']).toUpperCase());
  late String? salutation = _opt(_data['contact_salutation'], const ['Mr.', 'Mrs.', 'Ms.']);
  late final contact = TextEditingController(text: _s(_data['contact_full_name']));
  late final designation = TextEditingController(text: _s(_data['contact_designation']));
  late final indiamart = TextEditingController(text: _s(_data['contact_indiamart_number']));
  late final calling = TextEditingController(text: _s(_data['contact_calling_number']));
  late final whatsapp = TextEditingController(text: _s(_data['contact_whatsapp_number']));
  late final area = TextEditingController(text: _s(_data['area']));
  late final town = TextEditingController(text: _s(_data['town']));
  late final districtText = TextEditingController(text: _s(_data['district']));
  late final website = TextEditingController(text: _s(_data['primary_website']));
  late String? countryId = _id(_data['country_id']);
  late String? stateId = _id(_data['state_id']);
  late String? districtId = _id(_data['district_id']);
  late String? cityId = _id(_data['city_id']);
  late String? salesPersonId = _id(_data['sales_person_id']) ?? (_isEdit ? null : widget.ctx.profile?.id);

  // Step 2
  late final emails = TextEditingController(text: _data['emails'] is List ? (_data['emails'] as List).join(', ') : _s(_data['emails']));
  late final secondaryWebsite = TextEditingController(text: _s(_data['secondary_website']));
  late final address = TextEditingController(text: _s(_data['address']));
  late final pincode = TextEditingController(text: _s(_data['pincode']));
  late String? status = _opt(_data['current_status'], const ['new', 'existing', 'active', 'inactive']);
  late String? companyCategory = _id(_data['company_category']);
  late String? grade = _opt(_data['company_grade'], const ['A', 'B', 'C']);
  late String? potential = _opt(_data['potential'], const ['yes', 'no']);
  late final potentialReason = TextEditingController(text: _s(_data['potential_reason']));
  late String? potentialBusiness = _id(_data['potential_business_per_month']);
  late String? monthlyTurnover = _id(_data['monthly_turnover']);
  late String? sector = _id(_data['sector']);
  late String? businessCategory = _opt(_data['business_category'], const ['Manufacturer', 'Trader']);
  late final manufactures = TextEditingController(text: _s(_data['product_manufacture_or_supply']));
  late final machinesBuying = TextEditingController(text: _s(_data['machines_buying_from']));
  late final sparesBuying = TextEditingController(text: _s(_data['spares_buying_from']));
  late final productsInterested = TextEditingController(
      text: _data['products_interested'] is List ? (_data['products_interested'] as List).join(', ') : _s(_data['products_interested']));
  late DateTime? gstRegDate = Fmt.parseDate(_data['gst_registration_date']);
  late String? directImport = _opt(_data['direct_import_from_china'], const ['Yes', 'No']);
  late String? importVolume = _id(_data['monthly_import_volume']);
  late final importProducts = TextEditingController(text: _s(_data['products_needed_for_imports']));
  late bool visitedFactory = _data['visited_factory_office'] == true;
  late final visitRemarks = TextEditingController(text: _s(_data['visit_remarks']));
  late final overallRemarks = TextEditingController(text: _s(_data['overall_remarks']));
  late final List<Map<String, String>> socialLinks = _parseSocial(_data['social_media']);

  List<Map<String, dynamic>> _countries = const [];
  List<Map<String, dynamic>> _states = const [];
  List<Map<String, dynamic>> _districts = const [];
  List<Map<String, dynamic>> _cities = const [];
  List<Map<String, dynamic>> _salesPersons = const [];
  List<String> _categories = const ['Traditional', 'Non Traditional', 'Corporate', 'SME'];
  List<String> _sectors = const ['Dairy', 'Beverage', 'Confectionery', 'Pharma', 'Cosmetics', 'Food', 'Chemical', 'Other'];
  String? _phoneWarning;

  static String _s(dynamic v) => v == null ? '' : '$v';
  static String? _id(dynamic v) => v == null || '$v'.trim().isEmpty ? null : '$v'.trim();
  static String? _opt(dynamic v, List<String> allowed) {
    final s = _id(v);
    if (s == null) return null;
    for (final a in allowed) {
      if (a.toLowerCase() == s.toLowerCase()) return a;
    }
    return s;
  }

  static List<Map<String, String>> _parseSocial(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => {'platform': '${m['platform'] ?? m['name'] ?? ''}', 'url': '${m['url'] ?? m['link'] ?? ''}'})
        .where((m) => m['platform']!.isNotEmpty || m['url']!.isNotEmpty)
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _loadLookups();
  }

  Future<void> _loadLookups() async {
    final results = await Future.wait([
      fetchLookup(widget.ctx, '/masters/countries/lookup'),
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/districts/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
      fetchLookup(widget.ctx, '/companies/sales-persons'),
      fetchLookup(widget.ctx, '/masters/company-categories/lookup'),
      fetchLookup(widget.ctx, '/masters/company-sectors/lookup'),
    ]);
    if (!mounted) return;
    setState(() {
      _countries = results[0];
      _states = results[1];
      _districts = results[2];
      _cities = results[3];
      _salesPersons = results[4];
      if (countryId == null && _countries.isNotEmpty) {
        final india = _countries.where((c) => '${c['name']}'.toLowerCase() == 'india').firstOrNull;
        countryId = india?['id']?.toString() ?? _countries.first['id']?.toString();
      }
      final catNames = results[5].map((e) => '${e['name'] ?? ''}').where((s) => s.isNotEmpty).toList();
      if (catNames.isNotEmpty) _categories = catNames;
      final secNames = results[6].map((e) => '${e['name'] ?? ''}').where((s) => s.isNotEmpty).toList();
      if (secNames.isNotEmpty) _sectors = secNames;
    });
  }

  @override
  void dispose() {
    for (final c in [
      name, gst, contact, designation, indiamart, calling, whatsapp, area, town, districtText, website,
      emails, secondaryWebsite, address, pincode, potentialReason, manufactures, machinesBuying, sparesBuying,
      productsInterested, importProducts, visitRemarks, overallRemarks,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<bool> _checkDuplicatePhone() async {
    final phone = calling.text.trim();
    if (phone.isEmpty) {
      setState(() => _phoneWarning = null);
      return false;
    }
    try {
      final d = await widget.ctx.api.get('/companies/check-contact-number', query: {
        'phone': phone,
        if (_companyId != null) 'exclude_id': _companyId,
      });
      if (d is Map && d['exists'] == true) {
        final msg = 'Number already exists on ${d['company_name'] ?? 'another company'}.';
        if (mounted) setState(() => _phoneWarning = msg);
        return true;
      }
      if (mounted) setState(() => _phoneWarning = null);
    } on ApiException {
      // let server validate on save if offline/unavailable
    }
    return false;
  }

  Map<String, dynamic> _buildBody() {
    String? v(TextEditingController c) => FormKit.v(c);
    final gstVal = gst.text.trim().toUpperCase();
    final isB2B = companyType?.toUpperCase() == 'B2B';
    final isB2C = companyType?.toUpperCase() == 'B2C';
    final body = <String, dynamic>{
      'company_name': name.text.trim(),
      'company_type': companyType,
      'tax_id_number': gstVal.isEmpty ? null : gstVal,
      'contact_salutation': salutation,
      'contact_full_name': v(contact),
      'contact_designation': v(designation),
      'contact_indiamart_number': v(indiamart),
      'contact_calling_number': v(calling),
      'contact_whatsapp_number': v(whatsapp),
      'area': v(area),
      'town': v(town) ?? _nameOf(_cities, cityId),
      'district': v(districtText) ?? _nameOf(_districts, districtId),
      'country_id': countryId,
      'state_id': stateId,
      'district_id': districtId,
      'city_id': cityId,
      'sales_person_id': salesPersonId,
      'primary_website': normalizeWebsite(website.text),
      'secondary_website': normalizeWebsite(secondaryWebsite.text),
      'emails': emails.text.split(RegExp(r'[,;\s]+')).where((s) => s.contains('@')).toList(),
      'address': v(address),
      'pincode': v(pincode),
      'current_status': _lockedExisting && status == 'new' ? 'existing' : status,
      'company_category': companyCategory,
      'company_grade': grade,
      'potential': potential,
      if (potential == 'no') 'potential_reason': v(potentialReason),
      if (potential == 'yes') 'potential_business_per_month': potentialBusiness,
      if (isB2B) 'monthly_turnover': monthlyTurnover,
      if (isB2C) 'sector': sector,
      'business_category': businessCategory,
      'product_manufacture_or_supply': v(manufactures),
      'machines_buying_from': v(machinesBuying),
      'spares_buying_from': v(sparesBuying),
      'products_interested': productsInterested.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      if (gstRegDate != null) 'gst_registration_date': Fmt.apiDate(gstRegDate!),
      if (isB2B) 'direct_import_from_china': directImport,
      if (isB2B && directImport == 'Yes') 'monthly_import_volume': importVolume,
      if (isB2B && directImport == 'Yes') 'products_needed_for_imports': v(importProducts),
      if (socialLinks.isNotEmpty) 'social_media': socialLinks,
      'visited_factory_office': visitedFactory,
      if (visitedFactory) 'visit_remarks': v(visitRemarks),
      'overall_remarks': v(overallRemarks),
    };
    if (!_isEdit) body.removeWhere((_, val) => val == null);
    return body;
  }

  String? _nameOf(List<Map<String, dynamic>> rows, String? id) {
    if (id == null) return null;
    return rows.where((r) => '${r['id']}' == id).firstOrNull?['name']?.toString();
  }

  Future<void> _submit({required bool continueToStep2}) async {
    final formKey = _step == 0 ? _form1 : _form2;
    if (!(formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (await _checkDuplicatePhone()) {
        throw ApiException(message: _phoneWarning ?? 'Duplicate calling number.');
      }
      final body = _buildBody();
      final res = _isEdit
          ? await widget.ctx.api.patch('/companies/$_companyId', body: body)
          : await widget.ctx.api.post('/companies', body: body);
      if (res is Map) _data = Map<String, dynamic>.from(res);
      _savedAny = true;
      if (!mounted) return;
      if (continueToStep2) {
        setState(() => _step = 1);
        showSnack(context, 'Saved basic profile. Complete Step 2 details.');
      } else {
        Navigator.of(context).pop(_data);
      }
    } on ApiException catch (e) {
      final fields = e.fieldErrors.entries.map((f) => '${Fmt.label(f.key)}: ${f.value}').join('\n');
      if (mounted) setState(() => _error = fields.isEmpty ? e.message : '${e.message}\n$fields');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _lookupField(String label, String? id, List<Map<String, dynamic>> rows, ValueChanged<String?> onPick, {bool required = false}) {
    final current = _nameOf(rows, id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OutlinedButton.icon(
        icon: const Icon(Icons.place_outlined),
        label: Text(current == null || current.isEmpty ? '$label${required ? ' *' : ''}' : '$label: $current', overflow: TextOverflow.ellipsis),
        onPressed: () async {
          final picked = await showSearchPicker(context, title: label, rows: rows);
          if (picked != null) onPick('${picked['id']}');
        },
      ),
    );
  }

  Future<void> _addSocialLink() async {
    final plat = TextEditingController();
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Add social / marketplace link'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: plat, decoration: const InputDecoration(labelText: 'Platform (LinkedIn, IndiaMART…)')),
          const SizedBox(height: 10),
          TextField(controller: url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, url.text.trim().isNotEmpty), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true) {
      setState(() => socialLinks.add({'platform': plat.text.trim().isEmpty ? 'Link' : plat.text.trim(), 'url': normalizeWebsite(url.text) ?? url.text.trim()}));
    }
    plat.dispose();
    url.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final statesFiltered = _states.where((s) => countryId == null || s['country_id'] == null || '${s['country_id']}' == countryId).toList();
    final districtsFiltered = _districts.where((d) => stateId == null || d['state_id'] == null || '${d['state_id']}' == stateId).toList();
    final citiesFiltered = _cities.where((c) => stateId == null || c['state_id'] == null || '${c['state_id']}' == stateId).toList();
    final spMap = {for (final p in _salesPersons) '${p['id']}': '${p['display_name'] ?? p['full_name'] ?? p['username'] ?? ''}'};
    final catMap = {for (final c in {..._categories, if (companyCategory != null) companyCategory!}) c: c};
    final secMap = {for (final s in {..._sectors, if (sector != null) sector!}) s: s};

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_savedAny ? _data : null);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_isEdit ? 'Edit company' : 'New company')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('1. Basic & Contact')),
                ButtonSegment(value: 1, label: Text('2. Business & Details')),
              ],
              selected: {_step},
              onSelectionChanged: (s) => setState(() => _step = s.first),
            ),
          ),
          Expanded(
            child: _step == 0
                ? Form(
                    key: _form1,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
                      if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
                      FormKit.text(name, 'Company name', required: true),
                      FormKit.dropdown<String>('Business type', companyType, const {'B2B': 'B2B', 'B2C': 'B2C'}, (x) => setState(() => companyType = x)),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextFormField(
                          controller: gst,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(labelText: 'GST No. / Tax ID'),
                          onChanged: (v) {
                            final up = v.toUpperCase();
                            if (up != v) gst.value = gst.value.copyWith(text: up, selection: TextSelection.collapsed(offset: up.length));
                          },
                        ),
                      ),
                      FormKit.section('Primary contact'),
                      FormKit.dropdown<String>('Salutation', salutation, const {'Mr.': 'Mr.', 'Mrs.': 'Mrs.', 'Ms.': 'Ms.'}, (x) => setState(() => salutation = x)),
                      FormKit.text(contact, 'Full name'),
                      FormKit.text(designation, 'Designation'),
                      FormKit.text(indiamart, 'Contact number (IndiaMART)', keyboard: TextInputType.phone),
                      FormKit.text(calling, 'Contact number (Direct)', keyboard: TextInputType.phone, onChanged: (_) => _phoneWarning = null),
                      if (_phoneWarning != null)
                        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_phoneWarning!, style: const TextStyle(color: Colors.red, fontSize: 12))),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone)),
                        TextButton(onPressed: () => setState(() => whatsapp.text = calling.text), child: const Text('Same as\ndirect', textAlign: TextAlign.center)),
                      ]),
                      FormKit.section('Location & owner'),
                      _lookupField('Country', countryId, _countries, (id) => setState(() {
                            countryId = id;
                            stateId = null;
                            districtId = null;
                            cityId = null;
                          })),
                      _lookupField('State', stateId, statesFiltered, (id) => setState(() {
                            stateId = id;
                            districtId = null;
                            cityId = null;
                          })),
                      _lookupField('District', districtId, districtsFiltered, (id) => setState(() => districtId = id)),
                      _lookupField('City', cityId, citiesFiltered, (id) => setState(() => cityId = id)),
                      FormKit.text(area, 'Area'),
                      FormKit.text(website, 'Website / IndiaMART link', keyboard: TextInputType.url),
                      if (spMap.isNotEmpty) FormKit.dropdown<String>('Sales person', salesPersonId, spMap, (x) => setState(() => salesPersonId = x)),
                    ]),
                  )
                : Form(
                    key: _form2,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
                      if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
                      FormKit.text(emails, 'Emails (comma separated)', keyboard: TextInputType.emailAddress),
                      FormKit.text(secondaryWebsite, 'Company website', keyboard: TextInputType.url),
                      FormKit.text(address, 'Address', lines: 2),
                      FormKit.text(pincode, 'Pincode', keyboard: TextInputType.number),
                      FormKit.section('Classification & potential'),
                      FormKit.dropdown<String>(
                        'Current status',
                        status,
                        _lockedExisting ? const {'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'} : const {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'},
                        (x) => setState(() => status = x),
                      ),
                      FormKit.dropdown<String>('Category', companyCategory, catMap, (x) => setState(() => companyCategory = x)),
                      FormKit.dropdown<String>('Client grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (x) => setState(() => grade = x)),
                      FormKit.dropdown<String>('Potential', potential, const {'yes': 'Yes', 'no': 'No'}, (x) => setState(() => potential = x)),
                      if (potential == 'no') FormKit.text(potentialReason, 'Reason (not potential)', required: true),
                      if (potential == 'yes')
                        FormKit.dropdown<String>(
                          'Potential business / month',
                          potentialBusiness,
                          const {'0-2 L': '0-2 L', '2-5 L': '2-5 L', '5-10 L': '5-10 L', '10-20 L': '10-20 L', 'Above 20 lakhs': 'Above 20 lakhs'},
                          (x) => setState(() => potentialBusiness = x),
                        ),
                      if (companyType == 'B2B')
                        FormKit.dropdown<String>(
                          'Monthly turnover (B2B)',
                          monthlyTurnover,
                          const {'0-25 L': '0-25 L', '25-50 L': '25-50 L', '50-100 L': '50-100 L', '100-200 L': '100-200 L', 'Above 200 lakhs': 'Above 200 lakhs'},
                          (x) => setState(() => monthlyTurnover = x),
                        ),
                      if (companyType == 'B2C') FormKit.dropdown<String>('Sector (B2C)', sector, secMap, (x) => setState(() => sector = x)),
                      FormKit.dropdown<String>('Business category', businessCategory, const {'Manufacturer': 'Manufacturer', 'Trader': 'Trader'}, (x) => setState(() => businessCategory = x)),
                      FormKit.text(manufactures, 'Product they manufacture / supply', lines: 2),
                      FormKit.text(machinesBuying, 'Machines currently buying from', lines: 2),
                      FormKit.text(sparesBuying, 'Spares currently buying from', lines: 2),
                      FormKit.text(productsInterested, 'Products interested (comma separated)', lines: 2),
                      FormKit.date(context, 'GST registration date', gstRegDate, (d) => setState(() => gstRegDate = d), first: DateTime(1950), last: DateTime.now()),
                      if (companyType == 'B2B') ...[
                        FormKit.dropdown<String>('Direct import from China?', directImport, const {'Yes': 'Yes', 'No': 'No'}, (x) => setState(() => directImport = x)),
                        if (directImport == 'Yes') ...[
                          FormKit.dropdown<String>(
                            'Monthly import volume (INR)',
                            importVolume,
                            const {'10-25L': '10-25L', '25-50L': '25-50L', 'Above 50L': 'Above 50L'},
                            (x) => setState(() => importVolume = x),
                          ),
                          FormKit.text(importProducts, 'Products needed for imports', lines: 2),
                        ],
                      ],
                      FormKit.section('Social media & visits'),
                      for (var i = 0; i < socialLinks.length; i++)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.link),
                          title: Text('${socialLinks[i]['platform']}'),
                          subtitle: Text('${socialLinks[i]['url']}'),
                          trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => socialLinks.removeAt(i))),
                        ),
                      OutlinedButton.icon(onPressed: _addSocialLink, icon: const Icon(Icons.add_link), label: const Text('Add social / marketplace link')),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Visited factory / office'),
                        value: visitedFactory,
                        onChanged: (v) => setState(() => visitedFactory = v),
                      ),
                      if (visitedFactory) FormKit.text(visitRemarks, 'Visit remarks', lines: 2),
                      FormKit.text(overallRemarks, 'Overall observations / remarks', lines: 3),
                    ]),
                  ),
          ),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              if (_step == 0)
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _submit(continueToStep2: true),
                    child: const Text('Save & Continue'),
                  ),
                ),
              if (_step == 0) const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _busy ? null : () => _submit(continueToStep2: false),
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                      : Text(_isEdit ? 'Save changes' : 'Save'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
