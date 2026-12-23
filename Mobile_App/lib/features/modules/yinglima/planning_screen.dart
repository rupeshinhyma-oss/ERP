import 'package:flutter/material.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../auth/state/session_state.dart';
import '../common/master_kit.dart';

/// Yinglima › Shipment Planning, built for the phone. The web shows each sheet as a wide spreadsheet;
/// here a sheet is a searchable list of item rows, and a row opens as a card of all its columns.
/// Same endpoints (/planning/...) and the same permission split as the web:
///  * planning.view                         – see sheets, rows, history
///  * planning.cell.edit                    – edit any manual cell, set status colours, cell notes
///  * planning.textyn.edit / approvaldate.edit – only the TEST (Y/N) / APPROVAL DATE columns (server-checked)
///  * planning.colorstatusred/green.edit    – only the red / green status colours
///  * planning.column.manage                – columns, rows (rename, delete, fill from item source)
///  * planning.sheet.manage                 – create, rename, duplicate, delete sheets; status tags
/// Column formulas, linked-lookup sources and role locks are set up on the web (desktop work); the
/// phone shows their results and keeps them as they are.

class _Perms {
  _Perms(this.ctx);
  final ErpContext ctx;
  bool _has(String c) => ctx.isSuperAdmin || ctx.can(c);
  bool get cellEdit => _has('planning.cell.edit');
  bool get anyValueEdit => cellEdit || _has('planning.textyn.edit') || _has('planning.approvaldate.edit');
  bool get red => cellEdit || _has('planning.colorstatusred.edit');
  bool get green => cellEdit || _has('planning.colorstatusgreen.edit');
  bool get anyColor => red || green;
  bool get columns => _has('planning.column.manage');
  bool get sheets => _has('planning.sheet.manage');
}

const _builtinColors = {
  'red_requirement': ('Requirement', Color(0xFFDC2626)),
  'blue_ordered': ('Ordered to manufacturer', Color(0xFF2563EB)),
  'green_purchased': ('Purchased', Color(0xFF16A34A)),
};

Color? _hex(String? h) {
  if (h == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(h)) return null;
  return Color(int.parse('FF${h.substring(1)}', radix: 16));
}

// ===================================================================== sheets
class PlanningScreen extends StatefulWidget {
  const PlanningScreen({super.key, required this.ctx});
  final ErpContext ctx;
  @override
  State<PlanningScreen> createState() => _PlanningScreenState();
}

class _PlanningScreenState extends State<PlanningScreen> {
  Key _key = UniqueKey();
  late final _p = _Perms(widget.ctx);

  void _reload() => setState(() => _key = UniqueKey());

