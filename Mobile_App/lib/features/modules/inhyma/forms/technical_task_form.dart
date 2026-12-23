import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../auth/state/session_state.dart';
import '../technical_tasks_helpers.dart';

/// New or edit technical task (`POST /technical-tasks` / `PATCH /technical-tasks/{id}`) with full
/// web parity: Product Option toggle (All Products autocomplete vs By Serial No. lookup with warranty/invoice/history),
/// Company picker + `/companies/{id}/contacts` contact picker, City master pickers, Third-Party Site name & details,
/// and required validations.
class TechnicalTaskFormScreen extends StatefulWidget {
  const TechnicalTaskFormScreen({
    super.key,
    required this.ctx,
    this.existing,
    this.initialServiceType,
  });

  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  final String? initialServiceType;

  @override
  State<TechnicalTaskFormScreen> createState() => _TechnicalTaskFormScreenState();
}

class _TechnicalTaskFormScreenState extends State<TechnicalTaskFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  bool get _isEdit => widget.existing != null;

  late final company = TextEditingController(text: e['company_name']?.toString());
  late final city = TextEditingController(text: e['city']?.toString());
  late final model = TextEditingController(text: e['machine_model']?.toString());
  late final serial = TextEditingController(text: e['serial_number']?.toString());
  late final description = TextEditingController(text: e['task_description']?.toString());
  late final contactName = TextEditingController(text: e['contact_person_name']?.toString());
  late final contactDesignation = TextEditingController(text: e['contact_designation']?.toString());
  late final contactPhone = TextEditingController(text: e['contact_phone']?.toString());
  late final charge = TextEditingController(text: e['service_charge']?.toString());
  late final paymentTerms = TextEditingController(text: e['payment_terms']?.toString());
  late final remarks = TextEditingController(text: e['creator_remarks']?.toString());

  // Normalize legacy 'Yes'/'No' placeholder values cleanly when editing
  late final tpLocation = TextEditingController(text: _cleanLegacyTp(e['third_party']));
  late final tpName = TextEditingController(text: e['third_party_contact_name']?.toString());
  late final tpPhone = TextEditingController(text: e['third_party_contact_phone']?.toString());
  late final tpCity = TextEditingController(text: e['third_party_city']?.toString());

  static String? _cleanLegacyTp(dynamic v) {
    final s = '${v ?? ''}'.trim();
    if (s.isEmpty || s.toLowerCase() == 'no' || s.toLowerCase() == 'yes' || s.toLowerCase() == 'null') return null;
    return s;
  }

  late String? companyId = e['company_id']?.toString();
  late String taskType = '${e['task_type'] ?? 'In-House'}';
  late String callType = '${e['call_type'] ?? 'Demo'}';
  late String priority = '${e['priority'] ?? 'A'}';
  late String serviceType = '${e['service_type'] ?? widget.initialServiceType ?? 'Free'}';
  late String _productMode = (e['serial_number']?.toString().trim().isNotEmpty ?? false) ? 'serial' : 'all';

  List<String> taskTypes = const ['Telecall', 'Onsite Visit - Client Location', 'Onsite Visit - Third-Party Location', 'In-House'];
  List<String> callTypes = const ['Demo'];
  List<String> serviceTypes = const ['Free', 'Chargeable'];
  List<String> _cities = const [];
  List<Map<String, dynamic>> _companyContacts = const [];

  Map<String, dynamic>? lookup;
  bool looking = false;

  @override
  void initState() {
    super.initState();
    final api = widget.ctx.api;
    FormKit.options(api, 'technical_task.task_type', taskTypes).then((v) {
      if (!mounted) return;
      final merged = {...v, if (taskType.isNotEmpty) taskType}.toList();
      setState(() => taskTypes = merged);
    });
    FormKit.options(api, 'technical_task.service_type', serviceTypes).then((v) {
      if (!mounted) return;
      final merged = {...v, if (serviceType.isNotEmpty) serviceType}.toList();
      setState(() => serviceTypes = merged);
    });
    fetchLookup(widget.ctx, '/masters/call-types/lookup').then((rows) {
      final names = rows.map(lookupLabel).where((s) => s.isNotEmpty).toList();
      if (mounted && names.isNotEmpty) {
        setState(() {
          callTypes = {...names, if (callType.isNotEmpty) callType}.toList();
        });
      }
    });
    fetchCityOptions(widget.ctx).then((c) {
      if (mounted) setState(() => _cities = c);
    });
    if (companyId != null && companyId!.isNotEmpty) {
      _loadCompanyContacts(companyId!);
    }
  }

  @override
  void dispose() {
    for (final c in [
      company,
      city,
      model,
      serial,
      description,
      contactName,
      contactDesignation,
      contactPhone,
      charge,
      paymentTerms,
      remarks,
      tpLocation,
      tpName,
      tpPhone,
      tpCity,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get thirdParty => taskType.toLowerCase().contains('third');

  Future<void> _loadCompanyContacts(String id) async {
    final rows = await fetchLookup(widget.ctx, '/companies/$id/contacts');
    if (!mounted) return;
    setState(() {
      _companyContacts = rows.where((c) => '${c['person_name'] ?? ''}'.trim().isNotEmpty).toList();
    });
  }

  Future<void> _pickContact() async {
    if (_companyContacts.isEmpty) return;
    final picked = await showSearchPicker(
      context,
      title: 'Company contacts',
      rows: _companyContacts,
      labelOf: (c) {
        final name = '${c['person_name'] ?? ''}'.trim();
        final desig = '${c['designation'] ?? ''}'.trim();
        final phone = '${c['calling_number'] ?? c['whatsapp_number'] ?? ''}'.trim();
        return [name, if (desig.isNotEmpty) desig, if (phone.isNotEmpty) phone].join(' · ');
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      contactName.text = '${picked['person_name'] ?? ''}';
      if ('${picked['designation'] ?? ''}'.trim().isNotEmpty) {
        contactDesignation.text = '${picked['designation']}';
      }
      final phone = '${picked['calling_number'] ?? picked['whatsapp_number'] ?? ''}'.trim();
      if (phone.isNotEmpty) contactPhone.text = phone;
    });
  }

  Future<void> _pickCityInto(TextEditingController target, String label) async {
    if (_cities.isEmpty) return;
    final rows = [for (final c in _cities) {'name': c}];
    final picked = await showSearchPicker(context, title: label, rows: rows);
    if (picked != null && mounted) {
      target.text = '${picked['name'] ?? ''}';
    }
  }

  Future<void> _pickProduct() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ProductPickerSheet(ctx: widget.ctx, initial: model.text.trim()),
    );
    if (picked != null && picked.trim().isNotEmpty && mounted) {
      setState(() => model.text = picked.trim());
    }
  }

  Future<void> _lookupSerial() async {
    final s = serial.text.trim();
    if (s.isEmpty) return;
    setState(() => looking = true);
    try {
      final d = await widget.ctx.api.get('/technical-tasks/serial-lookup/${Uri.encodeComponent(s)}');
      final m = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
      Map<String, dynamic> info = {};
      if (m['machine_model'] != null || m['company_name'] != null || m['warranty_status'] != null) {
        info = Map<String, dynamic>.from(m);
      }
      for (final k in ['machine_info', 'info', 'warranty']) {
        if (m[k] is Map) info = {...info, ...Map<String, dynamic>.from(m[k] as Map)};
      }
      final past = m['past_tasks'] ?? m['history'] ?? m['tasks'];
      if (info.isEmpty && past is List && past.isNotEmpty && past.first is Map) {
        info = Map<String, dynamic>.from(past.first as Map);
      }
      setState(() {
        lookup = {...m, '_info': info};
        if (model.text.trim().isEmpty && info['machine_model'] != null) model.text = '${info['machine_model']}';
        if (company.text.trim().isEmpty && info['company_name'] != null) company.text = '${info['company_name']}';
        if (city.text.trim().isEmpty && info['city'] != null) city.text = '${info['city']}';
        if (contactName.text.trim().isEmpty && info['contact_person'] != null) contactName.text = '${info['contact_person']}';
        if (contactPhone.text.trim().isEmpty && info['contact_phone'] != null) contactPhone.text = '${info['contact_phone']}';
        if ('${info['warranty_status'] ?? ''}'.toUpperCase() == 'UNDER_WARRANTY' && !_isEdit) {
          serviceType = 'Free';
        }
      });
    } on ApiException catch (e) {
      setState(() => lookup = {'_error': e.message});
    } finally {
      if (mounted) setState(() => looking = false);
    }
  }

  Future<void> _pickCompany() async {
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CompanyPickerSheet(ctx: widget.ctx),
    );
    if (picked == null) return;
    final id = '${picked['id'] ?? ''}';
    setState(() {
      companyId = id.isEmpty ? null : id;
      company.text = '${picked['company_name'] ?? ''}';
      if (contactName.text.trim().isEmpty) contactName.text = '${picked['contact_full_name'] ?? ''}';
      if (contactPhone.text.trim().isEmpty) contactPhone.text = '${picked['contact_calling_number'] ?? ''}';
      if (contactDesignation.text.trim().isEmpty) contactDesignation.text = '${picked['contact_designation'] ?? ''}';
      if (city.text.trim().isEmpty) city.text = '${picked['town'] ?? picked['district'] ?? ''}';
    });
    if (id.isNotEmpty) _loadCompanyContacts(id);
  }

  Future<void> _save() async {
    var finalModel = model.text.trim();
    if (finalModel.isEmpty && _productMode == 'serial' && serial.text.trim().isNotEmpty) {
      finalModel = serial.text.trim();
    }
    if (finalModel.isEmpty) {
      throw ApiException(message: _productMode == 'serial' ? 'Look up or enter a Machine Serial Number.' : 'Machine & Model is required.');
    }
    if (thirdParty && tpLocation.text.trim().isEmpty && tpCity.text.trim().isEmpty) {
      throw ApiException(message: 'Third-party location or city is required for third-party onsite visits.');
    }
    if (serviceType == 'Chargeable') {
      final amt = double.tryParse(charge.text.trim());
      if (amt == null || amt <= 0) {
        throw ApiException(message: 'Service charge greater than 0 is required for chargeable tasks.');
      }
      if (paymentTerms.text.trim().isEmpty) {
        throw ApiException(message: 'Payment terms are required for chargeable tasks.');
      }
    }

    final today = Fmt.apiDate(DateTime.now());
    final body = <String, dynamic>{
      'company_name': company.text.trim(),
      if (companyId != null) 'company_id': companyId,
      'city': city.text.trim(),
      'task_type': taskType,
      'call_type': callType,
      'priority': priority,
      'machine_model': finalModel,
      'serial_number': FormKit.v(serial),
      'task_description': description.text.trim(),
      'contact_person_name': FormKit.v(contactName),
      'contact_designation': FormKit.v(contactDesignation),
      'contact_phone': FormKit.v(contactPhone),
      'service_type': serviceType,
      'service_charge': serviceType == 'Chargeable' ? double.tryParse(charge.text.trim()) : null,
      'payment_terms': serviceType == 'Chargeable' ? FormKit.v(paymentTerms) : null,
      'creator_remarks': FormKit.v(remarks),
      'third_party': thirdParty ? FormKit.v(tpLocation) : null,
      'third_party_contact_name': thirdParty ? FormKit.v(tpName) : null,
      'third_party_contact_phone': thirdParty ? FormKit.v(tpPhone) : null,
      'third_party_city': thirdParty ? FormKit.v(tpCity) : null,
    };

    if (_isEdit) {
      if (e['version'] != null) body['version'] = e['version'];
      await widget.ctx.api.patch('/technical-tasks/${e['id']}', body: body);
    } else {
      body.removeWhere((_, v) => v == null);
      body['status'] = 'Pending';
      body['created_by_name'] = widget.ctx.profile?.bestName;
      body['task_created_date'] = today;
      await widget.ctx.api.post('/technical-tasks', body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = lookup?['_info'] is Map ? lookup!['_info'] as Map : const {};
    final past = lookup?['past_tasks'];
    return FormPage(
      title: _isEdit ? 'Edit technical task' : 'New technical task',
      saveLabel: _isEdit ? 'Save changes' : 'Create task',
      onSave: _save,
      children: [
        FormKit.section('Machine & product'),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'all', icon: Icon(Icons.inventory_2_outlined), label: Text('All products')),
              ButtonSegment(value: 'serial', icon: Icon(Icons.qr_code_scanner), label: Text('By serial no.')),
            ],
            selected: {_productMode},
            onSelectionChanged: (s) => setState(() {
              _productMode = s.first;
              if (_productMode == 'all') lookup = null;
            }),
          ),
        ),
        if (_productMode == 'serial') ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(serial, 'Serial number', required: true)),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: OutlinedButton(
                style: inlineOutlinedStyle(minimumSize: const Size(84, 44)),
                onPressed: looking ? null : _lookupSerial,
                child: looking ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Look up'),
              ),
            ),
          ]),
          if (lookup?['_error'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('${lookup!['_error']}', style: const TextStyle(color: AppColors.danger)),
            ),
          if (info['warranty_status'] != null || info['invoice_number'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                if (info['warranty_status'] != null)
                  Text(
                    'Warranty: ${Fmt.label('${info['warranty_status']}'.toLowerCase())}${info['warranty_end_date'] != null ? ' (ends ${Fmt.date(info['warranty_end_date'])})' : ''}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: '${info['warranty_status']}'.toUpperCase().contains('OUT') ||
                              '${info['warranty_status']}'.toUpperCase().contains('VOID') ||
                              '${info['warranty_status']}'.toUpperCase().contains('EXPIRED')
                          ? AppColors.danger
                          : AppColors.success,
                    ),
                  ),
                if (info['invoice_number'] != null)
                  Text(
                    'Invoice ${info['invoice_number']}${info['invoice_date'] != null ? ' (${Fmt.date(info['invoice_date'])})' : ''}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.slate600),
                  ),
              ]),
            ),
          if (past is List && past.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'Past service: ${past.whereType<Map>().take(3).map((t) => '${Fmt.date(t['task_created_date'])} ${t['call_type'] ?? ''} (${t['status'] ?? ''})').join(' · ')}',
                style: const TextStyle(fontSize: 12.5, color: AppColors.slate600),
              ),
            ),
        ],
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(model, 'Machine & model', required: _productMode == 'all')),
          IconButton(tooltip: 'Search products', onPressed: _pickProduct, icon: const Icon(Icons.search)),
        ]),
        if (_productMode == 'all') FormKit.text(serial, 'Serial number (optional)'),

        FormKit.section('Customer'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: FormKit.text(
              company,
              'Company',
              required: true,
              onChanged: (_) {
                companyId = null;
                if (_companyContacts.isNotEmpty) setState(() => _companyContacts = const []);
              },
            ),
          ),
          IconButton(tooltip: 'Pick from Companies', onPressed: _pickCompany, icon: const Icon(Icons.business_outlined)),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(city, 'City', required: true)),
          if (_cities.isNotEmpty)
            IconButton(tooltip: 'Pick city', onPressed: () => _pickCityInto(city, 'City'), icon: const Icon(Icons.location_city_outlined)),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(contactName, 'Contact person')),
          if (_companyContacts.isNotEmpty)
            IconButton(tooltip: 'Pick company contact', onPressed: _pickContact, icon: const Icon(Icons.contacts_outlined)),
        ]),
        FormKit.text(contactDesignation, 'Designation'),
        FormKit.text(contactPhone, 'Contact phone', required: true, keyboard: TextInputType.phone),

        FormKit.section('Task'),
        FormKit.dropdown<String>('Task type', taskType, {for (final t in taskTypes) t: t}, (v) => setState(() => taskType = v ?? taskType), required: true),
        if (thirdParty) ...[
          FormKit.text(tpLocation, 'Third-party location / name', required: true),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(tpCity, 'Third-party city', required: true)),
            if (_cities.isNotEmpty)
              IconButton(
                tooltip: 'Pick third-party city',
                onPressed: () => _pickCityInto(tpCity, 'Third-party city'),
                icon: const Icon(Icons.location_city_outlined),
              ),
          ]),
          FormKit.text(tpName, 'Third-party contact person'),
          FormKit.text(tpPhone, 'Third-party contact phone', keyboard: TextInputType.phone),
        ],
        FormKit.dropdown<String>('Call type', callType, {for (final t in callTypes) t: t}, (v) => setState(() => callType = v ?? callType), required: true),
        FormKit.dropdown<String>('Priority', priority, const {'A': 'A', 'B': 'B'}, (v) => setState(() => priority = v ?? 'A')),
        FormKit.text(description, 'Problem / nature of complain', required: true, lines: 3),
        FormKit.dropdown<String>('Service type', serviceType, {for (final t in serviceTypes) t: t}, (v) => setState(() => serviceType = v ?? serviceType), required: true),
        if (serviceType == 'Chargeable') ...[
          FormKit.text(charge, 'Service charge', required: true, keyboard: const TextInputType.numberWithOptions(decimal: true), prefix: '₹ '),
          FormKit.text(paymentTerms, 'Payment terms', required: true),
        ],
        FormKit.text(remarks, 'Creator remarks', lines: 2),
      ],
    );
  }
}

