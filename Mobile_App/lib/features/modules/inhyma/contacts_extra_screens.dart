import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/lookup_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../auth/state/session_state.dart';

// ============================================================================ Agents

class AgentsScreen extends StatefulWidget {
  const AgentsScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<AgentsScreen> createState() => _AgentsScreenState();
}

class _AgentsScreenState extends State<AgentsScreen> {
  Map<String, String> _filters = {};
  Map<String, String> _salesPersons = const {};
  Map<String, String> _states = const {};
  Map<String, String> _cities = const {};
  int _tick = 0;

  bool get _canCreate => widget.ctx.isSuperAdmin || widget.ctx.canAny(['agent.create', 'agent.manage']);

  @override
  void initState() {
    super.initState();
    _loadFilters();
  }

  Future<void> _loadFilters() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/companies/sales-persons'),
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
    ]);
    if (!mounted) return;
    Map<String, String> byName(List<Map<String, dynamic>> rows) => {
          for (final r in rows)
            if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r),
        };
    setState(() {
      _salesPersons = byName(res[0]);
      _states = byName(res[1]);
      _cities = byName(res[2]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Agents'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                if (_salesPersons.isNotEmpty) FilterField(key: 'sales_person', label: 'Sales person', options: _salesPersons),
                if (_states.isNotEmpty) FilterField(key: 'state', label: 'State', options: _states),
                if (_cities.isNotEmpty) FilterField(key: 'city', label: 'City', options: _cities),
                const FilterField(key: 'grade', label: 'Grade', options: {'A': 'A', 'B': 'B', 'C': 'C'}),
                const FilterField(key: 'status', label: 'Status', options: {'Existing': 'Existing', 'New': 'New'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.person_add_alt),
              label: const Text('New agent'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => AgentFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters|$_tick',
        searchHint: 'Search agent, company, phone, city…',
        emptyTitle: 'No agents found',
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/agents',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {'search': search, ..._filters},
          cancel: cancel,
        ),
        itemBuilder: (context, a) => RecordCard(
          title: [a['full_name'] ?? a['agent_name'] ?? a['name'], a['company_name']].where((e) => e != null && '$e'.isNotEmpty).join(' · '),
          trailing: a['agent_grade'] == null ? null : StatusChip('grade', label: 'Grade ${a['agent_grade']}'),
          lines: [
            if ((a['agent_type'] ?? '').toString().isNotEmpty) MetaLine(Icons.badge_outlined, '${a['agent_type']}'),
            if ((a['calling_number'] ?? '').toString().isNotEmpty) MetaLine(Icons.call_outlined, '${a['calling_number']}'),
            MetaLine(Icons.location_on_outlined, [a['area'], a['city'], a['district'], a['state']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
          ],
          footer: Wrap(spacing: 6, children: [
            if (a['current_status'] != null && a['current_status'] != 'Select') StatusChip('${a['current_status']}'.toLowerCase(), label: '${a['current_status']}'),
            if (a['sales_person'] != null && '${a['sales_person']}'.isNotEmpty) Text('${a['sales_person']}', style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
          ]),
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _AgentDetailScreen(ctx: widget.ctx, id: '${a['id']}', title: '${a['full_name'] ?? 'Agent'}')));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class _AgentDetailScreen extends StatefulWidget {
  const _AgentDetailScreen({required this.ctx, required this.id, required this.title});
  final ErpContext ctx;
  final String id;
  final String title;
  @override
  State<_AgentDetailScreen> createState() => _AgentDetailScreenState();
}

class _AgentDetailScreenState extends State<_AgentDetailScreen> {
  bool _changed = false;

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final canEdit = ctx.isSuperAdmin || ctx.canAny(['agent.update', 'agent.manage']);
    final canDelete = ctx.isSuperAdmin || ctx.canAny(['agent.delete', 'agent.manage']);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/agents/${widget.id}') as Map),
          builder: (context, a, reload) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Fmt.text(a['full_name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (a['company_name'] != null) Text('${a['company_name']}', style: const TextStyle(color: AppColors.slate500)),
                  const Divider(height: 20),
                  PhoneActions(phone: a['calling_number'], label: 'Calling'),
                  if (a['whatsapp_number'] != null && a['whatsapp_number'] != a['calling_number']) PhoneActions(phone: a['whatsapp_number'], label: 'WhatsApp'),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            if (canEdit || canDelete)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, children: [
                  if (canEdit)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                      onPressed: () async {
                        final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => AgentFormScreen(ctx: ctx, existing: a)));
                        if (ok == true) {
                          _changed = true;
                          await reload();
                        }
                      },
                    ),
                  if (canDelete)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                      label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                      onPressed: () async {
                        try {
                          await ctx.api.delete('/agents/${widget.id}');
                          if (context.mounted) Navigator.of(context).pop(true);
                        } on ApiException catch (e) {
                          if (context.mounted) showSnack(context, e.message, error: true);
                        }
                      },
                    ),
                ]),
              ),
            DetailSection(title: 'Agent details', rows: [
              ('Type of agent', Fmt.text(a['agent_type'])),
              ('Work activity', Fmt.text(a['work_description'])),
              ('Area', Fmt.text(a['area'])),
              ('City', Fmt.text(a['city'])),
              ('District', Fmt.text(a['district'])),
              ('State', Fmt.text(a['state'])),
              ('Address', Fmt.text(a['address'])),
              ('Birth date', Fmt.date(a['birth_date'])),
              ('Age', Fmt.text(a['age'])),
              ('Grade', Fmt.text(a['agent_grade'])),
              ('Status', Fmt.text(a['current_status'])),
              ('Potential', Fmt.text(a['potential'])),
              ('Sales person', Fmt.text(a['sales_person'])),
              ('Added on', Fmt.date(a['added_on'] ?? a['created_at'])),
              ('Remarks', Fmt.text(a['remarks'])),
            ]),
          ]),
        ),
      ),
    );
  }
}