  Future<void> _createSheet() async {
    final name = TextEditingController();
    final group = TextEditingController(text: 'Mum');
    final desc = TextEditingController();
    String? org;
    final orgs = widget.ctx.api.get('/masters/company-list', query: {'page_size': 200}).then(rowsOf);
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, set) => FormPage(
          title: 'New planning sheet',
          onSave: () async {
            await widget.ctx.api.post('/planning/sheets', body: {
              'name': name.text.trim(),
              'mum_group_label': group.text.trim().isEmpty ? 'Mum' : group.text.trim(),
              if (org != null) 'organization_id': org,
              if (desc.text.trim().isNotEmpty) 'description': desc.text.trim(),
            });
          },
          children: [
            FormKit.text(name, 'Sheet name', required: true),
            FormKit.text(group, 'Group label', hint: 'Shown on the grouped columns, e.g. Mum'),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: orgs,
              builder: (context, snap) => FormKit.dropdown<String>(
                'Organization',
                org,
                {for (final o in snap.data ?? const <Map<String, dynamic>>[]) '${o['id']}': '${o['name']}'},
                (v) => set(() => org = v),
              ),
            ),
            FormKit.text(desc, 'Description', lines: 2),
          ],
        ),
      ),
    ));
    for (final t in [name, group, desc]) {
      t.dispose();
    }
    if (ok == true) _reload();
  }

  Future<void> _sheetMenu(Map<String, dynamic> s, String action) async {
    final api = widget.ctx.api;
    try {
      switch (action) {
        case 'rename':
          final name = await promptText(context, 'Rename sheet', initial: '${s['name']}');
          if (name == null || name.trim().isEmpty) return;
          await api.patch('/planning/sheets/${s['id']}', body: {'name': name.trim(), if (s['version'] is int) 'version': s['version']});
        case 'group':
          final label = await promptText(context, 'Group label', initial: '${s['mum_group_label'] ?? 'Mum'}');
          if (label == null || label.trim().isEmpty) return;
          await api.patch('/planning/sheets/${s['id']}/group-label', body: {'mum_group_label': label.trim()});
        case 'duplicate':
          final name = await promptText(context, 'Name of the copy', initial: '${s['name']} (copy)');
          if (name == null || name.trim().isEmpty) return;
          await api.post('/planning/sheets/${s['id']}/duplicate', body: {'name': name.trim(), 'mum_group_label': '${s['mum_group_label'] ?? 'Mum'}'});
        case 'history':
          if (!mounted) return;
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _History(ctx: widget.ctx, title: 'History · ${s['name']}', path: '/planning/sheets/${s['id']}/history')));
          return;
        case 'delete':
          final sure = await confirmDanger(context, 'Delete "${s['name']}"?', 'The sheet, its columns, rows and values are deleted for everyone.');
          if (!sure) return;
          await api.delete('/planning/sheets/${s['id']}');
      }
      if (mounted) showSnack(context, 'Done.');
      _reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Shipment Planning')),
        floatingActionButton: _p.sheets ? FloatingActionButton.extended(onPressed: _createSheet, icon: const Icon(Icons.add), label: const Text('Sheet')) : null,
        body: DetailLoader<List<Map<String, dynamic>>>(
          key: _key,
          load: () async => rowsOf(await widget.ctx.api.get('/planning/sheets'))..sort((a, b) => ((a['position'] ?? 0) as num).compareTo((b['position'] ?? 0) as num)),
          builder: (context, sheets, _) => sheets.isEmpty
              ? ListView(children: const [EmptyState(icon: Icons.table_chart_outlined, title: noDataText, message: 'No planning sheets yet')])
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                  itemCount: sheets.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final s = sheets[i];
                    return Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const Icon(Icons.table_chart_outlined, color: AppColors.primary),
                        title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text([s['description'], 'Group: ${s['mum_group_label'] ?? 'Mum'}', if (s['buyer_branch_name'] != null) s['buyer_branch_name']]
                            .where((e) => e != null && '$e'.isNotEmpty)
                            .join('  ·  ')),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _SheetScreen(ctx: widget.ctx, sheet: s))),
                        trailing: PopupMenuButton<String>(
                          onSelected: (a) => _sheetMenu(s, a),
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'history', child: Text('History')),
                            if (_p.sheets) ...const [
                              PopupMenuItem(value: 'rename', child: Text('Rename')),
                              PopupMenuItem(value: 'group', child: Text('Group label')),
                              PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                              PopupMenuItem(value: 'delete', child: Text('Delete')),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      );
}

// ======================================================================= grid
class _SheetScreen extends StatefulWidget {
  const _SheetScreen({required this.ctx, required this.sheet});
  final ErpContext ctx;
  final Map<String, dynamic> sheet;
  @override
  State<_SheetScreen> createState() => _SheetScreenState();
}

class _SheetScreenState extends State<_SheetScreen> {
  static const _pageSize = 50;
  late final _p = _Perms(widget.ctx);
  List<Map<String, dynamic>> _columns = [];
  final List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _tags = [];
  int _total = 0;
  bool _loading = true;
  bool _more = false;
  String? _error;
  String _search = '';
  String? _org;
  final _searchCtl = TextEditingController();