/// Product master lookup sheet (`GET /masters/products?status=active&is_active=true&search=`)
/// with support for using custom typed text when a product isn't in the master list.
class ProductPickerSheet extends StatefulWidget {
  const ProductPickerSheet({super.key, required this.ctx, required this.initial});
  final ErpContext ctx;
  final String initial;

  @override
  State<ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends State<ProductPickerSheet> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initial);
  List<String> _items = const [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _search(widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final rows = await fetchLookup(
        widget.ctx,
        '/masters/products',
        query: {'status': 'active', 'is_active': true, if (q.trim().isNotEmpty) 'search': q.trim(), 'limit': 50},
      );
      if (mounted) {
        setState(() {
          _items = rows
              .map((r) => '${r['product_name'] ?? r['name'] ?? ''}'.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList();
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _ctrl.text.trim();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(children: [
              const Expanded(child: Text('Select machine & model', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
              if (q.isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.pop(context, q),
                  child: const Text('Use typed'),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Search product or type custom model…', prefixIcon: Icon(Icons.search), isDense: true),
              onChanged: _search,
            ),
          ),
          if (_loading) const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator(minHeight: 2)),
          Expanded(
            child: ListView(children: [
              if (q.isNotEmpty && !_items.any((x) => x.toLowerCase() == q.toLowerCase()))
                ListTile(
                  leading: const Icon(Icons.add_circle_outline),
                  title: Text('Use "$q"'),
                  onTap: () => Navigator.pop(context, q),
                ),
              for (final p in _items)
                ListTile(
                  title: Text(p),
                  onTap: () => Navigator.pop(context, p),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Searchable company picker (`GET /companies?search=`) used by the technical-task and lead forms.
class CompanyPickerSheet extends StatefulWidget {
  const CompanyPickerSheet({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CompanyPickerSheet> createState() => _CompanyPickerSheetState();
}

class _CompanyPickerSheetState extends State<CompanyPickerSheet> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = false;

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final p = await widget.ctx.api.getPage<Map<String, dynamic>>('/companies', parse: (m) => m, pageSize: 20, query: {'search': q});
      if (mounted) setState(() => _rows = p.items);
    } on ApiException {
      // keep previous
    } finally {
      if (mounted) setState(() => _loading = false);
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
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'Search company', prefixIcon: Icon(Icons.search), isDense: true), onChanged: _search),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(children: [
                for (final c in _rows)
                  ListTile(
                    title: Text('${c['company_name'] ?? ''}'),
                    subtitle: Text([c['contact_full_name'], c['contact_calling_number'], c['district']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                    onTap: () => Navigator.pop(context, c),
                  ),
              ]),
            ),
          ]),
        ),
      );
}
