import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/lookup_kit.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../../core/widgets/paged_list.dart';
import '../../../auth/state/session_state.dart';
import '../crm_leads_helpers.dart';
import 'company_form.dart';
import 'technical_task_form.dart';

/// Create (`POST /crm/leads`) or edit (`PATCH /crm/leads/{id}`) a CRM lead with
/// pipeline/stage selectors, lost reason, salesperson assignment, GSTIN,
/// company autocomplete, and ambiguous company candidate resolution.
class LeadFormScreen extends StatefulWidget {
  const LeadFormScreen({
    super.key,
    required this.ctx,
    this.existing,
    this.meta,
    this.initialPipelineId,
  });

  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  final CrmLeadMeta? meta;
  final String? initialPipelineId;

  @override
  State<LeadFormScreen> createState() => _LeadFormScreenState();
}

class _LeadFormScreenState extends State<LeadFormScreen> {
  late final Map<String, dynamic> e = widget.existing ?? const {};
  bool get _isEdit => widget.existing != null;

  late final name = TextEditingController(text: e['name']?.toString());
  late final phone = TextEditingController(text: (e['original_phone'] ?? e['phone'])?.toString());
  late final email = TextEditingController(text: e['email']?.toString());
  late final company = TextEditingController(text: e['company_name']?.toString());
  late final gstin = TextEditingController(text: (e['company_gstin'] ?? e['gstin'])?.toString().toUpperCase());
  late final campaign = TextEditingController(text: e['campaign']?.toString());
  late final sourceDetail = TextEditingController(text: e['source_detail']?.toString());
  late final lostReason = TextEditingController(text: e['lost_reason']?.toString());
  late final notes = TextEditingController(text: e['notes']?.toString());

  late String? companyId = e['company_id']?.toString();
  late String priority = '${e['priority'] ?? 'medium'}'.toLowerCase();
  late String? source = e['source_type']?.toString();
  late String? pipelineId = e['pipeline_id']?.toString() ?? widget.initialPipelineId;
  late String? stageId = e['stage_id']?.toString();
  late String? assignedTo = e['assigned_to']?.toString();

  List<String> sources = const ['Walk-in', 'Phone', 'Website', 'IndiaMART', 'Exhibition', 'Reference', 'Other'];
  late CrmLeadMeta _meta = widget.meta ?? const CrmLeadMeta();
  List<Map<String, dynamic>> _stages = const [];
  List<Map<String, dynamic>> _companySuggestions = const [];
  List<Map<String, dynamic>>? _ambiguousCandidates;
  Timer? _companyDebounce;

  @override
  void initState() {
    super.initState();
    _loadMetadata();
  }

