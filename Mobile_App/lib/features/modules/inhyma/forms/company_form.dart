import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/file_upload.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../auth/state/session_state.dart';
import '../companies_detail_tabs.dart';
import '../companies_helpers.dart';

/// Create (`POST /companies`) or edit (`PATCH /companies/{id}`) a company matching
/// Inhyma_ERP's Quick Add Drawer (Step 1) + Full Profile Form (Step 2).
class CompanyFormScreen extends StatefulWidget {
  const CompanyFormScreen({
    super.key,
    required this.ctx,
    this.existing,
    this.initialStep = 0,
    this.lookups,
  });

  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  final int initialStep;
  final CompanyLookups? lookups;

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
  bool _mediaBusy = false;
  bool _savedAny = false;
  String? _error;
  String? _infoBanner;
  String? _phoneWarning;

  // Name autocomplete state
  Timer? _lookupDebounce;
  List<Map<String, dynamic>> _nameMatches = const [];
  bool _showSuggestions = false;

  // Step 1 controllers
  late final name = TextEditingController(text: _s(_data['company_name']));
  late String? companyType = _opt(_data['company_type'], defaultBusinessTypes);
  late final gst = TextEditingController(text: _s(_data['tax_id_number']).toUpperCase());
  late String? salutation = _normalizeSalutation(_data['contact_salutation']);
  late final contact = TextEditingController(text: _s(_data['contact_full_name']));
  late final designation = TextEditingController(text: _s(_data['contact_designation']));
  late final indiamart = TextEditingController(text: _s(_data['contact_indiamart_number']));
  late final calling = TextEditingController(text: _s(_data['contact_calling_number']));
  late final whatsapp = TextEditingController(text: _s(_data['contact_whatsapp_number']));
  late final wechat = TextEditingController(text: _s(_data['contact_wechat_number']));
  late final area = TextEditingController(text: _s(_data['area']));
  late final town = TextEditingController(text: _s(_data['town']));
  late final districtText = TextEditingController(text: _s(_data['district']));
  late final website = TextEditingController(text: _s(_data['primary_website']));
  late String? countryId = _id(_data['country_id']);
  late String? stateId = _id(_data['state_id']);
  late String? districtId = _id(_data['district_id']);
  late String? cityId = _id(_data['city_id']);
  late String? salesPersonId = _id(_data['sales_person_id']) ?? (_isEdit ? null : widget.ctx.profile?.id);

  // Step 2 controllers
  late final List<TextEditingController> _emailCtrls = _initEmails(_data['emails']);
  late final secondaryWebsite = TextEditingController(text: _s(_data['secondary_website']));
  late final brandDescription = TextEditingController(text: _s(_data['brand_description']));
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
  late String? businessCategory = _opt(_data['business_category'], defaultBusinessCategories);
  late final manufactures = TextEditingController(text: _s(_data['product_manufacture_or_supply']));
  late final machinesBuying = TextEditingController(text: _s(_data['machines_buying_from']));
  late final sparesBuying = TextEditingController(text: _s(_data['spares_buying_from']));
  late final productsInterested = TextEditingController(
    text: _data['products_interested'] is List
        ? (_data['products_interested'] as List).join(', ')
        : _s(_data['products_interested']),
  );
  late final secondaryProducts = TextEditingController(text: _s(_data['secondary_products_description']));
  late DateTime? gstRegDate = Fmt.parseDate(_data['gst_registration_date']);
  late final ageOfCompany = TextEditingController(
    text: _s(_data['age_of_company']).isNotEmpty ? _s(_data['age_of_company']) : computeCompanyAgeYears(Fmt.parseDate(_data['gst_registration_date'])),
  );
  late String? directImport = _opt(_data['direct_import_from_china'], defaultDirectImportOptions);
  late String? importVolume = _id(_data['monthly_import_volume']);
  late final importProducts = TextEditingController(text: _s(_data['products_needed_for_imports']));
  late bool visitedFactory = _data['visited_factory_office'] == true;
  late final visitRemarks = TextEditingController(text: _s(_data['visit_remarks']));
  late final overallRemarks = TextEditingController(text: _s(_data['overall_remarks']));
  late final List<Map<String, String>> socialLinks = _parseSocial(_data['social_media']);
  late final List<String> visitMedia = _parseStringList(_data['visit_media']);
  late final Set<String> categoryIds = _parseIdSet(_data['category_ids']);
  late final Set<String> subCategoryIds = _parseIdSet(_data['sub_category_ids']);
  late final Set<String> productIds = _parseIdSet(_data['product_ids']);

