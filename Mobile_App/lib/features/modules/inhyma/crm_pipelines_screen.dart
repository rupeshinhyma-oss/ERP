import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';

/// Permission matrix for CRM Pipeline Setup matching backend `crm/routes.py`.
class CrmPipelineAccess {
  const CrmPipelineAccess({
    required this.canView,
    required this.canCreate,
    required this.canManage,
  });

  final bool canView;
  final bool canCreate;
  final bool canManage;

  factory CrmPipelineAccess.of(ErpContext ctx) {
    final manage = ctx.isSuperAdmin || ctx.can('crm.pipelines.manage');
    final salesperson = ctx.isActiveSalesperson('pipelines');
    final view = manage ||
        salesperson ||
        ctx.canAny(const ['crm.pipelines.view', 'crm.leads.view', 'crm.leads.manage']);
    return CrmPipelineAccess(
      canView: view,
      canCreate: manage || salesperson,
      canManage: manage,
    );
  }
}

/// Standard 5-stage CRM pipeline template matching web `STANDARD_TEMPLATE_STAGES`.
List<Map<String, dynamic>> standardPipelineTemplateStages() => [
      {'name': 'New Lead', 'stage_order': 1, 'stage_type': 'open', 'is_initial': true, 'is_active': true},
      {'name': 'Contacted', 'stage_order': 2, 'stage_type': 'open', 'is_initial': false, 'is_active': true},
      {'name': 'Proposal Sent', 'stage_order': 3, 'stage_type': 'open', 'is_initial': false, 'is_active': true},
      {'name': 'Closed Won', 'stage_order': 4, 'stage_type': 'won', 'is_initial': false, 'is_active': true},
      {'name': 'Closed Lost', 'stage_order': 5, 'stage_type': 'lost', 'is_initial': false, 'is_active': true},
    ];

List<Map<String, dynamic>> customInitialStages() => [
      {'name': 'New Lead', 'stage_order': 1, 'stage_type': 'open', 'is_initial': true, 'is_active': true},
    ];

/// Validates draft pipeline stages before creating a pipeline. Returns error text or `null`.
String? validateDraftPipelineStages(List<Map<String, dynamic>> stages) {
  if (stages.isEmpty) return 'Add at least one stage to the pipeline.';
  final seen = <String>{};
  var initialCount = 0;
  for (final s in stages) {
    final name = '${s['name'] ?? ''}'.trim();
    if (name.isEmpty) return 'Every stage must have a name.';
    if (name.length > 100) return 'Stage name "$name" must be 100 characters or less.';
    if (!seen.add(name.toLowerCase())) return 'Duplicate stage name "$name". Stage names must be unique.';
    final type = '${s['stage_type'] ?? 'open'}'.toLowerCase();
    if (type != 'open' && type != 'won' && type != 'lost') return 'Invalid stage type for "$name".';
    final isInitial = s['is_initial'] == true;
    if (isInitial && type != 'open') return 'Only an "Open" stage can be marked as the initial stage.';
    if (isInitial) initialCount++;
  }
  if (initialCount != 1) return 'Exactly one Open stage must be marked as the Initial stage.';
  return null;
}

/// Inhyma › CRM › Pipeline Setup — search, filter, template/custom builder, and stage manager.
class CrmPipelinesScreen extends StatefulWidget {
  const CrmPipelinesScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<CrmPipelinesScreen> createState() => _CrmPipelinesScreenState();
}