  Future<void> _loadMetadata() async {
    final access = CrmLeadAccess.from(widget.ctx);
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/masters/lead-sources/lookup'),
      CrmLeadMeta.load(widget.ctx, access),
    ]);
    if (!mounted) return;
    final srcNames = res[0] as List<Map<String, dynamic>>;
    final loadedMeta = res[1] as CrmLeadMeta;
    setState(() {
      final names = srcNames.map((s) => '${s['name'] ?? s['label'] ?? ''}').where((s) => s.isNotEmpty).toList();
      if (names.isNotEmpty) sources = names;
      _meta = CrmLeadMeta(
        pipelines: loadedMeta.pipelines.isNotEmpty ? loadedMeta.pipelines : _meta.pipelines,
        salespeople: loadedMeta.salespeople.isNotEmpty ? loadedMeta.salespeople : _meta.salespeople,
      );
      if (!_isEdit && (pipelineId == null || pipelineId!.isEmpty) && _meta.pipelines.isNotEmpty) {
        pipelineId = '${_meta.pipelines.first['id']}';
      }
    });
    if (!_isEdit && pipelineId != null && pipelineId!.isNotEmpty) {
      await _loadStages(pipelineId!);
    }
  }

  Future<void> _loadStages(String pid) async {
    try {
      final d = await widget.ctx.api.get('/crm/pipelines/$pid');
      final raw = d is Map ? (d['stages'] ?? const []) : const [];
      final list = (raw as List)
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .where((s) => s['is_active'] != false)
          .toList()
        ..sort((a, b) => toInt(a['stage_order']).compareTo(toInt(b['stage_order'])));
      if (!mounted) return;
      setState(() {
        _stages = list;
        if (list.isNotEmpty && !list.any((s) => '${s['id']}' == stageId)) {
          final init = list.where((s) => s['is_initial'] == true).firstOrNull ?? list.first;
          stageId = '${init['id']}';
        }
      });
    } on ApiException {
      if (mounted) setState(() => _stages = const []);
    }
  }

  @override
  void dispose() {
    _companyDebounce?.cancel();
    for (final c in [name, phone, email, company, gstin, campaign, sourceDetail, lostReason, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onCompanyChanged(String val) {
    companyId = null;
    _ambiguousCandidates = null;
    _companyDebounce?.cancel();
    final q = val.trim();
    if (q.length < 2) {
      setState(() => _companySuggestions = const []);
      return;
    }
    _companyDebounce = Timer(const Duration(milliseconds: 260), () async {
      final list = await fetchLookup(widget.ctx, '/companies/lookup', query: {'q': q, 'limit': 8});
      if (mounted) setState(() => _companySuggestions = list);
    });
  }

  void _pickCompany(Map<String, dynamic> c) {
    setState(() {
      companyId = '${c['id'] ?? ''}';
      company.text = '${c['company_name'] ?? ''}';
      if (gstin.text.trim().isEmpty && '${c['tax_id_number'] ?? ''}'.isNotEmpty) {
        gstin.text = '${c['tax_id_number']}'.toUpperCase();
      }
      _companySuggestions = const [];
      _ambiguousCandidates = null;
    });
  }

  Future<void> _save() async {
    final em = email.text.trim();
    if (em.isNotEmpty && !isValidLeadEmail(em)) {
      throw ApiException(message: 'Please enter a valid email address.');
    }
    final chosenStage = _stages.where((s) => '${s['id']}' == stageId).firstOrNull;
    final isLostStage = '${chosenStage?['stage_type'] ?? ''}'.toLowerCase() == 'lost';
    if (!_isEdit && isLostStage && lostReason.text.trim().length < 3) {
      throw ApiException(message: 'Lost reason (at least 3 characters) is required for a lost stage.');
    }

    final body = <String, dynamic>{
      'name': name.text.trim(),
      if (!_isEdit) 'phone': phone.text.trim(),
      'email': FormKit.v(email),
      'company_name': FormKit.v(company),
      'company_id': companyId,
      'gstin': gstin.text.trim().isEmpty ? null : gstin.text.trim().toUpperCase(),
      'campaign': FormKit.v(campaign),
      'source_type': source,
      'source_detail': FormKit.v(sourceDetail),
      'priority': priority,
      'notes': FormKit.v(notes),
      if (!_isEdit) ...{
        if (pipelineId != null && pipelineId!.isNotEmpty) 'pipeline_id': pipelineId,
        if (stageId != null && stageId!.isNotEmpty) 'stage_id': stageId,
        if (assignedTo != null && assignedTo!.isNotEmpty) 'assigned_to': assignedTo,
        if (isLostStage) 'lost_reason': lostReason.text.trim(),
      },
    };
    if (!_isEdit) {
      body.removeWhere((_, v) => v == null);
      try {
        await widget.ctx.api.dio.post('/crm/leads', data: body);
      } on DioException catch (err) {
        final raw = err.response?.data;
        List<dynamic>? candidates;
        if (raw is Map) {
          final errs = raw['errors'];
          if (errs is List && errs.isNotEmpty && errs.first is Map) {
            final details = (errs.first as Map)['details'];
            if (details is Map && details['candidates'] is List) {
              candidates = details['candidates'] as List;
            }
          }
          candidates ??= (raw['details'] is Map ? (raw['details'] as Map)['candidates'] as List? : null);
        }
        if (candidates != null && candidates.isNotEmpty) {
          setState(() {
            _ambiguousCandidates = candidates!.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
          });
          throw ApiException(message: 'Multiple matching companies found. Please select the intended company below.');
        }
        throw ApiException.fromDio(err);
      }
    } else {
      await widget.ctx.api.patch('/crm/leads/${e['id']}', body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chosenStage = _stages.where((s) => '${s['id']}' == stageId).firstOrNull;
    final isLostStage = '${chosenStage?['stage_type'] ?? ''}'.toLowerCase() == 'lost';
    final spMap = {
      for (final sp in _meta.salespeople)
        if (sp['user_id'] != null || sp['id'] != null) '${sp['user_id'] ?? sp['id']}': salespersonLabel(sp),
    };
    final pipeMap = {
      for (final p in _meta.pipelines) '${p['id']}': '${p['name'] ?? ''}',
    };
    final stageMap = {
      for (final s in _stages) '${s['id']}': '${s['name'] ?? ''}',
    };

    return FormPage(
      title: !_isEdit ? 'New lead' : 'Edit lead',
      onSave: _save,
      children: [
        FormKit.text(name, 'Contact name', required: true),
        if (!_isEdit) FormKit.text(phone, 'Phone', required: true, keyboard: TextInputType.phone),
        FormKit.text(email, 'Email', keyboard: TextInputType.emailAddress),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(company, 'Company', onChanged: _onCompanyChanged)),
          IconButton(
            tooltip: 'Pick from Companies',
            icon: const Icon(Icons.search),
            onPressed: () async {
              final c = await showModalBottomSheet<Map<String, dynamic>>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) => CompanyPickerSheet(ctx: widget.ctx),
              );
              if (c != null) _pickCompany(c);
            },
          ),
          IconButton(
            tooltip: 'Add new company',
            icon: const Icon(Icons.add_business_outlined),
            onPressed: () async {
              final created = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
              if (created is Map<String, dynamic>) _pickCompany(created);
            },
          ),
        ]),
        if (_companySuggestions.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(children: [
              for (final s in _companySuggestions.take(4))
                ListTile(
                  dense: true,
                  title: Text('${s['company_name'] ?? ''}'),
                  subtitle: Text([s['city_name'], s['state_name'], s['tax_id_number']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                  trailing: const Text('Select', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                  onTap: () => _pickCompany(s),
                ),
            ]),
          ),
        if (_ambiguousCandidates != null && _ambiguousCandidates!.isNotEmpty)
          Card(
            color: AppColors.warning.withValues(alpha: 0.12),
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Text('Choose matching company:', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              for (final cand in _ambiguousCandidates!)
                ListTile(
                  dense: true,
                  title: Text('${cand['company_name'] ?? ''}'),
                  subtitle: Text([cand['tax_id_number'], cand['contact_full_name']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                  trailing: const Text('Use this', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600)),
                  onTap: () => _pickCompany(cand),
                ),
            ]),
          ),
        FormKit.text(gstin, 'GSTIN / Tax ID'),
        if (!_isEdit && pipeMap.isNotEmpty)
          FormKit.dropdown<String>(
            'Pipeline',
            pipeMap.containsKey(pipelineId) ? pipelineId : null,
            pipeMap,
            (v) {
              setState(() {
                pipelineId = v;
                stageId = null;
                _stages = const [];
              });
              if (v != null && v.isNotEmpty) _loadStages(v);
            },
          ),
        if (!_isEdit && stageMap.isNotEmpty)
          FormKit.dropdown<String>(
            'Initial stage',
            stageMap.containsKey(stageId) ? stageId : null,
            stageMap,
            (v) => setState(() => stageId = v),
          ),
        if (!_isEdit && isLostStage) FormKit.text(lostReason, 'Lost reason (min 3 chars)', required: true),
        if (!_isEdit && spMap.isNotEmpty)
          FormKit.dropdown<String>(
            'Assign to salesperson',
            spMap.containsKey(assignedTo) ? assignedTo : null,
            spMap,
            (v) => setState(() => assignedTo = v),
          ),
        FormKit.dropdown<String>('Source', source, {for (final s in {...sources, if (source != null) source!}) s: s}, (v) => setState(() => source = v)),
        FormKit.text(sourceDetail, 'Source detail'),
        FormKit.text(campaign, 'Campaign'),
        FormKit.dropdown<String>('Priority', priority, const {'low': 'Low', 'medium': 'Medium', 'high': 'High', 'urgent': 'Urgent'}, (v) => setState(() => priority = v ?? 'medium')),
        FormKit.text(notes, 'Notes', lines: 3),
      ],
    );
  }
}

/// Move a lead to another stage of its pipeline (`POST /crm/leads/{id}/stage`).
Future<bool> changeLeadStage(BuildContext context, ErpContext ctx, Map<String, dynamic> lead) async {
  final pipelineId = lead['pipeline_id'];
  if (pipelineId == null) {
    showSnack(context, 'This lead has no pipeline.', error: true);
    return false;
  }
  List<Map<String, dynamic>> stages;
  try {
    final d = await ctx.api.get('/crm/pipelines/$pipelineId') as Map;
    stages = (d['stages'] as List? ?? const []).whereType<Map>().map((s) => Map<String, dynamic>.from(s)).where((s) => s['is_active'] != false).toList()
      ..sort((a, b) => toInt(a['stage_order']).compareTo(toInt(b['stage_order'])));
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
  if (!context.mounted) return false;
  String? stageId;
  final reason = TextEditingController();
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) {
        final chosen = stages.where((s) => '${s['id']}' == stageId).toList();
        final lost = chosen.isNotEmpty && '${chosen.first['stage_type']}'.toLowerCase() == 'lost';
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Move to stage', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 8),
                for (final s in stages)
                  RadioListTile<String>(
                    value: '${s['id']}',
                    groupValue: stageId,
                    title: Text('${s['name']}'),
                    subtitle: Text(Fmt.label(s['stage_type'])),
                    secondary: '${s['id']}' == '${lead['stage_id']}' ? const Text('current', style: TextStyle(color: AppColors.slate500)) : null,
                    onChanged: (v) => setS(() => stageId = v),
                  ),
                TextField(
                  controller: reason,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (_) => setS(() {}),
                  decoration: InputDecoration(labelText: lost ? 'Lost reason (min 3 chars) *' : 'Reason (optional)'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: stageId == null || (lost && reason.text.trim().length < 3) ? null : () => Navigator.pop(c, true),
                  child: const Text('Move'),
                ),
              ]),
            ),
          ),
        );
      },
    ),
  );
  final text = reason.text.trim();
  reason.dispose();
  if (ok != true || stageId == null) return false;
  final target = stages.firstWhere((s) => '${s['id']}' == stageId);
  try {
    await ctx.api.post('/crm/leads/${lead['id']}/stage', body: {
      'stage_id': stageId,
      if (text.isNotEmpty) 'reason': text,
      if ('${target['stage_type']}'.toLowerCase() == 'lost' && text.isNotEmpty) 'lost_reason': text,
    });
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showSnack(context, e.message, error: true);
    return false;
  }
}

