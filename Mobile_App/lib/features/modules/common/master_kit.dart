import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/form_kit.dart';
import '../../../core/widgets/module_widgets.dart';
import '../../../core/widgets/paged_list.dart';
import '../../../core/widgets/simple_list.dart';
import '../../auth/state/session_state.dart';

/// Master-data engine: one list / detail / create-edit / activate / delete flow that every simple
/// master (cities, brands, taxes, banks, leave types, positions…) is configured into. Fields, required
/// flags and length limits follow the backend's own create schemas, and every action is gated by the
/// same permission codes the routes enforce, so the phone never offers what the server would refuse.

enum MF {
  text,
  multiline,
  number,
  integer,
  boolean,
  select,
  multiSelect,
  lookup,
  multiLookup,
  email,
  phone,
  color,

  /// "Use my current location" button that fills the `latitude` / `longitude` fields (not sent itself).
  geo,
}

/// Where a dropdown's choices come from (GET [path]; list or {items|records|results}).
class LookupSource {
  const LookupSource(this.path, {this.labelKeys = const ['name'], this.valueKey = 'id', this.query = const {}, this.dependsOn});
  final String path;
  final List<String> labelKeys;
  final String valueKey;
  final Map<String, dynamic> query;

  /// Key of another form field this list is filtered by (e.g. states by `country_id`); sent as a
  /// query parameter and also applied on the phone when the items carry that key.
  final String? dependsOn;
}

class MasterField {
  const MasterField(
    this.key,
    this.label, {
    this.type = MF.text,
    this.required = false,
    this.max,
    this.options,
    this.lookup,
    this.inList = false,
    this.defaultValue,
    this.help,
    this.createOnly = false,
    this.readOnly = false,
  });

  final String key;
  final String label;
  final MF type;
  final bool required;

  /// Maximum length (from the backend schema).
  final int? max;

  /// Fixed choices for [MF.select]: value -> label.
  final Map<String, String>? options;
  final LookupSource? lookup;

  /// Shown on the list card.
  final bool inList;
  final dynamic defaultValue;
  final String? help;

  /// Sent only when creating (e.g. a code that cannot change afterwards).
  final bool createOnly;
  final bool readOnly;
}

/// Shortcut for the usual `status: active | inactive` field of a master's create schema.
MasterField statusField({bool upper = false}) => MasterField('status', 'Status',
    type: MF.select,
    options: upper ? const {'ACTIVE': 'Active', 'INACTIVE': 'Inactive'} : const {'active': 'Active', 'inactive': 'Inactive'},
    defaultValue: upper ? 'ACTIVE' : 'active');

/// The permission codes a master's routes require.
class MasterPerms {
  const MasterPerms({this.create = const [], this.update = const [], this.delete = const [], this.toggle = const [], this.fixed});

  /// Decided by the screen itself (rules that combine several codes, like HRMS Setup).
  const MasterPerms.fixed(bool allowed) : this(fixed: allowed);

  final bool? fixed;

  bool allows(ErpContext ctx, List<String> codes) => fixed ?? (codes.isEmpty ? ctx.isSuperAdmin : (ctx.isSuperAdmin || ctx.canAny(codes)));

  /// `<base>.create|update|delete` plus `<base>.manage` (and the status-edit codes for activation).
  factory MasterPerms.of(String base) => MasterPerms(
        create: ['$base.create', '$base.manage'],
        update: ['$base.update', '$base.manage'],
        delete: ['$base.delete', '$base.manage'],
        toggle: ['$base.update', '$base.manage', '$base.bulk_action', '$base.status_edit'],
      );

  /// One code for everything (e.g. `crm.pipelines.manage`).
  factory MasterPerms.single(String code) => MasterPerms(create: [code], update: [code], delete: [code], toggle: [code]);

  final List<String> create;
  final List<String> update;
  final List<String> delete;
  final List<String> toggle;
}

enum StatusStyle {
  /// No activation control.
  none,

  /// POST {item}/activate | {item}/deactivate.
  activateRoute,

  /// PATCH {item}/status {is_active}.
  statusPatch,

  /// POST {item}/toggle-active.
  toggleRoute,

  /// {updateMethod} {item} {status: active | inactive} (masters without activate routes).
  statusField,
}

