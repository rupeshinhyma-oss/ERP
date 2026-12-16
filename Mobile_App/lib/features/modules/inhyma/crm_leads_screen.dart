import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'follow_ups_screen.dart';
import 'forms/crm_forms.dart';

/// Inhyma › CRM › Lead Database — leads the user may see (server ownership rules), search & status filter;
/// detail with one-tap call/WhatsApp, activities (log a call / meeting / note), follow-ups (schedule, complete, cancel).
/// Endpoints: GET /crm/leads, GET /crm/leads/{id}, GET|POST /crm/leads/{id}/activities,
/// GET|POST /crm/leads/{id}/follow-ups, PATCH /crm/follow-ups/{id}/status.
class CrmLeadsScreen extends StatefulWidget {
  const CrmLeadsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CrmLeadsScreen> createState() => _CrmLeadsScreenState();
}

class _CrmLeadsScreenState extends State<CrmLeadsScreen> {
  Map<String, String> _filters = {};
  int _tick = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leads'),
        actions: [
          IconButton(tooltip: 'Call log & follow-ups report', icon: const Icon(Icons.history), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StandaloneFollowUpsScreen(ctx: widget.ctx)))),
          IconButton(tooltip: 'My follow-ups', icon: const Icon(Icons.alarm), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FollowUpsScreen(ctx: widget.ctx)))),
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: const [
                FilterField(key: 'status', label: 'Status', options: {'open': 'Open', 'won': 'Won', 'lost': 'Lost'}),
                FilterField(key: 'unassigned_only', label: 'Assignment', options: {'true': 'Unassigned only'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: widget.ctx.isSuperAdmin || widget.ctx.canAny(['crm.leads.create', 'crm.leads.manage', 'leads.manage'])
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.person_add_alt),
              label: const Text('New lead'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => LeadFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters|$_tick',
        searchHint: 'Search name, phone, email, company, code…',
        emptyTitle: 'No leads',
        loader: (page, search, cancel) async {
          const size = 25;
          final d = await widget.ctx.api.get('/crm/leads', query: {'page': page, 'page_size': size, 'search': search, ..._filters}, cancel: cancel) as Map;
          return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
        },
        itemBuilder: (context, l) => RecordCard(
          title: '${Fmt.text(l['name'])}${l['company_name'] != null ? ' · ${l['company_name']}' : ''}',
          trailing: StatusChip(l['stage_type'] ?? l['status'], label: Fmt.text(l['stage_name'] ?? Fmt.label(l['status']))),
          lines: [
            if (l['original_phone'] != null) MetaLine(Icons.call_outlined, '${l['original_phone']}'),
            MetaLine(Icons.person_outline, l['assigned_salesperson_name'] == null ? 'Unassigned' : '${l['assigned_salesperson_name']}'),
            if (l['next_follow_up_at'] != null) MetaLine(Icons.alarm, 'Next follow-up ${Fmt.dateTime(l['next_follow_up_at'])}'),
          ],
          footer: Wrap(spacing: 6, children: [
            if (l['priority'] != null) StatusChip('neutral', label: Fmt.label('${l['priority']}')),
            if (l['campaign'] != null) StatusChip('neutral', label: '${l['campaign']}'),
            if (l['lead_code'] != null) Text('${l['lead_code']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CrmLeadDetailScreen(ctx: widget.ctx, id: '${l['id']}', name: '${l['name']}'))),
        ),
      ),
    );
  }
}

class _LeadBundle {
  const _LeadBundle(this.lead, this.activities, this.followUps);
  final Map<String, dynamic> lead;
  final List<Map<String, dynamic>> activities;
  final List<Map<String, dynamic>> followUps;
}

List<Map<String, dynamic>> _rows(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
  return (list as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

class CrmLeadDetailScreen extends StatefulWidget {
  const CrmLeadDetailScreen({super.key, required this.ctx, required this.id, required this.name});
  final ErpContext ctx;
  final String id;
  final String name;
  @override
  State<CrmLeadDetailScreen> createState() => _CrmLeadDetailScreenState();
}

class _CrmLeadDetailScreenState extends State<CrmLeadDetailScreen> {
  Key _key = UniqueKey();

  Future<_LeadBundle> _load() async {
    final api = widget.ctx.api;
    final lead = Map<String, dynamic>.from(await api.get('/crm/leads/${widget.id}') as Map);
    final results = await Future.wait([
      api.get('/crm/leads/${widget.id}/activities').catchError((_) => const []),
      api.get('/crm/leads/${widget.id}/follow-ups').catchError((_) => const []),
    ]);
    return _LeadBundle(lead, _rows(results[0]), _rows(results[1]));
  }

  void _refresh() => setState(() => _key = UniqueKey());

  Future<void> _post(String path, Map<String, dynamic> body, String ok) async {
    try {
      await widget.ctx.api.post(path, body: body);
      if (mounted) showSnack(context, ok);
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _logActivity() async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => const _ActivitySheet());
    if (body != null) await _post('/crm/leads/${widget.id}/activities', body, 'Activity logged.');
  }

  Future<void> _scheduleFollowUp() async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => const _FollowUpSheet());
    if (body != null) await _post('/crm/leads/${widget.id}/follow-ups', body, 'Follow-up scheduled.');
  }

  Future<void> _closeFollowUp(Map<String, dynamic> f, String status) async {
    final notes = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(status == 'completed' ? 'Complete follow-up' : 'Cancel follow-up'),
        content: TextField(controller: notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes / outcome')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Back')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    final text = notes.text.trim();
    notes.dispose();
    if (ok != true) return;
    try {
      await widget.ctx.api.patch('/crm/follow-ups/${f['id']}/status', body: {'status': status, if (text.isNotEmpty) 'completion_notes': text});
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.name, overflow: TextOverflow.ellipsis)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(leading: const Icon(Icons.edit_note), title: const Text('Log activity'), onTap: () { Navigator.pop(c); _logActivity(); }),
              ListTile(leading: const Icon(Icons.alarm_add), title: const Text('Schedule follow-up'), onTap: () { Navigator.pop(c); _scheduleFollowUp(); }),
            ]),
          ),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: DetailLoader<_LeadBundle>(
        key: _key,
        load: _load,
        builder: (context, b, _) {
          final l = b.lead;
          final pending = b.followUps.where((f) => '${f['status']}'.toLowerCase() == 'pending').toList();
          final done = b.followUps.where((f) => '${f['status']}'.toLowerCase() != 'pending').toList();
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), physics: const AlwaysScrollableScrollPhysics(), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(Fmt.text(l['name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                    StatusChip(l['stage_type'] ?? l['status'], label: Fmt.text(l['stage_name'] ?? Fmt.label(l['status']))),
                  ]),
                  if (l['company_name'] != null) Text('${l['company_name']}'),
                  PhoneActions(phone: l['original_phone'] ?? l['normalized_phone']),
                  if (l['email'] != null) Text('${l['email']}', style: const TextStyle(color: AppColors.slate500)),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.view_kanban_outlined),
                  label: const Text('Change stage'),
                  onPressed: () async {
                    if (await changeLeadStage(context, widget.ctx, l)) _refresh();
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit'),
                  onPressed: () async {
                    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => LeadFormScreen(ctx: widget.ctx, existing: l)));
                    if (ok == true) _refresh();
                  },
                ),
              ]),
            ),
            DetailSection(title: 'Lead', rows: [
              ('Code', Fmt.text(l['lead_code'])),
              ('Pipeline', Fmt.text(l['pipeline_name'])),
              ('Stage', Fmt.text(l['stage_name'])),
              ('Priority', Fmt.label(l['priority'])),
              ('Salesperson', Fmt.text(l['assigned_salesperson_name'])),
              ('Campaign', Fmt.text(l['campaign'])),
              ('Source', [l['source_type'], l['source_detail']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
              ('City / GSTIN', [l['company_city'], l['company_gstin']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
              ('Last contacted', Fmt.dateTime(l['last_contacted_at'])),
              ('Lost reason', Fmt.text(l['lost_reason'])),
              ('Created', Fmt.dateTime(l['created_at'])),
            ]),
            _card('Follow-ups due (${pending.length})', [
              for (final f in pending)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.alarm),
                  title: Text('${Fmt.label(f['follow_up_type'])} · ${Fmt.dateTime(f['due_at'])}'),
                  subtitle: Text([f['notes'], f['assignee_name']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                  trailing: PopupMenuButton<String>(
                    onSelected: (s) => _closeFollowUp(f, s),
                    itemBuilder: (_) => const [PopupMenuItem(value: 'completed', child: Text('Complete')), PopupMenuItem(value: 'cancelled', child: Text('Cancel'))],
                  ),
                ),
            ]),
            _card('Activities (${b.activities.length})', [
              for (final a in b.activities)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(_activityIcon('${a['activity_type']}')),
                  title: Text([Fmt.label(a['activity_type']), a['subject'], a['outcome']].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
                  subtitle: Text('${a['description'] ?? ''}${a['description'] != null ? '\n' : ''}${Fmt.dateTime(a['activity_at'] ?? a['created_at'])}'),
                ),
            ]),
            if (done.isNotEmpty)
              _card('Past follow-ups', [
                for (final f in done)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${Fmt.label(f['follow_up_type'])} · ${Fmt.dateTime(f['due_at'])}'),
                    subtitle: Text(Fmt.label(f['status'])),
                  ),
              ]),
          ]);
        },
      ),
    );
  }

  IconData _activityIcon(String t) => switch (t) {
        'call' => Icons.call_outlined,
        'meeting' => Icons.groups_outlined,
        'email' => Icons.email_outlined,
        'whatsapp' => Icons.chat_outlined,
        'task' => Icons.task_alt,
        _ => Icons.sticky_note_2_outlined,
      };

  Widget _card(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (children.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Nothing yet', style: TextStyle(color: AppColors.slate500))),
              ...children,
            ]),
          ),
        ),
      );
}

