import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'companies_screen.dart';
import 'crm_lead_tabs.dart';
import 'crm_leads_helpers.dart';
import 'crm_pipelines_screen.dart';
import 'crm_quotations_tab.dart';
import 'follow_ups_screen.dart';
import 'forms/crm_forms.dart';
import 'salesperson_config_screen.dart';

/// Inhyma › CRM › Lead Database — All Leads, Kanban, Unassigned (with reason),
/// Team Oversight, and Assignment History, plus 5-tab Lead Detail (Overview,
/// Activities, Follow-ups, Quotations, History) & CSV Import.
class CrmLeadsScreen extends StatefulWidget {
  const CrmLeadsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CrmLeadsScreen> createState() => _CrmLeadsScreenState();
}

class _CrmLeadsScreenState extends State<CrmLeadsScreen> {
  String _tab = 'leads';
  Map<String, String> _filters = {};
  int _tick = 0;
  CrmLeadMeta _meta = const CrmLeadMeta();

  CrmLeadAccess get _access => CrmLeadAccess.from(widget.ctx);

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final m = await CrmLeadMeta.load(widget.ctx, _access);
    if (mounted) setState(() => _meta = m);
  }

  Future<void> _openLeadDetail(Map<String, dynamic> l) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => CrmLeadDetailScreen(
        ctx: widget.ctx,
        id: '${l['id']}',
        name: '${l['name'] ?? 'Lead'}',
        meta: _meta,
      ),
    ));
    if (changed == true && mounted) setState(() => _tick++);
  }

  Widget _buildLeadList({required bool unassignedOnly}) {
    final filterHash = Object.hashAll(_filters.entries.map((e) => '${e.key}=${e.value}'));
    return PagedList<Map<String, dynamic>>(
      filterKey: '$unassignedOnly|$filterHash|$_tick',
      searchHint: 'Search name, phone, email, company, code…',
      loader: (page, search, cancel) async {
        const size = 25;
        final q = <String, dynamic>{
          'page': page,
          'page_size': size,
          'search': search,
          if (unassignedOnly) 'unassigned_only': true,
          ..._filters,
        };
        if (unassignedOnly) q.remove('assigned_to');
        final d = await widget.ctx.api.get('/crm/leads', query: q, cancel: cancel) as Map;
        return pageOf(d['items'] as List? ?? const [], page: page, pageSize: size, total: toInt(d['total']));
      },
      itemBuilder: (context, l) {
        final rawPhone = l['original_phone']?.toString() ?? l['normalized_phone']?.toString();
        final wa = normalizeWhatsAppPhone(rawPhone);
        return RecordCard(
          title: '${Fmt.text(l['name'])}${l['company_name'] != null ? ' · ${l['company_name']}' : ''}',
          trailing: StatusChip(l['stage_type'] ?? l['status'], label: Fmt.text(l['stage_name'] ?? Fmt.label(l['status']))),
          lines: [
            if (rawPhone != null && rawPhone.trim().isNotEmpty)
              Row(children: [
                const Icon(Icons.call_outlined, size: 14, color: AppColors.slate400),
                const SizedBox(width: 6),
                Expanded(child: Text(rawPhone, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: AppColors.slate600))),
                InkWell(
                  onTap: () => launchUrl(Uri.parse('tel:${PhoneActions.digits(rawPhone)}')),
                  child: const Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Icon(Icons.call, size: 16, color: AppColors.success)),
                ),
                if (wa != null)
                  InkWell(
                    onTap: () => launchUrl(Uri.parse('https://wa.me/$wa'), mode: LaunchMode.externalApplication),
                    child: const Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Icon(Icons.chat_outlined, size: 16, color: AppColors.success)),
                  ),
              ]),
            MetaLine(Icons.person_outline, l['assigned_salesperson_name'] == null ? 'Unassigned' : '${l['assigned_salesperson_name']}'),
            if (unassignedOnly || l['assignment_status'] == 'unassigned')
              MetaLine(Icons.warning_amber_outlined, formatUnassignedReason(l['unassigned_reason']?.toString()), color: AppColors.warning),
            if (l['next_follow_up_at'] != null) MetaLine(Icons.alarm, 'Next follow-up ${Fmt.dateTime(l['next_follow_up_at'])}'),
            if ('${l['company_city'] ?? ''}'.isNotEmpty || '${l['company_gstin'] ?? ''}'.isNotEmpty)
              MetaLine(Icons.location_city_outlined, [l['company_city'], l['company_gstin']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
          ],
          footer: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (l['priority'] != null) StatusChip('neutral', label: Fmt.label('${l['priority']}')),
            if (l['campaign'] != null) StatusChip('neutral', label: '${l['campaign']}'),
            if (l['lead_code'] != null) Text('${l['lead_code']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
            if (_access.canManage)
              TextButton(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                onPressed: () async {
                  final updated = await showReassignLeadSheet(context, ctx: widget.ctx, lead: l, salespeople: _meta.salespeople);
                  if (updated != null && mounted) {
                    showSnack(context, 'Lead reassigned.');
                    setState(() => _tick++);
                  }
                },
                child: const Text('Reassign'),
              ),
          ]),
          onTap: () => _openLeadDetail(l),
        );
      },
    );
  }

  Future<void> _backfillCompanies() async {
    try {
      final res = await widget.ctx.api.post('/crm/leads/backfill-companies', body: const {});
      if (!mounted) return;
      final msg = res is Map ? 'Backfill complete: ${res['linked'] ?? res['updated'] ?? 'done'}' : 'Company backfill complete.';
      showSnack(context, msg);
      setState(() => _tick++);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = _access;
    final tabs = [
      const StageTab(key: 'leads', label: 'All Leads'),
      const StageTab(key: 'kanban', label: 'Kanban'),
      if (access.isManager) const StageTab(key: 'unassigned', label: 'Unassigned'),
      if (access.isManager) const StageTab(key: 'team_oversight', label: 'Team Oversight'),
      if (access.isManager) const StageTab(key: 'history', label: 'History'),
    ];
    if (!tabs.any((t) => t.key == _tab)) _tab = 'leads';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lead Database'),
        actions: [
          IconButton(
            tooltip: 'Call log & follow-ups report',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StandaloneFollowUpsScreen(ctx: widget.ctx))),
          ),
          IconButton(
            tooltip: 'My follow-ups',
            icon: const Icon(Icons.alarm),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FollowUpsScreen(ctx: widget.ctx))),
          ),
          if (_tab == 'leads' || _tab == 'unassigned')
            FilterButton(
              count: _filters.length,
              onPressed: () async {
                final next = await showCrmLeadFilterSheet(
                  context,
                  ctx: widget.ctx,
                  meta: _meta,
                  current: _filters,
                  showAssignmentFilters: access.isManager && _tab != 'unassigned',
                );
                if (next != null && mounted) setState(() => _filters = next);
              },
            ),
          PopupMenuButton<String>(
            onSelected: (action) async {
              if (action == 'import') {
                final changed = await showCrmLeadImportSheet(context, widget.ctx, _meta);
                if (changed == true && mounted) setState(() => _tick++);
              } else if (action == 'workload') {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SalespersonConfigScreen(ctx: widget.ctx)));
              } else if (action == 'pipelines') {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CrmPipelinesScreen(ctx: widget.ctx)));
              } else if (action == 'backfill') {
                await _backfillCompanies();
              } else if (action == 'refresh') {
                await _loadMeta();
                if (mounted) setState(() => _tick++);
              }
            },
            itemBuilder: (_) => [
              if (access.canImport) const PopupMenuItem(value: 'import', child: Text('Import CSV Leads')),
              if (access.canViewDistribution) const PopupMenuItem(value: 'workload', child: Text('Salesperson Workload')),
              if (CrmPipelineAccess.of(widget.ctx).canView || access.canViewDistribution) const PopupMenuItem(value: 'pipelines', child: Text('CRM Pipelines')),
              if (access.canManage) const PopupMenuItem(value: 'backfill', child: Text('Backfill Company Links')),
              const PopupMenuItem(value: 'refresh', child: Text('Refresh')),
            ],
          ),
        ],
      ),
      floatingActionButton: access.canCreate && (_tab == 'leads' || _tab == 'kanban' || _tab == 'unassigned')
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.person_add_alt),
              label: const Text('New lead'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                  builder: (_) => LeadFormScreen(ctx: widget.ctx, meta: _meta),
                ));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: Column(children: [
        StageTabs(tabs: tabs, selected: _tab, onSelect: (k) => setState(() => _tab = k)),
        Expanded(
          child: switch (_tab) {
            'kanban' => CrmKanbanTab(
                ctx: widget.ctx,
                meta: _meta,
                access: access,
                onOpenLead: _openLeadDetail,
                onChanged: () => setState(() => _tick++),
              ),
            'unassigned' => _buildLeadList(unassignedOnly: true),
            'team_oversight' => CrmTeamOversightTab(ctx: widget.ctx),
            'history' => CrmAssignmentHistoryTab(ctx: widget.ctx, salespeople: _meta.salespeople),
            _ => _buildLeadList(unassignedOnly: false),
          },
        ),
      ]),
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