  // Lookups & dynamic option groups
  late CompanyLookups _lookups = widget.lookups ?? const CompanyLookups();
  List<Map<String, dynamic>> _districtsForState = const [];
  List<Map<String, dynamic>> _citiesForSelection = const [];
  List<String> _businessTypes = defaultBusinessTypes;
  List<String> _businessCategories = defaultBusinessCategories;
  List<String> _monthlyTurnovers = defaultMonthlyTurnovers;
  List<String> _potentialBusinesses = defaultPotentialBusinesses;
  List<String> _directImportOptions = defaultDirectImportOptions;
  List<String> _importVolumes = defaultImportVolumes;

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

  static String? _normalizeSalutation(dynamic v) {
    final s = _id(v);
    if (s == null) return null;
    final clean = s.replaceAll('.', '').toLowerCase();
    for (final a in defaultSalutations) {
      if (a.replaceAll('.', '').toLowerCase() == clean) return a;
    }
    return s;
  }

  static List<TextEditingController> _initEmails(dynamic raw) {
    final items = raw is List
        ? raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : (raw is String && raw.trim().isNotEmpty
            ? raw.split(RegExp(r'[,;\s]+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
            : <String>[]);
    if (items.isEmpty) return [TextEditingController()];
    return items.map((e) => TextEditingController(text: e)).toList();
  }

  static List<Map<String, String>> _parseSocial(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => {'platform': '${m['platform'] ?? m['name'] ?? ''}', 'url': '${m['url'] ?? m['link'] ?? ''}'})
        .where((m) => m['platform']!.isNotEmpty || m['url']!.isNotEmpty)
        .toList();
  }

  static List<String> _parseStringList(dynamic raw) =>
      raw is List ? raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() : <String>[];

  static Set<String> _parseIdSet(dynamic raw) =>
      raw is List ? raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toSet() : <String>{};

  @override
  void initState() {
    super.initState();
    _syncLocalGeo();
    _loadLookupsAndOptions();
    if (stateId != null) _loadGeoForState(stateId!, districtId);
  }

  Future<void> _loadLookupsAndOptions() async {
    final res = await Future.wait([
      CompanyLookups.load(widget.ctx),
      FormKit.options(widget.ctx.api, 'company.business_type', defaultBusinessTypes),
      FormKit.options(widget.ctx.api, 'company.business_category', defaultBusinessCategories),
      FormKit.options(widget.ctx.api, 'company.monthly_turnover', defaultMonthlyTurnovers),
      FormKit.options(widget.ctx.api, 'company.potential_business_per_month', defaultPotentialBusinesses),
      FormKit.options(widget.ctx.api, 'company.direct_import_from_china', defaultDirectImportOptions),
      FormKit.options(widget.ctx.api, 'company.monthly_import_volume', defaultImportVolumes),
    ]);
    if (!mounted) return;
    final loaded = res[0] as CompanyLookups;
    setState(() {
      _lookups = CompanyLookups(
        countries: loaded.countries.isNotEmpty ? loaded.countries : _lookups.countries,
        states: loaded.states.isNotEmpty ? loaded.states : _lookups.states,
        districts: loaded.districts.isNotEmpty ? loaded.districts : _lookups.districts,
        cities: loaded.cities.isNotEmpty ? loaded.cities : _lookups.cities,
        salesPersons: loaded.salesPersons.isNotEmpty ? loaded.salesPersons : _lookups.salesPersons,
        categories: loaded.categories.isNotEmpty ? loaded.categories : _lookups.categories,
        sectors: loaded.sectors.isNotEmpty ? loaded.sectors : _lookups.sectors,
        productCategories: loaded.productCategories.isNotEmpty ? loaded.productCategories : _lookups.productCategories,
        productSubCategories: loaded.productSubCategories.isNotEmpty ? loaded.productSubCategories : _lookups.productSubCategories,
        products: loaded.products.isNotEmpty ? loaded.products : _lookups.products,
      );
      _businessTypes = res[1] as List<String>;
      _businessCategories = res[2] as List<String>;
      _monthlyTurnovers = res[3] as List<String>;
      _potentialBusinesses = res[4] as List<String>;
      _directImportOptions = res[5] as List<String>;
      _importVolumes = res[6] as List<String>;
      if (countryId == null && _lookups.countries.isNotEmpty) {
        final india = _lookups.countries.where((c) => '${c['name']}'.toLowerCase() == 'india').firstOrNull;
        countryId = india?['id']?.toString() ?? _lookups.countries.first['id']?.toString();
      }
      _syncLocalGeo();
    });
  }

  void _syncLocalGeo() {
    if (stateId == null) {
      _districtsForState = const [];
      _citiesForSelection = const [];
      return;
    }
    _districtsForState = _lookups.districts.where((d) => '${d['state_id'] ?? ''}' == stateId).toList();
    if (districtId != null) {
      _citiesForSelection = _lookups.cities
          .where((c) => '${c['district_id'] ?? ''}' == districtId || (c['district_id'] == null && '${c['state_id'] ?? ''}' == stateId))
          .toList();
    } else if (_districtsForState.isEmpty) {
      _citiesForSelection = _lookups.cities.where((c) => '${c['state_id'] ?? ''}' == stateId).toList();
    } else {
      _citiesForSelection = const [];
    }
  }

  Future<void> _loadGeoForState(String stId, String? distId) async {
    final dList = await fetchLookup(widget.ctx, '/masters/districts/lookup', query: {'state_id': stId});
    List<Map<String, dynamic>> cList = const [];
    if (distId != null && distId.isNotEmpty) {
      cList = await fetchLookup(widget.ctx, '/masters/cities/lookup', query: {'district_id': distId, 'state_id': stId});
    } else if (dList.isEmpty) {
      cList = await fetchLookup(widget.ctx, '/masters/cities/lookup', query: {'state_id': stId});
    }
    if (!mounted) return;
    setState(() {
      if (dList.isNotEmpty) _districtsForState = dList;
      if (cList.isNotEmpty || (distId != null && distId.isNotEmpty)) {
        _citiesForSelection = cList;
      }
    });
  }

  @override
  void dispose() {
    _lookupDebounce?.cancel();
    for (final c in _emailCtrls) {
      c.dispose();
    }
    for (final c in [
      name,
      gst,
      contact,
      designation,
      indiamart,
      calling,
      whatsapp,
      wechat,
      area,
      town,
      districtText,
      website,
      secondaryWebsite,
      brandDescription,
      address,
      pincode,
      potentialReason,
      manufactures,
      machinesBuying,
      sparesBuying,
      productsInterested,
      secondaryProducts,
      ageOfCompany,
      importProducts,
      visitRemarks,
      overallRemarks,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onCompanyNameChanged(String val) {
    _lookupDebounce?.cancel();
    final q = val.trim();
    if (_isEdit || q.length < 2) {
      setState(() {
        _nameMatches = const [];
        _showSuggestions = false;
      });
      return;
    }
    _lookupDebounce = Timer(const Duration(milliseconds: 280), () async {
      final rows = await fetchLookup(widget.ctx, '/companies/lookup', query: {'q': q, 'limit': 10});
      if (!mounted) return;
      setState(() {
        _nameMatches = rows;
        _showSuggestions = rows.isNotEmpty;
      });
    });
  }

  void _applyLookupCompany(Map<String, dynamic> comp) {
    setState(() {
      _showSuggestions = false;
      name.text = '${comp['company_name'] ?? name.text}';
      if (gst.text.trim().isEmpty && '${comp['tax_id_number'] ?? ''}'.isNotEmpty) {
        gst.text = '${comp['tax_id_number']}'.toUpperCase();
      }
      companyType ??= _opt(comp['company_type'], _businessTypes);
      if (area.text.trim().isEmpty && comp['area'] != null) area.text = '${comp['area']}';
      if (districtText.text.trim().isEmpty && comp['district'] != null) districtText.text = '${comp['district']}';
      if (stateId == null && comp['state_id'] != null) stateId = '${comp['state_id']}';
      if (cityId == null && comp['city_id'] != null) cityId = '${comp['city_id']}';
      if (contact.text.trim().isEmpty && comp['contact_full_name'] != null) {
        salutation = _normalizeSalutation(comp['contact_salutation']) ?? salutation;
        contact.text = '${comp['contact_full_name']}';
      }
      if (designation.text.trim().isEmpty && comp['contact_designation'] != null) designation.text = '${comp['contact_designation']}';
      if (calling.text.trim().isEmpty && comp['contact_calling_number'] != null) calling.text = '${comp['contact_calling_number']}';
      if (whatsapp.text.trim().isEmpty && comp['contact_whatsapp_number'] != null) whatsapp.text = '${comp['contact_whatsapp_number']}';
      if (indiamart.text.trim().isEmpty && comp['contact_indiamart_number'] != null) indiamart.text = '${comp['contact_indiamart_number']}';
      if (website.text.trim().isEmpty && comp['primary_website'] != null) website.text = '${comp['primary_website']}';
      _syncLocalGeo();
    });
    if (stateId != null) _loadGeoForState(stateId!, districtId);
  }

  Future<void> _fetchGstState() async {
    final raw = gst.text.trim().toUpperCase();
    if (raw.length < 2) {
      showSnack(context, 'Enter GST No. to detect State.', error: true);
      return;
    }
    gst.text = raw;
    final code = raw.substring(0, 2);
    final stateName = gstStateCodeMap[code];
    if (stateName == null) {
      setState(() => _infoBanner = 'GST recorded. Please select State manually.');
      return;
    }
    final match = _lookups.states.where((s) {
      final n = '${s['name'] ?? ''}'.toLowerCase();
      final t = stateName.toLowerCase();
      return n == t || n.contains(t) || t.contains(n);
    }).firstOrNull;
    if (match != null) {
      final stId = '${match['id']}';
      setState(() {
        stateId = stId;
        districtId = null;
        districtText.clear();
        cityId = null;
        town.clear();
        _infoBanner = 'State auto-detected: ${match['name']}';
        _syncLocalGeo();
      });
      await _loadGeoForState(stId, null);
    } else {
      setState(() => _infoBanner = 'GST State Code $code corresponds to $stateName.');
    }
  }

  Future<void> _addCustomCity() async {
    if (stateId == null) {
      showSnack(context, 'Select State before adding a city.', error: true);
      return;
    }
    if (_districtsForState.isNotEmpty && districtId == null) {
      showSnack(context, 'Select District before adding a city.', error: true);
      return;
    }
    final ctrl = TextEditingController();
    final createdName = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Add custom city'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'City name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, ctrl.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    ctrl.dispose();
    if (createdName == null || createdName.isEmpty) return;
    try {
      final res = await widget.ctx.api.post('/masters/cities', body: {
        'name': createdName,
        'state_id': stateId,
        if (districtId != null) 'district_id': districtId,
        if (countryId != null) 'country_id': countryId,
      });
      if (res is Map && res['id'] != null) {
        final newCity = Map<String, dynamic>.from(res);
        setState(() {
          _citiesForSelection = [..._citiesForSelection, newCity]
            ..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
          cityId = '${newCity['id']}';
          town.text = '${newCity['name'] ?? createdName}';
          _infoBanner = 'City "${town.text}" added.';
        });
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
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
      // let server validate if offline
    }
    return false;
  }

  Future<void> _uploadVisitMedia() async {
    final picked = await pickFile(context, allowDocuments: false);
    if (picked == null) return;
    setState(() => _mediaBusy = true);
    try {
      final uploaded = await uploadFile(widget.ctx.api, '/companies/upload-media', picked);
      if (mounted) setState(() => visitMedia.add(uploaded.url));
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _mediaBusy = false);
    }
  }

  Future<void> _addVisitVideoUrl() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Add visit media / video URL'),
        content: TextField(controller: ctrl, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'https://...')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, ctrl.text.trim()), child: const Text('Add')),
        ],
      ),
    );
    ctrl.dispose();
    if (url != null && url.isNotEmpty) {
      setState(() => visitMedia.add(normalizeWebsite(url) ?? url));
    }
  }

  Future<void> _addSocialLink() async {
    var platform = '';
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setS) => AlertDialog(
          title: const Text('Add social / marketplace link'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              value: platform.isEmpty ? null : platform,
              decoration: const InputDecoration(labelText: 'Platform'),
              items: const ['LinkedIn', 'Facebook', 'Instagram', 'Twitter', 'YouTube', 'Website', 'WhatsApp', 'IndiaMART', 'Other']
                  .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                  .toList(),
              onChanged: (v) => setS(() => platform = v ?? ''),
            ),
            const SizedBox(height: 10),
            TextField(controller: url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'URL')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, url.text.trim().isNotEmpty), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() => socialLinks.add({
            'platform': platform.isEmpty ? 'Website' : platform,
            'url': normalizeWebsite(url.text) ?? url.text.trim(),
          }));
    }
    url.dispose();
  }

  Map<String, dynamic> _buildBody() {
    String? v(TextEditingController c) => FormKit.v(c);
    final gstVal = gst.text.trim().toUpperCase();
    final showTurnover = showsMonthlyTurnover(companyType);
    final showSec = showsSector(companyType);
    final showImpCluster = showsDirectImportCluster(companyType);
    final showImpSubs = showsImportSubFields(companyType, directImport);
    final showPotReason = showsPotentialReason(potential);
    final showPotBiz = showsPotentialBusinessPerMonth(potential);

    final emailList = _emailCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toSet().toList();
    final selectedCityName = _nameOf(_citiesForSelection, cityId) ?? _nameOf(_lookups.cities, cityId);
    final selectedDistrictName = _nameOf(_districtsForState, districtId) ?? _nameOf(_lookups.districts, districtId);

    final body = <String, dynamic>{
      'company_name': name.text.trim(),
      'company_type': companyType,
      'brand_description': v(brandDescription),
      'tax_id_number': gstVal.isEmpty ? null : gstVal,
      'contact_salutation': salutation,
      'contact_full_name': v(contact),
      'contact_designation': v(designation),
      'contact_indiamart_number': v(indiamart),
      'contact_calling_number': v(calling),
      'contact_whatsapp_number': v(whatsapp),
      'contact_wechat_number': v(wechat),
      'area': v(area),
      'town': v(town) ?? selectedCityName,
      'district': v(districtText) ?? selectedDistrictName,
      'country_id': countryId,
      'state_id': stateId,
      'district_id': districtId,
      'city_id': cityId,
      'sales_person_id': salesPersonId,
      'primary_website': normalizeWebsite(website.text),
      'secondary_website': normalizeWebsite(secondaryWebsite.text),
      'emails': emailList,
      'address': v(address),
      'pincode': v(pincode),
      'current_status': _lockedExisting && status == 'new' ? 'existing' : status,
      'company_category': companyCategory,
      'company_grade': grade,
      'potential': potential,
      'potential_reason': showPotReason ? v(potentialReason) : null,
      'potential_business_per_month': showPotBiz ? potentialBusiness : null,
      'monthly_turnover': showTurnover ? monthlyTurnover : null,
      'sector': showSec ? sector : null,
      'business_category': businessCategory,
      'product_manufacture_or_supply': v(manufactures),
      'machines_buying_from': v(machinesBuying),
      'spares_buying_from': v(sparesBuying),
      'products_interested': v(productsInterested),
      'secondary_products_description': v(secondaryProducts),
      'category_ids': categoryIds.toList(),
      'sub_category_ids': subCategoryIds.toList(),
      'product_ids': productIds.toList(),
      'gst_registration_date': gstRegDate == null ? null : Fmt.apiDate(gstRegDate!),
      'age_of_company': v(ageOfCompany),
      'direct_import_from_china': showImpCluster ? directImport : null,
      'monthly_import_volume': showImpSubs ? importVolume : null,
      'products_needed_for_imports': showImpSubs ? v(importProducts) : null,
      'social_media': socialLinks.isEmpty ? null : socialLinks,
      'visited_factory_office': visitedFactory,
      'visit_remarks': visitedFactory ? v(visitRemarks) : null,
      'visit_media': visitMedia.isEmpty ? null : visitMedia,
      'overall_remarks': v(overallRemarks),
    };
    if (!_isEdit) body.removeWhere((_, val) => val == null);
    return body;
  }

  String? _nameOf(List<Map<String, dynamic>> rows, String? id) {
    if (id == null) return null;
    for (final r in rows) {
      if ('${r['id']}' == id) {
        final lbl = lookupLabel(r);
        if (lbl.isNotEmpty) return lbl;
      }
    }
    return null;
  }

  Future<void> _submit({required bool continueToStep2}) async {
    final formKey = _step == 0 ? _form1 : _form2;
    if (!(formKey.currentState?.validate() ?? false)) return;

    if (name.text.trim().isEmpty) {
      setState(() => _error = 'Company Name is required.');
      return;
    }
    if (gst.text.trim().isEmpty) {
      setState(() => _error = 'GST No. is required.');
      return;
    }
    if (stateId == null || stateId!.isEmpty) {
      setState(() => _error = 'State is required.');
      return;
    }
    if (!continueToStep2 && _step == 1 && (cityId == null || cityId!.isEmpty) && town.text.trim().isEmpty) {
      setState(() => _error = 'City is required.');
      return;
    }
    for (final c in _emailCtrls) {
      final em = c.text.trim();
      if (em.isNotEmpty && !isValidCompanyEmail(em)) {
        setState(() => _error = '"$em" is not a valid email address.');
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _infoBanner = null;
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
        showSnack(context, 'Saved Step 1 profile. Complete Step 2 details.');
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

  Widget _lookupField(
    String label,
    String? currentName,
    List<Map<String, dynamic>> rows,
    ValueChanged<Map<String, dynamic>> onPick, {
    bool required = false,
    bool enabled = true,
    String? disabledHint,
    Widget? trailing,
  }) {
    final display = currentName == null || currentName.isEmpty
        ? (enabled ? '$label${required ? ' *' : ''}' : '$label: ${disabledHint ?? 'Unavailable'}')
        : '$label: $currentName';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            style: inlineOutlinedStyle(minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.place_outlined, size: 18),
            label: Text(display, overflow: TextOverflow.ellipsis),
            onPressed: !enabled
                ? null
                : () async {
                    final picked = await showSearchPicker(context, title: label, rows: rows);
                    if (picked != null) onPick(picked);
                  },
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ]),
    );
  }

  Widget _multiLookupField(String label, Set<String> selected, List<Map<String, dynamic>> rows) {
    final chosenNames = _lookups.namesByIds(rows, selected.toList());
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: OutlinedButton.icon(
        style: inlineOutlinedStyle(minimumSize: const Size(0, 44)),
        icon: const Icon(Icons.category_outlined, size: 18),
        label: Text(
          chosenNames.isEmpty ? label : '$label (${chosenNames.length}): ${chosenNames.take(2).join(', ')}${chosenNames.length > 2 ? '…' : ''}',
          overflow: TextOverflow.ellipsis,
        ),
        onPressed: rows.isEmpty
            ? null
            : () async {
                final next = await showMultiPicker(context, title: label, rows: rows, selectedIds: selected);
                if (next != null && mounted) {
                  setState(() {
                    selected
                      ..clear()
                      ..addAll(next);
                  });
                }
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spMap = {
      for (final p in _lookups.salesPersons)
        if (p['id'] != null) '${p['id']}': '${p['display_name'] ?? p['full_name'] ?? p['username'] ?? ''}',
    };
    final catEntries = filterCompanyCategories(_lookups.categories, companyType);
    final catMap = {
      for (final c in catEntries) c['name']!: c['name']!,
      if (companyCategory != null && companyCategory!.isNotEmpty) companyCategory!: companyCategory!,
    };
    final sectorList = _lookups.sectors.isNotEmpty
        ? _lookups.sectors.map((e) => '${e['name'] ?? ''}').where((s) => s.isNotEmpty).toList()
        : const ['Dairy', 'Beverage', 'Confectionery', 'Pharma', 'Cosmetics', 'Food', 'Chemical', 'Other'];
    final secMap = {
      for (final s in {...sectorList, if (sector != null && sector!.isNotEmpty) sector!}) s: s,
    };

    final countryName = _nameOf(_lookups.countries, countryId);
    final stateName = _nameOf(_lookups.states, stateId);
    final districtName = _nameOf(_districtsForState, districtId) ?? (districtText.text.trim().isEmpty ? null : districtText.text.trim());
    final cityName = _nameOf(_citiesForSelection, cityId) ?? (town.text.trim().isEmpty ? null : town.text.trim());
    final cityLocked = stateId == null || (_districtsForState.isNotEmpty && districtId == null);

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
                      if (_infoBanner != null) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.info.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.info.withValues(alpha: 0.4)),
                          ),
                          child: Text(_infoBanner!, style: const TextStyle(fontSize: 13)),
                        ),
                      ],
                      FormKit.text(name, 'Company name', required: true, onChanged: _onCompanyNameChanged),
                      if (_showSuggestions && _nameMatches.isNotEmpty)
                        Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Row(children: [
                                const Expanded(child: Text('Matching existing companies', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.slate500))),
                                TextButton(onPressed: () => setState(() => _showSuggestions = false), child: const Text('Hide')),
                              ]),
                            ),
                            for (final m in _nameMatches.take(5))
                              ListTile(
                                dense: true,
                                title: Text('${m['company_name'] ?? ''}'),
                                subtitle: Text([m['tax_id_number'], m['city_name'], m['state_name']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                                trailing: const Text('Fill', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                                onTap: () => _applyLookupCompany(m),
                              ),
                          ]),
                        ),
                      FormKit.dropdown<String>(
                        'Business type',
                        _businessTypes.contains(companyType) ? companyType : null,
                        {for (final b in _businessTypes) b: b},
                        (x) => setState(() => companyType = x),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(
                            child: TextFormField(
                              controller: gst,
                              textCapitalization: TextCapitalization.characters,
                              maxLength: 15,
                              decoration: const InputDecoration(labelText: 'GST No. / Tax ID *', counterText: ''),
                              validator: (v) => (v == null || v.trim().isEmpty) ? 'GST No. is required' : null,
                              onChanged: (v) {
                                final up = v.toUpperCase();
                                if (up != v) gst.value = gst.value.copyWith(text: up, selection: TextSelection.collapsed(offset: up.length));
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            style: inlineOutlinedStyle(minimumSize: const Size(88, 48)),
                            onPressed: _fetchGstState,
                            child: const Text('Fetch Data'),
                          ),
                        ]),
                      ),
                      FormKit.section('Primary contact'),
                      FormKit.dropdown<String>(
                        'Salutation',
                        defaultSalutations.contains(salutation) ? salutation : null,
                        {for (final s in {...defaultSalutations, if (salutation != null) salutation!}) s: s},
                        (x) => setState(() => salutation = x),
                      ),
                      FormKit.text(contact, 'Full name'),
                      FormKit.text(designation, 'Designation'),
                      FormKit.text(indiamart, 'Contact number (IndiaMART)', keyboard: TextInputType.phone),
                      FormKit.text(calling, 'Contact number (Direct)', keyboard: TextInputType.phone, onChanged: (_) => _phoneWarning = null),
                      if (_phoneWarning != null)
                        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_phoneWarning!, style: const TextStyle(color: AppColors.danger, fontSize: 12))),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone)),
                        const SizedBox(width: 6),
                        TextButton(onPressed: () => setState(() => whatsapp.text = calling.text), child: const Text('Same as\ndirect', textAlign: TextAlign.center)),
                      ]),
                      FormKit.text(wechat, 'WeChat number'),
                      FormKit.section('Location & owner'),
                      _lookupField('Country', countryName, _lookups.countries, (p) => setState(() {
                            countryId = '${p['id']}';
                            stateId = null;
                            districtId = null;
                            districtText.clear();
                            cityId = null;
                            town.clear();
                            _syncLocalGeo();
                          })),
                      _lookupField(
                        'State',
                        stateName,
                        _lookups.states.where((s) => countryId == null || s['country_id'] == null || '${s['country_id']}' == countryId).toList(),
                        (p) {
                          final stId = '${p['id']}';
                          setState(() {
                            stateId = stId;
                            districtId = null;
                            districtText.clear();
                            cityId = null;
                            town.clear();
                            _syncLocalGeo();
                          });
                          _loadGeoForState(stId, null);
                        },
                        required: true,
                      ),
                      _lookupField(
                        'District',
                        districtName,
                        _districtsForState,
                        (p) {
                          final dId = '${p['id']}';
                          setState(() {
                            districtId = dId;
                            districtText.text = '${p['name'] ?? ''}';
                            cityId = null;
                            town.clear();
                            _syncLocalGeo();
                          });
                          if (stateId != null) _loadGeoForState(stateId!, dId);
                        },
                        enabled: stateId != null && _districtsForState.isNotEmpty,
                        disabledHint: stateId == null ? 'Select State first' : 'No districts in State',
                      ),
                      _lookupField(
                        'City',
                        cityName,
                        _citiesForSelection,
                        (p) => setState(() {
                          cityId = '${p['id']}';
                          town.text = '${p['name'] ?? ''}';
                        }),
                        required: _step == 1,
                        enabled: !cityLocked,
                        disabledHint: stateId == null ? 'Select State first' : 'Select District first',
                        trailing: IconButton(
                          tooltip: 'Add custom city',
                          icon: const Icon(Icons.add_location_alt_outlined),
                          onPressed: cityLocked ? null : _addCustomCity,
                        ),
                      ),
                      FormKit.text(area, 'Area'),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: FormKit.text(website, 'Website / IndiaMART link', keyboard: TextInputType.url)),
                        IconButton(
                          tooltip: 'Open link',
                          icon: const Icon(Icons.open_in_new),
                          onPressed: website.text.trim().isEmpty ? null : () => launchCompanyExternalUrl(website.text, widget.ctx.target.apiBase),
                        ),
                      ]),
                      if (spMap.isNotEmpty)
                        FormKit.dropdown<String>(
                          'Sales person',
                          spMap.containsKey(salesPersonId) ? salesPersonId : null,
                          spMap,
                          (x) => setState(() => salesPersonId = x),
                        ),
                    ]),
                  )
                : Form(
                    key: _form2,
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
                      if (_error != null) ...[ErrorBanner(_error!), const SizedBox(height: 12)],
                      FormKit.section('Emails & Websites'),
                      for (var i = 0; i < _emailCtrls.length; i++)
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: FormKit.text(_emailCtrls[i], i == 0 ? 'Primary Email' : 'Email ${i + 1}', keyboard: TextInputType.emailAddress)),
                          IconButton(
                            tooltip: 'Email',
                            icon: const Icon(Icons.email_outlined),
                            onPressed: _emailCtrls[i].text.trim().isEmpty ? null : () => launchUrl(Uri.parse('mailto:${_emailCtrls[i].text.trim()}')),
                          ),
                          if (_emailCtrls.length > 1)
                            IconButton(
                              tooltip: 'Remove email',
                              icon: const Icon(Icons.close, color: AppColors.danger),
                              onPressed: () => setState(() => _emailCtrls.removeAt(i).dispose()),
                            ),
                        ]),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setState(() => _emailCtrls.add(TextEditingController())),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add Email'),
                        ),
                      ),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(child: FormKit.text(secondaryWebsite, 'Secondary website / IndiaMART page', keyboard: TextInputType.url)),
                        IconButton(
                          tooltip: 'Open link',
                          icon: const Icon(Icons.open_in_new),
                          onPressed: secondaryWebsite.text.trim().isEmpty ? null : () => launchCompanyExternalUrl(secondaryWebsite.text, widget.ctx.target.apiBase),
                        ),
                      ]),
                      FormKit.text(brandDescription, 'Brand description'),
                      FormKit.text(address, 'Address', lines: 2),
                      FormKit.text(pincode, 'Pincode', keyboard: TextInputType.number),
                      FormKit.section('Classification & potential'),
                      FormKit.dropdown<String>(
                        'Current status',
                        status,
                        _lockedExisting
                            ? const {'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'}
                            : const {'new': 'New', 'existing': 'Existing', 'active': 'Active', 'inactive': 'Inactive'},
                        (x) => setState(() => status = x),
                      ),
                      FormKit.dropdown<String>('Category', catMap.containsKey(companyCategory) ? companyCategory : null, catMap, (x) => setState(() => companyCategory = x)),
                      FormKit.dropdown<String>('Client grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (x) => setState(() => grade = x)),
                      FormKit.dropdown<String>('Potential', potential, const {'yes': 'Yes', 'no': 'No'}, (x) => setState(() => potential = x)),
                      if (showsPotentialReason(potential)) FormKit.text(potentialReason, 'Reason (not potential)', required: true),
                      if (showsPotentialBusinessPerMonth(potential))
                        FormKit.dropdown<String>(
                          'Potential business / month',
                          _potentialBusinesses.contains(potentialBusiness) ? potentialBusiness : null,
                          {for (final o in _potentialBusinesses) o: o},
                          (x) => setState(() => potentialBusiness = x),
                        ),
                      if (showsMonthlyTurnover(companyType))
                        FormKit.dropdown<String>(
                          'Monthly turnover',
                          _monthlyTurnovers.contains(monthlyTurnover) ? monthlyTurnover : null,
                          {for (final o in _monthlyTurnovers) o: o},
                          (x) => setState(() => monthlyTurnover = x),
                        ),
                      if (showsSector(companyType)) FormKit.dropdown<String>('Sector (B2C)', secMap.containsKey(sector) ? sector : null, secMap, (x) => setState(() => sector = x)),
                      FormKit.dropdown<String>(
                        'Business category',
                        _businessCategories.contains(businessCategory) ? businessCategory : null,
                        {for (final b in _businessCategories) b: b},
                        (x) => setState(() => businessCategory = x),
                      ),
                      FormKit.section('Products & GST'),
                      _multiLookupField('Product categories', categoryIds, _lookups.productCategories),
                      _multiLookupField('Key strength sub-categories', subCategoryIds, _lookups.productSubCategories),
                      _multiLookupField('Specific products supplied', productIds, _lookups.products),
                      FormKit.text(secondaryProducts, 'Secondary products description', lines: 2),
                      FormKit.text(manufactures, 'Product they manufacture / supply', lines: 2),
                      FormKit.text(machinesBuying, 'Machines currently buying from', lines: 2),
                      FormKit.text(sparesBuying, 'Spares currently buying from', lines: 2),
                      FormKit.text(productsInterested, 'Products interested to buy from us', lines: 2),
                      FormKit.date(
                        context,
                        'GST registration date',
                        gstRegDate,
                        (d) => setState(() {
                          gstRegDate = d;
                          ageOfCompany.text = computeCompanyAgeYears(d);
                        }),
                        first: DateTime(1950),
                        last: DateTime.now(),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextFormField(
                          controller: ageOfCompany,
                          readOnly: true,
                          decoration: const InputDecoration(labelText: 'Age of company (years, auto from GST date)'),
                        ),
                      ),
                      if (showsDirectImportCluster(companyType)) ...[
                        FormKit.dropdown<String>(
                          'Direct import from China?',
                          _directImportOptions.contains(directImport) ? directImport : null,
                          {for (final o in _directImportOptions) o: o},
                          (x) => setState(() => directImport = x),
                        ),
                        if (showsImportSubFields(companyType, directImport)) ...[
                          FormKit.dropdown<String>(
                            'Monthly import volume (INR)',
                            _importVolumes.contains(importVolume) ? importVolume : null,
                            {for (final o in _importVolumes) o: o},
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
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                              icon: const Icon(Icons.open_in_new, size: 18),
                              onPressed: () => launchCompanyExternalUrl('${socialLinks[i]['url']}', widget.ctx.target.apiBase),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                              onPressed: () => setState(() => socialLinks.removeAt(i)),
                            ),
                          ]),
                        ),
                      OutlinedButton.icon(onPressed: _addSocialLink, icon: const Icon(Icons.add_link), label: const Text('Add social / marketplace link')),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Visited factory / office'),
                        value: visitedFactory,
                        onChanged: (v) => setState(() => visitedFactory = v),
                      ),
                      if (visitedFactory) ...[
                        FormKit.text(visitRemarks, 'Visit remarks', lines: 2),
                        for (var i = 0; i < visitMedia.length; i++)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.perm_media_outlined, size: 18),
                            title: Text(visitMedia[i].split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(visitMedia[i], maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                              onPressed: () => setState(() => visitMedia.removeAt(i)),
                            ),
                          ),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          OutlinedButton.icon(
                            style: inlineOutlinedStyle(),
                            onPressed: _mediaBusy ? null : _uploadVisitMedia,
                            icon: _mediaBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_a_photo_outlined, size: 18),
                            label: const Text('Upload Visit Photo'),
                          ),
                          OutlinedButton.icon(
                            style: inlineOutlinedStyle(),
                            onPressed: _addVisitVideoUrl,
                            icon: const Icon(Icons.video_library_outlined, size: 18),
                            label: const Text('Add Video URL'),
                          ),
                        ]),
                        const SizedBox(height: 12),
                      ],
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
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 48)),
                    onPressed: _busy ? null : () => _submit(continueToStep2: true),
                    child: const Text('Save & Continue'),
                  ),
                ),
              if (_step == 0) const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  style: inlineFilledStyle(minimumSize: const Size(0, 48)),
                  onPressed: _busy ? null : () => _submit(continueToStep2: false),
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                      : Text(_isEdit ? 'Save changes' : 'Save & Exit'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
