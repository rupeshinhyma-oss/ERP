import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/date_range_filter.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';
import 'companies_detail_tabs.dart';
import 'companies_helpers.dart';
import 'forms/company_form.dart';

/// Inhyma › Contact › Companies — Active/Inactive tabs, search, cascading & conditional filters,
/// date range, sort, CSV/XLSX import & export, bulk activate/deactivate/delete, inline Grade &
/// Potential quick-edit, and 4-tab Company Detail (Overview, Contacts, Leads, Call Logs).
class CompaniesScreen extends StatefulWidget {
  const CompaniesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<CompaniesScreen> createState() => _CompaniesScreenState();
}

class _CompaniesScreenState extends State<CompaniesScreen> {
  String _statusTab = 'active';
  String _sortBy = 'created_at';
  String _sortOrder = 'desc';
  Map<String, String> _filters = {};
  DateFilter _dates = DateFilter.empty;
  int _tick = 0;

  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};
  final Map<String, Map<String, dynamic>> _loadedRows = <String, Map<String, dynamic>>{};
  final Map<String, Map<String, dynamic>> _inlineOverrides = <String, Map<String, dynamic>>{};
  bool _bulkBusy = false;

  CompanyLookups _lookups = const CompanyLookups();
  List<String> _turnoverOpts = defaultMonthlyTurnovers;
  List<String> _potentialBizOpts = defaultPotentialBusinesses;
  List<String> _bizCatOpts = defaultBusinessCategories;
  List<String> _importVolOpts = defaultImportVolumes;

  CompanyAccess get _access => CompanyAccess.from(widget.ctx);

  @override
  void initState() {
    super.initState();
    _loadLookupsAndOptions();
  }

  Future<void> _loadLookupsAndOptions() async {
    final results = await Future.wait([
      CompanyLookups.load(widget.ctx),
      FormKit.options(widget.ctx.api, 'company.monthly_turnover', defaultMonthlyTurnovers),
      FormKit.options(widget.ctx.api, 'company.potential_business_per_month', defaultPotentialBusinesses),
      FormKit.options(widget.ctx.api, 'company.business_category', defaultBusinessCategories),
      FormKit.options(widget.ctx.api, 'company.monthly_import_volume', defaultImportVolumes),
    ]);
    if (!mounted) return;
    setState(() {
      _lookups = results[0] as CompanyLookups;
      _turnoverOpts = results[1] as List<String>;
      _potentialBizOpts = results[2] as List<String>;
      _bizCatOpts = results[3] as List<String>;
      _importVolOpts = results[4] as List<String>;
    });
  }

  Map<String, dynamic> get _dateQuery {
    final range = _dates.resolve(DateTime.now());
    if (range == null) return const {};
    return {
      'created_after': '${Fmt.apiDate(range.start)}T00:00:00',
      'created_before': '${Fmt.apiDate(range.end)}T23:59:59',
    };
  }

  Map<String, dynamic> _effectiveRow(Map<String, dynamic> raw) {
    final id = '${raw['id'] ?? ''}';
    final ov = _inlineOverrides[id];
    if (ov == null) return raw;
    return {...raw, ...ov};
  }

  Future<void> _updateInline(String id, String endpoint, Map<String, dynamic> body) async {
    final prev = Map<String, dynamic>.from(_inlineOverrides[id] ?? const {});
    setState(() {
      _inlineOverrides[id] = {...prev, ...body};
    });
    try {
      await widget.ctx.api.patch('/companies/$id/$endpoint', body: body);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (prev.isEmpty) {
          _inlineOverrides.remove(id);
        } else {
          _inlineOverrides[id] = prev;
        }
      });
      showSnack(context, e.message, error: true);
    }
  }

  Future<void> _runBulkStatus(bool activate) async {
    if (_selectedIds.isEmpty || _bulkBusy) return;
    final label = activate ? 'Activate' : 'Deactivate';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('$label ${_selectedIds.length} company(ies)?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(label)),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _bulkBusy = true);
    try {
      final verb = activate ? 'activate' : 'deactivate';
      await Future.wait(_selectedIds.map((id) => widget.ctx.api.post('/companies/$id/$verb', body: const {})));
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _selecting = false;
        _inlineOverrides.clear();
        _tick++;
      });
      showSnack(context, '${activate ? 'Activated' : 'Deactivated'} selected companies.');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _runBulkDelete() async {
    if (_selectedIds.isEmpty || _bulkBusy) return;
    final existingBlocked = _selectedIds.where((id) => '${_loadedRows[id]?['current_status'] ?? ''}'.toLowerCase() == 'existing').length;
    if (existingBlocked > 0) {
      showSnack(context, 'Cannot delete: $existingBlocked selected company(ies) have status Existing.', error: true);
      return;
    }
    final potentialBlocked = _selectedIds.where((id) => '${_loadedRows[id]?['potential'] ?? ''}'.toLowerCase() == 'yes').length;
    if (potentialBlocked > 0) {
      showSnack(context, 'Cannot delete: $potentialBlocked selected company(ies) are marked Potential = Yes.', error: true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete ${_selectedIds.length} company(ies)?'),
        content: const Text('Only non-existing, non-potential companies can be deleted. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _bulkBusy = true);
    try {
      await Future.wait(_selectedIds.map((id) => widget.ctx.api.delete('/companies/$id')));
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _selecting = false;
        _inlineOverrides.clear();
        _tick++;
      });
      showSnack(context, 'Deleted selected companies.');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Widget _inlineGradeChip(Map<String, dynamic> c) {
    final id = '${c['id']}';
    final grade = c['company_grade']?.toString();
    final chip = StatusChip('grade', label: grade == null || grade.isEmpty ? 'Grade —' : 'Grade $grade');
    if (!_access.canEditGrade) {
      return grade == null || grade.isEmpty ? const SizedBox.shrink() : chip;
    }
    return PopupMenuButton<String>(
      tooltip: 'Change grade',
      onSelected: (val) => _updateInline(id, 'grade', {'company_grade': val.isEmpty ? null : val}),
      itemBuilder: (_) => const [
        PopupMenuItem(value: '', child: Text('Clear Grade')),
        PopupMenuItem(value: 'A', child: Text('Grade A')),
        PopupMenuItem(value: 'B', child: Text('Grade B')),
        PopupMenuItem(value: 'C', child: Text('Grade C')),
      ],
      child: chip,
    );
  }

  Widget _inlinePotentialChip(Map<String, dynamic> c) {
    final id = '${c['id']}';
    final pot = c['potential']?.toString().toLowerCase();
    final label = pot == null || pot.isEmpty ? 'Potential —' : 'Potential: ${Fmt.label(pot)}';
    final chip = StatusChip(pot == 'yes' ? 'active' : (pot == 'no' ? 'inactive' : 'neutral'), label: label);
    if (!_access.canEditPotential) {
      return pot == null || pot.isEmpty ? const SizedBox.shrink() : chip;
    }
    return PopupMenuButton<String>(
      tooltip: 'Change potential',
      onSelected: (val) => _updateInline(id, 'potential', {'potential': val.isEmpty ? null : val}),
      itemBuilder: (_) => const [
        PopupMenuItem(value: '', child: Text('Clear Potential')),
        PopupMenuItem(value: 'yes', child: Text('Potential: Yes')),
        PopupMenuItem(value: 'no', child: Text('Potential: No')),
      ],
      child: chip,
    );
  }

  @override
  Widget build(BuildContext context) {
    final filterHash = Object.hashAll(_filters.entries.map((e) => '${e.key}=${e.value}'));
    return Scaffold(
      appBar: AppBar(
        title: Text(_selecting ? '${_selectedIds.length} selected' : 'Companies'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Sort',
            icon: const Icon(Icons.sort),
            onSelected: (val) {
              final parts = val.split(':');
              setState(() {
                _sortBy = parts[0];
                _sortOrder = parts[1];
              });
            },
            itemBuilder: (_) => [
              for (final opt in const [
                ('created_at:desc', 'Newest first'),
                ('created_at:asc', 'Oldest first'),
                ('company_name:asc', 'Company name (A–Z)'),
                ('company_name:desc', 'Company name (Z–A)'),
                ('company_grade:asc', 'Client grade'),
                ('current_status:asc', 'Current status'),
              ])
                PopupMenuItem(
                  value: opt.$1,
                  child: Row(children: [
                    if ('$_sortBy:$_sortOrder' == opt.$1) const Icon(Icons.check, size: 16) else const SizedBox(width: 16),
                    const SizedBox(width: 8),
                    Text(opt.$2),
                  ]),
                ),
            ],
          ),
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showCompanyFilterSheet(
                context,
                ctx: widget.ctx,
                lookups: _lookups,
                current: _filters,
                turnoverOptions: _turnoverOpts,
                potentialBizOptions: _potentialBizOpts,
                businessCategories: _bizCatOpts,
                importVolumes: _importVolOpts,
              );
              if (next != null && mounted) setState(() => _filters = next);
            },
          ),
          if (_access.canBulkAction)
            IconButton(
              tooltip: _selecting ? 'Exit selection' : 'Select multiple',
              icon: Icon(_selecting ? Icons.close : Icons.checklist),
              onPressed: () => setState(() {
                _selecting = !_selecting;
                if (!_selecting) _selectedIds.clear();
              }),
            ),
          if (_access.canExport || _access.canImport)
            PopupMenuButton<String>(
              tooltip: 'Import / Export',
              onSelected: (action) async {
                if (action == 'export_csv') {
                  await exportCompaniesFile(context, widget.ctx, 'csv');
                } else if (action == 'export_xlsx') {
                  await exportCompaniesFile(context, widget.ctx, 'xlsx');
                } else if (action == 'import') {
                  final changed = await showCompanyImportSheet(context, widget.ctx);
                  if (changed == true && mounted) setState(() => _tick++);
                }
              },
              itemBuilder: (_) => [
                if (_access.canImport) const PopupMenuItem(value: 'import', child: Text('Import CSV / XLSX')),
                if (_access.canExport) const PopupMenuItem(value: 'export_csv', child: Text('Export CSV')),
                if (_access.canExport) const PopupMenuItem(value: 'export_xlsx', child: Text('Export Excel (.xlsx)')),
              ],
            ),
        ],
      ),
      floatingActionButton: _access.canAnyCreate && !_selecting
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('New company'),
              onPressed: () async {
                final saved = await Navigator.of(context).push<dynamic>(
                  MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: widget.ctx, lookups: _lookups)),
                );
                if (saved != null && mounted) {
                  _inlineOverrides.clear();
                  setState(() => _tick++);
                }
              },
            )
          : null,
      bottomNavigationBar: _selecting && _selectedIds.isNotEmpty
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
                ),
                child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${_selectedIds.length} selected', style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextButton(
                    onPressed: _bulkBusy ? null : () => setState(() => _selectedIds.clear()),
                    child: const Text('Clear'),
                  ),
                  if (_statusTab == 'inactive')
                    FilledButton.icon(
                      style: inlineFilledStyle(backgroundColor: AppColors.success),
                      onPressed: _bulkBusy ? null : () => _runBulkStatus(true),
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text('Activate'),
                    ),
                  if (_statusTab == 'active')
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(),
                      onPressed: _bulkBusy ? null : () => _runBulkStatus(false),
                      icon: const Icon(Icons.pause_circle_outline, size: 16),
                      label: const Text('Deactivate'),
                    ),
                  if (_access.canDelete)
                    OutlinedButton.icon(
                      style: inlineOutlinedStyle(foregroundColor: AppColors.danger),
                      onPressed: _bulkBusy ? null : _runBulkDelete,
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Delete'),
                    ),
                ]),
              ),
            )
          : null,
      body: Column(children: [
        StageTabs(
          tabs: const [
            StageTab(key: 'active', label: 'Active'),
            StageTab(key: 'inactive', label: 'Inactive'),
          ],
          selected: _statusTab,
          onSelect: (k) => setState(() {
            _statusTab = k;
            _selectedIds.clear();
            _selecting = false;
          }),
        ),
        Expanded(
          child: PagedList<Map<String, dynamic>>(
            filterKey: '$_statusTab|$_sortBy|$_sortOrder|$filterHash|${_dates.toQuery()}|$_tick',
            searchHint: 'Search company, GST, contact, phone…',
            liveEntities: const {'company', 'companies'},
            header: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: DateRangeFilterChip(value: _dates, onChanged: (d) => setState(() => _dates = d)),
              ),
            ),
            loader: (page, search, cancel) async {
              final res = await widget.ctx.api.getPage<Map<String, dynamic>>(
                '/companies',
                parse: (m) => m,
                page: page,
                pageSize: 25,
                query: {
                  'search': search,
                  'is_active': _statusTab == 'active' ? 'true' : 'false',
                  'sort_by': _sortBy,
                  'sort_order': _sortOrder,
                  ..._filters,
                  ..._dateQuery,
                },
                cancel: cancel,
              );
              for (final r in res.items) {
                final id = '${r['id'] ?? ''}';
                if (id.isNotEmpty) _loadedRows[id] = r;
              }
              return res;
            },
            itemBuilder: (context, raw) {
              final c = _effectiveRow(raw);
              final id = '${c['id'] ?? ''}';
              final city = _lookups.nameById(_lookups.cities, c['city_id']) ?? '${c['town'] ?? ''}'.trim();
              final state = _lookups.nameById(_lookups.states, c['state_id']) ?? '';
              final spName = _lookups.salesPersonName(c['sales_person_id']);
              final phone = '${c['contact_calling_number'] ?? ''}'.trim();
              final wa = '${c['contact_whatsapp_number'] ?? ''}'.trim();
              final locParts = [c['area']?.toString(), city, c['district']?.toString(), state, c['pincode']?.toString()]
                  .where((e) => e != null && e.trim().isNotEmpty)
                  .cast<String>()
                  .toList();

              return RecordCard(
                leading: _selecting
                    ? Checkbox(
                        value: _selectedIds.contains(id),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _selectedIds.add(id);
                          } else {
                            _selectedIds.remove(id);
                          }
                        }),
                      )
                    : null,
                title: Fmt.text(c['company_name']),
                trailing: _inlineGradeChip(c),
                lines: [
                  if ('${c['tax_id_number'] ?? ''}'.trim().isNotEmpty) MetaLine(Icons.receipt_long_outlined, 'GST ${c['tax_id_number']}'),
                  if ('${c['contact_full_name'] ?? ''}'.trim().isNotEmpty)
                    MetaLine(
                      Icons.person_outline,
                      [
                        c['contact_salutation'],
                        c['contact_full_name'],
                        if (c['contact_designation'] != null) '(${c['contact_designation']})',
                      ].where((e) => e != null && '$e'.trim().isNotEmpty).join(' '),
                    ),
                  if (phone.isNotEmpty || wa.isNotEmpty)
                    Row(children: [
                      const Icon(Icons.call_outlined, size: 14, color: AppColors.slate400),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          phone.isNotEmpty ? phone : wa,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: AppColors.slate600),
                        ),
                      ),
                      if (phone.isNotEmpty)
                        InkWell(
                          onTap: () => launchUrl(Uri.parse('tel:${PhoneActions.digits(phone)}')),
                          child: const Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Icon(Icons.call, size: 16, color: AppColors.success)),
                        ),
                      if (wa.isNotEmpty || phone.isNotEmpty)
                        InkWell(
                          onTap: () {
                            final d = PhoneActions.digits(wa.isNotEmpty ? wa : phone);
                            final numStr = d.startsWith('+') ? d.substring(1) : (d.length == 10 ? '91$d' : d);
                            launchUrl(Uri.parse('https://wa.me/$numStr'), mode: LaunchMode.externalApplication);
                          },
                          child: const Padding(padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2), child: Icon(Icons.chat_outlined, size: 16, color: AppColors.success)),
                        ),
                    ]),
                  if (locParts.isNotEmpty) MetaLine(Icons.location_on_outlined, locParts.join(', ')),
                  if (spName != null || c['created_at'] != null)
                    MetaLine(
                      Icons.badge_outlined,
                      [
                        if (spName != null) spName,
                        Fmt.date(c['created_at']),
                      ].where((s) => s.isNotEmpty && s != '-').join(' · '),
                    ),
                ],
                footer: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (c['company_type'] != null) StatusChip('neutral', label: '${c['company_type']}'),
                  if (c['current_status'] != null) StatusChip('${c['current_status']}'),
                  _inlinePotentialChip(c),
                  if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
                ]),
                onTap: () async {
                  if (_selecting) {
                    setState(() {
                      if (_selectedIds.contains(id)) {
                        _selectedIds.remove(id);
                      } else {
                        _selectedIds.add(id);
                      }
                    });
                    return;
                  }
                  final changed = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => CompanyDetailScreen(
                        ctx: widget.ctx,
                        id: id,
                        name: '${c['company_name'] ?? 'Company'}',
                        lookups: _lookups,
                      ),
                    ),
                  );
                  if (changed == true && mounted) {
                    _inlineOverrides.remove(id);
                    setState(() => _tick++);
                  }
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

