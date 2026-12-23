import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'crm_leads_helpers.dart';
import 'forms/crm_forms.dart';

/// Kanban Pipeline view matching `CrmLeadsPage.tsx` (`activeTab === 'kanban'`).
class CrmKanbanTab extends StatefulWidget {
  const CrmKanbanTab({
    super.key,
    required this.ctx,
    required this.meta,
    required this.access,
    required this.onOpenLead,
    required this.onChanged,
  });

  final ErpContext ctx;
  final CrmLeadMeta meta;
  final CrmLeadAccess access;
  final ValueChanged<Map<String, dynamic>> onOpenLead;
  final VoidCallback onChanged;

  @override
  State<CrmKanbanTab> createState() => _CrmKanbanTabState();
}

class _CrmKanbanTabState extends State<CrmKanbanTab> {
  String? _pipelineId;
  String? _selectedStageId;
  List<Map<String, dynamic>> _stages = const [];
  List<Map<String, dynamic>> _leads = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initPipeline();
  }

  @override
  void didUpdateWidget(covariant CrmKanbanTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pipelineId == null && widget.meta.pipelines.isNotEmpty) {
      _initPipeline();
    }
  }

  void _initPipeline() {
    if (widget.meta.pipelines.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    _pipelineId ??= '${widget.meta.pipelines.first['id']}';
    _load();
  }

  Future<void> _load() async {
    final pid = _pipelineId;
    if (pid == null || pid.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        widget.ctx.api.get('/crm/pipelines/$pid'),
        widget.ctx.api.get('/crm/leads', query: {'pipeline_id': pid, 'page_size': 100}),
      ]);
      final pipe = res[0] is Map ? Map<String, dynamic>.from(res[0] as Map) : const <String, dynamic>{};
      final rawStages = (pipe['stages'] is List ? pipe['stages'] as List : const [])
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .where((s) => s['is_active'] != false)
          .toList()
        ..sort((a, b) => toInt(a['stage_order']).compareTo(toInt(b['stage_order'])));
      final leadsMap = res[1] is Map ? res[1] as Map : const {};
      final rawLeads = (leadsMap['items'] is List ? leadsMap['items'] as List : const [])
          .whereType<Map>()
          .map((l) => Map<String, dynamic>.from(l))
          .toList();
      if (!mounted) return;
      setState(() {
        _stages = rawStages;
        _leads = rawLeads;
        if (_stages.isNotEmpty && !_stages.any((s) => '${s['id']}' == _selectedStageId)) {
          _selectedStageId = '${_stages.first['id']}';
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.meta.pipelines.isEmpty && !_loading) {
      return const EmptyState(icon: Icons.view_kanban_outlined, title: noDataText, message: 'No active CRM pipelines configured');
    }
    final filteredLeads = _selectedStageId == null
        ? _leads
        : _leads.where((l) => '${l['stage_id']}' == _selectedStageId).toList();

    return Column(children: [
      if (widget.meta.pipelines.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: DropdownButtonFormField<String>(
            value: widget.meta.pipelines.any((p) => '${p['id']}' == _pipelineId) ? _pipelineId : null,
            decoration: const InputDecoration(labelText: 'Pipeline', isDense: true),
            items: [for (final p in widget.meta.pipelines) DropdownMenuItem(value: '${p['id']}', child: Text('${p['name'] ?? ''}'))],
            onChanged: (v) {
              setState(() {
                _pipelineId = v;
                _selectedStageId = null;
              });
              _load();
            },
          ),
        ),
      if (_stages.isNotEmpty)
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            itemCount: _stages.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final st = _stages[i];
              final stId = '${st['id']}';
              final count = _leads.where((l) => '${l['stage_id']}' == stId).length;
              return ChoiceChip(
                label: Text('${st['name']} ($count)'),
                selected: stId == _selectedStageId,
                onSelected: (_) => setState(() => _selectedStageId = stId),
                visualDensity: VisualDensity.compact,
              );
            },
          ),
        ),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      ErrorBanner(_error!),
                      const SizedBox(height: 12),
                      OutlinedButton(style: inlineOutlinedStyle(), onPressed: _load, child: const Text('Retry')),
                    ]),
                  )
                : filteredLeads.isEmpty
                    ? RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(children: const [
                          SizedBox(height: 80),
                          EmptyState(icon: Icons.view_kanban_outlined, title: noDataText, message: 'No leads in this stage'),
                        ]),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                          itemCount: filteredLeads.length,
                          itemBuilder: (_, i) {
                            final l = filteredLeads[i];
                            return RecordCard(
                              title: '${Fmt.text(l['name'])}${l['company_name'] != null ? ' · ${l['company_name']}' : ''}',
                              trailing: StatusChip(l['priority'] ?? 'neutral', label: Fmt.label('${l['priority'] ?? ''}')),
                              lines: [
                                if ('${l['original_phone'] ?? ''}'.isNotEmpty) MetaLine(Icons.call_outlined, '${l['original_phone']}'),
                                MetaLine(Icons.person_outline, l['assigned_salesperson_name'] == null ? 'Unassigned' : '${l['assigned_salesperson_name']}'),
                              ],
                              footer: Wrap(spacing: 8, children: [
                                if (widget.access.canMoveLead(l))
                                  OutlinedButton(
                                    style: inlineOutlinedStyle(),
                                    onPressed: () async {
                                      if (await changeLeadStage(context, widget.ctx, l)) {
                                        widget.onChanged();
                                        await _load();
                                      }
                                    },
                                    child: const Text('Move Stage'),
                                  ),
                                if (widget.access.canManage)
                                  OutlinedButton(
                                    style: inlineOutlinedStyle(),
                                    onPressed: () async {
                                      final updated = await showReassignLeadSheet(
                                        context,
                                        ctx: widget.ctx,
                                        lead: l,
                                        salespeople: widget.meta.salespeople,
                                      );
                                      if (updated != null) {
                                        widget.onChanged();
                                        await _load();
                                      }
                                    },
                                    child: const Text('Reassign'),
                                  ),
                              ]),
                              onTap: () => widget.onOpenLead(l),
                            );
                          },
                        ),
                      ),
      ),
    ]);
  }
}