/// An extra button on the detail page (e.g. "Stages", "Permissions").
class MasterAction {
  const MasterAction(this.label, this.icon, this.open, {this.visible});
  final String label;
  final IconData icon;
  final Future<void> Function(BuildContext context, ErpContext ctx, Map<String, dynamic> row) open;
  final bool Function(ErpContext ctx, Map<String, dynamic> row)? visible;
}

class MasterConfig {
  const MasterConfig({
    required this.title,
    required this.path,
    required this.fields,
    this.titleKeys = const ['name'],
    this.perms = const MasterPerms(),
    this.updateMethod = 'PATCH',
    this.allowDelete = true,
    this.status = StatusStyle.activateRoute,
    this.paged = true,
    this.listQuery = const {},
    this.itemPathOf,
    this.loadDetail = true,
    this.actions = const [],
    this.icon = Icons.dataset_outlined,
    this.singular,
    this.prepare,
    this.listPath,
    this.canDeleteRow,
    this.canCreate,
    this.allowCreate = true,
    this.formBuilder,
    this.filterFields,
  });

  final String title;

  /// Collection path: GET list, POST create; `{path}/{id}` for detail / update / delete.
  final String path;
  final String? listPath;
  final List<MasterField> fields;
  final List<String> titleKeys;
  final MasterPerms perms;
  final String updateMethod;
  final bool allowDelete;
  final StatusStyle status;

  /// The list endpoint pages and searches on the server (page, page_size, search); otherwise the
  /// whole list is loaded once and searched on the phone.
  final bool paged;
  final Map<String, dynamic> listQuery;
  final String Function(Map<String, dynamic> row)? itemPathOf;
  final bool loadDetail;
  final List<MasterAction> actions;
  final IconData icon;
  final String? singular;

  /// Extra create rule beyond permissions (e.g. active CRM salespeople may add pipelines).
  final bool Function(ErpContext ctx)? canCreate;

  /// A dedicated create / edit screen (pops `true` when saved) instead of the generic form.
  final Widget Function(ErpContext ctx, Map<String, dynamic>? existing)? formBuilder;

  /// False for lists of existing records that are only edited (e.g. per-employee settings).
  final bool allowCreate;

  /// Per-record delete rule (e.g. built-in system roles cannot be deleted).
  final bool Function(Map<String, dynamic> row)? canDeleteRow;

  /// Last chance to adjust the request body (create: existing == null).
  final Map<String, dynamic> Function(Map<String, dynamic> body, Map<String, dynamic>? existing)? prepare;

  /// Optional extra server/list filter fields for [MasterListScreen].
  final Future<List<FilterField>> Function(ErpContext ctx)? filterFields;

  String itemPath(Map<String, dynamic> row) => itemPathOf?.call(row) ?? '$path/${row['id']}';
  String get one => singular ?? (title.endsWith('ies') ? '${title.substring(0, title.length - 3)}y' : (title.endsWith('s') ? title.substring(0, title.length - 1) : title));
}

/// Active / inactive from either `is_active` or `status`.
bool? isActiveRow(Map<String, dynamic> r) {
  final a = r['is_active'];
  if (a is bool) return a;
  final s = r['status'];
  if (s == null) return null;
  final v = '$s'.toLowerCase();
  if (v == 'active') return true;
  if (v == 'inactive' || v == 'archived') return false;
  return null;
}

String rowTitle(Map<String, dynamic> r, List<String> keys) => pick(r, [...keys, 'name', 'label', 'title', 'code'], '-');