  String get _sid => '${widget.sheet['id']}';

  @override
  void initState() {
    super.initState();
    _load(reset: true);
    widget.ctx.api.get('/planning/status-tags').then((d) {
      if (mounted) setState(() => _tags = rowsOf(d));
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _more = true;
      }
    });
    try {
      final d = await widget.ctx.api.get('/planning/sheets/$_sid/grid', query: {
        'offset': reset ? 0 : _rows.length,
        'limit': _pageSize,
        if (_search.isNotEmpty) 'search': _search,
        if (_org != null) 'organization_id': _org,
      });
      final grid = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
      setState(() {
        _columns = rowsOf(grid['columns'])..sort((a, b) => ((a['position'] ?? 0) as num).compareTo((b['position'] ?? 0) as num));
        if (reset) _rows.clear();
        _rows.addAll(rowsOf(grid['rows']));
        _total = (grid['total_rows'] as num?)?.toInt() ?? _rows.length;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _more = false;
        });
      }
    }
  }

  Future<void> _autoPopulate() async {
    try {
      final d = await widget.ctx.api.post('/planning/sheets/$_sid/item-source/auto-populate', body: {if (_org != null) 'organization_id': _org});
      if (mounted) {
        final added = d is Map ? (d['added'] ?? d['created'] ?? d['rows_added'] ?? d['count']) : null;
        showSnack(context, added == null ? 'Rows refreshed from the item source.' : '$added row(s) added.');
      }
      _load(reset: true);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  Future<void> _menu(String a) async {
    switch (a) {
      case 'columns':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ColumnsScreen(ctx: widget.ctx, sheetId: _sid, columns: _columns)));
        _load(reset: true);
      case 'populate':
        await _autoPopulate();
      case 'history':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _History(ctx: widget.ctx, title: 'History · ${widget.sheet['name']}', path: '/planning/sheets/$_sid/history')));
      case 'org':
        final orgs = rowsOf(await widget.ctx.api.get('/masters/company-list', query: {'page_size': 200}));
        if (!mounted) return;
        final picked = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: ListView(shrinkWrap: true, children: [
              ListTile(title: const Text('All organizations'), onTap: () => Navigator.pop(c, '')),
              for (final o in orgs) ListTile(title: Text('${o['name']}'), selected: '${o['id']}' == _org, onTap: () => Navigator.pop(c, '${o['id']}')),
            ]),
          ),
        );
        if (picked != null) {
          _org = picked.isEmpty ? null : picked;
          _load(reset: true);
        }
    }
  }

  /// First filled, visible values of a row for the list card.
  List<(String, String, Color?)> _preview(Map<String, dynamic> row) {
    final cells = {for (final c in rowsOf(row['cells'])) '${c['column_id']}': c};
    final out = <(String, String, Color?)>[];
    for (final col in _columns) {
      final c = cells['${col['id']}'];
      final v = '${c?['display_value'] ?? c?['value'] ?? ''}'.trim();
      if (v.isEmpty) continue;
      out.add(('${col['name']}', v, _statusColor(c)));
      if (out.length == 4) break;
    }
    return out;
  }

  Color? _statusColor(Map<String, dynamic>? cell) {
    final s = cell?['status_color'];
    if (s == null) return null;
    if (s == 'custom') return _hex('${_tags.where((t) => '${t['id']}' == '${cell?['custom_status_tag_id']}').firstOrNull?['hex_color']}');
    return _builtinColors['$s']?.$2;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${widget.sheet['name']}'), actions: [
          IconButton(tooltip: 'Organization', icon: Icon(Icons.apartment_outlined, color: _org == null ? null : AppColors.primary), onPressed: () => _menu('org')),
          PopupMenuButton<String>(
            onSelected: _menu,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'history', child: Text('Sheet history')),
              if (_p.columns) const PopupMenuItem(value: 'populate', child: Text('Add rows from item source')),
              if (_p.columns) const PopupMenuItem(value: 'columns', child: Text('Columns')),
            ],
          ),
        ]),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _searchCtl,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search items…',
                isDense: true,
                suffixIcon: _search.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtl.clear();
                          _search = '';
                          _load(reset: true);
                        },
                      ),
              ),
              onSubmitted: (v) {
                _search = v.trim();
                _load(reset: true);
              },
            ),
          ),
          if (!_loading && _error == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Align(alignment: Alignment.centerLeft, child: Text('$_total item(s) · ${_columns.length} columns', style: const TextStyle(color: AppColors.slate500, fontSize: 12.5))),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? EmptyState(icon: Icons.error_outline, title: 'Could not load', message: _error, action: OutlinedButton(onPressed: () => _load(reset: true), child: const Text('Try again')))
                    : RefreshIndicator(
                        onRefresh: () => _load(reset: true),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.extentAfter < 400 && !_more && _rows.length < _total) _load();
                            return false;
                          },
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                            itemCount: _rows.length + (_rows.length < _total || _rows.isEmpty ? 1 : 0),
                            itemBuilder: (context, i) {
                              if (i >= _rows.length) {
                                return _rows.isEmpty
                                    ? EmptyState(icon: Icons.inventory_2_outlined, title: noDataText, message: _p.columns ? 'Use "Add rows from item source" in the menu.' : 'No items in this sheet')
                                    : const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
                              }
                              final row = _rows[i];
                              final preview = _preview(row);
                              return RecordCard(
                                title: '${row['label'] ?? ''}',
                                lines: [
                                  if ((row['description'] ?? '').toString().isNotEmpty) Text('${row['description']}', style: const TextStyle(fontSize: 12.5, color: AppColors.slate500)),
                                  Wrap(spacing: 6, runSpacing: 4, children: [
                                    for (final p in preview)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: (p.$3 ?? AppColors.slate500).withValues(alpha: 0.10),
                                          borderRadius: BorderRadius.circular(8),
                                          border: p.$3 == null ? null : Border.all(color: p.$3!),
                                        ),
                                        child: Text('${p.$1}: ${p.$2}', style: const TextStyle(fontSize: 12)),
                                      ),
                                  ]),
                                ],
                                onTap: () async {
                                  final changed = await Navigator.of(context).push<String>(MaterialPageRoute(
                                    builder: (_) => _RowScreen(ctx: widget.ctx, sheetId: _sid, columns: _columns, row: row, tags: _tags),
                                  ));
                                  if (changed == 'deleted') {
                                    setState(() {
                                      _rows.removeAt(i);
                                      _total = (_total - 1).clamp(0, 1 << 31);
                                    });
                                  } else if (mounted) {
                                    setState(() {});
                                  }
                                },
                              );
                            },
                          ),
                        ),
                      ),
          ),
        ]),
      );
}