class AgentFormScreen extends StatefulWidget {
  const AgentFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<AgentFormScreen> createState() => _AgentFormScreenState();
}

class _AgentFormScreenState extends State<AgentFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  late final fullName = TextEditingController(text: e['full_name']?.toString());
  late final companyName = TextEditingController(text: e['company_name']?.toString());
  late final workDesc = TextEditingController(text: e['work_description']?.toString());
  late final calling = TextEditingController(text: e['calling_number']?.toString());
  late final whatsapp = TextEditingController(text: e['whatsapp_number']?.toString());
  late final area = TextEditingController(text: e['area']?.toString());
  late final address = TextEditingController(text: e['address']?.toString());
  late final remarks = TextEditingController(text: e['remarks']?.toString());
  late String? agentType = e['agent_type']?.toString();
  late String? stateName = e['state']?.toString();
  late String? districtName = e['district']?.toString();
  late String? cityName = e['city']?.toString();
  late String? grade = e['agent_grade']?.toString();
  late String currentStatus = '${e['current_status'] ?? 'Select'}';
  late String potential = '${e['potential'] ?? 'Select'}';
  late String? salesPerson = e['sales_person']?.toString() ?? widget.ctx.profile?.bestName;
  late DateTime? birthDate = Fmt.parseDate(e['birth_date']);

  List<String> _agentTypes = const ['Commission Agent', 'Dealer', 'Freelancer', 'Other'];
  List<Map<String, dynamic>> _states = const [];
  List<Map<String, dynamic>> _districts = const [];
  List<Map<String, dynamic>> _cities = const [];
  List<String> _salesPersons = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/masters/agent-types/lookup'),
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/districts/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
      fetchLookup(widget.ctx, '/companies/sales-persons'),
    ]);
    if (!mounted) return;
    final types = res[0].map((t) => '${t['name'] ?? ''}').where((s) => s.isNotEmpty).toList();
    final sp = res[4].map((p) => '${p['display_name'] ?? p['full_name'] ?? p['username'] ?? ''}').where((s) => s.isNotEmpty).toList();
    setState(() {
      if (types.isNotEmpty) _agentTypes = types;
      _states = res[1];
      _districts = res[2];
      _cities = res[3];
      _salesPersons = sp;
    });
  }

  @override
  void dispose() {
    for (final c in [fullName, companyName, workDesc, calling, whatsapp, area, address, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _computedAge {
    if (birthDate == null) return null;
    final now = DateTime.now();
    var age = now.year - birthDate!.year;
    if (now.month < birthDate!.month || (now.month == birthDate!.month && now.day < birthDate!.day)) age--;
    return age < 0 ? 0 : age;
  }

  Future<void> _save() async {
    if (agentType == null || agentType!.isEmpty) throw ApiException(message: 'Select agent type.');
    if (stateName == null || stateName!.isEmpty) throw ApiException(message: 'Select state.');
    if (districtName == null || districtName!.isEmpty) throw ApiException(message: 'Select district.');
    if (cityName == null || cityName!.isEmpty) throw ApiException(message: 'Select city.');
    final dup = await widget.ctx.api.get('/agents/check-duplicate', query: {
      'calling_number': calling.text.trim(),
      if (whatsapp.text.trim().isNotEmpty) 'whatsapp_number': whatsapp.text.trim(),
      if (widget.existing != null) 'exclude_id': '${e['id']}',
    });
    if (dup is Map && dup['exists'] == true) {
      throw ApiException(message: 'Phone number already exists for ${dup['agent_name'] ?? 'another agent'}.');
    }
    final body = {
      'full_name': fullName.text.trim(),
      'agent_type': agentType,
      'work_description': FormKit.v(workDesc),
      'company_name': FormKit.v(companyName),
      'calling_number': calling.text.trim(),
      'whatsapp_number': FormKit.v(whatsapp),
      'state': stateName,
      'district': districtName,
      'city': cityName,
      'area': FormKit.v(area),
      'address': FormKit.v(address),
      if (birthDate != null) 'birth_date': Fmt.apiDate(birthDate!),
      'agent_grade': grade,
      'current_status': currentStatus,
      'potential': potential,
      'sales_person': salesPerson,
      'remarks': FormKit.v(remarks),
    };
    if (widget.existing == null) {
      body.removeWhere((_, v) => v == null);
      await widget.ctx.api.post('/agents', body: body);
    } else {
      await widget.ctx.api.put('/agents/${e['id']}', body: body);
    }
  }

  Widget _pickName(String label, String? value, List<Map<String, dynamic>> rows, ValueChanged<String> onPick) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.place_outlined),
          label: Text(value == null || value.isEmpty ? '$label *' : '$label: $value'),
          onPressed: () async {
            final picked = await showSearchPicker(context, title: label, rows: rows);
            if (picked != null) onPick(lookupLabel(picked));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final selStateId = _states.where((s) => lookupLabel(s) == stateName).firstOrNull?['id']?.toString();
    final distRows = selStateId == null ? _districts : _districts.where((d) => '${d['state_id']}' == selStateId).toList();
    final cityRows = selStateId == null ? _cities : _cities.where((c) => '${c['state_id']}' == selStateId).toList();
    return FormPage(
      title: widget.existing == null ? 'New agent' : 'Edit agent',
      onSave: _save,
      children: [
        FormKit.text(fullName, 'Full name', required: true),
        FormKit.dropdown<String>('Type of agent', agentType, {for (final t in {..._agentTypes, if (agentType != null) agentType!}) t: t}, (v) => setState(() => agentType = v), required: true),
        FormKit.text(companyName, 'Company name'),
        FormKit.text(workDesc, 'Work activity & targeted clients', lines: 2),
        FormKit.text(calling, 'Calling number', required: true, keyboard: TextInputType.phone),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: FormKit.text(whatsapp, 'WhatsApp number', keyboard: TextInputType.phone)),
          TextButton(onPressed: () => setState(() => whatsapp.text = calling.text), child: const Text('Same')),
        ]),
        _pickName('State', stateName, _states, (v) => setState(() {
              stateName = v;
              districtName = null;
              cityName = null;
            })),
        _pickName('District', districtName, distRows, (v) => setState(() => districtName = v)),
        _pickName('City', cityName, cityRows, (v) => setState(() => cityName = v)),
        FormKit.text(area, 'Area'),
        FormKit.text(address, 'Address', lines: 2),
        FormKit.date(context, 'Birth date', birthDate, (d) => setState(() => birthDate = d), first: DateTime(1930), last: DateTime.now()),
        if (_computedAge != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Age: $_computedAge years', style: const TextStyle(color: AppColors.slate500))),
        FormKit.dropdown<String>('Agent grade', grade, const {'A': 'A', 'B': 'B', 'C': 'C'}, (v) => setState(() => grade = v)),
        FormKit.dropdown<String>('Current status', currentStatus, const {'Select': 'Select', 'Existing': 'Existing', 'New': 'New'}, (v) => setState(() => currentStatus = v ?? 'Select')),
        FormKit.dropdown<String>('Potential', potential, const {'Select': 'Select', 'Yes': 'Yes', 'No': 'No'}, (v) => setState(() => potential = v ?? 'Select')),
        if (_salesPersons.isNotEmpty)
          FormKit.dropdown<String>('Sales person', salesPerson, {for (final s in {..._salesPersons, if (salesPerson != null) salesPerson!}) s: s}, (v) => setState(() => salesPerson = v)),
        FormKit.text(remarks, 'Remarks', lines: 2),
      ],
    );
  }
}