List<Map<String, dynamic>> rowsOf(dynamic d) {
  final list = d is List ? d : (d is Map ? (d['items'] ?? d['records'] ?? d['results'] ?? d['rows'] ?? d['data'] ?? const []) : const []);
  return (list is List ? list : const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

/// Choices for a lookup field (cached per screen).
class LookupCache {
  LookupCache(this.ctx);
  final ErpContext ctx;
  final Map<String, List<Map<String, dynamic>>> _cache = {};

  Future<List<Map<String, dynamic>>> load(LookupSource s, {dynamic parent}) async {
    final key = '${s.path}|${s.query}|${s.dependsOn}=$parent';
    final hit = _cache[key];
    if (hit != null) return hit;
    final d = await ctx.api.get(s.path, query: {
      'page_size': 500,
      'limit': 500,
      ...s.query,
      if (s.dependsOn != null && parent != null) s.dependsOn!: parent,
    });
    var rows = rowsOf(d);
    if (s.dependsOn != null && parent != null) {
      rows = rows.where((r) => !r.containsKey(s.dependsOn) || '${r[s.dependsOn]}' == '$parent').toList();
    }
    return _cache[key] = rows;
  }

  static String labelOf(Map<String, dynamic> r, LookupSource s) => pick(r, s.labelKeys, '${r[s.valueKey] ?? ''}');
}

/// How a stored value reads on the detail page.
String displayValue(Map<String, dynamic> row, MasterField f) {
  final v = row[f.key];
  if (f.type == MF.lookup || f.type == MF.multiLookup || f.key.endsWith('_id')) {
    final base = f.key.endsWith('_ids') ? f.key.substring(0, f.key.length - 4) : (f.key.endsWith('_id') ? f.key.substring(0, f.key.length - 3) : f.key);
    for (final k in ['${base}_name', '${base}_names', base, '${base}s']) {
      final x = row[k];
      if (x is Map) return pick(Map<String, dynamic>.from(x), const ['name', 'label', 'title', 'code']);
      if (x is List && x.isNotEmpty) return x.map((e) => e is Map ? pick(Map<String, dynamic>.from(e), const ['name', 'label']) : '$e').join(', ');
      if (x != null && x is! List && '$x'.isNotEmpty && k != f.key) return '$x';
    }
  }
  if (v == null) return '';
  if (v is bool) return v ? 'Yes' : 'No';
  if (v is List) return v.join(', ');
  if (f.type == MF.select && f.options != null) return f.options!['$v'] ?? Fmt.label('$v');
  return '$v';
}

// ============================================================================ list
class MasterListScreen extends StatefulWidget {
  const MasterListScreen({super.key, required this.ctx, required this.config});
  final ErpContext ctx;
  final MasterConfig config;
  @override
  State<MasterListScreen> createState() => _MasterListScreenState();
}

class _MasterListScreenState extends State<MasterListScreen> {
  int _tick = 0;
  String _status = '';
  Map<String, String> _extraFilters = {};
  List<FilterField> _filterFields = const [];
  List<Map<String, dynamic>>? _all;

  MasterConfig get c => widget.config;

  @override
  void initState() {
    super.initState();
    c.filterFields?.call(widget.ctx).then((fields) {
      if (mounted && fields.isNotEmpty) setState(() => _filterFields = fields);
    });
  }

  Future<void> _create() async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => c.formBuilder?.call(widget.ctx, null) ?? MasterFormScreen(ctx: widget.ctx, config: c)));
    if (ok == true && mounted) {
      setState(() {
        _all = null;
        _tick++;
      });
    }
  }

  Future<PageResult<Map<String, dynamic>>> _load(int page, String search) async {
    const size = 30;
    if (c.paged) {
      final body = await widget.ctx.api.getEnvelope(c.listPath ?? c.path, query: {
        ...c.listQuery,
        ..._extraFilters,
        'search': search,
        'page': page,
        'page_size': size,
        'skip': (page - 1) * size,
        'limit': size,
        if (_status.isNotEmpty) 'status': _status,
      });
      var result = pageFromEnvelope(body, page: page, size: size);
      if (_status.isNotEmpty) {
        final want = _status == 'active';
        result = pageOf(result.items.where((r) => isActiveRow(r) == null || isActiveRow(r) == want).toList(),
            page: page, pageSize: size, total: result.totalRecords);
      }
      return result;
    }
    _all ??= rowsOf(await widget.ctx.api.get(c.listPath ?? c.path, query: c.listQuery));
    final q = search.toLowerCase();
    final rows = _all!.where((r) {
      if (_status.isNotEmpty && isActiveRow(r) != null && isActiveRow(r) != (_status == 'active')) return false;
      if (q.isEmpty) return true;
      return r.values.any((v) => v != null && v is! Map && v is! List && '$v'.toLowerCase().contains(q));
    }).toList();
    return pageOf(rows, page: 1, pageSize: rows.length + 1, total: rows.length);
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = c.allowCreate && (c.perms.allows(widget.ctx, c.perms.create) || (c.canCreate?.call(widget.ctx) ?? false));
    final listFields = c.fields.where((f) => f.inList).toList();
    return Scaffold(
      appBar: AppBar(title: Text(c.title), actions: [
        if (_filterFields.isNotEmpty)
          FilterButton(
            count: _extraFilters.length,
            onPressed: () async {
              final next = await showFilterSheet(context, current: _extraFilters, fields: _filterFields);
              if (next != null) {
                setState(() {
                  _extraFilters = next;
                  _all = null;
                  _tick++;
                });
              }
            },
          ),
        PopupMenuButton<String>(
          tooltip: 'Status',
          icon: Icon(Icons.filter_list, color: _status.isEmpty ? null : AppColors.primary),
          onSelected: (v) => setState(() {
            _status = v;
            _tick++;
          }),
          itemBuilder: (_) => const [
            PopupMenuItem(value: '', child: Text('All')),
            PopupMenuItem(value: 'active', child: Text('Active')),
            PopupMenuItem(value: 'inactive', child: Text('Inactive')),
          ],
        ),
      ]),
      floatingActionButton: canCreate ? FloatingActionButton.extended(onPressed: _create, icon: const Icon(Icons.add), label: Text('New ${c.one.toLowerCase()}')) : null,
      body: PagedList<Map<String, dynamic>>(
        filterKey: '$_tick|$_status|$_extraFilters',
        searchHint: 'Search ${c.title.toLowerCase()}…',
        emptyTitle: 'No ${c.title.toLowerCase()} yet',
        loader: (page, search, cancel) => _load(page, search),
        itemBuilder: (context, r) {
          final active = isActiveRow(r);
          final parts = [
            for (final f in listFields)
              if (displayValue(r, f).isNotEmpty) f.type == MF.boolean ? (r[f.key] == true ? f.label : '') : '${f.label}: ${displayValue(r, f)}',
          ].where((s) => s.isNotEmpty).toList();
          return RecordCard(
            title: rowTitle(r, c.titleKeys),
            trailing: active == null ? null : StatusChip(active ? 'active' : 'inactive'),
            lines: [if (parts.isNotEmpty) Text(parts.join('  ·  '), style: const TextStyle(fontSize: 13), maxLines: 2, overflow: TextOverflow.ellipsis)],
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MasterDetailScreen(ctx: widget.ctx, config: c, row: r)));
              if (changed == true && mounted) {
                setState(() {
                  _all = null;
                  _tick++;
                });
              }
            },
          );
        },
      ),
    );
  }
}