class _CrmPipelinesScreenState extends State<CrmPipelinesScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _statusFilter = 'all';
  List<Map<String, dynamic>> _pipelines = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final access = CrmPipelineAccess.of(widget.ctx);
    if (!access.canView) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = _pipelines.isEmpty;
      _error = null;
    });
    try {
      final raw = await widget.ctx.api.get('/crm/pipelines');
      final items = raw is List
          ? raw
          : (raw is Map ? (raw['items'] ?? raw['records'] ?? raw['data'] ?? const []) as List : const []);
      final list = items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      if (mounted) setState(() => _pipelines = list);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _pipelines.where((p) {
      final active = p['is_active'] == true;
      if (_statusFilter == 'active' && !active) return false;
      if (_statusFilter == 'inactive' && active) return false;
      if (q.isEmpty) return true;
      final name = '${p['name'] ?? ''}'.toLowerCase();
      final desc = '${p['description'] ?? ''}'.toLowerCase();
      return name.contains(q) || desc.contains(q);
    }).toList();
  }

  Future<void> _runPipelineAction(Future<void> Function() task, String successMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
      if (!mounted) return;
      showSnack(context, successMessage);
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e is ApiException ? e.message : '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openForm([Map<String, dynamic>? existing]) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CrmPipelineFormScreen(ctx: widget.ctx, existing: existing),
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<void> _openStages(Map<String, dynamic> pipeline) async {
    final id = '${pipeline['id'] ?? ''}';
    if (id.isEmpty) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CrmPipelineStagesScreen(
          ctx: widget.ctx,
          pipelineId: id,
          initialName: '${pipeline['name'] ?? 'Pipeline'}',
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _deletePipeline(Map<String, dynamic> p) async {
    final isDefault = p['is_default'] == true;
    if (isDefault) {
      showSnack(context, 'Default pipeline cannot be deleted. Set another pipeline as default first.', error: true);
      return;
    }
    final leadCount = toInt(p['lead_count']);
    final ok = await _confirmAction(
      context,
      title: 'Delete Pipeline?',
      message: leadCount > 0
          ? 'Pipeline "${p['name']}" has $leadCount leads linked. Reassign leads first or confirm if backend permits deletion.'
          : 'Delete "${p['name']}" and its stages permanently? This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (ok != true) return;
    await _runPipelineAction(
      () => widget.ctx.api.delete('/crm/pipelines/${p['id']}'),
      'Pipeline deleted',
    );
  }

  Future<void> _toggleActive(Map<String, dynamic> p) async {
    final isActive = p['is_active'] == true;
    if (p['is_default'] == true && isActive) {
      showSnack(context, 'Set another pipeline as default before deactivating this pipeline.', error: true);
      return;
    }
    final verb = isActive ? 'Deactivate' : 'Activate';
    final ok = await _confirmAction(
      context,
      title: '$verb Pipeline?',
      message: isActive
          ? 'Deactivate "${p['name']}"? New leads will not be added to inactive pipelines.'
          : 'Activate "${p['name']}"?',
      confirmLabel: verb,
    );
    if (ok != true) return;
    await _runPipelineAction(
      () => widget.ctx.api.post('/crm/pipelines/${p['id']}/toggle-active', body: const {}),
      'Pipeline ${isActive ? 'deactivated' : 'activated'}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = CrmPipelineAccess.of(widget.ctx);
    final activeCount = _pipelines.where((p) => p['is_active'] == true).length;
    final inactiveCount = _pipelines.length - activeCount;
    final filtered = _filtered;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pipeline Setup'),
        actions: [
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _busy ? null : _load),
        ],
      ),
      floatingActionButton: access.canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('New Pipeline'),
              onPressed: _busy ? null : () => _openForm(),
            )
          : null,
      body: !access.canView
          ? const EmptyState(
              icon: Icons.lock_outline,
              title: 'Access restricted',
              message: 'You do not have permission to view CRM pipelines.',
            )
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search pipelines by name or description...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () => setState(() => _searchCtrl.clear()),
                          ),
                    isDense: true,
                  ),
                ),
              ),
              StageTabs(
                tabs: [
                  StageTab(key: 'all', label: 'All', count: _pipelines.length),
                  StageTab(key: 'active', label: 'Active', count: activeCount),
                  StageTab(key: 'inactive', label: 'Inactive', count: inactiveCount),
                ],
                selected: _statusFilter,
                onSelect: (k) => setState(() => _statusFilter = k),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: filtered.isEmpty
                            ? ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                children: [
                                  const SizedBox(height: 64),
                                  EmptyState(
                                    icon: Icons.view_week_outlined,
                                    title: noDataText,
                                    message: _searchCtrl.text.trim().isNotEmpty || _statusFilter != 'all'
                                        ? 'No pipelines match the active search or filter.'
                                        : 'Create a pipeline to organize CRM lead stages.',
                                    action: access.canCreate
                                        ? FilledButton.icon(
                                            style: inlineFilledStyle(),
                                            icon: const Icon(Icons.add, size: 18),
                                            label: const Text('New Pipeline'),
                                            onPressed: () => _openForm(),
                                          )
                                        : null,
                                  ),
                                ],
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.fromLTRB(12, 6, 12, 92),
                                itemCount: filtered.length,
                                itemBuilder: (_, i) => _PipelineCard(
                                  pipeline: filtered[i],
                                  access: access,
                                  busy: _busy,
                                  onOpenStages: () => _openStages(filtered[i]),
                                  onEdit: () => _openForm(filtered[i]),
                                  onSetDefault: () => _runPipelineAction(
                                    () => widget.ctx.api.post('/crm/pipelines/${filtered[i]['id']}/set-default', body: const {}),
                                    'Default pipeline updated',
                                  ),
                                  onToggleActive: () => _toggleActive(filtered[i]),
                                  onDelete: () => _deletePipeline(filtered[i]),
                                ),
                              ),
                      ),
              ),
            ]),
    );
  }
}