// ======================================================================== row
class _RowScreen extends StatefulWidget {
  const _RowScreen({required this.ctx, required this.sheetId, required this.columns, required this.row, required this.tags});
  final ErpContext ctx;
  final String sheetId;
  final List<Map<String, dynamic>> columns;
  final Map<String, dynamic> row; // updated in place so the grid shows edits on return
  final List<Map<String, dynamic>> tags;
  @override
  State<_RowScreen> createState() => _RowScreenState();
}

class _RowScreenState extends State<_RowScreen> {
  late final _p = _Perms(widget.ctx);
  String? _busyColumn;

  Map<String, dynamic> get row => widget.row;
  String get _base => '/planning/sheets/${widget.sheetId}/rows/${row['id']}';

  Map<String, dynamic> _cell(String columnId) {
    final List cells = (row['cells'] as List?) ?? (row['cells'] = <dynamic>[]);
    for (final c in cells) {
      if (c is Map<String, dynamic> && '${c['column_id']}' == columnId) return c;
    }
    final fresh = <String, dynamic>{'id': null, 'row_id': row['id'], 'column_id': columnId};
    cells.add(fresh);
    return fresh;
  }

  void _applyDerived(dynamic derived) {
    if (derived is! Map) return;
    derived.forEach((k, v) {
      if ('$k'.startsWith('__')) return;
      final c = _cell('$k');
      if (v is Map) {
        c['display_value'] = v['display_value'] ?? v['value'];
      } else {
        c['display_value'] = v;
      }
    });
  }