// ========================================================================== detail
class MasterDetailScreen extends StatefulWidget {
  const MasterDetailScreen({super.key, required this.ctx, required this.config, required this.row});
  final ErpContext ctx;
  final MasterConfig config;
  final Map<String, dynamic> row;
  @override
  State<MasterDetailScreen> createState() => _MasterDetailScreenState();
}

class _MasterDetailScreenState extends State<MasterDetailScreen> {
  Key _key = UniqueKey();
  bool _changed = false;
  bool _busy = false;
  MasterConfig get c => widget.config;
  ErpContext get ctx => widget.ctx;

  Future<Map<String, dynamic>> _load() async {
    if (!c.loadDetail) return widget.row;
    try {
      final d = await ctx.api.get(c.itemPath(widget.row));
      return d is Map ? {...widget.row, ...Map<String, dynamic>.from(d)} : widget.row;
    } on ApiException catch (e) {
      if (e.isNotFound || e.statusCode == 405) return widget.row;
      rethrow;
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      _changed = true;
      if (mounted) {
        showSnack(context, done);
        setState(() => _key = UniqueKey());
      }
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(Map<String, dynamic> d, bool active) => _run(() async {
        final item = c.itemPath(d);
        switch (c.status) {
          case StatusStyle.activateRoute:
            await ctx.api.post('$item/${active ? 'deactivate' : 'activate'}', body: const {});
          case StatusStyle.statusPatch:
            await ctx.api.patch('$item/status', body: {'is_active': !active});
          case StatusStyle.toggleRoute:
            await ctx.api.post('$item/toggle-active', body: const {});
          case StatusStyle.statusField:
            final upper = '${d['status'] ?? ''}' == '${d['status'] ?? ''}'.toUpperCase() && '${d['status'] ?? ''}'.isNotEmpty;
            final next = active ? 'inactive' : 'active';
            final Map<String, dynamic> body = d['is_active'] is bool ? {'is_active': !active} : {'status': upper ? next.toUpperCase() : next};
            if (c.updateMethod == 'PUT') {
              await ctx.api.put(item, body: body);
            } else {
              await ctx.api.patch(item, body: body);
            }
          case StatusStyle.none:
            break;
        }
      }, active ? 'Deactivated.' : 'Activated.');

  Future<void> _delete(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c2) => AlertDialog(
        title: Text('Delete ${c.one.toLowerCase()}?'),
        content: Text('"${rowTitle(d, c.titleKeys)}" will be deleted. Records already using it are not changed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(c2, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await ctx.api.delete(c.itemPath(d));
      if (mounted) {
        showSnack(context, 'Deleted.');
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      if (mounted) {
        showSnack(context, e.message, error: true);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) Navigator.of(context).pop(_changed);
        },
        child: Scaffold(
          appBar: AppBar(title: Text(rowTitle(widget.row, c.titleKeys), overflow: TextOverflow.ellipsis)),
          body: DetailLoader<Map<String, dynamic>>(
            key: _key,
            load: _load,
            builder: (context, d, _) {
              final active = isActiveRow(d);
              final canEdit = c.perms.allows(ctx, c.perms.update);
              final canToggle = c.status != StatusStyle.none && active != null && c.perms.allows(ctx, c.perms.toggle);
              final canDelete = c.allowDelete && c.perms.allows(ctx, c.perms.delete) && (c.canDeleteRow?.call(d) ?? true);
              final shown = {for (final f in c.fields) f.key};
              return ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
                DetailSection(
                  title: rowTitle(d, c.titleKeys),
                  trailing: active == null ? null : StatusChip(active ? 'active' : 'inactive'),
                  rows: [for (final f in c.fields) if (f.type != MF.geo) (f.label, displayValue(d, f))],
                ),
                OtherFields(data: d, exclude: {...shown, 'status', 'is_active', 'created_by', 'updated_by', 'deleted_at', 'version'}),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 24),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    if (canEdit)
                      FilledButton.icon(
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'),
                        onPressed: _busy
                            ? null
                            : () async {
                                final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => c.formBuilder?.call(ctx, d) ?? MasterFormScreen(ctx: ctx, config: c, existing: d)));
                                if (ok == true && mounted) {
                                  _changed = true;
                                  setState(() => _key = UniqueKey());
                                }
                              },
                      ),
                    if (canToggle)
                      OutlinedButton.icon(
                        icon: Icon(active ? Icons.pause_circle_outline : Icons.play_circle_outline),
                        label: Text(active ? 'Deactivate' : 'Activate'),
                        onPressed: _busy ? null : () => _toggle(d, active),
                      ),
                    for (final a in c.actions)
                      if (a.visible?.call(ctx, d) ?? true)
                        OutlinedButton.icon(
                          icon: Icon(a.icon),
                          label: Text(a.label),
                          onPressed: _busy
                              ? null
                              : () async {
                                  await a.open(context, ctx, d);
                                  if (mounted) {
                                    _changed = true;
                                    setState(() => _key = UniqueKey());
                                  }
                                },
                        ),
                    if (canDelete)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                        onPressed: _busy ? null : () => _delete(d),
                      ),
                  ]),
                ),
              ]);
            },
          ),
        ),
      );
}