/// Edit an existing pending CRM follow-up (`PATCH /crm/follow-ups/{id}`).
Future<bool> openEditFollowUpSheet(BuildContext context, ErpContext ctx, Map<String, dynamic> followUp) async {
  var type = '${followUp['follow_up_type'] ?? 'call'}'.toLowerCase();
  var due = DateTime.tryParse('${followUp['due_at'] ?? ''}')?.toLocal() ?? Fmt.parseDate(followUp['due_at']) ?? DateTime.now().add(const Duration(days: 1));
  final notes = TextEditingController(text: '${followUp['notes'] ?? ''}');
  var busy = false;
  String? err;

  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(c).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Edit follow-up', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            if (err != null) ...[ErrorBanner(err!), const SizedBox(height: 10)],
            DropdownButtonFormField<String>(
              value: const ['call', 'meeting', 'whatsapp', 'email'].contains(type) ? type : 'call',
              decoration: const InputDecoration(labelText: 'Type', isDense: true),
              items: const [
                DropdownMenuItem(value: 'call', child: Text('Call')),
                DropdownMenuItem(value: 'meeting', child: Text('Meeting')),
                DropdownMenuItem(value: 'whatsapp', child: Text('WhatsApp')),
                DropdownMenuItem(value: 'email', child: Text('Email')),
              ],
              onChanged: (v) => setS(() => type = v ?? 'call'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.event),
              label: Text('Due: ${Fmt.dateTime(due.toIso8601String())}'),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(context: c, firstDate: now.subtract(const Duration(days: 30)), lastDate: now.add(const Duration(days: 365)), initialDate: due);
                if (d == null || !c.mounted) return;
                final t = await showTimePicker(context: c, initialTime: TimeOfDay.fromDateTime(due));
                setS(() => due = DateTime(d.year, d.month, d.day, t?.hour ?? due.hour, t?.minute ?? due.minute));
              },
            ),
            const SizedBox(height: 12),
            TextField(controller: notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes')),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setS(() {
                        busy = true;
                        err = null;
                      });
                      try {
                        await ctx.api.patch('/crm/follow-ups/${followUp['id']}', body: {
                          'due_at': due.toUtc().toIso8601String(),
                          'follow_up_type': type,
                          'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
                        });
                        if (c.mounted) Navigator.pop(c, true);
                      } on ApiException catch (e) {
                        if (c.mounted) setS(() => err = e.message);
                      } finally {
                        if (c.mounted) setS(() => busy = false);
                      }
                    },
              child: const Text('Save changes'),
            ),
          ]),
        ),
      ),
    ),
  );
  notes.dispose();
  return saved == true;
}

