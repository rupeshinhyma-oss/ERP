import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';

/// Permission matrix for CRM Salesperson Configuration (`crm/distribution_routes.py`).
class SalespersonDistributionAccess {
  const SalespersonDistributionAccess({required this.canView, required this.canManage});

  final bool canView;
  final bool canManage;

  factory SalespersonDistributionAccess.of(ErpContext ctx) {
    final manage = ctx.isSuperAdmin || ctx.can('crm.distribution.manage');
    final view = manage || ctx.can('crm.distribution.view');
    return SalespersonDistributionAccess(canView: view, canManage: manage);
  }
}

/// Summary KPIs computed across the loaded salespeople scope.
class SalespersonSummaryMetrics {
  const SalespersonSummaryMetrics({
    required this.totalInScope,
    required this.eligibleCount,
    required this.territoriesCount,
    required this.totalActiveLeads,
  });

  final int totalInScope;
  final int eligibleCount;
  final int territoriesCount;
  final int totalActiveLeads;
}

/// Whether [u] covers all territories either via canonical wildcard `[]` (when eligible or saved)
/// or by having every loaded active master state selected.
bool showsAllTerritoriesBadge(Map<String, dynamic> u, List<Map<String, dynamic>> states) {
  final territories = (u['territories'] as List? ?? const []).whereType<Map>().toList();
  if (territories.isEmpty && (u['is_eligible'] == true || u['updated_at'] != null)) return true;
  if (states.isNotEmpty && territories.length >= states.length) {
    final ids = territories.map((t) => '${t['state_id']}').toSet();
    if (states.every((s) => ids.contains('${s['id']}'))) return true;
  }
  return false;
}

/// Initial territory mode for the configuration editor (`ALL` vs `SPECIFIC`).
String initialSalespersonTerritoryMode(Map<String, dynamic> u, List<Map<String, dynamic>> states) {
  final territories = (u['territories'] as List? ?? const []).whereType<Map>().toList();
  if (territories.isEmpty) return 'ALL';
  if (states.isNotEmpty && territories.length >= states.length) {
    final ids = territories.map((t) => '${t['state_id']}').toSet();
    if (states.every((s) => ids.contains('${s['id']}'))) return 'ALL';
  }
  return 'SPECIFIC';
}

SalespersonSummaryMetrics computeSalespersonMetrics(List<Map<String, dynamic>> salespeople) {
  final uniqueTerritories = <String>{};
  var eligible = 0;
  var activeLeads = 0;
  for (final u in salespeople) {
    if (u['is_eligible'] == true) {
      eligible++;
      for (final t in (u['territories'] as List? ?? const []).whereType<Map>()) {
        final sid = '${t['state_id'] ?? ''}';
        if (sid.isNotEmpty) uniqueTerritories.add(sid);
      }
    }
    activeLeads += toInt(u['active_lead_count']);
  }
  return SalespersonSummaryMetrics(
    totalInScope: salespeople.length,
    eligibleCount: eligible,
    territoriesCount: uniqueTerritories.length,
    totalActiveLeads: activeLeads,
  );
}

List<Map<String, dynamic>> filterSalespeople(
  List<Map<String, dynamic>> salespeople, {
  String search = '',
  String department = 'ALL',
  String eligibility = 'ALL',
  String territoryStateId = 'ALL',
}) {
  final q = search.trim().toLowerCase();
  return salespeople.where((u) {
    if (q.isNotEmpty) {
      final name = '${u['display_name'] ?? ''}'.toLowerCase();
      final uname = '${u['username'] ?? ''}'.toLowerCase();
      final code = '${u['employee_code'] ?? ''}'.toLowerCase();
      final email = '${u['email'] ?? ''}'.toLowerCase();
      if (!name.contains(q) && !uname.contains(q) && !code.contains(q) && !email.contains(q)) {
        return false;
      }
    }
    if (department != 'ALL') {
      final dept = '${u['department'] ?? ''}'.toLowerCase();
      if (dept != department.toLowerCase()) return false;
    }
    if (eligibility == 'ELIGIBLE' && u['is_eligible'] != true) return false;
    if (eligibility == 'INELIGIBLE' && u['is_eligible'] == true) return false;
    if (territoryStateId != 'ALL') {
      final territories = (u['territories'] as List? ?? const []).whereType<Map>().toList();
      final isWildcard = territories.isEmpty && (u['is_eligible'] == true || u['updated_at'] != null);
      final hasState = isWildcard || territories.any((t) => '${t['state_id']}' == territoryStateId);
      if (!hasState) return false;
    }
    return true;
  }).toList();
}