// ============================================================================ form
/// Create (POST {path}) or edit ({updateMethod} {path}/{id}) one record.
class MasterFormScreen extends StatefulWidget {
  const MasterFormScreen({super.key, required this.ctx, required this.config, this.existing});
  final ErpContext ctx;
  final MasterConfig config;
  final Map<String, dynamic>? existing;
  @override
  State<MasterFormScreen> createState() => _MasterFormScreenState();
}

class _MasterFormScreenState extends State<MasterFormScreen> {
  late final _values = FieldValues(widget.config.fields, widget.existing);
  late final _lookups = LookupCache(widget.ctx);
  bool get _editing => widget.existing != null;

  @override
  void dispose() {
    _values.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = widget.config;
    final fields = c.fields.where((f) => !f.readOnly && !(f.createOnly && _editing));
    var body = _values.body(fields, editing: _editing);
    if (c.prepare != null) body = c.prepare!(body, widget.existing);
    // Optimistic-lock version, like the web MasterPage sends.
    final version = widget.existing?['version'];
    if (_editing && version is int) body['version'] = version;
    if (_editing) {
      final path = c.itemPath(widget.existing!);
      if (c.updateMethod == 'PUT') {
        await widget.ctx.api.put(path, body: body);
      } else {
        await widget.ctx.api.patch(path, body: body);
      }
    } else {
      await widget.ctx.api.post(c.path, body: body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return FormPage(
      title: _editing ? 'Edit ${c.one.toLowerCase()}' : 'New ${c.one.toLowerCase()}',
      onSave: _save,
      children: [
        for (final f in c.fields)
          if (!(f.createOnly && _editing)) FieldEditor(field: f, values: _values, lookups: _lookups, onChanged: () => setState(() {})),
      ],
    );
  }
}

/// Current values of a set of fields (text controllers + plain values).
class FieldValues {
  FieldValues(List<MasterField> fields, Map<String, dynamic>? existing) {
    for (final f in fields) {
      final v = existing == null ? f.defaultValue : existing[f.key];
      if (_isText(f.type)) {
        text[f.key] = TextEditingController(text: v == null ? '' : '$v');
      } else if (f.type == MF.multiLookup || f.type == MF.multiSelect) {
        values[f.key] = v is List ? v.map((e) => '$e').toList() : <String>[];
      } else if (f.type == MF.boolean) {
        values[f.key] = v == true || (v == null && f.defaultValue == true);
      } else {
        values[f.key] = v == null ? null : '$v';
      }
    }
  }

  static bool _isText(MF t) => const {MF.text, MF.multiline, MF.number, MF.integer, MF.email, MF.phone, MF.color}.contains(t);

  final Map<String, TextEditingController> text = {};
  final Map<String, dynamic> values = {};

  dynamic valueOf(String key) => text.containsKey(key) ? text[key]!.text.trim() : values[key];

  Map<String, dynamic> body(Iterable<MasterField> fields, {required bool editing}) {
    final out = <String, dynamic>{};
    for (final f in fields) {
      if (f.type == MF.geo) continue;
      if (_isText(f.type)) {
        final s = text[f.key]!.text.trim();
        if (f.type == MF.number) {
          if (s.isNotEmpty) out[f.key] = double.tryParse(s.replaceAll(',', ''));
        } else if (f.type == MF.integer) {
          if (s.isNotEmpty) out[f.key] = int.tryParse(s);
        } else if (s.isNotEmpty) {
          out[f.key] = s;
        } else if (editing && !f.required) {
          out[f.key] = null; // cleared on the web form = cleared here
        }
      } else if (f.type == MF.boolean) {
        out[f.key] = values[f.key] == true;
      } else if (f.type == MF.multiLookup || f.type == MF.multiSelect) {
        out[f.key] = values[f.key] ?? const [];
      } else {
        final v = values[f.key];
        if (v != null && '$v'.isNotEmpty) {
          out[f.key] = v;
        } else if (editing && !f.required) {
          out[f.key] = null;
        }
      }
    }
    return out;
  }

  void dispose() {
    for (final c in text.values) {
      c.dispose();
    }
  }
}

/// One form input for a [MasterField].
class FieldEditor extends StatefulWidget {
  const FieldEditor({super.key, required this.field, required this.values, required this.lookups, required this.onChanged});
  final MasterField field;
  final FieldValues values;
  final LookupCache lookups;
  final VoidCallback onChanged;
  @override
  State<FieldEditor> createState() => _FieldEditorState();
}

class _FieldEditorState extends State<FieldEditor> {
  MasterField get f => widget.field;
  String get _label => f.required ? '${f.label} *' : f.label;

  String? _validateText(String? v) {
    final s = (v ?? '').trim();
    if (f.required && s.isEmpty) return '${f.label} is required';
    if (s.isEmpty) return null;
    if (f.max != null && s.length > f.max!) return 'At most ${f.max} characters';
    if (f.type == MF.number && double.tryParse(s.replaceAll(',', '')) == null) return 'Enter a number';
    if (f.type == MF.integer && int.tryParse(s) == null) return 'Enter a whole number';
    if (f.type == MF.email && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)) return 'Enter a valid email';
    if (f.type == MF.color && !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(s)) return 'Use a colour like #2563EB';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    switch (f.type) {
      case MF.boolean:
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(f.label),
          subtitle: f.help == null ? null : Text(f.help!),
          value: values.values[f.key] == true,
          onChanged: f.readOnly ? null : (v) => setState(() => values.values[f.key] = v),
        );
      case MF.geo:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: OutlinedButton.icon(
            icon: const Icon(Icons.my_location),
            label: Text(f.label),
            onPressed: () async {
              try {
                var perm = await Geolocator.checkPermission();
                if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
                if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
                  if (context.mounted) showSnack(context, 'Location permission is needed for this.', error: true);
                  return;
                }
                final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, timeLimit: Duration(seconds: 20)));
                values.text['latitude']?.text = p.latitude.toStringAsFixed(6);
                values.text['longitude']?.text = p.longitude.toStringAsFixed(6);
                widget.onChanged();
              } catch (e) {
                if (context.mounted) showSnack(context, 'Could not read your location: $e', error: true);
              }
            },
          ),
        );
      case MF.multiSelect:
        final selected = List<String>.from(values.values[f.key] as List? ?? const []);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InputDecorator(
            decoration: InputDecoration(labelText: _label, helperText: f.help),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in (f.options ?? const <String, String>{}).entries)
                FilterChip(
                  label: Text(e.value),
                  selected: selected.contains(e.key),
                  onSelected: f.readOnly
                      ? null
                      : (on) => setState(() {
                            if (on) {
                              selected.add(e.key);
                            } else {
                              selected.remove(e.key);
                            }
                            values.values[f.key] = selected;
                          }),
                ),
            ]),
          ),
        );
      case MF.select:
        return FormKit.dropdown<String>(f.label, values.values[f.key] as String?, f.options ?? const {}, (v) {
          setState(() => values.values[f.key] = v);
          widget.onChanged();
        }, required: f.required);
      case MF.lookup:
      case MF.multiLookup:
        final s = f.lookup!;
        final parent = s.dependsOn == null ? null : values.valueOf(s.dependsOn!);
        return FutureBuilder<List<Map<String, dynamic>>>(
          key: ValueKey('${f.key}|$parent'),
          future: s.dependsOn != null && (parent == null || '$parent'.isEmpty) ? Future.value(const []) : widget.lookups.load(s, parent: parent),
          builder: (context, snap) {
            final rows = snap.data ?? const <Map<String, dynamic>>[];
            final options = {for (final r in rows) '${r[s.valueKey]}': LookupCache.labelOf(r, s)};
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator());
            }
            if (f.type == MF.multiLookup) {
              final selected = List<String>.from(values.values[f.key] as List? ?? const []);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InputDecorator(
                  decoration: InputDecoration(labelText: _label),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final e in options.entries)
                      FilterChip(
                        label: Text(e.value),
                        selected: selected.contains(e.key),
                        onSelected: (on) => setState(() {
                          if (on) {
                              selected.add(e.key);
                            } else {
                              selected.remove(e.key);
                            }
                          values.values[f.key] = selected;
                        }),
                      ),
                    if (options.isEmpty) Text(s.dependsOn != null && parent == null ? 'Choose the item above first' : 'Nothing to choose'),
                  ]),
                ),
              );
            }
            final current = values.values[f.key] as String?;
            if (current != null && !options.containsKey(current)) options[current] = displayValueFallback(current);
            return FormKit.dropdown<String>(f.label, current, options, (v) {
              setState(() => values.values[f.key] = v);
              widget.onChanged();
            }, required: f.required);
          },
        );
      default:
        final multiline = f.type == MF.multiline;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            controller: values.text[f.key],
            readOnly: f.readOnly,
            minLines: multiline ? 3 : 1,
            maxLines: multiline ? 6 : 1,
            maxLength: f.max != null && f.max! > 60 ? null : f.max,
            keyboardType: switch (f.type) {
              MF.number => const TextInputType.numberWithOptions(decimal: true, signed: true),
              MF.integer => const TextInputType.numberWithOptions(signed: true),
              MF.email => TextInputType.emailAddress,
              MF.phone => TextInputType.phone,
              MF.multiline => TextInputType.multiline,
              _ => TextInputType.text,
            },
            decoration: InputDecoration(labelText: _label, helperText: f.help, counterText: ''),
            validator: _validateText,
          ),
        );
    }
  }

  static String displayValueFallback(String id) => '(current value)';
}