/// "My follow-ups": GET /crm/follow-ups (due today / overdue / upcoming / done), complete, cancel, edit, or sync task.
class FollowUpsScreen extends StatefulWidget {
  const FollowUpsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<FollowUpsScreen> createState() => _FollowUpsScreenState();
}

class _FollowUpsScreenState extends State<FollowUpsScreen> {
  String _due = 'today';
  int _tick = 0;

  Future<void> _close(Map<String, dynamic> f, String status) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(status == 'completed' ? 'Complete follow-up' : 'Cancel follow-up'),
        content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes / outcome')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Back')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save'))],
      ),
    );
    final notes = c.text.trim();
    c.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/crm/follow-ups/${f['id']}/status', body: {'status': status, if (notes.isNotEmpty) 'completion_notes': notes});
      if (mounted) setState(() => _tick++);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _syncTask(Map<String, dynamic> f) async {
    try {
      await widget.ctx.api.post('/crm/follow-ups/${f['id']}/sync-task', body: const {});
      if (mounted) {
        showSnack(context, 'Synced to Workforce Task.');
        setState(() => _tick++);
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('My follow-ups')),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_due|$_tick',
          searchHint: 'Search lead, phone, notes…',
          header: StageTabs(
            tabs: const [
              StageTab(key: 'overdue', label: 'Overdue'),
              StageTab(key: 'today', label: 'Today'),
              StageTab(key: 'upcoming', label: 'Upcoming'),
              StageTab(key: 'done', label: 'Done'),
            ],
            selected: _due,
            onSelect: (k) => setState(() => _due = k),
          ),
          loader: (page, search, cancel) async {
            const size = 25;
            final d = await widget.ctx.api.get('/crm/follow-ups', query: {
              'page': page,
              'page_size': size,
              'search': search,
              if (_due == 'done') 'status': 'completed' else ...{'status': 'pending', 'due_filter': _due},
            }, cancel: cancel);
            final items = d is Map ? (d['items'] as List? ?? const []) : (d is List ? d : const []);
            return pageOf(items, page: page, pageSize: size, total: d is Map ? toInt(d['total'], items.length) : items.length);
          },
          itemBuilder: (context, f) => RecordCard(
            title: '${Fmt.text(f['lead_name'])}${f['lead_company'] != null ? ' · ${f['lead_company']}' : ''}',
            trailing: StatusChip(_due == 'overdue' ? 'cancel' : (_due == 'done' ? 'completed' : 'pending'), label: Fmt.label(f['follow_up_type'])),
            lines: [
              MetaLine(Icons.alarm, Fmt.dateTime(f['due_at'])),
              if (f['notes'] != null) MetaLine(Icons.notes, '${f['notes']}'),
              if (f['lead_stage_name'] != null) MetaLine(Icons.view_kanban_outlined, '${f['lead_stage_name']}'),
            ],
            footer: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PhoneActions(phone: f['lead_phone']?.toString()),
              if (_due != 'done')
                Wrap(spacing: 8, children: [
                  TextButton(onPressed: () => _close(f, 'completed'), child: const Text('Done')),
                  TextButton(
                    onPressed: () async {
                      if (await openEditFollowUpSheet(context, widget.ctx, f) && mounted) setState(() => _tick++);
                    },
                    child: const Text('Edit'),
                  ),
                  TextButton(onPressed: () => _close(f, 'cancelled'), child: const Text('Cancel')),
                  if (f['task_id'] == null) TextButton(onPressed: () => _syncTask(f), child: const Text('Sync Task')),
                ]),
            ]),
          ),
        ),
      );
}