class _ActivitySheet extends StatefulWidget {
  const _ActivitySheet();
  @override
  State<_ActivitySheet> createState() => _ActivitySheetState();
}

class _ActivitySheetState extends State<_ActivitySheet> {
  String _type = 'call';
  final _subject = TextEditingController();
  final _desc = TextEditingController();
  final _outcome = TextEditingController();

  @override
  void dispose() {
    _subject.dispose();
    _desc.dispose();
    _outcome.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Log activity', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _type,
              decoration: const InputDecoration(labelText: 'Type', isDense: true),
              items: const [
                DropdownMenuItem(value: 'call', child: Text('Call')),
                DropdownMenuItem(value: 'meeting', child: Text('Meeting')),
                DropdownMenuItem(value: 'whatsapp', child: Text('WhatsApp')),
                DropdownMenuItem(value: 'email', child: Text('Email')),
                DropdownMenuItem(value: 'note', child: Text('Note')),
                DropdownMenuItem(value: 'other', child: Text('Other')),
              ],
              onChanged: (v) => setState(() => _type = v ?? 'call'),
            ),
            const SizedBox(height: 12),
            TextField(controller: _subject, decoration: const InputDecoration(labelText: 'Subject')),
            const SizedBox(height: 12),
            TextField(controller: _outcome, decoration: const InputDecoration(labelText: 'Outcome (e.g. interested, call back)')),
            const SizedBox(height: 12),
            TextField(controller: _desc, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Details')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'activity_type': _type,
                if (_subject.text.trim().isNotEmpty) 'subject': _subject.text.trim(),
                if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
                if (_outcome.text.trim().isNotEmpty) 'outcome': _outcome.text.trim(),
                'activity_at': DateTime.now().toUtc().toIso8601String(),
              }),
              child: const Text('Save'),
            ),
          ]),
        ),
      );
}