/// Full 5-tab CRM Lead Detail screen matching `CrmLeadsPage.tsx`:
/// Overview (with Interested Products & Reassign) | Activities (All/Manual/System) |
/// Follow-ups (Edit & Sync Task) | Quotations (PDF & Share) | History (Timeline, Stages, Assign).
class CrmLeadDetailScreen extends StatefulWidget {
  const CrmLeadDetailScreen({super.key, required this.ctx, required this.id, required this.name, this.meta});
  final ErpContext ctx;
  final String id;
  final String name;
  final CrmLeadMeta? meta;
  @override
  State<CrmLeadDetailScreen> createState() => _CrmLeadDetailScreenState();
}

class _CrmLeadDetailScreenState extends State<CrmLeadDetailScreen> {
  Key _key = UniqueKey();
  bool _changed = false;
  String _activityFilter = 'all';
  late CrmLeadMeta _meta = widget.meta ?? const CrmLeadMeta();

  @override
  void initState() {
    super.initState();
    if (_meta.salespeople.isEmpty || _meta.pipelines.isEmpty) {
      CrmLeadMeta.load(widget.ctx, CrmLeadAccess.from(widget.ctx)).then((m) {
        if (mounted) setState(() => _meta = m);
      });
    }
  }

  Future<_LeadBundle> _load() async {
    final api = widget.ctx.api;
    final lead = Map<String, dynamic>.from(await api.get('/crm/leads/${widget.id}') as Map);
    final results = await Future.wait([
      api.get('/crm/leads/${widget.id}/activities', query: {'page_size': 50}).catchError((_) => const []),
      api.get('/crm/follow-ups', query: {'lead_id': widget.id, 'status': 'all', 'page_size': 50}).catchError((_) => const []),
    ]);
    var followUps = _rows(results[1]);
    if (followUps.isEmpty) {
      final fallback = await api.get('/crm/leads/${widget.id}/follow-ups').catchError((_) => const []);
      followUps = _rows(fallback);
    }
    return _LeadBundle(lead, _rows(results[0]), followUps);
  }

