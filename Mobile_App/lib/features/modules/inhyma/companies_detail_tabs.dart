import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import 'companies_helpers.dart';

/// Opens the Add/Edit Company Contact form matching web fields:
/// Salutation, Person name, Designation, Handling territory, Country (with phone code),
/// Calling, WhatsApp (Same as calling defaulted ON for new), WeChat, Email,
/// Birth Date (with live computed Age), Anniversary Date, and Primary toggle.
Future<bool> openCompanyContactForm(
  BuildContext context, {
  required ErpContext ctx,
  required String companyId,
  required CompanyLookups lookups,
  String? defaultCountryId,
  Map<String, dynamic>? existing,
}) async {
  final isNew = existing == null;
  var salutation = () {
    final s = '${existing?['salutation'] ?? ''}'.trim();
    if (s.isEmpty) return 'Mr.';
    for (final opt in defaultSalutations) {
      if (opt.toLowerCase() == s.toLowerCase() || opt.replaceAll('.', '').toLowerCase() == s.replaceAll('.', '').toLowerCase()) {
        return opt;
      }
    }
    return s;
  }();
  final name = TextEditingController(text: existing?['person_name']?.toString());
  final desig = TextEditingController(text: existing?['designation']?.toString());
  final territory = TextEditingController(text: existing?['handling_territory']?.toString());
  final calling = TextEditingController(text: existing?['calling_number']?.toString());
  final whatsapp = TextEditingController(text: existing?['whatsapp_number']?.toString());
  final wechat = TextEditingController(text: existing?['wechat_number']?.toString());
  final email = TextEditingController(text: existing?['email']?.toString());
  var countryId = existing?['country_id']?.toString() ?? defaultCountryId;
  var birth = Fmt.parseDate(existing?['birth_date']);
  var anniv = Fmt.parseDate(existing?['anniversary_date']);
  var isPrimary = existing?['is_primary'] == true;
  var sameAsCalling = isNew;

  String phoneCodeFor(String? id) {
    if (id == null) return '';
    for (final c in lookups.countries) {
      if ('${c['id']}' == id) {
        final code = '${c['phone_code'] ?? ''}'.trim();
        if (code.isNotEmpty) return code.startsWith('+') ? code : '+$code';
      }
    }
    return '';
  }

  String dmy(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
    builder: (_) => StatefulBuilder(
      builder: (c, setS) {
        final code = phoneCodeFor(countryId);
        final birthAge = birth == null ? null : computeContactAge(dmy(birth!));
        final countryMap = lookups.asIdMap(lookups.countries);
        return FormPage(
          title: isNew ? 'Add contact' : 'Edit contact',
          onSave: () async {
            final em = email.text.trim();
            if (em.isNotEmpty && !isValidCompanyEmail(em)) {
              throw ApiException(message: '"$em" is not a valid email address.');
            }
            final body = <String, dynamic>{
              'salutation': salutation,
              'person_name': name.text.trim(),
              'designation': FormKit.v(desig),
              'handling_territory': FormKit.v(territory),
              'country_id': countryId,
              'calling_number': FormKit.v(calling),
              'whatsapp_number': FormKit.v(whatsapp),
              'wechat_number': FormKit.v(wechat),
              'email': em.isEmpty ? null : em,
              if (birth != null) 'birth_date': dmy(birth!),
              if (anniv != null) 'anniversary_date': dmy(anniv!),
              'is_primary': isPrimary,
            }..removeWhere((_, v) => v == null);
            if (isNew) {
              await ctx.api.post('/companies/$companyId/contacts', body: body);
            } else {
              await ctx.api.patch('/companies/$companyId/contacts/${existing['id']}', body: body);
            }
          },
          children: [
            FormKit.dropdown<String>(
              'Salutation',
              salutation,
              {for (final s in {...defaultSalutations, salutation}) s: s},
              (v) => setS(() => salutation = v ?? 'Mr.'),
            ),
            FormKit.text(name, 'Person name', required: true),
            FormKit.text(desig, 'Designation'),
            FormKit.text(territory, 'Handling territory'),
            if (countryMap.isNotEmpty)
              FormKit.dropdown<String>(
                'Country',
                countryMap.containsKey(countryId) ? countryId : null,
                countryMap,
                (v) => setS(() => countryId = v),
              ),
            FormKit.text(
              calling,
              code.isEmpty ? 'Calling number' : 'Calling number ($code)',
              keyboard: TextInputType.phone,
              onChanged: (v) {
                if (sameAsCalling) whatsapp.text = v;
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('WhatsApp same as calling', style: TextStyle(fontSize: 13.5)),
              value: sameAsCalling,
              onChanged: (v) => setS(() {
                sameAsCalling = v;
                if (v) whatsapp.text = calling.text;
              }),
            ),
            FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone),
            FormKit.text(wechat, 'WeChat number'),
            FormKit.text(email, 'Email', keyboard: TextInputType.emailAddress),
            FormKit.date(c, 'Birth date', birth, (d) => setS(() => birth = d), first: DateTime(1940), last: DateTime.now()),
            if (birthAge != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Age (computed from birth date)', isDense: true),
                  child: Text('$birthAge Years', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            FormKit.date(c, 'Anniversary date', anniv, (d) => setS(() => anniv = d), first: DateTime(1950), last: DateTime.now()),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Primary contact'),
              value: isPrimary,
              onChanged: (v) => setS(() => isPrimary = v),
            ),
          ],
        );
      },
    ),
  ));

  for (final ctrl in [name, desig, territory, calling, whatsapp, wechat, email]) {
    ctrl.dispose();
  }
  return ok == true;
}

