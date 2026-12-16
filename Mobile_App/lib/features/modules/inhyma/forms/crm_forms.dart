import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/format.dart';
import '../../../../core/widgets/common.dart';
import '../../../../core/widgets/form_kit.dart';
import '../../../../core/widgets/module_widgets.dart';
import '../../../../core/widgets/paged_list.dart';
import '../../../auth/state/session_state.dart';
import 'company_form.dart';
import 'technical_task_form.dart';

/// Create (POST /crm/leads) or edit (PATCH /crm/leads/{id}) a lead.
class LeadFormScreen extends StatefulWidget {
  const LeadFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<LeadFormScreen> createState() => _LeadFormScreenState();
}

class _LeadFormScreenState extends State<LeadFormScreen> {
  late final Map<String, dynamic> e = widget.existing ?? const {};
  late final name = TextEditingController(text: e['name']?.toString());
  late final phone = TextEditingController(text: (e['original_phone'] ?? e['phone'])?.toString());
  late final email = TextEditingController(text: e['email']?.toString());
  late final company = TextEditingController(text: e['company_name']?.toString());
  late final campaign = TextEditingController(text: e['campaign']?.toString());
  late final sourceDetail = TextEditingController(text: e['source_detail']?.toString());
  late final notes = TextEditingController(text: e['notes']?.toString());
  late String? companyId = e['company_id']?.toString();
  late String priority = '${e['priority'] ?? 'medium'}';
  late String? source = e['source_type']?.toString();
  List<String> sources = const ['Walk-in', 'Phone', 'Website', 'IndiaMART', 'Exhibition', 'Reference', 'Other'];

  @override
  void initState() {
    super.initState();
    widget.ctx.api.get('/masters/lead-sources/lookup').then((d) {
      final list = d is List ? d : (d is Map ? (d['items'] ?? const []) : const []);
      final names = (list as List).whereType<Map>().map((s) => '${s['name'] ?? s['label'] ?? ''}').where((s) => s.isNotEmpty).toList();
      if (mounted && names.isNotEmpty) setState(() => sources = names);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [name, phone, email, company, campaign, sourceDetail, notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final body = <String, dynamic>{
      'name': name.text.trim(),
      if (widget.existing == null) 'phone': phone.text.trim(),
      'email': FormKit.v(email),
      'company_name': FormKit.v(company),
      'company_id': companyId,
      'campaign': FormKit.v(campaign),
      'source_type': source,
      'source_detail': FormKit.v(sourceDetail),
      'priority': priority,
      'notes': FormKit.v(notes),
    };
    if (widget.existing == null) {
      body.removeWhere((_, v) => v == null);
      await widget.ctx.api.post('/crm/leads', body: body);
    } else {
      await widget.ctx.api.patch('/crm/leads/${e['id']}', body: body);
    }
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: widget.existing == null ? 'New lead' : 'Edit lead',
        onSave: _save,
        children: [
          FormKit.text(name, 'Name', required: true),
          if (widget.existing == null) FormKit.text(phone, 'Phone', required: true, keyboard: TextInputType.phone),
          FormKit.text(email, 'Email', keyboard: TextInputType.emailAddress),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: FormKit.text(company, 'Company', onChanged: (_) => companyId = null)),
            IconButton(
              tooltip: 'Pick from Companies',
              icon: const Icon(Icons.search),
              onPressed: () async {
                final c = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => CompanyPickerSheet(ctx: widget.ctx));
                if (c != null) {
                  setState(() {
                    companyId = '${c['id']}';
                    company.text = '${c['company_name'] ?? ''}';
                  });
                }
              },
            ),
            IconButton(
              tooltip: 'Add new company',
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () async {
                final created = await Navigator.of(context).push<dynamic>(MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx)));
                if (created is Map<String, dynamic>) {
                  setState(() {
                    companyId = '${created['id'] ?? ''}';
                    company.text = '${created['company_name'] ?? ''}';
                  });
                }
              },
            ),
          ]),
          FormKit.dropdown<String>('Source', source, {for (final s in {...sources, if (source != null) source!}) s: s}, (v) => setState(() => source = v)),
          FormKit.text(sourceDetail, 'Source detail'),
          FormKit.text(campaign, 'Campaign'),
          FormKit.dropdown<String>('Priority', priority, const {'low': 'Low', 'medium': 'Medium', 'high': 'High', 'urgent': 'Urgent'}, (v) => setState(() => priority = v ?? 'medium')),
          FormKit.text(notes, 'Notes', lines: 3),
        ],
      );
}

/// Move a lead to another stage of its pipeline (POST /crm/leads/{id}/stage-transition).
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
              TextField(controller: reason, minLines: 1, maxLines: 3, decoration: InputDecoration(labelText: lost ? 'Lost reason *' : 'Reason (optional)')),
              const SizedBox(height: 12),
              FilledButton(onPressed: stageId == null || (lost && reason.text.trim().isEmpty) ? null : () => Navigator.pop(c, true), child: const Text('Move')),
            ]),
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
    await ctx.api.post('/crm/leads/${lead['id']}/stage-transition', body: {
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

/// "My follow-ups": GET /crm/follow-ups (due today / overdue / upcoming / done), complete or cancel in place.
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

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('My follow-ups')),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_due|$_tick',
          searchHint: 'Search lead, phone, notes…',
          emptyTitle: 'Nothing due',
          header: StageTabs(
            tabs: const [StageTab(key: 'overdue', label: 'Overdue'), StageTab(key: 'today', label: 'Today'), StageTab(key: 'upcoming', label: 'Upcoming'), StageTab(key: 'done', label: 'Done')],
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
            footer: Row(children: [
              Expanded(child: PhoneActions(phone: f['lead_phone'])),
              if (_due != 'done') ...[
                TextButton(onPressed: () => _close(f, 'completed'), child: const Text('Done')),
                TextButton(onPressed: () => _close(f, 'cancelled'), child: const Text('Cancel')),
              ],
            ]),
          ),
        ),
      );
}
