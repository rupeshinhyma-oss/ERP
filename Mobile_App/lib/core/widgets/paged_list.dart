import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../network/api_client.dart';
import '../network/api_exception.dart';
import '../network/live_events.dart';
import 'common.dart';

typedef PageLoader<T> = Future<PageResult<T>> Function(int page, String search, CancelToken cancel);

/// Reusable list screen body for every module: debounced server-side search,
/// infinite scroll, pull-to-refresh, empty / error / offline states.
/// Filters are passed in by the module; change [filterKey] to reload.
class PagedList<T> extends StatefulWidget {
  const PagedList({
    super.key,
    required this.loader,
    required this.itemBuilder,
    this.filterKey,
    this.searchHint = 'Search',
    this.header,
    this.emptyTitle = noDataText,
    this.onSummary,
    this.liveEntities = const {},
  });

  final PageLoader<T> loader;
  final Widget Function(BuildContext, T) itemBuilder;
  final Object? filterKey;
  final String searchHint;
  final Widget? header;
  final String emptyTitle;

  /// Receives the latest page (counters/totals in `extra`, total records).
  final void Function(PageResult<T>)? onSummary;

  /// Reload automatically (debounced) when the ERP pushes a change for one of these entities.
  final Set<String> liveEntities;

  @override
  State<PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<PagedList<T>> {
  final _items = <T>[];
  final _scroll = ScrollController();
  final _search = TextEditingController();
  Timer? _debounce;
  Timer? _liveDebounce;
  StreamSubscription<LiveEvent>? _live;
  CancelToken? _cancel;
  int _page = 0;
  int _total = 0;
  bool _hasNext = true;
  bool _loading = false;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _loadMore();
    });
    _reload();
    if (widget.liveEntities.isNotEmpty) {
      _live = LiveEvents.instance.events.where((e) => widget.liveEntities.contains(e.entity)).listen((_) {
        _liveDebounce?.cancel();
        _liveDebounce = Timer(const Duration(milliseconds: 1500), () {
          if (mounted && !_loading) _reload();
        });
      });
    }
  }

  @override
  void didUpdateWidget(covariant PagedList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterKey != widget.filterKey) _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _liveDebounce?.cancel();
    _live?.cancel();
    _cancel?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _cancel?.cancel();
    setState(() {
      _items.clear();
      _page = 0;
      _hasNext = true;
      _error = null;
      _loading = false;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasNext) return;
    setState(() => _loading = true);
    final cancel = CancelToken();
    _cancel = cancel;
    try {
      final result = await widget.loader(_page + 1, _search.text.trim(), cancel);
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _items.addAll(result.items);
        _page = result.page;
        _total = result.totalRecords;
        _hasNext = result.hasNext && result.items.isNotEmpty;
        _error = null;
      });
      widget.onSummary?.call(result);
    } on ApiException catch (e) {
      if (mounted && !cancel.isCancelled) setState(() => _error = e);
    } finally {
      if (mounted && !cancel.isCancelled) setState(() => _loading = false);
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: TextField(
          controller: _search,
          onChanged: _onSearch,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: widget.searchHint,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(icon: const Icon(Icons.clear), onPressed: () { _search.clear(); _reload(); }),
            isDense: true,
          ),
        ),
      ),
      if (widget.header != null) widget.header!,
      if (_items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Align(alignment: Alignment.centerLeft, child: Text('$_total records', style: Theme.of(context).textTheme.bodySmall)),
        ),
      Expanded(child: RefreshIndicator(onRefresh: _reload, child: _body())),
    ]);
  }

  Widget _body() {
    if (_items.isEmpty && _loading) return const Center(child: CircularProgressIndicator());
    if (_items.isEmpty && _error != null) {
      return ListView(children: [
        const SizedBox(height: 80),
        EmptyState(
          icon: _error!.isOffline ? Icons.wifi_off : Icons.error_outline,
          title: _error!.isOffline ? 'You are offline' : 'Could not load',
          message: _error!.message,
          action: OutlinedButton(onPressed: _reload, child: const Text('Try again')),
        ),
      ]);
    }
    if (_items.isEmpty) {
      final detail = (widget.emptyTitle.isEmpty || widget.emptyTitle == noDataText) ? null : widget.emptyTitle;
      return ListView(children: [
        const SizedBox(height: 80),
        EmptyState(icon: Icons.inbox_outlined, title: noDataText, message: detail),
      ]);
    }
    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: _items.length + (_hasNext || _error != null ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (i < _items.length) return widget.itemBuilder(context, _items[i]);
        if (_error != null) return TextButton(onPressed: _loadMore, child: Text('${_error!.message} — tap to retry'));
        return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
      },
    );
  }
}