class _FollowUpSheet extends StatefulWidget {
  const _FollowUpSheet();
  @override
  State<_FollowUpSheet> createState() => _FollowUpSheetState();
}

class _FollowUpSheetState extends State<_FollowUpSheet> {
  String _type = 'call';
  DateTime _due = DateTime.now().add(const Duration(days: 1));
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Schedule follow-up', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _type,
              decoration: const InputDecoration(labelText: 'Type', isDense: true),
              items: const [
                DropdownMenuItem(value: 'call', child: Text('Call')),
                DropdownMenuItem(value: 'meeting', child: Text('Meeting')),
                DropdownMenuItem(value: 'whatsapp', child: Text('WhatsApp')),
                DropdownMenuItem(value: 'email', child: Text('Email')),
              ],
              onChanged: (v) => setState(() => _type = v ?? 'call'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.event),
              label: Text('Due: ${Fmt.dateTime(_due.toIso8601String())}'),
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: _due);
                if (d == null || !context.mounted) return;
                final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_due));
                setState(() => _due = DateTime(d.year, d.month, d.day, t?.hour ?? 10, t?.minute ?? 0));
              },
            ),
            const SizedBox(height: 12),
            TextField(controller: _notes, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Notes')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'due_at': _due.toUtc().toIso8601String(),
                'follow_up_type': _type,
                if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
              }),
              child: const Text('Schedule'),
            ),
          ]),
        ),
      );
}