// ============================================================================ Industrial Zones

class IndustrialZonesScreen extends StatefulWidget {
  const IndustrialZonesScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<IndustrialZonesScreen> createState() => _IndustrialZonesScreenState();
}

class _IndustrialZonesScreenState extends State<IndustrialZonesScreen> {
  Map<String, String> _filters = {};
  Map<String, String> _states = const {};
  Map<String, String> _cities = const {};
  int _tick = 0;

  bool get _canCreate => widget.ctx.isSuperAdmin || widget.ctx.canAny(['zone.create', 'zone.manage']);

  @override
  void initState() {
    super.initState();
    _loadFilters();
  }

  Future<void> _loadFilters() async {
    final res = await Future.wait([
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
    ]);
    if (!mounted) return;
    Map<String, String> byName(List<Map<String, dynamic>> rows) => {
          for (final r in rows)
            if (lookupLabel(r).isNotEmpty) lookupLabel(r): lookupLabel(r),
        };
    setState(() {
      _states = byName(res[0]);
      _cities = byName(res[1]);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Industrial Zones'),
        actions: [
          FilterButton(
            count: _filters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _filters, fields: [
                if (_states.isNotEmpty) FilterField(key: 'state', label: 'State', options: _states),
                if (_cities.isNotEmpty) FilterField(key: 'city', label: 'Nearby city', options: _cities),
                const FilterField(key: 'grade', label: 'Zone grade', options: {'A': 'A', 'B': 'B'}),
              ]);
              if (next != null) setState(() => _filters = next);
            },
          ),
        ],
      ),
      floatingActionButton: _canCreate
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add_location_alt_outlined),
              label: const Text('New zone'),
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => IndustrialZoneFormScreen(ctx: widget.ctx)));
                if (ok == true && mounted) setState(() => _tick++);
              },
            )
          : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_filters|$_tick',
        searchHint: 'Search zone, city, district…',
        emptyTitle: 'No industrial zones found',
        loader: (page, search, cancel) => widget.ctx.api.getPage<Map<String, dynamic>>(
          '/industrial-zones',
          parse: (m) => m,
          page: page,
          pageSize: 25,
          query: {'search': search, ..._filters},
          cancel: cancel,
        ),
        itemBuilder: (context, z) => RecordCard(
          title: Fmt.text(z['zone_name'] ?? z['name']),
          trailing: z['zone_grade'] == null ? null : StatusChip('grade', label: 'Grade ${z['zone_grade']}'),
          lines: [
            MetaLine(Icons.location_on_outlined, [z['nearby_city'], z['district'], z['state']].where((e) => e != null && '$e'.isNotEmpty).join(', ')),
            if (z['num_industries'] != null || z['distance_km'] != null)
              MetaLine(Icons.factory_outlined, [if (z['num_industries'] != null) '${z['num_industries']} industries', if (z['distance_km'] != null) '${Fmt.qty(z['distance_km'])} km'].join(' · ')),
          ],
          onTap: () async {
            final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _ZoneDetailScreen(ctx: widget.ctx, id: '${z['id']}', title: '${z['zone_name'] ?? 'Zone'}')));
            if (changed == true && mounted) setState(() => _tick++);
          },
        ),
      ),
    );
  }
}