/// CRM › Salesperson Configuration: eligibility, territories, priority, capacity, workload & bulk toggle.
class SalespersonConfigScreen extends StatefulWidget {
  const SalespersonConfigScreen({super.key, required this.ctx});
  final ErpContext ctx;

  @override
  State<SalespersonConfigScreen> createState() => _SalespersonConfigScreenState();
}

class _SalespersonConfigScreenState extends State<SalespersonConfigScreen> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  List<Map<String, dynamic>> _salespeople = const [];
  List<Map<String, dynamic>> _states = const [];

  String _departmentFilter = 'ALL';
  String _eligibilityFilter = 'ALL';
  String _territoryFilter = 'ALL';
  final Set<String> _selectedUserIds = {};

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final access = SalespersonDistributionAccess.of(widget.ctx);
    if (!access.canView) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = _salespeople.isEmpty;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.ctx.api.get('/crm/distribution/salespeople'),
        widget.ctx.api.get('/masters/states/lookup').catchError((_) => const []),
      ]);
      final rawUsers = _extractList(results[0]);
      final rawStates = _extractList(results[1])
        ..sort((a, b) => '${a['name'] ?? ''}'.toLowerCase().compareTo('${b['name'] ?? ''}'.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _salespeople = rawUsers;
        _states = rawStates;
        final validIds = rawUsers.map((u) => '${u['user_id']}').toSet();
        _selectedUserIds.removeWhere((id) => !validIds.contains(id));
      });
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static List<Map<String, dynamic>> _extractList(dynamic raw) {
    final list = raw is List
        ? raw
        : (raw is Map ? (raw['items'] ?? raw['records'] ?? raw['data'] ?? const []) as List : const []);
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  List<String> get _departments {
    final set = <String>{};
    for (final u in _salespeople) {
      final d = '${u['department'] ?? ''}'.trim();
      if (d.isNotEmpty) set.add(d);
    }
    final sorted = set.toList()..sort();
    return sorted;
  }

  bool get _hasActiveFilters =>
      _searchCtrl.text.trim().isNotEmpty ||
      _departmentFilter != 'ALL' ||
      _eligibilityFilter != 'ALL' ||
      _territoryFilter != 'ALL';

  void _clearFilters() {
    setState(() {
      _searchCtrl.clear();
      _departmentFilter = 'ALL';
      _eligibilityFilter = 'ALL';
      _territoryFilter = 'ALL';
    });
  }

  Future<void> _openEditor(Map<String, dynamic> sp, {required bool readOnly}) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SalespersonConfigureScreen(
          ctx: widget.ctx,
          salesperson: sp,
          availableStates: _states,
          readOnly: readOnly,
        ),
      ),
    );
    if (changed == true && mounted) await _loadAll();
  }

  Future<void> _confirmBulk(bool targetEligible) async {
    if (_selectedUserIds.isEmpty || _busy) return;
    final verb = targetEligible ? 'Enable' : 'Disable';
    final count = _selectedUserIds.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: Text('$verb Lead Assignment for Selected Users'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Are you sure you want to ${targetEligible ? 'ENABLE' : 'DISABLE'} lead assignment eligibility for $count selected salesperson(s)?'),
            const SizedBox(height: 10),
            Text(
              targetEligible
                  ? 'Enabled users will be included in CRM lead assignment according to their territory, priority, and capacity rules. Existing lead ownership will remain unchanged.'
                  : 'Disabled users will be excluded from automated CRM lead assignment. Existing leads already assigned to these users will remain unaffected.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.slate400),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dCtx).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: inlineFilledStyle(backgroundColor: targetEligible ? AppColors.success : AppColors.danger),
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: Text('Confirm $verb'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      await widget.ctx.api.post(
        '/crm/distribution/salespeople/bulk-eligibility',
        body: {'user_ids': _selectedUserIds.toList(), 'is_eligible': targetEligible},
      );
      if (!mounted) return;
      showSnack(context, 'Successfully ${targetEligible ? 'enabled' : 'disabled'} assignment eligibility for $count user(s).');
      setState(() => _selectedUserIds.clear());
      await _loadAll();
    } catch (e) {
      if (mounted) showSnack(context, e is ApiException ? e.message : '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = SalespersonDistributionAccess.of(widget.ctx);
    final metrics = computeSalespersonMetrics(_salespeople);
    final filtered = filterSalespeople(
      _salespeople,
      search: _searchCtrl.text,
      department: _departmentFilter,
      eligibility: _eligibilityFilter,
      territoryStateId: _territoryFilter,
    );
    final departments = _departments;
    final eligibleCount = _salespeople.where((u) => u['is_eligible'] == true).length;
    final ineligibleCount = _salespeople.length - eligibleCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Salesperson Configuration'),
        actions: [
          if (_hasActiveFilters)
            IconButton(
              tooltip: 'Clear filters',
              icon: const Icon(Icons.filter_alt_off_outlined),
              onPressed: _clearFilters,
            ),
          IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _busy ? null : _loadAll),
        ],
      ),
      body: !access.canView
          ? const EmptyState(
              icon: Icons.lock_outline,
              title: 'Access restricted',
              message: 'You do not have permission to view CRM salesperson configuration.',
            )
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _loadAll,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 32),
                    children: [
                      if (_error != null) ...[
                        ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                        const SizedBox(height: 8),
                      ],
                      // KPI Summary Cards
                      Row(
                        children: [
                          Expanded(
                            child: _KpiCard(
                              label: 'Eligible',
                              value: '${metrics.eligibleCount}/${metrics.totalInScope}',
                              color: AppColors.success,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _KpiCard(
                              label: 'Territories',
                              value: '${metrics.territoriesCount}/${_states.length}',
                              color: AppColors.primary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _KpiCard(
                              label: 'Active Leads',
                              value: '${metrics.totalActiveLeads}',
                              color: AppColors.info,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      // Search & Filters
                      TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Search by name, employee code, or email...',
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
                      const SizedBox(height: 6),
                      StageTabs(
                        tabs: [
                          StageTab(key: 'ALL', label: 'All', count: _salespeople.length),
                          StageTab(key: 'ELIGIBLE', label: 'Eligible', count: eligibleCount),
                          StageTab(key: 'INELIGIBLE', label: 'Not Eligible', count: ineligibleCount),
                        ],
                        selected: _eligibilityFilter,
                        onSelect: (k) => setState(() => _eligibilityFilter = k),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _departmentFilter == 'ALL' || departments.contains(_departmentFilter) ? _departmentFilter : 'ALL',
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Department', isDense: true),
                              items: [
                                const DropdownMenuItem(value: 'ALL', child: Text('All Departments')),
                                for (final d in departments) DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => setState(() => _departmentFilter = v ?? 'ALL'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _territoryFilter == 'ALL' || _states.any((s) => '${s['id']}' == _territoryFilter)
                                  ? _territoryFilter
                                  : 'ALL',
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'Territory', isDense: true),
                              items: [
                                const DropdownMenuItem(value: 'ALL', child: Text('All Territories')),
                                for (final s in _states)
                                  DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}', overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => setState(() => _territoryFilter = v ?? 'ALL'),
                            ),
                          ),
                        ],
                      ),
                      if (access.canManage && filtered.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _selectedUserIds.isEmpty
                                      ? 'Bulk eligibility: select rows'
                                      : '${_selectedUserIds.length} salesperson(s) selected',
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                OutlinedButton(
                                  style: inlineOutlinedStyle(minimumSize: const Size(0, 34)),
                                  onPressed: _busy
                                      ? null
                                      : () {
                                          final allFiltered = filtered.map((u) => '${u['user_id']}').toSet();
                                          final allSelected = allFiltered.isNotEmpty && allFiltered.every(_selectedUserIds.contains);
                                          setState(() {
                                            if (allSelected) {
                                              _selectedUserIds.removeAll(allFiltered);
                                            } else {
                                              _selectedUserIds.addAll(allFiltered);
                                            }
                                          });
                                        },
                                  child: Text(
                                    filtered.isNotEmpty && filtered.every((u) => _selectedUserIds.contains('${u['user_id']}'))
                                        ? 'Deselect All'
                                        : 'Select All',
                                  ),
                                ),
                                if (_selectedUserIds.isNotEmpty) ...[
                                  FilledButton.icon(
                                    style: inlineFilledStyle(backgroundColor: AppColors.success, minimumSize: const Size(0, 34)),
                                    icon: const Icon(Icons.check_circle_outline, size: 16),
                                    label: const Text('Enable Assignment'),
                                    onPressed: _busy ? null : () => _confirmBulk(true),
                                  ),
                                  FilledButton.icon(
                                    style: inlineFilledStyle(backgroundColor: AppColors.danger, minimumSize: const Size(0, 34)),
                                    icon: const Icon(Icons.block_outlined, size: 16),
                                    label: const Text('Disable Assignment'),
                                    onPressed: _busy ? null : () => _confirmBulk(false),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (filtered.isEmpty)
                        EmptyState(
                          icon: Icons.people_outline,
                          title: noDataText,
                          message: 'No salespeople matched your search and filter criteria within your authorized scope.',
                          action: _hasActiveFilters
                              ? OutlinedButton(
                                  style: inlineOutlinedStyle(),
                                  onPressed: _clearFilters,
                                  child: const Text('Clear Filters'),
                                )
                              : null,
                        )
                      else
                        for (final sp in filtered)
                          _SalespersonCard(
                            sp: sp,
                            states: _states,
                            canManage: access.canManage,
                            selected: _selectedUserIds.contains('${sp['user_id']}'),
                            busy: _busy,
                            onToggleSelect: () {
                              final uid = '${sp['user_id']}';
                              setState(() {
                                if (!_selectedUserIds.add(uid)) _selectedUserIds.remove(uid);
                              });
                            },
                            onConfigure: () => _openEditor(sp, readOnly: !access.canManage),
                          ),
                      const SizedBox(height: 8),
                      const InfoBanner(
                        icon: Icons.info_outline,
                        color: AppColors.info,
                        text: 'Eligibility, territory coverage, priority, and capacity govern CRM lead assignment without altering existing lead ownership.',
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _SalespersonCard extends StatelessWidget {
  const _SalespersonCard({
    required this.sp,
    required this.states,
    required this.canManage,
    required this.selected,
    required this.busy,
    required this.onToggleSelect,
    required this.onConfigure,
  });

  final Map<String, dynamic> sp;
  final List<Map<String, dynamic>> states;
  final bool canManage;
  final bool selected;
  final bool busy;
  final VoidCallback onToggleSelect;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final name = '${sp['display_name'] ?? ''}'.trim().isNotEmpty ? '${sp['display_name']}'.trim() : '${sp['username'] ?? '-'}';
    final code = '${sp['employee_code'] ?? ''}'.trim();
    final email = '${sp['email'] ?? ''}'.trim();
    final dept = '${sp['department'] ?? ''}'.trim().isNotEmpty ? '${sp['department']}'.trim() : 'General';
    final eligible = sp['is_eligible'] == true;
    final activeUser = sp['is_active_user'] != false;
    final activeConfig = sp['is_active_config'] != false;
    final priority = toInt(sp['priority'], 1);
    final maxCap = sp['max_lead_capacity'];
    final activeLeads = toInt(sp['active_lead_count']);
    final totalLeads = toInt(sp['total_assigned_lead_count']);
    final remCap = maxCap == null ? null : toInt(sp['remaining_capacity'], (toInt(maxCap) - activeLeads).clamp(0, 1 << 30));
    final reasons = (sp['ineligibility_reasons'] as List? ?? const []).map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
    final territories = (sp['territories'] as List? ?? const []).whereType<Map>().toList();
    final isAllTerritories = showsAllTerritoriesBadge(sp, states);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onConfigure,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (canManage)
                Checkbox(
                  value: selected,
                  onChanged: busy ? null : (_) => onToggleSelect(),
                  visualDensity: VisualDensity.compact,
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _MiniBadge(dept, AppColors.slate400),
                                  if (code.isNotEmpty) _MiniBadge(code, AppColors.info),
                                  if (!activeUser) const _MiniBadge('Inactive User', AppColors.danger),
                                  if (!activeConfig) const _MiniBadge('Paused', AppColors.warning),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusChip(eligible ? 'active' : 'inactive', label: eligible ? 'Eligible' : 'Not Eligible'),
                      ],
                    ),
                    if (email.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      MetaLine(Icons.email_outlined, email),
                    ],
                    if (!eligible && reasons.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      for (final r in reasons)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text('• $r', style: const TextStyle(fontSize: 12, color: AppColors.danger)),
                        ),
                    ],
                    const SizedBox(height: 8),
                    if (isAllTerritories)
                      const _MiniBadge('All Territories', AppColors.primary)
                    else if (territories.isEmpty)
                      const Text('Territories: Unconfigured', style: TextStyle(fontSize: 12.5, color: AppColors.slate400))
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final t in territories.take(3)) _MiniBadge('${t['state_name'] ?? '-'}', AppColors.slate400),
                          if (territories.length > 3) _MiniBadge('+${territories.length - 3}', AppColors.primary),
                        ],
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _MiniBadge('Priority $priority', AppColors.warning),
                        if (maxCap != null)
                          _MiniBadge(
                            '$maxCap max · $remCap remaining',
                            (remCap ?? 0) > 0 ? AppColors.success : AppColors.danger,
                          )
                        else
                          const _MiniBadge('Unlimited capacity', AppColors.slate400),
                        Text(
                          'Active: $activeLeads  •  Total: $totalLeads',
                          style: const TextStyle(fontSize: 12.5, color: AppColors.slate400),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          style: inlineFilledStyle(minimumSize: const Size(0, 36)),
                          icon: Icon(canManage ? Icons.tune : Icons.visibility_outlined, size: 16),
                          label: Text(canManage ? 'Configure' : 'View Configuration'),
                          onPressed: busy ? null : onConfigure,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Salesperson Distribution Configuration editor (or read-only viewer when `!canManage`).
class SalespersonConfigureScreen extends StatefulWidget {
  const SalespersonConfigureScreen({
    super.key,
    required this.ctx,
    required this.salesperson,
    this.availableStates = const [],
    this.readOnly = false,
  });

  final ErpContext ctx;
  final Map<String, dynamic> salesperson;
  final List<Map<String, dynamic>> availableStates;
  final bool readOnly;

  @override
  State<SalespersonConfigureScreen> createState() => _SalespersonConfigureScreenState();
}

class _SalespersonConfigureScreenState extends State<SalespersonConfigureScreen> {
  final _formKey = GlobalKey<FormState>();
  final _stateSearchCtrl = TextEditingController();
  late final TextEditingController _priorityCtrl;
  late final TextEditingController _capacityCtrl;
  late final TextEditingController _notesCtrl;

  late bool _eligible;
  late bool _activeConfig;
  late String _territoryMode;
  late Set<String> _selectedStateIds;
  late List<Map<String, dynamic>> _states;

  // Snapshot for dirty check.
  late final bool _origEligible;
  late final bool _origActiveConfig;
  late final String _origMode;
  late final Set<String> _origStateIds;
  late final String _origPriority;
  late final String _origCapacity;
  late final String _origNotes;

  bool _saving = false;
  String? _error;

  bool get _isActiveUser => widget.salesperson['is_active_user'] != false;

  @override
  void initState() {
    super.initState();
    final sp = widget.salesperson;
    _states = List<Map<String, dynamic>>.from(widget.availableStates);
    _eligible = sp['is_eligible'] == true;
    _activeConfig = sp['is_active_config'] != false;
    _territoryMode = initialSalespersonTerritoryMode(sp, _states);
    _selectedStateIds = _territoryMode == 'ALL'
        ? <String>{}
        : {
            for (final t in (sp['territories'] as List? ?? const []).whereType<Map>()) '${t['state_id']}',
          };
    _priorityCtrl = TextEditingController(text: '${sp['priority'] ?? 1}');
    _capacityCtrl = TextEditingController(
      text: sp['max_lead_capacity'] == null ? '' : '${sp['max_lead_capacity']}',
    );
    _notesCtrl = TextEditingController(text: '${sp['notes'] ?? ''}');

    _origEligible = _eligible;
    _origActiveConfig = _activeConfig;
    _origMode = _territoryMode;
    _origStateIds = Set<String>.from(_selectedStateIds);
    _origPriority = _priorityCtrl.text;
    _origCapacity = _capacityCtrl.text;
    _origNotes = _notesCtrl.text;

    if (_states.isEmpty) _loadStates();
  }

  Future<void> _loadStates() async {
    try {
      final raw = await widget.ctx.api.get('/masters/states/lookup');
      final list = raw is List ? raw : (raw is Map ? (raw['items'] ?? raw['data'] ?? const []) as List : const []);
      final parsed = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        ..sort((a, b) => '${a['name'] ?? ''}'.toLowerCase().compareTo('${b['name'] ?? ''}'.toLowerCase()));
      if (mounted) setState(() => _states = parsed);
    } catch (_) {}
  }

  @override
  void dispose() {
    _stateSearchCtrl.dispose();
    _priorityCtrl.dispose();
    _capacityCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  bool get _isDirty {
    if (widget.readOnly) return false;
    if (_eligible != _origEligible || _activeConfig != _origActiveConfig || _territoryMode != _origMode) return true;
    if (_priorityCtrl.text != _origPriority || _capacityCtrl.text != _origCapacity || _notesCtrl.text != _origNotes) return true;
    if (_territoryMode == 'SPECIFIC') {
      if (_selectedStateIds.length != _origStateIds.length) return true;
      if (!_selectedStateIds.containsAll(_origStateIds)) return true;
    }
    return false;
  }

  List<Map<String, dynamic>> get _filteredStates {
    final q = _stateSearchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _states;
    return _states.where((s) {
      final name = '${s['name'] ?? ''}'.toLowerCase();
      final code = '${s['code'] ?? ''}'.toLowerCase();
      return name.contains(q) || code.contains(q);
    }).toList();
  }

  Future<void> _save() async {
    if (widget.readOnly) return;
    setState(() => _error = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final priority = int.tryParse(_priorityCtrl.text.trim());
    if (priority == null || priority < 1 || priority > 1000) {
      setState(() => _error = 'Assignment Priority Rank must be a whole number from 1 to 1000.');
      return;
    }
    final capText = _capacityCtrl.text.trim();
    final cap = capText.isEmpty ? null : int.tryParse(capText);
    if (capText.isNotEmpty && (cap == null || cap < 0)) {
      setState(() => _error = 'Maximum active lead capacity must be 0 or greater, or left blank.');
      return;
    }
    if (_territoryMode == 'SPECIFIC' && _selectedStateIds.isEmpty) {
      setState(
        () => _error = "Under Specific Territories, select at least one state or switch to 'All Territories'.",
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await widget.ctx.api.put(
        '/crm/distribution/salespeople/${widget.salesperson['user_id']}',
        body: {
          'is_eligible': _eligible,
          'is_active': _activeConfig,
          'priority': priority,
          'max_lead_capacity': cap,
          'notes': _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
          'territory_state_ids': _territoryMode == 'ALL' ? const <String>[] : _selectedStateIds.toList(),
        },
      );
      if (!mounted) return;
      showSnack(context, 'Salesperson configuration saved.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sp = widget.salesperson;
    final name = '${sp['display_name'] ?? ''}'.trim().isNotEmpty ? '${sp['display_name']}'.trim() : '${sp['username'] ?? '-'}';
    final code = '${sp['employee_code'] ?? ''}'.trim();
    final dept = '${sp['department'] ?? ''}'.trim().isNotEmpty ? '${sp['department']}'.trim() : 'General';
    final email = '${sp['email'] ?? ''}'.trim();
    final lastAssigned = sp['last_assigned_at'] != null ? Fmt.date('${sp['last_assigned_at']}') : null;
    final activeLeads = toInt(sp['active_lead_count']);
    final totalLeads = toInt(sp['total_assigned_lead_count']);
    final filteredStates = _filteredStates;

    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: const Text('Discard Changes?'),
            content: const Text('You have unsaved configuration changes. Discard changes?'),
            actions: [
              TextButton(onPressed: () => Navigator.of(dCtx).pop(false), child: const Text('Stay')),
              FilledButton(
                style: inlineFilledStyle(backgroundColor: AppColors.danger),
                onPressed: () => Navigator.of(dCtx).pop(true),
                child: const Text('Discard'),
              ),
            ],
          ),
        );
        if (discard == true && context.mounted) Navigator.of(context).pop(false);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.readOnly ? '$name — Configuration' : 'Configure Salesperson')),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            children: [
              if (_error != null) ...[
                ErrorBanner(_error!, onClose: () => setState(() => _error = null)),
                const SizedBox(height: 10),
              ],
              // Identity & CRM Load Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _MiniBadge(dept, AppColors.primary),
                          if (code.isNotEmpty) _MiniBadge(code, AppColors.info),
                          _MiniBadge('Active leads: $activeLeads', AppColors.slate400),
                          _MiniBadge('Total leads: $totalLeads', AppColors.slate400),
                        ],
                      ),
                      if (email.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        MetaLine(Icons.email_outlined, email),
                      ],
                      if (lastAssigned != null && lastAssigned != '-') ...[
                        const SizedBox(height: 4),
                        MetaLine(Icons.schedule, 'Last lead assigned in CRM: $lastAssigned'),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Section A: Assignment Eligibility
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Eligible for Automatic Assignment', style: TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: const Text(
                          'Disabling retains previously saved territory and priority preferences without altering existing lead ownership.',
                        ),
                        value: _eligible,
                        onChanged: (widget.readOnly || !_isActiveUser) ? null : (v) => setState(() => _eligible = v),
                      ),
                      if (!_isActiveUser)
                        const Padding(
                          padding: EdgeInsets.only(top: 6),
                          child: InfoBanner(
                            icon: Icons.warning_amber_rounded,
                            color: AppColors.danger,
                            text: 'This ERP user account is currently inactive. Inactive accounts cannot be enabled for lead assignment.',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Section B: Territory Coverage
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Territory Coverage', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('All Territories'),
                            selected: _territoryMode == 'ALL',
                            onSelected: widget.readOnly ? null : (_) => setState(() => _territoryMode = 'ALL'),
                          ),
                          ChoiceChip(
                            label: const Text('Specific Territories'),
                            selected: _territoryMode == 'SPECIFIC',
                            onSelected: widget.readOnly ? null : (_) => setState(() => _territoryMode = 'SPECIFIC'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_territoryMode == 'ALL')
                        const InfoBanner(
                          icon: Icons.public,
                          color: AppColors.info,
                          text: 'Nationwide Coverage: Eligible to receive leads from all current and future active states.',
                        )
                      else ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Selected: ${_selectedStateIds.length} state(s)',
                              style: const TextStyle(fontSize: 13, color: AppColors.slate400, fontWeight: FontWeight.w600),
                            ),
                            if (!widget.readOnly) ...[
                              OutlinedButton(
                                style: inlineOutlinedStyle(minimumSize: const Size(0, 32)),
                                onPressed: () => setState(() {
                                  for (final s in filteredStates) {
                                    _selectedStateIds.add('${s['id']}');
                                  }
                                }),
                                child: const Text('Select All Filtered'),
                              ),
                              OutlinedButton(
                                style: inlineOutlinedStyle(foregroundColor: AppColors.danger, minimumSize: const Size(0, 32)),
                                onPressed: () => setState(() => _selectedStateIds.clear()),
                                child: const Text('Clear'),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_selectedStateIds.isEmpty)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text(
                              'No specific territories selected. Select at least one state below.',
                              style: TextStyle(fontSize: 12.5, color: AppColors.warning),
                            ),
                          )
                        else
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final sid in _selectedStateIds)
                                  InputChip(
                                    label: Text(_stateName(sid)),
                                    onDeleted: widget.readOnly ? null : () => setState(() => _selectedStateIds.remove(sid)),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ),
                        TextField(
                          controller: _stateSearchCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'Filter states by name or code...',
                            prefixIcon: Icon(Icons.search, size: 18),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: filteredStates.isEmpty
                              ? const Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text(noDataText, textAlign: TextAlign.center),
                                )
                              : ListView.builder(
                                  shrinkWrap: true,
                                  itemCount: filteredStates.length,
                                  itemBuilder: (_, i) {
                                    final s = filteredStates[i];
                                    final sid = '${s['id']}';
                                    final codeStr = '${s['code'] ?? ''}'.trim();
                                    return CheckboxListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      value: _selectedStateIds.contains(sid),
                                      title: Text('${s['name'] ?? '-'}'),
                                      secondary: codeStr.isNotEmpty ? _MiniBadge(codeStr, AppColors.slate400) : null,
                                      onChanged: widget.readOnly
                                          ? null
                                          : (v) => setState(() {
                                                if (v == true) {
                                                  _selectedStateIds.add(sid);
                                                } else {
                                                  _selectedStateIds.remove(sid);
                                                }
                                              }),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Section C: Advanced Settings (Collapsed by default)
              Card(
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  title: const Text('Advanced Settings', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  subtitle: const Text('Priority rank, max capacity, active flag & notes', style: TextStyle(fontSize: 12.5)),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                  children: [
                    TextFormField(
                      controller: _priorityCtrl,
                      readOnly: widget.readOnly,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Assignment Priority Rank (1-1000) *',
                        helperText: 'Lower number = higher assignment precedence.',
                      ),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        if (n == null || n < 1 || n > 1000) return 'Enter a number between 1 and 1000';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _capacityCtrl,
                      readOnly: widget.readOnly,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Maximum Active Lead Capacity',
                        hintText: 'Unlimited',
                        helperText: 'Leave blank for unlimited concurrent active leads.',
                      ),
                      validator: (v) {
                        final t = (v ?? '').trim();
                        if (t.isEmpty) return null;
                        final n = int.tryParse(t);
                        if (n == null || n < 0) return 'Enter 0 or more, or leave blank';
                        return null;
                      },
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Configuration Active'),
                      subtitle: const Text('Pause or resume routing configuration without clearing preferences'),
                      value: _activeConfig,
                      onChanged: widget.readOnly ? null : (v) => setState(() => _activeConfig = v),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _notesCtrl,
                      readOnly: widget.readOnly,
                      minLines: 2,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Internal Routing Notes',
                        hintText: 'Specialization or coverage notes (e.g. enterprise accounts)',
                      ),
                    ),
                  ],
                ),
              ),
              if (!widget.readOnly) ...[
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Save Configuration'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _stateName(String sid) {
    for (final s in _states) {
      if ('${s['id']}' == sid) return '${s['name'] ?? sid}';
    }
    for (final t in (widget.salesperson['territories'] as List? ?? const []).whereType<Map>()) {
      if ('${t['state_id']}' == sid) return '${t['state_name'] ?? sid}';
    }
    return 'Selected State';
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.slate400, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: color)),
            ],
          ),
        ),
      );
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}