// ======================================================================= settings
/// A single settings record: GET [path] -> form -> [method] [savePath ?? path].
class SettingsFormScreen extends StatefulWidget {
  const SettingsFormScreen({
    super.key,
    required this.ctx,
    required this.title,
    required this.path,
    required this.fields,
    this.method = 'PUT',
    this.savePath,
    this.canEdit = true,
    this.unwrap,
  });
  final ErpContext ctx;
  final String title;
  final String path;
  final String? savePath;
  final String method;
  final List<MasterField> fields;
  final bool canEdit;
  final Map<String, dynamic> Function(dynamic data)? unwrap;
  @override
  State<SettingsFormScreen> createState() => _SettingsFormScreenState();
}

class _SettingsFormScreenState extends State<SettingsFormScreen> {
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: DetailLoader<Map<String, dynamic>>(
          key: _key,
          load: () async {
            final d = await widget.ctx.api.get(widget.path);
            if (widget.unwrap != null) return widget.unwrap!(d);
            return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
          },
          builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            DetailSection(title: widget.title, rows: [for (final f in widget.fields) (f.label, displayValue(d, f))]),
            if (widget.canEdit)
              FilledButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
                    builder: (_) => _SettingsEdit(ctx: widget.ctx, title: widget.title, fields: widget.fields, existing: d, path: widget.savePath ?? widget.path, method: widget.method),
                  ));
                  if (ok == true && mounted) setState(() => _key = UniqueKey());
                },
              ),
          ]),
        ),
      );
}