class _ZoneDetailScreen extends StatefulWidget {
  const _ZoneDetailScreen({required this.ctx, required this.id, required this.title});
  final ErpContext ctx;
  final String id;
  final String title;
  @override
  State<_ZoneDetailScreen> createState() => _ZoneDetailScreenState();
}

class _ZoneDetailScreenState extends State<_ZoneDetailScreen> {
  bool _changed = false;

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final canEdit = ctx.isSuperAdmin || ctx.canAny(['zone.update', 'zone.manage']);
    final canDelete = ctx.isSuperAdmin || ctx.canAny(['zone.delete', 'zone.manage']);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async => Map<String, dynamic>.from(await ctx.api.get('/industrial-zones/${widget.id}') as Map),
          builder: (context, z, reload) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            if (canEdit || canDelete)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, children: [
                  if (canEdit)
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                      onPressed: () async {
                        final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => IndustrialZoneFormScreen(ctx: ctx, existing: z)));
                        if (ok == true) {
                          _changed = true;
                          await reload();
                        }
                      },
                    ),
                  if (canDelete)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                      label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                      onPressed: () async {
                        try {
                          await ctx.api.delete('/industrial-zones/${widget.id}');
                          if (context.mounted) Navigator.of(context).pop(true);
                        } on ApiException catch (e) {
                          if (context.mounted) showSnack(context, e.message, error: true);
                        }
                      },
                    ),
                ]),
              ),
            DetailSection(title: 'Industrial zone', rows: [
              ('Zone name', Fmt.text(z['zone_name'])),
              ('Nearby major city', Fmt.text(z['nearby_city'])),
              ('District', Fmt.text(z['district'])),
              ('State', Fmt.text(z['state'])),
              ('Distance (km)', Fmt.text(z['distance_km'])),
              ('No. of industries', Fmt.text(z['num_industries'])),
              ('Zone grade', Fmt.text(z['zone_grade'])),
              ('Industry types', Fmt.text(z['industry_types'])),
              ('Potential machine categories', Fmt.text(z['potential_machine_categories'])),
              ('Remarks', Fmt.text(z['remarks'])),
            ]),
          ]),
        ),
      ),
    );
  }
}