  bool _editable(Map<String, dynamic> col) => _p.anyValueEdit && col['source_type'] == 'manual' && col['is_locked'] != true;

  Future<void> _editValue(Map<String, dynamic> col) async {
    final cell = _cell('${col['id']}');
    final current = '${cell['value'] ?? ''}';
    String? next;
    switch (col['data_type']) {
      case 'boolean_yn':
        next = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(title: const Text('Y'), selected: current == 'Y', onTap: () => Navigator.pop(c, 'Y')),
              ListTile(title: const Text('N'), selected: current == 'N', onTap: () => Navigator.pop(c, 'N')),
              ListTile(title: const Text('Clear'), onTap: () => Navigator.pop(c, '')),
            ]),
          ),
        );
      case 'date':
        DateTime? initial;
        final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(current);
        if (m != null) initial = DateTime.tryParse('${m[3]}-${m[2]}-${m[1]}');
        initial ??= DateTime.tryParse(current);
        final picked = await showDatePicker(context: context, initialDate: initial ?? DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
        if (picked != null) {
          String two(int n) => n.toString().padLeft(2, '0');
          next = '${two(picked.day)}/${two(picked.month)}/${picked.year}'; // DD/MM/YYYY like the web date cell
        }
      default:
        next = await promptText(context, '${col['name']}', initial: current, number: col['data_type'] == 'number', allowEmpty: true);
    }
    if (next == null || next == current) return;
    await _run('${col['id']}', () async {
      final d = await widget.ctx.api.put('$_base/columns/${col['id']}/value', body: {'value': next!.isEmpty ? null : next});
      if (d is Map && d['cell'] is Map) cell.addAll(Map<String, dynamic>.from(d['cell'] as Map));
      if (d is Map) _applyDerived(d['derived_values']);
    });
  }

  Future<void> _editStatus(Map<String, dynamic> col) async {
    final cell = _cell('${col['id']}');
    final picked = await showModalBottomSheet<(String?, String?)>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(leading: const Icon(Icons.block), title: const Text('No status'), onTap: () => Navigator.pop(c, (null, null))),
          for (final e in _builtinColors.entries)
            if ((e.key == 'red_requirement' && _p.red) || (e.key == 'green_purchased' && _p.green) || (e.key == 'blue_ordered' && _p.cellEdit))
              ListTile(leading: CircleAvatar(radius: 9, backgroundColor: e.value.$2), title: Text(e.value.$1), onTap: () => Navigator.pop(c, (e.key, null))),
          if (_p.cellEdit)
            for (final t in widget.tags)
              ListTile(leading: CircleAvatar(radius: 9, backgroundColor: _hex('${t['hex_color']}') ?? Colors.grey), title: Text('${t['label']}'), onTap: () => Navigator.pop(c, ('custom', '${t['id']}'))),
        ]),
      ),
    );
    if (picked == null) return;
    await _run('${col['id']}', () async {
      final d = await widget.ctx.api.put('$_base/columns/${col['id']}/status', body: {'status_color': picked.$1, 'custom_status_tag_id': picked.$2});
      final updated = d is Map && d['cell'] is Map ? d['cell'] : d;
      if (updated is Map && updated.containsKey('status_color')) {
        cell.addAll(Map<String, dynamic>.from(updated));
      } else {
        cell['status_color'] = picked.$1;
        cell['custom_status_tag_id'] = picked.$2;
      }
    });
  }

  Future<void> _editNote(Map<String, dynamic> col) async {
    final cell = _cell('${col['id']}');
    final text = await promptText(context, 'Note · ${col['name']}', initial: '${cell['description'] ?? ''}', lines: 4, allowEmpty: true);
    if (text == null) return;
    await _run('${col['id']}', () async {
      await widget.ctx.api.put('$_base/columns/${col['id']}/description', body: {'description': text.trim().isEmpty ? null : text.trim()});
      cell['description'] = text.trim().isEmpty ? null : text.trim();
    });
  }

  Future<void> _run(String columnId, Future<void> Function() fn) async {
    setState(() => _busyColumn = columnId);
    try {
      await fn();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyColumn = null);
    }
  }

  Future<void> _rowMenu(String a) async {
    try {
      switch (a) {
        case 'rename':
          final label = await promptText(context, 'Item name', initial: '${row['label']}');
          if (label == null || label.trim().isEmpty) return;
          await widget.ctx.api.patch(_base, body: {'label': label.trim()});
          setState(() => row['label'] = label.trim());
        case 'note':
          final text = await promptText(context, 'Item note', initial: '${row['description'] ?? ''}', lines: 4, allowEmpty: true);
          if (text == null) return;
          await widget.ctx.api.put('$_base/description', body: {'description': text.trim().isEmpty ? null : text.trim()});
          setState(() => row['description'] = text.trim().isEmpty ? null : text.trim());
        case 'history':
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _History(ctx: widget.ctx, title: 'History · ${row['label']}', path: '$_base/history')));
        case 'delete':
          final sure = await confirmDanger(context, 'Delete "${row['label']}"?', 'This row and all its values are removed from the sheet.');
          if (!sure) return;
          await widget.ctx.api.delete(_base);
          if (mounted) Navigator.of(context).pop('deleted');
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cells = {for (final c in rowsOf(row['cells'])) '${c['column_id']}': c};
    return Scaffold(
      appBar: AppBar(title: Text('${row['label'] ?? ''}', overflow: TextOverflow.ellipsis), actions: [
        PopupMenuButton<String>(
          onSelected: _rowMenu,
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'history', child: Text('History')),
            if (_p.cellEdit) const PopupMenuItem(value: 'note', child: Text('Item note')),
            if (_p.columns) const PopupMenuItem(value: 'rename', child: Text('Rename')),
            if (_p.columns) const PopupMenuItem(value: 'delete', child: Text('Delete row')),
          ],
        ),
      ]),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        itemCount: widget.columns.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (context, i) {
          if (i == 0) {
            return (row['description'] ?? '').toString().isEmpty
                ? const SizedBox.shrink()
                : InfoBanner(icon: Icons.sticky_note_2_outlined, text: '${row['description']}');
          }
          final col = widget.columns[i - 1];
          final cell = cells['${col['id']}'];
          final value = '${cell?['display_value'] ?? cell?['value'] ?? ''}';
          final status = cell?['status_color'];
          final color = status == null
              ? null
              : status == 'custom'
                  ? _hex('${widget.tags.where((t) => '${t['id']}' == '${cell?['custom_status_tag_id']}').firstOrNull?['hex_color']}')
                  : _builtinColors['$status']?.$2;
          final editable = _editable(col);
          final canColor = col['enable_status_color'] == true && _p.anyColor;
          return Card(
            margin: EdgeInsets.zero,
            shape: color == null ? null : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: color, width: 1.5)),
            child: ListTile(
              dense: true,
              title: Row(children: [
                Expanded(child: Text('${col['name']}', style: const TextStyle(fontSize: 12.5, color: AppColors.slate500))),
                if (col['source_type'] != 'manual') Text(Fmt.label('${col['source_type']}'), style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
                if (col['is_locked'] == true) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.lock_outline, size: 14, color: AppColors.slate500)),
              ]),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value.isEmpty ? '—' : value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.slate900)),
                if (cell?['is_auto_approval_date'] == true) const Text('Automatic approval date', style: TextStyle(fontSize: 11)),
                if ((cell?['description'] ?? '').toString().isNotEmpty) Text('${cell!['description']}', style: const TextStyle(fontSize: 12)),
              ]),
              trailing: _busyColumn == '${col['id']}'
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : (canColor || _p.cellEdit || editable)
                      ? PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (a) {
                            if (a == 'value') _editValue(col);
                            if (a == 'status') _editStatus(col);
                            if (a == 'note') _editNote(col);
                          },
                          itemBuilder: (_) => [
                            if (editable) const PopupMenuItem(value: 'value', child: Text('Edit value')),
                            if (canColor) const PopupMenuItem(value: 'status', child: Text('Status colour')),
                            if (_p.cellEdit && col['enable_description'] == true) const PopupMenuItem(value: 'note', child: Text('Note')),
                          ],
                        )
                      : null,
              onTap: editable ? () => _editValue(col) : (canColor ? () => _editStatus(col) : null),
            ),
          );
        },
      ),
    );
  }
}