  void _refresh() {
    _changed = true;
    setState(() => _key = UniqueKey());
  }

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

  Future<void> _scheduleFollowUp(Map<String, dynamic> lead) async {
    final body = await showModalBottomSheet<Map<String, dynamic>>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => const _FollowUpSheet());
    if (body != null) {
      await _post('/crm/leads/${widget.id}/follow-ups', {
        ...body,
        if (lead['assigned_to'] != null) 'assigned_to': lead['assigned_to'],
      }, 'Follow-up scheduled.');
    }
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

  Future<void> _syncTask(Map<String, dynamic> f) async {
    try {
      await widget.ctx.api.post('/crm/follow-ups/${f['id']}/sync-task', body: const {});
      if (mounted) showSnack(context, 'Synced to Workforce Task.');
      _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = CrmLeadAccess.from(widget.ctx);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: DefaultTabController(
        length: 5,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.name, overflow: TextOverflow.ellipsis),
            bottom: const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: 'Overview'),
                Tab(text: 'Activities'),
                Tab(text: 'Follow-ups'),
                Tab(text: 'Quotations'),
                Tab(text: 'History'),
              ],
            ),
          ),
          body: DetailLoader<_LeadBundle>(
            key: _key,
            load: _load,
            builder: (context, b, _) {
              final l = b.lead;
              final canWork = access.canManage || access.canUpdate || (access.isActiveSalesperson && access.canMoveLead(l));
              final pending = b.followUps.where((f) => '${f['status']}'.toLowerCase() == 'pending').toList();
              final past = b.followUps.where((f) => '${f['status']}'.toLowerCase() != 'pending').toList();
              final filteredActivities = b.activities.where((a) {
                if (_activityFilter == 'manual') return a['is_system_event'] != true;
                if (_activityFilter == 'system') return a['is_system_event'] == true;
                return true;
              }).toList();

              return TabBarView(children: [
                // TAB 1: OVERVIEW
                ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), physics: const AlwaysScrollableScrollPhysics(), children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(Fmt.text(l['name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                          StatusChip(l['stage_type'] ?? l['status'], label: Fmt.text(l['stage_name'] ?? Fmt.label(l['status']))),
                        ]),
                        if (l['company_name'] != null)
                          InkWell(
                            onTap: l['company_id'] == null
                                ? null
                                : () => Navigator.of(context).push(MaterialPageRoute(
                                      builder: (_) => CompanyDetailScreen(ctx: widget.ctx, id: '${l['company_id']}', name: '${l['company_name']}'),
                                    )),
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Row(children: [
                                Icon(Icons.business_outlined, size: 15, color: l['company_id'] != null ? AppColors.primary : AppColors.slate500),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${l['company_name']}',
                                    style: TextStyle(color: l['company_id'] != null ? AppColors.primary : null, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                        PhoneActions(phone: (l['original_phone'] ?? l['normalized_phone'])?.toString()),
                        if (l['email'] != null)
                          InkWell(
                            onTap: () => launchUrl(Uri.parse('mailto:${l['email']}')),
                            child: Text('${l['email']}', style: const TextStyle(color: AppColors.primary)),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(spacing: 8, runSpacing: 8, children: [
                      if (canWork)
                        FilledButton.tonalIcon(
                          style: inlineFilledStyle(),
                          icon: const Icon(Icons.view_kanban_outlined, size: 18),
                          label: const Text('Change stage'),
                          onPressed: () async {
                            if (await changeLeadStage(context, widget.ctx, l)) _refresh();
                          },
                        ),
                      if (access.canManage)
                        OutlinedButton.icon(
                          style: inlineOutlinedStyle(),
                          icon: const Icon(Icons.swap_horiz, size: 18),
                          label: const Text('Reassign'),
                          onPressed: () async {
                            final updated = await showReassignLeadSheet(context, ctx: widget.ctx, lead: l, salespeople: _meta.salespeople);
                            if (updated != null && mounted) {
                              showSnack(context, 'Lead reassigned.');
                              _refresh();
                            }
                          },
                        ),
                      if (access.canUpdate || access.canCreate || access.canManage)
                        OutlinedButton.icon(
                          style: inlineOutlinedStyle(),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: const Text('Edit'),
                          onPressed: () async {
                            final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                              builder: (_) => LeadFormScreen(ctx: widget.ctx, existing: l, meta: _meta),
                            ));
                            if (ok == true) _refresh();
                          },
                        ),
                    ]),
                  ),
                  CrmLeadProductsCard(
                    ctx: widget.ctx,
                    leadId: widget.id,
                    canAdd: canWork,
                    canRemove: access.canManage,
                  ),
                  DetailSection(title: 'Lead', rows: [
                    ('Code', Fmt.text(l['lead_code'])),
                    ('Pipeline', Fmt.text(l['pipeline_name'])),
                    ('Stage', Fmt.text(l['stage_name'])),
                    ('Status', Fmt.label(l['status'])),
                    ('Priority', Fmt.label(l['priority'])),
                    ('Salesperson', l['assigned_salesperson_name'] == null ? 'Unassigned' : '${l['assigned_salesperson_name']}'),
                    ('Assignment', Fmt.label('${l['assignment_status'] ?? ''}')),
                    if (l['assignment_status'] == 'unassigned') ('Unassigned reason', formatUnassignedReason(l['unassigned_reason']?.toString())),
                    ('Campaign', Fmt.text(l['campaign'])),
                    ('Source', [l['source_type'], l['source_detail']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                    ('City / GSTIN', [l['company_city'], l['company_gstin']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                    ('Last contacted', Fmt.dateTime(l['last_contacted_at'])),
                    ('Next follow-up', Fmt.dateTime(l['next_follow_up_at'])),
                    ('Lost reason', Fmt.text(l['lost_reason'])),
                    ('Created', Fmt.dateTime(l['created_at'])),
                  ]),
                ]),

                // TAB 2: ACTIVITIES
                Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: Row(children: [
                      Expanded(
                        child: Wrap(spacing: 6, children: [
                          for (final f in const [('all', 'All'), ('manual', 'Manual'), ('system', 'System')])
                            ChoiceChip(
                              label: Text(f.$2),
                              selected: _activityFilter == f.$1,
                              onSelected: (_) => setState(() => _activityFilter = f.$1),
                              visualDensity: VisualDensity.compact,
                            ),
                        ]),
                      ),
                      if (canWork)
                        FilledButton.icon(
                          style: inlineFilledStyle(),
                          onPressed: _logActivity,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Log Activity'),
                        ),
                    ]),
                  ),
                  Expanded(
                    child: filteredActivities.isEmpty
                        ? ListView(children: const [SizedBox(height: 80), EmptyState(icon: Icons.event_note_outlined, title: noDataText)])
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                            itemCount: filteredActivities.length,
                            itemBuilder: (_, i) {
                              final a = filteredActivities[i];
                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                child: ListTile(
                                  leading: Icon(_activityIcon('${a['activity_type']}')),
                                  title: Text([Fmt.label(a['activity_type']), a['subject'], a['outcome']].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
                                  subtitle: Text([
                                    if ('${a['description'] ?? ''}'.isNotEmpty) '${a['description']}',
                                    [
                                      if (a['created_by_name'] != null) '${a['created_by_name']}',
                                      if (a['is_system_event'] == true) 'System',
                                      Fmt.dateTime(a['activity_at'] ?? a['created_at']),
                                    ].join(' · '),
                                  ].join('\n')),
                                ),
                              );
                            },
                          ),
                  ),
                ]),

                // TAB 3: FOLLOW-UPS
                Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    child: Row(children: [
                      Expanded(child: Text('Follow-ups (${b.followUps.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                      if (canWork)
                        FilledButton.icon(
                          style: inlineFilledStyle(),
                          onPressed: () => _scheduleFollowUp(l),
                          icon: const Icon(Icons.alarm_add, size: 18),
                          label: const Text('Schedule'),
                        ),
                    ]),
                  ),
                  Expanded(
                    child: b.followUps.isEmpty
                        ? ListView(children: const [SizedBox(height: 80), EmptyState(icon: Icons.alarm, title: noDataText)])
                        : ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
                            if (pending.isNotEmpty) ...[
                              Text('Pending (${pending.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              for (final f in pending)
                                Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Row(children: [
                                        Expanded(child: Text('${Fmt.label(f['follow_up_type'])} · ${Fmt.dateTime(f['due_at'])}', style: const TextStyle(fontWeight: FontWeight.w700))),
                                        if (f['is_overdue'] == true) const StatusChip('cancel', label: 'Overdue'),
                                      ]),
                                      if ('${f['notes'] ?? ''}'.isNotEmpty) Text('${f['notes']}'),
                                      if (f['assignee_name'] != null) Text('Assignee: ${f['assignee_name']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                                      if (canWork)
                                        Wrap(spacing: 6, children: [
                                          TextButton(onPressed: () => _closeFollowUp(f, 'completed'), child: const Text('Complete')),
                                          TextButton(
                                            onPressed: () async {
                                              if (await openEditFollowUpSheet(context, widget.ctx, f)) _refresh();
                                            },
                                            child: const Text('Edit'),
                                          ),
                                          TextButton(onPressed: () => _closeFollowUp(f, 'cancelled'), child: const Text('Cancel')),
                                          if (f['task_id'] == null) TextButton(onPressed: () => _syncTask(f), child: const Text('Sync Task')),
                                        ]),
                                    ]),
                                  ),
                                ),
                            ],
                            if (past.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text('Past Follow-ups (${past.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              for (final f in past)
                                Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    title: Text('${Fmt.label(f['follow_up_type'])} · ${Fmt.dateTime(f['due_at'])}'),
                                    subtitle: Text([Fmt.label(f['status']), f['notes']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                                  ),
                                ),
                            ],
                          ]),
                  ),
                ]),

                // TAB 4: QUOTATIONS
                CrmLeadQuotationsTab(ctx: widget.ctx, lead: l, access: access, onChanged: _refresh),

                // TAB 5: HISTORY (Timeline, Stage History, Assignments)
                CrmLeadHistoryTab(ctx: widget.ctx, leadId: widget.id),
              ]);
            },
          ),
        ),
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