class IndustrialZoneFormScreen extends StatefulWidget {
  const IndustrialZoneFormScreen({super.key, required this.ctx, this.existing});
  final ErpContext ctx;
  final Map<String, dynamic>? existing;
  @override
  State<IndustrialZoneFormScreen> createState() => _IndustrialZoneFormScreenState();
}

class _IndustrialZoneFormScreenState extends State<IndustrialZoneFormScreen> {
  Map<String, dynamic> get e => widget.existing ?? const {};
  late final zoneName = TextEditingController(text: e['zone_name']?.toString());
  late final distance = TextEditingController(text: e['distance_km']?.toString());
  late final industries = TextEditingController(text: e['num_industries']?.toString());
  late final industryTypes = TextEditingController(text: e['industry_types']?.toString());
  late final machineCats = TextEditingController(text: e['potential_machine_categories']?.toString());
  late final remarks = TextEditingController(text: e['remarks']?.toString());
  late String? stateName = e['state']?.toString();
  late String? districtName = e['district']?.toString();
  late String? nearbyCity = e['nearby_city']?.toString();
  late String? grade = e['zone_grade']?.toString();

  List<Map<String, dynamic>> _states = const [];
  List<Map<String, dynamic>> _districts = const [];
  List<Map<String, dynamic>> _cities = const [];