/// Manager Team Oversight view matching `GET /crm/team-oversight` & `GET /crm/daily-work/summary`.
class CrmTeamOversightTab extends StatefulWidget {
  const CrmTeamOversightTab({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<CrmTeamOversightTab> createState() => _CrmTeamOversightTabState();
}

class _CrmTeamOversightTabState extends State<CrmTeamOversightTab> {
  Map<String, dynamic>? _oversight;
  Map<String, dynamic>? _daily;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        widget.ctx.api.get('/crm/team-oversight'),
        widget.ctx.api.get('/crm/daily-work/summary').catchError((_) => null),
      ]);
      if (!mounted) return;
      setState(() {
        _oversight = res[0] is Map ? Map<String, dynamic>.from(res[0] as Map) : null;
        _daily = res[1] is Map ? Map<String, dynamic>.from(res[1] as Map) : null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _kpiCard(String label, dynamic val, Color color) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$val', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.slate500)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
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
    final o = _oversight;
    if (o == null) {
      return const EmptyState(icon: Icons.groups_outlined, title: noDataText);
    }
    final reps = (o['reps'] is List ? o['reps'] as List : const []).whereType<Map>().toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
        if (o['department_name'] != null || o['scope_type'] != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Scope: ${o['department_name'] ?? Fmt.label('${o['scope_type']}')}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.slate500),
            ),
          ),
        Row(children: [
          _kpiCard('Active Leads', toInt(o['total_active_leads']), AppColors.primary),
          _kpiCard('Overdue', toInt(o['total_overdue_follow_ups']), AppColors.danger),
          _kpiCard('Due Today', toInt(o['total_due_today_follow_ups']), AppColors.warning),
        ]),
        Row(children: [
          _kpiCard('Won (Month)', toInt(o['total_month_won']), AppColors.success),
          _kpiCard('Lost (Month)', toInt(o['total_month_lost']), AppColors.danger),
        ]),
        if (_daily != null) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.today_outlined),
              title: Text('My Daily Work · ${_daily!['salesperson_name'] ?? ''}'),
              subtitle: Text(
                'Active: ${toInt(_daily!['active_leads'])} · Overdue: ${toInt(_daily!['overdue_follow_ups'])} · '
                'Today: ${toInt(_daily!['due_today_follow_ups'])} · Upcoming: ${toInt(_daily!['upcoming_follow_ups'])}',
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text('Salesperson Breakdown (${reps.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 6),
        if (reps.isEmpty)
          const EmptyState(icon: Icons.person_outline, title: noDataText, message: 'No salespeople in team scope')
        else
          for (final r in reps)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${r['salesperson_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))),
                    StatusChip('active', label: '${toInt(r['active_lead_count'])} Active'),
                  ]),
                  if ('${r['salesperson_email'] ?? ''}'.isNotEmpty)
                    Text('${r['salesperson_email']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    Text('Overdue: ${toInt(r['overdue_follow_up_count'])}', style: const TextStyle(color: AppColors.danger, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text('Today: ${toInt(r['due_today_follow_up_count'])}', style: const TextStyle(color: AppColors.warning, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text('Won: ${toInt(r['month_won_count'])}', style: const TextStyle(color: AppColors.success, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text('Lost: ${toInt(r['month_lost_count'])}', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5)),
                  ]),
                  if (r['stage_distribution'] is List && (r['stage_distribution'] as List).isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final sd in (r['stage_distribution'] as List).whereType<Map>())
                        StatusChip('neutral', label: '${sd['stage_name']}: ${toInt(sd['count'])}'),
                    ]),
                  ],
                ]),
              ),
            ),
      ]),
    );
  }
}