class _PipelineCard extends StatelessWidget {
  const _PipelineCard({
    required this.pipeline,
    required this.access,
    required this.busy,
    required this.onOpenStages,
    required this.onEdit,
    required this.onSetDefault,
    required this.onToggleActive,
    required this.onDelete,
  });

  final Map<String, dynamic> pipeline;
  final CrmPipelineAccess access;
  final bool busy;
  final VoidCallback onOpenStages;
  final VoidCallback onEdit;
  final VoidCallback onSetDefault;
  final VoidCallback onToggleActive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isActive = pipeline['is_active'] == true;
    final isDefault = pipeline['is_default'] == true;
    final desc = '${pipeline['description'] ?? ''}'.trim();
    final stageCount = toInt(pipeline['stage_count']);
    final leadCount = toInt(pipeline['lead_count']);
    final created = pipeline['created_at'] != null ? Fmt.date('${pipeline['created_at']}') : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: RecordCard(
        title: '${pipeline['name'] ?? '-'}',
        onTap: onOpenStages,
        trailing: Wrap(
          spacing: 6,
          children: [
            if (isDefault) const _TagChip('DEFAULT', AppColors.primary),
            StatusChip(isActive ? 'active' : 'inactive', label: isActive ? 'Active' : 'Inactive'),
          ],
        ),
        lines: [
          if (desc.isNotEmpty) MetaLine(Icons.notes_outlined, desc),
          MetaLine(Icons.layers_outlined, '$stageCount ${stageCount == 1 ? 'stage' : 'stages'}  •  $leadCount ${leadCount == 1 ? 'lead' : 'leads'}'),
          if (created != null && created != '-') MetaLine(Icons.schedule, 'Created $created'),
        ],
        footer: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              style: inlineFilledStyle(minimumSize: const Size(0, 36)),
              icon: const Icon(Icons.view_week_outlined, size: 16),
              label: Text(access.canManage ? 'Manage Stages' : 'View Stages'),
              onPressed: busy ? null : onOpenStages,
            ),
            if (access.canManage) ...[
              OutlinedButton.icon(
                style: inlineOutlinedStyle(minimumSize: const Size(0, 36)),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
                onPressed: busy ? null : onEdit,
              ),
              if (!isDefault && isActive)
                OutlinedButton.icon(
                  style: inlineOutlinedStyle(minimumSize: const Size(0, 36)),
                  icon: const Icon(Icons.star_outline, size: 16),
                  label: const Text('Set Default'),
                  onPressed: busy ? null : onSetDefault,
                ),
              OutlinedButton.icon(
                style: inlineOutlinedStyle(
                  foregroundColor: isActive ? AppColors.warning : AppColors.success,
                  minimumSize: const Size(0, 36),
                ),
                icon: Icon(isActive ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 16),
                label: Text(isActive ? 'Deactivate' : 'Activate'),
                onPressed: busy ? null : onToggleActive,
              ),
              if (!isDefault)
                OutlinedButton.icon(
                  style: inlineOutlinedStyle(foregroundColor: AppColors.danger, minimumSize: const Size(0, 36)),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Delete'),
                  onPressed: busy ? null : onDelete,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Create or Edit CRM Pipeline screen with Standard Template vs Custom Draft Stage Builder.
class CrmPipelineFormScreen extends StatefulWidget {
  const CrmPipelineFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;

  @override
  State<CrmPipelineFormScreen> createState() => _CrmPipelineFormScreenState();
}

class _CrmPipelineFormScreenState extends State<CrmPipelineFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;

  String _mode = 'template';
  bool _isDefault = false;
  bool _isActive = true;
  bool _stagesDirty = false;
  bool _saving = false;
  String? _error;
  late List<Map<String, dynamic>> _draftStages;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: '${e?['name'] ?? ''}');
    _descCtrl = TextEditingController(text: '${e?['description'] ?? ''}');
    _isDefault = e?['is_default'] == true;
    _isActive = e == null ? true : e['is_active'] == true;
    _draftStages = standardPipelineTemplateStages();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _switchMode(String nextMode) async {
    if (_mode == nextMode) return;
    if (_stagesDirty) {
      final ok = await _confirmAction(
        context,
        title: 'Replace Draft Stages?',
        message: nextMode == 'template'
            ? 'Switching to the Standard Template will replace your edited draft stages with the 5 default stages.'
            : 'Switching to Custom Pipeline will replace your edited draft stages.',
        confirmLabel: 'Replace',
      );
      if (ok != true) return;
    }
    setState(() {
      _mode = nextMode;
      _stagesDirty = false;
      _error = null;
      _draftStages = nextMode == 'template' ? standardPipelineTemplateStages() : customInitialStages();
    });
  }

  void _resequenceDraftStages() {
    for (var i = 0; i < _draftStages.length; i++) {
      _draftStages[i]['stage_order'] = i + 1;
    }
  }

  Future<void> _addOrEditDraftStage([int? index]) async {
    final initial = index == null ? null : _draftStages[index];
    final result = await showCrmStageEditorDialog(
      context,
      initial: initial,
      title: index == null ? 'Add Draft Stage' : 'Edit Draft Stage',
    );
    if (result == null) return;
    setState(() {
      _stagesDirty = true;
      _error = null;
      if (result['is_initial'] == true) {
        for (final s in _draftStages) {
          s['is_initial'] = false;
        }
      }
      if (index == null) {
        _draftStages.add({...result, 'stage_order': _draftStages.length + 1});
      } else {
        _draftStages[index] = {...result, 'stage_order': index + 1};
      }
      // Guarantee one open initial stage if user edited the previous initial to won/lost.
      if (_draftStages.every((s) => s['is_initial'] != true)) {
        final firstOpen = _draftStages.indexWhere((s) => s['stage_type'] == 'open');
        if (firstOpen != -1) _draftStages[firstOpen]['is_initial'] = true;
      }
      _resequenceDraftStages();
    });
  }

  void _moveDraftStage(int index, int delta) {
    final next = index + delta;
    if (next < 0 || next >= _draftStages.length) return;
    setState(() {
      _stagesDirty = true;
      final item = _draftStages.removeAt(index);
      _draftStages.insert(next, item);
      _resequenceDraftStages();
    });
  }

  void _setDraftInitial(int index) {
    if (_draftStages[index]['stage_type'] != 'open') return;
    setState(() {
      _stagesDirty = true;
      _error = null;
      for (var i = 0; i < _draftStages.length; i++) {
        _draftStages[i]['is_initial'] = i == index;
      }
    });
  }

  void _removeDraftStage(int index) {
    if (_draftStages.length <= 1) {
      setState(() => _error = 'A pipeline must contain at least one stage.');
      return;
    }
    setState(() {
      _stagesDirty = true;
      _error = null;
      final removed = _draftStages.removeAt(index);
      if (removed['is_initial'] == true) {
        final firstOpen = _draftStages.indexWhere((s) => s['stage_type'] == 'open');
        if (firstOpen != -1) _draftStages[firstOpen]['is_initial'] = true;
      }
      _resequenceDraftStages();
    });
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final access = CrmPipelineAccess.of(widget.ctx);
    final name = _nameCtrl.text.trim();
    final desc = _descCtrl.text.trim();

    if (!_isEdit) {
      _resequenceDraftStages();
      final stageErr = validateDraftPipelineStages(_draftStages);
      if (stageErr != null) {
        setState(() => _error = stageErr);
        return;
      }
    }

    setState(() => _saving = true);
    try {
      if (_isEdit) {
      await widget.ctx.api.put(
        '/crm/pipelines/${widget.existing!['id']}',
        body: {
          'name': name,
          'description': desc.isEmpty ? null : desc,
          if (access.canManage) 'is_default': _isDefault,
          if (access.canManage) 'is_active': _isActive,
        },
      );
    } else {
      await widget.ctx.api.post(
        '/crm/pipelines',
        body: {
          'name': name,
          'description': desc.isEmpty ? null : desc,
          'is_default': access.canManage ? _isDefault : false,
          'is_active': access.canManage ? _isActive : true,
          'stages': _draftStages,
        },
      );
      }
      if (!mounted) return;
      showSnack(context, _isEdit ? 'Pipeline updated' : 'Pipeline created');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = CrmPipelineAccess.of(widget.ctx);
    return Scaffold(
      appBar: AppBar(title: Text(_isEdit ? 'Edit Pipeline' : 'New Pipeline')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
          children: [
            if (_error != null) ...[
              ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _nameCtrl,
              maxLength: 150,
              decoration: const InputDecoration(labelText: 'Pipeline Name *', hintText: 'e.g. Enterprise Sales Pipeline'),
              validator: (v) {
                final t = (v ?? '').trim();
                if (t.isEmpty) return 'Pipeline Name is required';
                if (t.length > 150) return 'Maximum 150 characters';
                return null;
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _descCtrl,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Description', hintText: 'Optional purpose or target segment'),
            ),
            const SizedBox(height: 10),
            if (access.canManage) ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Default Pipeline'),
                subtitle: const Text('Pre-selected when creating new CRM leads'),
                value: _isDefault,
                onChanged: _isEdit && widget.existing?['is_default'] == true
                    ? null
                    : (v) => setState(() {
                          _isDefault = v;
                          if (v) _isActive = true;
                        }),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: Text(_isDefault ? 'Default pipeline remains active' : 'Allow assigning new leads to this pipeline'),
                value: _isActive,
                onChanged: _isDefault ? null : (v) => setState(() => _isActive = v),
              ),
            ] else
              const InfoBanner(
                icon: Icons.info_outline,
                color: AppColors.info,
                text: 'Pipelines created by salespeople start active and non-default.',
              ),
            if (_isEdit) ...[
              const SizedBox(height: 10),
              const InfoBanner(
                icon: Icons.layers_outlined,
                color: AppColors.info,
                text: 'To add, rename, reorder, or change the initial stage, use Manage Stages on the pipeline.',
              ),
            ] else ...[
              const SizedBox(height: 14),
              const Text('Setup Mode', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Standard Template (5 stages)'),
                    selected: _mode == 'template',
                    onSelected: (_) => _switchMode('template'),
                  ),
                  ChoiceChip(
                    label: const Text('Custom Pipeline'),
                    selected: _mode == 'custom',
                    onSelected: (_) => _switchMode('custom'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Draft Stages (${_draftStages.length})',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 36)),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Stage'),
                    onPressed: _saving ? null : () => _addOrEditDraftStage(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < _draftStages.length; i++)
                _DraftStageCard(
                  index: i,
                  total: _draftStages.length,
                  stage: _draftStages[i],
                  onMoveUp: i > 0 ? () => _moveDraftStage(i, -1) : null,
                  onMoveDown: i < _draftStages.length - 1 ? () => _moveDraftStage(i, 1) : null,
                  onSetInitial: _draftStages[i]['stage_type'] == 'open' && _draftStages[i]['is_initial'] != true
                      ? () => _setDraftInitial(i)
                      : null,
                  onEdit: () => _addOrEditDraftStage(i),
                  onDelete: () => _removeDraftStage(i),
                ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : _submit,
              child: _saving
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_isEdit ? 'Save Changes' : 'Create Pipeline'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftStageCard extends StatelessWidget {
  const _DraftStageCard({
    required this.index,
    required this.total,
    required this.stage,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onSetInitial,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final int total;
  final Map<String, dynamic> stage;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onSetInitial;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final type = '${stage['stage_type'] ?? 'open'}'.toLowerCase();
    final isInitial = stage['is_initial'] == true;
    final isActive = stage['is_active'] != false;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _OrderBadge(index + 1),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${stage['name'] ?? '-'}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                  ),
                ),
                _StageTypeBadge(type),
                if (isInitial) ...[
                  const SizedBox(width: 6),
                  const _TagChip('INITIAL', AppColors.primary),
                ],
                if (!isActive) ...[
                  const SizedBox(width: 6),
                  const _TagChip('INACTIVE', AppColors.slate500),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                  icon: const Icon(Icons.arrow_upward, size: 15),
                  label: const Text('Up'),
                  onPressed: onMoveUp,
                ),
                OutlinedButton.icon(
                  style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                  icon: const Icon(Icons.arrow_downward, size: 15),
                  label: const Text('Down'),
                  onPressed: onMoveDown,
                ),
                if (onSetInitial != null)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.flag_outlined, size: 15),
                    label: const Text('Set Initial'),
                    onPressed: onSetInitial,
                  ),
                OutlinedButton.icon(
                  style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: const Text('Edit'),
                  onPressed: onEdit,
                ),
                if (total > 1)
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(foregroundColor: AppColors.danger, minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Remove'),
                    onPressed: onDelete,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Manages persisted stages inside an existing CRM Pipeline (reorder, initial, active, edit, delete).
class CrmPipelineStagesScreen extends StatefulWidget {
  const CrmPipelineStagesScreen({
    super.key,
    required this.ctx,
    required this.pipelineId,
    required this.initialName,
  });

  final ErpContext ctx;
  final String pipelineId;
  final String initialName;

  @override
  State<CrmPipelineStagesScreen> createState() => _CrmPipelineStagesScreenState();
}

class _CrmPipelineStagesScreenState extends State<CrmPipelineStagesScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _pipeline;
  List<Map<String, dynamic>> _stages = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _pipeline == null;
      _error = null;
    });
    try {
      final raw = await widget.ctx.api.get('/crm/pipelines/${widget.pipelineId}');
      final detail = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      final rawStages = detail['stages'] as List? ?? const [];
      final list = rawStages.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        ..sort((a, b) => toInt(a['stage_order']).compareTo(toInt(b['stage_order'])));
      if (mounted) {
        setState(() {
          _pipeline = detail;
          _stages = list;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _runStageAction(Future<void> Function() task, String message) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
      if (!mounted) return;
      showSnack(context, message);
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, e is ApiException ? e.message : '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addOrEditStage([Map<String, dynamic>? existing]) async {
    final result = await showCrmStageEditorDialog(
      context,
      initial: existing,
      title: existing == null ? 'Add Stage' : 'Edit Stage',
    );
    if (result == null) return;
    if (existing == null) {
      final nextOrder = _stages.isEmpty ? 1 : _stages.map((s) => toInt(s['stage_order'])).reduce((a, b) => a > b ? a : b) + 1;
      await _runStageAction(
        () => widget.ctx.api.post(
          '/crm/pipelines/${widget.pipelineId}/stages',
          body: {...result, 'stage_order': nextOrder},
        ),
        'Stage added',
      );
    } else {
      await _runStageAction(
        () => widget.ctx.api.put(
          '/crm/pipelines/${widget.pipelineId}/stages/${existing['id']}',
          body: result,
        ),
        'Stage updated',
      );
    }
  }

  Future<void> _reorderStage(int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= _stages.length || _busy) return;
    final reordered = _stages.map((s) => Map<String, dynamic>.from(s)).toList();
    final moved = reordered.removeAt(index);
    reordered.insert(target, moved);
    final payload = [
      for (var i = 0; i < reordered.length; i++)
        {'id': reordered[i]['id'], 'stage_order': i + 1},
    ];
    await _runStageAction(
      () => widget.ctx.api.put(
        '/crm/pipelines/${widget.pipelineId}/stages/reorder',
        body: {'stages': payload},
      ),
      'Stage order updated',
    );
  }

  Future<void> _deleteStage(Map<String, dynamic> stage) async {
    if (stage['is_initial'] == true) {
      showSnack(context, 'Initial stage cannot be deleted. Set another Open stage as initial first.', error: true);
      return;
    }
    final leadCount = toInt(stage['lead_count']);
    final ok = await _confirmAction(
      context,
      title: 'Delete Stage?',
      message: leadCount > 0
          ? 'Stage "${stage['name']}" currently has $leadCount leads. Deleting it will fail unless those leads are moved first. Continue?'
          : 'Delete stage "${stage['name']}" permanently?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (ok != true) return;
    await _runStageAction(
      () => widget.ctx.api.delete('/crm/pipelines/${widget.pipelineId}/stages/${stage['id']}'),
      'Stage deleted',
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = CrmPipelineAccess.of(widget.ctx);
    final p = _pipeline;
    final title = '${p?['name'] ?? widget.initialName}';

    return Scaffold(
      appBar: AppBar(
        title: Text('$title — Stages'),
        actions: [
          if (access.canManage && p != null)
            IconButton(
              tooltip: 'Edit Pipeline',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _busy
                  ? null
                  : () async {
                      final updated = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => CrmPipelineFormScreen(ctx: widget.ctx, existing: p)),
                      );
                      if (updated == true && mounted) await _load();
                    },
            ),
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _busy ? null : _load),
        ],
      ),
      floatingActionButton: access.canManage
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: const Text('Add Stage'),
              onPressed: _busy ? null : () => _addOrEditStage(),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _pipeline == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_error != null) ErrorBanner(_error!),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          style: inlineOutlinedStyle(),
                          onPressed: _load,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 92),
                    children: [
                      if (_error != null) ...[
                        ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                        const SizedBox(height: 8),
                      ],
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                                    ),
                                  ),
                                  if (p?['is_default'] == true) ...[
                                    const _TagChip('DEFAULT', AppColors.primary),
                                    const SizedBox(width: 6),
                                  ],
                                  StatusChip(p?['is_active'] == true ? 'active' : 'inactive',
                                      label: p?['is_active'] == true ? 'Active' : 'Inactive'),
                                ],
                              ),
                              if ('${p?['description'] ?? ''}'.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '${p?['description']}'.trim(),
                                  style: const TextStyle(fontSize: 13, color: AppColors.slate400),
                                ),
                              ],
                              const SizedBox(height: 8),
                              MetaLine(
                                Icons.layers_outlined,
                                '${_stages.length} ${_stages.length == 1 ? 'stage' : 'stages'}  •  ${toInt(p?['lead_count'])} leads',
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_stages.isEmpty)
                        EmptyState(
                          icon: Icons.layers_clear_outlined,
                          title: noDataText,
                          message: 'No stages configured for this pipeline.',
                          action: access.canManage
                              ? FilledButton.icon(
                                  style: inlineFilledStyle(),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add Stage'),
                                  onPressed: () => _addOrEditStage(),
                                )
                              : null,
                        )
                      else
                        for (var i = 0; i < _stages.length; i++)
                          _PersistedStageCard(
                            index: i,
                            total: _stages.length,
                            stage: _stages[i],
                            canManage: access.canManage,
                            busy: _busy,
                            onMoveUp: i > 0 ? () => _reorderStage(i, -1) : null,
                            onMoveDown: i < _stages.length - 1 ? () => _reorderStage(i, 1) : null,
                            onSetInitial: () => _runStageAction(
                              () => widget.ctx.api.put(
                                '/crm/pipelines/${widget.pipelineId}/stages/${_stages[i]['id']}',
                                body: {'is_initial': true},
                              ),
                              'Initial stage updated',
                            ),
                            onToggleActive: () => _runStageAction(
                              () => widget.ctx.api.post(
                                '/crm/pipelines/${widget.pipelineId}/stages/${_stages[i]['id']}/toggle-active',
                                body: const {},
                              ),
                              _stages[i]['is_active'] == true ? 'Stage deactivated' : 'Stage activated',
                            ),
                            onEdit: () => _addOrEditStage(_stages[i]),
                            onDelete: () => _deleteStage(_stages[i]),
                          ),
                    ],
                  ),
                ),
    );
  }
}