  @override
  void initState() {
    super.initState();
    Future.wait([
      fetchLookup(widget.ctx, '/masters/states/lookup'),
      fetchLookup(widget.ctx, '/masters/districts/lookup'),
      fetchLookup(widget.ctx, '/masters/cities/lookup'),
    ]).then((res) {
      if (!mounted) return;
      setState(() {
        _states = res[0];
        _districts = res[1];
        _cities = res[2];
      });
    });
  }

  @override
  void dispose() {
    for (final c in [zoneName, distance, industries, industryTypes, machineCats, remarks]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (stateName == null || stateName!.isEmpty) throw ApiException(message: 'Select state.');
    if (districtName == null || districtName!.isEmpty) throw ApiException(message: 'Select district.');
    final dup = await widget.ctx.api.get('/industrial-zones/check-name', query: {
      'name': zoneName.text.trim(),
      if (widget.existing != null) 'exclude_id': '${e['id']}',
    });
    if (dup is Map && dup['exists'] == true) {
      throw ApiException(message: 'This zone name already exists.');
    }
    final body = {
      'zone_name': zoneName.text.trim(),
      'state': stateName,
      'district': districtName,
      'nearby_city': nearbyCity,
      'distance_km': double.tryParse(distance.text.trim()),
      'num_industries': int.tryParse(industries.text.trim()),
      'zone_grade': grade,
      'industry_types': FormKit.v(industryTypes),
      'potential_machine_categories': FormKit.v(machineCats),
      'remarks': FormKit.v(remarks),
    };
    if (widget.existing == null) {
      body.removeWhere((_, v) => v == null);
      await widget.ctx.api.post('/industrial-zones', body: body);
    } else {
      await widget.ctx.api.put('/industrial-zones/${e['id']}', body: body);
    }
  }

  Widget _pickName(String label, String? value, List<Map<String, dynamic>> rows, ValueChanged<String> onPick, {bool required = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.place_outlined),
          label: Text(value == null || value.isEmpty ? '$label${required ? ' *' : ''}' : '$label: $value'),
          onPressed: () async {
            final picked = await showSearchPicker(context, title: label, rows: rows);
            if (picked != null) onPick(lookupLabel(picked));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final selStateId = _states.where((s) => lookupLabel(s) == stateName).firstOrNull?['id']?.toString();
    final distRows = selStateId == null ? _districts : _districts.where((d) => '${d['state_id']}' == selStateId).toList();
    final cityRows = selStateId == null ? _cities : _cities.where((c) => '${c['state_id']}' == selStateId).toList();
    return FormPage(
      title: widget.existing == null ? 'New industrial zone' : 'Edit industrial zone',
      onSave: _save,
      children: [
        FormKit.text(zoneName, 'Industrial zone name', required: true),
        _pickName('State', stateName, _states, (v) => setState(() {
              stateName = v;
              districtName = null;
              nearbyCity = null;
            })),
        _pickName('District', districtName, distRows, (v) => setState(() => districtName = v)),
        _pickName('Nearby major city', nearbyCity, cityRows, (v) => setState(() => nearbyCity = v), required: false),
        FormKit.text(distance, 'Distance from major city (km)', keyboard: const TextInputType.numberWithOptions(decimal: true)),
        FormKit.text(industries, 'No. of industries', keyboard: TextInputType.number),
        FormKit.dropdown<String>('Zone grade', grade, const {'A': 'A', 'B': 'B'}, (v) => setState(() => grade = v)),
        FormKit.text(industryTypes, 'Types of industries', lines: 2),
        FormKit.text(machineCats, 'Potential category of machines', lines: 2),
        FormKit.text(remarks, 'Remarks', lines: 2),
      ],
    );
  }
}