/// Global CRM Assignment History tab (`GET /crm/assignment-history`).
class CrmAssignmentHistoryTab extends StatefulWidget {
  const CrmAssignmentHistoryTab({super.key, required this.ctx, required this.salespeople, this.leadId});
  final ErpContext ctx;
  final List<Map<String, dynamic>> salespeople;
  final String? leadId;

  @override
  State<CrmAssignmentHistoryTab> createState() => _CrmAssignmentHistoryTabState();
}

class _CrmAssignmentHistoryTabState extends State<CrmAssignmentHistoryTab> {
  String _salespersonId = '';

  @override
  Widget build(BuildContext context) {
    return PagedList<Map<String, dynamic>>(
      filterKey: 'assign|${widget.leadId ?? ''}|$_salespersonId',
      searchHint: 'Filter lead code, name, owner, reason…',
      header: widget.leadId == null && widget.salespeople.isNotEmpty
          ? Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: DropdownButtonFormField<String>(
                value: _salespersonId,
                decoration: const InputDecoration(labelText: 'Filter by Salesperson', isDense: true),
                items: [
                  const DropdownMenuItem(value: '', child: Text('All Salespeople')),
                  for (final sp in widget.salespeople)
                    DropdownMenuItem(value: '${sp['user_id'] ?? sp['id']}', child: Text(salespersonLabel(sp))),
                ],
                onChanged: (v) => setState(() => _salespersonId = v ?? ''),
              ),
            )
          : null,
      loader: (page, search, cancel) async {
        const size = 25;
        final d = await widget.ctx.api.get('/crm/assignment-history', query: {
          'page': page,
          'page_size': size,
          if (widget.leadId != null) 'lead_id': widget.leadId,
          if (_salespersonId.isNotEmpty) 'salesperson_id': _salespersonId,
        }, cancel: cancel) as Map;
        var items = d['items'] as List? ?? const [];
        final q = search.trim().toLowerCase();
        if (q.isNotEmpty) {
          items = items.where((r) => '$r'.toLowerCase().contains(q)).toList();
        }
        return pageOf(items, page: page, pageSize: size, total: q.isEmpty ? toInt(d['total']) : items.length);
      },
      itemBuilder: (_, h) => RecordCard(
        title: '${h['lead_code'] ?? ''} · ${h['lead_name'] ?? 'Lead'}',
        trailing: StatusChip('neutral', label: Fmt.label('${h['assignment_method'] ?? ''}')),
        lines: [
          MetaLine(Icons.swap_horiz, '${h['previous_owner_name'] ?? 'Unassigned'} → ${h['new_owner_name'] ?? 'Unassigned'}'),
          if ('${h['reason'] ?? ''}'.isNotEmpty) MetaLine(Icons.notes_outlined, '${h['reason']}'),
          MetaLine(
            Icons.event_outlined,
            [
              if (h['assigned_by_name'] != null) 'By ${h['assigned_by_name']}',
              if (h['batch_name'] != null) 'Batch: ${h['batch_name']}',
              Fmt.dateTime(h['created_at']),
            ].where((s) => s.isNotEmpty && s != '-').join(' · '),
          ),
        ],
      ),
    );
  }
}

/// Per-lead unified History tab (`timeline`, `stage-history`, `assignment-history`).
class CrmLeadHistoryTab extends StatefulWidget {
  const CrmLeadHistoryTab({super.key, required this.ctx, required this.leadId});
  final ErpContext ctx;
  final String leadId;

  @override
  State<CrmLeadHistoryTab> createState() => _CrmLeadHistoryTabState();
}