class _PersistedStageCard extends StatelessWidget {
  const _PersistedStageCard({
    required this.index,
    required this.total,
    required this.stage,
    required this.canManage,
    required this.busy,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onSetInitial,
    required this.onToggleActive,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final int total;
  final Map<String, dynamic> stage;
  final bool canManage;
  final bool busy;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onSetInitial;
  final VoidCallback onToggleActive;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final type = '${stage['stage_type'] ?? 'open'}'.toLowerCase();
    final isInitial = stage['is_initial'] == true;
    final isActive = stage['is_active'] != false;
    final leadCount = toInt(stage['lead_count']);
    final order = toInt(stage['stage_order'], index + 1);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _OrderBadge(order),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${stage['name'] ?? '-'}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                ),
                StatusChip(isActive ? 'active' : 'inactive', label: isActive ? 'Active' : 'Inactive'),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StageTypeBadge(type),
                if (isInitial) const _TagChip('INITIAL', AppColors.primary),
                Text(
                  '$leadCount ${leadCount == 1 ? 'lead' : 'leads'}',
                  style: const TextStyle(fontSize: 12.5, color: AppColors.slate400),
                ),
              ],
            ),
            if (canManage) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.arrow_upward, size: 15),
                    label: const Text('Up'),
                    onPressed: busy ? null : onMoveUp,
                  ),
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.arrow_downward, size: 15),
                    label: const Text('Down'),
                    onPressed: busy ? null : onMoveDown,
                  ),
                  if (type == 'open' && !isInitial)
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                      icon: const Icon(Icons.flag_outlined, size: 15),
                      label: const Text('Set Initial'),
                      onPressed: busy ? null : onSetInitial,
                    ),
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    label: const Text('Edit'),
                    onPressed: busy ? null : onEdit,
                  ),
                  OutlinedButton.icon(
                    style: inlineOutlinedStyle(
                      foregroundColor: isActive ? AppColors.warning : AppColors.success,
                      minimumSize: const Size(0, 34),
                    ),
                    icon: Icon(isActive ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 15),
                    label: Text(isActive ? 'Deactivate' : 'Activate'),
                    onPressed: busy ? null : onToggleActive,
                  ),
                  if (!isInitial)
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(foregroundColor: AppColors.danger, minimumSize: const Size(0, 34)),
                      icon: const Icon(Icons.delete_outline, size: 15),
                      label: const Text('Delete'),
                      onPressed: busy ? null : onDelete,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared modal dialog for adding or editing a pipeline stage (draft or persisted).