// ==================================================================== columns
class _ColumnsScreen extends StatefulWidget {
  const _ColumnsScreen({required this.ctx, required this.sheetId, required this.columns});
  final ErpContext ctx;
  final String sheetId;
  final List<Map<String, dynamic>> columns;
  @override
  State<_ColumnsScreen> createState() => _ColumnsScreenState();
}

class _ColumnsScreenState extends State<_ColumnsScreen> {
  late List<Map<String, dynamic>> _cols = [...widget.columns];
  bool _busy = false;
  String get _base => '/planning/sheets/${widget.sheetId}/columns';

  Future<void> _refresh() async {
    final d = await widget.ctx.api.get('/planning/sheets/${widget.sheetId}/grid', query: {'offset': 0, 'limit': 1});
    if (d is Map && mounted) {
      setState(() => _cols = rowsOf(d['columns'])..sort((a, b) => ((a['position'] ?? 0) as num).compareTo((b['position'] ?? 0) as num)));
    }
  }

  Future<void> _do(Future<void> Function() fn) async {
    setState(() => _busy = true);
    try {
      await fn();
      await _refresh();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final name = TextEditingController();
    String type = 'text';
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => StatefulBuilder(
        builder: (c, set) => FormPage(
          title: 'New column',
          onSave: () async {
            await widget.ctx.api.post(_base, body: {'name': name.text.trim(), 'data_type': type});
          },
          children: [
            FormKit.text(name, 'Column name', required: true),
            FormKit.dropdown<String>('Type', type, const {'text': 'Text', 'number': 'Number', 'date': 'Date', 'boolean_yn': 'Yes / No'}, (v) => set(() => type = v ?? 'text')),
          ],
        ),
      ),
    ));
    name.dispose();
    if (ok == true) await _refresh();
  }

  Future<void> _menu(Map<String, dynamic> col, int index, String a) async {
    switch (a) {
      case 'rename':
        final name = await promptText(context, 'Rename column', initial: '${col['name']}');
        if (name == null || name.trim().isEmpty) return;
        await _do(() => widget.ctx.api.patch('$_base/${col['id']}', body: {'name': name.trim()}));
      case 'up':
      case 'down':
        final target = _cols[index + (a == 'up' ? -1 : 1)];
        await _do(() => widget.ctx.api.post('$_base/${col['id']}/move', body: {'position': target['position']}));
      case 'color':
        await _do(() => widget.ctx.api.put('$_base/${col['id']}/status-color-enabled', body: {'enable_status_color': col['enable_status_color'] != true}));
      case 'description':
        final text = await promptText(context, 'Column description', initial: '${col['description'] ?? ''}', lines: 3, allowEmpty: true);
        if (text == null) return;
        await _do(() => widget.ctx.api.put('$_base/${col['id']}/description', body: {'description': text.trim().isEmpty ? null : text.trim()}));
      case 'history':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _History(ctx: widget.ctx, title: 'History · ${col['name']}', path: '$_base/${col['id']}/history')));
      case 'delete':
        final sure = await confirmDanger(context, 'Delete column "${col['name']}"?', 'Its values in every row are deleted too.');
        if (sure) await _do(() => widget.ctx.api.delete('$_base/${col['id']}'));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Columns'), bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator()) : null),
        floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Column')),
        body: ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          itemCount: _cols.length + 1,
          separatorBuilder: (_, __) => const SizedBox(height: 6),
          itemBuilder: (context, i) {
            if (i == 0) {
              return const InfoBanner(icon: Icons.info_outline, text: 'Formulas, linked data sources and column locks are set up on the web and kept as they are.');
            }
            final index = i - 1;
            final col = _cols[index];
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                title: Text('${col['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text([
                  Fmt.label('${col['data_type']}'),
                  Fmt.label('${col['source_type']}'),
                  if (col['is_locked'] == true) 'Locked',
                  if (col['enable_status_color'] == true) 'Status colours on',
                ].join('  ·  ')),
                trailing: PopupMenuButton<String>(
                  onSelected: (a) => _menu(col, index, a),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                    if (index > 0) const PopupMenuItem(value: 'up', child: Text('Move up')),
                    if (index < _cols.length - 1) const PopupMenuItem(value: 'down', child: Text('Move down')),
                    PopupMenuItem(value: 'color', child: Text(col['enable_status_color'] == true ? 'Turn status colours off' : 'Turn status colours on')),
                    const PopupMenuItem(value: 'description', child: Text('Description')),
                    const PopupMenuItem(value: 'history', child: Text('History')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ),
            );
          },
        ),
      );
}