class _CrmLeadHistoryTabState extends State<CrmLeadHistoryTab> {
  String _mode = 'timeline';
  List<Map<String, dynamic>> _timeline = const [];
  List<Map<String, dynamic>> _stages = const [];
  List<Map<String, dynamic>> _assignments = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        widget.ctx.api.get('/crm/leads/${widget.leadId}/timeline').catchError((_) => const {'items': []}),
        widget.ctx.api.get('/crm/leads/${widget.leadId}/stage-history').catchError((_) => const {'items': []}),
        widget.ctx.api.get('/crm/assignment-history', query: {'lead_id': widget.leadId, 'page_size': 50}).catchError((_) => const {'items': []}),
      ]);
      List<Map<String, dynamic>> extract(dynamic d) {
        final raw = d is List ? d : (d is Map ? (d['items'] ?? d['data'] ?? const []) : const []);
        return (raw as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      if (!mounted) return;
      setState(() {
        _timeline = extract(res[0]);
        _stages = extract(res[1]);
        _assignments = extract(res[2]);
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: ErrorBanner(_error!));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'timeline', label: Text('Timeline (${_timeline.length})')),
            ButtonSegment(value: 'stages', label: Text('Stages (${_stages.length})')),
            ButtonSegment(value: 'assign', label: Text('Assign (${_assignments.length})')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: () {
            if (_mode == 'timeline') {
              if (_timeline.isEmpty) {
                return ListView(children: const [SizedBox(height: 80), EmptyState(icon: Icons.timeline, title: noDataText)]);
              }
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _timeline.length,
                itemBuilder: (_, i) {
                  final t = _timeline[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: StatusChip('neutral', label: Fmt.label('${t['timeline_type'] ?? ''}')),
                      title: Text('${t['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([t['description'], t['actor_name'], Fmt.dateTime(t['timestamp'])].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
                    ),
                  );
                },
              );
            }
            if (_mode == 'stages') {
              if (_stages.isEmpty) {
                return ListView(children: const [SizedBox(height: 80), EmptyState(icon: Icons.swap_vert, title: noDataText)]);
              }
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _stages.length,
                itemBuilder: (_, i) {
                  final s = _stages[i];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.view_kanban_outlined),
                      title: Text('${s['from_stage_name'] ?? 'Initial'} → ${s['to_stage_name'] ?? ''}'),
                      subtitle: Text([s['reason'], s['changed_by_name'], Fmt.dateTime(s['changed_at'] ?? s['created_at'])].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
                    ),
                  );
                },
              );
            }
            if (_assignments.isEmpty) {
              return ListView(children: const [SizedBox(height: 80), EmptyState(icon: Icons.assignment_ind_outlined, title: noDataText)]);
            }
            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: _assignments.length,
              itemBuilder: (_, i) {
                final a = _assignments[i];
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: const Icon(Icons.person_outline),
                    title: Text('${a['previous_owner_name'] ?? 'Unassigned'} → ${a['new_owner_name'] ?? 'Unassigned'}'),
                    subtitle: Text([Fmt.label('${a['assignment_method']}'), a['reason'], a['assigned_by_name'], Fmt.dateTime(a['created_at'])].where((e) => e != null && '$e'.isNotEmpty && e != '-').join(' · ')),
                  ),
                );
              },
            );
          }(),
        ),
      ),
    ]);
  }
}

/// Interested Products card inside Lead Detail Overview (`/crm/leads/{id}/products`).
class CrmLeadProductsCard extends StatefulWidget {
  const CrmLeadProductsCard({
    super.key,
    required this.ctx,
    required this.leadId,
    required this.canAdd,
    required this.canRemove,
  });

  final ErpContext ctx;
  final String leadId;
  final bool canAdd;
  final bool canRemove;

  @override
  State<CrmLeadProductsCard> createState() => _CrmLeadProductsCardState();
}

class _CrmLeadProductsCardState extends State<CrmLeadProductsCard> {
  List<Map<String, dynamic>> _products = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await fetchLookup(widget.ctx, '/crm/leads/${widget.leadId}/products');
    if (mounted) {
      setState(() {
        _products = rows;
        _loading = false;
      });
    }
  }

  Future<void> _add() async {
    final catalog = await fetchLookup(widget.ctx, '/crm/products/lookup', query: {'limit': 50});
    if (!mounted) return;
    final picked = await showSearchPicker(
      context,
      title: 'Associate Product',
      rows: catalog,
      labelOf: (r) => '${r['product_name'] ?? ''}${r['product_code'] != null ? ' (${r['product_code']})' : ''}',
    );
    if (picked == null) return;
    try {
      await widget.ctx.api.post('/crm/leads/${widget.leadId}/products', body: {'product_id': picked['id']});
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _remove(String productId) async {
    try {
      await widget.ctx.api.delete('/crm/leads/${widget.leadId}/products/$productId');
      await _load();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('Interested Products (${_products.length})', style: const TextStyle(fontWeight: FontWeight.w700))),
              if (widget.canAdd)
                TextButton.icon(onPressed: _add, icon: const Icon(Icons.add, size: 18), label: const Text('Add')),
            ]),
            if (_loading)
              const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator()))
            else if (_products.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text(noDataText, style: TextStyle(color: AppColors.slate500)))
            else
              for (final p in _products)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.inventory_2_outlined, size: 18),
                  title: Text('${p['product_name'] ?? ''}'),
                  subtitle: Text([p['product_code'], p['uom'], p['notes']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                  trailing: widget.canRemove
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18, color: AppColors.danger),
                          onPressed: () => _remove('${p['product_id'] ?? p['id']}'),
                        )
                      : null,
                ),
          ]),
        ),
      ),
    );
  }
}