class CompanyDetailScreen extends StatefulWidget {
  const CompanyDetailScreen({super.key, required this.ctx, required this.id, required this.name, this.lookups});
  final ErpContext ctx;
  final String id;
  final String name;
  final CompanyLookups? lookups;
  @override
  State<CompanyDetailScreen> createState() => _CompanyDetailScreenState();
}

class _CompanyDetailScreenState extends State<CompanyDetailScreen> {
  bool _changed = false;
  late CompanyLookups _lookups = widget.lookups ?? const CompanyLookups();

  @override
  void initState() {
    super.initState();
    if (_lookups.states.isEmpty || _lookups.cities.isEmpty) {
      CompanyLookups.load(widget.ctx).then((l) {
        if (mounted) setState(() => _lookups = l);
      });
    }
  }

  String _list(dynamic v) => v is List ? v.where((e) => e != null && '$e'.isNotEmpty).join(', ') : Fmt.text(v);

  Future<void> _deleteContact(BuildContext context, Map p, Future<void> Function() reload) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete contact?'),
        content: Text('Remove ${p['person_name'] ?? 'this contact'}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.delete('/companies/${widget.id}/contacts/${p['id']}');
      _changed = true;
      await reload();
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _deleteCompany(BuildContext context, Map<String, dynamic> c) async {
    if ('${c['current_status'] ?? ''}'.toLowerCase() == 'existing') {
      showSnack(context, "Existing companies cannot be deleted, but can be deactivated.", error: true);
      return;
    }
    if ('${c['potential'] ?? ''}'.toLowerCase() == 'yes') {
      showSnack(context, "Companies marked as Potential = Yes cannot be deleted.", error: true);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete company?'),
        content: const Text('Only non-existing and non-potential companies can be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.ctx.api.delete('/companies/${widget.id}');
      _changed = true;
      if (context.mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _patchInline(String endpoint, Map<String, dynamic> body, Future<void> Function() reload) async {
    try {
      await widget.ctx.api.patch('/companies/${widget.id}/$endpoint', body: body);
      _changed = true;
      await reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final access = CompanyAccess.from(ctx);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.name, overflow: TextOverflow.ellipsis),
            bottom: const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: 'Overview'),
                Tab(text: 'Contacts'),
                Tab(text: 'Leads'),
                Tab(text: 'Call Logs'),
              ],
            ),
          ),
          body: DetailLoader<Map<String, dynamic>>(
            load: () async => Map<String, dynamic>.from(await ctx.api.get('/companies/${widget.id}') as Map),
            builder: (context, c, reload) {
              final contacts = (c['contacts'] is List ? c['contacts'] as List : const []).whereType<Map>().toList();
              final social = (c['social_media'] is List ? c['social_media'] as List : const []).whereType<Map>().toList();
              final visitMedia = (c['visit_media'] is List ? c['visit_media'] as List : const []).map((e) => '$e').where((s) => s.trim().isNotEmpty).toList();
              final emails = (c['emails'] is List ? c['emails'] as List : const []).map((e) => '$e').where((s) => s.trim().isNotEmpty).toList();

              final countryName = _lookups.nameById(_lookups.countries, c['country_id']);
              final stateName = _lookups.nameById(_lookups.states, c['state_id']);
              final cityName = _lookups.nameById(_lookups.cities, c['city_id']) ?? c['town']?.toString();
              final spName = _lookups.salesPersonName(c['sales_person_id']);
              final catChips = _lookups.namesByIds(_lookups.productCategories, c['category_ids']);
              final subCatChips = _lookups.namesByIds(_lookups.productSubCategories, c['sub_category_ids']);
              final prodChips = _lookups.namesByIds(_lookups.products, c['product_ids']);

              return TabBarView(children: [
                // TAB 1: OVERVIEW
                ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(Fmt.text(c['company_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          if (c['company_type'] != null) StatusChip('neutral', label: '${c['company_type']}'),
                          if (access.canEditGrade)
                            PopupMenuButton<String>(
                              onSelected: (v) => _patchInline('grade', {'company_grade': v.isEmpty ? null : v}, reload),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: '', child: Text('Clear Grade')),
                                PopupMenuItem(value: 'A', child: Text('Grade A')),
                                PopupMenuItem(value: 'B', child: Text('Grade B')),
                                PopupMenuItem(value: 'C', child: Text('Grade C')),
                              ],
                              child: StatusChip('grade', label: c['company_grade'] == null ? 'Set Grade' : 'Grade ${c['company_grade']}'),
                            )
                          else if (c['company_grade'] != null)
                            StatusChip('grade', label: 'Grade ${c['company_grade']}'),
                          if (c['current_status'] != null) StatusChip('${c['current_status']}'),
                          if (access.canEditPotential)
                            PopupMenuButton<String>(
                              onSelected: (v) => _patchInline('potential', {'potential': v.isEmpty ? null : v}, reload),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: '', child: Text('Clear Potential')),
                                PopupMenuItem(value: 'yes', child: Text('Potential: Yes')),
                                PopupMenuItem(value: 'no', child: Text('Potential: No')),
                              ],
                              child: StatusChip(
                                '${c['potential']}'.toLowerCase() == 'yes' ? 'active' : 'inactive',
                                label: c['potential'] == null ? 'Set Potential' : 'Potential: ${Fmt.label(c['potential'])}',
                              ),
                            )
                          else if (c['potential'] != null)
                            StatusChip(c['potential'] == 'yes' ? 'active' : 'inactive', label: 'Potential: ${Fmt.label(c['potential'])}'),
                          if (c['is_active'] == false) const StatusChip('inactive', label: 'Deactivated'),
                        ]),
                        if (spName != null) ...[
                          const SizedBox(height: 8),
                          MetaLine(Icons.badge_outlined, 'Sales Person: $spName'),
                        ],
                        const Divider(height: 22),
                        Text(
                          [c['contact_salutation'], c['contact_full_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' '),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if ('${c['contact_designation'] ?? ''}'.trim().isNotEmpty) Text('${c['contact_designation']}'),
                        PhoneActions(phone: c['contact_calling_number']?.toString(), label: 'Calling'),
                        if (c['contact_whatsapp_number'] != null && c['contact_whatsapp_number'] != c['contact_calling_number'])
                          PhoneActions(phone: c['contact_whatsapp_number']?.toString(), label: 'WhatsApp'),
                        if ('${c['contact_indiamart_number'] ?? ''}'.trim().isNotEmpty)
                          PhoneActions(phone: c['contact_indiamart_number']?.toString(), label: 'IndiaMART'),
                        if ('${c['contact_wechat_number'] ?? ''}'.trim().isNotEmpty)
                          Padding(padding: const EdgeInsets.only(top: 4), child: Text('WeChat: ${c['contact_wechat_number']}')),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (access.canUpdate || access.canDelete)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        if (access.canUpdate)
                          FilledButton.tonalIcon(
                            style: inlineFilledStyle(),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Edit'),
                            onPressed: () async {
                              final res = await Navigator.of(context).push<dynamic>(
                                MaterialPageRoute(builder: (_) => CompanyFormScreen(ctx: ctx, existing: c, lookups: _lookups)),
                              );
                              if (res != null) {
                                _changed = true;
                                await reload();
                              }
                            },
                          ),
                        if (access.canUpdate)
                          OutlinedButton(
                            style: inlineOutlinedStyle(),
                            onPressed: () async {
                              try {
                                await ctx.api.post('/companies/${widget.id}/${c['is_active'] == false ? 'activate' : 'deactivate'}', body: const {});
                                _changed = true;
                                await reload();
                              } on ApiException catch (e) {
                                if (context.mounted) showSnack(context, e.message, error: true);
                              }
                            },
                            child: Text(c['is_active'] == false ? 'Activate' : 'Deactivate'),
                          ),
                        if (access.canDelete)
                          OutlinedButton.icon(
                            style: inlineOutlinedStyle(foregroundColor: AppColors.danger),
                            icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                            label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                            onPressed: () => _deleteCompany(context, c),
                          ),
                      ]),
                    ),
                  DetailSection(title: 'Company', rows: [
                    ('Type', Fmt.label(c['company_type'])),
                    ('Category', Fmt.text(c['company_category'])),
                    ('Business category', Fmt.text(c['business_category'])),
                    ('Sector', Fmt.text(c['sector'])),
                    ('Brand', Fmt.text(c['brand_description'])),
                    ('Sales person', spName),
                    ('GST / Tax ID', Fmt.text(c['tax_id_number'])),
                    ('GST registered', Fmt.date(c['gst_registration_date'])),
                    ('Age of company', '${c['age_of_company'] ?? ''}'.trim().isEmpty ? null : '${c['age_of_company']} yrs'),
                    ('Monthly turnover', Fmt.text(c['monthly_turnover'])),
                  ]),
                  if (emails.isNotEmpty || '${c['primary_website'] ?? ''}'.trim().isNotEmpty || '${c['secondary_website'] ?? ''}'.trim().isNotEmpty)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Column(children: [
                        const ListTile(dense: true, title: Text('Emails & Websites', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                        for (final em in emails)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.email_outlined, size: 18),
                            title: Text(em),
                            onTap: () => launchUrl(Uri.parse('mailto:$em')),
                          ),
                        if ('${c['primary_website'] ?? ''}'.trim().isNotEmpty)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.language, size: 18),
                            title: const Text('Primary Website'),
                            subtitle: Text('${c['primary_website']}'),
                            onTap: () => launchCompanyExternalUrl('${c['primary_website']}', ctx.target.apiBase),
                          ),
                        if ('${c['secondary_website'] ?? ''}'.trim().isNotEmpty)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.open_in_new, size: 18),
                            title: const Text('Secondary / IndiaMART Page'),
                            subtitle: Text('${c['secondary_website']}'),
                            onTap: () => launchCompanyExternalUrl('${c['secondary_website']}', ctx.target.apiBase),
                          ),
                      ]),
                    ),
                  DetailSection(title: 'Address & Location', rows: [
                    ('Country', countryName),
                    ('State', stateName),
                    ('District', Fmt.text(c['district'])),
                    ('City / Town', cityName),
                    ('Area', Fmt.text(c['area'])),
                    ('Pincode', Fmt.text(c['pincode'])),
                    ('Address', Fmt.text(c['address'])),
                  ]),
                  DetailSection(title: 'Business & Products', rows: [
                    if (catChips.isNotEmpty) ('Product categories', catChips.join(', ')),
                    if (subCatChips.isNotEmpty) ('Sub-categories', subCatChips.join(', ')),
                    if (prodChips.isNotEmpty) ('Products supplied', prodChips.join(', ')),
                    ('Secondary products', Fmt.text(c['secondary_products_description'])),
                    ('Manufactures / supplies', Fmt.text(c['product_manufacture_or_supply'])),
                    ('Machines bought from', Fmt.text(c['machines_buying_from'])),
                    ('Spares bought from', Fmt.text(c['spares_buying_from'])),
                    ('Products interested', _list(c['products_interested'])),
                  ]),
                  DetailSection(title: 'Potential & Imports', rows: [
                    ('Potential', Fmt.label(c['potential'])),
                    ('Reason', Fmt.text(c['potential_reason'])),
                    ('Business / month', Fmt.text(c['potential_business_per_month'])),
                    ('Direct import (China)', Fmt.label('${c['direct_import_from_china'] ?? ''}')),
                    ('Import volume / month', Fmt.text(c['monthly_import_volume'])),
                    ('Products for import', Fmt.text(c['products_needed_for_imports'])),
                  ]),
                  DetailSection(title: 'Visit & Remarks', rows: [
                    ('Visited factory/office', Fmt.label('${c['visited_factory_office'] ?? ''}')),
                    ('Visit remarks', Fmt.text(c['visit_remarks'])),
                    ('Overall remarks', Fmt.text(c['overall_remarks'])),
                    ('Created', Fmt.dateTime(c['created_at'])),
                    ('Updated', Fmt.dateTime(c['updated_at'])),
                  ]),
                  if (visitMedia.isNotEmpty)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Column(children: [
                        const ListTile(dense: true, title: Text('Visit Media', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                        for (final url in visitMedia)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.perm_media_outlined, size: 18),
                            title: Text(url.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: const Icon(Icons.open_in_new, size: 16),
                            onTap: () => launchCompanyExternalUrl(url, ctx.target.apiBase),
                          ),
                      ]),
                    ),
                  if (social.isNotEmpty)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Column(children: [
                        const ListTile(title: Text('Social & web links', style: TextStyle(fontWeight: FontWeight.w700))),
                        for (final s in social)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.open_in_new, size: 18),
                            title: Text('${s['platform'] ?? s['name'] ?? 'Link'}'),
                            subtitle: Text('${s['url'] ?? s['link'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            onTap: () => launchCompanyExternalUrl('${s['url'] ?? s['link'] ?? ''}', ctx.target.apiBase),
                          ),
                      ]),
                    ),
                ]),

                // TAB 2: CONTACTS
                ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                  Row(children: [
                    Expanded(child: Text('Contacts (${contacts.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                    if (access.canUpdate)
                      FilledButton.icon(
                        style: inlineFilledStyle(),
                        icon: const Icon(Icons.person_add_alt, size: 18),
                        label: const Text('Add Contact'),
                        onPressed: () async {
                          final ok = await openCompanyContactForm(
                            context,
                            ctx: ctx,
                            companyId: widget.id,
                            lookups: _lookups,
                            defaultCountryId: c['country_id']?.toString(),
                          );
                          if (ok) {
                            _changed = true;
                            await reload();
                          }
                        },
                      ),
                  ]),
                  const SizedBox(height: 10),
                  if (contacts.isEmpty)
                    const EmptyState(icon: Icons.contacts_outlined, title: noDataText, message: 'No contacts added yet')
                  else
                    for (final p in contacts)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                  Text(
                                    [p['salutation'], p['person_name']].where((e) => e != null && '$e'.trim().isNotEmpty).join(' '),
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                  ),
                                  if (p['is_primary'] == true) const StatusChip('active', label: 'Primary'),
                                ]),
                              ),
                              if (access.canUpdate)
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () async {
                                    final ok = await openCompanyContactForm(
                                      context,
                                      ctx: ctx,
                                      companyId: widget.id,
                                      lookups: _lookups,
                                      defaultCountryId: c['country_id']?.toString(),
                                      existing: Map<String, dynamic>.from(p),
                                    );
                                    if (ok) {
                                      _changed = true;
                                      await reload();
                                    }
                                  },
                                ),
                              if (access.canUpdate && p['is_primary'] != true)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                                  onPressed: () => _deleteContact(context, p, reload),
                                ),
                            ]),
                            if ('${p['designation'] ?? ''}'.trim().isNotEmpty) Text('${p['designation']}'),
                            if ('${p['handling_territory'] ?? ''}'.trim().isNotEmpty)
                              Text('Territory: ${p['handling_territory']}', style: const TextStyle(fontSize: 12.5, color: AppColors.slate500)),
                            if ('${p['email'] ?? ''}'.trim().isNotEmpty)
                              InkWell(
                                onTap: () => launchUrl(Uri.parse('mailto:${p['email']}')),
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text('${p['email']}', style: const TextStyle(color: AppColors.primary)),
                                ),
                              ),
                            PhoneActions(phone: p['calling_number']?.toString(), label: 'Calling'),
                            if (p['whatsapp_number'] != null && p['whatsapp_number'] != p['calling_number'])
                              PhoneActions(phone: p['whatsapp_number']?.toString(), label: 'WhatsApp'),
                            if ('${p['wechat_number'] ?? ''}'.trim().isNotEmpty)
                              Text('WeChat: ${p['wechat_number']}', style: const TextStyle(fontSize: 12.5)),
                            if ('${p['birth_date'] ?? ''}'.trim().isNotEmpty || '${p['anniversary_date'] ?? ''}'.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Wrap(spacing: 10, children: [
                                if ('${p['birth_date'] ?? ''}'.trim().isNotEmpty)
                                  Text(
                                    'Birth: ${p['birth_date']}${computeContactAge('${p['birth_date']}') != null ? ' (Age ${computeContactAge('${p['birth_date']}')} yrs)' : ''}',
                                    style: const TextStyle(fontSize: 12, color: AppColors.slate500),
                                  ),
                                if ('${p['anniversary_date'] ?? ''}'.trim().isNotEmpty)
                                  Text('Anniversary: ${p['anniversary_date']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
                              ]),
                            ],
                          ]),
                        ),
                      ),
                ]),

                // TAB 3: LEADS
                CompanyLeadsTab(ctx: ctx, company: c, lookups: _lookups, access: access),

                // TAB 4: CALL LOGS
                CompanyCallLogsTab(ctx: ctx, company: c, lookups: _lookups, access: access),
              ]);
            },
          ),
        ),
      ),
    );
  }
}
