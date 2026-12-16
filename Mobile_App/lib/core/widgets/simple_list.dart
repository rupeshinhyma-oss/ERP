import 'package:flutter/material.dart';

import '../../features/auth/state/session_state.dart';
import '../network/api_client.dart';
import '../utils/format.dart';
import 'module_widgets.dart';
import 'paged_list.dart';

/// Reads items + total from any of the backend's list shapes:
/// data=[…] | data={items|records|results:[…], total} with meta.total / meta.pagination.total_records.
PageResult<Map<String, dynamic>> pageFromEnvelope(Map<String, dynamic> body, {required int page, required int size}) {
  final data = body['data'];
  final meta = body['meta'] is Map ? body['meta'] as Map : const {};
  List raw = const [];
  int? total;
  if (data is List) {
    raw = data;
  } else if (data is Map) {
    raw = (data['items'] ?? data['records'] ?? data['results'] ?? data['rows'] ?? const []) as List;
    total = data['total'] is num ? (data['total'] as num).toInt() : null;
  }
  final pag = meta['pagination'] is Map ? meta['pagination'] as Map : const {};
  total ??= (meta['total'] ?? pag['total_records'] ?? meta['total_items']) is num ? ((meta['total'] ?? pag['total_records'] ?? meta['total_items']) as num).toInt() : null;
  total ??= (page - 1) * size + raw.length + (raw.length == size ? 1 : 0);
  return pageOf(raw, page: page, pageSize: size, total: total);
}

/// A list screen for report / admin endpoints: search, optional filters, server paging (sends both
/// page/page_size and skip/limit so it fits every endpoint), and a generic detail page.
class SimpleListScreen extends StatefulWidget {
  const SimpleListScreen({
    super.key,
    required this.ctx,
    required this.title,
    required this.path,
    required this.titleOf,
    this.subtitleOf,
    this.trailingOf,
    this.query = const {},
    this.filters = const [],
    this.detailPath,
    this.onTap,
    this.pageSize = 30,
    this.searchHint = 'Search…',
    this.liveEntities = const {},
    this.actions = const [],
  });

  final ErpContext ctx;
  final String title;
  final String path;
  final Map<String, dynamic> query;
  final List<FilterField> filters;
  final String Function(Map<String, dynamic>) titleOf;
  final String Function(Map<String, dynamic>)? subtitleOf;
  final Widget? Function(Map<String, dynamic>)? trailingOf;

  /// e.g. (row) => '/audit/${row['id']}' — opens a generic detail with every field.
  final String Function(Map<String, dynamic>)? detailPath;
  final void Function(BuildContext, Map<String, dynamic>)? onTap;
  final int pageSize;
  final String searchHint;
  final Set<String> liveEntities;
  final List<Widget> actions;

  @override
  State<SimpleListScreen> createState() => _SimpleListScreenState();
}

class _SimpleListScreenState extends State<SimpleListScreen> {
  Map<String, String> _filters = {};

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title), actions: [
          ...widget.actions,
          if (widget.filters.isNotEmpty)
            FilterButton(
              count: _filters.length,
              onPressed: () async {
                final next = await showFilterSheet(context, fields: widget.filters, current: _filters);
                if (next != null) setState(() => _filters = next);
              },
            ),
        ]),
        body: PagedList<Map<String, dynamic>>(
          filterKey: '$_filters|${widget.query}',
          searchHint: widget.searchHint,
          liveEntities: widget.liveEntities,
          loader: (page, search, cancel) async {
            final size = widget.pageSize;
            final body = await widget.ctx.api.getEnvelope(widget.path, query: {
              ...widget.query,
              ..._filters,
              'search': search,
              'page': page,
              'page_size': size,
              'skip': (page - 1) * size,
              'limit': size,
            }, cancel: cancel);
            return pageFromEnvelope(body, page: page, size: size);
          },
          itemBuilder: (context, r) => RecordCard(
            title: widget.titleOf(r),
            trailing: widget.trailingOf?.call(r),
            lines: [if (widget.subtitleOf != null && widget.subtitleOf!(r).isNotEmpty) Text(widget.subtitleOf!(r), style: const TextStyle(fontSize: 13))],
            onTap: widget.onTap != null
                ? () => widget.onTap!(context, r)
                : () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => GenericDetailScreen(ctx: widget.ctx, title: widget.titleOf(r), path: widget.detailPath?.call(r), row: r),
                    )),
          ),
        ),
      );
}

/// Every field of a record (loaded from [path] when given, else the list row), nested lists as small tables.
class GenericDetailScreen extends StatelessWidget {
  const GenericDetailScreen({super.key, required this.ctx, required this.title, this.path, required this.row});
  final ErpContext ctx;
  final String title;
  final String? path;
  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
        body: DetailLoader<Map<String, dynamic>>(
          load: () async {
            if (path == null) return row;
            final d = await ctx.api.get(path!);
            return d is Map ? Map<String, dynamic>.from(d) : row;
          },
          builder: (context, d, _) => ListView(padding: const EdgeInsets.all(12), physics: const AlwaysScrollableScrollPhysics(), children: [
            OtherFields(data: d, exclude: const {}, title: 'Details'),
            for (final e in d.entries)
              if (e.value is List && (e.value as List).isNotEmpty && (e.value as List).first is Map)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${Fmt.label(e.key)} (${(e.value as List).length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                      for (final item in (e.value as List).whereType<Map>()) ...[
                        const Divider(height: 16),
                        Text(
                          item.entries
                              .where((x) => x.value != null && x.value is! Map && x.value is! List && !'${x.key}'.endsWith('id') && '${x.value}'.isNotEmpty)
                              .take(8)
                              .map((x) => '${Fmt.label('${x.key}')}: ${x.value}')
                              .join('  ·  '),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ],
                    ]),
                  ),
                ),
          ]),
        ),
      );
}

/// Picks the most useful text from a row whose exact field names vary between endpoints.
String pick(Map<String, dynamic> r, List<String> keys, [String fallback = '-']) {
  for (final k in keys) {
    final v = r[k];
    if (v != null && '$v'.trim().isNotEmpty) return '$v';
  }
  return fallback;
}