Future<Map<String, dynamic>?> showCrmStageEditorDialog(
  BuildContext context, {
  Map<String, dynamic>? initial,
  required String title,
}) =>
    showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CrmStageEditorDialog(initial: initial, title: title),
    );

class _CrmStageEditorDialog extends StatefulWidget {
  const _CrmStageEditorDialog({required this.title, this.initial});
  final String title;
  final Map<String, dynamic>? initial;

  @override
  State<_CrmStageEditorDialog> createState() => _CrmStageEditorDialogState();
}

class _CrmStageEditorDialogState extends State<_CrmStageEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late String _stageType;
  late bool _isInitial;
  late bool _isActive;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _nameCtrl = TextEditingController(text: '${init?['name'] ?? ''}');
    var t = '${init?['stage_type'] ?? 'open'}'.toLowerCase();
    if (t != 'open' && t != 'won' && t != 'lost') t = 'open';
    _stageType = t;
    _isInitial = init?['is_initial'] == true && t == 'open';
    _isActive = init == null ? true : init['is_active'] != false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  maxLength: 100,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Stage Name *', hintText: 'e.g. Demo Scheduled'),
                  validator: (v) {
                    final t = (v ?? '').trim();
                    if (t.isEmpty) return 'Stage Name is required';
                    if (t.length > 100) return 'Maximum 100 characters';
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _stageType,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Stage Type *'),
                  items: const [
                    DropdownMenuItem(value: 'open', child: Text('Open')),
                    DropdownMenuItem(value: 'won', child: Text('Won')),
                    DropdownMenuItem(value: 'lost', child: Text('Lost')),
                  ],
                  onChanged: (v) => setState(() {
                    _stageType = v ?? 'open';
                    if (_stageType != 'open') _isInitial = false;
                  }),
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Initial Stage'),
                  subtitle: Text(
                    _stageType == 'open'
                        ? 'Default starting stage for new leads'
                        : 'Only Open stages can be set as initial',
                  ),
                  value: _isInitial,
                  onChanged: _stageType == 'open' ? (v) => setState(() => _isInitial = v) : null,
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active'),
                  value: _isActive,
                  onChanged: (v) => setState(() => _isActive = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            style: inlineFilledStyle(),
            onPressed: () {
              if (!(_formKey.currentState?.validate() ?? false)) return;
              Navigator.of(context).pop({
                'name': _nameCtrl.text.trim(),
                'stage_type': _stageType,
                'is_initial': _stageType == 'open' ? _isInitial : false,
                'is_active': _isActive,
              });
            },
            child: const Text('Save Stage'),
          ),
        ],
      );
}

Future<bool?> _confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) =>
    showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(dCtx).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: inlineFilledStyle(backgroundColor: destructive ? AppColors.danger : null),
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );

class _OrderBadge extends StatelessWidget {
  const _OrderBadge(this.order);
  final int order;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.slate700.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text('#$order', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      );
}

class _StageTypeBadge extends StatelessWidget {
  const _StageTypeBadge(this.type);
  final String type;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (type) {
      'won' => ('WON', AppColors.success),
      'lost' => ('LOST', AppColors.danger),
      _ => ('OPEN', AppColors.info),
    };
    return _TagChip(label, color);
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}
