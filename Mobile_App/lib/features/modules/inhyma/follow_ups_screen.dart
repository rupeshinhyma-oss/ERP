import 'package:flutter/material.dart';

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
import 'forms/technical_task_form.dart';

/// Standalone Follow-up & Lead Call Log Report (`/follow-ups`):
/// matches `call log Revised (followup & lead) 20-4-25.docx` (view + delete only, no edit).
class StandaloneFollowUpsScreen extends StatefulWidget {
  const StandaloneFollowUpsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<StandaloneFollowUpsScreen> createState() => _StandaloneFollowUpsScreenState();
}

class _StandaloneFollowUpsScreenState extends State<StandaloneFollowUpsScreen> {
  Map<String, String> _filters = {};
  DateFilter _dates = DateFilter.empty;
  Map<String, String> _salesPersons = const {};
  Map<String, String> _states = const {};
  Map<String, String> _districts = const {};
  Map<String, String> _cities = const {};
  int _tick = 0;

  @override
  void initState() {
    super.initState();
    Future.wait([
      fetchLookup(widget.ctx, '/companies/sales-persons'),
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/districts/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
    ]).then((res) {
      if (!mounted) return;
      Map<String, String> byName(List<Map<String, dynamic>> rows) => {
            for (final r in rows)
              if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r),
          };
      setState(() {
        _salesPersons = byName(res[0]);
        _states = byName(res[1]);
        _districts = byName(res[2]);
        _cities = byName(res[3]);
      });
    });
  }

  List<FilterField> get _filterFields => [
        const FilterField(key: 'call_category', label: 'Call category', options: {'Followup': 'Followup', 'Lead': 'Lead'}),
        const FilterField(key: 'call_type', label: 'Call type', options: {'Telecall': 'Telecall', 'Physical Visit': 'Physical Visit'}),
        if (_salesPersons.isNotEmpty) FilterField(key: 'marketing_person', label: 'Marketing person', options: _salesPersons),
        const FilterField(key: 'business_type', label: 'Business type', options: {'B2B': 'B2B', 'B2C': 'B2C'}),
        if (_states.isNotEmpty) FilterField(key: 'state', label: 'State', options: _states),
        if (_districts.isNotEmpty) FilterField(key: 'district', label: 'District', options: _districts),
        if (_cities.isNotEmpty) FilterField(key: 'city', label: 'City', options: _cities),
        const FilterField(key: 'current_status', label: 'Current status', options: {'New': 'New', 'Existing': 'Existing'}),
        const FilterField(key: 'client_grade', label: 'Client grade', options: {'A': 'A', 'B': 'B', 'C': 'C'}),
        const FilterField(key: 'potential_type', label: 'Potential', options: {'Yes': 'Yes', 'No': 'No'}),
        const FilterField(key: 'business_category', label: 'Business category', options: {'Manufacturer': 'Manufacturer', 'Trader': 'Trader'}),
        const FilterField(key: 'direct_import_from_china', label: 'Direct import (China)', options: {'Yes': 'Yes', 'No': 'No'}),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Call Log & Follow-ups'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: _filterFields);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_call),
        label: const Text('New call log'),
        onPressed: () async {
          final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => FollowUpCallLogFormScreen(ctx: widget.ctx)));
          if (ok == true && mounted) setState(() => _tick++);
        },
      ),
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters|${_dates.toQuery()}|$_tick',
        searchHint: 'Search company, contact, feedback…',
        emptyTitle: 'No call logs found',
        header: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Align(alignment: Alignment.centerLeft, child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d))),
        ),
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/follow-ups',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {'search': search, ..._filters, ..._dates.toQuery()},
          cancel: cancel,
        ),
        itemBuilder: (context, r) => RecordCard(
          title: Fmt.text(r['company_name']),
          trailing: StatusChip('${r['call_category'] ?? 'followup'}'.toLowerCase(), label: '${r['call_category'] ?? 'Followup'}'),
          lines: [
            if ((r['contact_person'] ?? '').toString().isNotEmpty)
              MetaLine(Icons.person_outline, [r['contact_person'], r['designation'], r['contact_phone']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
            MetaLine(Icons.call_outlined, [r['call_type'], r['marketing_person'], Fmt.date(r['added_on'] ?? r['created_at'])].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
            if ((r['feedback'] ?? '').toString().isNotEmpty) MetaLine(Icons.notes, '${r['feedback']}'),
            if (r['followup_date'] != null) MetaLine(Icons.alarm, 'Follow-up ${Fmt.date(r['followup_date'])}'),
          ],
          onTap: () async {
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (c) => SafeArea(
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
                  Text(Fmt.text(r['company_name']), style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  DetailSection(title: 'Call log', rows: [
                    ('Category', Fmt.text(r['call_category'])),
                    ('Call type', Fmt.text(r['call_type'])),
                    ('Contact', [r['contact_person'], r['designation']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                    ('Phone', Fmt.text(r['contact_phone'])),
                    ('Location', [r['area'], r['city'], r['district'], r['state']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
                    ('Lead status', Fmt.text(r['lead_status'])),
                    ('Reason', Fmt.text(r['reason_for_won_loss'])),
                    ('Feedback', Fmt.text(r['feedback'])),
                    ('Follow-up date', Fmt.date(r['followup_date'])),
                    ('Added on', Fmt.dateTime(r['added_on'] ?? r['created_at'])),
                    ('Marketing person', Fmt.text(r['marketing_person'])),
                  ]),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                    label: const Text('Delete call log', style: TextStyle(color: AppColors.danger)),
                    onPressed: () async {
                      try {
                        await widget.ctx.api.delete('/follow-ups/${r['id']}');
                        if (c.mounted) Navigator.pop(c);
                        if (mounted) setState(() => _tick++);
                      } on ApiException catch (e) {
                        if (c.mounted) showSnack(c, e.message, error: true);
                      }
                    },
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }
}

class FollowUpCallLogFormScreen extends StatefulWidget {
  const FollowUpCallLogFormScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<FollowUpCallLogFormScreen> createState() => _FollowUpCallLogFormScreenState();
}

class _FollowUpCallLogFormScreenState extends State<FollowUpCallLogFormScreen> {
  final company = TextEditingController();
  final contactPerson = TextEditingController();
  final designation = TextEditingController();
  final contactPhone = TextEditingController();
  final feedback = TextEditingController();
  final reason = TextEditingController();
  String callType = 'Telecall';
  String callCategory = 'Followup';
  String leadStatus = 'Ongoing';
  DateTime? followupDate;
  Map<String, dynamic>? _pickedCompany;

  void _applyCompany(Map<String, dynamic> c) {
    setState(() {
      _pickedCompany = c;
      company.text = '${c['company_name'] ?? ''}';
      contactPerson.text = '${c['contact_full_name'] ?? ''}';
      designation.text = '${c['contact_designation'] ?? ''}';
      contactPhone.text = '${c['contact_calling_number'] ?? ''}';
    });
  }

  @override
  void dispose() {
    for (final c in [company, contactPerson, designation, contactPhone, feedback, reason]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final c = _pickedCompany ?? const {};
    await widget.ctx.api.post('/follow-ups', body: {
      'company_name': company.text.trim(),
      'contact_person': FormKit.v(contactPerson),
      'designation': FormKit.v(designation),
      'contact_phone': FormKit.v(contactPhone),
      'call_type': callType,
      'call_category': callCategory,
      'feedback': FormKit.v(feedback),
      if (callCategory == 'Lead') 'lead_status': leadStatus,
      if (callCategory == 'Lead' && (leadStatus == 'Won' || leadStatus == 'Loss')) 'reason_for_won_loss': FormKit.v(reason),
      if (followupDate != null) 'followup_date': Fmt.apiDate(followupDate!),
      'marketing_person': widget.ctx.profile?.bestName,
      if (c['company_type'] != null) 'business_type': c['company_type'],
      if (c['company_grade'] != null) 'client_grade': c['company_grade'],
      if (c['potential'] != null) 'potential_type': c['potential'],
      if (c['business_category'] != null) 'business_category': c['business_category'],
      if (c['company_category'] != null) 'category': c['company_category'],
      if (c['current_status'] != null) 'current_status': c['current_status'],
      if (c['area'] != null) 'area': c['area'],
      if (c['town'] != null) 'city': c['town'],
      if (c['district'] != null) 'district': c['district'],
      if (c['state_name'] != null) 'state': c['state_name'],
      'entry_source': 'Outside',
    }..removeWhere((_, v) => v == null));
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: 'New call log',
        saveLabel: 'Save call log',
        onSave: _save,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(company, 'Company name', required: true)),
            IconButton(
              tooltip: 'Pick from Companies',
              icon: const Icon(Icons.search),
              onPressed: () async {
                final c = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => CompanyPickerSheet(ctx: widget.ctx));
                if (c != null) _applyCompany(c);
              },
            ),
            IconButton(
              tooltip: 'Add new company',
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () async {
                final created = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (created is Map<String, dynamic>) _applyCompany(created);
              },
            ),
          ]),
          FormKit.dropdown<String>('Call type', callType, const {'Telecall': 'Telecall', 'Physical Visit': 'Physical Visit'}, (v) => setState(() => callType = v ?? 'Telecall')),
          FormKit.dropdown<String>('Call category', callCategory, const {'Followup': 'Followup', 'Lead': 'Lead'}, (v) => setState(() => callCategory = v ?? 'Followup')),
          FormKit.text(contactPerson, 'Contact person'),
          FormKit.text(designation, 'Designation'),
          FormKit.text(contactPhone, 'Contact number', keyboard: TextInputType.phone),
          FormKit.text(feedback, 'Feedback', lines: 3),
          if (callCategory == 'Lead') ...[
            FormKit.dropdown<String>('Lead status', leadStatus, const {'Ongoing': 'Ongoing', 'Won': 'Won', 'Loss': 'Loss'}, (v) => setState(() => leadStatus = v ?? 'Ongoing')),
            if (leadStatus == 'Won' || leadStatus == 'Loss') FormKit.text(reason, 'Reason for $leadStatus', lines: 2),
          ],
          FormKit.date(context, 'Follow-up date', followupDate, (d) => setState(() => followupDate = d), first: DateTime.now()),
        ],
      );
}
