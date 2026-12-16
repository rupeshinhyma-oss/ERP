import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../auth/state/session_state.dart';

/// New or edit technical task (`POST /technical-tasks` / `PATCH /technical-tasks/{id}`).
class TechnicalTaskFormScreen extends StatefulWidget {
  const TechnicalTaskFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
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
  late final tpName = TextEditingController(text: e['third_party_contact_name']?.toString());
  late final tpPhone = TextEditingController(text: e['third_party_contact_phone']?.toString());
  late final tpCity = TextEditingController(text: e['third_party_city']?.toString());
  late String? companyId = e['company_id']?.toString();
  late String taskType = '${e['task_type'] ?? 'In-House'}';
  late String callType = '${e['call_type'] ?? 'Demo'}';
  late String priority = '${e['priority'] ?? 'A'}';
  late String serviceType = '${e['service_type'] ?? 'Free'}';
  List<String> taskTypes = const ['Telecall', 'Onsite Visit - Client Location', 'Onsite Visit - Third-Party Location', 'In-House'];
  List<String> callTypes = const ['Demo'];
  List<String> serviceTypes = const ['Free', 'Chargeable'];
  Map<String, dynamic>? lookup;
  bool looking = false;

  @override
  void initState() {
    super.initState();
    final api = widget.ctx.api;
    FormKit.options(api, 'technical_task.task_type', taskTypes).then((v) => mounted ? setState(() => taskTypes = v) : null);
    FormKit.options(api, 'technical_task.service_type', serviceTypes).then((v) => mounted ? setState(() => serviceTypes = v) : null);
    api.get('/masters/call-types/lookup').then((d) {
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      final names = (list as List).whereType<Map>().map((c) => '${c['name']}').where((s) => s.isNotEmpty).toList();
      if (mounted && names.isNotEmpty) setState(() => callTypes = names);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [company, city, model, serial, description, contactName, contactDesignation, contactPhone, charge, paymentTerms, remarks, tpName, tpPhone, tpCity]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get thirdParty => taskType.toLowerCase().contains('third');

  Future<void> _lookupSerial() async {
    final s = serial.text.trim();
    if (s.isEmpty) return;
    setState(() => looking = true);
    try {
      final d = await widget.ctx.api.get('/technical-tasks/serial-lookup/${Uri.encodeComponent(s)}');
      final m = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
      Map<String, dynamic> info = {};
      for (final k in ['machine_info', 'info', 'warranty']) {
        if (m[k] is Map) info = {...info, ...Map<String, dynamic>.from(m[k] as Map)};
      }
      final past = (m['past_tasks'] ?? m['history'] ?? m['tasks']);
      if (info.isEmpty && past is List && past.isNotEmpty && past.first is Map) info = Map<String, dynamic>.from(past.first as Map);
      setState(() {
        lookup = {...m, '_info': info};
        if (model.text.isEmpty && info['machine_model'] != null) model.text = '${info['machine_model']}';
        if (company.text.isEmpty && info['company_name'] != null) company.text = '${info['company_name']}';
        if (city.text.isEmpty && info['city'] != null) city.text = '${info['city']}';
        if (contactName.text.isEmpty && info['contact_person'] != null) contactName.text = '${info['contact_person']}';
        if (contactPhone.text.isEmpty && info['contact_phone'] != null) contactPhone.text = '${info['contact_phone']}';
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
    setState(() {
      companyId = '${picked['id']}';
      company.text = '${picked['company_name'] ?? ''}';
      if (contactName.text.isEmpty) contactName.text = '${picked['contact_full_name'] ?? ''}';
      if (contactPhone.text.isEmpty) contactPhone.text = '${picked['contact_calling_number'] ?? ''}';
      if (contactDesignation.text.isEmpty) contactDesignation.text = '${picked['contact_designation'] ?? ''}';
      if (city.text.isEmpty) city.text = '${picked['town'] ?? picked['district'] ?? ''}';
    });
  }

  Future<void> _save() async {
    final today = Fmt.apiDate(DateTime.now());
    final body = <String, dynamic>{
      'company_name': company.text.trim(),
      if (companyId != null) 'company_id': companyId,
      'city': city.text.trim(),
      'task_type': taskType,
      'call_type': callType,
      'priority': priority,
      'machine_model': model.text.trim(),
      'serial_number': FormKit.v(serial),
      'task_description': description.text.trim(),
      'contact_person_name': FormKit.v(contactName),
      'contact_designation': FormKit.v(contactDesignation),
      'contact_phone': FormKit.v(contactPhone),
      'service_type': serviceType,
      'service_charge': serviceType == 'Chargeable' ? double.tryParse(charge.text.trim()) : null,
      'payment_terms': serviceType == 'Chargeable' ? FormKit.v(paymentTerms) : null,
      'creator_remarks': FormKit.v(remarks),
      'third_party': thirdParty ? 'Yes' : 'No',
      if (thirdParty) ...{
        'third_party_contact_name': FormKit.v(tpName),
        'third_party_contact_phone': FormKit.v(tpPhone),
        'third_party_city': FormKit.v(tpCity),
      },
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
        FormKit.section('Machine'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(serial, 'Serial number')),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(onPressed: looking ? null : _lookupSerial, child: looking ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Look up')),
          ),
        ]),
        if (lookup?['_error'] != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('${lookup!['_error']}', style: const TextStyle(color: AppColors.danger))),
        if (info['warranty_status'] != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Warranty: ${Fmt.label('${info['warranty_status']}'.toLowerCase())} (ends ${Fmt.date(info['warranty_end_date'])})',
                style: TextStyle(color: '${info['warranty_status']}'.toUpperCase().contains('OUT') || '${info['warranty_status']}'.toUpperCase().contains('VOID') ? AppColors.danger : AppColors.success)),
          ),
        if (past is List && past.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('Past service: ${past.whereType<Map>().take(3).map((t) => '${Fmt.date(t['task_created_date'])} ${t['call_type'] ?? ''} (${t['status'] ?? ''})').join(' · ')}',
                style: const TextStyle(fontSize: 12.5, color: AppColors.slate600)),
          ),
        FormKit.text(model, 'Machine model', required: true),
        FormKit.section('Customer'),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(company, 'Company', required: true, onChanged: (_) => companyId = null)),
          IconButton(tooltip: 'Pick from Companies', onPressed: _pickCompany, icon: const Icon(Icons.search)),
        ]),
        FormKit.text(city, 'City', required: true),
        FormKit.text(contactName, 'Contact person'),
        FormKit.text(contactDesignation, 'Designation'),
        FormKit.text(contactPhone, 'Contact phone', keyboard: TextInputType.phone),
        FormKit.section('Task'),
        FormKit.dropdown<String>('Task type', taskType, {for (final t in taskTypes) t: t}, (v) => setState(() => taskType = v ?? taskType)),
        if (thirdParty) ...[
          FormKit.text(tpName, 'Third-party contact'),
          FormKit.text(tpPhone, 'Third-party phone', keyboard: TextInputType.phone),
          FormKit.text(tpCity, 'Third-party city'),
        ],
        FormKit.dropdown<String>('Call type', callType, {for (final t in callTypes) t: t}, (v) => setState(() => callType = v ?? callType)),
        FormKit.dropdown<String>('Priority', priority, const {'A': 'A', 'B': 'B'}, (v) => setState(() => priority = v ?? 'A')),
        FormKit.text(description, 'Problem / task description', lines: 3),
        FormKit.dropdown<String>('Service type', serviceType, {for (final t in serviceTypes) t: t}, (v) => setState(() => serviceType = v ?? serviceType)),
        if (serviceType == 'Chargeable') ...[
          FormKit.text(charge, 'Service charge', keyboard: const TextInputType.numberWithOptions(decimal: true), prefix: '₹ '),
          FormKit.text(paymentTerms, 'Payment terms'),
        ],
        FormKit.text(remarks, 'Creator remarks', lines: 2),
      ],
    );
  }
}

/// Searchable company picker (GET /companies?search=) used by the technical-task and lead forms.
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