/// Company Leads tab matching `Companies.tsx` TAB 3 (`GET /leads?company_name=...`, `POST /leads`).
class CompanyLeadsTab extends StatefulWidget {
  const CompanyLeadsTab({
    super.key,
    required this.ctx,
    required this.company,
    required this.lookups,
    required this.access,
  });

  final ErpContext ctx;
  final Map<String, dynamic> company;
  final CompanyLookups lookups;
  final CompanyAccess access;

  @override
  State<CompanyLeadsTab> createState() => _CompanyLeadsTabState();
}

class _CompanyLeadsTabState extends State<CompanyLeadsTab> {
  List<Map<String, dynamic>> _leads = const [];
  bool _loading = true;
  String? _error;

  String get _companyName => '${widget.company['company_name'] ?? ''}'.trim();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.access.canViewLeads || _companyName.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.ctx.api.get('/leads', query: {'company_name': _companyName, 'limit': 100});
      final raw = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
      if (mounted) {
        setState(() => _leads = (raw as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddLead() async {
    final emails = widget.company['emails'] is List ? (widget.company['emails'] as List) : const [];
    final contactPerson = TextEditingController(text: '${widget.company['contact_full_name'] ?? ''}');
    final phone = TextEditingController(text: '${widget.company['contact_calling_number'] ?? widget.company['contact_whatsapp_number'] ?? ''}');
    final email = TextEditingController(text: emails.isNotEmpty ? '${emails.first}' : '');
    final requirements = TextEditingController(text: widget.company['products_interested'] is List
        ? (widget.company['products_interested'] as List).join(', ')
        : '${widget.company['products_interested'] ?? ''}');
    var callType = 'Telecall';
    var priority = 'B';
    var leadStatus = 'New';
    var allottedTo = widget.lookups.salesPersonName(widget.company['sales_person_id']) ?? '';
    var saving = false;
    String? err;

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Add Lead for $_companyName', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 12),
                if (err != null) ...[ErrorBanner(err!), const SizedBox(height: 10)],
                FormKit.text(contactPerson, 'Contact person'),
                FormKit.text(phone, 'Phone', keyboard: TextInputType.phone),
                FormKit.text(email, 'Email', keyboard: TextInputType.emailAddress),
                FormKit.dropdown<String>(
                  'Call type',
                  callType,
                  const {
                    'Telecall': 'Telecall',
                    'Physical Visit': 'Physical Visit',
                    'WhatsApp': 'WhatsApp',
                    'Email': 'Email',
                    'Incoming Inquiry': 'Incoming Inquiry',
                  },
                  (v) => setS(() => callType = v ?? 'Telecall'),
                ),
                Row(children: [
                  Expanded(
                    child: FormKit.dropdown<String>(
                      'Priority',
                      priority,
                      const {'A': 'A (High)', 'B': 'B (Medium)', 'C': 'C (Low)'},
                      (v) => setS(() => priority = v ?? 'B'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FormKit.dropdown<String>(
                      'Status',
                      leadStatus,
                      const {
                        'New': 'New',
                        'Contacted': 'Contacted',
                        'In Discussion': 'In Discussion',
                        'Qualified': 'Qualified',
                        'Won': 'Won',
                        'Loss': 'Loss',
                      },
                      (v) => setS(() => leadStatus = v ?? 'New'),
                    ),
                  ),
                ]),
                FormKit.text(requirements, 'Requirements', lines: 3),
                const SizedBox(height: 4),
                FilledButton(
                  style: inlineFilledStyle(minimumSize: const Size.fromHeight(46)),
                  onPressed: saving
                      ? null
                      : () async {
                          setS(() {
                            saving = true;
                            err = null;
                          });
                          try {
                            final stateName = widget.lookups.nameById(widget.lookups.states, widget.company['state_id']);
                            final cityName = widget.lookups.nameById(widget.lookups.cities, widget.company['city_id']);
                            await widget.ctx.api.post('/leads', body: {
                              'company_name': _companyName,
                              'business_type': widget.company['company_type'],
                              'contact_person': FormKit.v(contactPerson),
                              'contact_phone': FormKit.v(phone),
                              'contact_email': FormKit.v(email),
                              'call_type': callType,
                              'priority': priority,
                              'lead_status': leadStatus,
                              'requirements': FormKit.v(requirements),
                              if (allottedTo.isNotEmpty) 'allotted_to': allottedTo,
                              'address': widget.company['address'],
                              'area': widget.company['area'],
                              'state': stateName,
                              'district': widget.company['district'],
                              'city': cityName ?? widget.company['town'],
                            }..removeWhere((_, v) => v == null));
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx, true);
                          } on ApiException catch (e) {
                            if (sheetCtx.mounted) setS(() => err = e.message);
                          } finally {
                            if (sheetCtx.mounted) setS(() => saving = false);
                          }
                        },
                  child: saving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Save Lead'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );

    for (final c in [contactPerson, phone, email, requirements]) {
      c.dispose();
    }
    if (created == true) {
      if (mounted) showSnack(context, 'Lead created.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.access.canViewLeads) {
      return const EmptyState(
        icon: Icons.lock_outline,
        title: 'Leads access restricted',
        message: 'You need CRM Leads view permission to inspect company leads.',
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ErrorBanner(_error!),
          const SizedBox(height: 12),
          OutlinedButton(style: inlineOutlinedStyle(), onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Row(children: [
          Expanded(
            child: Text('Company Leads (${_leads.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          if (widget.access.canCreateLeads)
            FilledButton.icon(
              style: inlineFilledStyle(),
              onPressed: _openAddLead,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add Lead'),
            ),
        ]),
      ),
      Expanded(
        child: _leads.isEmpty
            ? RefreshIndicator(
                onRefresh: _load,
                child: ListView(children: const [
                  SizedBox(height: 80),
                  EmptyState(icon: Icons.track_changes_outlined, title: noDataText, message: 'No leads recorded yet'),
                ]),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: _leads.length,
                  itemBuilder: (_, i) {
                    final l = _leads[i];
                    return RecordCard(
                      title: '${l['contact_person'] ?? _companyName}',
                      trailing: StatusChip('${l['lead_status'] ?? 'New'}'),
                      lines: [
                        if ('${l['requirements'] ?? ''}'.trim().isNotEmpty)
                          MetaLine(Icons.notes_outlined, '${l['requirements']}'),
                        if ('${l['contact_phone'] ?? ''}'.trim().isNotEmpty)
                          MetaLine(Icons.call_outlined, '${l['contact_phone']}'),
                        MetaLine(
                          Icons.event_outlined,
                          [
                            if (l['call_type'] != null) '${l['call_type']}',
                            if (l['priority'] != null) 'Priority ${l['priority']}',
                            if (l['allotted_to'] != null) '${l['allotted_to']}',
                            Fmt.date(l['added_on'] ?? l['created_at']),
                          ].where((s) => s.isNotEmpty && s != '-').join(' · '),
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

/// Company Call Logs & Follow-ups tab matching `Companies.tsx` TAB 4 (`GET /follow-ups?company_name=...`, `POST /follow-ups`).
class CompanyCallLogsTab extends StatefulWidget {
  const CompanyCallLogsTab({
    super.key,
    required this.ctx,
    required this.company,
    required this.lookups,
    required this.access,
  });

  final ErpContext ctx;
  final Map<String, dynamic> company;
  final CompanyLookups lookups;
  final CompanyAccess access;

  @override
  State<CompanyCallLogsTab> createState() => _CompanyCallLogsTabState();
}

class _CompanyCallLogsTabState extends State<CompanyCallLogsTab> {
  List<Map<String, dynamic>> _logs = const [];
  bool _loading = true;
  String? _error;

  String get _companyName => '${widget.company['company_name'] ?? ''}'.trim();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.access.canViewLeads || _companyName.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.ctx.api.get('/follow-ups', query: {'company_name': _companyName, 'limit': 100});
      final raw = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
      if (mounted) {
        setState(() => _logs = (raw as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddCallLog() async {
    final defaultPerson = widget.lookups.salesPersonName(widget.company['sales_person_id']) ?? widget.ctx.profile?.bestName ?? '';
    final marketingPerson = TextEditingController(text: defaultPerson);
    final callCategory = TextEditingController(text: 'Follow-up');
    final feedback = TextEditingController();
    var callType = 'Telecall';
    var currentStatus = 'New';
    DateTime? followupDate;
    var saving = false;
    String? err;

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheetCtx).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('Record Call Log for $_companyName', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 12),
                if (err != null) ...[ErrorBanner(err!), const SizedBox(height: 10)],
                FormKit.dropdown<String>(
                  'Call type',
                  callType,
                  const {'Telecall': 'Telecall', 'Physical Visit': 'Physical Visit', 'WhatsApp': 'WhatsApp', 'Email': 'Email'},
                  (v) => setS(() => callType = v ?? 'Telecall'),
                ),
                FormKit.text(marketingPerson, 'Marketing person'),
                FormKit.text(callCategory, 'Category / Purpose'),
                FormKit.date(sheetCtx, 'Next follow-up date', followupDate, (d) => setS(() => followupDate = d), first: DateTime(2020), last: DateTime(2035)),
                FormKit.dropdown<String>(
                  'Status',
                  currentStatus,
                  const {'New': 'New', 'Ongoing': 'Ongoing', 'Qualified': 'Qualified', 'Won': 'Won', 'Loss': 'Loss'},
                  (v) => setS(() => currentStatus = v ?? 'New'),
                ),
                FormKit.text(feedback, 'Discussion & feedback', lines: 3),
                const SizedBox(height: 4),
                FilledButton(
                  style: inlineFilledStyle(minimumSize: const Size.fromHeight(46)),
                  onPressed: saving
                      ? null
                      : () async {
                          setS(() {
                            saving = true;
                            err = null;
                          });
                          try {
                            final emails = widget.company['emails'] is List ? (widget.company['emails'] as List) : const [];
                            await widget.ctx.api.post('/follow-ups', body: {
                              'company_name': _companyName,
                              'contact_person': widget.company['contact_full_name'],
                              'contact_phone': widget.company['contact_calling_number'] ?? widget.company['contact_whatsapp_number'],
                              'contact_email': emails.isNotEmpty ? '${emails.first}' : null,
                              'call_type': callType,
                              'marketing_person': FormKit.v(marketingPerson),
                              'call_category': FormKit.v(callCategory) ?? 'Follow-up',
                              'feedback': FormKit.v(feedback),
                              if (followupDate != null) 'followup_date': Fmt.apiDate(followupDate!),
                              'current_status': currentStatus,
                              'lead_status': currentStatus,
                            }..removeWhere((_, v) => v == null));
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx, true);
                          } on ApiException catch (e) {
                            if (sheetCtx.mounted) setS(() => err = e.message);
                          } finally {
                            if (sheetCtx.mounted) setS(() => saving = false);
                          }
                        },
                  child: saving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Save Call Log'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );

    for (final c in [marketingPerson, callCategory, feedback]) {
      c.dispose();
    }
    if (created == true) {
      if (mounted) showSnack(context, 'Call log saved.');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.access.canViewLeads) {
      return const EmptyState(
        icon: Icons.lock_outline,
        title: 'Call logs access restricted',
        message: 'You need CRM Leads view permission to inspect company call logs.',
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ErrorBanner(_error!),
          const SizedBox(height: 12),
          OutlinedButton(style: inlineOutlinedStyle(), onPressed: _load, child: const Text('Retry')),
        ]),
      );
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Row(children: [
          Expanded(
            child: Text('Call Logs & Follow-ups (${_logs.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          if (widget.access.canCreateLeads)
            FilledButton.icon(
              style: inlineFilledStyle(),
              onPressed: _openAddCallLog,
              icon: const Icon(Icons.add_call, size: 18),
              label: const Text('Add Call Log'),
            ),
        ]),
      ),
      Expanded(
        child: _logs.isEmpty
            ? RefreshIndicator(
                onRefresh: _load,
                child: ListView(children: const [
                  SizedBox(height: 80),
                  EmptyState(icon: Icons.call_outlined, title: noDataText, message: 'No call logs recorded yet'),
                ]),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: _logs.length,
                  itemBuilder: (_, i) {
                    final log = _logs[i];
                    final nextDate = log['followup_date']?.toString();
                    return RecordCard(
                      title: '${log['call_type'] ?? 'Telecall'} · ${log['call_category'] ?? log['category'] ?? 'Follow-up'}',
                      trailing: StatusChip('${log['current_status'] ?? log['lead_status'] ?? 'New'}'),
                      lines: [
                        if ('${log['feedback'] ?? log['notes'] ?? ''}'.trim().isNotEmpty)
                          MetaLine(Icons.chat_bubble_outline, '${log['feedback'] ?? log['notes']}'),
                        if ('${log['marketing_person'] ?? ''}'.trim().isNotEmpty)
                          MetaLine(Icons.person_outline, '${log['marketing_person']}'),
                        MetaLine(
                          Icons.event_outlined,
                          [
                            'Logged ${Fmt.date(log['added_on'] ?? log['created_at'])}',
                            if (nextDate != null && nextDate.isNotEmpty) 'Next: ${Fmt.date(nextDate)}',
                          ].join(' · '),
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}

/// Clickable helper for opening Visit Media / web links from Company Detail.
void launchCompanyExternalUrl(String url, String apiBase) {
  final raw = url.trim();
  if (raw.isEmpty) return;
  if (raw.startsWith('/')) {
    openFileUrl(apiBase, raw);
    return;
  }
  final uri = Uri.tryParse(normalizeWebsite(raw) ?? raw);
  if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
}