class _SettingsEdit extends StatefulWidget {
  const _SettingsEdit({required this.ctx, required this.title, required this.fields, required this.existing, required this.path, required this.method});
  final ErpContext ctx;
  final String title;
  final List<MasterField> fields;
  final Map<String, dynamic> existing;
  final String path;
  final String method;
  @override
  State<_SettingsEdit> createState() => _SettingsEditState();
}

class _SettingsEditState extends State<_SettingsEdit> {
  late final _values = FieldValues(widget.fields, widget.existing);
  late final _lookups = LookupCache(widget.ctx);

  @override
  void dispose() {
    _values.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FormPage(
        title: widget.title,
        onSave: () async {
          final body = _values.body(widget.fields.where((f) => !f.readOnly), editing: true);
          if (widget.method == 'PATCH') {
            await widget.ctx.api.patch(widget.path, body: body);
          } else if (widget.method == 'POST') {
            await widget.ctx.api.post(widget.path, body: body);
          } else {
            await widget.ctx.api.put(widget.path, body: body);
          }
        },
        children: [for (final f in widget.fields) FieldEditor(field: f, values: _values, lookups: _lookups, onChanged: () => setState(() {}))],
      );
}

/// A tile list that opens sub-screens (for hubs such as HRMS Setup or Masters).
class HubScreen extends StatelessWidget {
  const HubScreen({super.key, required this.title, required this.tiles});
  final String title;
  final List<(String label, String? subtitle, IconData icon, Widget Function() open)> tiles;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: tiles.isEmpty
            ? const EmptyState(icon: Icons.lock_outline, title: 'Nothing to show', message: 'You do not have access to any part of this screen.')
            : ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: tiles.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final t = tiles[i];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(t.$3, color: AppColors.primary),
                      title: Text(t.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: t.$2 == null ? null : Text(t.$2!),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => t.$4())),
                    ),
                  );
                },
              ),
      );
}