// ==================================================================== history
class _History extends StatelessWidget {
  const _History({required this.ctx, required this.title, required this.path});
  final ErpContext ctx;
  final String title;
  final String path;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<List<Map<String, dynamic>>>(
          load: () async => rowsOf(await ctx.api.get(path, query: {'limit': 200})),
          builder: (context, list, _) => list.isEmpty
              ? ListView(children: const [EmptyState(icon: Icons.history, title: noDataText, message: 'No changes yet')])
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final h = list[i];
                    final change = [
                      if ((h['old_value'] ?? '').toString().isNotEmpty) '${h['old_value']}',
                      if ((h['new_value'] ?? '').toString().isNotEmpty) '${h['new_value']}',
                    ].join('  →  ');
                    return ListTile(
                      dense: true,
                      title: Text(Fmt.label('${h['action'] ?? ''}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text([
                        if (change.isNotEmpty) change,
                        if ((h['description'] ?? '').toString().isNotEmpty) '${h['description']}',
                        '${h['changed_by_username_snapshot'] ?? ''} · ${Fmt.dateTime(h['created_at'])}',
                      ].join('\n')),
                    );
                  },
                ),
        ),
      );
}

// ===================================================================== helpers
/// A one-field dialog. Returns null when cancelled.
Future<String?> promptText(BuildContext context, String title,
    {String initial = '', bool number = false, int lines = 1, bool allowEmpty = false}) async {
  final ctl = TextEditingController(text: initial);
  final out = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 2,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true, signed: true) : (lines > 1 ? TextInputType.multiline : TextInputType.text),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final v = ctl.text.trim();
            if (!allowEmpty && v.isEmpty) return;
            if (number && v.isNotEmpty && double.tryParse(v.replaceAll(',', '')) == null) return;
            Navigator.pop(c, v);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
  ctl.dispose();
  return out;
}

Future<bool> confirmDanger(BuildContext context, String title, String message) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    ) ==
    true;
